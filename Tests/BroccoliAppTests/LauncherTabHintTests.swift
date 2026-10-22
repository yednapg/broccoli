import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// Liquid Glass shows the reference interface's Tab hint on the selected row Tab acts on, measured against
/// the reference interface's Dark capture on macOS 27: a Regular 10 phrase, then a 27.5 × 18-point “tab”
/// keycap with 5-point corners whose right edge is 20 points from the panel's, centered on
/// the band. Liquid Glass also names applications by their bundle file name, “Avec.app”.
@MainActor
final class LauncherTabHintTests: XCTestCase {
    private let clipboard = RankedResult(
        entry: SearchEntry(
            id: "command:clipboard", kind: .clipboard, title: "Clipboard History",
            subtitle: "Browse recent clipboard items", keywords: ["clip", "paste", "copy"],
            iconKey: "clipboard:command", target: .clipboardCommand),
        score: 900)

    private func application(_ title: String, path: String? = nil) -> RankedResult {
        let path = path ?? "/System/Applications/\(title).app"
        return RankedResult(
            entry: SearchEntry(id: path, kind: .application, title: title, iconKey: path,
                               target: .application(path: path, bundleIdentifier: nil)),
            score: 800)
    }

    private func theme(
        _ design: LauncherDesign = .liquidGlass,
        dark: Bool = true,
        contrast: Bool = false
    ) -> LauncherThemeDescriptor {
        var preferences = LauncherAppearancePreferences.defaults(design: design)
        preferences.mode = dark ? .dark : .light
        return LauncherThemeController().descriptor(
            for: preferences, reducedTransparency: false, increasedContrast: contrast)
    }

