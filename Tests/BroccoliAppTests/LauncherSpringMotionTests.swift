import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// Liquid Glass moves like the reference interface: its height follows one damped spring measured from a
/// reference recording, and its hotkey presentation pops in with a horizontal wobble.
@MainActor
final class LauncherSpringMotionTests: XCTestCase {
    func testDelayedDisplayCallbackCatchesUpToTheSpringClock() {
        var now: CFTimeInterval = 100
        let spring = LauncherSpringMotion(spring: LauncherMotionMetrics.liquidGlassHeightSpring,
            from: 57, to: 241, at: now)
        var frames: [CFTimeInterval] = []
        let clock = LauncherMotionClock(now: { now }) { frames.append($0) }
        clock.tick(at: 100.016)
        XCTAssertEqual(frames.last, 100.016, "An on-time frame keeps its display prediction")
        // Simulate a busy main loop without making the test sleep or relaxing a deadline.
        now = 100.6
        clock.tick(at: 100.15)
        let time = frames.last!
        XCTAssertEqual(time, now)
        XCTAssertTrue(spring.isSettled(at: time, tolerance: 0.5))
        XCTAssertFalse(spring.isSettled(at: 100.15, tolerance: 0.5),
                       "Replaying the stale prediction leaves a visibly unfinished resize")
    }
    private let heightSpring = LauncherMotionMetrics.liquidGlassHeightSpring
    private let tolerance = Double(LauncherMotionMetrics.springRestTolerance)

    /// Samples a motion every millisecond for `duration`.
    private func samples(
        _ motion: LauncherSpringMotion,
        over duration: TimeInterval = 0.6
    ) -> [(time: TimeInterval, value: Double)] {
        stride(from: 0.0, through: duration, by: 0.001).map { ($0, motion.value(at: $0)) }
    }

    // MARK: - Solver

    func testHeightSpringMatchesNativeMeasuredExpansion() {
        // The reference interface's bottom edge travelled 409.5 points from the bar to its rows.
        let travel = 409.5
        let motion = LauncherSpringMotion(spring: heightSpring, from: 57, to: 57 + travel, at: 0)
        let curve = samples(motion)
        let peak = curve.max { $0.value < $1.value }!
        XCTAssertEqual((peak.value - 57 - travel) / travel, 0.011, accuracy: 0.002,
                       "About 1% of the travel past the rows, as the reference interface's 4 points")
        XCTAssertEqual(peak.time, 0.25, accuracy: 0.01)
        XCTAssertEqual(heightSpring.peakTime, peak.time, accuracy: 0.002)
        XCTAssertEqual(heightSpring.peakOvershoot, (peak.value - 57 - travel) / travel, accuracy: 0.0005)
        XCTAssertEqual(motion.value(at: 0.2), 57 + travel, accuracy: 1, "It reaches the rows at 0.2 s")
        // The reference interface's edge, in points short of its rows. While the edge moves 60 to 70 points
        // a frame, a third of a frame is about 25 points.
        let reference: [(TimeInterval, Double)] = [
            (0.017, 384), (0.050, 297), (0.117, 56), (0.167, 16.5), (0.200, 0), (0.250, -4), (0.333, -2),
        ]
        for (time, short) in reference {
            XCTAssertEqual(57 + travel - motion.value(at: time), short, accuracy: time < 0.15 ? 25 : 3,
                           "At \(time) s")
        }
        let settle = motion.settleDuration(tolerance: tolerance)
        XCTAssertEqual(settle, 0.42, accuracy: 0.03, "The reference settles at 0.42 s")
        for (time, value) in curve where time >= settle {
            XCTAssertLessThan(abs(value - 57 - travel), tolerance)
        }
    }

    func testCollapseSquashesTheBarBelowItsRestHeightAndSpringsBack() {
        let motion = LauncherSpringMotion(spring: heightSpring, from: 57 + 409.5, to: 57, at: 0)
        let lowest = samples(motion).min { $0.value < $1.value }!
        XCTAssertEqual(lowest.value, 57 - 4.5, accuracy: 0.6, "the reference interface's bar squashed to 52.5 points")
        XCTAssertEqual(lowest.time, 0.25, accuracy: 0.01)
        XCTAssertEqual(motion.value(at: 0.6), 57, accuracy: 0.05)
    }

