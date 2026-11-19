import XCTest
@testable import BroccoliApp

final class LauncherPendingResizeTests: XCTestCase {
    func testRepeatedRequestsForTheSameHeightKeepTheirDeadline() {
        let request = LauncherPendingResize(
            height: 150, delay: LauncherMotionMetrics.liquidGlassShrinkDelay, now: 1, previous: nil
        )
        let batch = LauncherPendingResize(
            height: 150, delay: LauncherMotionMetrics.liquidGlassShrinkDelay, now: 1.03, previous: request
        )
        XCTAssertEqual(batch, request)
        XCTAssertEqual(batch.startsAt, 1.05, accuracy: 0.001)
    }

    func testChangingTheTargetUsesTheNewResultsTime() {
        let request = LauncherPendingResize(
            height: 150, delay: LauncherMotionMetrics.liquidGlassShrinkDelay, now: 1, previous: nil
        )
        let fallback = LauncherPendingResize(
            height: 200, delay: LauncherMotionMetrics.liquidGlassShrinkDelay, now: 1.30, previous: request
        )
        XCTAssertEqual(fallback.startsAt, 1.35, accuracy: 0.001)
    }

}
