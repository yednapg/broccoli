import Foundation
import XCTest
@testable import BroccoliCore

final class SearchEngineTests: XCTestCase {
    private let engine = SearchEngine()

    func testNormalization() {
        XCTAssertEqual(SearchNormalizer.normalize("  CAFÉ　Tool  "), "cafe tool")
        XCTAssertEqual(SearchNormalizer.compact(" Wi‑Fi "), "wifi")
    }

    func testPunctuationInsensitiveTitleOutranksLooseSubstring() {
        let wifi = SearchEntry(
            id: "setting:wifi",
            kind: .systemSetting,
            title: "Wi-Fi",
            target: .setting(route: nil)
        )
        let swift = entry("swift", "Swift Playground.app")

        let results = engine.search(
            query: "wif",
            snapshot: .init(entries: [swift, wifi]),
            usage: [:]
        )

        XCTAssertEqual(results.first?.entry.id, "setting:wifi")
        XCTAssertEqual(results.first?.score, 800)
    }

    func testNumericOnlyQueryDoesNotMatchDigitsBuriedInCatalogText() {
        let numericApplication = entry("one-password", "1Password")
        let networkSetting = SearchEntry(
            id: "setting:network:8021x",
            kind: .systemSetting,
            title: "802.1X",
            target: .setting(route: nil)
        )
        let metadataMatch = SearchEntry(
            id: "setting:network",
            kind: .systemSetting,
            title: "Network",
            keywords: ["802.1X enterprise"],
            target: .setting(route: nil)
        )
        let snapshot = SearchSnapshot(entries: [networkSetting, metadataMatch, numericApplication])

        let results = engine.search(query: "1", snapshot: snapshot, usage: [:])

        XCTAssertEqual(results.map(\.entry.id), ["one-password"])
        XCTAssertEqual(
            engine.search(query: "802", snapshot: snapshot, usage: [:]).first?.entry.id,
            "setting:network:8021x"
        )
    }

    func testRankingRules() {
        let entries = [
            entry("exact", "Visual Studio Code"),
            entry("prefix", "Visual Studio Code Insiders"),
            entry("word", "The Visual Tool"),
            entry("acronym", "Very Special Companion"),
            entry("substring", "My Visualizer"),
            entry("keyword", "Editor", keywords: ["visual"]),
        ]
        let exact = engine.search(query: "visual studio code", snapshot: .init(entries: entries), usage: [:])
        XCTAssertEqual(exact.first?.entry.id, "exact")

        let acronym = engine.search(query: "vsc", snapshot: .init(entries: entries), usage: [:])
        XCTAssertEqual(acronym.first?.entry.id, "acronym")

        let keyword = engine.search(query: "visual", snapshot: .init(entries: [entries.last!]), usage: [:])
        XCTAssertEqual(keyword.first?.score, 350)
    }

    func testBonusesDoNotOutrankMatchClasses() {
        var prefix = entry("prefix", "Bluetooth Utility")
        let exact = entry("exact", "Bluetooth")
        prefix.isRunning = true
        let usage = [
            prefix.id: UsageRecord(selectionCount: 1_000, lastUsed: Date()),
        ]
        let results = engine.search(
            query: "bluetooth",
            snapshot: .init(entries: [prefix, exact]),
            usage: usage
        )
        XCTAssertEqual(results.first?.entry.id, "exact")
    }

    func testEmptyQueryIsBlankByDefault() {
        let recent = entry("recent", "Chromium")
        let results = engine.search(
            query: "",
            snapshot: .init(entries: [recent]),
            usage: [recent.id: UsageRecord(selectionCount: 2, lastUsed: Date())]
        )
        XCTAssertTrue(results.isEmpty)
    }

    func testEmptyQueryRecentsWhenEnabled() {
        let first = entry("a", "Alpha")
        let second = entry("b", "Beta")
        let results = engine.search(
            query: "",
            snapshot: .init(entries: [first, second]),
            usage: [second.id: UsageRecord(selectionCount: 2, lastUsed: Date())],
            preferences: SearchPreferences(recentItemsEnabled: true)
        )
        XCTAssertEqual(results.map(\.entry.id), ["b"])
    }

    func testDisabledCategories() {
        let app = entry("app", "Calendar")
        let setting = SearchEntry(
            id: "setting",
            kind: .systemSetting,
            title: "Calendar Accounts",
            target: .setting(route: nil)
        )
        let preferences = SearchPreferences(applicationsEnabled: false)
        let results = engine.search(
            query: "calendar",
            snapshot: .init(entries: [app, setting]),
            usage: [:],
            preferences: preferences
        )
        XCTAssertEqual(results.map(\.entry.id), ["setting"])
    }

