import AppKit
import Carbon
import XCTest
@testable import BroccoliApp
import BroccoliCore

@MainActor
final class LauncherModeTests: XCTestCase {
    private final class MenuActionRecorder: NSObject {
        var fired = false
        @objc func record(_ sender: Any?) { fired = true }
    }

    /// Command-Q while the launcher holds focus quit Broccoli, which looked like a crash
    /// because the launcher never activates the app and another app stays frontmost.
    func testCommandQInTheLauncherClosesItWithoutReachingQuit() throws {
        let application = NSApplication.shared
        let recorder = MenuActionRecorder()
        let quitItem = NSMenuItem(title: "Quit", action: #selector(MenuActionRecorder.record(_:)), keyEquivalent: "q")
        quitItem.target = recorder
        let appMenu = NSMenu()
        appMenu.addItem(quitItem)
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem)
        let originalMenu = application.mainMenu
        application.mainMenu = mainMenu
        defer { application.mainMenu = originalMenu }

        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        XCTAssertTrue(window.isVisible)

        let commandQ = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "q",
            charactersIgnoringModifiers: "q",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_Q)
        ))
        application.sendEvent(commandQ)

        XCTAssertFalse(recorder.fired, "Command-Q must not reach the application's Quit item")
        XCTAssertFalse(window.isVisible, "Command-Q closes the launcher instead")
    }

    func testApplicationLaunchOpensTheRunningCopyBeforeTheCatalogPath() {
        let catalogPath = "/Applications/iScreenshot.app"
        let running = URL(fileURLWithPath: "/Users/me/Applications/iScreenshot.app")
        XCTAssertEqual(
            LauncherCoordinator.applicationLaunchURL(catalogPath: catalogPath, runningBundleURL: running),
            running
        )
        XCTAssertEqual(
            LauncherCoordinator.applicationLaunchURL(catalogPath: catalogPath, runningBundleURL: nil),
            URL(fileURLWithPath: catalogPath)
        )
    }

    func testFilePrefixesRequireTrailingWhitespace() {
        XCTAssertNil(LauncherModeController.fileQuery(from: "f"))
        XCTAssertNil(LauncherModeController.fileQuery(from: "find"))
        XCTAssertEqual(LauncherModeController.fileQuery(from: "f report"), "report")
        XCTAssertEqual(LauncherModeController.fileQuery(from: "F REPORT"), "REPORT")
        XCTAssertEqual(LauncherModeController.fileQuery(from: "find invoice"), "invoice")
    }

    func testAllTypesOverrideStaysInTheCurrentFilesSession() {
        let controller = LauncherModeController()
        XCTAssertFalse(controller.changeFileTypes(true))
        _ = controller.update(query: "f notes", fileSearchEnabled: true)
        XCTAssertTrue(controller.changeFileTypes(true))
        _ = controller.update(query: "notes.pdf", fileSearchEnabled: true)
        XCTAssertTrue(controller.usesAllFileTypes)
        XCTAssertTrue(controller.exitSubmode())
        XCTAssertFalse(controller.usesAllFileTypes)
        _ = controller.update(query: "f notes", fileSearchEnabled: true)
        XCTAssertFalse(controller.usesAllFileTypes)
    }

    func testEscapeLeavesSubmodeBeforeDismissing() {
        let controller = LauncherModeController()
        _ = controller.update(query: "f notes", fileSearchEnabled: true)
        XCTAssertEqual(controller.mode, .fileSearch(query: "notes"))
        XCTAssertTrue(controller.exitSubmode())
        XCTAssertEqual(controller.mode, .main)
        XCTAssertFalse(controller.exitSubmode())

        controller.enterClipboard()
        _ = controller.update(query: "private", fileSearchEnabled: true)
        XCTAssertEqual(controller.mode, .clipboard(query: "private"))
        XCTAssertTrue(controller.exitSubmode())
    }

    func testEmptyBackspaceLeavesEverySubmodeAndKeepsMainSearchOpen() {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        var cancelled = 0
        controller.onCancel = { cancelled += 1 }
        let editor = NSTextView()

        controller.setMode(.clipboard(query: ""))
        XCTAssertTrue(controller.control(
            NSTextField(),
            textView: editor,
            doCommandBy: #selector(NSResponder.deleteBackward(_:))
        ))
        XCTAssertEqual(cancelled, 1)

        controller.setMode(.clipboard(query: "note"), initialQuery: "note")
        XCTAssertFalse(controller.control(
            NSTextField(),
            textView: editor,
            doCommandBy: #selector(NSResponder.deleteBackward(_:))
        ))
        XCTAssertEqual(cancelled, 1)

        controller.setMode(.fileSearch(query: ""))
        XCTAssertTrue(controller.control(
            NSTextField(),
            textView: editor,
            doCommandBy: #selector(NSResponder.deleteBackward(_:))
        ))
        XCTAssertEqual(cancelled, 2)

        controller.setMode(.main)
        XCTAssertFalse(controller.control(
            NSTextField(),
            textView: editor,
            doCommandBy: #selector(NSResponder.deleteBackward(_:))
        ))
        XCTAssertEqual(cancelled, 2)
    }

    /// The earlier coverage called `control(_:textView:doCommandBy:)` directly. That never
    /// goes through the field editor, so a keystroke that replaced the editor's delegate
    /// still passed. These events are delivered the way AppKit delivers them.
    func testBackspaceAndEscapeReachTheMinimalFieldEditorAfterTyping() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .dark
        controller.applyAppearance(preferences, force: true)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }

        var queries: [String] = []
        controller.onQueryChanged = { queries.append($0) }
        var cancelled = 0
        controller.onCancel = {
            cancelled += 1
            controller.dismiss(notify: false)
        }

        let window = controller.visibilityIsolationWindow
        func searchField(in view: NSView) -> LauncherNativeSearchField? {
            if let field = view as? LauncherNativeSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }
        let field = try XCTUnwrap(searchField(in: try XCTUnwrap(window.contentView)))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)

        editor.insertText("hi", replacementRange: editor.selectedRange())
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(editor.string, "hi")
        XCTAssertEqual(queries.last, "hi")

        func key(_ characters: String, code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: code
            ))
        }

        let currentEditor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        currentEditor.keyDown(with: try key("\u{7F}", code: UInt16(kVK_Delete)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(currentEditor.string, "h", "Backspace must delete one character")
        XCTAssertEqual(queries.last, "h")

        currentEditor.keyDown(with: try key("\u{7F}", code: UInt16(kVK_Delete)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(currentEditor.string, "")
        XCTAssertEqual(queries.last, "")
        XCTAssertTrue(controller.isVisible, "Clearing the main query must not dismiss the launcher")

        currentEditor.keyDown(with: try key("\u{1B}", code: UInt16(kVK_Escape)))
        XCTAssertEqual(cancelled, 1)
        XCTAssertFalse(controller.isVisible)
    }

    func testTabEntersTheHighlightedModeAndIgnoresOtherResults() {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        let notes = RankedResult(
            entry: SearchEntry(
                id: "notes",
                kind: .application,
                title: "Notes",
                iconKey: "/Applications/Notes.app",
                target: .application(path: "/Applications/Notes.app", bundleIdentifier: nil)
            ),
            score: 900
        )
        let clipboard = RankedResult(
            entry: SearchEntry(
                id: "command:clipboard",
                kind: .clipboard,
                title: "Clipboard History",
                keywords: ["clip"],
                iconKey: "clipboard:command",
                target: .clipboardCommand
            ),
            score: 800
        )
        var executed: RankedResult?
        controller.onExecute = { executed = $0 }
        controller.apply([notes, clipboard])

        XCTAssertEqual(controller.selectedResultID, "notes")
        XCTAssertTrue(controller.control(
            NSTextField(),
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertTab(_:))
        ))
        XCTAssertNil(executed)

        XCTAssertTrue(controller.control(
            NSTextField(),
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.moveDown(_:))
        ))
        XCTAssertEqual(controller.selectedResultID, "command:clipboard")
        XCTAssertTrue(controller.control(
            NSTextField(),
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertTab(_:))
        ))
        XCTAssertEqual(executed, clipboard)
    }

    func testKeyboardSelectionStopsAtBoundariesAndSkipsStatusRows() {
        let results = [
            result(id: "status", kind: .status),
            result(id: "one", kind: .application),
            result(id: "two", kind: .action),
        ]
        XCTAssertEqual(LauncherSelection.nextRow(currentRow: -1, movingUp: false, results: results), 1)
        XCTAssertNil(LauncherSelection.nextRow(currentRow: 1, movingUp: true, results: results))
        XCTAssertEqual(LauncherSelection.nextRow(currentRow: 1, movingUp: false, results: results), 2)
        XCTAssertNil(LauncherSelection.nextRow(currentRow: 2, movingUp: false, results: results))
    }

    func testStreamingFileResultsPreserveSelectedStableEntry() {
        let reordered = [
            result(id: "new", kind: .file),
            result(id: "first", kind: .file),
            result(id: "selected", kind: .file),
        ]
        XCTAssertEqual(
            LauncherSelection.preferredRow(preservingEntryID: "selected", in: reordered),
            2
        )
        XCTAssertEqual(
            LauncherSelection.preferredRow(preservingEntryID: "removed", in: reordered),
            0
        )
        XCTAssertNil(LauncherSelection.preferredRow(
            preservingEntryID: "status",
            in: [result(id: "status", kind: .status)]
        ))
    }

    func testWheelOffsetSkipsPartialRowsWhenAssigningShortcuts() {
        XCTAssertEqual(LauncherNumericShortcut.fullyVisibleRows(offset: 0, pitch: 56, count: 3), 0..<3)
        XCTAssertEqual(LauncherNumericShortcut.fullyVisibleRows(offset: 20, pitch: 56, count: 3), 1..<3)
        XCTAssertEqual(LauncherNumericShortcut.fullyVisibleRows(offset: 56, pitch: 56, count: 3), 1..<4)
    }

    func testArrowRepeatIsPaced() {
        var gate = LauncherArrowRepeatGate()
        let start = ContinuousClock.now
        XCTAssertTrue(gate.allow(isRepeat: false, now: start))
        XCTAssertFalse(gate.allow(isRepeat: true, now: start))
        XCTAssertTrue(gate.allow(isRepeat: true, now: start.advanced(by: .milliseconds(40))))
    }

    func testNumericShortcutsFollowVisibleResultsAndStopAtNine() {
        XCTAssertEqual(LauncherNumericShortcut.limit(visibleResultCount: 7), 7)
        XCTAssertEqual(LauncherNumericShortcut.limit(visibleResultCount: 10), 9)
        XCTAssertEqual(LauncherNumericShortcut.row(for: "1", visibleResultCount: 7), 0)
        XCTAssertEqual(LauncherNumericShortcut.row(for: "7", visibleResultCount: 7), 6)
        XCTAssertNil(LauncherNumericShortcut.row(for: "8", visibleResultCount: 7))
        XCTAssertNil(LauncherNumericShortcut.row(for: "0", visibleResultCount: 10))
        XCTAssertEqual(LauncherNumericShortcut.row(for: "9", visibleResultCount: 10), 8)
        XCTAssertNil(LauncherNumericShortcut.row(for: "x", visibleResultCount: 9))
        XCTAssertEqual(LauncherNumericShortcut.label(forRow: 0, visibleResultCount: 7), "⌘1")
        XCTAssertEqual(LauncherNumericShortcut.label(forRow: 6, visibleResultCount: 7), "⌘7")
        XCTAssertNil(LauncherNumericShortcut.label(forRow: 7, visibleResultCount: 7))
        XCTAssertNil(LauncherNumericShortcut.label(forRow: 9, visibleResultCount: 10))
    }

    func testDisruptiveActionRequiresSecondReturnWithinFiveSeconds() {
        let start = Date(timeIntervalSince1970: 1_000)
        var confirmation = DisruptiveActionConfirmation()
        XCTAssertTrue(confirmation.needsConfirmation(for: "power.restart", now: start))
        XCTAssertFalse(confirmation.needsConfirmation(for: "power.restart", now: start.addingTimeInterval(4.9)))
        XCTAssertNil(confirmation.id)

        XCTAssertTrue(confirmation.needsConfirmation(for: "power.shutdown", now: start))
        XCTAssertTrue(confirmation.needsConfirmation(for: "power.shutdown", now: start.addingTimeInterval(5)))
        confirmation.cancel()
        XCTAssertNil(confirmation.id)
    }

    func testRecoveryActionsRemainSearchableWhenMasterActionsPreferenceIsOff() {
        let suiteName = "LauncherModeTests.recovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.actionsEnabled = false

        let entries = ActionRegistry.searchEntries(
            actionsEnabled: preferences.actionsEnabled,
            enabledActionIDs: preferences.enabledActionIDs
        )
        XCTAssertEqual(Set(entries.map(\.id)), ActionRegistry.recoveryEntryIDs)

        let engine = SearchEngine()
        let snapshot = SearchSnapshot(entries: entries)
        XCTAssertEqual(
            engine.search(
                query: "settings",
                snapshot: snapshot,
                usage: [:],
                preferences: preferences.searchPreferences
            ).map(\.entry.id),
            ["action:broccoli.preferences"]
        )
        XCTAssertEqual(
            engine.search(
                query: "quit",
                snapshot: snapshot,
                usage: [:],
                preferences: preferences.searchPreferences
            ).map(\.entry.id),
            ["action:broccoli.quit"]
        )
    }

    func testPerActionDisableRemovesOnlyThatConfigurableAction() {
        let suiteName = "LauncherModeTests.perAction.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        var enabledActionIDs = preferences.enabledActionIDs
        enabledActionIDs.remove("audio.volumeUp")
        preferences.enabledActionIDs = enabledActionIDs

        let entries = ActionRegistry.searchEntries(
            actionsEnabled: preferences.actionsEnabled,
            enabledActionIDs: preferences.enabledActionIDs
        )
        let entryIDs = Set(entries.map(\.id))

        XCTAssertFalse(entryIDs.contains("action:audio.volumeUp"))
        XCTAssertTrue(entryIDs.contains("action:audio.volumeDown"))
        XCTAssertTrue(ActionRegistry.recoveryEntryIDs.isSubset(of: entryIDs))
    }

    func testActionRegistryRepeatedVolumeBehavior() {
        XCTAssertEqual(ActionRegistry.definition(id: "audio.volumeUp")?.keepsPanelOpen, true)
        XCTAssertEqual(ActionRegistry.definition(id: "audio.volumeDown")?.keepsPanelOpen, true)
        XCTAssertEqual(ActionRegistry.definition(id: "audio.toggleMute")?.keepsPanelOpen, false)
    }

    func testAppearanceActionOffersTheOppositeOfTheCurrentSystemMode() throws {
        let enabledActionIDs = ActionRegistry.defaultEnabledActionIDs
        let lightModeEntries = ActionRegistry.searchEntries(
            enabledActionIDs: enabledActionIDs,
            isDarkMode: false
        )
        let darkModeEntries = ActionRegistry.searchEntries(
            enabledActionIDs: enabledActionIDs,
            isDarkMode: true
        )

        let lightModeAction = try XCTUnwrap(
            lightModeEntries.first { $0.id == "action:\(ActionRegistry.appearanceToggleID)" }
        )
        let darkModeAction = try XCTUnwrap(
            darkModeEntries.first { $0.id == "action:\(ActionRegistry.appearanceToggleID)" }
        )
        XCTAssertEqual(lightModeAction.title, "Switch to Dark Mode")
        XCTAssertEqual(darkModeAction.title, "Switch to Light Mode")
        XCTAssertTrue(lightModeAction.keywords.contains("light mode"))
        XCTAssertTrue(darkModeAction.keywords.contains("dark mode"))

        let engine = SearchEngine()
        let resultWhileLight = engine.search(
            query: "light mode",
            snapshot: SearchSnapshot(entries: lightModeEntries),
            usage: [:],
            preferences: SearchPreferences()
        ).first { $0.entry.id == lightModeAction.id }
        let resultWhileDark = engine.search(
            query: "dark mode",
            snapshot: SearchSnapshot(entries: darkModeEntries),
            usage: [:],
            preferences: SearchPreferences()
        ).first { $0.entry.id == darkModeAction.id }
        XCTAssertEqual(resultWhileLight?.entry.title, "Switch to Dark Mode")
        XCTAssertEqual(resultWhileDark?.entry.title, "Switch to Light Mode")
    }

    func testAutomationPermissionStatusMapping() {
        XCTAssertEqual(
            AutomationPermissionState.from(status: noErr, targetIsInstalled: true),
            .allowed
        )
        XCTAssertEqual(
            AutomationPermissionState.from(
                status: OSStatus(errAEEventWouldRequireUserConsent),
                targetIsInstalled: true
            ),
            .notRequested
        )
        XCTAssertEqual(
            AutomationPermissionState.from(
                status: OSStatus(errAEEventNotPermitted),
                targetIsInstalled: true
            ),
            .denied
        )
        XCTAssertEqual(
            AutomationPermissionState.from(
                status: OSStatus(procNotFound),
                targetIsInstalled: true
            ),
            .notRequested,
            "An installed launch-on-demand System Events target must reach first-use consent"
        )
        XCTAssertEqual(
            AutomationPermissionState.from(
                status: OSStatus(procNotFound),
                targetIsInstalled: false
            ),
            .targetUnavailable,
            "procNotFound is a true unavailable state only when the target is not installed"
        )
    }

    func testAutomationPreflightDecisionRoutesEveryPermissionState() {
        XCTAssertEqual(AutomationPreflightDecision.resolve(.allowed), .proceed)
        XCTAssertEqual(
            AutomationPreflightDecision.resolve(.notRequested),
            .proceed,
            "An idle System Events reports not-requested even after consent; Broccoli must not ask again"
        )
        XCTAssertEqual(AutomationPreflightDecision.resolve(.denied), .recoverDenied)
        XCTAssertEqual(AutomationPreflightDecision.resolve(.targetUnavailable), .unavailable)
        XCTAssertEqual(AutomationPreflightDecision.resolve(.checking), .proceed)
        XCTAssertEqual(AutomationPreflightDecision.resolve(.unknown(-1)), .proceed)
    }

    func testShortcutRecorderKeepsKnownConfigurationWhenRegistrationRejectsChange() throws {
        let controlSpace = HotKeyConfiguration(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey))
        let recorder = ShortcutRecorderControl()
        recorder.configuration = .commandSpace
        var attempted: HotKeyConfiguration?
        recorder.onChange = { value in
            attempted = value
            return false
        }

        let window = BroccoliAppTestWindows.window(size: NSSize(width: 320, height: 160), styleMask: [.titled])
        window.contentView?.addSubview(recorder)
        XCTAssertTrue(recorder.beginRecording())
        recorder.keyDown(with: try XCTUnwrap(shortcutEvent(modifiers: [.control])))

        XCTAssertEqual(attempted, controlSpace)
        XCTAssertEqual(recorder.configuration, .commandSpace)

        recorder.onChange = { _ in true }
        XCTAssertTrue(recorder.beginRecording())
        recorder.keyDown(with: try XCTUnwrap(shortcutEvent(modifiers: [.control])))
        XCTAssertEqual(recorder.configuration, controlSpace)
    }

    func testFileSearchPolicyExcludesPrivateAndBundleContent() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        XCTAssertTrue(FileSearchPolicy.isAllowed(path: "/Users/tester/Documents/report.pdf", homeDirectory: home))
        XCTAssertTrue(FileSearchPolicy.isAllowed(path: "/Volumes/Work/Projects/report.pdf", homeDirectory: home))
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/Users/tester/.secret/report.pdf", homeDirectory: home))
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/Users/tester/Library/report.pdf", homeDirectory: home))
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/Users/tester/Applications/Test.app/Contents/Info.plist", homeDirectory: home))
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/Volumes/Backup/System/report.pdf", homeDirectory: home))
        XCTAssertFalse(FileSearchPolicy.isAllowed(path: "/etc/report.pdf", homeDirectory: home))
    }

    func testLiveFileMetadataFirstUsefulResultWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["BROCCOLI_RUN_METADATA_TESTS"] == "1" else {
            throw XCTSkip("Live metadata integration is opt-in because CI workspaces may not be indexed.")
        }
        let service = FileSearchService()
        // Allow the utility task that prepares mounted-volume scopes to settle outside the
        // measured query. Production performs the same preparation when the coordinator is
        // created, before a user enters file mode.
        try await Task.sleep(for: .milliseconds(250))
        var latencies: [Double] = []
        for generation in 1...20 {
            let firstUsefulResult = expectation(
                description: "First useful metadata result \(generation)"
            )
            let start = ContinuousClock.now
            var delivered = false
            service.search(query: "README", generation: generation, limit: 7) { _, outcome in
                let items = outcome.items
                guard !items.isEmpty, !delivered else {
                    return
                }
                delivered = true
                latencies.append(Self.milliseconds(from: start.duration(to: .now)))
                firstUsefulResult.fulfill()
            }
            await fulfillment(of: [firstUsefulResult], timeout: 5)
        }

        let sorted = latencies.sorted()
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        print(String(format: "Live file metadata first useful result median: %.3f ms, p95: %.3f ms", sorted[sorted.count / 2], p95))
        XCTAssertLessThanOrEqual(p95, 150)

        let replacementDelivered = expectation(description: "Replacement metadata query")
        var staleCallbackDelivered = false
        var replacementCallbackDelivered = false
        service.search(query: "Package", generation: 101, limit: 7) { _, _ in
            staleCallbackDelivered = true
        }
        service.search(query: "README", generation: 102, limit: 7) { generation, outcome in
            guard generation == 102,
                  !outcome.items.isEmpty,
                  !replacementCallbackDelivered else {
                return
            }
            replacementCallbackDelivered = true
            replacementDelivered.fulfill()
        }
        await fulfillment(of: [replacementDelivered], timeout: 5)
        XCTAssertFalse(staleCallbackDelivered)
    }

    func testLiveColdCatalogBecomesSearchableWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["BROCCOLI_RUN_CATALOG_TESTS"] == "1" else {
            throw XCTSkip("Live application discovery is opt-in because installed apps vary by runner.")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliCatalogProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = ApplicationCatalogService(
            store: CatalogStore(fileURL: directory.appendingPathComponent("catalog.plist"))
        )
        let searchable = expectation(description: "Cold application catalog")
        let start = ContinuousClock.now
        var latencyMilliseconds: Double?
        service.onCatalogChanged = { applications in
            guard !applications.isEmpty, latencyMilliseconds == nil else { return }
            latencyMilliseconds = Self.milliseconds(from: start.duration(to: .now))
            searchable.fulfill()
        }

        service.start()
        await fulfillment(of: [searchable], timeout: 5)
        let latency = try XCTUnwrap(latencyMilliseconds)
        print(String(format: "Live cold application catalog: %.3f ms", latency))
        XCTAssertLessThanOrEqual(latency, 750)
    }

    func testClipboardCapturePreservesSupportedRepresentationsAndHonorsPreferences() throws {
        var preferences = ClipboardPreferences()

        let textPasteboard = pasteboard()
        let textItem = NSPasteboardItem()
        XCTAssertTrue(textItem.setString("hello\nworld", forType: .string))
        XCTAssertTrue(textItem.setData(Data("{\\rtf1 hello}".utf8), forType: .rtf))
        XCTAssertTrue(textPasteboard.writeObjects([textItem]))
        let text = try XCTUnwrap(ClipboardCaptureBuilder.capture(
            textPasteboard,
            preferences: preferences
        ))
        XCTAssertEqual(text.kind, .text)
        XCTAssertEqual(text.preview, "hello world")
        XCTAssertEqual(
            Set(text.payload.items[0].representations.map(\.type)),
            Set([NSPasteboard.PasteboardType.string.rawValue, NSPasteboard.PasteboardType.rtf.rawValue])
        )

        let urlPasteboard = pasteboard(type: .URL, string: "https://example.com/path")
        let url = try XCTUnwrap(ClipboardCaptureBuilder.capture(
            urlPasteboard,
            preferences: preferences
        ))
        XCTAssertEqual(url.kind, .url)
        XCTAssertEqual(url.preview, "https://example.com/path")

        let filePasteboard = pasteboard(type: .fileURL, string: "file:///tmp/Report.pdf")
        let file = try XCTUnwrap(ClipboardCaptureBuilder.capture(
            filePasteboard,
            preferences: preferences
        ))
        XCTAssertEqual(file.kind, .files)
        XCTAssertEqual(file.preview, "Report.pdf")

        for imageType in ClipboardCaptureBuilder.imageTypes {
            let imagePasteboard = pasteboard(type: imageType, data: Data([0, 1, 2, 3]))
            let image = try XCTUnwrap(ClipboardCaptureBuilder.capture(
                imagePasteboard,
                preferences: preferences
            ))
            XCTAssertEqual(image.kind, .image)
            XCTAssertEqual(image.preview, "Image")
            XCTAssertEqual(image.payload.items[0].representations[0].type, imageType.rawValue)
        }

        preferences.capturesImages = false
        XCTAssertNil(ClipboardCaptureBuilder.capture(
            pasteboard(type: .png, data: Data([0, 1])),
            preferences: preferences
        ))
    }

    func testClipboardCaptureRejectsSensitiveMarkersOversizeItemsAndIgnoredSources() {
        let preferences = ClipboardPreferences()
        let concealed = pasteboard(
            type: .init("org.nspasteboard.ConcealedType"),
            data: Data("secret".utf8)
        )
        XCTAssertTrue(ClipboardCaptureBuilder.containsSensitiveMarker(concealed))

        var tinyLimit = preferences
        tinyLimit.maximumItemBytes = 1
        XCTAssertNil(ClipboardCaptureBuilder.capture(
            pasteboard(type: .string, data: Data("too large".utf8)),
            preferences: tinyLimit
        ))

        XCTAssertTrue(ClipboardCaptureBuilder.shouldIgnoreSource(
            "com.1password.1password",
            preferences: preferences
        ))
        XCTAssertTrue(ClipboardCaptureBuilder.shouldIgnoreSource(
            "dev.gauravpandey.broccoli",
            preferences: preferences
        ))
        XCTAssertFalse(ClipboardCaptureBuilder.shouldIgnoreSource(
            "com.apple.TextEdit",
            preferences: preferences
        ))
    }

    func testClipboardPollHandlerCanRunOffTheMainActor() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("broccoli-clipboard-monitor-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ClipboardStore(
            databaseURL: directory.appendingPathComponent("clipboard.sqlite3"),
            keyData: Data(repeating: 7, count: 32)
        )
        var preferences = ClipboardPreferences()
        preferences.enabled = false
        let monitor = ClipboardMonitor(store: store, preferences: preferences)
        let handler = monitor.pollHandler()
        let finished = expectation(description: "Clipboard poll handler returns off the main actor")

        DispatchQueue.global(qos: .utility).async {
            handler()
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 2)
        await Task.yield()
    }

    func testClipboardRestorePreservesItemsAndRepresentations() throws {
        let text = Data("restored text".utf8)
        let richText = Data("{\\rtf1 restored}".utf8)
        let image = Data([4, 3, 2, 1])
        let payload = ClipboardPayload(items: [
            .init(representations: [
                .init(type: NSPasteboard.PasteboardType.string.rawValue, data: text),
                .init(type: NSPasteboard.PasteboardType.rtf.rawValue, data: richText),
            ]),
            .init(representations: [
                .init(type: NSPasteboard.PasteboardType.png.rawValue, data: image),
            ]),
        ])
        let destination = pasteboard()

        XCTAssertTrue(ClipboardPasteboardWriter.write(payload, to: destination))
        let restored = try XCTUnwrap(destination.pasteboardItems)
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored[0].data(forType: .string), text)
        XCTAssertEqual(restored[0].data(forType: .rtf), richText)
        XCTAssertEqual(restored[1].data(forType: .png), image)
        XCTAssertFalse(ClipboardPasteboardWriter.write(.init(items: []), to: destination))
        XCTAssertEqual(destination.pasteboardItems?.count, 2)
    }

    private func result(id: String, kind: SearchKind) -> RankedResult {
        RankedResult(
            entry: SearchEntry(id: id, kind: kind, title: id, target: .none),
            score: 0
        )
    }

    private func shortcutEvent(modifiers: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: UInt16(kVK_Space)
        )
    }

    private func pasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("BroccoliTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        return pasteboard
    }

    private func pasteboard(
        type: NSPasteboard.PasteboardType,
        string: String
    ) -> NSPasteboard {
        let pasteboard = pasteboard()
        let item = NSPasteboardItem()
        item.setString(string, forType: type)
        pasteboard.writeObjects([item])
        return pasteboard
    }

    private func pasteboard(
        type: NSPasteboard.PasteboardType,
        data: Data
    ) -> NSPasteboard {
        let pasteboard = pasteboard()
        let item = NSPasteboardItem()
        item.setData(data, forType: type)
        pasteboard.writeObjects([item])
        return pasteboard
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000
            + Double(components.attoseconds) / 1_000_000_000_000_000
    }
}
