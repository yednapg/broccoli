import Foundation
import XCTest
@testable import BroccoliApp

/// Numerical opening regressions only. These tests never create an application, window,
/// field editor, or display link, so they can run while the desktop remains in use.
@MainActor
final class LauncherPresentationMotionTests: XCTestCase {
    private func opening(at time: CFTimeInterval = 0) -> LauncherPresentationMotion {
        LauncherPresentationMotion(
            spring: LauncherMotionMetrics.liquidGlassAppearSpring,
            initialScale: LauncherMotionMetrics.liquidGlassAppearInitialScale,
            initialVelocity: LauncherMotionMetrics.liquidGlassAppearInitialVelocity,
            initialOpacity: LauncherMotionMetrics.liquidGlassAppearInitialOpacity,
            fadeDuration: LauncherMotionMetrics.liquidGlassAppearFadeDuration,
            fadeExponent: LauncherMotionMetrics.liquidGlassAppearFadeExponent,
            at: time
        )
    }

    func testWholeOpeningMatchesRecordedContactWidthsIncludingTheFirstVisiblePhase() {
        let motion = opening()
        // The clean second opening in the supplied 60 Hz recording starts at 15.2 s.
        // These are measured Retina contact-line pixels, not fitted model outputs.
        let restWidth = 1282.3
        let widths = [
            1383.972, 1354.347, 1328.266, 1306.314,
            1290.195, 1278.311, 1272.196, 1268.317,
            1268.296, 1270.292, 1272.322, 1276.175,
            1278.297, 1280.319, 1282.313, 1284.305,
        ]
        for (frame, width) in widths.enumerated() {
            let time = Double(frame) / 60
            XCTAssertEqual(motion.scale(at: time) * restWidth, width, accuracy: 2,
                           "Recorded opening frame \(frame), \(time) s")
        }
    }

    func testWholeWindowFadeMatchesRecordedContrastAndFinishesWithTheOpening() {
        let motion = opening()
        // Text contrast gives an approximate opacity envelope; wallpaper, glass and
        // recording compression make its precision lower than the contact-line fit.
        let recordedOpacity = [0.306, 0.504, 0.669, 0.835, 0.950, 1]
        for (frame, opacity) in recordedOpacity.enumerated() {
            XCTAssertEqual(motion.opacity(at: Double(frame) / 60), opacity, accuracy: 0.03,
                           "Recorded fade frame \(frame)")
        }
        XCTAssertFalse(motion.isSettled(at: 0.1, tolerance: 0.5 / 320),
                       "The fade can finish while the sides are still moving")
        XCTAssertEqual(motion.opacity(at: 0.5), 1)
        XCTAssertEqual(motion.scale(at: 0.5), 1, accuracy: 0.0001)
        XCTAssertTrue(motion.isSettled(at: 0.5, tolerance: 0.5 / 320))
    }

    func testDelayedFirstDisplayCallbackCatchesUpWithoutRebasingTheOpening() {
        let motion = opening(at: 100)
        var now: CFTimeInterval = 100.1
        var frames: [(time: CFTimeInterval, scale: Double, opacity: Double)] = []
        let clock = LauncherMotionClock(now: { now }) { time in
            frames.append((time, motion.scale(at: time), motion.opacity(at: time)))
        }

        // No callback arrives for 100 ms. Its stale presentation prediction must not
        // restart the wide, faint first frame when the main loop finally services it.
        clock.tick(at: 100 + 1.0 / 60)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].time, 100.1)
        XCTAssertEqual(frames[0].scale * 1282.3, 1272.196, accuracy: 2)
        XCTAssertEqual(frames[0].opacity, 1)
        XCTAssertEqual(motion.startTime, 100)

        now = 100.5
        clock.tick(at: 100.02)
        XCTAssertTrue(motion.isSettled(at: frames[1].time, tolerance: 0.5 / 320))
        XCTAssertEqual(frames[1].scale, 1, accuracy: 0.0001)
        XCTAssertEqual(frames[1].opacity, 1)
        XCTAssertFalse(clock.isRunning, "Manual ticks must not install a display link")
    }

    func testOpeningSamplesAgreeAtCommonTimesOnSixtyAndOneHundredTwentyHertz() {
        let motion = opening(at: 100)
        var slowFrames: [(scale: Double, opacity: Double)] = []
        var fastFrames: [(scale: Double, opacity: Double)] = []
        let slowClock = LauncherMotionClock(now: { 100 }) { time in
            slowFrames.append((motion.scale(at: time), motion.opacity(at: time)))
        }
        let fastClock = LauncherMotionClock(now: { 100 }) { time in
            fastFrames.append((motion.scale(at: time), motion.opacity(at: time)))
        }
        for frame in 0...30 { slowClock.tick(at: 100 + Double(frame) / 60) }
        for frame in 0...60 { fastClock.tick(at: 100 + Double(frame) / 120) }
        for frame in slowFrames.indices {
            XCTAssertEqual(slowFrames[frame].scale, fastFrames[frame * 2].scale, accuracy: 1e-12)
            XCTAssertEqual(slowFrames[frame].opacity, fastFrames[frame * 2].opacity, accuracy: 1e-12)
        }
        XCTAssertFalse(slowClock.isRunning)
        XCTAssertFalse(fastClock.isRunning)
    }

    func testOpacityStaysBoundedAndMonotonicAndClampsBeforeTheEpoch() {
        let motion = opening(at: 10)
        XCTAssertEqual(motion.scale(at: 9), motion.scale(at: 10))
        XCTAssertEqual(motion.opacity(at: 9), 0.3, accuracy: 1e-12)
        var previous = 0.0
        for step in -100...1000 {
            let opacity = motion.opacity(at: 10 + Double(step) / 1000)
            XCTAssertGreaterThanOrEqual(opacity, 0)
            XCTAssertLessThanOrEqual(opacity, 1)
            XCTAssertGreaterThanOrEqual(opacity, previous)
            previous = opacity
        }
        XCTAssertEqual(previous, 1)
    }

    func testSettlementWaitsForAFadeEvenWhenTheSpringStartsAtRest() {
        let motion = LauncherPresentationMotion(
            spring: LauncherSpring(dampingRatio: 1, naturalFrequency: 22),
            initialScale: 1, initialVelocity: 0, initialOpacity: 0.3,
            fadeDuration: 0.2, at: 10
        )
        XCTAssertEqual(motion.scale(at: 10.1), 1)
        XCTAssertFalse(motion.isSettled(at: 10.1, tolerance: 0.001))
        XCTAssertTrue(motion.isSettled(at: 10.2, tolerance: 0.001))
        XCTAssertEqual(motion.opacity(at: 10.2), 1)
    }
}
