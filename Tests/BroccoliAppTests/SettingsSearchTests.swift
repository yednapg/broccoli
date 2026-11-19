import Foundation
import XCTest
@testable import BroccoliApp

final class SettingsSearchTests: XCTestCase {
    func testEverySettingsPaneCanBeFoundByItsTitle() {
        for section in PreferencesSection.allCases {
            XCTAssertEqual(SettingsSearchItem.results(for: section.title).first?.destination, .section(section), section.title)
        }
    }

    func testVisibleControlNamesRevealTheirRows() {
        for (query, section, anchor) in [
            ("Home Currency", PreferencesSection.calculator, "Home Currency"),
            ("Significant Digits", .calculator, "Significant Digits"),
            ("Natural Phrasing", .calculator, "Natural Phrasing"),
            ("Maximum Items", .clipboard, "Maximum Items"),
            ("Sensitive Content", .clipboard, "Sensitive Content"),
            ("Clear Clipboard History", .clipboard, "Clear Clipboard History"),
            ("Snap by Dragging", .windows, "Snap by Dragging"),
            ("Resize Step", .windows, "Resize Step"),
            ("Version", .about, "Version"),
            ("GitHub", .about, "GitHub"),
            ("Launch at Login", .general, "Launch at Login"),
            ("Main Search Results", .appearance, "Main Search Results"),
            ("Files and Folders", .appearance, "Files and Folders"),
            ("Clipboard Items", .appearance, "Clipboard Items"),
            ("Show Subtitles For", .appearance, "Show Subtitles For"),
            ("App Subtitles", .appearance, "Show Subtitles For"),
            ("Folder Subtitles", .appearance, "Show Subtitles For"),
            ("Spotlight Shortcut Setup", .general, "Spotlight Shortcut Setup"),
        ] {
            let result = SettingsSearchItem.results(for: query).first
            XCTAssertEqual(result?.destination, .section(section), query)
            XCTAssertEqual(result?.anchor, anchor, query)
        }
    }

    func testRemovedAboutRowsHaveNoSearchTargets() {
        for id in ["privacy-summary", "project-website", "license"] {
            XCTAssertFalse(SettingsSearchItem.all.contains { $0.id == id })
        }
        XCTAssertTrue(SettingsSearchItem.results(for: "MIT License").isEmpty)
        XCTAssertTrue(SettingsSearchItem.results(for: "Your Data").isEmpty)
        XCTAssertTrue(SettingsSearchItem.results(for: "Project Website").isEmpty)
    }

    func testVersionDoesNotMatchInsideConversion() {
        let results = SettingsSearchItem.results(for: "version")
        XCTAssertEqual(results.first?.id, "version")
        XCTAssertFalse(results.contains { $0.destination.section == .calculator })
    }

    func testRemovedLocalDataRowsHaveNoSearchTargets() {
        for query in ["Clear Learned Usage", "reset ranking", "Application Catalog", "Clipboard History"] {
            let results = SettingsSearchItem.results(for: query)
            XCTAssertFalse(results.contains { $0.destination == .section(.privacy) }, query)
        }
        XCTAssertEqual(SettingsSearchItem.results(for: "Clipboard History").first?.destination, .section(.clipboard))
        XCTAssertEqual(SettingsSearchItem.results(for: "Adaptive Ranking").first?.destination, .section(.search))
    }

    func testCaptureChoicesAndResetRevealRealControls() {
        for (query, id, anchor) in [
            ("concealed content", "concealed-content", "Sensitive Content"),
            ("temporary", "temporary-content", "Temporary Content"),
            ("automatically generated", "generated-content", "Automatically Generated Content"),
            ("Reset Shortcuts to Defaults", "reset-shortcuts", "Reset Shortcuts…")
        ] {
            let result = SettingsSearchItem.results(for: query).first { $0.id == id }
            XCTAssertEqual(result?.anchor, anchor, query)
        }
        for id in ["file-index", "file-return", "file-reveal", "calculator-return", "item-limit", "recommended-shortcuts"] {
            XCTAssertFalse(SettingsSearchItem.all.contains { $0.id == id })
        }
    }

