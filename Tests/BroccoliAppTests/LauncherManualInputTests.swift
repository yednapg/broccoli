import AppKit
import XCTest
@testable import BroccoliApp

/// Opt-in validation with physical input during an agreed desktop testing window.
/// There is no event injection, input monitoring, application activation, or app launch.
/// By default the guard skips before creating NSApplication or any window.
@MainActor
final class LauncherManualInputTests: XCTestCase {
    func testPhysicalInputKeepsTheExternalApplicationActive() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["BROCCOLI_LAUNCHER_INPUT_TESTS"] == "1",
              let target = environment["BROCCOLI_LAUNCHER_INPUT_TARGET_PID"],
              let targetPID = Int32(target)
        else {
            throw XCTSkip("Requires an agreed desktop testing window and an explicit existing foreground app PID.")
        }
        let caller = try XCTUnwrap(NSWorkspace.shared.frontmostApplication)
        guard caller.processIdentifier == targetPID,
              targetPID != ProcessInfo.processInfo.processIdentifier
        else {
            throw XCTSkip("The designated external application must already be foreground; the test will not activate it.")
        }

        let deadline = Date().addingTimeInterval(40)
        func remainingTime(upTo limit: TimeInterval) -> TimeInterval {
            max(0, min(limit, deadline.timeIntervalSinceNow))
        }
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        var phase = 0
        controller.applyAppearance(.defaults(design: .liquidGlass))
        defer {
            phase = 3
            controller.onQueryChanged = nil
            controller.onExecute = nil
            controller.onCancel = nil
            controller.onDidHide = nil
            controller.dismiss(notify: false)
        }
        let result = try XCTUnwrap(LauncherPreviewFixture.standard.results.first)
        let typed = expectation(description: "Physical typing reaches the launcher")
        let returned = expectation(description: "Physical Return reaches the launcher")
        let escaped = expectation(description: "Physical Escape reaches the launcher")
        let clickedOutside = expectation(description: "Clicking the caller dismisses the launcher")
        let query = "broccoli focus fixture"
        var observedQuery = false
        var dispatchedResultID: String?

        controller.onQueryChanged = { value in
            guard value == query, !observedQuery else { return }
            observedQuery = true
            controller.apply([result])
            typed.fulfill()
        }
        controller.onExecute = { selected in
            guard phase == 0 else { return }
            dispatchedResultID = selected.entry.id
            controller.dismiss(notify: false)
            returned.fulfill()
        }
        controller.onCancel = {
            guard phase == 1 else { return }
            controller.dismiss(notify: false)
            escaped.fulfill()
        }
        controller.onDidHide = {
            if phase == 2 { clickedOutside.fulfill() }
        }

        print("MANUAL INPUT: Type '\(query)' in Broccoli immediately, then press Return. The caller's field must remain unchanged.")
        controller.show(on: NSScreen.main)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, targetPID)
        XCTAssertTrue(caller.isActive)
        await fulfillment(of: [typed, returned], timeout: remainingTime(upTo: 20))
        XCTAssertEqual(controller.query, query)
        XCTAssertEqual(dispatchedResultID, result.entry.id)
        XCTAssertFalse(controller.isVisible)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, targetPID)
        XCTAssertTrue(caller.isActive)
        guard !controller.isVisible else { return }

        phase = 1
        print("MANUAL INPUT: Press Escape in the reopened launcher.")
        controller.show(on: NSScreen.main)
        await fulfillment(of: [escaped], timeout: remainingTime(upTo: 10))
        XCTAssertFalse(controller.isVisible)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, targetPID)
        XCTAssertTrue(caller.isActive)
        guard !controller.isVisible else { return }

        phase = 2
        print("MANUAL INPUT: Click the designated caller's window outside Broccoli.")
        controller.show(on: NSScreen.main)
        await fulfillment(of: [clickedOutside], timeout: remainingTime(upTo: 10))
        phase = 3
        XCTAssertFalse(controller.isVisible)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, targetPID)
        XCTAssertTrue(caller.isActive)
    }
}
