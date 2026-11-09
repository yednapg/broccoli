import XCTest
@testable import BroccoliApp

@MainActor
final class WindowShortcutIndependenceTests: XCTestCase {
    func testShortcutToggleNeverNegotiatesTilingOrChangesSnapping() throws {
        let suite = "WindowShortcutIndependenceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        for initiallyEnabled in [false, true] {
            for snapping in [false, true] {
                for macOSTiling in [false, true] {
                    for recoveryFlag in [false, true] {
                        for registrationError in [nil, "Registration rejected"] as [String?] {
                            var value = preferences.windowManagement
                            value.shortcutsEnabled = initiallyEnabled
                            value.dragToSnapEnabled = snapping
                            value.macOSDragTilingTurnedOffByBroccoli = recoveryFlag
                            preferences.windowManagement = value
                            var tilingReads = 0
                            var registrations: [Bool] = []
                            let pane = WindowManagementSettingsPane(preferences: preferences,
                                initialWindowShortcutError: nil,
                                onWindowShortcutChanged: { _, _ in .applied(registrationError: nil) },
                                onWindowShortcutsEnabledChanged: { enabled in
                                    registrations.append(enabled)
                                    var updated = preferences.windowManagement
                                    updated.shortcutsEnabled = enabled
                                    preferences.windowManagement = updated
                                    return registrationError
                                },
                                onResetWindowShortcutsToDefaults: { nil },
                                onCaptureWorkspace: { _ in nil },
                                macOSTilingState: { tilingReads += 1; return macOSTiling })
                            for enabled in [!initiallyEnabled, initiallyEnabled] {
                                pane.applyWindowShortcutsEnabled(enabled)
                                var expected = value
                                expected.shortcutsEnabled = enabled
                                XCTAssertEqual(preferences.windowManagement, expected)
                            }
                            XCTAssertEqual(registrations, [!initiallyEnabled, initiallyEnabled])
                            XCTAssertEqual(tilingReads, 0, "Shortcut changes must not offer a macOS tiling prompt")
                        }
                    }
                }
            }
        }
    }
}