    func testSingleLetterUsesVisibleTitlesInRankOrder() {
        let results = SettingsSearchItem.results(for: "h")
        XCTAssertFalse(results.isEmpty)
        XCTAssertTrue(results.allSatisfy { $0.title.lowercased().split(whereSeparator: { !$0.isLetter }).contains { $0.hasPrefix("h") } })
        XCTAssertEqual(results.first?.id, "home-currency")
    }

    func testClipboardHistoryDoesNotIncludeKeywordOnlyCapacitySettings() {
        XCTAssertEqual(SettingsSearchItem.results(for: "clipboard history").map(\.id), ["clipboard", "clear-clipboard"])
    }

    func testWordsCanBeTypedSeparatelyAndOutOfOrder() {
        XCTAssertEqual(SettingsSearchItem.results(for: "launch login").first?.id, "login")
        XCTAssertEqual(SettingsSearchItem.results(for: "currency home").first?.id, "home-currency")
        XCTAssertEqual(SettingsSearchItem.results(for: "  HOME   CURR  ").first?.id, "home-currency")
    }

    func testIgnoredApplicationListsHaveDistinctContexts() {
        let results = SettingsSearchItem.results(for: "ignored applications")
        XCTAssertTrue(results.contains { $0.destination == .ignoredApplications && $0.subtitle == "Clipboard" })
        XCTAssertTrue(results.contains { $0.destination == .section(.windows) && $0.anchor == "Ignored Applications" })
        XCTAssertEqual(SettingsSearchItem.results(for: "window ignored applications").first?.id, "window-ignored-apps")
    }

    func testSearchResultsDoNotRepeatTitlesAsSubtitles() {
        XCTAssertTrue(SettingsSearchItem.all.allSatisfy { $0.title != $0.subtitle })
        XCTAssertEqual(Set(SettingsSearchItem.all.map(\.id)).count, SettingsSearchItem.all.count)
    }

    func testExactControlNameOutranksKeywordMatches() {
        XCTAssertEqual(SettingsSearchItem.results(for: "currency rates").first?.id, "currency-rates")
        XCTAssertEqual(SettingsSearchItem.results(for: "clipboard history").first?.id, "clipboard")
        XCTAssertTrue(SettingsSearchItem.results(for: "\n \t").isEmpty)
    }

    func testSearchMatcherMeasurements() {
        let queries = ["home currency", "version", "ignored applications", "launch login", "snap", "clipboard", "color", "about"]
        // The old matcher scanned every full string with a localized substring operation.
        // Compare both implementations on the same final catalog to isolate matcher cost.
        let haystacks = SettingsSearchItem.all.map { "\($0.title) \($0.subtitle) \($0.terms)" }
        var oldSamples: [Double] = []
        var newSamples: [Double] = []
        var consumed = 0
        for _ in 0..<80 {
            var start = CFAbsoluteTimeGetCurrent()
            for query in queries { consumed += haystacks.filter { $0.localizedCaseInsensitiveContains(query) }.count }
            oldSamples.append((CFAbsoluteTimeGetCurrent() - start) * 1_000 / Double(queries.count))
            start = CFAbsoluteTimeGetCurrent()
            for query in queries { consumed += SettingsSearchItem.results(for: query).count }
            newSamples.append((CFAbsoluteTimeGetCurrent() - start) * 1_000 / Double(queries.count))
        }
        oldSamples.sort()
        newSamples.sort()
        XCTAssertGreaterThan(consumed, 0)
        print(String(format: "SETTINGS matcher same %d entries: old median %.4f ms p95 %.4f ms; new median %.4f ms p95 %.4f ms", haystacks.count, oldSamples[40], oldSamples[75], newSamples[40], newSamples[75]))
    }
}
