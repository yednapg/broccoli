import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherMainSearchMatchesTests: XCTestCase {
    func testCompletedBatchKeepsCatalogFirstAndReclaimsUnusedResultSlots() {
        let catalog = (0..<50).map { index in
            RankedResult(entry: SearchEntry(id: "app:\(index)", kind: .application,
                                            title: "App \(index)", target: .none), score: 1_000 - index)
        }
        let clipboard = (0..<14).map { index in
            RankedResult(entry: SearchEntry(id: "clipboard:\(index)", kind: .clipboard,
                                            title: "Clipboard \(index)", target: .none), score: 1_000 - index)
        }
        var matches = LauncherMainSearchMatches(catalog: catalog, noMatch: .inlineStatus,
                                                awaitingFiles: true, clipboard: clipboard)
        XCTAssertEqual(matches.results.count, 50)
        XCTAssertEqual(matches.results.filter { $0.entry.kind == .application }.count, 40)

        var fewerMatches = matches
        matches.finishFiles(.results((0..<14).map(file)))
        XCTAssertEqual(matches.results.count, 50)
        let expected = Array(repeating: SearchKind.application, count: 26)
            + Array(repeating: SearchKind.file, count: 14) + Array(repeating: SearchKind.clipboard, count: 10)
        XCTAssertEqual(matches.results.map(\.entry.kind), expected)
        XCTAssertEqual(LauncherSelection.preferredRow(preservingEntryID: "app:5", in: matches.results), 5)

        fewerMatches.finishFiles(.results([file(0)]))
        XCTAssertEqual(fewerMatches.results.count, 50)
        XCTAssertEqual(fewerMatches.results[39].entry.target, file(0).searchEntry.target)
        XCTAssertEqual(fewerMatches.results[40].entry.id, "clipboard:0")
        XCTAssertEqual(LauncherSelection.preferredRow(preservingEntryID: "clipboard:0", in: fewerMatches.results), 40)
    }

    func testFallbackWaitsAndLateFilesReplaceItWithoutShowingRecoveryRows() {
        var matches = LauncherMainSearchMatches(catalog: [], noMatch: .inlineStatus, awaitingFiles: true)
        XCTAssertTrue(matches.results.isEmpty)
        matches.allowsFallback = true
        XCTAssertEqual(matches.results.map(\.entry.kind), [.status])
        matches.finishFiles(.restricted(items: [file(0)], issues: [], needsFolders: true))
        XCTAssertEqual(matches.results.map(\.entry.target), [file(0).searchEntry.target])
    }

    func testLateFilesJoinLocalMatchesWithoutReplacingThem() {
        let app = RankedResult(entry: SearchEntry(id: "avec", kind: .application,
                                                  title: "Avec", target: .none), score: 1_000)
        var matches = LauncherMainSearchMatches(catalog: [app], noMatch: .inlineStatus, awaitingFiles: true)
        matches.finishFiles(.results([file(0)]))
        XCTAssertEqual(matches.results.map(\.entry.id), [app.entry.id, file(0).searchEntry.id])
        XCTAssertFalse(matches.awaitingFiles)
    }

    func testAnEmptyFinalBatchOffersFallbackWithoutWaitingForTheDeadline() {
        var matches = LauncherMainSearchMatches(catalog: [], noMatch: .inlineStatus, awaitingFiles: true)
        matches.finishFiles(.results([]))
        XCTAssertEqual(matches.results.map(\.entry.kind), [.status])
    }

    func testMainSourceSwitchesLeaveDedicatedModesAvailable() async throws {
        _ = NSApplication.shared
        let suite = "Broccoli.MainSearchSources.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.fileSearch = .init(scope: .selectedFolders)
        preferences.appearance.includesFilesInMainSearch = false
        preferences.webSearchEngine = .off
        preferences.clipboard.enabled = true

        let store = try ClipboardStore(inMemoryWithKeyData: Data(repeating: 7, count: 32))
        let item = try await store.save(
            payload: ClipboardPayload(items: [.init(representations: [
                .init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("Orchard".utf8)),
            ])]),
            kind: .text, preview: "Orchard", sourceBundleIdentifier: nil,
            retentionDays: 7, maximumItems: 10
        )
        let monitor = ClipboardMonitor(store: store, preferences: preferences.clipboard,
                                       pasteboard: NSPasteboard(name: .init(suite)))
        monitor.start()
        defer { monitor.stop() }
        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let coordinator = LauncherCoordinator(
            panel: panel, preferences: preferences,
            usageStore: UsageStore(fileURL: directory.appendingPathComponent("usage.json")),
            diagnosticsStore: DiagnosticsStore(fileURL: directory.appendingPathComponent("diagnostics.json")),
            windowManager: WindowManager(), clipboardMonitor: monitor
        )
        var clipboardCommand: SearchEntry?
        coordinator.onSearchSnapshotChanged = { snapshot in
            clipboardCommand = snapshot.entries.first { $0.target == .clipboardCommand }
        }
        let clipboardID = ClipboardArtworkProvider.entry(for: item).id
        try await waitFor { monitor.summaries.contains { $0.id == item.id } }

        func search(_ query: String) {
            panel.searchFieldView.stringValue = query
            panel.onQueryChanged?(query)
        }

        search("orchard")
        try await waitFor { panel.inlineSuggestionText?.contains("No results") == true }
        XCTAssertFalse(panel.listedResultIDs.contains(clipboardID))

        preferences.appearance.includesClipboardInMainSearch = true
        coordinator.updatePreferences()
        search("orchard")
        try await waitFor { panel.listedResultIDs.contains(clipboardID) }

        preferences.appearance.includesClipboardInMainSearch = false
        coordinator.updatePreferences()
        search("clipboard")
        try await waitFor { panel.listedResultIDs.contains("command:clipboard") }
        panel.onExecute?(.init(entry: try XCTUnwrap(clipboardCommand), score: 1))
        XCTAssertEqual(panel.searchAccessibilityLabel, "Search Clipboard History")
        XCTAssertTrue(panel.listedResultIDs.contains(clipboardID))

        panel.onCancel?()
        search("f orchard")
        try await waitFor { panel.listedResultIDs.contains(FileSearchPresentation.chooseFoldersAction) }
        XCTAssertEqual(panel.searchAccessibilityLabel, "Search Files")
        XCTAssertFalse(panel.isVisible)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition())
    }

    private func file(_ index: Int) -> FileSearchItem {
        FileSearchItem(path: "/folder/\(index)", title: "File \(index)", subtitle: "/folder",
                       isDirectory: false, modifiedAt: nil)
    }
}