    private func row(_ result: RankedResult, selected: Bool, theme: LauncherThemeDescriptor) -> ResultRowView {
        _ = NSApplication.shared
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: theme.width - 2 * LauncherLiquidGlassMetrics.resultSelectionHorizontalInset,
                           height: theme.rowHeight)
        row.configure(result: result, icon: NSImage(size: NSSize(width: 45, height: 45)),
                      confirmation: false, row: 0, selected: selected, theme: theme)
        row.layoutSubtreeIfNeeded()
        return row
    }

    private func shortcutLabel(in row: ResultRowView) -> NSTextField? {
        row.subviews.compactMap { $0 as? NSTextField }.first { $0.alignment == .right }
    }

    // MARK: When the hint shows

    func testTabActsOnlyOnTheClipboardHistoryCommand() {
        XCTAssertEqual(LauncherModeController.modeEnteredByTab(on: clipboard.entry), .clipboard(query: ""))
        let others: [ExecutableTarget] = [
            .application(path: "/Applications/Avec.app", bundleIdentifier: nil), .setting(route: nil),
            .action(id: "screensaver.start"), .file(path: "/tmp/a", isDirectory: false),
            .calculator(result: "4"), .clipboardItem(id: "1"),
            .webSearch(url: URL(string: "https://example.com")!), .none,
        ]
        for target in others {
            let entry = SearchEntry(id: "\(target)", kind: .action, title: "x", target: target)
            XCTAssertNil(LauncherModeController.modeEnteredByTab(on: entry), "\(target)")
            XCTAssertNil(LauncherTabHint.phrase(for: entry), "\(target)")
        }
    }

    func testWordingComesFromTheModeItEnters() {
        XCTAssertEqual(LauncherTabHint.phrase(for: clipboard.entry), "Search Clipboard History")
        XCTAssertEqual(LauncherMode.clipboard(query: "").searchTitle, "Search Clipboard History")
        XCTAssertEqual(LauncherMode.fileSearch(query: "").searchTitle, "Search Files")
        XCTAssertEqual(LauncherMode.main.searchTitle, "Search Broccoli")

        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.setMode(.clipboard(query: ""))
        XCTAssertEqual(controller.searchAccessibilityLabel, LauncherTabHint.phrase(for: clipboard.entry),
                       "The hint names the search the field announces once Tab enters it")
    }

    func testHintShowsOnlyOnTheSelectedRowTabActsOn() throws {
        for dark in [false, true] {
            let theme = theme(dark: dark)
            let label = "dark \(dark)"
            let clipboardRow = row(clipboard, selected: false, theme: theme)
            XCTAssertFalse(clipboardRow.isShowingTabHint, label)
            XCTAssertFalse(try XCTUnwrap(shortcutLabel(in: clipboardRow)).isHidden, "Unselected rows keep ⌘1. \(label)")

            clipboardRow.setSelected(true)
            XCTAssertTrue(clipboardRow.isShowingTabHint, label)
            XCTAssertEqual(try XCTUnwrap(clipboardRow.tabHintView).phrase, "Search Clipboard History", label)
            XCTAssertTrue(try XCTUnwrap(shortcutLabel(in: clipboardRow)).isHidden, "The hint replaces ⌘1. \(label)")

            clipboardRow.setSelected(false)
            XCTAssertFalse(clipboardRow.isShowingTabHint, label)
            XCTAssertFalse(try XCTUnwrap(shortcutLabel(in: clipboardRow)).isHidden, label)

            let appRow = row(application("Automator"), selected: true, theme: theme)
            XCTAssertFalse(appRow.isShowingTabHint, "Tab does nothing on an application. \(label)")
            XCTAssertNil(appRow.tabHintView, "Rows Tab cannot act on carry no hint views. \(label)")
            XCTAssertFalse(try XCTUnwrap(shortcutLabel(in: appRow)).isHidden, label)

            // A prepared row reused for another result hides the hint it made before.
            appRow.configure(result: clipboard, icon: NSImage(size: NSSize(width: 45, height: 45)),
                             confirmation: false, row: 0, selected: true, theme: theme)
            XCTAssertTrue(appRow.isShowingTabHint, label)
            appRow.configure(result: application("Automator"), icon: NSImage(size: NSSize(width: 45, height: 45)),
                             confirmation: false, row: 0, selected: true, theme: theme)
            XCTAssertFalse(appRow.isShowingTabHint, label)
            XCTAssertFalse(try XCTUnwrap(shortcutLabel(in: appRow)).isHidden, label)
        }
    }

    func testShortcutsOffStillShowTheHint() throws {
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.showsShortcuts = false
        let theme = LauncherThemeController().descriptor(for: preferences, reducedTransparency: false, increasedContrast: false)
        let row = row(clipboard, selected: true, theme: theme)
        XCTAssertTrue(row.isShowingTabHint)
        XCTAssertTrue(try XCTUnwrap(shortcutLabel(in: row)).isHidden)
    }

    func testMinimalNeverShowsTheHint() throws {
        for dark in [false, true] {
            let theme = theme(.minimal, dark: dark)
            XCTAssertFalse(theme.showsTabHint)
            let row = row(clipboard, selected: true, theme: theme)
            XCTAssertFalse(row.isShowingTabHint)
            XCTAssertNil(row.tabHintView)
            XCTAssertEqual(try XCTUnwrap(shortcutLabel(in: row)).stringValue, "⌘1")
            XCTAssertFalse(try XCTUnwrap(shortcutLabel(in: row)).isHidden)
            XCTAssertEqual(row.accessibilityHelp(), "Browse recent clipboard items")
        }
    }

    // MARK: Geometry, type, and ink

    func testHintMetricsMatchNative() {
        typealias Metrics = LauncherLiquidGlassMetrics
        XCTAssertEqual(Metrics.tabHintFontSize, 10)
        XCTAssertEqual(Metrics.tabHintKeycapLabel, "tab")
        XCTAssertEqual(Metrics.tabHintKeycapFontSize, 10.5)
        XCTAssertEqual(Metrics.tabHintKeycapFontWeight, .semibold)
        XCTAssertEqual(LauncherTabHintView.keycapWidth, 27.5, "the reference interface's keycap measured 55 pixels at 2x")
        XCTAssertEqual(Metrics.tabHintKeycapHeight, 18)
        XCTAssertEqual(Metrics.tabHintKeycapCornerRadius, 5)
        XCTAssertEqual(Metrics.tabHintSpacing, 7.5)
        XCTAssertEqual(Metrics.tabHintTrailingInset, 20)
        XCTAssertEqual(Metrics.tabHintBaselineOffset, 4)
        XCTAssertEqual(Metrics.darkTabHintTextLift * 255, 66, accuracy: 0.001)
        XCTAssertEqual(Metrics.darkTabHintKeycapLift * 255, 35, accuracy: 0.001)
    }

    func testHintSitsWhereNativeDoesInTheLiveLauncherAndPreview() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = dark ? .dark : .light
            let theme = theme(dark: dark)
            let results = [clipboard, application("Automator")]

            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences, force: true)
            controller.showForAutomatedTests()
            defer { controller.dismiss(notify: false) }
            controller.setMode(.main, initialQuery: "clip")
            controller.apply(results)
            let liveRoot = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
            liveRoot.layoutSubtreeIfNeeded()
            let live = try assertNativeHint(in: liveRoot, theme: theme, "live dark \(dark)")

            let preview = LauncherPreviewContentView(
                descriptor: theme, fixture: LauncherPreviewFixture(query: "clip", results: results),
                iconProvider: LauncherPreviewIconProvider(), interactive: true)
            preview.prepareForCapture()
            let previewHint = try assertNativeHint(in: preview, theme: theme, "preview dark \(dark)")
            XCTAssertEqual(previewHint.keycap.minX, live.keycap.minX, accuracy: 0.001)
            XCTAssertEqual(previewHint.phrase.minX, live.phrase.minX, accuracy: 0.001)
            XCTAssertEqual(previewHint.keycap.midY - previewHint.band.midY, live.keycap.midY - live.band.midY, accuracy: 0.001)
        }
    }

    func testDarkAndLightInk() throws {
        let dark = theme(dark: true).tabHintInk
        XCTAssertEqual(dark.textBlend, .plusLighter)
        XCTAssertEqual(dark.keycapFillBlend, .plusLighter)
        XCTAssertNil(dark.keycapLabelBlend)
        XCTAssertEqual(try XCTUnwrap(dark.text.usingColorSpace(.sRGB)).redComponent * 255, 66, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(dark.keycapFill.usingColorSpace(.sRGB)).greenComponent * 255, 35, accuracy: 0.01)
        let label = try XCTUnwrap(dark.keycapLabel.usingColorSpace(.sRGB))
        XCTAssertEqual(label.redComponent, 1)
        XCTAssertEqual(label.alphaComponent, 1, "the reference interface's keycap label is white")

        let light = theme(dark: false).tabHintInk
        XCTAssertEqual(light.textBlend, .plusDarker)
        XCTAssertEqual(light.keycapFillBlend, .plusDarker)
        XCTAssertNil(light.keycapLabelBlend)
        XCTAssertEqual(try XCTUnwrap(light.text.usingColorSpace(.sRGB)).alphaComponent, 0.50, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(light.keycapFill.usingColorSpace(.sRGB)).alphaComponent * 255, 35, accuracy: 0.01)
        XCTAssertTrue(light.keycapLabel.isEqual(NSColor.labelColor))

        let row = row(clipboard, selected: true, theme: theme(dark: true))
        XCTAssertEqual(try XCTUnwrap(row.tabHintView).ink, dark, "The row draws the theme's ink")
    }

    func testHintInkTracksNeutralAccentAndReusedRowsInBothAppearances() throws {
        for dark in [false, true] {
            for contrast in [false, true] {
                let theme = theme(dark: dark, contrast: contrast)
                let row = row(clipboard, selected: true, theme: theme)
                let hint = try XCTUnwrap(row.tabHintView)
                let shortcut = try XCTUnwrap(shortcutLabel(in: row))
                var usesAccent = false
                row.selectionBandColor = { usesAccent ? .controlAccentColor : $0.selectionColor }

                for accent in [false, true, false] {
                    usesAccent = accent
                    row.setSelected(true)
                    XCTAssertTrue(row.tabHintView === hint)
                    XCTAssertTrue(row.isShowingTabHint)
                    XCTAssertTrue(shortcut.isHidden, "The hint still replaces the numeric shortcut")
                    XCTAssertEqual(hint.phrase, "Search Clipboard History")
                    XCTAssertEqual(LauncherModeController.modeEnteredByTab(on: clipboard.entry), .clipboard(query: ""))
                    let ink = try XCTUnwrap(hint.ink)
                    if accent || contrast {
                        XCTAssertTrue(ink.text.isEqual(theme.selectedTextColor))
                        XCTAssertTrue(ink.keycapFill.isEqual(theme.selectedTextColor))
                        XCTAssertTrue(ink.keycapLabel.isEqual(NSColor.controlAccentColor))
                        XCTAssertTrue(descendants(hint).allSatisfy { LauncherInkBlend.applied(to: $0) == nil },
                                      "No neutral blend survives on the accent hint")
                    } else {
                        XCTAssertEqual(ink, theme.tabHintInk, "Returning to automatic selection restores neutral ink")
                        XCTAssertEqual(descendants(hint).compactMap { LauncherInkBlend.applied(to: $0) },
                                       [dark ? .plusLighter : .plusDarker, dark ? .plusLighter : .plusDarker])
                    }
                }

                row.setSelected(false)
                XCTAssertFalse(row.isShowingTabHint)
                XCTAssertFalse(shortcut.isHidden)
                usesAccent = true
                row.configure(result: application("Automator"), icon: NSImage(size: NSSize(width: 45, height: 45)),
                              confirmation: false, row: 0, selected: true, theme: theme)
                XCTAssertFalse(row.isShowingTabHint, "Reusing the row does not give an application Tab behavior")
                XCTAssertFalse(shortcut.isHidden)
                row.configure(result: clipboard, icon: NSImage(size: NSSize(width: 45, height: 45)),
                              confirmation: false, row: 0, selected: true, theme: theme)
                XCTAssertTrue(row.tabHintView === hint)
                XCTAssertTrue(row.isShowingTabHint)
                XCTAssertTrue(shortcut.isHidden)
                XCTAssertTrue(try XCTUnwrap(hint.ink).text.isEqual(theme.selectedTextColor))
            }
        }
    }

    /// Increase Contrast's band is the solid accent. The phrase takes the selected title's
    /// color and the keycap inverts to a solid plate labeled in the accent, so both stay legible.
    func testIncreaseContrastKeepsTheHintLegibleOnTheAccent() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let theme = theme(dark: dark, contrast: true)
            let ink = theme.tabHintInk
            let label = "dark \(dark)"
            XCTAssertTrue(ink.text.isEqual(theme.selectedTextColor), label)
            XCTAssertTrue(ink.keycapFill.isEqual(theme.selectedTextColor), label)
            XCTAssertTrue(ink.keycapLabel.isEqual(theme.selectionColor), label)
            XCTAssertNil(ink.textBlend, label)
            XCTAssertNil(ink.keycapFillBlend, label)
            XCTAssertNil(ink.keycapLabelBlend, label)

            let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
            var ratios: (title: CGFloat, phrase: CGFloat, keycap: CGFloat) = (0, 0, 0)
            appearance.performAsCurrentDrawingAppearance {
                let band = theme.selectionColor
                ratios = (
                    Self.contrast(theme.selectedTextColor, band),
                    Self.contrast(ink.text, band),
                    Self.contrast(ink.keycapLabel, ink.keycapFill)
                )
            }
            XCTAssertGreaterThan(ratios.title, 1.5, label)
            XCTAssertEqual(ratios.phrase, ratios.title, accuracy: 0.001, "As legible as a selected title. \(label)")
            XCTAssertEqual(ratios.keycap, ratios.title, accuracy: 0.001, "The inverted keycap too. \(label)")

            let row = row(clipboard, selected: true, theme: theme)
            let title = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "Clipboard History" })
            XCTAssertTrue(title.textColor?.isEqual(ink.text) == true, "The phrase matches the selected title. \(label)")
        }
    }

    // MARK: Accessibility

    func testVoiceOverHearsTheHintInTheRowsHelp() throws {
        let theme = theme()
        let row = row(clipboard, selected: false, theme: theme)
        XCTAssertEqual(row.accessibilityLabel(), "Clipboard History")
        XCTAssertEqual(row.accessibilityHelp(), "Browse recent clipboard items")
        let hint = try XCTUnwrap(row.tabHintView)
        XCTAssertFalse(hint.isAccessibilityElement(), "Not a separate focus stop")
        XCTAssertTrue(hint.subviews.allSatisfy { !$0.isAccessibilityElement() })

        row.setSelected(true)
        XCTAssertEqual(row.accessibilityHelp(), "Browse recent clipboard items. Press Tab to search Clipboard History")
        row.setSelected(false)
        XCTAssertEqual(row.accessibilityHelp(), "Browse recent clipboard items")
        XCTAssertEqual(LauncherTabHint.accessibilityHelp(subtitle: "", phrase: "Search Files"), "Press Tab to search Files")
    }

    // MARK: Live launcher

    func testHintFollowsTheSelectionAndTabStillEntersClipboard() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass), force: true)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        var executed: RankedResult?
        controller.onExecute = { executed = $0 }
        controller.setMode(.main, initialQuery: "a")
        controller.apply([application("Automator"), clipboard])
        let root = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
        func rows() -> [ResultRowView] {
            descendants(root).compactMap { $0 as? ResultRowView }.filter { $0.window != nil }
                .sorted { $0.convert($0.bounds, to: nil).minY > $1.convert($1.bounds, to: nil).minY }
        }
        XCTAssertEqual(rows().count, 2)
        XCTAssertFalse(rows().contains { $0.isShowingTabHint }, "The selected application has no hint")

        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(controller.selectedResultID, "command:clipboard")
        XCTAssertEqual(rows().map(\.isShowingTabHint), [false, true])
        XCTAssertEqual(rows().map { shortcutLabel(in: $0)?.isHidden }, [false, true])

        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertTab(_:))))
        XCTAssertEqual(executed, clipboard)

        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(rows().map(\.isShowingTabHint), [false, false])
    }

    // MARK: “.app”

    func testOnlyLiquidGlassApplicationsShowTheirBundleFileName() {
        let liquid = theme()
        let minimal = theme(.minimal)
        let avec = application("Avec", path: "/Applications/Avec.app").entry
        XCTAssertEqual(liquid.displayedTitle(for: avec), "Avec.app")
        XCTAssertEqual(liquid.displayedTitle(for: application("Example 5", path: "/Applications/Example 5.app/").entry), "Example 5.app")
        XCTAssertEqual(minimal.displayedTitle(for: avec), "Avec", "Minimal is unchanged")
        XCTAssertEqual(theme(dark: false).displayedTitle(for: avec), "Avec.app")
        XCTAssertEqual(theme(contrast: true).displayedTitle(for: avec), "Avec.app")

        // An application not titled by its file name keeps its title.
        let renamed = application("Visual Studio Code", path: "/Applications/Code.app").entry
        XCTAssertEqual(liquid.displayedTitle(for: renamed), "Visual Studio Code")
        let notABundle = SearchEntry(id: "x", kind: .application, title: "Tool", target: .application(path: "/usr/bin/Tool", bundleIdentifier: nil))
        XCTAssertEqual(liquid.displayedTitle(for: notABundle), "Tool")

        let others: [SearchEntry] = [
            SearchEntry(id: "s", kind: .systemSetting, title: "Avec", target: .setting(route: nil)),
            ActionRegistry.definition(id: "screensaver.start")!.searchEntry,
            SearchEntry(id: "f", kind: .file, title: "Avec", target: .file(path: "/Users/me/Avec.app", isDirectory: true)),
            clipboard.entry,
            SearchEntry(id: "c", kind: .clipboard, title: "copied", target: .clipboardItem(id: "1")),
            SearchEntry(id: "k", kind: .calculator, title: "4", target: .calculator(result: "4")),
            SearchEntry(id: "w", kind: .webSearch, title: "Search Google for “avec”", target: .webSearch(url: URL(string: "https://google.com")!)),
            SearchEntry(id: "n", kind: .status, title: "No results", target: .none),
        ]
        for entry in others {
            XCTAssertEqual(liquid.displayedTitle(for: entry), entry.title, "\(entry.kind)")
        }
    }

    func testRowsShowTheFileNameButVoiceOverReadsTheAppName() throws {
        let avec = application("Automator")
        for design in LauncherDesign.allCases {
            let theme = theme(design)
            let row = row(avec, selected: true, theme: theme)
            let title = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first { !$0.isHidden && $0.alignment != .right })
            XCTAssertEqual(title.stringValue, design == .liquidGlass ? "Automator.app" : "Automator", design.title)
            XCTAssertEqual(row.accessibilityLabel(), "Automator", design.title)
        }
    }

    func testCompletionContinuesTheDisplayedName() {
        typealias Policy = LauncherSearchFieldAccessoryPolicy
        XCTAssertEqual(Policy.completionText(title: "Avec.app", kind: .application, query: "avec"), ".app — Open")
        XCTAssertEqual(Policy.completionText(title: "Avec.app", kind: .application, query: "AVEC"), ".app — Open")
        XCTAssertEqual(Policy.completionText(title: "Avec.app", kind: .application, query: "avec."), "app — Open")
        XCTAssertEqual(Policy.completionText(title: "Avec.app", kind: .application, query: "avec.ap"), "p — Open")
        XCTAssertEqual(Policy.completionText(title: "Avec.app", kind: .application, query: "avec.app"), " — Open")
        XCTAssertNil(Policy.completionText(title: "Avec.app", kind: .application, query: "avec.x"))
        XCTAssertNil(Policy.completionText(title: "Avec.app", kind: .application, query: "avec app"),
                     "A space does not stand for the dot")
    }

    /// Search keeps the application for every character of its file name, so the result and
    /// its completion never vanish while the user types “.app”.
    func testEveryPrefixOfTheFileNameKeepsTheResultAndItsCompletion() throws {
        typealias Policy = LauncherSearchFieldAccessoryPolicy
        let liquid = theme()
        let entries = [
            application("Avec", path: "/Applications/Avec.app").entry,
            application("Example 5", path: "/Applications/Example 5.app").entry,
        ]
        let snapshot = SearchSnapshot(entries: entries)
        for entry in entries {
            let fileName = liquid.displayedTitle(for: entry)
            for length in entry.title.count...fileName.count {
                let query = String(fileName.prefix(length)).lowercased()
                let result = try XCTUnwrap(
                    SearchEngine().search(query: query, snapshot: snapshot, usage: [:]).first, query)
                XCTAssertEqual(result.entry.id, entry.id, query)
                XCTAssertEqual(
                    Policy.completionText(title: liquid.displayedTitle(for: result.entry), kind: .application, query: query),
                    "\(fileName.dropFirst(length)) — Open",
                    query
                )
            }
        }
    }

    func testLiveFieldCompletesAsAvecAppOpenAndExecutesTheUnchangedEntry() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass), force: true)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        var executed: RankedResult?
        var queries: [String] = []
        controller.onExecute = { executed = $0 }
        controller.onQueryChanged = { queries.append($0) }
        let avec = application("Avec", path: "/Applications/Avec.app")
        controller.setMode(.main, initialQuery: "avec")
        controller.apply([avec])
        let field = controller.searchFieldView
        field.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.completionText, ".app — Open")
        XCTAssertEqual("avec" + (field.completionText ?? ""), "avec.app — Open")
        XCTAssertEqual(controller.query, "avec", "The suffix is never part of the query")

        let editor = try XCTUnwrap(controller.visibilityIsolationWindow.firstResponder as? NSTextView)
        editor.insertText(".a", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.completionText, "pp — Open", "Typing the suffix keeps completing it")
        XCTAssertEqual(queries.last, "avec.a", "The typed suffix is an ordinary query")

        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(executed?.entry, avec.entry, "Execution, usage, and recents see the original entry")
        XCTAssertEqual(executed?.entry.title, "Avec")
    }

    func testSearchStillMatchesAndRanksByTheEntryTitle() {
        let avec = application("Avec", path: "/Applications/Avec.app").entry
        let snapshot = SearchSnapshot(entries: [avec])
        let results = SearchEngine().search(query: "avec", snapshot: snapshot, usage: [:])
        XCTAssertEqual(results.map(\.entry.id), [avec.id])
        XCTAssertEqual(results.first?.entry.title, "Avec")
        XCTAssertEqual(avec.normalizedTitle, "avec")
    }

    // MARK: Helpers

    private struct HintFrames {
        let keycap: NSRect
        let phrase: NSRect
        let band: NSRect
    }

    /// Frames measured from the panel's top-left corner.
    private func assertNativeHint(
        in root: NSView,
        theme: LauncherThemeDescriptor,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> HintFrames {
        let rows = descendants(root).compactMap { $0 as? ResultRowView }.filter { $0.isShowingTabHint }
        XCTAssertEqual(rows.count, 1, label, file: file, line: line)
        let row = try XCTUnwrap(rows.first, label, file: file, line: line)
        row.layoutSubtreeIfNeeded()
        let hint = try XCTUnwrap(row.tabHintView, label, file: file, line: line)
        let keycap = panelRect(hint.keycapFrame, from: hint, in: root)
        let phrase = panelRect(hint.phraseFrame, from: hint, in: root)
        let band = panelRect(row.selectionBandView.bounds, from: row.selectionBandView, in: root)
        XCTAssertEqual(keycap.width, 27.5, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(keycap.height, 18, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(keycap.maxX, theme.width - 20, accuracy: 0.001, "20 points from the panel's edge. \(label)", file: file, line: line)
        XCTAssertEqual(band.maxX - keycap.maxX, 10, accuracy: 0.001, "10 points inside the band. \(label)", file: file, line: line)
        XCTAssertEqual(keycap.midY, band.midY, accuracy: 0.001, "Centered on the band. \(label)", file: file, line: line)
        XCTAssertEqual(keycap.minX - phrase.maxX, 7.5, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(phrase.height, 18, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(hint.baseline - hint.bounds.height / 2, 4, accuracy: 0.001, label, file: file, line: line)
        return HintFrames(keycap: keycap, phrase: phrase, band: band)
    }

    private func panelRect(_ rect: NSRect, from view: NSView, in root: NSView) -> NSRect {
        let converted = view.convert(rect, to: root)
        let top = root.isFlipped ? converted.minY : root.bounds.height - converted.maxY
        return NSRect(x: converted.minX, y: top, width: converted.width, height: converted.height)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    /// WCAG contrast between two colors resolved in the current drawing appearance.
    private static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
        }
        let (l1, l2) = (luminance(a), luminance(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}
