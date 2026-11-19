import AppKit
import BroccoliCore
import XCTest
import SwiftUI
@testable import BroccoliApp

@MainActor
final class FileSearchAccessTests: XCTestCase {
    func testLegacyPreferencesKeepTheirEnablementAndScope() throws {
        let preferences = try JSONDecoder().decode(FileSearchPreferences.self, from: Data(#"{"enabled":false}"#.utf8))
        XCTAssertFalse(preferences.enabled)
        XCTAssertEqual(preferences.scope, .allLocations)
        XCTAssertTrue(preferences.folders.isEmpty)
    }

    func testInvalidRestrictedPreferencesNeverWidenTheScope() throws {
        let preferences = try JSONDecoder().decode(FileSearchPreferences.self, from: Data(#"{"scope":"future-value","folders":[]}"#.utf8))
        XCTAssertEqual(preferences.scope, .selectedFolders)
        XCTAssertTrue(preferences.folders.isEmpty)
        let malformed = try JSONDecoder().decode(FileSearchPreferences.self, from: Data(#"{"enabled":false,"scope":123,"folders":"invalid"}"#.utf8))
        XCTAssertFalse(malformed.enabled)
        XCTAssertEqual(malformed.scope, .selectedFolders)
        XCTAssertTrue(malformed.folders.isEmpty)
    }

    func testFolderPreferencesRoundTripAndSanitizeOnlyFolders() throws {
        let preferences = FileSearchPreferences(enabled: false, scope: .selectedFolders, folders: [
            .init(path: "/Users/tester/Desktop", bookmark: Data([1])),
            .init(path: "/Users/tester/Desktop/../Desktop", bookmark: Data([2])),
            .init(path: "relative", bookmark: Data([3])),
            .init(path: "/Users/tester/Documents", bookmark: Data()),
        ])
        XCTAssertEqual(preferences.folders.count, 1)
        XCTAssertFalse(preferences.enabled)
        XCTAssertEqual(preferences.scope, .selectedFolders)
        let data = try PropertyListEncoder().encode(preferences)
        XCTAssertEqual(try PropertyListDecoder().decode(FileSearchPreferences.self, from: data), preferences)
    }

    func testScopeUsesDirectoryBoundariesAndKeepsExclusions() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let desktop = home.appendingPathComponent("Desktop")
        for path in ["/Users/tester/Desktop/black.png", "/Users/tester/Desktop/Subfolder/black.png"] {
            XCTAssertTrue(FileSearchPolicy.isAllowed(path: path, homeDirectory: home, searchScopes: [desktop]))
        }
        for path in ["/Users/tester/Desktop-copy/black.png", "/Users/tester/Documents/black.png",
                     "/Users/tester/Desktop/.secret/black.png", "/Users/tester/Desktop/App.app/black.png"] {
            XCTAssertFalse(FileSearchPolicy.isAllowed(path: path, homeDirectory: home, searchScopes: [desktop]))
        }
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/Users/tester/Library/black.png", homeDirectory: home, searchScopes: [home]))
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/Users/tester/Desktop/black.png", homeDirectory: home, searchScopes: []))
    }

    func testAccessRootsForRestrictedSearchNeverProbeOtherFolders() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let desktop = home.appendingPathComponent("Desktop")
        XCTAssertEqual(FileSearchFolderAccess.accessRoots(scopes: [desktop], home: home), [desktop])
        XCTAssertEqual(FileSearchFolderAccess.accessRoots(scopes: [home], home: home).map(\.lastPathComponent),
                       ["Desktop", "Documents", "Downloads"])
    }

    func testAvailableAndMissingFoldersAreDistinct() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(FileSearchFolderAccess.issue(for: folder))
        XCTAssertEqual(FileSearchFolderAccess.issue(for: folder.appendingPathComponent("missing"))?.reason, .unavailable)
    }

    func testUnreadableFolderRequiresAccessWithoutAttemptingSearch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        XCTAssertEqual(FileSearchFolderAccess.issue(for: folder)?.reason, .accessRequired)
    }

    func testSavedScopeAndFoldersReloadWithoutChangingOtherPreferences() throws {
        let suite = "FileSearchAccessTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.applicationsEnabled = false
        let files = FileSearchPreferences(scope: .selectedFolders, folders: [
            .init(path: NSHomeDirectory() + "/Desktop", bookmark: Data([1]))
        ])
        preferences.fileSearch = files
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.fileSearch, files)
        XCTAssertFalse(reloaded.applicationsEnabled)
    }

    func testPermissionRecoveryStaysSelectableBesideReadableMatches() {
        let issue = FileSearchAccessIssue(path: "/Users/tester/Desktop", reason: .accessRequired)
        let items = (0..<30).map { index in
            FileSearchItem(path: "/Users/tester/Documents/\(index).png", title: "\(index).png", subtitle: "Documents", isDirectory: false, modifiedAt: nil)
        }
        let results = FileSearchPresentation.results(for: .restricted(items: items, issues: [issue], needsFolders: false), query: "png", limit: 7)
        XCTAssertEqual(results.count, 7)
        XCTAssertEqual(results.last?.entry.title, "Allow access to Desktop…")
        XCTAssertEqual(results.last?.entry.target, .action(id: FileSearchPresentation.authorizePrefix + issue.path))
        XCTAssertEqual(results.last?.entry.kind, .file)
        XCTAssertEqual(results.first?.entry.title, "0.png")
    }

    func testEmptyScopeAndUnavailableFolderHaveActionableMessages() {
        let empty = FileSearchPresentation.results(for: .restricted(items: [], issues: [], needsFolders: true), query: "black", limit: 7)
        XCTAssertEqual(empty.first?.entry.title, "Choose folders to search…")
        XCTAssertEqual(empty.first?.entry.target, .action(id: FileSearchPresentation.chooseFoldersAction))
        let missing = FileSearchPresentation.results(for: .restricted(items: [], issues: [.init(path: "/Volumes/Work", reason: .unavailable)], needsFolders: false), query: "black", limit: 7)
        XCTAssertEqual(missing.first?.entry.title, "Reconnect Work…")
    }

    func testUnavailableIndexOpensSystemSettingsWithRecoveryGuidance() {
        let results = FileSearchPresentation.results(for: .unavailable, query: "report", limit: 7)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.entry.title, "File search is unavailable")
        XCTAssertEqual(results.first?.entry.subtitle,
                       "Open System Settings to check file indexing and search privacy.")
        XCTAssertEqual(results.first?.entry.target, .setting(route: nil))
    }

