import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherReturnHintTests: XCTestCase {
    func testInlineAnswerShowsOnlyTheAnswerAndKeepsAccessibleCopyHelp() {
        let result = RankedResult(entry: SearchEntry(id: "calculator:answer", kind: .calculator,
            title: "42", target: .calculator(result: "42")), score: 1)
        XCTAssertEqual(LauncherInlineSuggestionManager.displayText(for: result, query: "6*7"), "= 42")
        XCTAssertEqual(LauncherInlineSuggestionManager.presentationText(for: result, query: "6*7"), "= 42")
        XCTAssertTrue(LauncherInlineSuggestionManager.accessibilityLabel(for: result, query: "6*7").contains("Return to copy"))
    }

    func testClipboardItemsNeverShowNumberedBadges() {
        for number in 1...9 {
            XCTAssertNil(LauncherReturnHint.badge(for: .clipboardItem(id: "item"),
                selected: false, numeric: "⌘\(number)"))
            XCTAssertEqual(LauncherReturnHint.badge(for: .clipboardItem(id: "item"),
                selected: true, numeric: "⌘\(number)"), "↩ Copy")
        }
    }

    func testSelectionAndScrollRefreshKeepReturnHint() {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
        })
        for design in LauncherDesign.allCases {
            let theme = renderer.interactiveConfiguration(for: .defaults(design: design)).descriptor
            for (target, phrase) in [(ExecutableTarget.clipboardItem(id: "test"), "Copy"),
                                     (.calculator(result: "42"), "Copy"),
                                     (.clipboardCommand, "Open"),
                                     (.file(path: "/tmp/test", isDirectory: false), "Open")] {
                let row = ResultRowView()
                let entry = SearchEntry(id: "fixture", kind: .clipboard, title: "Fixture", target: target)
                row.configure(result: RankedResult(entry: entry, score: 1),
                    icon: NSImage(size: NSSize(width: 32, height: 32)), confirmation: false,
                    row: 0, selected: true, theme: theme)
                let selectedBadge = "↩ \(phrase)"
                XCTAssertEqual(row.displayedShortcutBadge, selectedBadge)
                XCTAssertTrue(row.accessibilityHelp()?.contains("Press Return to " + phrase.lowercased()) == true)
                row.setShortcutBadge("⌘2")
                XCTAssertEqual(row.displayedShortcutBadge, selectedBadge)
                row.setSelected(false)
                XCTAssertEqual(row.displayedShortcutBadge, target == .clipboardItem(id: "test") ? "" : "⌘2")
                row.setSelected(true)
                XCTAssertEqual(row.displayedShortcutBadge, selectedBadge)
                XCTAssertNil(row.window)
            }
        }
    }

    func testFileHintFitsWithinResultViewportAndYieldsToTheSymbolAtNarrowWidths() throws {
        for design in LauncherDesign.allCases {
            let theme = LauncherThemeController().descriptor(for: .defaults(design: design))
            let cellInset = design == .liquidGlass
                ? LauncherLiquidGlassMetrics.resultSelectionHorizontalInset
                : LauncherMinimalMetrics.resultTableHorizontalInset
            let trailingInset = design == .liquidGlass
                ? LauncherLiquidGlassMetrics.resultTrailingInset : LauncherMinimalMetrics.resultTrailingInset
            for directory in [false, true] {
                let title = String(repeating: "long filename ", count: 20)
                let entry = SearchEntry(id: "fixture", kind: .file, title: title,
                    subtitle: "/parent/" + String(repeating: "nested/", count: 20),
                    target: .file(path: "/parent/test", isDirectory: directory))
                let viewportWidth = theme.width - 2 * cellInset
                let host = NSView(frame: .init(x: 0, y: 0, width: viewportWidth, height: theme.rowHeight))
                let row = ResultRowView()
                row.translatesAutoresizingMaskIntoConstraints = false
                host.addSubview(row)
                let rowWidth = row.widthAnchor.constraint(equalToConstant: viewportWidth)
                NSLayoutConstraint.activate([
                    row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    row.topAnchor.constraint(equalTo: host.topAnchor),
                    row.heightAnchor.constraint(equalToConstant: theme.rowHeight),
                    rowWidth,
                ])
                row.configure(result: .init(entry: entry, score: 1), icon: NSImage(size: NSSize(width: 32, height: 32)),
                              confirmation: false, row: 0, selected: true, theme: theme)
                host.layoutSubtreeIfNeeded()

                let fields = row.subviews.compactMap { $0 as? NSTextField }
                let hint = try XCTUnwrap(fields.first { $0.stringValue == "↩ Open" })
                let titleField = try XCTUnwrap(fields.first { $0.stringValue == title })
                let subtitle = try XCTUnwrap(fields.first { $0.stringValue == entry.subtitle })
                let hintRect = hint.alignmentRect(forFrame: hint.frame)
                XCTAssertEqual(hintRect.maxX, viewportWidth - trailingInset, accuracy: 0.5)
                XCTAssertGreaterThanOrEqual(hint.frame.width, hint.intrinsicContentSize.width)
                XCTAssertLessThan(titleField.frame.maxX, hint.frame.minX)
                XCTAssertLessThan(subtitle.frame.maxX, hint.frame.minX)

                let titleLeading = titleField.alignmentRect(forFrame: titleField.frame).minX
                rowWidth.constant = titleLeading + trailingInset + hintRect.width + 20
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(hint.stringValue, "↩")
                XCTAssertTrue(row.accessibilityHelp()?.contains("Press Return to open") == true)

                row.setSelected(false)
                XCTAssertEqual(hint.stringValue, "⌘1")
                rowWidth.constant = viewportWidth
                row.setSelected(true)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(hint.stringValue, "↩ Open")
            }
        }
    }

    func testLongFileHintStaysInsideTheLiveAndPreviewTableClips() throws {
        _ = NSApplication.shared
        let entry = SearchEntry(id: "fixture", kind: .file, title: String(repeating: "Long report ", count: 20),
                                subtitle: "/fixture/" + String(repeating: "nested/", count: 20),
                                target: .file(path: "/fixture/report.txt", isDirectory: false))
        let result = RankedResult(entry: entry, score: 1)
        for design in LauncherDesign.allCases {
            let preferences = LauncherAppearancePreferences.defaults(design: design)
            let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
            panel.applyAppearance(preferences)
            panel.setMode(.fileSearch(query: "report"), initialQuery: "report")
            panel.apply([result])
            let live = try XCTUnwrap(panel.visibilityIsolationWindow.contentView)
            let preview = LauncherPreviewContentView(
                descriptor: LauncherThemeController().descriptor(for: preferences),
                fixture: .init(query: "report", results: [result]),
                iconProvider: LauncherPreviewIconProvider(), interactive: false
            )
            preview.prepareForCapture()

            for root in [live, preview] {
                root.layoutSubtreeIfNeeded()
                let table = try XCTUnwrap(resultTable(in: root))
                let row = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultRowView)
                row.layoutSubtreeIfNeeded()
                let hint = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "↩ Open" })
                let clip = try XCTUnwrap(table.enclosingScrollView?.contentView)
                let hintBounds = hint.convert(hint.bounds, to: clip)
                XCTAssertGreaterThanOrEqual(hintBounds.minX, clip.bounds.minX)
                XCTAssertLessThanOrEqual(hintBounds.maxX, clip.bounds.maxX)
                XCTAssertGreaterThanOrEqual(hint.bounds.width, hint.intrinsicContentSize.width)
            }
            XCTAssertFalse(panel.isVisible)
        }
    }

    private func resultTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.resultTable(in: $0) }.first
    }
}