    func testDeterministicTies() {
        let results = engine.search(
            query: "a",
            snapshot: .init(entries: [entry("2", "Alpine"), entry("1", "Alpha")]),
            usage: [:]
        )
        XCTAssertEqual(results.map(\.entry.id), ["1", "2"])
    }

    func testSingleCharacterMatchesOnlyTheStartsOfWords() {
        let results = engine.search(query: "j", snapshot: .init(entries: journalFixture), usage: [:])

        XCTAssertEqual(results.map(\.entry.id), ["journal", "setting:joining"],
                       "Letters inside words and keyword metadata must not flood a one-letter query")
    }

    func testSingleCharacterPutsTheMostSelectedMatchFirst() {
        let now = Date()
        let usage = [
            "setting:joining": UsageRecord(selectionCount: 12, lastUsed: now.addingTimeInterval(-3 * 86_400)),
            "setting:emoji": UsageRecord(selectionCount: 50, lastUsed: now),
        ]

        let results = engine.search(query: "j", snapshot: .init(entries: journalFixture), usage: usage, now: now)

        XCTAssertEqual(results.map(\.entry.id), ["setting:joining", "journal"],
                       "What the user picks for a letter leads, whether an app or a setting")
        XCTAssertFalse(results.contains { $0.entry.id == "setting:emoji" },
                       "Selection history never admits an entry the letter does not start")
    }

    func testSingleCharacterOrdersSelectedMatchesByHowOftenTheyWereChosen() {
        let now = Date()
        let entries = [entry("safari", "Safari"), entry("slack", "Slack"), entry("steam", "Steam")]
        let usage = [
            "slack": UsageRecord(selectionCount: 3, lastUsed: now),
            "steam": UsageRecord(selectionCount: 40, lastUsed: now),
        ]

        let results = engine.search(query: "s", snapshot: .init(entries: entries), usage: usage, now: now)

        XCTAssertEqual(results.map(\.entry.id), ["steam", "slack", "safari"])
    }

    func testSingleCharacterSelectionPriorityFollowsAdaptiveRanking() {
        let usage = ["setting:joining": UsageRecord(selectionCount: 12, lastUsed: Date())]

        let results = engine.search(
            query: "j",
            snapshot: .init(entries: journalFixture),
            usage: usage,
            preferences: SearchPreferences(adaptiveRankingEnabled: false)
        )

        XCTAssertEqual(results.first?.entry.id, "journal")
    }

    func testSingleCharacterKeepsApplicationsWhenPanesFillTheAlphabeticalWindow() {
        let panes = (0..<60).map { index in
            SearchEntry(
                id: "setting:\(index)",
                kind: .systemSetting,
                title: String(format: "Sa pane %02d", index),
                target: .setting(route: nil)
            )
        }
        let slack = entry("slack", "Slack")

        let results = engine.search(query: "s", snapshot: .init(entries: panes + [slack]), usage: [:], limit: 8)

        XCTAssertEqual(results.first?.entry.id, "slack")
    }

    private var journalFixture: [SearchEntry] {
        [
            entry("journal", "Journal"),
            SearchEntry(id: "setting:joining", kind: .systemSetting, title: "Joining a Wi-Fi network",
                        target: .setting(route: nil)),
            SearchEntry(id: "setting:emoji", kind: .systemSetting,
                        title: "Show keyboard and emoji viewers in menu bar", target: .setting(route: nil)),
            SearchEntry(id: "setting:layouts", kind: .systemSetting, title: "Keyboard layouts",
                        keywords: ["japanese"], target: .setting(route: nil)),
            SearchEntry(id: "setting:adjust", kind: .systemSetting,
                        title: "Use keyboard shortcuts to adjust zoom window", target: .setting(route: nil)),
        ]
    }

