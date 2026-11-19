import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// The sanctioned launcher motion: a visible height change commits rows and text instantly
/// while the surface grows or shrinks through one short interruptible animation whose top
/// edge stays fixed. Any nonzero injected duration turns motion on: Minimal eases over that
/// duration and Liquid Glass runs its measured spring.
@MainActor
final class LauncherExpansionAnimationTests: XCTestCase {
    /// The production setting when Reduce Motion is off.
    private let liveMotion = LauncherMotionMetrics.minimalExpansionAnimationDuration

    private func makeController(duration: TimeInterval) -> LauncherPanelController {
        LauncherPanelController(expansionAnimationDuration: { duration })
    }

    private func waitForExpansionToSettle(
        _ controller: LauncherPanelController,
        timeout: TimeInterval = 2
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while controller.isExpansionAnimationInFlight, Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(controller.isExpansionAnimationInFlight,
                      "Expansion animation did not complete within \(timeout)s")
    }

    private func runMotionCallbackLoop() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }

    func testMotionCallbackDeliversOnceAcrossNestedRunLoopAndDispatchExecutor() async {
        var calls = 0
        let callback = LauncherScheduledMotionCallback(after: 0) { calls += 1 }
        runMotionCallbackLoop()
        XCTAssertEqual(calls, 1, "Nested AppKit loops must service the motion callback")
        await Task.yield()
        XCTAssertEqual(calls, 1, "The dispatch delivery must not repeat an already consumed callback")
        withExtendedLifetime(callback) {}
    }

    func testCancelledMotionCallbackDoesNotFireFromEitherDeliverySource() async {
        var calls = 0
        let callback = LauncherScheduledMotionCallback(after: 0) { calls += 1 }
        callback.cancel()
        runMotionCallbackLoop()
        await Task.yield()
        XCTAssertEqual(calls, 0)
        withExtendedLifetime(callback) {}
    }

    func testExpansionCompletesAtExactFinalGeometry() async throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let top = window.frame.maxY
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        XCTAssertEqual(window.frame.height, theme.searchHeight)
        let root = try XCTUnwrap(window.contentView)
        let surface = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        let responder = window.firstResponder

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)

        XCTAssertTrue(controller.isExpansionAnimationInFlight)
        // The in-flight token is the deterministic discriminator that the sanctioned
        // motion branch ran instead of the instant commit; the animated branch clears it
        // only from its completion handler.

        try await waitForExpansionToSettle(controller)

        XCTAssertEqual(window.frame.height,
                       theme.panelHeight(resultCount: LauncherPreviewFixture.standard.results.count),
                       accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5,
                       "Growth must extend downward from the fixed top edge")
        XCTAssertTrue(surface.glass === glass)
        XCTAssertTrue(window.firstResponder === responder)
        XCTAssertEqual(surface.frame, root.bounds)
        XCTAssertEqual(root.frame.size, window.frame.size)
        XCTAssertTrue(root.layer?.animationKeys()?.isEmpty ?? true,
                      "No animations may linger after the motion completes")
        XCTAssertEqual(surface.glass.frame, surface.bounds)
        XCTAssertEqual(surface.glass.cornerRadius, LauncherLiquidGlassMetrics.expandedCornerRadius)
        XCTAssertTrue(surface.isExpanded)
        XCTAssertFalse(surface.glass.isHidden)
        XCTAssertEqual(surface.contentHost.frame, surface.bounds)
    }

    func testNewResultsDuringAnimationConvergeToNewestTarget() async throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let top = window.frame.maxY
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)
        XCTAssertTrue(controller.isExpansionAnimationInFlight)
        // A newer query arrives mid-flight: rows already committed, surface retargets.
        controller.apply(Array(LauncherPreviewFixture.standard.results.prefix(1)))

        try await waitForExpansionToSettle(controller)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: 1), accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5)
        let root = try XCTUnwrap(window.contentView)
        XCTAssertTrue(root.layer?.animationKeys()?.isEmpty ?? true,
                      "Interrupting must not leave truncated animations behind")
    }

    func testReduceMotionCollapsesToTheInstantCommit() async throws {
        _ = NSApplication.shared
        let environment = LauncherAppearanceEnvironment(
            reducesTransparency: false, increasesContrast: false,
            resolvedAppearance: .light, reducesMotion: true, backingScale: 2)
        let controller = LauncherPanelController(environmentProvider: { environment })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let top = window.frame.maxY
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass), environment: environment)

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)

        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height,
                       theme.panelHeight(resultCount: LauncherPreviewFixture.standard.results.count))
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.001)
        let root = try XCTUnwrap(window.contentView)
        XCTAssertTrue(root.layer?.animationKeys()?.isEmpty ?? true)
    }

    func testZeroDurationInjectionKeepsLegacySynchronousBehavior() throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let top = window.frame.maxY
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)

        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height,
                       theme.panelHeight(resultCount: LauncherPreviewFixture.standard.results.count))
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.001)
        let root = try XCTUnwrap(window.contentView)
        XCTAssertTrue(root.layer?.animationKeys()?.isEmpty ?? true)
    }

    func testDismissDuringAnimationClearsStateAndNextShowIsCollapsed() async throws {
        try await assertDismissDuringAnimation(design: .liquidGlass)
    }

    func testMinimalDismissStopsTheResizeClock() async throws {
        try await assertDismissDuringAnimation(design: .minimal)
    }

    private func assertDismissDuringAnimation(design: LauncherDesign) async throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: design))
        controller.showForAutomatedTests()
        let window = controller.visibilityIsolationWindow

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)
        XCTAssertTrue(controller.isExpansionAnimationInFlight)

        controller.dismiss(notify: false)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertFalse(window.isVisible)

        // A stale completion handler must not resurrect or resize a hidden panel.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertFalse(window.isVisible)

        controller.showForAutomatedTests()
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height, LauncherThemeController().descriptor(for: .defaults(design: design)).searchHeight, accuracy: 0.5)
        controller.dismiss(notify: false)
    }

    func testSanctionedMotionIsTheOnlyAnimatedTransaction() throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))

        // The caller's context is explicitly nonanimated. The launcher's own sanctioned
        // motion is the only context in which implicit animation is ever enabled; frame
        // stepping happens outside the caller's group either way.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            controller.setMode(.main, initialQuery: "fixture")
            controller.apply(LauncherPreviewFixture.standard.results)
            XCTAssertFalse(context.allowsImplicitAnimation)
        }

        XCTAssertTrue(controller.isExpansionAnimationInFlight)
        // The window sits at its collapsed frame or the motion's committed target;
        // anything else means the resize diverged from the sanctioned geometry.
        let sanctionedHeights = [theme.searchHeight,
                                 theme.panelHeight(resultCount: LauncherPreviewFixture.standard.results.count)]
        XCTAssertTrue(sanctionedHeights.contains { abs(window.frame.height - $0) <= 1 },
                      "Unexpected mid-resize height \(window.frame.height)")
        window.layoutIfNeeded()
    }

    func testInterruptingAnInFlightShrinkNeverCollapsesThePanel() async throws {
        try await assertInterruptingAnInFlightShrink(design: .liquidGlass)
    }

    func testMinimalRetargetReplacesThePreviousResize() async throws {
        try await assertInterruptingAnInFlightShrink(design: .minimal)
    }

    private func assertInterruptingAnInFlightShrink(design: LauncherDesign) async throws {
        _ = NSApplication.shared
        // This checks interruption during motion, not the production timing contract tested
        // by testMinimalKeepsItsQuickEasedResize. Leave a measurable phase to interrupt.
        let controller = makeController(duration: design == .minimal ? 0.5 : 0.05)
        controller.applyAppearance(.defaults(design: design))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: design))
        let full = LauncherPreviewFixture.standard.results

        // Expand fully first.
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        try await waitForExpansionToSettle(controller)
        let expandedHeight = window.frame.height
        XCTAssertEqual(expandedHeight, theme.panelHeight(resultCount: full.count), accuracy: 0.5)
        window.contentView?.layoutSubtreeIfNeeded()
        func firstRow(in view: NSView) -> ResultRowView? {
            if let row = view as? ResultRowView { return row }
            for subview in view.subviews {
                if let row = firstRow(in: subview) { return row }
            }
            return nil
        }
        let listedRow = window.contentView.flatMap(firstRow(in:))
        let rowFrameBefore = listedRow?.convert(listedRow?.bounds ?? .zero, to: nil)

        // Clearing the query starts a shrink motion. The rows must stay mounted while the
        // bottom edge rises — hiding the viewport up front produced the "empty glass"
        // collapse flash. The divider and the row's position stay until that clip finishes.
        controller.setMode(.main, initialQuery: "")
        controller.apply([])
        XCTAssertTrue(controller.isExpansionAnimationInFlight)
        window.contentView?.layoutSubtreeIfNeeded()
        let listedRowAfter = window.contentView.flatMap(firstRow(in:))
        let rowFrameAfter = listedRowAfter?.convert(listedRowAfter?.bounds ?? .zero, to: nil)
        XCTAssertEqual(rowFrameAfter?.minY ?? -1, rowFrameBefore?.minY ?? -2, accuracy: 0.5,
                       "Clearing the query must not lift the list before the window shrinks")
        let shrinkDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while window.frame.height >= expandedHeight,
              controller.isExpansionAnimationInFlight,
              ContinuousClock.now < shrinkDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(controller.isExpansionAnimationInFlight, "Retarget a running shrink, not a settled panel")
        XCTAssertLessThan(window.frame.height, expandedHeight, "Observe a real shrink frame before interrupting it")
        XCTAssertTrue(controller.isResultViewportVisible,
                      "Rows must ride the shrinking clip, not vanish before it")

        // New results arrive mid-shrink: the motion retargets and must land on the full
        // panel, never on the abandoned collapsed target.
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        try await waitForExpansionToSettle(controller)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: full.count),
                       accuracy: 0.5)
        XCTAssertTrue(controller.isResultViewportVisible)
    }

    /// Runs the main loop for `duration` in short turns and returns the longest single turn.
    /// A keystroke queued behind a turn waits at least that long to be handled.
    private func longestMainLoopTurn(
        over duration: TimeInterval,
        sampling window: NSWindow,
        heights: inout Set<CGFloat>
    ) -> TimeInterval {
        var longest: TimeInterval = 0
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            let start = Date()
            RunLoop.current.run(until: start.addingTimeInterval(0.001))
            longest = max(longest, Date().timeIntervalSince(start))
            heights.insert(window.frame.height)
        }
        return longest
    }

    func testMinimalKeepsItsQuickEasedResize() async throws {
        XCTAssertEqual(LauncherMotionMetrics.minimalExpansionAnimationDuration, 0.08, accuracy: 0.0001)
        XCTAssertEqual(LauncherMotionMetrics.minimalExpansionAnimationCurve, .easeOut)
        XCTAssertEqual(LauncherMotionMetrics.shrinkDelay(for: .minimal), 0.05, accuracy: 0.0001)
        XCTAssertEqual(LauncherMotionMetrics.shrinkDelay(for: .liquidGlass), 0.05, accuracy: 0.0001)

        _ = NSApplication.shared
        let controller = LauncherPanelController(environmentProvider: {
            LauncherAppearanceEnvironment(
                reducesTransparency: false,
                increasesContrast: false,
                reducesMotion: false
            )
        })
        controller.applyAppearance(.defaults(design: .minimal))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        let full = LauncherPreviewFixture.standard.results
        let expanded = theme.panelHeight(resultCount: full.count)

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        XCTAssertTrue(controller.isExpansionAnimationInFlight,
                      "A visible Minimal search still resizes instead of snapping the window")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(controller.isExpansionAnimationInFlight,
                       "Minimal's 80 ms growth should have finished inside 150 ms")
        XCTAssertEqual(window.frame.height, expanded, accuracy: 0.5)

        controller.apply(Array(full.prefix(1)))
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertLessThan(window.frame.height, expanded - 1,
                          "Minimal must already be shrinking 80 ms after a shorter result list")
    }

    func testDelayedMinimalFlushUsesTheRequestedShrinkTimeline() {
        _ = NSApplication.shared
        var now: CFTimeInterval = 100
        var duration: TimeInterval = 0
        let controller = LauncherPanelController(environmentProvider: {
            LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false,
                                          reducesMotion: false)
        }, expansionAnimationDuration: { duration }, motionTime: { now })
        let preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        controller.applyAppearance(preferences)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let full = LauncherPreviewFixture.standard.results
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        let expanded = window.frame.height

        duration = LauncherMotionMetrics.minimalExpansionAnimationDuration
        controller.applyAppearance(preferences, force: true)
        controller.apply(Array(full.prefix(1)))
        XCTAssertEqual(window.frame.height, expanded, "The shrink still waits for a typing burst")
        // Deliver the 50 ms delayed callback at 80 ms without sleeping or depending on
        // run-loop load. The first delivered frame must already cover 30 ms of motion.
        now += 0.08
        controller.flushPendingExpansion()
        XCTAssertLessThan(window.frame.height, expanded - 1,
                          "A late shrink callback must catch up instead of starting its clock again")
        XCTAssertTrue(controller.isExpansionAnimationInFlight)
    }

    func testDelayedMinimalFrameKeepsItsOriginalEasingAndDeadline() {
        var now: CFTimeInterval = 100.08
        var values: [CGFloat] = []
        var completions = 0
        let animation = LauncherPanelResizeAnimation(duration: 0.08, curve: .easeOut,
            startTime: 100.05, step: { values.append($0) }, completion: { completions += 1 })
        animation.advance(to: now)
        let reference = NSAnimation(duration: 0.08, animationCurve: .easeOut)
        reference.currentProgress = 0.375
        XCTAssertEqual(values.last ?? -1, CGFloat(reference.currentValue), accuracy: 0.001,
                       "The first late callback samples the original ease-out curve")
        XCTAssertEqual(completions, 0)

        now = 100.14
        animation.advance(to: now)
        XCTAssertEqual(values.last, 1, "A stale callback past the endpoint commits the exact target")
        XCTAssertEqual(completions, 1)
        animation.advance(to: now + 0.01)
        XCTAssertEqual(completions, 1, "A later display callback must not complete the motion twice")
    }

    func testMinimalDisplayFramesFollowTheNativeCurveWithoutOvershoot() {
        var values: [CGFloat] = []
        var completions = 0
        let duration = LauncherMotionMetrics.minimalExpansionAnimationDuration
        let animation = LauncherPanelResizeAnimation(duration: duration, curve: .easeOut,
            startTime: 100, step: { values.append($0) }, completion: { completions += 1 })
        let reference = NSAnimation(duration: duration, animationCurve: .easeOut)
        for frame in 1...10 {
            let elapsed = Double(frame) / 120
            animation.advance(to: 100 + elapsed)
            reference.currentProgress = NSAnimation.Progress(min(1, elapsed / duration))
            XCTAssertEqual(values.last ?? -1, CGFloat(reference.currentValue), accuracy: 0.0001)
        }
        XCTAssertEqual(values.count, 10)
        XCTAssertEqual(values, values.sorted(), "Minimal never reverses during growth")
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(completions, 1)
        animation.advance(to: 101)
        XCTAssertEqual(values.count, 10, "A settled transition performs no more geometry work")
        XCTAssertEqual(completions, 1)
    }

    func testMinimalSameHeightRefreshKeepsTheOriginalDeadline() {
        _ = NSApplication.shared
        final class Clock { var now: CFTimeInterval = 100 }
        let clock = Clock()
        let controller = LauncherPanelController(
            expansionAnimationDuration: { 0.08 }, motionTime: { clock.now })
        controller.applyAppearance(.defaults(design: .minimal))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let full = LauncherPreviewFixture.standard.results
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        let top = window.frame.maxY
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        XCTAssertGreaterThan(window.frame.height, theme.searchHeight,
                             "The first growth frame is prepared immediately")
        for _ in 0..<3 {
            clock.now += 0.02
            controller.stepMotion(at: clock.now)
            controller.apply(full, preservingSelection: true)
        }
        clock.now = 100.081
        controller.stepMotion(at: clock.now)
        XCTAssertFalse(controller.isExpansionAnimationInFlight,
                       "Refreshes must not extend Minimal's original 80 ms deadline")
        XCTAssertFalse(controller.isMotionClockRunning)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: full.count))
        XCTAssertEqual(window.frame.maxY, top)
    }

    func testDelayedLiquidFlushAndRetargetCommitTheElapsedSpringPosition() {
        _ = NSApplication.shared
        var now: CFTimeInterval = 100
        let controller = LauncherPanelController(environmentProvider: {
            LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: false,
                                          reducesMotion: false)
        }, motionTime: { now })
        let preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        controller.applyAppearance(preferences)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: preferences)
        let full = LauncherPreviewFixture.standard.results
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(Array(full.prefix(2)))
        XCTAssertEqual(window.frame.height, theme.searchHeight,
                       "Rows must not resize the bar ahead of the first motion callback")
        var expected = LauncherSpringMotion(spring: LauncherMotionMetrics.liquidGlassHeightSpring,
            from: Double(theme.searchHeight), to: Double(theme.panelHeight(resultCount: 2)), at: now)
        now += 0.06
        controller.flushPendingExpansion()
        XCTAssertEqual(window.frame.height, CGFloat(expected.value(at: now)).rounded(),
                       "The delayed first frame uses elapsed time from the original result delivery")
        let midHeight = window.frame.height
        XCTAssertGreaterThan(midHeight, theme.searchHeight)

        now += 0.03
        controller.apply(full)
        XCTAssertEqual(window.frame.height, midHeight, "Retargeting remains deferred until its motion callback")
        controller.flushPendingExpansion()
        XCTAssertEqual(window.frame.height, CGFloat(expected.value(at: now)).rounded(),
                       "Commit the old spring's current position before retargeting from it")
        expected.retarget(to: Double(theme.panelHeight(resultCount: full.count)), at: now)
        now += 1.0 / 60
        controller.stepMotion(at: now)
        XCTAssertEqual(window.frame.height, CGFloat(expected.value(at: now)).rounded(),
                       "The next frame continues from the same position and velocity")
    }

    func testMinimalWarmupPaysTheFirstTableDisplayWithoutOpeningTheBar() {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: .minimal))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let compactHeight = window.frame.height
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(controller.hasWarmedExpansionDisplay)
        XCTAssertEqual(window.frame.height, compactHeight, accuracy: 0.5)
        XCTAssertFalse(controller.isResultViewportVisible)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertTrue(controller.listedResultIDs.isEmpty)
    }

    func testAbandonedMinimalWarmupRetriesOnTheNextPresentation() {
        _ = NSApplication.shared
        let controller = makeController(duration: 0)
        controller.applyAppearance(.defaults(design: .minimal))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        // A fast first query can arrive before the deferred warmup. It must not disturb
        // the user's results, and skipping that attempt must not consume warmup forever.
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)
        let resultIDs = controller.listedResultIDs
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(controller.hasWarmedExpansionDisplay)
        XCTAssertEqual(controller.listedResultIDs, resultIDs)

        controller.dismiss(notify: false)
        controller.showForAutomatedTests()
        let compactHeight = controller.visibilityIsolationWindow.frame.height
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(controller.hasWarmedExpansionDisplay,
                      "A skipped warmup must retry when the next presentation is empty")
        XCTAssertEqual(controller.visibilityIsolationWindow.frame.height, compactHeight)
        XCTAssertTrue(controller.listedResultIDs.isEmpty)
        XCTAssertFalse(controller.isResultViewportVisible)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
    }

    func testHeightMotionStepsBetweenEventsInsteadOfHoldingTheMainLoop() throws {
        try assertHeightMotionStepsBetweenEvents(design: .liquidGlass)
    }

    func testMinimalHeightMotionStepsBetweenEventsInsteadOfHoldingTheMainLoop() throws {
        try assertHeightMotionStepsBetweenEvents(design: .minimal)
    }

    private func assertHeightMotionStepsBetweenEvents(design: LauncherDesign) throws {
        _ = NSApplication.shared
        let controller = makeController(duration: liveMotion)
        controller.applyAppearance(.defaults(design: design))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: design))
        let full = LauncherPreviewFixture.standard.results
        var heights = Set<CGFloat>()

        // The first expansion of a new panel also pays AppKit's one-time table display.
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        _ = longestMainLoopTurn(over: 0.6, sampling: window, heights: &heights)
        controller.setMode(.main, initialQuery: "")
        controller.apply([])
        _ = longestMainLoopTurn(over: 0.7, sampling: window, heights: &heights)
        heights.removeAll()

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        let growTurn = longestMainLoopTurn(over: 0.6, sampling: window, heights: &heights)
        controller.setMode(.main, initialQuery: "")
        controller.apply([])
        let shrinkTurn = longestMainLoopTurn(over: 0.7, sampling: window, heights: &heights)

        // AppKit's blocking `setFrame(_:display:animate: true)` held this loop for ~350 ms.
        XCTAssertLessThan(growTurn, 0.1, "Growing the panel must not hold queued keystrokes")
        XCTAssertLessThan(shrinkTurn, 0.1, "Shrinking the panel must not hold queued keystrokes")
        let intermediate = heights.filter {
            $0 > theme.searchHeight + 1 && $0 < theme.panelHeight(resultCount: full.count) - 1
        }
        XCTAssertGreaterThan(intermediate.count, 2, "The height must step through the motion")
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height, theme.searchHeight, accuracy: 0.5)
    }

    func testEveryMotionStepKeepsTheContentFlushWithTheFixedTopEdge() throws {
        _ = NSApplication.shared
        let controller = makeController(duration: liveMotion)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let top = window.frame.maxY
        var steps = 0

        func sampleMotion(over duration: TimeInterval) {
            let deadline = Date().addingTimeInterval(duration)
            while Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.001))
                steps += 1
                XCTAssertEqual(window.frame.maxY, top, "The top edge must not move during the motion")
                XCTAssertEqual(root.frame.size, window.frame.size,
                               "Content shorter than its window sits below the window's top edge")
            }
        }

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(LauncherPreviewFixture.standard.results)
        sampleMotion(over: 0.6)
        controller.setMode(.main, initialQuery: "")
        controller.apply([])
        sampleMotion(over: 0.7)
        XCTAssertGreaterThan(steps, 0)
    }

    func testShrinkWaitsBrieflyAndANewerGrowKeepsThePanelOpen() async throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let full = LauncherPreviewFixture.standard.results
        let expandedHeight = theme.panelHeight(resultCount: full.count)

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        try await waitForExpansionToSettle(controller)

        // A keystroke briefly narrows the results, and the next one restores them.
        controller.apply(Array(full.prefix(1)))
        XCTAssertEqual(controller.listedResultIDs.count, 1)
        XCTAssertEqual(controller.mountedResultRowCount, full.count,
                       "Surplus rows stay mounted so the window clips them instead of opening an empty band")
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(window.frame.height, expandedHeight, accuracy: 0.5,
                       "A shrink must wait before moving the panel")
        controller.apply(full)
        try await waitForExpansionToSettle(controller)
        XCTAssertEqual(window.frame.height, expandedHeight, accuracy: 0.5)

        // A narrowed result set that stays narrowed still shrinks the panel.
        controller.apply(Array(full.prefix(1)))
        try await waitForExpansionToSettle(controller)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: 1), accuracy: 0.5)
        XCTAssertEqual(controller.mountedResultRowCount, 1,
                       "The surplus rows leave once the window has finished clipping them")
        XCTAssertEqual(controller.selectedResultID, full[0].entry.id,
                       "Narrowing the list must not drop the accent selection")
    }

    func testOrdinarySearchFitsShorterResultsWithoutLeavingEmptyGlass() {
        _ = NSApplication.shared
        final class Clock { var now: CFTimeInterval = 100 }
        let clock = Clock()
        let controller = LauncherPanelController(
            expansionAnimationDuration: { 0.08 }, motionTime: { clock.now }
        )
        let preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        controller.applyAppearance(preferences)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let theme = LauncherThemeController().descriptor(for: preferences)
        let full = LauncherPreviewFixture.standard.results
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full, resizePolicy: .ordinarySearch)
        controller.flushPendingExpansion()
        clock.now += 0.6
        controller.stepMotion(at: clock.now)
        let top = window.frame.maxY

        XCTAssertFalse(controller.mainResultsWouldShrink(full))
        XCTAssertTrue(controller.mainResultsWouldShrink(Array(full.prefix(1))))
        controller.apply(Array(full.prefix(1)), resizePolicy: .ordinarySearch)
        XCTAssertEqual(controller.mountedResultRowCount, 1)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: 1), accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5)
    }

    func testFullCollapseClipsRowsOnlyAtTheWindowEdgeAndFadesTheDivider() throws {
        _ = NSApplication.shared
        let controller = makeController(duration: liveMotion)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let full = LauncherPreviewFixture.standard.results
        let viewportTop = theme.searchHeight + theme.resultTopInset
        let expandedViewportHeight = theme.resultsViewportHeight(resultCount: full.count)

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        root.layoutSubtreeIfNeeded()
        let viewport = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)
        let divider = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherHeaderSeparatorView }.first)
        XCTAssertEqual(viewport.frame.height, expandedViewportHeight, accuracy: 0.5)

        controller.setMode(.main, initialQuery: "")
        controller.apply([])
        var samples = 0
        var previousAlpha: CGFloat = 1
        let deadline = Date().addingTimeInterval(0.7)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            guard controller.isExpansionAnimationInFlight else { continue }
            samples += 1
            let height = window.frame.height
            let viewportInWindow = viewport.convert(viewport.bounds, to: nil)
            XCTAssertEqual(viewport.frame.height, expandedViewportHeight, accuracy: 0.5,
                           "At height \(height), the viewport must not cut the rows along a second edge")
            XCTAssertEqual(height - viewportInWindow.maxY, viewportTop, accuracy: 0.5,
                           "The rows must stay put while the window edge rises over them")
            XCTAssertFalse(divider.isHidden)
            XCTAssertLessThanOrEqual(divider.alphaValue, previousAlpha + 0.001,
                                     "The divider only fades out during a collapse")
            if height >= viewportTop {
                XCTAssertEqual(divider.alphaValue, 1, accuracy: 0.001)
            }
            if height <= theme.searchHeight {
                XCTAssertEqual(divider.alphaValue, 0, accuracy: 0.001,
                               "The divider must be gone before it reaches the bottom rim")
            }
            previousAlpha = divider.alphaValue
        }
        XCTAssertGreaterThan(samples, 2)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height, theme.searchHeight, accuracy: 0.5)
        XCTAssertTrue(divider.isHidden)
        XCTAssertFalse(controller.isResultViewportVisible)

        // The viewport is pinned above the bottom inset again once the collapse ends.
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(Array(full.prefix(1)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: 1), accuracy: 0.5)
        XCTAssertEqual(viewport.frame.height, theme.resultsViewportHeight(resultCount: 1), accuracy: 0.5)
        XCTAssertEqual(divider.alphaValue, 1, "A settled expansion shows the divider at full ink")
    }

    func testGrowthStartsFromTheCompactBarAndRevealsRowsOnlyAtTheWindowEdge() throws {
        _ = NSApplication.shared
        let controller = makeController(duration: liveMotion)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let full = LauncherPreviewFixture.standard.results
        let viewportTop = theme.searchHeight + theme.resultTopInset
        let viewportHeight = theme.resultsViewportHeight(resultCount: full.count)
        let divider = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherHeaderSeparatorView }.first)
        let viewport = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)

        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(full)
        // AppKit's window display pass resized the compact bar to the viewport insets' minimum
        // before the motion began, so the divider appeared on an empty strip.
        window.displayIfNeeded()
        XCTAssertEqual(window.frame.height, theme.searchHeight, accuracy: 0.5,
                       "Committing rows must not resize the window ahead of the motion")

        var samples = 0
        var previousHeight = window.frame.height
        var previousAlpha: CGFloat = 0
        var reachedRows = false
        let expandedHeight = theme.panelHeight(resultCount: full.count)
        let overshoot = (expandedHeight - theme.searchHeight)
            * LauncherMotionMetrics.liquidGlassHeightSpring.peakOvershoot
        let deadline = Date().addingTimeInterval(0.6)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            guard controller.isExpansionAnimationInFlight else { continue }
            samples += 1
            let height = window.frame.height
            if !reachedRows {
                XCTAssertGreaterThanOrEqual(height, previousHeight, "Growth only moves downward")
            } else {
                XCTAssertGreaterThanOrEqual(height, expandedHeight - 1,
                                            "Past its rows the spring settles back, never retreats")
            }
            XCTAssertLessThanOrEqual(height, expandedHeight + overshoot + 1)
            reachedRows = reachedRows || height >= expandedHeight
            XCTAssertEqual(viewport.frame.height, viewportHeight, accuracy: 0.5,
                           "At height \(height), the viewport must not reveal rows along a second edge")
            let viewportInWindow = viewport.convert(viewport.bounds, to: nil)
            XCTAssertEqual(height - viewportInWindow.maxY, viewportTop, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(divider.alphaValue, previousAlpha - 0.001,
                                        "The divider only fades in during a growth")
            if height <= theme.searchHeight {
                XCTAssertEqual(divider.alphaValue, 0, accuracy: 0.001)
            }
            previousHeight = height
            previousAlpha = divider.alphaValue
        }
        XCTAssertGreaterThan(samples, 2)
        XCTAssertEqual(window.frame.height, theme.panelHeight(resultCount: full.count), accuracy: 0.5)
        XCTAssertEqual(viewport.frame.height, viewportHeight, accuracy: 0.5)
        XCTAssertEqual(divider.alphaValue, 1)
    }

    func testNativeRowIconsSurviveTheHeightMotion() async throws {
        _ = NSApplication.shared
        let controller = makeController(duration: 0.05)
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let finder = "/System/Library/CoreServices/Finder.app"
        let results = (0..<5).map { index in
            RankedResult(
                entry: SearchEntry(
                    id: "application:\(finder)#\(index)",
                    kind: .application,
                    title: "Finder \(index)",
                    iconKey: finder,
                    target: .application(path: finder, bundleIdentifier: "com.apple.finder")
                ),
                score: 100 - index
            )
        }

        controller.setMode(.main, initialQuery: "fi")
        controller.apply(results)
        try await waitForExpansionToSettle(controller)
        controller.apply(Array(results.prefix(2)))
        try await waitForExpansionToSettle(controller)

        let rows = resultRows(in: try XCTUnwrap(window.contentView))
        XCTAssertEqual(rows.count, 2)
        for row in rows {
            let icon = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
            let image = try XCTUnwrap(icon.image, "A native row must keep its artwork after motion")
            XCTAssertGreaterThan(image.size.width, 0)
            XCTAssertFalse(image.isTemplate)
            XCTAssertTrue(icon.wantsLayer, "Native artwork must stay on its own layer over the glass")
            XCTAssertFalse(icon.allowsVibrancy)
        }
    }

    private func resultRows(in view: NSView) -> [ResultRowView] {
        view.subviews.flatMap { subview -> [ResultRowView] in
            if let row = subview as? ResultRowView, !row.isHidden, row.superview != nil {
                return [row]
            }
            return resultRows(in: subview)
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}
