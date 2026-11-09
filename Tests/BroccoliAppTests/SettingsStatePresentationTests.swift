import AppKit
import Carbon
import XCTest
@testable import BroccoliApp

/// No windows, system preference writes, event posting, or permission requests.
final class SettingsStatePresentationTests: XCTestCase {
    func testIdleRecorderRequiresExplicitKeyboardActivation() {
        for key in [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter] {
            XCTAssertEqual(input(key, modifiers: [], recording: false), .beginRecording)
            XCTAssertEqual(input(key, modifiers: [.command], recording: false), .unhandled)
        }
        XCTAssertEqual(input(kVK_LeftArrow, modifiers: [.command], recording: false), .unhandled)
        XCTAssertEqual(input(kVK_Delete, modifiers: [], recording: false, clearing: true), .unhandled)
        XCTAssertEqual(input(kVK_Escape, modifiers: [], recording: false), .unhandled)
        XCTAssertEqual(input(kVK_Tab, modifiers: [], recording: false), .moveFocus(backward: false))
        XCTAssertEqual(input(kVK_Tab, modifiers: [.shift], recording: false), .moveFocus(backward: true))
    }

    func testRecordingAcceptsShortcutAndAllowsCancelOrTraversal() {
        XCTAssertEqual(
            input(kVK_LeftArrow, modifiers: [.command], recording: true),
            .record(HotKeyConfiguration(keyCode: UInt32(kVK_LeftArrow), modifiers: UInt32(cmdKey)))
        )
        XCTAssertEqual(input(kVK_Escape, modifiers: [], recording: true), .cancel)
        XCTAssertEqual(input(kVK_Tab, modifiers: [], recording: true), .moveFocus(backward: false))
        XCTAssertEqual(input(kVK_Tab, modifiers: [.shift], recording: true), .moveFocus(backward: true))
        XCTAssertEqual(input(kVK_ANSI_A, modifiers: [], recording: true), .reject)
    }

    func testOnlyOptionalRecordingShortcutCanBeCleared() {
        XCTAssertEqual(input(kVK_Delete, modifiers: [], recording: true), .reject)
        XCTAssertEqual(input(kVK_Delete, modifiers: [], recording: true, clearing: true), .clear)
        XCTAssertEqual(input(kVK_ForwardDelete, modifiers: [], recording: true, clearing: true), .clear)
        XCTAssertEqual(
            input(kVK_Delete, modifiers: [.command], recording: true, clearing: true),
            .record(HotKeyConfiguration(keyCode: UInt32(kVK_Delete), modifiers: UInt32(cmdKey)))
        )
    }

    func testClipboardEnablementDoesNotClaimUnlockedCapture() {
        for state in [ClipboardHistoryAccess.State.idle, .starting, .ready, .sessionOnly, .temporarilyUnavailable, .unavailable] {
            XCTAssertEqual(ClipboardSettingsStatus.resolve(enabled: false, access: state), .off)
        }
        XCTAssertEqual(ClipboardSettingsStatus.resolve(enabled: true, access: .idle), .starting)
        XCTAssertEqual(ClipboardSettingsStatus.resolve(enabled: true, access: .starting), .starting)
        XCTAssertEqual(ClipboardSettingsStatus.resolve(enabled: true, access: .temporarilyUnavailable), .paused)
        XCTAssertEqual(ClipboardSettingsStatus.resolve(enabled: true, access: .unavailable), .unavailable)
        XCTAssertEqual(ClipboardSettingsStatus.resolve(enabled: true, access: .ready), .ready)
    }

    func testClipboardRecoveryAppearsOnlyForEnabledBlockedHistory() {
        let states: [ClipboardHistoryAccess.State] = [.idle, .starting, .ready, .sessionOnly, .temporarilyUnavailable, .unavailable]
        for state in states {
            let disabled = ClipboardSettingsStatus.resolve(enabled: false, access: state)
            XCTAssertNil(disabled.recoveryActionTitle, "Disabled history must not request access")
        }
        for state in [ClipboardHistoryAccess.State.idle, .starting, .ready, .sessionOnly] {
            let status = ClipboardSettingsStatus.resolve(enabled: true, access: state)
            XCTAssertNil(status.recoveryActionTitle, "Healthy or pending history must not offer another request")
        }
        let blocked = ClipboardSettingsStatus.resolve(enabled: true, access: .temporarilyUnavailable)
        XCTAssertEqual(blocked.recoveryActionTitle, "Try Again")
        XCTAssertTrue(blocked.subtitle.contains("paused"))
        XCTAssertFalse(blocked.subtitle.contains("Allow access"))
        XCTAssertTrue(blocked.subtitle.contains("retry"))
        let unavailable = ClipboardSettingsStatus.resolve(enabled: true, access: .unavailable)
        XCTAssertEqual(unavailable.recoveryActionTitle, "Try Again")
        XCTAssertTrue(unavailable.subtitle.contains("unavailable"))
        XCTAssertFalse(unavailable.subtitle.contains("Allow"))
    }

    func testSessionHistoryDisclosesItsLifetimeWithoutRequestingAccess() {
        let status = ClipboardSettingsStatus.resolve(enabled: true, access: .sessionOnly)
        XCTAssertEqual(status, .sessionOnly)
        XCTAssertEqual(status.title, "This Session")
        XCTAssertTrue(status.subtitle.contains("memory"))
        XCTAssertTrue(status.subtitle.contains("quits"))
        XCTAssertNil(status.recoveryActionTitle)
    }

    func testRepeatCopyFollowsTheSelectedBehavior() {
        let none = WindowRepeatPresentation.detail(for: .none)
        let cycling = WindowRepeatPresentation.detail(for: .cycleSizes)
        XCTAssertTrue(none.contains("unchanged"))
        XCTAssertFalse(none.contains("cycles"))
        XCTAssertTrue(cycling.contains("cycles"))
        XCTAssertTrue(cycling.contains("two thirds"))
    }

    func testFailedTilingRestoreRemainsRecoverableUntilSuccessfulOrDeclined() {
        XCTAssertTrue(WindowTilingRestoration.keepsRecoveryFlag(requested: true, succeeded: false))
        XCTAssertFalse(WindowTilingRestoration.keepsRecoveryFlag(requested: true, succeeded: true))
        XCTAssertFalse(WindowTilingRestoration.keepsRecoveryFlag(requested: false, succeeded: false))
    }

    func testPausedShortcutBindingsDoNotClaimGlobalReadiness() {
        let reason = "Control-Option shortcuts are paused while VoiceOver is on."
        let readiness = WindowShortcutReadiness.resolve(
            enabled: true, accessibilityTrusted: true, registrationError: nil, pauseReason: reason
        )
        XCTAssertEqual(readiness, .paused(reason))
        XCTAssertEqual(readiness.subtitle, reason)
        XCTAssertNotEqual(readiness.title, WindowShortcutReadiness.ready.title)
        XCTAssertEqual(WindowShortcutReadiness.resolve(
            enabled: false, accessibilityTrusted: true, registrationError: nil, pauseReason: reason
        ), .disabled)
    }

    private func input(
        _ keyCode: Int,
        modifiers: NSEvent.ModifierFlags,
        recording: Bool,
        clearing: Bool = false
    ) -> ShortcutRecorderInput {
        ShortcutRecorderInput.resolve(
            keyCode: UInt16(keyCode), modifiers: modifiers,
            isRecording: recording, allowsClearing: clearing
        )
    }
}
