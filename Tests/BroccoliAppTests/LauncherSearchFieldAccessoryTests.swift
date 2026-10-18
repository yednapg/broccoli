import AppKit
import BroccoliCore
import Synchronization
import XCTest
@testable import BroccoliApp

/// Spotlight's field speaks for the selected result: its icon at the trailing end and the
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
            "A space, an em dash, and a space, as Spotlight sets it"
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

    func testPreviewCompletionFollowsInteractiveSelectionAndQuery() throws {
        _ = NSApplication.shared
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        let preview = LauncherPreviewContentView(
            descriptor: LauncherThemeController().descriptor(for: preferences),
            fixture: LauncherPreviewFixture(query: "s", results: [application("Safari"), application("Screens")]),
            iconProvider: LauncherPreviewIconProvider(), interactive: true)
        preview.prepareForCapture()
        let field = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)
        XCTAssertEqual(field.completionText, "afari.app — Open")
        XCTAssertTrue(preview.moveInteractiveSelection(up: false))
        XCTAssertEqual(field.completionText, "creens.app — Open")
        preview.setInteractiveQuery("saf")
        XCTAssertEqual(field.completionText, "ari.app — Open")
        XCTAssertEqual(field.stringValue, "saf")
    }

    private func application(_ title: String) -> RankedResult {
        RankedResult(entry: SearchEntry(id: title, kind: .application, title: title,
            target: .application(path: "/Applications/\(title).app", bundleIdentifier: nil)), score: 1)
    }
}