    func testRetargetKeepsPositionAndVelocityAndConvergesToTheNewTarget() {
        var motion = LauncherSpringMotion(spring: heightSpring, from: 57, to: 466, at: 10)
        let retargetTime = 10.08
        let before = (motion.value(at: retargetTime), motion.velocity(at: retargetTime))
        XCTAssertGreaterThan(before.1, 1000, "Mid-growth the edge is moving fast")
        motion.retarget(to: 127, at: retargetTime)
        XCTAssertEqual(motion.value(at: retargetTime), before.0, accuracy: 1e-9)
        XCTAssertEqual(motion.velocity(at: retargetTime), before.1, accuracy: 1e-9)
        // One frame later it is still moving down; the new target bends it back.
        XCTAssertGreaterThan(motion.value(at: retargetTime + 1.0 / 120), before.0)
        XCTAssertEqual(motion.target, 127)
        XCTAssertEqual(motion.value(at: retargetTime + 1), 127, accuracy: 0.01)
        XCTAssertTrue(motion.isSettled(at: retargetTime + 1, tolerance: tolerance))
        XCTAssertFalse(motion.isSettled(at: retargetTime + 0.05, tolerance: tolerance))
    }

    func testCriticalAndOverdampedSpringsStartInPlaceAndSettleWithoutOvershoot() {
        for ratio in [1.0, 1.5] {
            let spring = LauncherSpring(dampingRatio: ratio, naturalFrequency: 22)
            var motion = LauncherSpringMotion(spring: spring, from: 0, velocity: 0, to: 100, at: 0)
            XCTAssertEqual(motion.value(at: 0), 0, accuracy: 1e-9)
            XCTAssertEqual(motion.velocity(at: 0), 0, accuracy: 1e-9)
            XCTAssertLessThanOrEqual(samples(motion, over: 2).map(\.value).max()!, 100 + 1e-9)
            let settle = motion.settleDuration(tolerance: tolerance)
            XCTAssertLessThan(abs(motion.value(at: settle) - 100), tolerance)
            let before = (motion.value(at: 0.05), motion.velocity(at: 0.05))
            motion.retarget(to: 0, at: 0.05)
            XCTAssertEqual(motion.value(at: 0.05), before.0, accuracy: 1e-9)
            XCTAssertEqual(motion.velocity(at: 0.05), before.1, accuracy: 1e-9)
        }
    }

    func testAppearSpringPopsLikeNative() {
        let motion = LauncherSpringMotion(
            spring: LauncherMotionMetrics.liquidGlassAppearSpring,
            from: LauncherMotionMetrics.liquidGlassAppearInitialScale,
            velocity: LauncherMotionMetrics.liquidGlassAppearInitialVelocity,
            to: 1,
            at: 0
        )
        let curve = samples(motion, over: 0.5)
        XCTAssertEqual(motion.value(at: 0) * 1282.3, 1383.972, accuracy: 2,
                       "The first visible contact line includes the wide initial phase")
        let narrowest = curve.min { $0.value < $1.value }!
        XCTAssertEqual(narrowest.value * 1282.3, 1268.296, accuracy: 2,
                       "The reference narrows about 1.1% past its rest width")
        XCTAssertEqual(narrowest.time, 0.125, accuracy: 0.01)
        let rebound = curve.filter { $0.time > 0.2 }.max { $0.value < $1.value }!
        XCTAssertEqual(rebound.value * 1282.3, 1284.305, accuracy: 2)
        XCTAssertEqual(rebound.time, 0.285, accuracy: 0.02)
        // Half a point at either side of the 640-point bar.
        let sideTolerance = tolerance / 320
        XCTAssertLessThan(motion.settleDuration(tolerance: sideTolerance), 0.3, "The reference is at rest by 0.3 s")
    }

    // MARK: - Live panel

    private func liquidGlassController(
        reducesMotion: Bool = false,
        motionTime: @escaping @MainActor () -> CFTimeInterval = { CACurrentMediaTime() }
    ) -> LauncherPanelController {
        let environment = LauncherAppearanceEnvironment(
            reducesTransparency: false, increasesContrast: false,
            resolvedAppearance: .dark, reducesMotion: reducesMotion, backingScale: 2)
        let controller = LauncherPanelController(environmentProvider: { environment }, motionTime: motionTime)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        return controller
    }

