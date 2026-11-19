import Carbon
import XCTest
@testable import BroccoliApp

final class WindowShortcutResetTests: XCTestCase {
    func testDefaultsDoNotOfferResetAndRemovedDefaultDoes() {
        var preferences = WindowManagementPreferences()
        XCTAssertFalse(preferences.hasModifiedShortcuts)
        preferences.setShortcut(nil, for: .leftHalf)
        XCTAssertTrue(preferences.hasModifiedShortcuts)

        preferences.resetShortcutsToDefaults()

        XCTAssertEqual(preferences, WindowManagementPreferences())
        XCTAssertFalse(preferences.hasModifiedShortcuts)
    }

    func testClearingAnOptionalShortcutRestoresTheDefaultAssignments() {
        var preferences = WindowManagementPreferences()
        preferences.setShortcut(.init(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey)),
                                for: .restore)
        XCTAssertTrue(preferences.hasModifiedShortcuts)
        preferences.setShortcut(nil, for: .restore)
        XCTAssertFalse(preferences.hasModifiedShortcuts)
    }

    func testResetClearsAllAssignmentsAndPreservesOtherPreferences() throws {
        let customShortcut = HotKeyConfiguration(
            keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey | shiftKey)
        )
        var preferences = WindowManagementPreferences(shortcutsEnabled: true)
        preferences.setShortcut(customShortcut, for: .leftHalf)
        preferences.setShortcut(nil, for: .rightHalf)
        preferences.setShortcut(customShortcut, for: .restore)
        preferences.resizeStep = 50
        preferences.almostMaximizeFraction = 0.85
        preferences.repeatBehavior = .none
        preferences.repeatedSizeCycleAdopted = true
        preferences.screenEdgeGap = 8
        preferences.windowGap = 12
        preferences.ignoredBundleIdentifiers = ["com.apple.Terminal"]
        preferences.dragToSnapEnabled = true
        preferences.macOSDragTilingTurnedOffByBroccoli = true
        preferences.automaticTilingEnabled = true
        preferences.customLayouts = [CustomWindowLayout(name: "Reading", shortcut: customShortcut)]
        preferences.workspaces = [WindowWorkspace(name: "Desk", entries: [])]
        preferences.workspaces[0].shortcut = customShortcut
        var expected = preferences
        expected.shortcuts = WindowManagementPreferences().shortcuts
        expected.unassignedShortcuts = []
        expected.customLayouts[0].shortcut = nil
        expected.workspaces[0].shortcut = nil

        XCTAssertTrue(preferences.hasModifiedShortcuts)
        preferences.resetShortcutsToDefaults()

        XCTAssertEqual(preferences, expected)
        XCTAssertFalse(preferences.hasModifiedShortcuts)
        let decoded = try PropertyListDecoder().decode(
            WindowManagementPreferences.self,
            from: PropertyListEncoder().encode(preferences)
        )
        XCTAssertEqual(decoded, expected)
        preferences.resetShortcutsToDefaults()
        XCTAssertEqual(preferences, expected, "Reset is idempotent")
    }

    func testCustomLayoutAndWorkspaceAssignmentsIndependentlyOfferReset() {
        let shortcut = WindowAction.leftHalf.defaultShortcut
        var preferences = WindowManagementPreferences()
        preferences.customLayouts = [CustomWindowLayout(name: "Reading", shortcut: shortcut)]
        XCTAssertTrue(preferences.hasModifiedShortcuts)
        preferences.resetShortcutsToDefaults()
        XCTAssertFalse(preferences.hasModifiedShortcuts)

        preferences.workspaces = [WindowWorkspace(name: "Desk", entries: [])]
        preferences.workspaces[0].shortcut = shortcut
        XCTAssertTrue(preferences.hasModifiedShortcuts)
        preferences.resetShortcutsToDefaults()
        XCTAssertFalse(preferences.hasModifiedShortcuts)
        XCTAssertFalse(preferences.shortcutsEnabled)
    }
}
