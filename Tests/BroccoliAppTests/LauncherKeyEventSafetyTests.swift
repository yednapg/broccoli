import AppKit
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherKeyEventSafetyTests: XCTestCase {
    func testRepeatInspectionIgnoresNonKeyboardEvents() throws {
        let notification = try XCTUnwrap(NSEvent.otherEvent(with: .applicationDefined,
            location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0))
        XCTAssertFalse(LauncherArrowRepeatGate.isRepeatingKeyEvent(notification))
        XCTAssertFalse(LauncherArrowRepeatGate.isRepeatingKeyEvent(nil))
        for repeating in [false, true] {
            let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: repeating, keyCode: 125))
            XCTAssertEqual(LauncherArrowRepeatGate.isRepeatingKeyEvent(key), repeating)
        }
    }
}
