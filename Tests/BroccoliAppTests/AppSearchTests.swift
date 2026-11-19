import Foundation
import CoreServices
import XCTest
import BroccoliCore
@testable import BroccoliApp

@MainActor
final class AppSearchTests: XCTestCase {
    func testAutomationPreflightTargetsTheRunningProcessInsteadOfAnApplicationURL() throws {
        let pid: pid_t = 12345
        let target = try XCTUnwrap(AutomationPermissionChecker.targetDescriptor(processIdentifier: pid))
        XCTAssertEqual(target.descriptorType, typeKernelProcessID)
        var expected = pid
        XCTAssertEqual(target.data, withUnsafeBytes(of: &expected) { Data($0) })
        XCTAssertNil(AutomationPermissionChecker.targetDescriptor(processIdentifier: 0))
        XCTAssertNil(AutomationPermissionChecker.targetDescriptor(processIdentifier: -1))
    }

    func testAutomationStatesOfferConsentAndRecoveryWithoutAssumingAccess() {
        let states: [(OSStatus, AppSearchAvailability)] = [
            (noErr, .ready),
            (OSStatus(errAEEventWouldRequireUserConsent), .accessRequired),
            (OSStatus(errAEEventNotPermitted), .denied),
            (OSStatus(paramErr), .unavailable("Automation access could not be checked")),
        ]
        for (status, expected) in states {
            XCTAssertEqual(ScriptAppSearchProvider.availability(for:
                AutomationPermissionState.from(status: status, targetIsInstalled: true)), expected)
        }
        XCTAssertEqual(ScriptAppSearchProvider.availability(for: .targetUnavailable), .startRequired)
    }

    func testDiscoveryUsesBundleIdentityNotNameOrInstallationFolder() throws {
        func app(_ title: String, _ bundle: String, _ path: String) -> SearchEntry {
            SearchEntry(id: path, kind: .application, title: title,
                        target: .application(path: path, bundleIdentifier: bundle))
        }
        let local = app("Courrier", "com.apple.mail", "/Applications/Courrier.app")
        let external = app("Mail", "com.apple.mail", "/Volumes/Test/Mail.app")
        let impostor = app("Mail", "org.example.mail", "/Applications/Mail.app")
        let first = try XCTUnwrap(AppSearchRegistry.scope(for: local))
        let second = try XCTUnwrap(AppSearchRegistry.scope(for: external))
        XCTAssertEqual(first.providerID, "mail")
        XCTAssertEqual(first.title, "Courrier")
        XCTAssertNotEqual(first, second)
        XCTAssertNil(AppSearchRegistry.scope(for: impostor))
        XCTAssertEqual(LauncherModeController.modeEnteredByTab(on: local), .appSearch(scope: first, query: ""))
        XCTAssertEqual(local.target, .application(path: first.applicationPath, bundleIdentifier: first.bundleIdentifier))
        XCTAssertNil(LauncherModeController.modeEnteredByTab(on: impostor))
    }

    func testMailNoResultsIsInlineWithNoRowsToExpandThePanel() {
        let scope = AppSearchScope(providerID: "mail", bundleIdentifier: "com.apple.mail",
                                   applicationPath: "/Applications/Mail.app", title: "Mail")
        let results = LauncherCoordinator.appSearchResults([], scope: scope, status: "No results")
        let inline = LauncherInlineSuggestionManager.suggestion(from: results, mode: .appSearch(scope: scope, query: "example"))
        XCTAssertEqual(inline?.entry.title, "No results")
        XCTAssertTrue(results.filter { $0.entry.id != inline?.entry.id }.isEmpty)
    }

    func testMailSearchSkipsEmptyProgressAndDuplicateResultBatches() {
        let message = AppSearchItem(id: "mail-1", title: "Example message", subtitle: "Sender")
        XCTAssertFalse(LauncherCoordinator.shouldPresentMailBatch(.init(items: [], isComplete: false), after: nil))
        XCTAssertTrue(LauncherCoordinator.shouldPresentMailBatch(.init(items: [message], isComplete: false), after: nil))
        XCTAssertFalse(LauncherCoordinator.shouldPresentMailBatch(.init(items: [message]), after: [message]))
        XCTAssertTrue(LauncherCoordinator.shouldPresentMailBatch(.init(items: []), after: [message]))
        XCTAssertFalse(LauncherCoordinator.shouldPresentMailBatch(.init(items: []), after: []))
    }

    func testScopedQueriesNeverBecomeFileOrGlobalQueries() {
        let scope = AppSearchScope(providerID: "mail", bundleIdentifier: "com.apple.mail",
                                   applicationPath: "/Applications/Mail.app", title: "Mail")
        let controller = LauncherModeController()
        controller.enterApp(scope)
        for query in ["f invoice", "2+2", "find report", "", "https://example.com"] {
            XCTAssertEqual(controller.update(query: query, fileSearchEnabled: true), .appSearch(scope: scope, query: query))
        }
        XCTAssertTrue(controller.exitSubmode())
        XCTAssertEqual(controller.mode, .main)
        XCTAssertFalse(controller.exitSubmode())
    }

    func testPrivateResultsCannotEnterGlobalSearchAndUseOpaqueIdentities() throws {
        let scope = AppSearchScope(providerID: "notes", bundleIdentifier: "com.apple.Notes",
                                   applicationPath: "/Applications/Notes.app", title: "Notes")
        let item = AppSearchItem(id: "account-1:item-9", title: "Private content", subtitle: "Folder")
        let entry = item.entry(in: scope)
        XCTAssertEqual(entry.target, .appContent(providerID: "notes", itemID: item.id))
        XCTAssertFalse(entry.id.contains(item.title))
        XCTAssertFalse(SearchPreferences().includes(entry.kind))
        XCTAssertEqual(try JSONDecoder().decode(SearchEntry.self, from: JSONEncoder().encode(entry)), entry)
        XCTAssertNil(LauncherModeController.modeEnteredByTab(on: entry))
    }

