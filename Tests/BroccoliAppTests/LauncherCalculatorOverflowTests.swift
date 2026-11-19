import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// No window is presented, no application is activated, and commands are delivered directly
/// to the delegate rather than sent as keyboard events. These checks leave desktop input alone.
@MainActor
final class LauncherCalculatorOverflowTests: XCTestCase {
    func testReportedLongSumBecomesASelectedCalculatorRow() throws {
        let query = "123921312312+13313333333"
        let evaluation = CalculatorEngine().classify(query, locale: Locale(identifier: "en_US_POSIX"))
        guard case .value(let value) = evaluation else {
            return XCTFail("The reported expression must be solved by the calculator engine")
        }
        let results = LauncherMainSearchResultComposer.compose(
            catalogResults: [], calculatorEvaluation: evaluation,
            hasVisibleQuery: true, noMatch: .inlineStatus, limit: 7
        )
        let answer = try XCTUnwrap(results.first)
        XCTAssertEqual(answer.entry.title, value.displayText)
        XCTAssertEqual(answer.entry.target, .calculator(result: value.copyText, patternKey: value.patternKey))

        forEachAppearance { controller, theme, label in
            var executed: RankedResult?
            controller.onExecute = { executed = $0 }
            controller.setMode(.main, initialQuery: query)
            controller.apply(results)

            assertOverflow(controller, answer: answer, theme: theme, label)
            pressReturn(controller)
            XCTAssertEqual(executed, answer, label)
            assertDesktopUntouched(controller, label)
        }
    }

    func testEditingBetweenInlineAndOverflowKeepsTheAnswerExecutable() throws {
        try forEachAppearance { controller, theme, label in
            let answer = calculation(display: "2", copy: "2", patternKey: "sum:two")
            var executed: [RankedResult] = []
            controller.onExecute = { executed.append($0) }
            controller.setMode(.main, initialQuery: "1 + 1")
            controller.apply([answer])

            try assertInline(controller, text: "= 2", theme: theme, label)
            pressReturn(controller)
            XCTAssertEqual(executed, [answer], label)

            // Change the actual field through its delegate path, as typing does. Resetting
            // the mode between states would hide selection or retained-row regressions.
            replaceQuery(longQuery, in: controller)
            controller.apply([answer], preservingSelection: true)

            assertOverflow(controller, answer: answer, theme: theme, label)
            pressReturn(controller)
            XCTAssertEqual(executed, [answer, answer], label)

            replaceQuery("1 + 1", in: controller)
            controller.apply([answer], preservingSelection: true)

            try assertInline(controller, text: "= 2", theme: theme, label)
            XCTAssertEqual(controller.mountedResultRowCount, 0, label)
            pressReturn(controller)
            XCTAssertEqual(executed, [answer, answer, answer], label)
            assertDesktopUntouched(controller, label)
        }
    }

    func testLongAnswerMovesToTheExistingCalculatorRowWithItsCopyPayload() throws {
        try forEachAppearance(showCalculatorSubtitle: true) { controller, theme, label in
            let answer = calculation(
                display: String(repeating: "1234567890", count: 12),
                copy: "12345678901234567890.123456789",
                patternKey: "precision:answer"
            )
            var executed: RankedResult?
            controller.onExecute = { executed = $0 }
            controller.setMode(.main, initialQuery: "1 / 7")
            controller.apply([answer])

            assertOverflow(controller, answer: answer, theme: theme, label)
            let row = try XCTUnwrap(controller.tableView(NSTableView(), viewFor: nil, row: 0), label)
            let fields = row.subviews.compactMap { $0 as? NSTextField }
            XCTAssertTrue(fields.contains { $0.stringValue == answer.entry.title }, label)
            XCTAssertTrue(fields.contains { $0.stringValue == "Calculator · Return to copy" }, label)
            pressReturn(controller)
            XCTAssertEqual(executed?.entry.target, answer.entry.target, label)
            assertDesktopUntouched(controller, label)
        }
    }