    private func runMainLoop(for duration: TimeInterval, sample: () -> Void = {}) {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            sample()
        }
    }

    /// Runs the main loop until the panel's motion ends, without assuming how fast a busy
    /// machine steps it.
    private func runMainLoop(
        whileMoving controller: LauncherPanelController,
        timeout: TimeInterval = 2,
        sample: () -> Void = {}
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while controller.isExpansionAnimationInFlight || controller.isAppearMotionInFlight, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            sample()
        }
        XCTAssertFalse(controller.isExpansionAnimationInFlight, "The motion did not finish within \(timeout) s")
        XCTAssertFalse(controller.isAppearMotionInFlight, "The pop did not finish within \(timeout) s")
    }

    func testCollapseSquashKeepsACapsuleInTheGlassTheClipAndTheWindowShape() throws {
        _ = NSApplication.shared
        let controller = liquidGlassController()
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let surface = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        let tint = glass.tintColor
        let style = glass.style
        let content = surface.contentHost.subviews.first
        let responder = window.firstResponder
        let field = controller.searchFieldView
        let top = window.frame.maxY
        let restHeight = LauncherLiquidGlassMetrics.searchHeight

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)
        runMainLoop(whileMoving: controller)
        let expandedHeight = window.frame.height
        let fieldTop = window.frame.height - field.convert(field.bounds, to: nil).maxY

        controller.setMode(.main, initialQuery: "")
        controller.apply([])
        var lowest = CGFloat.infinity
        runMainLoop(whileMoving: controller) {
            let height = window.frame.height
            lowest = min(lowest, height)
            let radius = min(LauncherLiquidGlassMetrics.cornerRadius, height / 2)
            XCTAssertEqual(window.frame.maxY, top, "The top edge stays fixed through the squash")
            XCTAssertEqual(surface.frame.height, height)
            XCTAssertEqual(surface.glass.frame, surface.bounds, "The persistent glass follows every spring frame")
            XCTAssertEqual(surface.isExpanded, height > restHeight)
            XCTAssertTrue(surface.glass === glass)
            XCTAssertFalse(surface.glass.isHidden)
            XCTAssertEqual(surface.glass.style, style)
            XCTAssertEqual(surface.glass.tintColor, tint)
            XCTAssertTrue(surface.contentHost.subviews.first === content)
            XCTAssertTrue(window.firstResponder === responder)
            let shownRadius = height > restHeight
                ? min(LauncherLiquidGlassMetrics.expandedCornerRadius, height / 2)
                : radius
            XCTAssertEqual(surface.glass.cornerRadius, shownRadius)
            XCTAssertEqual(surface.contentHost.layer?.cornerRadius, shownRadius)
            XCTAssertEqual(controller.windowCornerMaskRadius, shownRadius)
            XCTAssertEqual(window.frame.height - field.convert(field.bounds, to: nil).maxY, fieldTop,
                           accuracy: 0.01, "The query stays put while the bar squashes, as the reference interface's does")
        }
        // 1.1% of the travel: the reference interface's 409.5-point collapse squashed its bar 4.5 points.
        let squash = (expandedHeight - restHeight) * heightSpring.peakOvershoot
        XCTAssertGreaterThan(squash, 1.5)
        XCTAssertEqual(lowest, (restHeight - squash).rounded(), accuracy: 1.01, "The bar squashes below its rest height")
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height, restHeight)
        XCTAssertEqual(surface.glass.cornerRadius, LauncherLiquidGlassMetrics.cornerRadius)
        XCTAssertFalse(surface.isExpanded)
        XCTAssertEqual(controller.windowCornerMaskRadius, LauncherLiquidGlassMetrics.cornerRadius)
        XCTAssertFalse(controller.isMotionClockRunning, "A settled launcher stops its display clock")
    }

    func testGrowthOvershootsItsRowsAndSettlesExactlyThenStopsTheClock() throws {
        _ = NSApplication.shared
        let controller = liquidGlassController()
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let full = LauncherPreviewFixture.standard.results
        let expanded = theme.panelHeight(resultCount: full.count)
        XCTAssertFalse(controller.isMotionClockRunning)

        let surface = try XCTUnwrap(window.contentView?.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        let tint = glass.tintColor
        let style = glass.style
        let content = surface.contentHost.subviews.first
        let responder = window.firstResponder
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        XCTAssertEqual(controller.listedResultIDs.count, full.count, "Rows commit before the motion")
        var highest: CGFloat = 0
        var sawClock = false
        runMainLoop(whileMoving: controller) {
            let height = window.frame.height
            highest = max(highest, height)
            sawClock = sawClock || controller.isMotionClockRunning
            XCTAssertTrue(surface.glass === glass)
            XCTAssertEqual(surface.glass.frame, surface.bounds, "The same glass follows the window on every frame")
            XCTAssertFalse(surface.glass.isHidden)
            XCTAssertEqual(surface.glass.style, style)
            XCTAssertEqual(surface.glass.tintColor, tint)
            XCTAssertTrue(surface.contentHost.subviews.first === content)
            XCTAssertEqual(surface.isExpanded, height > theme.searchHeight)
            XCTAssertEqual(surface.bounds.height, height)
            XCTAssertTrue(window.firstResponder === responder)
        }
        XCTAssertTrue(sawClock)
        let expectedOvershoot = (expanded - theme.searchHeight) * heightSpring.peakOvershoot
        XCTAssertEqual(highest - expanded, expectedOvershoot.rounded(), accuracy: 1.01)
        XCTAssertGreaterThan(highest, expanded, "The spring runs past the rows before it settles")
        XCTAssertEqual(window.frame.height, expanded)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertFalse(controller.isMotionClockRunning)
    }

    func testRetargetMidGrowthContinuesFromTheCurrentHeight() throws {
        _ = NSApplication.shared
        var time: CFTimeInterval = 100
        let controller = liquidGlassController(motionTime: { time })
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let full = LauncherPreviewFixture.standard.results
        let surface = try XCTUnwrap(window.contentView?.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        let tint = glass.tintColor
        let style = glass.style
        let content = surface.contentHost.subviews.first
        let responder = window.firstResponder

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(Array(full.prefix(2)))
        controller.flushPendingExpansion()
        // Retarget at a known spring phase. Wall-clock sleeps can miss every display-link
        // callback on a loaded Mac, so they do not establish a mid-growth precondition.
        time += 0.06
        controller.stepMotion(at: time)
        let midHeight = window.frame.height
        XCTAssertGreaterThan(midHeight, theme.searchHeight)
        let firstMotion = LauncherSpringMotion(spring: heightSpring, from: Double(theme.searchHeight),
            to: Double(theme.panelHeight(resultCount: 2)), at: 100)
        XCTAssertEqual(midHeight, CGFloat(firstMotion.value(at: time)).rounded())
        XCTAssertTrue(controller.isExpansionAnimationInFlight)

        controller.apply(full)
        controller.flushPendingExpansion()
        XCTAssertEqual(window.frame.height, midHeight, "A new query never snaps the window")
        var previous = midHeight
        var largestStep: CGFloat = 0
        for _ in 0..<240 where controller.isExpansionAnimationInFlight {
            time += 1.0 / 120
            controller.stepMotion(at: time)
            largestStep = max(largestStep, abs(window.frame.height - previous))
            previous = window.frame.height
            XCTAssertTrue(surface.glass === glass)
            XCTAssertFalse(surface.glass.isHidden)
            XCTAssertEqual(surface.glass.frame, surface.bounds)
            XCTAssertEqual(surface.glass.style, style)
            XCTAssertEqual(surface.glass.tintColor, tint)
            XCTAssertTrue(surface.contentHost.subviews.first === content)
            XCTAssertTrue(window.firstResponder === responder)
        }
        XCTAssertLessThan(largestStep, 120, "The retarget bends the motion instead of jumping")
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: full.count))
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertFalse(controller.isMotionClockRunning)
    }

    func testHotkeyPresentationPopsAboutAFixedCenterWithTheFieldAlreadyKey() throws {
        _ = NSApplication.shared
        let controller = liquidGlassController()
        controller.showForAutomatedTests(animatesAppearance: true)
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let width = LauncherLiquidGlassMetrics.width
        let center = window.frame.midX
        let top = window.frame.maxY

        XCTAssertTrue(controller.isAppearMotionInFlight)
        XCTAssertTrue(controller.isMotionClockRunning)
        let recordedInitialScale = CGFloat(1383.972 / 1282.3)
        XCTAssertEqual(window.frame.width, width + 2 * (width * (recordedInitialScale - 1) / 2).rounded(),
                       "The first frame includes the reference's complete wide phase")
        XCTAssertEqual(window.alphaValue, 0.3, accuracy: 0.001)
        XCTAssertTrue(window.firstResponder === controller.searchFieldView.currentEditor(),
                      "Typing never waits for the pop")
        let root = try XCTUnwrap(window.contentView)
        let surface = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)
        var narrowest = CGFloat.infinity
        runMainLoop(whileMoving: controller) {
            narrowest = min(narrowest, window.frame.width)
            XCTAssertEqual(window.frame.midX, center, "The pop is symmetric about the bar's center")
            XCTAssertEqual(window.frame.maxY, top)
            XCTAssertEqual(window.frame.height, LauncherLiquidGlassMetrics.searchHeight)
            XCTAssertEqual(surface.frame.size, window.frame.size, "The surface fits the window exactly")
        }
        XCTAssertLessThan(narrowest, width - 4, "It narrows past its width before settling")
        XCTAssertFalse(controller.isAppearMotionInFlight)
        XCTAssertFalse(controller.isMotionClockRunning)
        XCTAssertEqual(window.frame.width, width)
        XCTAssertEqual(window.frame.midX, center)
        XCTAssertEqual(window.alphaValue, 1)
    }

    func testTypingDuringThePopRunsBothMotionsToTheirOwnRest() throws {
        _ = NSApplication.shared
        let controller = liquidGlassController()
        controller.showForAutomatedTests(animatesAppearance: true)
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let full = LauncherPreviewFixture.standard.results
        let center = window.frame.midX
        let top = window.frame.maxY
        let surface = try XCTUnwrap(window.contentView?.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        let tint = glass.tintColor
        let style = glass.style
        let content = surface.contentHost.subviews.first
        let responder = window.firstResponder

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        XCTAssertTrue(controller.isAppearMotionInFlight)
        runMainLoop(whileMoving: controller) {
            XCTAssertEqual(window.frame.maxY, top)
            XCTAssertEqual(window.frame.midX, center)
            XCTAssertTrue(surface.glass === glass)
            XCTAssertFalse(surface.glass.isHidden)
            XCTAssertEqual(surface.glass.frame, surface.bounds)
            XCTAssertEqual(surface.glass.style, style)
            XCTAssertEqual(surface.glass.tintColor, tint)
            XCTAssertTrue(surface.contentHost.subviews.first === content)
            XCTAssertTrue(window.firstResponder === responder)
        }
        XCTAssertEqual(window.frame.width, LauncherLiquidGlassMetrics.width)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: full.count))
        XCTAssertFalse(controller.isMotionClockRunning)
    }

    func testDismissDuringThePopRestoresTheWidthAndStopsTheClock() {
        _ = NSApplication.shared
        let controller = liquidGlassController()
        controller.showForAutomatedTests(animatesAppearance: true)
        let window = controller.visibilityIsolationWindow
        XCTAssertTrue(controller.isAppearMotionInFlight)
        controller.dismiss(notify: false)
        XCTAssertFalse(controller.isAppearMotionInFlight)
        XCTAssertFalse(controller.isMotionClockRunning)
        XCTAssertEqual(window.frame.width, LauncherLiquidGlassMetrics.width)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(window.acceptsMouseMovedEvents)
        XCTAssertNil(controller.searchFieldView.currentEditor(),
                     "Dismissal releases the editor instead of retaining keyboard ownership")
    }

    func testDelayedFirstOpeningFrameUsesTheOriginalPresentationEpoch() {
        _ = NSApplication.shared
        var time: CFTimeInterval = 100
        let controller = liquidGlassController(motionTime: { time })
        controller.showForAutomatedTests(animatesAppearance: true)
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow

        // The first callback arrives six recording frames late. It must show the
        // measured 100 ms phase, rather than rebasing to the initial wide frame.
        time += 0.1
        controller.stepMotion(at: time)
        let recordedScale = CGFloat(1272.196 / 1282.3)
        XCTAssertEqual(window.frame.width, LauncherLiquidGlassMetrics.width * recordedScale,
                       accuracy: 1.1, "Allow whole-point rounding of the two window edges")
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertTrue(controller.isAppearMotionInFlight)
    }

    func testRapidDismissAndReopenStartsAFreshOpeningAndReleasesHiddenInput() {
        _ = NSApplication.shared
        var time: CFTimeInterval = 100
        let controller = liquidGlassController(motionTime: { time })
        controller.showForAutomatedTests(animatesAppearance: true)
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        time += 0.04
        controller.stepMotion(at: time)
        XCTAssertGreaterThan(window.alphaValue, 0.3)
        XCTAssertLessThan(window.alphaValue, 1)

        controller.dismiss(notify: false)
        // A late display/activation callback while hidden cannot revive the editor,
        // geometry, alpha, or display clock of the dismissed presentation.
        controller.stepMotion(at: 100.1)
        controller.restoreSearchFocusIfVisible()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertNil(controller.searchFieldView.currentEditor())
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(window.acceptsMouseMovedEvents)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertEqual(window.frame.width, LauncherLiquidGlassMetrics.width)
        XCTAssertFalse(controller.isMotionClockRunning)

        time = 100.2
        controller.showForAutomatedTests(animatesAppearance: true)
        XCTAssertEqual(window.alphaValue, 0.3, accuracy: 0.001)
        XCTAssertGreaterThan(window.frame.width, LauncherLiquidGlassMetrics.width)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertTrue(window.acceptsMouseMovedEvents)
        XCTAssertTrue(window.firstResponder === controller.searchFieldView.currentEditor())
        time += 0.1
        controller.stepMotion(at: time)
        XCTAssertEqual(window.frame.width,
                       LauncherLiquidGlassMetrics.width * CGFloat(1272.196 / 1282.3), accuracy: 1.1,
                       "The reopened launcher uses its own epoch rather than the dismissed one")
        XCTAssertEqual(window.alphaValue, 1)
    }

    func testReduceMotionPresentsWithoutAPopAndCommitsHeightInstantly() {
        _ = NSApplication.shared
        let controller = liquidGlassController(reducesMotion: true)
        controller.showForAutomatedTests(animatesAppearance: true)
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        XCTAssertFalse(controller.isAppearMotionInFlight)
        XCTAssertFalse(controller.isMotionClockRunning)
        XCTAssertEqual(window.frame.width, LauncherLiquidGlassMetrics.width)
        XCTAssertEqual(window.alphaValue, 1, "Reduce Motion also bypasses the opening fade")

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertFalse(controller.isMotionClockRunning)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: LauncherPreviewFixture.standard.results.count))
    }

    func testMinimalPresentsInstantlyAndEasesWithoutOvershoot() {
        _ = NSApplication.shared
        let controller = LauncherPanelController(environmentProvider: {
            LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false, reducesMotion: false)
        })
        controller.applyAppearance(.defaults(design: .minimal))
        controller.showForAutomatedTests(animatesAppearance: true)
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        let full = LauncherPreviewFixture.standard.results
        let expanded = theme.panelHeight(resultCount: full.count)
        XCTAssertFalse(controller.isAppearMotionInFlight, "Minimal opens without a pop")
        XCTAssertEqual(window.frame.width, LauncherMinimalMetrics.width)

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        XCTAssertTrue(controller.isExpansionAnimationInFlight)
        var previous = window.frame.height
        runMainLoop(whileMoving: controller) {
            if controller.isExpansionAnimationInFlight {
                XCTAssertTrue(controller.isMotionClockRunning, "Minimal uses display-paced easing")
            }
            XCTAssertGreaterThanOrEqual(window.frame.height, previous)
            XCTAssertLessThanOrEqual(window.frame.height, expanded)
            previous = window.frame.height
        }
        XCTAssertEqual(window.frame.height, expanded)

        controller.apply([])
        runMainLoop(whileMoving: controller) {
            XCTAssertGreaterThanOrEqual(window.frame.height, theme.searchHeight, "Minimal never squashes")
        }
        XCTAssertEqual(window.frame.height, theme.searchHeight)
        XCTAssertEqual(controller.windowCornerMaskRadius, LauncherMinimalMetrics.cornerRadius)
    }
}
