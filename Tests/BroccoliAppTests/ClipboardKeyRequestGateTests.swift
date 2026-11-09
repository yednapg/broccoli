import XCTest
@testable import BroccoliApp

/// Silent key requests remain bounded even when secure storage is temporarily unavailable.
final class ClipboardKeyRequestGateTests: XCTestCase {
    func testAsksOnlyWhileHistoryIsOnAndNotRunning() {
        var gate = ClipboardKeyRequestGate()
        XCTAssertFalse(gate.beginRequest(historyEnabled: false, historyRunning: false))
        XCTAssertFalse(gate.beginRequest(historyEnabled: true, historyRunning: true))
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false))
    }

    func testOneRequestAtATime() {
        var gate = ClipboardKeyRequestGate()
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false))
        XCTAssertFalse(gate.beginRequest(historyEnabled: true, historyRunning: false), "A settings change while a request is active")
    }

    func testRefusedRequestIsNotRepeatedOnEverySettingsChange() {
        var gate = ClipboardKeyRequestGate()
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false))
        gate.finish(succeeded: false)
        for _ in 0..<3 {
            XCTAssertFalse(gate.beginRequest(historyEnabled: true, historyRunning: false))
        }
    }

    func testTurningHistoryOffAndOnAsksAgain() {
        var gate = ClipboardKeyRequestGate()
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false))
        gate.finish(succeeded: false)
        XCTAssertFalse(gate.beginRequest(historyEnabled: false, historyRunning: false))
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false))
    }

    func testExplicitRetryBypassesFailureButNotAnActiveRequest() {
        var gate = ClipboardKeyRequestGate()
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false))
        gate.finish(succeeded: false)
        XCTAssertTrue(gate.beginRequest(historyEnabled: true, historyRunning: false, userInitiated: true))
        XCTAssertFalse(gate.beginRequest(historyEnabled: true, historyRunning: false, userInitiated: true))
        gate.finish(succeeded: false)
        XCTAssertFalse(gate.beginRequest(historyEnabled: true, historyRunning: false))
    }

    func testExplicitRetryStillRequiresEnabledAndStoppedHistory() {
        var gate = ClipboardKeyRequestGate()
        XCTAssertFalse(gate.beginRequest(historyEnabled: false, historyRunning: false, userInitiated: true))
        XCTAssertFalse(gate.beginRequest(historyEnabled: true, historyRunning: true, userInitiated: true))
    }
}
