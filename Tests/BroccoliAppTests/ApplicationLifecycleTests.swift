import AppKit
import Carbon
import XCTest
@testable import BroccoliApp

@MainActor
final class ApplicationLifecycleTests: XCTestCase {
    func testBackgroundLaunchStaysQuiet() {
        for loginLaunch in [false, true] {
            for additionalArguments in [[], ["--show-settings"], ["--show-launcher"]] {
                XCTAssertEqual(
                    ApplicationLaunchRouter.presentation(
                        arguments: ["/Applications/Broccoli.app", "--background"] + additionalArguments,
                        launchedAsLoginItem: loginLaunch),
                    .none,
                    "A background install must never activate Settings or the launcher")
            }
        }
    }

    func testHandLaunchOpensSettingsAndLoginLaunchStaysQuiet() {
        XCTAssertEqual(
            ApplicationLaunchRouter.presentation(arguments: ["/Applications/Broccoli.app"], launchedAsLoginItem: false),
            .settings
        )
        XCTAssertEqual(
            ApplicationLaunchRouter.presentation(arguments: ["/Applications/Broccoli.app"], launchedAsLoginItem: true),
            .none
        )
        XCTAssertEqual(
            ApplicationLaunchRouter.presentation(
                arguments: ["/Applications/Broccoli.app", "--show-launcher"],
                launchedAsLoginItem: true
            ),
            .launcher
        )
        XCTAssertEqual(
            ApplicationLaunchRouter.presentation(
                arguments: ["/Applications/Broccoli.app", "--show-settings"],
                launchedAsLoginItem: true
            ),
            .settings
        )
    }

    func testSpotlightSetupOnlyRecognizesInstalledAppBundles() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let directories = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                           home.appendingPathComponent("Applications")]
        for (path, expected) in [
            ("/Applications/Broccoli Develop.app", true),
            ("/Applications/Utilities/Broccoli Develop.app", true),
            ("/Users/tester/Applications/Broccoli Develop.app", true),
            ("/Applications Preview/Broccoli Develop.app", false),
            ("/Users/tester/Downloads/Broccoli Develop.app", false),
            ("/Applications/Broccoli Develop.app/Contents/MacOS/Broccoli", false),
        ] {
            XCTAssertEqual(ApplicationLaunchRouter.isInstalled(
                bundleURL: URL(fileURLWithPath: path), applicationsDirectories: directories
            ), expected, path)
        }
    }

    func testSpotlightOfferIsRememberedWithoutSavingTheDefaultShortcut() throws {
        let suite = "Broccoli.SpotlightOffer.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fresh = AppPreferences(defaults: defaults, distribution: .develop)
        XCTAssertTrue(fresh.shouldOfferSpotlightShortcutSetup)
        fresh.markSpotlightShortcutSetupPresented()
        XCTAssertFalse(fresh.shouldOfferSpotlightShortcutSetup)
        let reopened = AppPreferences(defaults: defaults, distribution: .develop)
        XCTAssertFalse(reopened.shouldOfferSpotlightShortcutSetup)
        XCTAssertEqual(reopened.hotKey, AppDistribution.develop.defaultLauncherShortcut)
        XCTAssertNil(defaults.object(forKey: "shortcut.configuration"))
    }

    func testSavedShortcutSkipsTheAutomaticSpotlightOffer() throws {
        let suite = "Broccoli.SavedSpotlightShortcut.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults, distribution: .develop)
        preferences.hotKey = .commandShiftSpace
        let reopened = AppPreferences(defaults: defaults, distribution: .develop)
        XCTAssertEqual(reopened.hotKey, .commandShiftSpace)
        XCTAssertFalse(reopened.shouldOfferSpotlightShortcutSetup)
    }

    func testLauncherCommandSpaceRequiresAnExclusiveBindingAndAFreeSystemShortcut() throws {
        let reserved = MacOSReservedShortcuts.resolve(symbolicHotKeys: nil)
        XCTAssertThrowsError(try GlobalHotKey.launcherRegistrationOptions(for: .commandSpace, reserved: reserved)) {
            XCTAssertEqual($0.localizedDescription, "macOS uses Command-Space for System Search.")
        }
        XCTAssertEqual(try GlobalHotKey.launcherRegistrationOptions(for: .commandShiftSpace, reserved: reserved),
                       OptionBits(kEventHotKeyNoOptions))

        let reassigned = MacOSReservedShortcuts.resolve(symbolicHotKeys: [
            "64": ["enabled": true, "value": ["parameters": [32, Int(kVK_Space), 1 << 19]]],
        ])
        XCTAssertEqual(try GlobalHotKey.launcherRegistrationOptions(for: .commandSpace, reserved: reassigned),
                       OptionBits(kEventHotKeyExclusive))
    }

    func testLoginItemLaunchIsTheOpenEventThatCarriesTheLoginParameter() {
        let launch = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        XCTAssertFalse(ApplicationLaunchRouter.launchedAsLoginItem(launch))
        XCTAssertFalse(ApplicationLaunchRouter.launchedAsLoginItem(nil))

        launch.setParam(
            NSAppleEventDescriptor(boolean: true),
            forKeyword: keyAELaunchedAsLogInItem
        )
        XCTAssertTrue(ApplicationLaunchRouter.launchedAsLoginItem(launch))

        let reopen = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        reopen.setParam(
            NSAppleEventDescriptor(boolean: true),
            forKeyword: keyAELaunchedAsLogInItem
        )
        XCTAssertFalse(
            ApplicationLaunchRouter.launchedAsLoginItem(reopen),
            "A reopen is someone opening Broccoli again, which shows Settings"
        )
    }

    func testLoginItemLaunchRecognizesTheMarkerMacOSSendsAtLogin() {
        func openEvent(propertyData: OSType) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass),
                eventID: AEEventID(kAEOpenApplication),
                targetDescriptor: nil,
                returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID)
            )
            event.setParam(NSAppleEventDescriptor(enumCode: propertyData), forKeyword: keyAEPropData)
            return event
        }

        let login = openEvent(propertyData: OSType(keyAELaunchedAsLogInItem))
        XCTAssertTrue(ApplicationLaunchRouter.launchedAsLoginItem(login))
        XCTAssertEqual(
            ApplicationLaunchRouter.presentation(
                arguments: ["/Applications/Broccoli.app"],
                launchedAsLoginItem: ApplicationLaunchRouter.launchedAsLoginItem(login)
            ),
            .none,
            "Signing in must not open Settings"
        )
        XCTAssertFalse(ApplicationLaunchRouter.launchedAsLoginItem(
            openEvent(propertyData: OSType(keyAELaunchedAsServiceItem))
        ))
    }

    func testCommandQClosesSettingsOnlyWhileThatWindowIsKey() throws {
        let commandQ = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "q",
            charactersIgnoringModifiers: "q",
            isARepeat: false,
            keyCode: 12
        ))
        XCTAssertTrue(SettingsCommandQ.closesSettings(event: commandQ, settingsWindowIsKey: true))
        XCTAssertFalse(SettingsCommandQ.closesSettings(event: commandQ, settingsWindowIsKey: false))

        let typedQ = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "q",
            charactersIgnoringModifiers: "q",
            isARepeat: false,
            keyCode: 12
        ))
        XCTAssertFalse(SettingsCommandQ.closesSettings(event: typedQ, settingsWindowIsKey: true))
    }

}
