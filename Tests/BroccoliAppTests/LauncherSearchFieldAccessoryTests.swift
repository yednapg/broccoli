import AppKit
import BroccoliCore
import Synchronization
import XCTest
@testable import BroccoliApp

/// The reference interface's field speaks for the selected result: its icon at the trailing end and the
/// rest of its title after the typed query. Liquid Glass only; Minimal keeps the plain field.
@MainActor
final class LauncherSearchFieldAccessoryTests: XCTestCase {
    private typealias Policy = LauncherSearchFieldAccessoryPolicy

    // MARK: Completion policy

    func testRemainderFollowsTheTitleAfterTheTypedPrefix() {
        XCTAssertEqual(Policy.remainder(of: "Avec.app", after: "a"), "vec.app")
        XCTAssertEqual(Policy.remainder(of: "LEAP", after: "l"), "EAP", "The title keeps its own case")
        XCTAssertEqual(Policy.remainder(of: "Screen Sharing", after: "SCREEN"), " Sharing")
        XCTAssertEqual(Policy.remainder(of: "Screen Sharing", after: "screen "), "Sharing")
        XCTAssertEqual(Policy.remainder(of: "Screen Sharing", after: "screen  "), "Sharing", "Repeated spaces compare as one")
        XCTAssertEqual(Policy.remainder(of: "App Store", after: "app  st"), "ore")
        XCTAssertEqual(Policy.remainder(of: "Café Menu", after: "cafe"), " Menu", "Diacritics compare as search does")
        XCTAssertEqual(Policy.remainder(of: "Safari", after: "safari"), "")
    }

    func testRemainderIsNilUnlessTheTitleStartsWithTheQuery() {
        XCTAssertNil(Policy.remainder(of: "App Store", after: "store"), "A word inside the title is not a prefix")
        XCTAssertNil(Policy.remainder(of: "Screens", after: "screen "), "A typed space must meet a space")
        XCTAssertNil(Policy.remainder(of: "Safari", after: " saf"), "A leading space never completes")
        XCTAssertNil(Policy.remainder(of: "Safari", after: ""))
        XCTAssertNil(Policy.remainder(of: "Safari", after: "   "))
        XCTAssertNil(Policy.remainder(of: "Safari", after: "safarix"))
    }

    func testVerbMapping() {
        XCTAssertEqual(Policy.verb(for: .application), "Open")
        XCTAssertEqual(Policy.verb(for: .systemSetting), "Open")
        XCTAssertEqual(Policy.verb(for: .file), "Open")
        for kind in [SearchKind.action, .clipboard, .calculator, .webSearch, .status] {
            XCTAssertNil(Policy.verb(for: kind), "\(kind)")
        }
    }

    func testCompletionTextAddsTheVerbAfterAnEmDash() {
        XCTAssertEqual(Policy.completionText(title: "Avec.app", kind: .application, query: "a"), "vec.app — Open")
        XCTAssertEqual(Policy.completionText(title: "LEAP", kind: .systemSetting, query: "l"), "EAP — Open")
        XCTAssertEqual(Policy.completionText(title: "Report.pdf", kind: .file, query: "rep"), "ort.pdf — Open")
        XCTAssertEqual(Policy.completionText(title: "Safari", kind: .application, query: "Safari"), " — Open",
                       "A spelled-out title completes with the verb alone")
        XCTAssertEqual(Policy.completionText(title: "Volume Up", kind: .action, query: "vol"), "ume Up",
                       "Actions complete the title without a verb")
        XCTAssertEqual(Policy.completionText(title: "Clipboard History", kind: .clipboard, query: "clip"), "board History")
        XCTAssertNil(Policy.completionText(title: "Volume Up", kind: .action, query: "volume up"))
        XCTAssertNil(Policy.completionText(title: "Search Google for “se”", kind: .webSearch, query: "se"),
                     "Titles that restate the query are not completed")
        XCTAssertNil(Policy.completionText(title: "2", kind: .calculator, query: "2"))
        XCTAssertNil(Policy.completionText(title: "No results", kind: .status, query: "no"))
        XCTAssertEqual(
            Policy.completionText(title: "Avec.app", kind: .application, query: "a")?.contains("\u{0020}\u{2014}\u{0020}Open"),
            true,
            "A space, an em dash, and a space separate the title and location"
        )
    }

