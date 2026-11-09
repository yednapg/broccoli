import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// These checks never present a window or activate the application.
@MainActor
final class LauncherClipboardPresentationCacheTests: XCTestCase {
    func testDeletedClipboardInputCannotReturnDuringAppearanceRefresh() {
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        let appearance = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        controller.applyAppearance(appearance, force: true)
        let application = RankedResult(entry: SearchEntry(
            id: "app:fixture", kind: .application, title: "Fixture",
            target: .application(path: "/Applications/Fixture.app", bundleIdentifier: nil)
        ), score: 1)
        controller.apply([application, clipboardResult])
        XCTAssertTrue(controller.listedResultIDs.isEmpty, "The empty main search suppresses rows")

        controller.dismiss(notify: false)
        controller.discardClipboardContent(except: [])
        // Change only presentation geometry/state: do not publish fresh results that would
        // replace the cached input and mask retained deleted content.
        controller.searchFieldView.stringValue = "fixture"
        controller.applyAppearance(appearance, force: true)

        XCTAssertEqual(controller.listedResultIDs, [application.entry.id])
        XCTAssertFalse(controller.isVisible)
    }

    func testRemovingClipboardRowsPreservesTheInlineCalculatorInput() {
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.setMode(.main, initialQuery: "1 + 1")
        let calculation = RankedResult(entry: SearchEntry(
            id: "calculator:answer", kind: .calculator, title: "2",
            target: .calculator(result: "2")
        ), score: 2_000)
        controller.apply([calculation, clipboardResult])
        XCTAssertEqual(controller.inlineSuggestionText, "= 2")

        controller.discardClipboardContent(except: [])

        XCTAssertEqual(controller.inlineSuggestionText, "= 2")
        XCTAssertTrue(controller.listedResultIDs.isEmpty)
        XCTAssertFalse(controller.isVisible)
    }

    private var clipboardResult: RankedResult {
        RankedResult(entry: SearchEntry(
            id: "clipboard:private", kind: .clipboard, title: "Private fixture",
            target: .clipboardItem(id: "private")
        ), score: 1)
    }
}
