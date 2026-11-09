import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherEmptyClipboardTests: XCTestCase {
    func testEmptyAndUnavailableStatusesReplaceThePromptInEveryMode() throws {
        let cases: [(LauncherMode, String, String)] = [
            (.main, LauncherInlineSuggestionManager.noResultsEntryID, "No results"),
            (.fileSearch(query: ""), LauncherInlineSuggestionManager.noFilesEntryID, "No files found"),
            (.clipboard(query: ""), LauncherInlineSuggestionManager.emptyClipboardEntryID, "Clipboard history is empty"),
            (.clipboard(query: ""), "status:clipboard-unavailable", "Clipboard History unavailable"),
        ]
        for design in LauncherDesign.allCases {
            for (mode, id, title) in cases {
                let panel = LauncherPanelController(iconCache: IconCache(startsNativeIconResolution: false))
                panel.applyAppearance(.defaults(design: design))
                panel.setMode(mode)
                panel.apply([.init(entry: SearchEntry(id: id, kind: .status, title: title, target: .none), score: 0)])
                let field = panel.searchFieldView
                field.layoutSubtreeIfNeeded()
                let placeholder = try XCTUnwrap(field.subviews.compactMap { $0 as? NSTextView }.first)
                XCTAssertNotNil(field.inlineSuggestionFrame, "\(design) \(title)")
                XCTAssertTrue(placeholder.isHidden, "\(design) \(title)")
                XCTAssertTrue(field.accessibilityHelp()?.contains(title) == true)
                XCTAssertTrue(panel.listedResultIDs.isEmpty)
                XCTAssertNil(panel.selectedResultID)
                XCTAssertFalse(panel.isVisible)

                panel.apply([])
                field.layoutSubtreeIfNeeded()
                XCTAssertNil(field.inlineSuggestionFrame)
                XCTAssertEqual(placeholder.isHidden, design == .minimal && mode == .main)
            }
        }
    }

    func testMarkedTextKeepsStatusAccessibleWithoutChangingItsReservation() throws {
        _ = NSApplication.shared
        let query = String(repeating: "long query ", count: 30)
        for design in LauncherDesign.allCases {
            let panel = LauncherPanelController(iconCache: IconCache(startsNativeIconResolution: false))
            panel.applyAppearance(.defaults(design: design))
            panel.setMode(.clipboard(query: query), initialQuery: query)
            panel.apply([RankedResult(entry: SearchEntry(
                id: "status:clipboard-empty", kind: .status,
                title: "No clipboard matches", target: .none), score: 0)])
            let field = panel.searchFieldView
            let window = panel.visibilityIsolationWindow
            // Install a real field editor without presenting or activating the window.
            XCTAssertTrue(window.makeFirstResponder(field))
            defer { window.endEditing(for: nil) }
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            field.layoutSubtreeIfNeeded()
            let cell = try XCTUnwrap(field.cell as? LauncherNativeSearchFieldCell)
            let reservation = cell.reservedStatusWidth
            let textBounds = field.searchTextBounds
            XCTAssertGreaterThan(reservation, 0)
            XCTAssertNotNil(field.inlineSuggestionFrame)

            editor.setMarkedText("\u{306b}", selectedRange: NSRange(location: 1, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            field.needsLayout = true
            field.layoutSubtreeIfNeeded()
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertNil(field.inlineSuggestionFrame)
            XCTAssertEqual(cell.reservedStatusWidth, reservation)
            XCTAssertEqual(field.searchTextBounds, textBounds)
            XCTAssertTrue(field.accessibilityHelp()?.contains("No clipboard matches") == true)
            XCTAssertTrue(field.accessibilityHelp()?.contains("filter clipboard history") == true)

            editor.unmarkText()
            field.needsLayout = true
            field.layoutSubtreeIfNeeded()
            XCTAssertNotNil(field.inlineSuggestionFrame)
            XCTAssertFalse(window.isVisible)
            XCTAssertFalse(window.isKeyWindow)
        }
    }

    func testLongQueryReservesTheCompleteStatusAndPreservesItsValue() throws {
        let query = String(repeating: "long query ", count: 30)
        for design in LauncherDesign.allCases {
            let panel = LauncherPanelController(iconCache: IconCache(startsNativeIconResolution: false))
            panel.applyAppearance(.defaults(design: design))
            panel.setMode(.fileSearch(query: query), initialQuery: query)
            let status = SearchEntry(id: LauncherInlineSuggestionManager.noFilesEntryID, kind: .status, title: "No files found", target: .none)
            panel.apply([.init(entry: status, score: 0)])
            let field = panel.searchFieldView
            field.layoutSubtreeIfNeeded()
            let frame = try XCTUnwrap(field.inlineSuggestionFrame)
            let expectedWidth = ("— No files found" as NSString).size(withAttributes: [.font: field.searchMetrics.font]).width
            XCTAssertGreaterThanOrEqual(frame.width, expectedWidth)
            XCTAssertEqual(panel.query, query)
            XCTAssertTrue(field.accessibilityHelp()?.contains("selected search locations") == true)
            XCTAssertTrue(panel.listedResultIDs.isEmpty)
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testClipboardStatusesStayInlineAndCannotExecute() {
        for design in LauncherDesign.allCases {
            let panel = LauncherPanelController(iconCache: IconCache(startsNativeIconResolution: false))
            panel.applyAppearance(.defaults(design: design))
            panel.setMode(.clipboard(query: "missing"), initialQuery: "missing")
            let entry = SearchEntry(id: "status:clipboard-empty", kind: .status,
                                    title: "No clipboard matches", target: .none)
            panel.apply([RankedResult(entry: entry, score: 0)])
            XCTAssertEqual(panel.inlineSuggestionText, "— No clipboard matches")
            XCTAssertTrue(panel.listedResultIDs.isEmpty)
            XCTAssertNil(panel.selectedResultID)
            XCTAssertTrue(panel.searchFieldView.accessibilityHelp()?.contains("filter clipboard history") == true)
            XCTAssertFalse(panel.isVisible)
        }
    }
}
