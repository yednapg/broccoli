import Foundation
import Synchronization
import XCTest
@testable import BroccoliCore

final class SearchCancellationTests: XCTestCase {
    func testCompletePrefixCandidatesKeepFilteringRankingAndGrouping() {
        let now = Date(timeIntervalSince1970: 10_000)
        let kinds: [SearchKind] = [.application, .systemSetting, .action]
        let entries = (0..<12).map { index in
            SearchEntry(id: "entry:\(index)", kind: kinds[index % 3],
                title: "Application Item \(index)", target: .none, isRunning: index == 9)
        }
        let snapshot = SearchSnapshot(entries: entries)
        // Adding an unrelated entry forces the general candidate construction path
        // without changing any matching title, score, usage, or relative sort order.
        let general = SearchSnapshot(entries: entries + [
            SearchEntry(id: "unrelated", kind: .application, title: "ZZZ Unrelated", target: .none)
        ])
        let usage = ["entry:11": UsageRecord(selectionCount: 50, lastUsed: now)]
        let engine = SearchEngine()
        for mask in 0..<8 {
            let preferences = SearchPreferences(applicationsEnabled: mask & 1 != 0,
                settingsEnabled: mask & 2 != 0, actionsEnabled: mask & 4 != 0)
            for query in ["application", "application item", "application application",
                          "application 11", "11 application", "application item 11",
                          "application missing", "missing application", "application item 9.ap"] {
                let results = engine.search(query: query, snapshot: snapshot, usage: usage,
                    preferences: preferences, now: now)
                XCTAssertEqual(results, engine.search(query: query, snapshot: general, usage: usage,
                    preferences: preferences, now: now), "\(query), source mask \(mask)")
                XCTAssertTrue(results.allSatisfy { preferences.includes($0.entry) })
                XCTAssertLessThanOrEqual(results.filter { $0.entry.kind == .systemSetting }.count, 3)
                if preferences.actionsEnabled && !query.contains("missing") && !query.hasSuffix(".ap") {
                    XCTAssertEqual(results.first?.entry.id, "entry:11")
                }
                if query.contains("missing") { XCTAssertTrue(results.isEmpty) }
                if query.hasSuffix(".ap") && preferences.applicationsEnabled {
                    XCTAssertEqual(results.first?.entry.id, "entry:9")
                    XCTAssertEqual(results.first?.score, 1_020)
                }
            }
        }
    }

    func testCompleteAcronymIndexStillRequiresActualMultiwordMatches() {
        let snapshot = SearchSnapshot(entries: [
            SearchEntry(id: "code", kind: .application, title: "Visual Studio Code", target: .none),
            SearchEntry(id: "cat", kind: .application, title: "Very Small Cat", target: .none)
        ])
        XCTAssertEqual(snapshot.highPrefixIndex["vsc"]?.count, snapshot.entries.count)
        let results = SearchEngine().search(query: "vsc vsc", snapshot: snapshot, usage: [:])
        XCTAssertTrue(results.isEmpty, "An acronym candidate must not bypass multiword scoring")
    }

    func testRepeatedTokensKeepMatchesWithoutInflatingScores() {
        let snapshot = SearchSnapshot(entries: [
            SearchEntry(id: "one", kind: .application, title: "Application One", target: .none),
            SearchEntry(id: "phrase", kind: .application, title: "Application Application", target: .none)
        ])
        let engine = SearchEngine()
        let twice = engine.search(query: "application application", snapshot: snapshot, usage: [:])
        let repeated = engine.search(query: Array(repeating: "application", count: 1000).joined(separator: " "), snapshot: snapshot, usage: [:])
        XCTAssertEqual(Set(repeated.map(\.entry.id)), ["one", "phrase"])
        XCTAssertEqual(twice.first?.entry.id, "phrase", "Exact repeated-word names still receive exact-title priority")
        XCTAssertEqual(repeated.first { $0.entry.id == "one" }?.score, twice.first { $0.entry.id == "one" }?.score)
    }

    func testCancellationNeverReturnsPartialResults() {
        let snapshot = SearchSnapshot(entries: (0..<1000).map {
            SearchEntry(id: "\($0)", kind: .application, title: "Application Item \($0)", target: .none)
        })
        let checks = Mutex(0)
        let results = SearchEngine().search(query: "application item", snapshot: snapshot, usage: [:], isCancelled: {
            checks.withLock { count in count += 1; return count >= 4 }
        })
        XCTAssertTrue(results.isEmpty)
        XCTAssertGreaterThanOrEqual(checks.withLock { $0 }, 4)
        XCTAssertTrue(SearchEngine().search(query: "app", snapshot: snapshot, usage: [:], isCancelled: { true }).isEmpty)
    }
}
