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
}