    func testAccessoryResultOnlyInTheMainLiquidLauncher() {
        let app = application("Notes")
        let status = RankedResult(
            entry: SearchEntry(id: "status:x", kind: .status, title: "Continue typing", target: .none),
            score: 0
        )
        XCTAssertEqual(Policy.accessoryResult(selected: app, showsAccessories: true, mode: .main, showsInlineSuggestion: false), app)
        XCTAssertNil(Policy.accessoryResult(selected: app, showsAccessories: false, mode: .main, showsInlineSuggestion: false))
        XCTAssertNil(Policy.accessoryResult(selected: app, showsAccessories: true, mode: .fileSearch(query: "n"), showsInlineSuggestion: false))
        XCTAssertNil(Policy.accessoryResult(selected: app, showsAccessories: true, mode: .clipboard(query: "n"), showsInlineSuggestion: false))
        XCTAssertNil(Policy.accessoryResult(selected: app, showsAccessories: true, mode: .main, showsInlineSuggestion: true))
        XCTAssertNil(Policy.accessoryResult(selected: status, showsAccessories: true, mode: .main, showsInlineSuggestion: false))
        XCTAssertNil(Policy.accessoryResult(selected: nil, showsAccessories: true, mode: .main, showsInlineSuggestion: false))
    }

    func testEditorStateThatAllowsTheCompletion() {
        XCTAssertTrue(Policy.editorAllowsCompletion(hasMarkedText: false, selection: NSRange(location: 3, length: 0), length: 3))
        XCTAssertFalse(Policy.editorAllowsCompletion(hasMarkedText: true, selection: NSRange(location: 3, length: 0), length: 3))
        XCTAssertFalse(Policy.editorAllowsCompletion(hasMarkedText: false, selection: NSRange(location: 1, length: 0), length: 3))
        XCTAssertFalse(Policy.editorAllowsCompletion(hasMarkedText: false, selection: NSRange(location: 0, length: 3), length: 3))
    }

    func testOnlyLiquidGlassShowsAccessoriesAndCompletionInk() throws {
        for mode in [LauncherAppearanceMode.light, .dark] {
            var liquid = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            liquid.mode = mode
            let theme = LauncherThemeController().descriptor(for: liquid)
            XCTAssertTrue(theme.showsSearchResultAccessories)
            let ink = try XCTUnwrap(theme.searchCompletionInk)
            let highlight = try XCTUnwrap(ink.highlight.usingColorSpace(.sRGB))
            let text = try XCTUnwrap(ink.text.usingColorSpace(.sRGB))
            if mode == .dark {
                XCTAssertEqual(highlight.redComponent, 38.0 / 255, accuracy: 0.001)
                XCTAssertEqual(highlight.alphaComponent, 1)
                XCTAssertEqual(text.redComponent, LauncherLiquidGlassMetrics.darkInkLift, accuracy: 0.001)
            } else {
                XCTAssertEqual(highlight.redComponent, 0)
                XCTAssertEqual(highlight.alphaComponent, 38.0 / 255, accuracy: 0.001)
                XCTAssertEqual(text.alphaComponent, 0.50, accuracy: 0.001)
            }
            var minimal = LauncherAppearancePreferences.defaults(design: .minimal)
            minimal.mode = mode
            let minimalTheme = LauncherThemeController().descriptor(for: minimal)
            XCTAssertFalse(minimalTheme.showsSearchResultAccessories)
            XCTAssertNil(minimalTheme.searchCompletionInk)
        }
    }

    // MARK: Geometry

    func testTheQueryNeverRunsUnderTheIconAndMinimalKeepsItsGeometry() throws {
        let bounds = NSRect(x: 0, y: 0, width: 602, height: 49)
        let liquid = LauncherSearchGeometry(bounds: bounds, metrics: .figmaLiquidGlass)
        let icon = try XCTUnwrap(liquid.resultIconRect)
        XCTAssertEqual(icon.size, NSSize(width: 32.5, height: 32.5))
        XCTAssertEqual(icon.midX, liquid.cancelButtonRect.maxX - 16, "Centered 16 points inside the clear button's edge")
        XCTAssertEqual(icon.midY, bounds.midY + 0.5)
        XCTAssertEqual(liquid.searchTextRect.maxX, icon.minX - 10)
        XCTAssertEqual(liquid.completionHighlightBand.height, 32)
        XCTAssertEqual(liquid.completionHighlightBand.minY + 16, bounds.midY + 0.5)

        let minimal = LauncherSearchGeometry(bounds: bounds, metrics: .figmaMinimal)
        XCTAssertNil(minimal.resultIconRect)
        XCTAssertEqual(minimal.searchTextRect.maxX, minimal.cancelButtonRect.maxX - minimal.metrics.cancelSize - 10,
                       "Minimal's query still runs up to the clear button")
    }