    func testEmptySelectedScopeReturnsRecoveryWithoutFallingBackToHome() async {
        let service = FileSearchService()
        service.configure(.init(scope: .selectedFolders))
        let completed = expectation(description: "Choose folders")
        service.search(query: "black.png", generation: 1, limit: 7) { generation, outcome in
            XCTAssertEqual(generation, 1)
            guard case .restricted(let items, let issues, let needsFolders) = outcome else {
                XCTFail("An empty selected scope must not search the home folder")
                return
            }
            XCTAssertTrue(items.isEmpty)
            XCTAssertTrue(issues.isEmpty)
            XCTAssertTrue(needsFolders)
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 2)
    }

    func testAllTypesBypassesTypeFilterButKeepsTheEmptySelectedScope() async {
        let service = FileSearchService()
        var preferences = FileSearchPreferences(scope: .selectedFolders)
        preferences.typeFilter = .init(mode: .selected, includesFolders: false)
        service.configure(preferences)
        let completed = expectation(description: "Selected folders remain required with All Types")
        service.search(query: "notes.pdf", generation: 1, limit: 7, usesAllTypes: true) { _, outcome in
            defer { completed.fulfill() }
            guard case .restricted(let items, _, let needsFolders) = outcome else {
                XCTFail("All Types must retain the selected-folder scope")
                return
            }
            XCTAssertTrue(items.isEmpty)
            XCTAssertTrue(needsFolders)
        }
        await fulfillment(of: [completed], timeout: 2)
    }

    func testInvalidBookmarkRequestsAccessWithoutSearchingElsewhere() async {
        let service = FileSearchService()
        service.configure(.init(scope: .selectedFolders, folders: [.init(path: NSHomeDirectory() + "/Desktop", bookmark: Data([0, 1]))]))
        let completed = expectation(description: "Restore access")
        service.search(query: "black.png", generation: 1, limit: 7) { _, outcome in
            guard case .restricted(let items, let issues, let needsFolders) = outcome else {
                XCTFail("A failed bookmark must not widen the search")
                return
            }
            XCTAssertTrue(items.isEmpty)
            XCTAssertEqual(issues.first?.reason, .accessRequired)
            XCTAssertFalse(needsFolders)
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 2)
    }

    func testLiveSelectedDesktopSearchWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["BROCCOLI_RUN_METADATA_TESTS"] == "1" else {
            throw XCTSkip("Live metadata integration is opt-in.")
        }
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        let file = desktop.appendingPathComponent("black.png")
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw XCTSkip("The diagnostic Desktop fixture is not present on this Mac.")
        }
        let bookmark = try desktop.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        let service = FileSearchService()
        service.configure(.init(scope: .selectedFolders, folders: [.init(path: desktop.path, bookmark: bookmark)]))
        let completed = expectation(description: "Selected Desktop file")
        var delivered = false
        service.search(query: "black.png", generation: 1, limit: 7) { _, outcome in
            guard !delivered, outcome.items.contains(where: { $0.path == file.path }) else { return }
            delivered = true
            XCTAssertTrue(outcome.items.allSatisfy { FileSearchFolderAccess.contains($0.path, in: desktop.path) })
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 5)
    }

    func testReplacedQueryCannotPublishItsAccessMessage() async {
        let service = FileSearchService()
        service.configure(.init(scope: .selectedFolders))
        let completed = expectation(description: "Latest generation only")
        service.searchUpdates(query: "old", generation: 1, limit: 7) { _, _, _ in XCTFail("Stale query completed") }
        service.searchUpdates(query: "new", generation: 2, limit: 7) { generation, _, finished in
            XCTAssertEqual(generation, 2)
            XCTAssertTrue(finished)
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 2)
    }

    func testRecoveryIsVisibleAndNoMatchIsInlineInBothDesigns() {
        _ = NSApplication.shared
        for design in [LauncherDesign.minimal, .liquidGlass] {
            let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
            panel.applyAppearance(.defaults(design: design), force: true)
            panel.setMode(.fileSearch(query: "black"), initialQuery: "black")
            let denied = FileSearchPresentation.results(for: .restricted(items: [], issues: [.init(path: "/Users/tester/Desktop", reason: .accessRequired)], needsFolders: false), query: "black", limit: 7)
            panel.apply(denied)
            XCTAssertEqual(panel.listedResultIDs, denied.map(\.entry.id))
            XCTAssertTrue(panel.isResultViewportVisible)
            XCTAssertNil(panel.inlineSuggestionText)
            panel.apply(FileSearchPresentation.results(for: .results([]), query: "black", limit: 7))
            XCTAssertEqual(panel.inlineSuggestionText, "— No files found")
            XCTAssertTrue(panel.listedResultIDs.isEmpty)
            XCTAssertFalse(panel.isResultViewportVisible)
        }
    }

    func testPresentationSnapshotsWhenRequested() async throws {
        guard let directory = ProcessInfo.processInfo.environment["BROCCOLI_FILE_SEARCH_RENDER_DIR"] else {
            throw XCTSkip("Visual diagnostic snapshots are opt-in.")
        }
        _ = NSApplication.shared
        let destination = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        func save(_ view: NSView, name: String) throws {
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: destination.appendingPathComponent(name + ".png"))
        }
        for (name, mode, scheme) in [("light", NSAppearance.Name.aqua, ColorScheme.light), ("dark", .darkAqua, .dark)] {
            for design in [LauncherDesign.minimal, .liquidGlass] {
                let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
                var appearance = LauncherAppearancePreferences.defaults(design: design)
                appearance.mode = name == "light" ? .light : .dark
                panel.applyAppearance(appearance, force: true)
                panel.showForAutomatedTests()
                panel.setMode(.fileSearch(query: "black.png"), initialQuery: "black.png")
                let recovery = FileSearchPresentation.results(for: .restricted(items: [], issues: [
                    .init(path: NSHomeDirectory() + "/Desktop", reason: .accessRequired)
                ], needsFolders: false), query: "black.png", limit: 7)
                panel.apply(recovery)
                try save(try XCTUnwrap(panel.visibilityIsolationWindow.contentView), name: "\(design.rawValue)-\(name)-access")
                panel.apply(FileSearchPresentation.results(for: .results([]), query: "black.png", limit: 7))
                try save(try XCTUnwrap(panel.visibilityIsolationWindow.contentView), name: "\(design.rawValue)-\(name)-no-files")
                panel.dismiss(notify: false)
            }
            let suite = "FileSearchVisualTests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = AppPreferences(defaults: defaults)
            for (state, folders) in [("empty", [FileSearchFolder]()), ("long", [FileSearchFolder(path: NSHomeDirectory() + "/Documents/A project with a long folder name and many nested folders/Design references", bookmark: Data([1]))])] {
                preferences.fileSearch = .init(scope: .selectedFolders, folders: folders)
                let root = NativeSettingsPane(title: "Files") {
                    FilesSettingsPane(destination: .section(.files), preferences: preferences, onNavigate: { _ in })
                }.environment(\.colorScheme, scheme)
                let window = NSWindow(contentRect: NSRect(x: -16_000, y: -16_000, width: 771, height: 680), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: mode)
                let host = NSHostingView(rootView: root)
                window.contentView = host
                window.orderFront(nil)
                window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                try save(host, name: "settings-\(name)-\(state)")
                window.close()
            }
        }
    }
}
