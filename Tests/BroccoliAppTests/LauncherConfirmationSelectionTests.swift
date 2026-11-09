import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherConfirmationSelectionTests: XCTestCase {
    func testReturnConfirmationExpiryAndSelectionCancellationWithoutExecutingActions() throws {
        let start = Date(timeIntervalSince1970: 10_000)
        for design in LauncherDesign.allCases {
            let panel = LauncherPanelController(iconCache: IconCache(startsNativeIconResolution: false))
            panel.applyAppearance(.defaults(design: design))
            panel.setMode(.main, initialQuery: "power")
            let results = ["restart", "shutdown"].map { name in
                RankedResult(entry: SearchEntry(id: "action:power.\(name)", kind: .action,
                    title: name.capitalized, target: .action(id: "power.\(name)")), score: 100)
            }
            panel.apply(results)
            var confirmation = DisruptiveActionConfirmation()
            var now = start
            var dispatched: [String] = []
            panel.onSelectionChanged = { confirmation.cancel(); panel.clearConfirmation() }
            panel.onExecute = { result in
                guard case .action(let id) = result.entry.target else { return XCTFail("Expected an action") }
                if confirmation.needsConfirmation(for: id, now: now) {
                    panel.showConfirmation(for: result.entry.id)
                } else {
                    dispatched.append(id)
                    panel.clearConfirmation()
                }
            }
            func key(_ selector: Selector) {
                XCTAssertTrue(panel.control(panel.searchFieldView, textView: NSTextView(), doCommandBy: selector))
            }
            key(#selector(NSResponder.insertNewline(_:)))
            XCTAssertTrue(dispatched.isEmpty)
            XCTAssertEqual(confirmation.id, "power.restart", "Reload must not cancel the pending action")
            XCTAssertEqual(panel.selectedResultID, results[0].entry.id)
            key(#selector(NSResponder.insertNewline(_:)))
            XCTAssertEqual(dispatched, ["power.restart"])
            key(#selector(NSResponder.insertNewline(_:)))
            now = start.addingTimeInterval(5)
            key(#selector(NSResponder.insertNewline(_:)))
            XCTAssertEqual(dispatched.count, 1, "Expired confirmation starts another cycle")
            XCTAssertEqual(panel.selectedResultID, results[0].entry.id)
            key(#selector(NSResponder.moveDown(_:)))
            XCTAssertNil(confirmation.id)
            key(#selector(NSResponder.insertNewline(_:)))
            XCTAssertEqual(confirmation.id, "power.shutdown")
            XCTAssertEqual(dispatched.count, 1)
            confirmation.cancel()
            panel.clearConfirmation()
            key(#selector(NSResponder.insertNewline(_:)))
            XCTAssertEqual(dispatched.count, 1, "Cancellation requires another confirmation")
            panel.onExecute = nil
            panel.onSelectionChanged = nil
        }
    }

    func testConfirmationKeepsSelectionAndReturnTarget() throws {
        for design in [LauncherDesign.minimal, .liquidGlass] {
            let controller = LauncherPanelController(iconCache: IconCache(startsNativeIconResolution: false))
            controller.applyAppearance(.defaults(design: design), force: true)
            controller.setMode(.main, initialQuery: "restart")
            let result = RankedResult(entry: SearchEntry(id: "action:power.restart", kind: .action,
                title: "Restart", target: .action(id: "power.restart")), score: 1000)
            controller.apply([result])
            XCTAssertEqual(controller.selectedResultID, result.entry.id, "before confirmation: \(design)")
            controller.showConfirmation(for: result.entry.id)
            XCTAssertEqual(controller.selectedResultID, result.entry.id, "during confirmation: \(design)")
            var dispatched: RankedResult?
            controller.onExecute = { dispatched = $0 }
            XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
            XCTAssertEqual(dispatched, result, "Return during confirmation: \(design)")
            controller.clearConfirmation()
            XCTAssertEqual(controller.selectedResultID, result.entry.id, "after confirmation: \(design)")
            XCTAssertFalse(controller.isVisible)
        }
    }
}