    func testSearchPreferencesRoundTripAndKeepOldDefaults() throws {
        let name = "Broccoli.AppSearchTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.disabledAppSearchProviders.isEmpty)
        XCTAssertEqual(preferences.calendarSearchYears, 1)
        preferences.disabledAppSearchProviders = ["mail", "future-provider"]
        preferences.calendarSearchYears = 30
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.disabledAppSearchProviders, ["mail", "future-provider"])
        XCTAssertEqual(reloaded.calendarSearchYears, 10)
    }

    func testFileBatchesPublishNamesBeforeContentsAndDeduplicate() {
        func item(_ name: String) -> FileSearchItem {
            .init(path: "/Users/test/\(name)", title: name, subtitle: "test", isDirectory: false, modifiedAt: nil)
        }
        var batch = FileSearchBatches(limit: 3)
        batch.names = .results([item("invoice.pdf")])
        batch.namesFinished = true
        XCTAssertFalse(batch.finished)
        XCTAssertEqual(batch.outcome.items.map(\.title), ["invoice.pdf"])
        batch.contents = .results([item("invoice.pdf"), item("notes.txt")])
        batch.contentsFinished = true
        XCTAssertTrue(batch.finished)
        XCTAssertEqual(batch.outcome.items.map(\.title), ["invoice.pdf", "notes.txt"])
    }

    func testPartialFileFailureRetainsMatchesAndReportsIncompleteSearch() {
        let item = FileSearchItem(path: "/notes", title: "notes", subtitle: "", isDirectory: false, modifiedAt: nil)
        var batch = FileSearchBatches(limit: 20)
        batch.names = .results([item])
        batch.contents = .unavailable
        batch.namesFinished = true
        batch.contentsFinished = true
        guard case .incomplete(let items) = batch.outcome else { return XCTFail("Failure must not be reported as a complete search") }
        XCTAssertEqual(items, [item])
        XCTAssertTrue(batch.finished)
        XCTAssertEqual(FileSearchPresentation.results(for: batch.outcome, query: "notes", limit: 20).count, 2)
    }

    func testMainResultsContinueAcceptingContentAfterFilenameBatch() {
        var results = LauncherMainSearchMatches(catalog: [], noMatch: .inlineStatus, awaitingFiles: true)
        let file = FileSearchItem(path: "/notes", title: "notes", subtitle: "", isDirectory: false, modifiedAt: nil)
        results.finishFiles(.results([file]), finished: false)
        XCTAssertTrue(results.awaitingFiles)
        XCTAssertEqual(results.results.count, 1)
        results.finishFiles(.results([file]), finished: true)
        XCTAssertFalse(results.awaitingFiles)
    }

    func testCloudDocumentsAreAllowedWithoutOpeningPrivateLibraryData() {
        let home = URL(fileURLWithPath: "/Users/test")
        for path in ["Library/Mobile Documents/com~apple~CloudDocs/report.pdf", "Library/CloudStorage/Provider/report.pdf"] {
            XCTAssertTrue(FileSearchPolicy.isAllowed(path: home.appendingPathComponent(path).path, homeDirectory: home))
        }
        for path in ["Library/Mail/message.emlx", "Library/Mobile Documents/private-app/database", "Library/CloudStorageOther/data"] {
            XCTAssertFalse(FileSearchPolicy.isAllowed(path: home.appendingPathComponent(path).path, homeDirectory: home))
        }
    }
}

final class AppSearchScriptRunnerTests: XCTestCase {
    func testQueryAndIdentifierEscapingCannotExecuteJavaScript() async throws {
        let input = "\"; throw new Error('injected'); //\n\\secret\u{2028}"
        let data = try await AppSearchScriptRunner.run("JSON.stringify(" + AppSearchScriptRunner.literal(input) + ");")
        XCTAssertEqual(try JSONDecoder().decode(String.self, from: data), input)
    }

    func testUnresponsiveWorkerTimesOutWithoutLaunchingAnyApplication() async {
        do {
            _ = try await AppSearchScriptRunner.run("while (true) {}", timeout: 0.1)
            XCTFail("Expected timeout")
        } catch {
            XCTAssertEqual(error as? AppSearchError, .timeout)
        }
    }

    func testProviderScriptsHaveValidSyntaxWithoutContactingApplications() async throws {
        for descriptor in AppSearchRegistry.descriptors where descriptor.requiresAutomation {
            let scope = AppSearchScope(providerID: descriptor.id, bundleIdentifier: descriptor.bundleIdentifier,
                                       applicationPath: "/Applications/Test.app", title: descriptor.title)
            var scripts = [ScriptAppSearchProvider.openScript(scope: scope, itemID: "quoted\"identifier")]
            if ["mail", "notes"].contains(descriptor.id) {
                scripts.append(ScriptAppSearchProvider.searchScript(scope: scope, query: "quoted\"query", limit: 50))
            }
            for script in scripts {
                let data = try await AppSearchScriptRunner.run("new Function(" + AppSearchScriptRunner.literal(script) + "); JSON.stringify(true);")
                XCTAssertEqual(try JSONDecoder().decode(Bool.self, from: data), true)
            }
        }
    }

    func testCancelledWorkerDoesNotDeliverResults() async {
        let task = Task { try await AppSearchScriptRunner.run("while (true) {}") }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
