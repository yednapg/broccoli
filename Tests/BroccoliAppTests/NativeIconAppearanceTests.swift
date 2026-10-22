import AppKit
import BroccoliCore
import CryptoKit
import Synchronization
import XCTest
@testable import BroccoliApp

@MainActor
final class NativeIconAppearanceTests: XCTestCase {
    func testDarkAlwaysReplacesStaleLightArtworkAndSurvivesMacOSAppearanceChanges() async throws {
        _ = NSApplication.shared
        func artwork(_ color: NSColor) throws -> MaterializedSystemSettingsIcon {
            let image = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
                color.setFill()
                rect.fill()
                return true
            }
            return try XCTUnwrap(SystemSettingsNativeIconResolver.materializeImage(image, pointSize: 40, backingScale: 2))
        }
        let lightIcon = try artwork(.white)
        let darkIcon = try artwork(.black)
        let darkAlways = Mutex(false)
        let calls = Mutex(0)
        let cache = IconCache(startsNativeIconResolution: false, applicationIconOperation: { _, _ in
            calls.withLock { $0 += 1 }
            return darkAlways.withLock { $0 } ? darkIcon : lightIcon
        })
        let entry = LauncherPreviewFixture.standard.results[0].entry
        let staleContext = IconRenderContext(appearance: .light, nativeAppearance: UUID())
        let oldLoaded = expectation(description: "Old Light artwork cached")
        cache.onNativeIconLoaded = { _, _ in oldLoaded.fulfill() }
        _ = cache.image(for: entry, context: staleContext)
        await fulfillment(of: [oldLoaded], timeout: 5)
        XCTAssertTrue(cache.image(for: entry, context: staleContext) === lightIcon.image)

