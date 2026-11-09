import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class IconCacheTests: XCTestCase {
    func testEverySettingsEntryProducesExactlyOneNativeIconRequest() {
        let requests = SystemSettingsIconRequestMapper.requests(
            for: SystemSettingsTestFixtures.entries
        )

        XCTAssertEqual(requests.count, SystemSettingsTestFixtures.entries.count)
        XCTAssertEqual(
            Set(requests.map(\.iconKey)),
            Set(SystemSettingsTestFixtures.entries.map(\.iconKey))
        )
        XCTAssertEqual(Set(requests.map(\.bundleIdentifier)).count, requests.count - 1)
    }

    func testIconWarmupStaysBoundedForLaunchAndVisibleRows() {
        XCTAssertEqual(SystemSettingsNativeIconResolver.catalogWorkerLimit, 2)
        XCTAssertEqual(SystemSettingsNativeIconResolver.interactiveWorkerLimit, 4)
        XCTAssertEqual(LauncherSearchLimits.iconPrewarmCap, 16)
        XCTAssertLessThan(LauncherSearchLimits.iconPrewarmCap, LauncherSearchLimits.resultSetCap)
        XCTAssertLessThan(
            SystemSettingsNativeIconResolver.catalogWorkerLimit,
            SystemSettingsNativeIconResolver.interactiveWorkerLimit
        )
    }

    func testEmptyExtensionIndexIsRetriedThenSuccessfulIndexIsReused() async {
        let builder = RetryingSettingsIndexBuilder()
        let index = SystemSettingsExtensionIndex(indexBuilder: { roots in
            builder.build(roots: roots)
        })
        let identifier = "com.example.Settings.extension"

        let first = await index.bundleURLs(for: [identifier])
        let second = await index.bundleURLs(for: [identifier])
        let third = await index.bundleURLs(for: [identifier])

        XCTAssertTrue(first.isEmpty)
        XCTAssertEqual(second[identifier]?.path, "/System/example.appex")
        XCTAssertEqual(third[identifier]?.path, "/System/example.appex")
        XCTAssertEqual(builder.callCount, 2)
    }

    func testSettingsRouteParsingIgnoresSubpageAndRejectsOtherSchemes() {
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.bundleIdentifier(
                from: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"
            ),
            "com.apple.Wallpaper-Settings.extension"
        )
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.bundleIdentifier(
                from: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts"
            ),
            "com.apple.Keyboard-Settings.extension"
        )
        XCTAssertNil(SystemSettingsIconRequestMapper.bundleIdentifier(from: nil))
        XCTAssertNil(SystemSettingsIconRequestMapper.bundleIdentifier(from: "https://apple.com"))
        XCTAssertNil(SystemSettingsIconRequestMapper.bundleIdentifier(
            from: "x-apple.systempreferences:../../not-a-bundle"
        ))
    }

    func testWallpaperEntryMapsToItsInstalledExtensionBundleIdentifier() throws {
        let wallpaper = try XCTUnwrap(
            SystemSettingsTestFixtures.entries.first(where: { $0.id == "setting:wallpaper" })
        )

        XCTAssertEqual(
            SystemSettingsIconRequestMapper.request(for: wallpaper),
            SystemSettingsIconRequest(
                iconKey: "setting:wallpaper",
                bundleIdentifier: "com.apple.Wallpaper-Settings.extension",
                fallbackApplicationBundleIdentifier: nil
            )
        )
    }

    func testOnlyMissingPasswordsAndScreenSaverExtensionsMapToApplicationFallbacks() throws {
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.applicationFallbacks,
            [
                "com.apple.Passwords-Settings.extension": "com.apple.Passwords",
                "com.apple.ScreenSaver-Settings.extension": "com.apple.ScreenSaver.Engine",
            ]
        )

        let entries = SystemSettingsTestFixtures.entries
        let passwords = try XCTUnwrap(entries.first(where: { $0.id == "setting:passwords" }))
        let screenSaver = try XCTUnwrap(entries.first(where: { $0.id == "setting:screen-saver" }))

        XCTAssertEqual(
            SystemSettingsIconRequestMapper.request(for: passwords)?
                .fallbackApplicationBundleIdentifier,
            "com.apple.Passwords"
        )
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.request(for: screenSaver)?
                .fallbackApplicationBundleIdentifier,
            "com.apple.ScreenSaver.Engine"
        )
    }

    func testInjectedApplicationMappingAndExtensionPrecedenceArePure() throws {
        let entry = SearchEntry(
            id: "setting:fixture",
            kind: .systemSetting,
            title: "Fixture",
            iconKey: "setting:fixture",
            target: .setting(route: "x-apple.systempreferences:com.example.Settings.extension")
        )
        let request = try XCTUnwrap(SystemSettingsIconRequestMapper.request(
            for: entry,
            applicationFallbacks: ["com.example.Settings.extension": "com.example.App"]
        ))

        XCTAssertEqual(request.fallbackApplicationBundleIdentifier, "com.example.App")
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.preferredSource(
                for: request,
                installedExtensionBundleIdentifiers: ["com.example.Settings.extension"],
                powerIconContentTypeIdentifier:
                    SystemSettingsPowerIconSelector.batteryContentTypeIdentifier
            ),
            .settingsExtension(bundleIdentifier: "com.example.Settings.extension")
        )
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.preferredSource(
                for: request,
                installedExtensionBundleIdentifiers: [],
                powerIconContentTypeIdentifier:
                    SystemSettingsPowerIconSelector.batteryContentTypeIdentifier
            ),
            .application(bundleIdentifier: "com.example.App")
        )
    }

    func testDuplicateKeyboardRoutesShareOneNativeSource() throws {
        let requests = SystemSettingsIconRequestMapper.requests(
            for: SystemSettingsTestFixtures.entries
        )
        let keyboardSource = SystemSettingsNativeIconSource.settingsExtension(
            bundleIdentifier: "com.apple.Keyboard-Settings.extension"
        )
        let keyboardKeys = requests.filter { request in
            SystemSettingsIconRequestMapper.preferredSource(
                for: request,
                installedExtensionBundleIdentifiers: Set(requests.map(\.bundleIdentifier)),
                powerIconContentTypeIdentifier:
                    SystemSettingsPowerIconSelector.batteryContentTypeIdentifier
            ) == keyboardSource
        }.map(\.iconKey)

        XCTAssertEqual(keyboardKeys.sorted(), ["setting:keyboard", "setting:keyboard-shortcuts"])
    }

    func testPowerIconSelectorChoosesBatteryForLaptopSnapshot() {
        XCTAssertTrue(SystemSettingsPowerIconSelector.hasInternalBattery(
            powerSourceTypes: ["UPS Power", kIOPSInternalBatteryType]
        ))
        XCTAssertEqual(
            SystemSettingsPowerIconSelector.contentTypeIdentifier(
                powerSourceTypes: [kIOPSInternalBatteryType]
            ),
            SystemSettingsPowerIconSelector.batteryContentTypeIdentifier
        )
    }

    func testPowerIconSelectorChoosesEnergyForDesktopSnapshot() {
        XCTAssertFalse(SystemSettingsPowerIconSelector.hasInternalBattery(
            powerSourceTypes: ["UPS Power"]
        ))
        XCTAssertEqual(
            SystemSettingsPowerIconSelector.contentTypeIdentifier(powerSourceTypes: []),
            SystemSettingsPowerIconSelector.energyContentTypeIdentifier
        )
    }

    func testBatteryRequestUsesInjectedLaptopOrDesktopGraphicIcon() throws {
        let request = try XCTUnwrap(
            SystemSettingsIconRequestMapper.requests(for: SystemSettingsTestFixtures.entries)
                .first(where: { $0.iconKey == "setting:battery" })
        )
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.preferredSource(
                for: request,
                installedExtensionBundleIdentifiers: [request.bundleIdentifier],
                powerIconContentTypeIdentifier:
                    SystemSettingsPowerIconSelector.batteryContentTypeIdentifier
            ),
            .contentType(
                identifier: SystemSettingsPowerIconSelector.batteryContentTypeIdentifier
            )
        )
        XCTAssertEqual(
            SystemSettingsIconRequestMapper.preferredSource(
                for: request,
                installedExtensionBundleIdentifiers: [request.bundleIdentifier],
                powerIconContentTypeIdentifier:
                    SystemSettingsPowerIconSelector.energyContentTypeIdentifier
            ),
            .contentType(identifier: SystemSettingsPowerIconSelector.energyContentTypeIdentifier)
        )
    }

    func testSelectedPowerGraphicIconDiffersFromGenericExtensionCube() async throws {
        let request = try XCTUnwrap(
            SystemSettingsIconRequestMapper.requests(for: SystemSettingsTestFixtures.entries)
                .first(where: { $0.iconKey == "setting:battery" })
        )

        let urls = await SystemSettingsExtensionIndex.shared.bundleURLs(
            for: [request.bundleIdentifier]
        )
        let extensionURL = try XCTUnwrap(urls[request.bundleIdentifier])
        let extensionCube = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeIcon(
            at: extensionURL,
            pointSize: 40,
            backingScale: 2
        ))
        let livePowerIconIdentifier = SystemSettingsPowerIconSelector.contentTypeIdentifier(
            powerSourceTypes: SystemPowerSourceSnapshot.powerSourceTypes()
        )
        let nativePowerIcon = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeIcon(
            forContentTypeIdentifier: livePowerIconIdentifier,
            pointSize: 40,
            backingScale: 2
        ))

        XCTAssertNotEqual(pixelData(extensionCube), pixelData(nativePowerIcon))
        XCTAssertEqual(nativePowerIcon.image.representations.count, 1)
        XCTAssertEqual(nativePowerIcon.pixelsWide, 80)
        XCTAssertEqual(nativePowerIcon.pixelsHigh, 80)
    }

    func testInstalledCatalogExtensionIconsDoNotDuplicateKnownGenericCube() async throws {
        let requests = SystemSettingsIconRequestMapper.requests(for: SystemSettingsTestFixtures.entries)
        let urls = await SystemSettingsExtensionIndex.shared.bundleURLs(
            for: Set(requests.map(\.bundleIdentifier))
        )
        let batteryIdentifier = "com.apple.Battery-Settings.extension"
        let batteryURL = try XCTUnwrap(urls[batteryIdentifier])
        let genericCube = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeIcon(
            at: batteryURL,
            pointSize: 40,
            backingScale: 2
        ))
        let genericPixels = pixelData(genericCube)

        for request in requests where request.bundleIdentifier != batteryIdentifier {
            guard let url = urls[request.bundleIdentifier] else { continue }
            let icon = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeIcon(
                at: url,
                pointSize: 40,
                backingScale: 2
            ))
            XCTAssertNotEqual(
                pixelData(icon),
                genericPixels,
                "\(request.iconKey) resolved to the known generic ExtensionKit cube"
            )
        }
    }

    func testInstalledResolverMaterializesEverySettingsRequestOnce() async throws {
        let requests = SystemSettingsIconRequestMapper.requests(for: SystemSettingsTestFixtures.entries)
        let resolution = await SystemSettingsNativeIconResolver.resolve(
            requests: requests,
            context: .init(appearance: .light, backingScale: 2)
        )

        XCTAssertTrue(resolution.extensionIndexSucceeded)
        XCTAssertEqual(
            Set(resolution.iconsByKey.keys),
            Set(requests.map(\.iconKey))
        )
        for icon in resolution.iconsByKey.values {
            XCTAssertEqual(icon.image.size, NSSize(width: 40, height: 40))
            XCTAssertEqual(icon.image.representations.count, 1)
            XCTAssertEqual(icon.pixelsWide, 80)
            XCTAssertEqual(icon.pixelsHigh, 80)
        }
        XCTAssertTrue(
            resolution.iconsByKey["setting:keyboard"]
                === resolution.iconsByKey["setting:keyboard-shortcuts"]
        )
    }

    func testResolverPublishesEveryIconBeforeReturning() async throws {
        let requests = SystemSettingsIconRequestMapper.requests(for: SystemSettingsTestFixtures.entries)
        final class StreamedKeys: @unchecked Sendable {
            var values: [String] = []
        }
        let streamed = StreamedKeys()
        let resolution = await SystemSettingsNativeIconResolver.resolve(
            requests: requests,
            context: .init(appearance: .light, backingScale: 2)
        ) { key, icon in
            streamed.values.append(key)
            XCTAssertEqual(icon.image.size, NSSize(width: 40, height: 40))
        }

        XCTAssertEqual(Set(streamed.values), Set(requests.map(\.iconKey)))
        XCTAssertEqual(streamed.values.count, requests.count)
        XCTAssertEqual(Set(resolution.iconsByKey.keys), Set(streamed.values))
    }

    func testApplicationFallbackValidationRequiresStandardSystemRoots() {
        XCTAssertEqual(
            SystemSettingsNativeIconResolver.validatedSystemApplicationURL(
                URL(fileURLWithPath: "/System/Applications/Utilities/Example.app")
            )?.path,
            "/System/Applications/Utilities/Example.app"
        )
        XCTAssertEqual(
            SystemSettingsNativeIconResolver.validatedSystemApplicationURL(
                URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            )?.path,
            "/System/Library/CoreServices/ScreenSaverEngine.app"
        )
        XCTAssertNil(SystemSettingsNativeIconResolver.validatedSystemApplicationURL(
            URL(fileURLWithPath: "/Applications/Passwords.app")
        ))
        XCTAssertNil(SystemSettingsNativeIconResolver.validatedSystemApplicationURL(
            URL(fileURLWithPath: "/System/Applications-Evil/Passwords.app")
        ))
        XCTAssertNil(SystemSettingsNativeIconResolver.validatedSystemApplicationURL(
            URL(fileURLWithPath: "/System/Applications/../../tmp/Passwords.app")
        ))
    }

    func testNonSettingEntryDoesNotCreateSettingsIconRequest() {
        let entry = SearchEntry(
            id: "action:test",
            kind: .action,
            title: "Test",
            iconKey: "action:test",
            target: .setting(route: "x-apple.systempreferences:com.apple.Test.extension")
        )

        XCTAssertNil(SystemSettingsIconRequestMapper.request(for: entry))
    }

    func testInstalledWallpaperExtensionProvidesPublicWorkspaceIcon() async throws {
        _ = NSApplication.shared
        let identifier = "com.apple.Wallpaper-Settings.extension"
        let urls = await SystemSettingsExtensionIndex.shared.bundleURLs(for: [identifier])
        guard let url = urls[identifier] else {
            throw XCTSkip("This macOS installation does not expose the Wallpaper Settings extension")
        }

        XCTAssertEqual(Bundle(url: url)?.bundleIdentifier, identifier)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        XCTAssertGreaterThan(icon.size.width, 0)
        XCTAssertGreaterThan(icon.size.height, 0)

        let materialized = try XCTUnwrap(
            SystemSettingsNativeIconResolver.materializeIcon(
                at: url,
                pointSize: 40,
                backingScale: 2
            )
        )
        XCTAssertEqual(materialized.image.size, NSSize(width: 40, height: 40))
        XCTAssertEqual(materialized.image.representations.count, 1)
        XCTAssertEqual(materialized.pixelsWide, 80)
        XCTAssertEqual(materialized.pixelsHigh, 80)
        let bitmap = try XCTUnwrap(materialized.image.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(materialized.cost, bitmap.bytesPerRow * bitmap.pixelsHigh)
        let bounds = try XCTUnwrap(nonTransparentBounds(in: bitmap))
        XCTAssertGreaterThanOrEqual(bounds.width, 60)
        XCTAssertGreaterThanOrEqual(bounds.height, 60)
    }

    func testMaterializationUsesTheEntireBackingScaleCanvas() throws {
        let source = NSImage(size: NSSize(width: 40, height: 40))
        source.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 40, height: 40)).fill()
        source.unlockFocus()

        let icon = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeImage(
            source,
            pointSize: 40,
            backingScale: 2
        ))
        let bitmap = try XCTUnwrap(icon.image.representations.first as? NSBitmapImageRep)
        let bounds = try XCTUnwrap(nonTransparentBounds(in: bitmap))

        XCTAssertGreaterThanOrEqual(bounds.width, 78)
        XCTAssertGreaterThanOrEqual(bounds.height, 78)
    }

    func testInstalledFallbackApplicationsProvidePublicWorkspaceIcons() throws {
        _ = NSApplication.shared
        for identifier in ["com.apple.Passwords", "com.apple.ScreenSaver.Engine"] {
            let discoveredURL = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: identifier
            )
            guard let url = SystemSettingsNativeIconResolver.validatedSystemApplicationURL(
                discoveredURL
            ) else {
                throw XCTSkip("This macOS installation does not expose \(identifier)")
            }

            XCTAssertEqual(Bundle(url: url)?.bundleIdentifier, identifier)
            let icon = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeIcon(
                at: url,
                pointSize: 40,
                backingScale: 2
            ))
            XCTAssertEqual(icon.image.representations.count, 1)
            XCTAssertEqual(icon.pixelsWide, 80)
            XCTAssertEqual(icon.pixelsHigh, 80)
        }
    }

    func testImageLookupCanUseInjectedCacheOnlyStoreWithoutStartingResolution() {
        let store = SystemSettingsNativeIconStore { _, _ in
            SystemSettingsNativeIconResolution(
                iconsByKey: [:],
                extensionIndexSucceeded: false
            )
        }
        let cache = IconCache(
            systemSettingsIconStore: store,
            startsNativeIconResolution: false
        )

        for entry in SystemSettingsTestFixtures.entries {
            _ = cache.image(for: entry)
        }
        XCTAssertEqual(store.resolutionAttemptCount, 0)
    }

    func testImageLookupStartsResolutionForVisibleSettingsPanes() {
        let store = SystemSettingsNativeIconStore { _, _ in
            await Task.yield()
            return SystemSettingsNativeIconResolution(
                iconsByKey: [:],
                extensionIndexSucceeded: true
            )
        }
        let cache = IconCache(systemSettingsIconStore: store, backingScale: 2)
        let entry = SystemSettingsTestFixtures.entries[0]

        XCTAssertEqual(store.resolutionAttemptCount, 0)
        _ = cache.image(for: entry)
        XCTAssertEqual(store.resolutionAttemptCount, 1)
        _ = cache.image(for: entry)
        XCTAssertEqual(store.resolutionAttemptCount, 1)
    }

    func testCatalogPrewarmDoesNotStartNativeSettingsResolution() {
        let store = SystemSettingsNativeIconStore { _, _ in
            await Task.yield()
            return SystemSettingsNativeIconResolution(
                iconsByKey: [:],
                extensionIndexSucceeded: true
            )
        }
        let cache = IconCache(systemSettingsIconStore: store, backingScale: 2)

        cache.prewarm(SystemSettingsTestFixtures.entries, resolveNativeSettings: false)
        XCTAssertEqual(store.resolutionAttemptCount, 0)
        _ = cache.image(for: SystemSettingsTestFixtures.entries[0])
        XCTAssertEqual(store.resolutionAttemptCount, 1)
    }

    func testVisibleSettingsLookupIsNotBlockedByCatalogPrewarm() {
        let store = SystemSettingsNativeIconStore { _, _ in
            await Task.yield()
            return SystemSettingsNativeIconResolution(
                iconsByKey: [:],
                extensionIndexSucceeded: true
            )
        }
        let cache = IconCache(systemSettingsIconStore: store, backingScale: 2)
        let visible = SystemSettingsTestFixtures.entries[0]

        cache.prewarm(SystemSettingsTestFixtures.entries)
        XCTAssertEqual(store.resolutionAttemptCount, 1)
        _ = cache.image(for: visible)
        XCTAssertEqual(
            store.resolutionAttemptCount,
            2,
            "Visible Settings rows must start immediately instead of waiting for catalog prewarm"
        )
    }

    func testUncachedSettingsWaitStateIsNotAnSFSymbolTile() throws {
        _ = NSApplication.shared
        let cache = IconCache(startsNativeIconResolution: false)
        let entry = SystemSettingsTestFixtures.entries[0]
        cache.prewarm([entry], resolveNativeSettings: false)
        let icon = cache.image(for: entry)

        XCTAssertFalse(icon.isTemplate)
        XCTAssertEqual(icon.size, NSSize(width: 40, height: 40))
        XCTAssertNotEqual(
            icon.tiffRepresentation,
            IconCache.actionTemplateIcon(
                symbolCandidates: ["gearshape"],
                accessibilityDescription: entry.title
            ).tiffRepresentation
        )
        try assertTransparentCorners(icon, message: "Settings wait-state contains a custom tile/border")
    }

    func testProductionWallpaperWaitStateIsNotAnSFSymbolTile() throws {
        _ = NSApplication.shared
        let cache = IconCache(startsNativeIconResolution: false)
        let entry = SearchEntry(
            id: "setting:com.apple.Wallpaper-Settings.extension",
            kind: .systemSetting,
            title: "Wallpaper",
            iconKey: "setting:com.apple.Wallpaper-Settings.extension",
            target: .setting(
                route: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"
            )
        )
        cache.prewarm([entry], resolveNativeSettings: false)
        let icon = cache.image(for: entry)

        XCTAssertFalse(icon.isTemplate)
        XCTAssertEqual(icon.size, NSSize(width: 40, height: 40))
        XCTAssertNotEqual(
            icon.tiffRepresentation,
            IconCache.actionTemplateIcon(
                symbolCandidates: ["photo.on.rectangle.angled", "gearshape"],
                accessibilityDescription: entry.title
            ).tiffRepresentation
        )
        try assertTransparentCorners(icon, message: "Wallpaper wait-state contains a custom tile/border")
    }

    func testUncachedApplicationWaitStateIsNotABorderedAppTile() throws {
        _ = NSApplication.shared
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let cache = IconCache(startsNativeIconResolution: false, applicationIconOperation: { _, _ in
            _ = gate.wait(timeout: .now() + 5)
            return nil
        })
        let entry = SearchEntry(
            id: "app:/Applications/Pending.app",
            kind: .application,
            title: "Pending",
            iconKey: "/Applications/Pending.app",
            target: .application(path: "/Applications/Pending.app", bundleIdentifier: nil)
        )
        let icon = cache.image(for: entry)

        XCTAssertFalse(icon.isTemplate)
        XCTAssertEqual(icon.size, NSSize(width: 40, height: 40))
        XCTAssertNotEqual(
            icon.tiffRepresentation,
            NSImage(systemSymbolName: "app", accessibilityDescription: nil)?.tiffRepresentation
        )
        try assertTransparentCorners(icon, message: "Application wait-state contains a custom tile/border")
    }

    func testExistingApplicationDiskMissShowsWorkspaceArtworkInsteadOfAnEmptySlot() throws {
        _ = NSApplication.shared
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let cache = IconCache(startsNativeIconResolution: false, applicationIconOperation: { _, _ in
            _ = gate.wait(timeout: .now() + 5)
            return nil
        })
        let path = "/System/Library/CoreServices/Finder.app"
        let entry = SearchEntry(
            id: "app:\(path)",
            kind: .application,
            title: "Finder",
            iconKey: path,
            target: .application(path: path, bundleIdentifier: "com.apple.finder")
        )
        let icon = cache.image(for: entry)
        XCTAssertFalse(icon.isTemplate)
        XCTAssertGreaterThan(icon.size.width, 0)
        XCTAssertNotEqual(
            icon.size,
            NSSize(width: 40, height: 40),
            "Installed apps must not fall back to the empty wait canvas"
        )
    }

    func testMultipleIconCachesStartOneSharedResolutionAfterCatalogPrewarm() {
        let store = SystemSettingsNativeIconStore { _, _ in
            await Task.yield()
            return SystemSettingsNativeIconResolution(
                iconsByKey: [:],
                extensionIndexSucceeded: true
            )
        }

        let first = IconCache(systemSettingsIconStore: store, backingScale: 2)
        let second = IconCache(systemSettingsIconStore: store, backingScale: 2)
        first.prewarm(SystemSettingsTestFixtures.entries)
        second.prewarm(SystemSettingsTestFixtures.entries)
        XCTAssertEqual(store.resolutionAttemptCount, 1)
        _ = first.image(for: SystemSettingsTestFixtures.entries[0])
        XCTAssertEqual(store.resolutionAttemptCount, 2)
        _ = second.image(for: SystemSettingsTestFixtures.entries[0])
        XCTAssertEqual(store.resolutionAttemptCount, 2)
    }

    func testEveryActionUsesBoundedNativeTemplateIconFromCacheOnlyPath() throws {
        _ = NSApplication.shared
        let store = SystemSettingsNativeIconStore { _, _ in
            XCTFail("Action icon lookup must not start Settings icon resolution")
            return SystemSettingsNativeIconResolution(
                iconsByKey: [:],
                extensionIndexSucceeded: false
            )
        }
        let cache = IconCache(
            systemSettingsIconStore: store,
            startsNativeIconResolution: false
        )

        for entry in ActionRegistry.searchEntries {
            let first = cache.image(for: entry)
            let second = cache.image(for: entry)
            XCTAssertTrue(first === second, "\(entry.id) was not served from the static cache")
            XCTAssertTrue(first.isTemplate, "\(entry.id) must remain AppKit-tintable")
            XCTAssertEqual(first.size, NSSize(width: 40, height: 40), "Unexpected size for \(entry.id)")
            XCTAssertFalse(first.representations.isEmpty, "Missing representation for \(entry.id)")
            for representation in first.representations {
                XCTAssertGreaterThan(representation.pixelsWide, 0, "Empty icon for \(entry.id)")
                XCTAssertGreaterThan(representation.pixelsHigh, 0, "Empty icon for \(entry.id)")
                XCTAssertLessThanOrEqual(representation.pixelsWide, 80, "Unbounded icon for \(entry.id)")
                XCTAssertLessThanOrEqual(representation.pixelsHigh, 80, "Unbounded icon for \(entry.id)")
            }
            XCTAssertLessThanOrEqual(IconCache.boundedImageCost(first), 80 * 80 * 4)

            let bitmap = try XCTUnwrap(
                first.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)),
                "Could not inspect \(entry.id)"
            )
            for point in [
                NSPoint(x: 0, y: 0),
                NSPoint(x: bitmap.pixelsWide - 1, y: 0),
                NSPoint(x: 0, y: bitmap.pixelsHigh - 1),
                NSPoint(x: bitmap.pixelsWide - 1, y: bitmap.pixelsHigh - 1),
            ] {
                XCTAssertEqual(
                    bitmap.colorAt(x: Int(point.x), y: Int(point.y))?.alphaComponent ?? 1,
                    0,
                    accuracy: 0.001,
                    "\(entry.id) contains a custom tile/background"
                )
            }
        }
        XCTAssertEqual(store.resolutionAttemptCount, 0)
    }

    func testActionTemplateUsesOrderedPublicFallbackWithoutAddingAColorPalette() {
        _ = NSApplication.shared
        let icon = IconCache.actionTemplateIcon(
            symbolCandidates: ["broccoli.symbol.that.does.not.exist", "speaker"],
            accessibilityDescription: "Audio"
        )

        XCTAssertEqual(icon.size, NSSize(width: 40, height: 40))
        XCTAssertTrue(icon.isTemplate)
        XCTAssertLessThanOrEqual(IconCache.boundedImageCost(icon), 80 * 80 * 4)
    }

    func testResultRowUsesSemanticTintOnlyForTemplateIcons() throws {
        _ = NSApplication.shared
        let entry = try XCTUnwrap(ActionRegistry.definition(id: "audio.volumeUp")?.searchEntry)
        let result = RankedResult(entry: entry, score: 1_000)
        let actionIcon = IconCache(startsNativeIconResolution: false).image(for: entry)
        let row = ResultRowView()
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)

        for mode in LauncherAppearanceMode.allCases {
            var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
            preferences.mode = mode
            let theme = LauncherThemeController().descriptor(
                for: preferences,
                reducedTransparency: false,
                increasedContrast: false,
                resolvedSystemDark: mode == .dark
            )
            row.appearance = theme.appearance
            row.configure(
                result: result,
                icon: actionIcon,
                confirmation: false,
                row: 0,
                selected: false,
                theme: theme
            )
            XCTAssertNil(
                iconView.contentTintColor,
                "Unselected \(mode) action plates keep the drawn symbol color"
            )
            row.setSelected(true)
            XCTAssertNil(
                iconView.contentTintColor,
                "Selected \(mode) action plates stay dark instead of turning into the selection color"
            )
            XCTAssertFalse(iconView.allowsVibrancy, "A tinted plate would lose its dark background")
            XCTAssertTrue(
                iconView.wantsLayer,
                "The plate must draw above the selection instead of through HUD vibrancy"
            )
        }

        let fullColorIcon = NSImage(size: NSSize(width: 40, height: 40))
        fullColorIcon.isTemplate = false
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .minimal),
            reducedTransparency: false,
            increasedContrast: false
        )
        row.configure(
            result: result,
            icon: fullColorIcon,
            confirmation: false,
            row: 0,
            selected: true,
            theme: theme
        )
        XCTAssertNil(iconView.contentTintColor, "Full-color native icons must not be recolored")
        XCTAssertTrue(
            iconView.wantsLayer,
            "Native artwork must composite on its own layer over the HUD"
        )
        XCTAssertFalse(iconView.allowsVibrancy)
    }

    func testFileArtworkAndSymbolRowsUseTheMatchingCompositingPath() throws {
        _ = NSApplication.shared
        let cache = IconCache(startsNativeIconResolution: false)
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass),
            reducedTransparency: false,
            increasedContrast: false,
            resolvedSystemDark: true
        )
        let row = ResultRowView()
        row.appearance = theme.appearance
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)

        let file = SearchEntry(
            id: "file:/System/Library/CoreServices/Finder.app",
            kind: .file,
            title: "Finder",
            iconKey: "/System/Library/CoreServices/Finder.app",
            target: .file(path: "/System/Library/CoreServices/Finder.app", isDirectory: true)
        )
        let fileIcon = cache.image(for: file)
        XCTAssertFalse(fileIcon.isTemplate)
        XCTAssertGreaterThan(fileIcon.size.width, 0)
        row.configure(
            result: RankedResult(entry: file, score: 1),
            icon: fileIcon,
            confirmation: false,
            row: 1,
            selected: false,
            theme: theme
        )
        XCTAssertTrue(iconView.wantsLayer)
        XCTAssertFalse(iconView.allowsVibrancy)

        for kind in [SearchKind.action, .calculator, .clipboard] {
            let entry = symbolEntry(kind)
            let icon = cache.image(for: entry)
            XCTAssertTrue(icon.isTemplate, "\(kind) starts as a template symbol")
            row.configure(
                result: RankedResult(entry: entry, score: 1),
                icon: icon,
                confirmation: false,
                row: 0,
                selected: false,
                theme: theme
            )
            XCTAssertFalse(
                iconView.image?.isTemplate ?? true,
                "\(kind) is drawn on the shared Settings plate"
            )
            XCTAssertFalse(iconView.allowsVibrancy, "\(kind) plate must keep its own color")
            XCTAssertTrue(iconView.wantsLayer)
        }

        let status = symbolEntry(.status)
        let statusIcon = cache.image(for: status)
        XCTAssertTrue(statusIcon.isTemplate)
        row.configure(
            result: RankedResult(entry: status, score: 1),
            icon: statusIcon,
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        XCTAssertTrue(iconView.allowsVibrancy, "Status symbols stay on the vibrancy path")
        XCTAssertFalse(iconView.wantsLayer)
    }

    private func symbolEntry(_ kind: SearchKind) -> SearchEntry {
        switch kind {
        case .action:
            ActionRegistry.definition(id: "audio.volumeUp")!.searchEntry
        case .calculator:
            SearchEntry(id: "calculator", kind: .calculator, title: "Calculator", iconKey: "calculator", target: .none)
        case .clipboard:
            SearchEntry(id: "clipboard", kind: .clipboard, title: "Clipboard", iconKey: "clipboard", target: .none)
        case .status:
            SearchEntry(id: "status", kind: .status, title: "Searching", iconKey: "status:searching", target: .none)
        default:
            fatalError("not a symbol kind")
        }
    }

    func testSelectedSettingsRowKeepsNativePaneArtInsteadOfWhiteSymbol() throws {
        _ = NSApplication.shared
        let entry = SearchEntry(
            id: "setting:com.apple.Wallpaper-Settings.extension",
            kind: .systemSetting,
            title: "Wallpaper",
            iconKey: "setting:com.apple.Wallpaper-Settings.extension",
            target: .setting(
                route: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"
            )
        )
        let native = try XCTUnwrap(
            SystemSettingsNativeIconResolver.materializeIcon(
                at: URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/Wallpaper.appex"),
                context: IconRenderContext(appearance: .dark, pointSize: 50, backingScale: 2)
            )
        ).image
        XCTAssertFalse(native.isTemplate)

        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass),
            reducedTransparency: false,
            increasedContrast: false,
            resolvedSystemDark: true
        )
        let row = ResultRowView()
        row.appearance = theme.appearance
        row.configure(
            result: RankedResult(entry: entry, score: 1),
            icon: native,
            confirmation: false,
            row: 0,
            selected: true,
            theme: theme
        )
        row.backgroundStyle = .emphasized
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)

        XCTAssertEqual(iconView.cell?.backgroundStyle, .normal)
        XCTAssertNil(iconView.contentTintColor)
        XCTAssertFalse(iconView.allowsVibrancy)
        XCTAssertTrue(iconView.wantsLayer)
        XCTAssertFalse(iconView.image?.isTemplate ?? true)
        XCTAssertNotEqual(
            iconView.image?.tiffRepresentation,
            NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)?.tiffRepresentation
        )
        XCTAssertNotEqual(
            iconView.image?.tiffRepresentation,
            IconCache.actionTemplateIcon(
                symbolCandidates: ["photo.on.rectangle.angled", "gearshape"],
                accessibilityDescription: entry.title
            ).tiffRepresentation
        )
        let bitmap = try renderedMinimalIconBitmap(try XCTUnwrap(iconView.image))
        XCTAssertNotNil(nonTransparentBounds(in: bitmap), "Native Wallpaper pane art was flattened away")

        row.configure(
            result: RankedResult(entry: entry, score: 1),
            icon: native,
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.backgroundStyle = .normal
        XCTAssertFalse(iconView.allowsVibrancy)
        XCTAssertTrue(
            iconView.wantsLayer,
            "Unselected native icons must not draw into the row's transparent HUD layer"
        )
        XCTAssertNil(iconView.contentTintColor)
        XCTAssertEqual(iconView.cell?.backgroundStyle, .normal)
    }

    func testMinimalRowsBalanceNativeAndActionIconOpticalSizes() {
        XCTAssertEqual(
            ResultRowView.minimalIconCanvasSize(for: .application),
            LauncherMinimalMetrics.resultIconBox
        )
        XCTAssertEqual(
            ResultRowView.minimalIconCanvasSize(for: .action),
            LauncherMinimalMetrics.resultIconBox
        )
        XCTAssertEqual(
            ResultRowView.minimalIconCanvasSize(for: .clipboard),
            LauncherMinimalMetrics.resultIconBox
        )
        XCTAssertEqual(
            ResultRowView.minimalOpticalIconSize(for: .application),
            LauncherMinimalMetrics.resultIconBody
        )
        XCTAssertEqual(
            ResultRowView.minimalOpticalIconSize(for: .systemSetting),
            LauncherMinimalMetrics.resultIconBody
        )
        XCTAssertEqual(
            ResultRowView.minimalOpticalIconSize(for: .action),
            LauncherMinimalMetrics.resultIconBody
        )
        XCTAssertEqual(
            ResultRowView.minimalOpticalIconSize(for: .clipboard),
            LauncherMinimalMetrics.resultIconBody
        )
        XCTAssertEqual(
            ResultRowView.minimalIconCanvasSize(for: .file),
            ResultRowView.minimalIconCanvasSize(for: .application)
        )
        XCTAssertEqual(
            ResultRowView.minimalOpticalIconSize(for: .file),
            ResultRowView.minimalOpticalIconSize(for: .application)
        )
    }

    func testLiquidRowsUseNativeIconCanvasWithRequestedOpticalSizes() {
        XCTAssertEqual(
            ResultRowView.liquidIconSize(for: .application),
            LauncherLiquidGlassMetrics.resultIconSize
        )
        XCTAssertEqual(
            ResultRowView.liquidIconSize(for: .systemSetting),
            LauncherLiquidGlassMetrics.resultIconSize
        )
        XCTAssertEqual(
            ResultRowView.liquidIconSize(for: .action),
            LauncherLiquidGlassMetrics.resultIconSize
        )
        XCTAssertEqual(
            ResultRowView.liquidIconSize(for: .clipboard),
            LauncherLiquidGlassMetrics.resultIconSize
        )
        XCTAssertEqual(
            ResultRowView.liquidOpticalIconSize(for: .action),
            LauncherLiquidGlassMetrics.resultActionIconOpticalSize
        )
        XCTAssertEqual(
            ResultRowView.liquidOpticalIconSize(for: .clipboard),
            LauncherLiquidGlassMetrics.resultClipboardIconOpticalSize
        )
        XCTAssertEqual(
            ResultRowView.liquidDrawingCanvasSize(for: .action),
            LauncherLiquidGlassMetrics.resultIconSize
        )
        XCTAssertEqual(
            ResultRowView.liquidDrawingCanvasSize(for: .application),
            LauncherLiquidGlassMetrics.resultIconSize
        )
        // The reference interface's 36.5-point app-icon body comes from a 45-point canvas.
        XCTAssertEqual(LauncherLiquidGlassMetrics.resultIconSize, 45)
        XCTAssertEqual(LauncherLiquidGlassMetrics.resultActionIconOpticalSize, 30)
        XCTAssertEqual(LauncherLiquidGlassMetrics.resultClipboardIconOpticalSize, 48)
    }

    func testNoResultsUsesACentredSmallQuestionMarkAcrossEveryTheme() throws {
        _ = NSApplication.shared
        let entry = SearchEntry(
            id: "status:no-results",
            kind: .status,
            title: "No results",
            subtitle: "Try a different search",
            iconKey: "status:no-results",
            target: .none
        )
        let cache = IconCache(startsNativeIconResolution: false)
        let icon = cache.image(for: entry)
        XCTAssertEqual(icon.accessibilityDescription, "No results")

        for design in LauncherDesign.allCases {
            let theme = LauncherThemeController().descriptor(
                for: .defaults(design: design),
                reducedTransparency: false,
                increasedContrast: false
            )
            let row = ResultRowView()
            row.frame = NSRect(x: 0, y: 0, width: theme.width, height: theme.rowHeight)
            row.configure(
                result: RankedResult(entry: entry, score: 0),
                icon: icon,
                confirmation: false,
                row: 0,
                selected: false,
                theme: theme
            )
            row.layoutSubtreeIfNeeded()
            let imageView = try XCTUnwrap(
                row.subviews.compactMap { $0 as? NSImageView }.first
            )
            XCTAssertEqual(
                imageView.frame.size,
                NSSize(
                    width: ResultRowView.statusIconSize,
                    height: ResultRowView.statusIconSize
                ),
                design.title
            )
        }
    }

    func testLiquidCalculatorIncompleteStatusUsesCompactIcon() throws {
        _ = NSApplication.shared
        let entry = SearchEntry(
            id: "status:calculator-incomplete",
            kind: .status,
            title: "Continue typing",
            iconKey: "calculator",
            target: .none
        )
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass),
            reducedTransparency: false,
            increasedContrast: false
        )
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: theme.width, height: theme.rowHeight)
        row.configure(
            result: RankedResult(entry: entry, score: 0),
            icon: IconCache(startsNativeIconResolution: false).image(for: entry),
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.layoutSubtreeIfNeeded()

        let imageView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertEqual(
            imageView.frame.size,
            NSSize(width: ResultRowView.statusIconSize, height: ResultRowView.statusIconSize)
        )
    }

    func testLiquidRowNormalizationChangesVisibleSymbolSizeWithoutMovingText() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass),
            reducedTransparency: false,
            increasedContrast: false
        )
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: 540, height: 56)
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
        let titleLabel = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first)
        let cache = IconCache(startsNativeIconResolution: false)
        let actionEntry = try XCTUnwrap(
            ActionRegistry.definition(id: "window.leftHalf")?.searchEntry
        )

        row.configure(
            result: RankedResult(entry: actionEntry, score: 1),
            icon: cache.image(for: actionEntry),
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.layoutSubtreeIfNeeded()
        let actionFrame = iconView.frame
        let actionTitleX = titleLabel.frame.minX
        let actionBitmap = try renderedMinimalIconBitmap(try XCTUnwrap(iconView.image))
        let actionBounds = try XCTUnwrap(nonTransparentBounds(in: actionBitmap))

        let logoutEntry = try XCTUnwrap(
            ActionRegistry.definition(id: "power.logout")?.searchEntry
        )
        row.configure(
            result: RankedResult(entry: logoutEntry, score: 1),
            icon: cache.image(for: logoutEntry),
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.layoutSubtreeIfNeeded()
        let logoutFrame = iconView.frame
        XCTAssertEqual(logoutFrame.midX, actionFrame.midX, accuracy: 0.001)
        XCTAssertEqual(titleLabel.frame.minX, actionTitleX, accuracy: 0.001)

        let clipboardEntry = SearchEntry(
            id: "clipboard:command",
            kind: .clipboard,
            title: "Clipboard History",
            iconKey: "clipboard:command",
            target: .clipboardCommand
        )
        row.configure(
            result: RankedResult(entry: clipboardEntry, score: 1),
            icon: cache.image(for: clipboardEntry),
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.layoutSubtreeIfNeeded()
        let clipboardFrame = iconView.frame
        let clipboardBitmap = try renderedMinimalIconBitmap(try XCTUnwrap(iconView.image))
        let clipboardBounds = try XCTUnwrap(nonTransparentBounds(in: clipboardBitmap))

        XCTAssertEqual(actionFrame.size, NSSize(width: 45, height: 45))
        XCTAssertEqual(clipboardFrame.size, NSSize(width: 45, height: 45))
        XCTAssertEqual(
            actionFrame.midX,
            clipboardFrame.midX,
            accuracy: 0.001,
            "Every Liquid icon must stay centred in the shared icon column"
        )
        XCTAssertEqual(
            max(actionBounds.width, actionBounds.height),
            LauncherLiquidGlassMetrics.resultIconBody * 2,
            accuracy: 2
        )
        XCTAssertEqual(
            max(clipboardBounds.width, clipboardBounds.height),
            max(actionBounds.width, actionBounds.height),
            accuracy: 2,
            "Action and clipboard symbols share one Settings plate"
        )
        XCTAssertEqual(titleLabel.frame.minX, actionTitleX, accuracy: 0.001)
    }

    func testMinimalClipboardSymbolKeepsItsBottomStroke() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .minimal),
            reducedTransparency: false,
            increasedContrast: false,
            resolvedSystemDark: true
        )
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: 540, height: 50)
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
        let entry = SearchEntry(
            id: "command:clipboard",
            kind: .clipboard,
            title: "Clipboard History",
            iconKey: "clipboard:command",
            target: .clipboardCommand
        )
        row.configure(
            result: RankedResult(entry: entry, score: 1),
            icon: IconCache(startsNativeIconResolution: false).image(for: entry),
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        let bitmap = try renderedMinimalIconBitmap(try XCTUnwrap(iconView.image))
        let bounds = try XCTUnwrap(nonTransparentBounds(in: bitmap))
        XCTAssertGreaterThan(bounds.minY, 2)
        XCTAssertLessThan(bounds.maxY, CGFloat(bitmap.pixelsHigh - 2))
        var ink: CGFloat = 0
        var weightedX: CGFloat = 0
        var weightedY: CGFloat = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let weight = max(0, min(color.redComponent, color.greenComponent, color.blueComponent) - 0.2) * color.alphaComponent
                ink += weight
                weightedX += (CGFloat(x) + 0.5) * weight
                weightedY += (CGFloat(y) + 0.5) * weight
            }
        }
        XCTAssertGreaterThan(ink, 0)
        XCTAssertEqual(weightedX / ink, CGFloat(bitmap.pixelsWide) / 2, accuracy: 0.65,
                       "Clipboard ink must be optically centered horizontally inside its plate")
        XCTAssertEqual(weightedY / ink, CGFloat(bitmap.pixelsHigh) / 2, accuracy: 0.65,
                       "Clipboard ink must be optically centered vertically inside its plate")
    }

    func testMinimalActionSymbolSitsOnTheSettingsPlate() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .minimal),
            reducedTransparency: false,
            increasedContrast: false,
            resolvedSystemDark: true
        )
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: 540, height: theme.rowHeight)
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
        let entry = try XCTUnwrap(ActionRegistry.definition(id: "window.leftHalf")?.searchEntry)
        row.configure(
            result: RankedResult(entry: entry, score: 1),
            icon: IconCache(startsNativeIconResolution: false).image(for: entry),
            confirmation: false,
            row: 0,
            selected: true,
            theme: theme
        )
        let image = try XCTUnwrap(iconView.image)
        XCTAssertFalse(image.isTemplate, "The plate must keep its color on the blue selection")
        let bitmap = try renderedMinimalIconBitmap(image)
        let scale = CGFloat(bitmap.pixelsWide) / image.size.width
        let tile = LauncherMinimalMetrics.resultIconBody
        let plateX = Int((((image.size.width - tile) / 2) + 2) * scale)
        let plateY = Int(image.size.height / 2 * scale)
        let plate = try XCTUnwrap(bitmap.colorAt(x: plateX, y: plateY)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(plate.redComponent, 0.2)
        XCTAssertLessThan(plate.greenComponent, 0.2)
        XCTAssertLessThan(plate.blueComponent, 0.2)
        XCTAssertGreaterThan(plate.alphaComponent, 0.9)
        let bounds = try XCTUnwrap(nonTransparentBounds(in: bitmap))
        XCTAssertEqual(bounds.height, tile * scale, accuracy: 2)
        XCTAssertEqual(bounds.width, tile * scale, accuracy: 2)
    }

    func testLiquidActionSymbolUsesTheSameSettingsPlate() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass),
            reducedTransparency: false,
            increasedContrast: false,
            resolvedSystemDark: true
        )
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: 640, height: theme.rowHeight)
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
        let entry = try XCTUnwrap(ActionRegistry.definition(id: "window.leftHalf")?.searchEntry)
        row.configure(
            result: RankedResult(entry: entry, score: 1),
            icon: IconCache(startsNativeIconResolution: false).image(for: entry),
            confirmation: false,
            row: 0,
            selected: true,
            theme: theme
        )
        let image = try XCTUnwrap(iconView.image)
        XCTAssertFalse(image.isTemplate, "The plate must keep its color on the blue selection")
        XCTAssertEqual(image.size, NSSize(width: 45, height: 45))
        let bitmap = try renderedMinimalIconBitmap(image)
        let scale = CGFloat(bitmap.pixelsWide) / image.size.width
        let tile = LauncherLiquidGlassMetrics.resultIconBody
        let plateX = Int((((image.size.width - tile) / 2) + 2) * scale)
        let plateY = Int(image.size.height / 2 * scale)
        let plate = try XCTUnwrap(bitmap.colorAt(x: plateX, y: plateY)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(plate.redComponent, 0.2)
        XCTAssertLessThan(plate.greenComponent, 0.2)
        XCTAssertLessThan(plate.blueComponent, 0.2)
        XCTAssertGreaterThan(plate.alphaComponent, 0.9)
        let bounds = try XCTUnwrap(nonTransparentBounds(in: bitmap))
        XCTAssertEqual(bounds.height, tile * scale, accuracy: 2)
        XCTAssertEqual(bounds.width, tile * scale, accuracy: 2)
    }

    func testMinimalRowNormalizationRendersTheRequestedNativeAndActionPixelBounds() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .minimal),
            reducedTransparency: false,
            increasedContrast: false
        )
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: 540, height: 50)
        let iconView = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
        let titleLabel = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first)
        let applicationEntry = SearchEntry(
            id: "test:application",
            kind: .application,
            title: "Application",
            target: .application(path: "/Applications/Test.app", bundleIdentifier: nil)
        )
        let solidNativeIcon = NSImage(
            size: NSSize(width: 40, height: 40),
            flipped: false
        ) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }

        row.configure(
            result: RankedResult(entry: applicationEntry, score: 1),
            icon: solidNativeIcon,
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.layoutSubtreeIfNeeded()
        let nativeIconFrame = iconView.frame
        let nativeTitleX = titleLabel.frame.minX
        let nativeBitmap = try renderedMinimalIconBitmap(
            try XCTUnwrap(iconView.image)
        )
        let nativeBounds = try XCTUnwrap(nonTransparentBounds(in: nativeBitmap))

        let actionEntry = try XCTUnwrap(
            ActionRegistry.definition(id: "window.leftHalf")?.searchEntry
        )
        row.configure(
            result: RankedResult(entry: actionEntry, score: 1),
            icon: IconCache(startsNativeIconResolution: false).image(for: actionEntry),
            confirmation: false,
            row: 0,
            selected: false,
            theme: theme
        )
        row.layoutSubtreeIfNeeded()
        let actionIconFrame = iconView.frame
        let actionBitmap = try renderedMinimalIconBitmap(
            try XCTUnwrap(iconView.image)
        )
        let actionBounds = try XCTUnwrap(nonTransparentBounds(in: actionBitmap))

        XCTAssertEqual(
            nativeBounds.height,
            LauncherMinimalMetrics.resultIconBody * 2,
            accuracy: 2
        )
        XCTAssertEqual(
            actionBounds.height,
            LauncherMinimalMetrics.resultIconBody * 2,
            accuracy: 3
        )
        XCTAssertGreaterThan(actionBounds.minY, 1)
        XCTAssertLessThan(actionBounds.maxY, CGFloat(actionBitmap.pixelsHigh - 1))
        XCTAssertEqual(
            nativeIconFrame.size,
            NSSize(
                width: LauncherMinimalMetrics.resultIconBox,
                height: LauncherMinimalMetrics.resultIconBox
            )
        )
        XCTAssertEqual(actionIconFrame.size, nativeIconFrame.size)
        XCTAssertEqual(nativeIconFrame.midX, actionIconFrame.midX, accuracy: 0.001)
        XCTAssertEqual(titleLabel.frame.minX, nativeTitleX, accuracy: 0.001)
        XCTAssertGreaterThan(
            actionBounds.minY,
            1,
            "The window symbol keeps its bottom stroke inside the shared icon box"
        )
    }

    func testPublicBluetoothTemplateIsAvailableForSettingsBadge() {
        _ = NSApplication.shared
        let bluetooth = NSImage(named: NSImage.bluetoothTemplateName)

        XCTAssertNotNil(bluetooth)
        XCTAssertEqual(bluetooth?.isTemplate, true)
    }

    func testFolderReceivesNativeWorkspaceIconWithoutThumbnailUpgrade() async throws {
        _ = NSApplication.shared
        let folderURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliIconCacheTests-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folderURL,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folderURL) }

        let entry = SearchEntry(
            id: "file:\(folderURL.path)",
            kind: .file,
            title: folderURL.lastPathComponent,
            iconKey: folderURL.path,
            target: .file(path: folderURL.path, isDirectory: true)
        )
        let cache = IconCache()
        let loaded = expectation(description: "Native folder icon loaded")
        var callbackCount = 0
        cache.onIconLoaded = { key in
            guard key == folderURL.path else { return }
            callbackCount += 1
            loaded.fulfill()
        }

        _ = cache.image(for: entry)
        await fulfillment(of: [loaded], timeout: 3)

        let cached = cache.image(for: entry)
        XCTAssertEqual(cached.size, NSSize(width: 40, height: 40))

        // Directories intentionally stop at the native Finder icon instead of being replaced
        // later by a Quick Look representation.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(callbackCount, 1)
    }

    private func assertTransparentCorners(_ icon: NSImage, message: String) throws {
        let bitmap = try XCTUnwrap(
            icon.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)),
            "Could not inspect icon corners"
        )
        for point in [
            NSPoint(x: 0, y: 0),
            NSPoint(x: bitmap.pixelsWide - 1, y: 0),
            NSPoint(x: 0, y: bitmap.pixelsHigh - 1),
            NSPoint(x: bitmap.pixelsWide - 1, y: bitmap.pixelsHigh - 1),
        ] {
            XCTAssertEqual(
                bitmap.colorAt(x: Int(point.x), y: Int(point.y))?.alphaComponent ?? 1,
                0,
                accuracy: 0.001,
                message
            )
        }
    }

    private func pixelData(_ icon: MaterializedSystemSettingsIcon) -> Data {
        let bitmap = icon.image.representations.first as! NSBitmapImageRep
        return Data(
            bytes: bitmap.bitmapData!,
            count: bitmap.bytesPerRow * bitmap.pixelsHigh
        )
    }

    private func nonTransparentBounds(in bitmap: NSBitmapImageRep) -> NSRect? {
        var minimumX = bitmap.pixelsWide
        var minimumY = bitmap.pixelsHigh
        var maximumX = -1
        var maximumY = -1

        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 else {
                    continue
                }
                minimumX = min(minimumX, x)
                minimumY = min(minimumY, y)
                maximumX = max(maximumX, x)
                maximumY = max(maximumY, y)
            }
        }
        guard maximumX >= minimumX, maximumY >= minimumY else { return nil }
        return NSRect(
            x: minimumX,
            y: minimumY,
            width: maximumX - minimumX + 1,
            height: maximumY - minimumY + 1
        )
    }

    private func renderedMinimalIconBitmap(_ image: NSImage) throws -> NSBitmapImageRep {
        let pixelsWide = Int(image.size.width * 2)
        let pixelsHigh = Int(image.size.height * 2)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: bitmap.size).fill()
        image.draw(
            in: NSRect(origin: .zero, size: bitmap.size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }
}

private final class RetryingSettingsIndexBuilder: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var callCount: Int {
        lock.withLock { calls }
    }

    func build(roots: [URL]) -> [String: URL] {
        lock.withLock {
            calls += 1
            guard calls > 1 else { return [:] }
            return [
                "com.example.Settings.extension": URL(
                    fileURLWithPath: "/System/example.appex"
                ),
            ]
        }
    }
}
