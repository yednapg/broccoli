import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// Uses isolated pasteboards and synthetic in-process notifications. No application or
/// window is created, activated, or driven by these source-attribution regressions.
@MainActor
final class ClipboardNonactivatingSourceTests: XCTestCase {
    func testOwningInputExcludesCopiesWhileSafariRemainsFrontmost() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        fixture.monitor.start()
        fixture.becomeKey()
        fixture.write("Broccoli calculator result")
        fixture.monitor.poll()
        fixture.resignKey()
        fixture.write("Safari after dismissal")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "Safari after dismissal")
        XCTAssertEqual(items.map(\.preview), ["Safari after dismissal"])
        XCTAssertEqual(items.first?.sourceBundleIdentifier, "com.apple.Safari")
    }

    func testCopyFollowedImmediatelyByResignationIsNeverCapturedAsSafari() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        fixture.monitor.start()
        fixture.becomeKey()
        fixture.write("Native field editor copy")
        // No timer/poll runs between Copy and Escape. Ownership is already false when
        // AppKit delivers didResignKey, so the notification must flush the former owner.
        fixture.resignKey()
        fixture.monitor.poll()
        fixture.write("External copy after Escape")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "External copy after Escape")
        XCTAssertEqual(items.map(\.preview), ["External copy after Escape"])
    }

    func testBecomingKeyFlushesThePreviousExternalCopyBeforeClaimingInput() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        fixture.monitor.start()
        fixture.write("Safari immediately before hotkey")
        fixture.becomeKey()
        fixture.write("Own copy after hotkey")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "Safari immediately before hotkey")
        XCTAssertEqual(items.map(\.preview), ["Safari immediately before hotkey"])
        XCTAssertEqual(items.first?.sourceBundleIdentifier, "com.apple.Safari")
    }

    func testPasswordManagerCopyImmediatelyBeforeOpeningRemainsExcluded() async throws {
        let fixture = try Fixture(frontmost: "com.1password.1password")
        defer { fixture.stop() }
        fixture.monitor.start()
        fixture.write("Excluded password manager value")
        fixture.becomeKey()
        fixture.resignKey()
        fixture.frontmost = "com.apple.Safari"
        fixture.write("Permitted external copy")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "Permitted external copy")
        XCTAssertEqual(items.map(\.preview), ["Permitted external copy"])
    }

    func testOpeningUsesCurrentPasswordManagerWhenWorkspaceActivationNotificationLags() async throws {
        let fixture = try Fixture(frontmost: "com.apple.Safari")
        defer { fixture.stop() }
        fixture.monitor.start()
        // Simulate Safari -> password manager -> hotkey before the workspace observer
        // receives the activation notification. The monitor's cached app is still Safari.
        fixture.frontmost = "com.1password.1password"
        fixture.write("Password copied before delayed activation notification")
        fixture.becomeKey()
        fixture.resignKey()
        fixture.frontmost = "com.apple.Safari"
        fixture.write("Permitted copy after lagged activation")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "Permitted copy after lagged activation")
        XCTAssertEqual(items.map(\.preview), ["Permitted copy after lagged activation"])
        XCTAssertEqual(items.first?.sourceBundleIdentifier, "com.apple.Safari")
    }

    func testSensitiveMarkersAndIgnoredSourcesStillRejectExternalCopies() async throws {
        var preferences = ClipboardPreferences()
        preferences.enabled = true
        preferences.ignoredBundleIdentifiers.insert("example.ignored")
        let fixture = try Fixture(frontmost: "example.ignored", preferences: preferences)
        defer { fixture.stop() }
        fixture.monitor.start()
        fixture.write("Ignored application value")
        fixture.monitor.poll()
        fixture.frontmost = "com.apple.Safari"
        fixture.write("Concealed value", marker: .init("org.nspasteboard.ConcealedType"))
        fixture.monitor.poll()
        fixture.write("Ordinary Safari value")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "Ordinary Safari value")
        XCTAssertEqual(items.map(\.preview), ["Ordinary Safari value"])
    }

    func testStopDetachesWindowObserversAndRestartSkipsDisabledCopies() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        fixture.monitor.start()
        fixture.monitor.stop()
        let ownershipReads = fixture.ownershipReads
        fixture.becomeKey()
        fixture.write("Copy while stopped")
        fixture.resignKey()
        fixture.monitor.poll()
        XCTAssertEqual(fixture.ownershipReads, ownershipReads,
                       "Stopped observers and queued polls must not inspect ownership")
        fixture.monitor.start()
        fixture.write("Copy after restart")
        fixture.monitor.poll()

        let items = try await savedItems(in: fixture, containing: "Copy after restart")
        XCTAssertEqual(items.map(\.preview), ["Copy after restart"])
    }

    private func savedItems(in fixture: Fixture, containing preview: String) async throws -> [ClipboardItemSummary] {
        let saved = expectation(description: "External copy is captured")
        var fulfilled = false
        fixture.monitor.onChange = { items in
            if !fulfilled, items.contains(where: { $0.preview == preview }) {
                fulfilled = true
                saved.fulfill()
            }
        }
        await fulfillment(of: [saved], timeout: 2)
        return try await fixture.store.loadSummaries(maximumItems: 100)
    }

    @MainActor
    private final class Fixture {
        let store: ClipboardStore
        let directory: URL
        let pasteboard: NSPasteboard
        let notifications = NotificationCenter()
        let workspaceNotifications = NotificationCenter()
        var frontmost: String
        var ownsInput = false
        var ownershipReads = 0
        private var preferences: ClipboardPreferences
        lazy var monitor = ClipboardMonitor(
            store: store,
            preferences: preferences,
            pasteboard: pasteboard,
            notificationCenter: notifications,
            workspaceNotificationCenter: workspaceNotifications,
            frontmostBundleIdentifier: { [unowned self] in self.frontmost },
            ownsKeyboardFocus: { [unowned self] in
                self.ownershipReads += 1
                return self.ownsInput
            },
            broccoliBundleIdentifier: "dev.gauravpandey.broccoli"
        )

        init(frontmost: String = "com.apple.Safari", preferences: ClipboardPreferences? = nil) throws {
            self.frontmost = frontmost
            var enabled = preferences ?? ClipboardPreferences()
            enabled.enabled = true
            self.preferences = enabled
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("BroccoliClipboardSources-\(UUID().uuidString)", isDirectory: true)
            store = try ClipboardStore(databaseURL: directory.appendingPathComponent("history.sqlite3"),
                                       keyData: Data(repeating: 47, count: 32))
            pasteboard = NSPasteboard(name: .init("BroccoliClipboardSources.\(UUID().uuidString)"))
            pasteboard.clearContents()
        }

        func write(_ text: String, marker: NSPasteboard.PasteboardType? = nil) {
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setString(text, forType: .string))
            if let marker { XCTAssertTrue(item.setString("", forType: marker)) }
            pasteboard.clearContents()
            XCTAssertTrue(pasteboard.writeObjects([item]))
        }

        func becomeKey() {
            ownsInput = true
            notifications.post(name: NSWindow.didBecomeKeyNotification, object: nil)
        }

        func resignKey() {
            ownsInput = false
            notifications.post(name: NSWindow.didResignKeyNotification, object: nil)
        }

        func stop() {
            monitor.stop()
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
