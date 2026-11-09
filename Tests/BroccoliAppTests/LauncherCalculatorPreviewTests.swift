import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// These checks lay out detached views without creating or activating a window.
@MainActor
final class LauncherCalculatorPreviewTests: XCTestCase {
    func testFixtureCalculationUsesSharedInlineFitAndExistingOverflowRow() throws {
        for design in LauncherDesign.allCases {
            for mode in [LauncherAppearanceMode.light, .dark] {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.mode = mode
                let descriptor = LauncherThemeController().descriptor(for: preferences)
                for (query, answer, fits) in [
                    ("1+1", "2", true),
                    ("1+1=", "2", true),
                    ("10 km in mi", "10 km = 6.2 mi", true),
                    ("1+1", String(repeating: "1234567890", count: 10), false),
                    (String(repeating: "1+", count: 40) + "1", "41", false),
                ] {
                    let result = calculation(answer)
                    let fixture = LauncherPreviewFixture(query: query, results: [result])
                    let preview = LauncherPreviewContentView(
                        descriptor: descriptor, fixture: fixture,
                        iconProvider: quietIconProvider(), interactive: true
                    )
                    preview.prepareForCapture()
                    let field = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)
                    let text = LauncherInlineSuggestionManager.presentationText(for: result, query: query)
                    XCTAssertEqual(field.canFitInlineSuggestion(text), fits)
                    XCTAssertEqual(field.inlineSuggestionText, fits ? text : nil)
                    XCTAssertEqual(preview.displayedResultIDs, fits ? [] : [result.entry.id])
                    XCTAssertEqual(preview.selectedResultID, fits ? nil : result.entry.id)
                    XCTAssertTrue(preview.displayedCategoryChips.isEmpty)
                    let height = descriptor.panelHeight(resultCount: fits ? 0 : 1)
                    XCTAssertGreaterThanOrEqual(preview.frame.height, height)
                    XCTAssertEqual(preview.subviews.first?.frame.height, height)
                    XCTAssertEqual(LauncherPreviewContentView.nativeHeight(descriptor: descriptor, fixture: fixture), height)
                    if fits {
                        let frame = try XCTUnwrap(field.inlineSuggestionFrame)
                        XCTAssertLessThanOrEqual(frame.maxX, field.searchTextBounds.maxX)
                    } else {
                        XCTAssertTrue(preview.tableView(NSTableView(), viewFor: nil, row: 0) is ResultRowView)
                    }
                    // Fixture lookup stays local; restoring the known query restores its
                    // provided calculation without evaluating arbitrary preview input.
                    preview.setInteractiveQuery("no fixture match")
                    XCTAssertTrue(preview.displayedResultIDs.isEmpty)
                    XCTAssertNil(field.inlineSuggestionText)
                    preview.setInteractiveQuery(query)
                    XCTAssertEqual(field.inlineSuggestionText, fits ? text : nil)
                    XCTAssertEqual(preview.displayedResultIDs, fits ? [] : [result.entry.id])
                    XCTAssertTrue(preview.control(field, textView: NSTextView(),
                        doCommandBy: #selector(NSResponder.insertNewline(_:))))
                }
            }
        }
    }

    func testFixtureNoResultsKeepsTheSharedInlineStatus() throws {
        let results = LauncherMainSearchResultComposer.compose(
            catalogResults: [], calculatorEvaluation: .notExpression,
            hasVisibleQuery: true, noMatch: .inlineStatus, limit: 7
        )
        for design in LauncherDesign.allCases {
            let descriptor = LauncherThemeController().descriptor(for: .defaults(design: design))
            let preview = LauncherPreviewContentView(
                descriptor: descriptor, fixture: .init(query: "unmatched", results: results),
                iconProvider: quietIconProvider(), interactive: true
            )
            preview.prepareForCapture()
            let field = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)
            XCTAssertEqual(field.inlineSuggestionText, "— No results")
            XCTAssertTrue(preview.displayedResultIDs.isEmpty)
            XCTAssertNil(preview.selectedResultID)
            XCTAssertGreaterThanOrEqual(preview.frame.height, descriptor.searchHeight)
        }
    }

    private func calculation(_ answer: String) -> RankedResult {
        RankedResult(entry: SearchEntry(
            id: "calculator:answer", kind: .calculator, title: answer,
            iconKey: "calculator", target: .calculator(result: answer)
        ), score: Int.max)
    }

    private func quietIconProvider() -> LauncherPreviewIconProvider {
        LauncherPreviewIconProvider(iconCache: IconCache(
            startsNativeIconResolution: false, applicationIconOperation: { _, _ in nil }
        ))
    }
}