    func testAQueryMustStartOnAWordWhenSpacesAreRemoved() {
        let speech = SearchEntry(
            id: "speech",
            kind: .systemSetting,
            title: "Allow applications to access speech recognition",
            target: .setting(route: nil)
        )
        let repeats = SearchEntry(
            id: "repeats",
            kind: .systemSetting,
            title: "Ignore switch repeats",
            target: .setting(route: nil)
        )
        let canary = entry("canary", "Google Chrome Canary")
        let keyboard = SearchEntry(
            id: "keyboard",
            kind: .systemSetting,
            title: "Keyboard",
            keywords: ["backlight brightness"],
            target: .setting(route: nil)
        )
        let snapshot = SearchSnapshot(entries: [speech, repeats, canary, keyboard])

        let joinedInsideAWord = engine.search(query: "chr", snapshot: snapshot, usage: [:]).map(\.entry.id)
        XCTAssertEqual(joinedInsideAWord, ["canary"], "chr starts Chrome, not speech or switch")
        for query in ["sto", "echr", "lightbrightness"] {
            XCTAssertTrue(
                engine.search(query: query, snapshot: snapshot, usage: [:]).isEmpty,
                "\(query) begins inside a word"
            )
        }

        XCTAssertEqual(
            engine.search(query: "speechrecognition", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["speech"]
        )
        XCTAssertEqual(
            engine.search(query: "switchrepeats", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["repeats"]
        )
        XCTAssertEqual(
            engine.search(query: "chromecanary", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["canary"]
        )
        XCTAssertEqual(
            engine.search(query: "recognition", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["speech"]
        )
        XCTAssertEqual(
            engine.search(query: "backlightbrightness", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["keyboard"]
        )
    }

    func testSettingsMatchFromTheStartOfAWordWhileApplicationNamesMatchInside() {
        let encode = SearchEntry(
            id: "encode",
            kind: .systemSetting,
            title: "Encode media",
            target: .setting(route: nil)
        )
        let country = SearchEntry(
            id: "country",
            kind: .systemSetting,
            title: "Country code",
            target: .setting(route: nil)
        )
        let xcode = entry("xcode", "Xcode")
        let results = engine.search(
            query: "code",
            snapshot: SearchSnapshot(entries: [encode, country, xcode]),
            usage: [:]
        )

        XCTAssertEqual(results.map(\.entry.id), ["country", "xcode"])
    }

    func testAKeywordMatchesFromTheStartOfItsWord() {
        let layouts = SearchEntry(
            id: "layouts",
            kind: .systemSetting,
            title: "Keyboard layouts",
            keywords: ["Unicode", "Hex"],
            target: .setting(route: nil)
        )
        let xcode = entry("xcode", "Xcode")
        let snapshot = SearchSnapshot(entries: [layouts, xcode])

        XCTAssertEqual(
            engine.search(query: "code", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["xcode"]
        )
        XCTAssertEqual(
            engine.search(query: "uni", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["layouts"]
        )
        XCTAssertEqual(
            engine.search(query: "bright", snapshot: SearchSnapshot(entries: [
                SearchEntry(
                    id: "keyboard",
                    kind: .systemSetting,
                    title: "Keyboard",
                    keywords: ["backlight brightness"],
                    target: .setting(route: nil)
                )
            ]), usage: [:]).map(\.entry.id),
            ["keyboard"]
        )
    }

    func testMultiTermQueryRequiresEveryTermButCanMatchDifferentFields() {
        let keyboard = SearchEntry(
            id: "keyboard-brightness",
            kind: .systemSetting,
            title: "Illuminate keyboard",
            keywords: ["backlight brightness"],
            target: .setting(route: nil)
        )
        let display = SearchEntry(
            id: "display-brightness",
            kind: .systemSetting,
            title: "Display brightness",
            target: .setting(route: nil)
        )

        let results = engine.search(
            query: "keyboard brightness",
            snapshot: .init(entries: [display, keyboard]),
            usage: [:]
        )

        XCTAssertEqual(results.map(\.entry.id), ["keyboard-brightness"])
    }

    func testApplicationBundleNameIsTheNameBeforeAPartialAppExtension() {
        XCTAssertEqual(SearchNormalizer.applicationBundleName(in: "avec."), "avec")
        XCTAssertEqual(SearchNormalizer.applicationBundleName(in: "avec.a"), "avec")
        XCTAssertEqual(SearchNormalizer.applicationBundleName(in: "avec.ap"), "avec")
        XCTAssertEqual(SearchNormalizer.applicationBundleName(in: "avec.app"), "avec")
        XCTAssertEqual(SearchNormalizer.applicationBundleName(in: "example 5.app"), "example 5")
        XCTAssertNil(SearchNormalizer.applicationBundleName(in: "avec"))
        XCTAssertNil(SearchNormalizer.applicationBundleName(in: ".app"), "A name has to come first")
        XCTAssertNil(SearchNormalizer.applicationBundleName(in: "avec.apps"))
        XCTAssertNil(SearchNormalizer.applicationBundleName(in: "avec.x"))
        XCTAssertNil(SearchNormalizer.applicationBundleName(in: "802.1x"))
    }

    /// The launcher shows “Avec.app” and completes toward it, so typing the name out must
    /// never lose the application, as the reference interface never does.
    func testEveryPrefixOfAnApplicationsBundleFileNameFindsIt() {
        let avec = entry("avec", "Avec")
        let snapshot = SearchSnapshot(entries: [avec, entry("other", "Avenue")])
        for query in ["avec", "avec.", "avec.a", "avec.ap", "avec.app", "AVEC.APP", "Avec.App", " avec.ap "] {
            let results = engine.search(query: query, snapshot: snapshot, usage: [:])
            XCTAssertEqual(results.first?.entry.id, "avec", query)
            XCTAssertEqual(results.first?.score, 1_000, query)
        }
    }

    func testBundleFileNamesWithSpacesMatchEveryPrefix() {
        let snapshot = SearchSnapshot(entries: [
            entry("app-store", "App Store"),
            entry("example", "Example 5"),
            entry("example-preferences", "Example Preferences"),
        ])
        for (name, id) in [("App Store", "app-store"), ("Example 5", "example")] {
            for suffix in [".", ".a", ".ap", ".app"] {
                let query = name + suffix
                let results = engine.search(query: query, snapshot: snapshot, usage: [:])
                XCTAssertEqual(results.first?.entry.id, id, query)
                XCTAssertEqual(results.first?.score, 1_000, query)
            }
        }
        XCTAssertEqual(
            engine.search(query: "appstore.ap", snapshot: snapshot, usage: [:]).first?.entry.id,
            "app-store",
            "Words typed together name the application here as they do without the extension"
        )
    }

    func testABundleFileNameRanksTheApplicationAsItsBareNameDoes() {
        var avec = entry("avec", "Avec")
        avec.isRunning = true
        let snapshot = SearchSnapshot(entries: [avec, entry("avenue", "Avenue")])
        let now = Date()
        let usage = ["avec": UsageRecord(selectionCount: 4, lastUsed: now)]
        let bare = engine.search(query: "avec", snapshot: snapshot, usage: usage, now: now)
        let bareScore = bare.first { $0.entry.id == "avec" }?.score
        XCTAssertNotNil(bareScore)
        for query in ["avec.", "avec.a", "avec.ap", "avec.app"] {
            let results = engine.search(query: query, snapshot: snapshot, usage: usage, now: now)
            XCTAssertEqual(results.first { $0.entry.id == "avec" }?.score, bareScore, query)
        }
    }

    func testOnlyTheWholeNameContinuesIntoTheExtension() {
        let snapshot = SearchSnapshot(entries: [entry("avec", "Avec")])
        for query in ["ave.app", "vec.app", "avec.apps", "avec.x", "avec.ppa", ".app"] {
            XCTAssertFalse(
                engine.search(query: query, snapshot: snapshot, usage: [:]).contains { $0.entry.id == "avec" },
                query
            )
        }
        XCTAssertTrue(
            engine.search(
                query: "avec.app",
                snapshot: snapshot,
                usage: [:],
                preferences: SearchPreferences(applicationsEnabled: false)
            ).isEmpty,
            "Disabled applications stay out"
        )
    }

    func testOtherKindsDoNotMatchAnApplicationExtension() {
        let pane = SearchEntry(id: "setting:avec", kind: .systemSetting, title: "Avec", target: .setting(route: nil))
        let action = SearchEntry(id: "action:avec", kind: .action, title: "Avec", target: .action(id: "avec"))
        let file = SearchEntry(id: "file:avec", kind: .file, title: "Avec", target: .file(path: "/tmp/Avec", isDirectory: false))
        let snapshot = SearchSnapshot(entries: [pane, action, file])
        for query in ["avec.", "avec.ap", "avec.app"] {
            XCTAssertEqual(engine.search(query: query, snapshot: snapshot, usage: [:]), [], query)
        }
        // “a” still starts the word “avec”, as it did before applications read “.app”.
        XCTAssertEqual(
            Set(engine.search(query: "avec.a", snapshot: snapshot, usage: [:]).map(\.score)),
            [680]
        )

        let withApplication = SearchSnapshot(entries: [pane, action, file, entry("avec", "Avec")])
        for query in ["avec.", "avec.ap", "avec.app"] {
            XCTAssertEqual(
                engine.search(query: query, snapshot: withApplication, usage: [:]).map(\.entry.id),
                ["avec"],
                query
            )
        }
    }

    private func entry(_ id: String, _ title: String, keywords: [String] = []) -> SearchEntry {
        SearchEntry(
            id: id,
            kind: .application,
            title: title,
            keywords: keywords,
            target: .application(path: "/Applications/\(title).app", bundleIdentifier: nil)
        )
    }
}
