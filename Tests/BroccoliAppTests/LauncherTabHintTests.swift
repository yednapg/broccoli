import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp
@MainActor final class LauncherTabHintTests: XCTestCase {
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
}