    /// The reference interface's measured field: the icon centered 36 points from the panel's right edge and
    /// 28 below its top; the highlight from 12 to 44 points below the top, starting on the
    /// caret's pixel; the completion on the query's baseline, 37 points below the top.
    func testLiveFieldPlacesTheIconAndHighlightWhereNativeDoes() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            let (controller, field) = try presentedLiquidController(mode: mode, query: "a")
            defer { controller.dismiss(notify: false) }
            controller.apply([application("App Store"), application("Automator")])
            field.layoutSubtreeIfNeeded()
            let window = controller.visibilityIsolationWindow
            let height = window.frame.height
            let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
            let icon = field.convert(try XCTUnwrap(field.resultIconFrame), to: nil)
            XCTAssertEqual(theme.width - icon.midX, 36, accuracy: 0.01, "\(mode)")
            XCTAssertEqual(height - icon.midY, 28, accuracy: 0.01, "\(mode)")
            XCTAssertEqual(icon.width, 32.5)
            let highlight = field.convert(try XCTUnwrap(field.completionHighlightFrame), to: nil)
            XCTAssertEqual(height - highlight.maxY, 12, accuracy: 0.01, "\(mode)")
            XCTAssertEqual(height - highlight.minY, 44, accuracy: 0.01, "\(mode)")
            let origin = field.convert(try XCTUnwrap(field.completionTextOrigin), to: nil)
            XCTAssertEqual(height - origin.y, 37, accuracy: 0.5, "On the query's baseline")
            XCTAssertGreaterThanOrEqual(highlight.minX, origin.x)
            XCTAssertLessThan(highlight.minX - origin.x, 1 / window.backingScaleFactor, "The highlight starts on the caret's pixel")
            let text = try XCTUnwrap(field.completionText)
            let width = (text as NSString).size(withAttributes: [.font: field.searchMetrics.font]).width
            XCTAssertEqual(highlight.maxX - (origin.x + width), 7.25, accuracy: 0.5)
            XCTAssertLessThanOrEqual(field.convert(field.searchTextBounds, to: nil).maxX, icon.minX - 9.5,
                                     "The query stops short of the icon, within a Retina pixel")
        }
    }

    // MARK: Launcher behavior

    func testSelectedApplicationShowsItsIconAndCompletionInsteadOfTheClearButton() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .dark, query: "a")
        defer { controller.dismiss(notify: false) }
        XCTAssertNil(field.resultIcon, "No selection, no icon")
        XCTAssertTrue(field.showsClearButton)

        controller.apply([application("App Store"), application("Automator")])
        XCTAssertEqual(field.completionText, "pp Store.app — Open")
        XCTAssertNotNil(field.resultIcon)
        XCTAssertFalse(field.showsClearButton)
        let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
        XCTAssertEqual(cell.cancelButtonRect(forBounds: field.bounds), .zero, "A click on the icon never clears the query")
        XCTAssertEqual(field.stringValue, "a", "The completion is never part of the query")
        XCTAssertFalse(field.resultIconLayerView.isAccessibilityElement())
        XCTAssertFalse(field.completionLayerView.isAccessibilityElement())
        XCTAssertNil(field.resultIconLayerView.hitTest(NSPoint(x: field.frame.maxX - 20, y: field.frame.midY)))
        XCTAssertFalse(field.resultIconLayerView.isDescendant(of: field), "Outside the field's ink blend")
        XCTAssertNil(LauncherInkBlend.applied(to: field.resultIconLayerView))
        XCTAssertTrue(field.completionLayerView.isDescendant(of: field), "Inside the field's ink blend")
        let firstIcon = field.resultIcon

        // The completion and icon follow the selection.
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(controller.selectedResultID, "/System/Applications/Automator.app")
        XCTAssertEqual(field.completionText, "utomator.app — Open")
        XCTAssertNotNil(field.resultIcon)
        XCTAssertFalse(field.resultIcon === firstIcon)
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(field.completionText, "pp Store.app — Open")
    }

    func testReturnExecutesTheSelectedResultAndTheQueryStaysAsTyped() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .light, query: "a")
        defer { controller.dismiss(notify: false) }
        var queries: [String] = []
        var executed: RankedResult?
        controller.onQueryChanged = { queries.append($0) }
        controller.onExecute = { executed = $0 }
        let store = application("App Store")
        controller.apply([store])
        XCTAssertNotNil(field.completionText)
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(executed, store)
        XCTAssertEqual(controller.query, "a")
        XCTAssertTrue(queries.isEmpty, "Showing a completion never reports a query")
    }

    func testBackspaceShowsTheShorterQueryEvenWhenResultsRefresh() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .dark, query: "a")
        defer { controller.dismiss(notify: false) }
        var queries: [String] = []
        controller.onQueryChanged = { queries.append($0) }
        controller.apply([application("App Store")])
        let editor = try XCTUnwrap(controller.visibilityIsolationWindow.firstResponder as? NSTextView)

        editor.insertText("p", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.layoutSubtreeIfNeeded()
        XCTAssertEqual(queries.last, "ap", "Typing continues normally")
        XCTAssertEqual(field.completionText, "p Store.app — Open", "The suggestion follows before results arrive")

        editor.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.layoutSubtreeIfNeeded()
        XCTAssertNil(field.completionText, "A query the title no longer starts with hides it")
        XCTAssertNotNil(field.resultIcon, "The selected result keeps its icon")

        editor.deleteBackward(nil)
        field.layoutSubtreeIfNeeded()
        XCTAssertEqual(queries.last, "ap", "Backspace deletes a typed character")
        XCTAssertNil(field.completionText, "The suggestion must not visually restore the erased character")
        controller.apply([application("App Store")], preservingSelection: true)
        XCTAssertNil(field.completionText, "An arriving result must not restore completion during deletion")
        XCTAssertEqual(field.stringValue, "ap")

        editor.insertText("p", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.layoutSubtreeIfNeeded()
        XCTAssertEqual(queries.last, "app")
        XCTAssertEqual(field.completionText, " Store.app — Open")
    }

    func testMarkedTextSelectionsAndAMovedCaretHideTheCompletion() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .dark, query: "a")
        defer { controller.dismiss(notify: false) }
        controller.apply([application("App Store")])
        let editor = try XCTUnwrap(controller.visibilityIsolationWindow.firstResponder as? NSTextView)
        XCTAssertNotNil(field.completionText)

        editor.setMarkedText("p", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        field.layoutSubtreeIfNeeded()
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertNil(field.completionText, "Hidden while marked text is composed")
        editor.unmarkText()
        field.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.completionText, "p Store.app — Open")

        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(field.completionText, "Hidden when the caret is not at the end")
        editor.setSelectedRange(NSRange(location: 0, length: 2))
        XCTAssertNil(field.completionText, "Hidden while text is selected")
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        XCTAssertEqual(field.completionText, "p Store.app — Open")
    }

    func testTheCaretStepsAsideOnlyWhileTheCompletionShows() async throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .dark, query: "a")
        defer { controller.dismiss(notify: false) }
        // AppKit creates and updates the native caret during display. Wait for that
        // state instead of assuming a display pass finishes within 50 ms under load.
        func settle(hidden: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                controller.visibilityIsolationWindow.displayIfNeeded()
                if field.hidesInsertionPointForCompletion == hidden { return }
                try await Task.sleep(for: .milliseconds(10))
            } while ContinuousClock.now < deadline
        }
        controller.apply([application("App Store")])
        try await settle(hidden: true)
        XCTAssertTrue(field.hidesInsertionPointForCompletion)
        let editor = try XCTUnwrap(controller.visibilityIsolationWindow.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        try await settle(hidden: false)
        XCTAssertFalse(field.hidesInsertionPointForCompletion)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        try await settle(hidden: true)
        XCTAssertTrue(field.hidesInsertionPointForCompletion)
        controller.dismiss(notify: false)
        XCTAssertFalse(field.hidesInsertionPointForCompletion)
    }

    func testEmptyQueriesStatusRowsAndInlineAnswersKeepTheClearButton() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .dark, query: "")
        defer { controller.dismiss(notify: false) }
        controller.apply([application("App Store")])
        XCTAssertNil(field.resultIcon, "Empty query")
        XCTAssertNil(field.completionText)

        controller.setMode(.main, initialQuery: "zzqx")
        controller.apply(LauncherMainSearchResultComposer.compose(
            catalogResults: [], calculatorEvaluation: .notExpression, hasVisibleQuery: true,
            noMatch: .inlineStatus, limit: 7
        ))
        XCTAssertEqual(controller.inlineSuggestionText, "— No results")
        XCTAssertNil(field.resultIcon)
        XCTAssertNil(field.completionText)
        XCTAssertTrue(field.showsClearButton)

        controller.setMode(.main, initialQuery: "1+1")
        controller.apply([RankedResult(
            entry: SearchEntry(id: "calculator:answer", kind: .calculator, title: "2", iconKey: "calculator",
                               target: .calculator(result: "2")),
            score: 2_000
        ), application("1Password")])
        XCTAssertNil(field.resultIcon, "An inline answer owns the space after the query")
        XCTAssertNil(field.completionText)

        controller.setMode(.main, initialQuery: "a")
        controller.apply([application("App Store")])
        XCTAssertNotNil(field.resultIcon)
        controller.setMode(.main, initialQuery: "")
        XCTAssertNil(field.resultIcon, "Clearing the query hides the icon at once")
        XCTAssertNil(field.completionText)
    }

    func testFilesAndClipboardScopesKeepTheClearButton() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .dark, query: "")
        defer { controller.dismiss(notify: false) }
        let file = RankedResult(
            entry: SearchEntry(id: "file:/tmp/Report.pdf", kind: .file, title: "Report.pdf", iconKey: "/tmp/Report.pdf",
                               target: .file(path: "/tmp/Report.pdf", isDirectory: false)),
            score: 1
        )
        controller.setMode(.fileSearch(query: "rep"), initialQuery: "rep")
        controller.apply([file])
        XCTAssertEqual(controller.selectedResultID, file.entry.id)
        XCTAssertNil(field.resultIcon)
        XCTAssertNil(field.completionText)
        XCTAssertTrue(field.showsClearButton)

        controller.setMode(.clipboard(query: "cl"), initialQuery: "cl")
        controller.apply([RankedResult(
            entry: SearchEntry(id: "clip:1", kind: .clipboard, title: "clipboard text", iconKey: "clipboard",
                               target: .clipboardItem(id: "1")),
            score: 1
        )])
        XCTAssertNil(field.resultIcon)
        XCTAssertNil(field.completionText)
        XCTAssertTrue(field.showsClearButton)
    }

    func testSymbolResultsShowTheirRowPlate() throws {
        _ = NSApplication.shared
        let (controller, field) = try presentedLiquidController(mode: .light, query: "vol")
        defer { controller.dismiss(notify: false) }
        let action = RankedResult(entry: try XCTUnwrap(ActionRegistry.definition(id: "audio.volumeUp")).searchEntry, score: 1)
        controller.apply([action])
        XCTAssertEqual(field.completionText, "ume Up")
        let icon = try XCTUnwrap(field.resultIcon)
        XCTAssertFalse(icon.isTemplate, "The plate, not a bare template glyph")
        XCTAssertEqual(icon.size, NSSize(width: LauncherLiquidGlassMetrics.resultIconSize, height: LauncherLiquidGlassMetrics.resultIconSize))
    }

    func testMinimalKeepsThePlainField() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
            preferences.mode = mode
            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences, force: true)
            controller.showForAutomatedTests()
            defer { controller.dismiss(notify: false) }
            controller.setMode(.main, initialQuery: "a")
            controller.apply([application("App Store")])
            let field = controller.searchFieldView
            field.layoutSubtreeIfNeeded()
            XCTAssertEqual(controller.selectedResultID, "/System/Applications/App Store.app")
            XCTAssertNil(field.resultIcon, "\(mode)")
            XCTAssertNil(field.completionText, "\(mode)")
            XCTAssertTrue(field.showsClearButton, "\(mode)")
            XCTAssertFalse(field.hidesInsertionPointForCompletion)
            XCTAssertEqual(field.searchMetrics, .figmaMinimal)
        }
    }

    // MARK: Icons

    func testSettingsPaneResultsShowTheSystemSettingsApplicationIcon() async throws {
        _ = NSApplication.shared
        let settingsApplication = try bitmap(.green)
        let requested = Mutex<[String]>([])
        let settingsPath = IconCache.systemSettingsBadgeIconKey
        let cache = IconCache(startsNativeIconResolution: false, applicationIconOperation: { url, _ in
            requested.withLock { $0.append(url.path) }
            return url.path == settingsPath ? settingsApplication : nil
        })
        let pane = SearchEntry(
            id: "setting:com.apple.Lock-Screen-Settings.extension",
            kind: .systemSetting,
            title: "Lock Screen",
            iconKey: "setting:com.apple.Lock-Screen-Settings.extension",
            target: .setting(route: nil)
        )
        let context = IconRenderContext(appearance: .light, pointSize: 45, backingScale: 2)
        _ = cache.searchFieldIcon(for: pane, context: context)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while cache.searchFieldIcon(for: pane, context: context) !== settingsApplication.image {
            guard ContinuousClock.now < deadline else { return XCTFail("The System Settings icon never arrived") }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(requested.withLock { $0 }, [IconCache.systemSettingsBadgeIconKey],
                       "Only the System Settings application is loaded, never the pane's artwork")
        XCTAssertEqual(IconCache.searchFieldIconKey(for: pane), IconCache.systemSettingsBadgeIconKey)
        let app = application("App Store").entry
        XCTAssertEqual(IconCache.searchFieldIconKey(for: app), app.iconKey)
    }

    // MARK: Preview parity

    func testSettingsPreviewShowsTheLaunchersIconAndCompletion() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            for design in LauncherDesign.allCases {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.mode = mode
                let configuration = LauncherPreviewRenderer().interactiveConfiguration(for: preferences)
                let preview = LauncherPreviewContentView(descriptor: configuration.descriptor, fixture: configuration.fixture,
                                                         iconProvider: LauncherPreviewIconProvider(), interactive: false)
                let window = BroccoliAppTestWindows.window(size: preview.frame.size)
                defer { window.orderOut(nil) }
                window.contentView = preview
                preview.prepareForCapture()
                let previewField = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)
                previewField.layoutSubtreeIfNeeded()

                let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
                controller.applyAppearance(preferences, force: true)
                controller.showForAutomatedTests()
                defer { controller.dismiss(notify: false) }
                controller.setMode(.main, initialQuery: configuration.fixture.query)
                controller.apply(configuration.fixture.results)
                let live = controller.searchFieldView
                live.layoutSubtreeIfNeeded()

                let label = "\(design.title) \(mode)"
                XCTAssertEqual(previewField.completionText, live.completionText, label)
                XCTAssertEqual(previewField.resultIconFrame, live.resultIconFrame, label)
                XCTAssertEqual(previewField.showsClearButton, live.showsClearButton, label)
                if design == .liquidGlass {
                    XCTAssertEqual(live.completionText, " Sharing.app — Open", label)
                    XCTAssertNotNil(previewField.resultIcon, label)
                    let previewHighlight = try XCTUnwrap(previewField.completionHighlightFrame, label)
                    let liveHighlight = try XCTUnwrap(live.completionHighlightFrame, label)
                    XCTAssertEqual(previewHighlight.minY, liveHighlight.minY, label)
                    XCTAssertEqual(previewHighlight.height, liveHighlight.height, label)
                    XCTAssertEqual(previewHighlight.minX, liveHighlight.minX, accuracy: 0.5, label)
                    XCTAssertEqual(previewHighlight.maxX, liveHighlight.maxX, accuracy: 0.5, label)
                } else {
                    XCTAssertNil(live.completionText, label)
                    XCTAssertNil(previewField.resultIcon, label)
                }
            }
        }
    }

    // MARK: Helpers

    private func presentedLiquidController(
        mode: LauncherAppearanceMode,
        query: String
    ) throws -> (LauncherPanelController, LauncherNativeSearchField) {
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = mode
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(preferences, force: true)
        controller.showForAutomatedTests()
        controller.setMode(.main, initialQuery: query)
        return (controller, controller.searchFieldView)
    }

    /// System applications, so their icons are on disk and arrive without waiting.
    private func application(_ title: String) -> RankedResult {
        let path = "/System/Applications/\(title).app"
        return RankedResult(
            entry: SearchEntry(id: path, kind: .application, title: title, iconKey: path,
                               target: .application(path: path, bundleIdentifier: nil)),
            score: 800
        )
    }

    private func bitmap(_ color: NSColor) throws -> MaterializedSystemSettingsIcon {
        let image = NSImage(size: NSSize(width: 45, height: 45))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: 45, height: 45).fill()
        image.unlockFocus()
        return try XCTUnwrap(SystemSettingsNativeIconResolver.materializeImage(image, pointSize: 45, backingScale: 2))
    }
}