    func testConversionSuffixAndTrailingEqualsKeepTheOriginalCopyResult() throws {
        try forEachAppearance { controller, theme, label in
            let answer = calculation(
                display: "10 km = 6.2 mi", copy: "6.21371192237 mi", patternKey: "length:mi"
            )
            var executed: [RankedResult] = []
            controller.onExecute = { executed.append($0) }
            for (query, suffix) in [("10 km in mi", "= 6.2 mi"), ("10 km in mi=", "6.2 mi")] {
                controller.setMode(.main, initialQuery: query)
                controller.apply([answer])
                try assertInline(controller, text: suffix, theme: theme, label)
                pressReturn(controller)

                replaceQuery(longQuery + " meters in feet=", in: controller)
                controller.apply([answer])
                assertOverflow(controller, answer: answer, theme: theme, label)
                pressReturn(controller)
            }
            XCTAssertEqual(executed, Array(repeating: answer, count: 4), label)
            assertDesktopUntouched(controller, label)
        }
    }

    func testRefreshingOverflowPreservesExplicitSelectionAndShorteningRestoresInlinePriority() {
        forEachAppearance { controller, theme, label in
            let answer = calculation(display: "2", copy: "2")
            let other = RankedResult(entry: SearchEntry(
                id: "action:fixture", kind: .action, title: "Fixture action", target: .none
            ), score: 10)
            controller.setMode(.main, initialQuery: longQuery)
            controller.apply([answer, other])
            XCTAssertEqual(controller.selectedResultID, answer.entry.id, label)

            pressDown(controller)
            XCTAssertEqual(controller.selectedResultID, other.entry.id, label)
            controller.apply([answer, other], preservingSelection: true)
            XCTAssertEqual(controller.selectedResultID, other.entry.id, label)

            replaceQuery("1+1", in: controller)
            controller.apply([answer, other], preservingSelection: true)
            XCTAssertEqual(controller.inlineSuggestionText, "= 2", label)
            XCTAssertEqual(controller.listedResultIDs, [other.entry.id], label)
            XCTAssertNil(controller.selectedResultID, label)
            var executed: RankedResult?
            controller.onExecute = { executed = $0 }
            pressReturn(controller)
            XCTAssertEqual(executed, answer, label)
            XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 1), label)
            assertDesktopUntouched(controller, label)
        }
    }

    func testChangingDesignReevaluatesFitWithoutANewResultDelivery() throws {
        for mode in [LauncherAppearanceMode.light, .dark] {
            let environment = LauncherAppearanceEnvironment(
                reducesTransparency: false, increasesContrast: false,
                resolvedAppearance: mode == .dark ? .dark : .light, reducesMotion: true
            )
            var minimal = LauncherAppearancePreferences.defaults(design: .minimal)
            minimal.mode = mode
            var glass = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            glass.mode = mode
            let themes = LauncherThemeController()
            let minimalTheme = themes.descriptor(for: minimal, environment: environment)
            let glassTheme = themes.descriptor(for: glass, environment: environment)
            let controller = LauncherPanelController(
                environmentProvider: { environment }, expansionAnimationDuration: { 0 },
                iconCache: IconCache(startsNativeIconResolution: false)
            )
            let answer = calculation(display: "123456789012346", copy: "123456789012346")
            var executed: [RankedResult] = []
            controller.onExecute = { executed.append($0) }
            controller.applyAppearance(minimal, force: true)
            controller.setMode(.main, initialQuery: "123456789012345+1")
            controller.apply([answer])
            assertOverflow(controller, answer: answer, theme: minimalTheme, "Minimal \(mode)")
            pressReturn(controller)

            // There is deliberately no second apply(_:). A saved answer must be measured
            // again when the design changes its field width and query font.
            controller.applyAppearance(glass, force: true)
            try assertInline(controller, text: "= 123456789012346", theme: glassTheme, "Glass \(mode)")
            pressReturn(controller)

            controller.applyAppearance(minimal, force: true)
            assertOverflow(controller, answer: answer, theme: minimalTheme, "Minimal \(mode)")
            pressReturn(controller)
            XCTAssertEqual(executed, Array(repeating: answer, count: 3))
            assertDesktopUntouched(controller, "\(mode)")
        }
    }

    func testLongQueriesKeepStatusMessagesNonselectableAndCompact() {
        forEachAppearance { controller, theme, label in
            let statuses: [(LauncherMode, String, String?)] = [
                (.main, LauncherInlineSuggestionManager.noResultsEntryID, "— No results"),
                (.fileSearch(query: longQuery), LauncherInlineSuggestionManager.noFilesEntryID, "— No files found"),
                (.main, "status:calculator-unavailable", nil),
                (.main, "status:calculator-incomplete", nil),
            ]
            for (mode, id, expectedInline) in statuses {
                let title = id == LauncherInlineSuggestionManager.noFilesEntryID ? "No files found" : "No results"
                let status = RankedResult(entry: SearchEntry(
                    id: id, kind: .status, title: title, target: .none
                ), score: 0)
                var executed = false
                controller.onExecute = { _ in executed = true }
                controller.setMode(mode, initialQuery: longQuery)
                controller.apply([status])

                XCTAssertEqual(controller.inlineSuggestionText, expectedInline, "\(label), \(id)")
                XCTAssertTrue(controller.listedResultIDs.isEmpty, label)
                XCTAssertNil(controller.selectedResultID, label)
                XCTAssertFalse(controller.isResultViewportVisible, label)
                XCTAssertEqual(controller.currentPanelHeight, theme.searchHeight, label)
                pressReturn(controller)
                XCTAssertFalse(executed, label)
            }
            assertDesktopUntouched(controller, label)
        }
    }

    func testCompleteQueryAndAnswerMustBothFitAtTheMeasurementBoundary() {
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            for (query, suggestion) in [("1 + 1", "= 2"), ("10 km in mi=", "6.2 mi"), (longQuery, "= 2")] {
                let required = LauncherInlineSuggestionLayout.requiredWidth(
                    query: query, suggestion: suggestion, font: metrics.font
                )
                XCTAssertTrue(LauncherInlineSuggestionLayout.fits(
                    query: query, suggestion: suggestion, font: metrics.font, availableWidth: required
                ))
                XCTAssertFalse(LauncherInlineSuggestionLayout.fits(
                    query: query, suggestion: suggestion, font: metrics.font, availableWidth: required - 1
                ), "One clipped point must move the whole calculator answer to a row")
            }
        }
    }

    func testFitPolicyDoesNotUseOnlyTheVisibleTailOfAnOversizedQuery() {
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: 550, height: 57))
            LauncherNativeSearchFieldStyle.apply(to: field, metrics: metrics, iconColor: .labelColor)
            field.stringValue = "1 + 1"
            XCTAssertTrue(field.canFitInlineSuggestion("= 2"))
            field.stringValue = longQuery
            XCTAssertFalse(field.canFitInlineSuggestion("= 2"))
            XCTAssertNil(field.window, "Measuring must not create or present a window")
        }
    }

    func testCompleteOnlyInlineInkNeverDrawsAPartialAnswerDuringLayoutChanges() throws {
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: 550, height: 57))
            LauncherNativeSearchFieldStyle.apply(to: field, metrics: metrics, iconColor: .labelColor)
            field.stringValue = "1+1"
            field.setInlineSuggestion("= 2", color: .secondaryLabelColor, allowsTruncation: false)
            XCTAssertNotNil(field.inlineSuggestionFrame)

            field.stringValue = longQuery
            field.needsLayout = true
            field.layoutSubtreeIfNeeded()
            XCTAssertNil(field.inlineSuggestionFrame, "An old inline answer must not trail a horizontally scrolled query")

            field.stringValue = "1+1"
            field.needsLayout = true
            field.layoutSubtreeIfNeeded()
            XCTAssertNotNil(field.inlineSuggestionFrame)

            let longAnswer = "= " + String(repeating: "1234567890", count: 12)
            field.setInlineSuggestion(longAnswer, color: .secondaryLabelColor, allowsTruncation: false)
            XCTAssertNil(field.inlineSuggestionFrame, "A partly fitting answer must not draw")
            field.setInlineSuggestion(longAnswer, color: .secondaryLabelColor)
            let statusStyleFrame = try XCTUnwrap(field.inlineSuggestionFrame)
            XCTAssertLessThanOrEqual(statusStyleFrame.maxX, field.cancelButtonBounds.minX,
                                     "Existing truncatable messages stay bounded by the field")
            XCTAssertNil(field.window)
        }
    }

    func testEveryAcceptedFitDrawsTheCompleteAnswerAtTheFieldBoundary() throws {
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: 550, height: 57))
            LauncherNativeSearchFieldStyle.apply(to: field, metrics: metrics, iconColor: .labelColor)
            field.stringValue = "10 km in mi"
            let suggestion = "= 6.2 mi"
            let required = LauncherInlineSuggestionLayout.requiredWidth(
                query: field.stringValue, suggestion: suggestion, font: metrics.font
            )
            let accessoryWidth = field.frame.width - field.searchTextBounds.width
            let answerWidth = ceil((suggestion as NSString).size(withAttributes: [.font: metrics.font]).width)
            for delta in [CGFloat(-1), -0.5, 0, 0.5, 1, 2] {
                field.setFrameSize(NSSize(width: accessoryWidth + required + delta, height: field.frame.height))
                field.setInlineSuggestion(suggestion, color: .secondaryLabelColor, allowsTruncation: false)
                guard field.canFitInlineSuggestion(suggestion) else {
                    XCTAssertNil(field.inlineSuggestionFrame)
                    continue
                }
                let frame = try XCTUnwrap(field.inlineSuggestionFrame)
                XCTAssertGreaterThanOrEqual(frame.width, answerWidth + LauncherInlineSuggestionLayout.trailingPadding)
                XCTAssertLessThanOrEqual(frame.maxX, field.searchTextBounds.maxX)
            }
            XCTAssertNil(field.window)
        }
    }

    func testOverflowPolicyAppliesOnlyToTheCalculatorAnswer() {
        let answer = calculation(display: "2", copy: "2")
        XCTAssertNil(LauncherInlineSuggestionManager.suggestion(from: [answer], calculatorFitsInline: false))
        for id in [LauncherInlineSuggestionManager.noResultsEntryID, LauncherInlineSuggestionManager.noFilesEntryID] {
            let status = RankedResult(entry: SearchEntry(id: id, kind: .status, title: "No results", target: .none), score: 0)
            let mode: LauncherMode = id == LauncherInlineSuggestionManager.noFilesEntryID ? .fileSearch(query: "x") : .main
            XCTAssertEqual(LauncherInlineSuggestionManager.suggestion(
                from: [status], mode: mode, calculatorFitsInline: false
            ), status)
        }
        XCTAssertNotNil(LauncherInlineSuggestionManager.suggestion(
            from: [], emptyCategory: .windowManagement, calculatorFitsInline: false
        ))
        let choice = RankedResult(entry: SearchEntry(
            id: "calculator:choice:0", kind: .calculator, title: "2", target: .calculator(result: "2")
        ), score: 1)
        XCTAssertNil(LauncherInlineSuggestionManager.suggestion(from: [choice]))
        for mode in [LauncherMode.fileSearch(query: "1+1"), .clipboard(query: "1+1")] {
            XCTAssertNil(LauncherInlineSuggestionManager.suggestion(from: [answer], mode: mode))
        }
    }

    private var longQuery: String { String(repeating: "0 + ", count: 40) + "2" }

    private func forEachAppearance(
        showCalculatorSubtitle: Bool = false,
        _ body: (LauncherPanelController, LauncherThemeDescriptor, String) throws -> Void
    ) rethrows {
        for design in LauncherDesign.allCases {
            for mode in [LauncherAppearanceMode.light, .dark] {
                let environment = LauncherAppearanceEnvironment(
                    reducesTransparency: false, increasesContrast: false,
                    resolvedAppearance: mode == .dark ? .dark : .light, reducesMotion: true
                )
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.mode = mode
                if showCalculatorSubtitle { preferences.subtitleKinds.insert(.calculator) }
                let theme = LauncherThemeController().descriptor(for: preferences, environment: environment)
                let controller = LauncherPanelController(
                    environmentProvider: { environment }, expansionAnimationDuration: { 0 },
                    iconCache: IconCache(startsNativeIconResolution: false)
                )
                controller.applyAppearance(preferences, force: true)
                try body(controller, theme, "\(design) \(mode)")
            }
        }
    }

    private func calculation(display: String, copy: String, patternKey: String? = nil) -> RankedResult {
        LauncherMainSearchResultComposer.compose(
            catalogResults: [], calculatorEvaluation: .value(CalculatorResult(
                displayText: display, copyText: copy, patternKey: patternKey
            )), hasVisibleQuery: true, noMatch: .inlineStatus, limit: 7
        )[0]
    }

    private func replaceQuery(_ query: String, in controller: LauncherPanelController) {
        controller.searchFieldView.stringValue = query
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: controller.searchFieldView))
    }

    private func pressReturn(_ controller: LauncherPanelController) {
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
    }

    private func pressDown(_ controller: LauncherPanelController) {
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:))))
    }

    private func assertInline(
        _ controller: LauncherPanelController, text: String, theme: LauncherThemeDescriptor, _ label: String
    ) throws {
        XCTAssertEqual(controller.inlineSuggestionText, text, label)
        XCTAssertTrue(controller.listedResultIDs.isEmpty, label)
        XCTAssertNil(controller.selectedResultID, label)
        XCTAssertFalse(controller.isResultViewportVisible, label)
        XCTAssertEqual(controller.currentPanelHeight, theme.searchHeight, label)
        let field = controller.searchFieldView
        field.layoutSubtreeIfNeeded()
        let frame = try XCTUnwrap(field.inlineSuggestionFrame, label)
        let textWidth = (text as NSString).size(withAttributes: [.font: field.searchMetrics.font]).width
        XCTAssertGreaterThanOrEqual(frame.width, ceil(textWidth), label)
        XCTAssertLessThanOrEqual(frame.maxX, field.searchTextBounds.maxX, label)
    }

    private func assertOverflow(
        _ controller: LauncherPanelController, answer: RankedResult, theme: LauncherThemeDescriptor, _ label: String
    ) {
        XCTAssertNil(controller.inlineSuggestionText, label)
        XCTAssertNil(controller.searchFieldView.inlineSuggestionFrame, label)
        XCTAssertNil(controller.searchFieldView.resultIcon, "The answer stays in its row; \(label)")
        XCTAssertNil(controller.searchFieldView.completionText, label)
        XCTAssertEqual(controller.listedResultIDs, [answer.entry.id], label)
        XCTAssertEqual(controller.selectedResultID, answer.entry.id, label)
        XCTAssertEqual(controller.selectedResultRow, 0, label)
        XCTAssertTrue(controller.isResultViewportVisible, label)
        XCTAssertEqual(controller.mountedResultRowCount, 1, label)
        XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 1), label)
    }

    private func assertDesktopUntouched(_ controller: LauncherPanelController, _ label: String) {
        XCTAssertFalse(controller.isVisible, label)
        XCTAssertFalse(controller.isKeyWindow, label)
        XCTAssertNil(controller.searchFieldView.currentEditor(), label)
    }
}