        darkAlways.withLock { $0 = true }
        let darkAlwaysGeneration = UUID()
        for macOSAppearance in [LauncherPreviewResolvedAppearance.light, .dark] {
            let environment = LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false,
                resolvedAppearance: macOSAppearance, nativeIconAppearance: darkAlwaysGeneration)
            let context = environment.iconContext(mode: .system, pointSize: 40)
            if macOSAppearance == .light {
                let loaded = expectation(description: "Native Dark Always artwork in Light macOS")
                cache.onNativeIconLoaded = { _, _ in loaded.fulfill() }
                _ = cache.image(for: entry, context: context)
                await fulfillment(of: [loaded], timeout: 5)
            } else {
                cache.onNativeIconLoaded = { _, _ in XCTFail("Aqua/Dark Aqua must not reload unchanged native artwork") }
            }
            XCTAssertTrue(cache.image(for: entry, context: context) === darkIcon.image,
                          "Changing macOS interface appearance must not restore the stale Light rendition")
        }
        XCTAssertEqual(calls.withLock { $0 }, 2, "Only the icon-style change may re-materialize the icon")
    }

    func testWarmedLauncherIconsDoNotReloadAfterExpansionOrInterfaceChanges() async throws {
        _ = NSApplication.shared
        for design in LauncherDesign.allCases {
            let source = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
                NSColor.black.setFill()
                rect.fill()
                return true
            }
            let icon = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeImage(source, pointSize: 34, backingScale: 2))
            let calls = Mutex(0)
            let cache = IconCache(startsNativeIconResolution: false, applicationIconOperation: { _, _ in
                calls.withLock { $0 += 1 }
                return icon
            })
            let entries = (0..<9).map { index in
                let path = "/Applications/Fixture-\(index).app"
                return SearchEntry(id: path, kind: .application, title: "Fixture \(index)", iconKey: path,
                                   target: .application(path: path, bundleIdentifier: nil))
            }
            let results = entries.map { RankedResult(entry: $0, score: 500) }
            let style = UUID()
            var environment = LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false,
                resolvedAppearance: .dark, backingScale: 2, nativeIconAppearance: style)
            let preferences = LauncherAppearancePreferences.defaults(design: design)
            let context = LauncherThemeController().descriptor(for: preferences, environment: environment).iconContext
            let warmed = expectation(description: "All nine catalog icons warmed")
            warmed.expectedFulfillmentCount = entries.count
            cache.onNativeIconLoaded = { _, _ in warmed.fulfill() }
            cache.prewarm(entries, context: context)
            await fulfillment(of: [warmed], timeout: 5)
            XCTAssertEqual(calls.withLock { $0 }, entries.count)
            cache.onNativeIconLoaded = { _, _ in XCTFail("A cached launcher icon reloaded after expansion") }
            let panel = LauncherPanelController(environmentProvider: { environment },
                expansionAnimationDuration: { 0 }, iconCache: cache)
            defer { panel.dismiss(notify: false) }
            for appearance in [LauncherPreviewResolvedAppearance.dark, .light, .dark, .light] {
                environment = LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false,
                    resolvedAppearance: appearance, backingScale: 2, nativeIconAppearance: style)
                panel.applyAppearance(preferences, force: true)
                panel.showForAutomatedTests()
                panel.setMode(.main, initialQuery: "fixture")
                panel.apply(results)
                panel.prepareIcons(for: entries)
                panel.refreshDisplayedNativeIcons()
                for entry in entries {
                    let current = LauncherThemeController().descriptor(for: preferences, environment: environment).iconContext
                    XCTAssertTrue(cache.image(for: entry, context: current) === icon.image,
                                  "Warm artwork must be available synchronously as the panel expands")
                }
                panel.dismiss(notify: false)
            }
            let preview = LauncherPreviewIconProvider(iconCache: cache)
            let current = LauncherThemeController().descriptor(for: preferences, environment: environment).iconContext
            preview.prepare(entries, context: current)
            for _ in 0..<10 { preview.refreshPreparedIcons() }
            // Give every coalesced refresh and worker enough time to expose a delayed reload.
            try await Task.sleep(for: .seconds(2))
            XCTAssertEqual(calls.withLock { $0 }, entries.count,
                           "Reopening and changing interface appearance must start zero additional native loads")
        }
    }

    func testStableRenditionReusesPersistedGenerationAndStyleChangesInvalidateIt() async throws {
        _ = NSApplication.shared
        let style = Mutex<String?>("dark-always")
        var published: [String] = []
        let savedIdentity = UUID()
        let savedToken = "dark-always|" + savedIdentity.uuidString
        let monitor = NativeIconAppearance(token: savedToken, sample: { _ in
            style.withLock { $0 }
        }, didChange: { published.append($0) })
        monitor.refresh()
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertEqual(monitor.token, savedToken)
        XCTAssertEqual(monitor.identity, savedIdentity)
        XCTAssertTrue(published.isEmpty, "An unchanged native icon must reuse disk and memory artwork")

        style.withLock { $0 = "tinted" }
        monitor.refresh()
        try await waitUntil { !monitor.isRefreshing }
        let tinted = monitor.token
        XCTAssertTrue(tinted.hasPrefix("tinted|"))
        style.withLock { $0 = "dark-always" }
        monitor.refresh()
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertTrue(monitor.token.hasPrefix("dark-always|"))
        XCTAssertNotEqual(monitor.identity, savedIdentity,
                          "Late requests from the earlier style must not poison the new generation")
        XCTAssertEqual(published.count, 2)

        style.withLock { $0 = nil }
        monitor.refresh()
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertEqual(published.count, 2, "A failed probe must not invalidate known artwork")
    }

    func testRefreshBurstsCoalesceAndDoNotPublishAnOutdatedSample() async throws {
        _ = NSApplication.shared
        let calls = Mutex(0)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        var published: [String] = []
        let monitor = NativeIconAppearance(token: "initial", sample: { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            if call == 1 {
                _ = gate.wait(timeout: .now() + 5)
                return "outdated"
            }
            return "latest"
        }, didChange: { published.append($0) })
        monitor.refresh()
        try await waitUntil { calls.withLock { $0 == 1 } }
        for _ in 0..<10 { monitor.refresh() }
        gate.signal()
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertEqual(calls.withLock { $0 }, 2)
        XCTAssertEqual(published.count, 1)
        XCTAssertTrue(monitor.token.hasPrefix("latest|"))
    }

    func testWorkspaceStyleEventsRefreshNativeArtworkWithoutAnInterfaceChange() async throws {
        _ = NSApplication.shared
        let center = NotificationCenter()
        let style = Mutex("tinted")
        let calls = Mutex(0)
        let originalIdentity = UUID()
        var published: [String] = []
        let monitor = NativeIconAppearance(token: "tinted|" + originalIdentity.uuidString, sample: { _ in
            calls.withLock { $0 += 1 }
            return style.withLock { $0 }
        }, didChange: { published.append($0) })
        monitor.observeWorkspaceChanges(in: center)
        monitor.observeWorkspaceChanges(in: center)
        let appearance = NSApp.effectiveAppearance
        style.withLock { $0 = "dark-always" }
        // The interface remains unchanged; only the native icon-style event arrives.
        for _ in 0..<10 {
            center.post(name: NativeIconAppearance.workspaceAppearanceDidChangeNotification, object: nil)
        }
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertTrue(NSApp.effectiveAppearance === appearance)
        XCTAssertEqual(calls.withLock { $0 }, 1, "A burst and repeated registration produce one sample")
        XCTAssertEqual(published.count, 1)
        XCTAssertTrue(monitor.token.hasPrefix("dark-always|"))
        XCTAssertNotEqual(monitor.identity, originalIdentity)

        let darkIdentity = monitor.identity
        center.post(name: NativeIconAppearance.workspaceAppearanceDidChangeNotification, object: nil)
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertEqual(calls.withLock { $0 }, 2)
        XCTAssertEqual(published.count, 1, "An unchanged rendition must retain warmed artwork")
        XCTAssertEqual(monitor.identity, darkIdentity)

        let replacementCenter = NotificationCenter()
        monitor.observeWorkspaceChanges(in: replacementCenter)
        center.post(name: NativeIconAppearance.workspaceAppearanceDidChangeNotification, object: nil)
        XCTAssertFalse(monitor.isRefreshing, "Replacing the center must remove the old observer")
        replacementCenter.post(name: NativeIconAppearance.workspaceAppearanceDidChangeNotification, object: nil)
        try await waitUntil { !monitor.isRefreshing }
        XCTAssertEqual(calls.withLock { $0 }, 3)
        XCTAssertEqual(published.count, 1)
    }

    func testNativeStyleSeparatesAllCachesWithoutChangingInterfaceAppearance() throws {
        let path = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let environments = ["default", "dark-always", "clear", "tinted"].map { _ in
            LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false,
                resolvedAppearance: .light, nativeIconAppearance: UUID())
        }
        let contexts = environments.map { $0.iconContext(mode: .system, pointSize: 45) }
        XCTAssertTrue(contexts.allSatisfy { $0.appearance == .light })
        XCTAssertEqual(Set(contexts.map { $0.cacheKey(for: path.path) }).count, 4)
        XCTAssertEqual(Set(contexts.map { $0.cacheKey(for: path.path).thumbnailKey }).count, 4)
        let diskKeys = try contexts.map { try XCTUnwrap(NativeIconDiskCache.key(forFileAt: path, context: $0)) }
        XCTAssertEqual(Set(diskKeys.map(\.fileName)).count, 4)
        XCTAssertEqual(Set(contexts.map {
            NativeIconDiskCache.key(forContentTypeIdentifier: "public.folder", context: $0).fileName
        }).count, 4)
        for mode in [LauncherAppearanceMode.system, .light, .dark] {
            let keys = environments.map { LauncherPreviewCacheKey(design: .liquidGlass, appearance: mode, environment: $0) }
            XCTAssertEqual(Set(keys).count, 4, "Previews must refresh even when only icon style changes")
            for (environment, key) in zip(environments, keys) {
                var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
                preferences.mode = mode
                XCTAssertEqual(LauncherThemeController().descriptor(for: preferences, environment: environment).iconContext,
                               key.iconContext)
            }
        }
        let style = UUID()
        let light = IconRenderContext(appearance: .light, nativeAppearance: style)
        let dark = IconRenderContext(appearance: .dark, nativeAppearance: style)
        XCTAssertEqual(light.cacheKey(for: path.path), dark.cacheKey(for: path.path))
        XCTAssertEqual(light.cacheKey(for: path.path).thumbnailKey, dark.cacheKey(for: path.path).thumbnailKey)
        XCTAssertEqual(NativeIconDiskCache.key(forFileAt: path, context: light),
                       NativeIconDiskCache.key(forFileAt: path, context: dark))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), "Native icon appearance refresh did not finish")
    }

    func testDiskCachePrunesRepeatedStyleGenerationsWithinOneProcess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = NativeIconDiskCache(directory: directory, entryLimit: 3, pruneInterval: 1)
        let source = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
            NSColor.blue.setFill()
            rect.fill()
            return true
        }
        let icon = try XCTUnwrap(SystemSettingsNativeIconResolver.materializeImage(source, pointSize: 40, backingScale: 1))
        var lastKey: NativeIconDiskCacheKey?
        for _ in 0..<10 {
            let context = IconRenderContext(appearance: .light, backingScale: 1, nativeAppearance: UUID())
            let key = NativeIconDiskCache.key(forContentTypeIdentifier: "public.folder", context: context)
            disk.store(icon, for: key)
            lastKey = key
            XCTAssertLessThanOrEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 3)
        }
        XCTAssertNotNil(disk.icon(for: try XCTUnwrap(lastKey), pointSize: 40))
    }

    func testLegacyArtworkRemainsReadableWithoutBeingReusedForAWitnessedStyle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = NativeIconDiskCache(directory: directory)
        let context = IconRenderContext(appearance: .light)
        let key = NativeIconDiskCache.key(forContentTypeIdentifier: "public.folder", context: context)
        // The historical on-disk format, before independent native icon styles existed.
        let oldDescriptor = [key.source, key.validityToken, NativeIconDiskCache.operatingSystemToken,
            "light", "standard", "40.00", "2.00"].joined(separator: "|")
        let oldName = SHA256.hash(data: Data(oldDescriptor.utf8)).map { String(format: "%02x", $0) }.joined() + ".png"
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 80,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.bitmapData?.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(oldName))
        XCTAssertNotNil(disk.icon(for: key, pointSize: 40))
        let witnessed = NativeIconDiskCache.key(forContentTypeIdentifier: "public.folder",
            context: IconRenderContext(appearance: .light, nativeAppearance: UUID()))
        XCTAssertNil(disk.icon(for: witnessed, pointSize: 40), "A new icon style must not reuse stale legacy artwork")
    }
}
