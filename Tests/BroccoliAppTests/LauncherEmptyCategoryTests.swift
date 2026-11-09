import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// Policy and shared geometry only; no windows are presented or input events sent.
@MainActor
final class LauncherEmptyCategoryTests: XCTestCase {
    func testEveryEmptyCategoryHasANonexecutableInlineExplanation() throws {
        for category in LauncherResultCategory.allCases {
            let suggestion = try XCTUnwrap(LauncherInlineSuggestionManager.suggestion(
                from: [], emptyCategory: category))
            XCTAssertEqual(suggestion.entry.kind, .status)
            XCTAssertEqual(suggestion.entry.target, .none)
            XCTAssertEqual(LauncherInlineSuggestionManager.displayText(for: suggestion, query: "a"),
                           "— No matches in \(category.title)")
            XCTAssertEqual(LauncherInlineSuggestionManager.accessibilityLabel(for: suggestion, query: "a"),
                           "No matches in \(category.title)")
        }
    }

    func testMessageLeavesWhenMatchingResultsReturnOrFilterClears() {
        let application = RankedResult(entry: SearchEntry(
            id: "application:notes", kind: .application, title: "Notes",
            target: .application(path: "/Applications/Notes.app", bundleIdentifier: nil)), score: 100)
        var filter = LauncherCategoryFilter()
        filter.update(availableIn: [application])
        filter.toggle(.windowManagement)
        XCTAssertNotNil(LauncherInlineSuggestionManager.suggestion(
            from: filter.filtered([application]), emptyCategory: filter.active))
        filter.toggle(.applications)
        XCTAssertNil(LauncherInlineSuggestionManager.suggestion(
            from: filter.filtered([application]), emptyCategory: filter.active))
        filter.clear()
        XCTAssertNil(LauncherInlineSuggestionManager.suggestion(
            from: filter.filtered([application]), emptyCategory: filter.active))
        XCTAssertNil(LauncherInlineSuggestionManager.suggestion(from: []))
    }

    func testOtherScopesDoNotShowCategoryMessages() {
        for mode in [LauncherMode.fileSearch(query: "a"), .clipboard(query: "a")] {
            XCTAssertNil(LauncherInlineSuggestionManager.suggestion(
                from: [], mode: mode, emptyCategory: .windowManagement))
        }
    }

    func testLongestCategoryMessageFitsTheScreenshotQueryAndLongQueriesStayWithinTheField() throws {
        let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: 640, height: 57))
        LauncherNativeSearchFieldStyle.apply(to: field, metrics: .figmaLiquidGlass, iconColor: .labelColor)
        let message = "— No matches in Window Management"
        field.stringValue = "a"
        field.setInlineSuggestion(message, color: .secondaryLabelColor)
        field.layoutSubtreeIfNeeded()
        let frame = try XCTUnwrap(field.inlineSuggestionFrame)
        let textWidth = (message as NSString).size(withAttributes: [.font: field.searchMetrics.font]).width
        XCTAssertGreaterThanOrEqual(frame.width, textWidth)
        XCTAssertLessThanOrEqual(frame.maxX, field.searchTextBounds.maxX)

        field.stringValue = String(repeating: "a", count: 80)
        field.layoutSubtreeIfNeeded()
        let reserved = try XCTUnwrap(field.inlineSuggestionFrame)
        XCTAssertGreaterThanOrEqual(reserved.width, textWidth, "Keep the complete status beside a scrolling query")
        XCTAssertGreaterThanOrEqual(reserved.minX, field.searchTextBounds.maxX)
        XCTAssertLessThanOrEqual(reserved.maxX, field.cancelButtonBounds.minX)
        XCTAssertNil(field.window, "The measurement must leave the desktop and keyboard untouched")
    }

    func testCalculatorAndOrdinaryNoResultsKeepTheirInlinePresentation() {
        let calculator = RankedResult(entry: SearchEntry(
            id: "calculator:answer", kind: .calculator, title: "2",
            target: .calculator(result: "2")), score: 100)
        let noResults = RankedResult(entry: SearchEntry(
            id: LauncherInlineSuggestionManager.noResultsEntryID, kind: .status,
            title: "No results", target: .none), score: 0)
        for result in [calculator, noResults] {
            XCTAssertEqual(LauncherInlineSuggestionManager.suggestion(
                from: [result], emptyCategory: .windowManagement), result)
        }
    }

    func testEmptyCategoryHasBottomClearanceAcrossAppearancesAndAccessibility() {
        for appearance in [LauncherPreviewResolvedAppearance.light, .dark] {
            for contrast in [false, true] {
                for transparency in [false, true] {
                    let environment = LauncherAppearanceEnvironment(
                        reducesTransparency: transparency, increasesContrast: contrast,
                        resolvedAppearance: appearance)
                    let glass = LauncherThemeController().descriptor(
                        for: .defaults(design: .liquidGlass), environment: environment)
                    let chipBottom = glass.searchHeight + LauncherLiquidGlassMetrics.categoryChipTopInset
                        + LauncherLiquidGlassMetrics.categoryChipHeight
                    XCTAssertEqual(glass.panelHeight(resultCount: 0, showsCategoryRow: true) - chipBottom, 11)
                    XCTAssertEqual(glass.panelHeight(resultCount: 0), glass.searchHeight)
                    for count in [1, 3, 20] {
                        XCTAssertEqual(glass.panelHeight(resultCount: count, showsCategoryRow: true)
                            - glass.panelHeight(resultCount: count), 39)
                    }
                    let minimal = LauncherThemeController().descriptor(
                        for: .defaults(design: .minimal), environment: environment)
                    XCTAssertEqual(minimal.panelHeight(resultCount: 0, showsCategoryRow: true), minimal.searchHeight)
                }
            }
        }
    }
}
