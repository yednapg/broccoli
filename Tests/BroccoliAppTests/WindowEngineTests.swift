import ApplicationServices
import XCTest
@testable import BroccoliApp

/// Every layout against windows that behave like real AppKit windows.
@MainActor
final class WindowEngineTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 30, width: 1_680, height: 1_020)
    private let layouts: [WindowAction] = [
        .leftHalf, .rightHalf, .topHalf, .bottomHalf, .maximize, .minimized, .center,
        .firstThird, .lastThird, .topLeftQuarter, .bottomRightQuarter,
    ]

    private func starts(size: CGSize) -> [CGRect] {
        [
            CGRect(origin: CGPoint(x: 500, y: 250), size: size),
            CGRect(origin: CGPoint(x: screen.maxX - size.width - 20, y: screen.maxY - size.height - 20), size: size),
            CGRect(origin: CGPoint(x: screen.maxX - size.width, y: 300), size: size),
        ]
    }

    private func perform(_ action: WindowAction, on window: SimulatedWindow, with operation: WindowAccessibilityOperation) throws {
        try operation.perform(action, targetPID: window.processIdentifier, screens: [screen], checkCancellation: {})
    }

    /// The Finder report: an ordinary window near the bottom-right corner reached only Left and
    /// Right Half. Every layout must reach its frame from every starting point, every time.
    func testOrdinaryWindowReachesEveryLayoutFromAnywhere() throws {
        for start in starts(size: CGSize(width: 600, height: 400)) + [screen] {
            let window = SimulatedWindow(frame: start, screen: screen)
            let operation = window.makeOperation()
            for action in layouts {
                let expected = WindowGeometry.frame(for: action, window: window.frame, screen: screen)
                let writesBefore = window.writes.count
                try perform(action, on: window, with: operation)
                XCTAssertEqual(window.frame, expected, "\(action) from \(start)")
                XCTAssertLessThanOrEqual(window.writes.count - writesBefore, 3, "\(action) from \(start)")
            }
            XCTAssertEqual(window.waits, 0)
        }
    }

    func testAlternatingMaximizeShortcutsUsesDirectPlacementWithoutWaitingForNativeFill() throws {
        let start = CGRect(x: 500, y: 250, width: 600, height: 400)
        let almostMaximized = WindowGeometry.frame(for: .minimized, window: start, screen: screen)
        let window = SimulatedWindow(frame: start, screen: screen)
        let base = window.makeOperation()
        let operation = WindowAccessibilityOperation(
            attributeReader: { element, attribute in
                if attribute as String == kAXFrontmostAttribute {
                    return AccessibilityAttributeRead(error: .success, value: kCFBooleanTrue)
                }
                XCTAssertNotEqual(attribute as String, kAXMenuBarAttribute)
                return base.attributeReader(element, attribute)
            },
            attributeWriter: base.attributeWriter,
            messagingTimeoutSetter: { _, _ in .success },
            retryWaiter: { _ in XCTFail("Direct placement should not need retries") },
            frameSettlementWaiter: { _ in XCTFail("Direct placement should not wait for the macOS menu") }
        )

        for _ in 0..<4 {
            let writesBefore = window.writes.count
            try perform(.maximize, on: window, with: operation)
            XCTAssertEqual(window.frame, screen)
            try perform(.maximize, on: window, with: operation)
            XCTAssertEqual(window.writes.count, writesBefore + 2)

            try perform(.minimized, on: window, with: operation)
            XCTAssertEqual(window.frame, almostMaximized)
            try perform(.minimized, on: window, with: operation)
            XCTAssertEqual(window.writes.count, writesBefore + 4)
        }

        try perform(.restore, on: window, with: operation)
        XCTAssertEqual(window.frame, start)
    }

    func testAlmostMaximizeShrinksAllFourEdgesAndKeepsTheWindowCentered() throws {
        let window = SimulatedWindow(frame: screen, screen: screen)
        let base = window.makeOperation()
        let target = WindowGeometry.frame(for: .minimized, window: screen, screen: screen)
        let startTime = 1.0
        var time = startTime
        var frameTimes: [TimeInterval] = []
        var frames = [screen]
        let operation = WindowAccessibilityOperation(
            attributeReader: base.attributeReader,
            attributeWriter: base.attributeWriter,
            messagingTimeoutSetter: { _, _ in .success },
            retryWaiter: { _ in XCTFail("The simulated app accepts every write") },
            animationWaiter: { wait in
                frameTimes.append(time - startTime)
                frames.append(window.frame)
                time += wait
            },
            uptimeProvider: { time }
        )
        func shrink(animated: Bool) throws {
            try operation.perform(
                .action(.minimized), targetPID: window.processIdentifier, screens: [screen],
                options: .standard, pointerScreenIndex: nil, animateMaximizeTransitions: animated,
                checkCancellation: {}
            )
        }

        try shrink(animated: true)
        XCTAssertGreaterThanOrEqual(frames.count, 8)
        XCTAssertLessThanOrEqual(frames.count, 11)
        XCTAssertEqual(frameTimes.first ?? .infinity, 0, accuracy: 0.001)
        XCTAssertEqual(time - startTime, 0.15, accuracy: 0.02)
        for (previous, next) in zip(frameTimes, frameTimes.dropFirst()) {
            XCTAssertEqual(next - previous, 1.0 / 60, accuracy: 0.001)
        }
        XCTAssertEqual(window.frame, target)
        frames.append(window.frame)
        for (previous, next) in zip(frames, frames.dropFirst()) {
            XCTAssertTrue(previous.insetBy(dx: -0.5, dy: -0.5).contains(next))
            XCTAssertEqual(next.midX, screen.midX, accuracy: 0.5)
            XCTAssertEqual(next.midY, screen.midY, accuracy: 0.5)
        }
        XCTAssertGreaterThan(frames[1].minX, screen.minX)
        XCTAssertGreaterThan(frames[1].minY, screen.minY)
        XCTAssertLessThan(frames[1].maxX, screen.maxX)
        XCTAssertLessThan(frames[1].maxY, screen.maxY)
        let edgeSteps = zip(frames, frames.dropFirst()).map { previous, next in
            next.minX - previous.minX
        }
        // After the first frame, motion should ease out without a late jump.
        let easingSteps = edgeSteps.dropFirst()
        for (previous, next) in zip(easingSteps, easingSteps.dropFirst()) {
            XCTAssertLessThanOrEqual(next, previous + 0.5)
        }
        XCTAssertLessThan(edgeSteps.last ?? .infinity, (target.minX - screen.minX) * 0.06)

        let completedFrames = frames
        let writeCount = window.writes.count
        window.frame = screen
        try shrink(animated: false)
        XCTAssertEqual(window.frame, target)
        XCTAssertEqual(frames, completedFrames)
        XCTAssertEqual(Array(window.writes.dropFirst(writeCount)), ["size", "position"])
    }

    func testMaximizeFromAlmostMaximizedGrowsFromTheCenter() throws {
        var options = WindowLayoutOptions.standard
        options.almostMaximizeFraction = 0.8
        options.screenEdgeGap = 8
        let start = WindowGeometry.frame(for: .minimized, window: .zero, screen: screen, options: options)
        let full = WindowGeometry.frame(for: .maximize, window: start, screen: screen, options: options)
        let window = SimulatedWindow(frame: start, screen: screen)
        let base = window.makeOperation()
        var time = 1.0
        var completedFrames = [start]
        var positionWrites: [CGRect] = []
        let operation = WindowAccessibilityOperation(
            attributeReader: base.attributeReader,
            attributeWriter: { element, attribute, value in
                let result = base.attributeWriter(element, attribute, value)
                if attribute as String == kAXPositionAttribute { positionWrites.append(window.frame) }
                return result
            },
            messagingTimeoutSetter: { _, _ in .success },
            retryWaiter: { _ in XCTFail("The simulated app accepts every write") },
            animationWaiter: { wait in
                completedFrames.append(window.frame)
                time += wait
            },
            uptimeProvider: { time }
        )

        func maximize(animated: Bool) throws {
            try operation.perform(
                .action(.maximize), targetPID: window.processIdentifier, screens: [screen],
                options: options, pointerScreenIndex: nil, animateMaximizeTransitions: animated,
                checkCancellation: {}
            )
        }

        try maximize(animated: true)
        XCTAssertEqual(window.frame, full)
        XCTAssertGreaterThanOrEqual(completedFrames.count, 8)
        XCTAssertEqual(time - 1, 0.15, accuracy: 0.02)
        XCTAssertNotEqual(positionWrites.first?.origin, full.origin)
        for (previous, next) in zip(completedFrames, completedFrames.dropFirst() + [full]) {
            XCTAssertTrue(next.insetBy(dx: -0.5, dy: -0.5).contains(previous))
            XCTAssertEqual(next.midX, full.midX, accuracy: 0.5)
            XCTAssertEqual(next.midY, full.midY, accuracy: 0.5)
        }

        let frameCount = completedFrames.count
        window.frame = start
        try maximize(animated: false)
        XCTAssertEqual(window.frame, full)
        XCTAssertEqual(completedFrames.count, frameCount)
    }

    func testMaximizeInterruptsAlmostMaximizeWithoutFinishingTheOldResize() throws {
        let start = CGRect(x: 500, y: 250, width: 600, height: 400)
        let window = SimulatedWindow(frame: start, screen: screen)
        let base = window.makeOperation()
        var time = 1.0
        let requests = WindowActionRequestState()
        var nextRequest: UInt64?
        var interruptedFrame: CGRect?
        var writesAtInterruption: [String] = []
        let operation = WindowAccessibilityOperation(
            attributeReader: base.attributeReader,
            attributeWriter: base.attributeWriter,
            messagingTimeoutSetter: { _, _ in .success },
            animationWaiter: { wait in
                time += wait
                interruptedFrame = window.frame
                writesAtInterruption = window.writes
                nextRequest = requests.begin(supersedingEarlierRequests: true)
            },
            uptimeProvider: { time }
        )

        try perform(.maximize, on: window, with: operation)
        let shrinkRequest = requests.begin(supersedingEarlierRequests: true)
        XCTAssertThrowsError(try operation.perform(
            .action(.minimized), targetPID: window.processIdentifier, screens: [screen],
            options: .standard, pointerScreenIndex: nil, animateMaximizeTransitions: true,
            checkCancellation: { try requests.check(shrinkRequest) }
        )) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNotEqual(window.frame, screen)
        XCTAssertEqual(window.frame, try XCTUnwrap(interruptedFrame))
        XCTAssertEqual(window.writes, writesAtInterruption)

        let maximizeRequest = try XCTUnwrap(nextRequest)
        try operation.perform(.maximize, targetPID: window.processIdentifier, screens: [screen]) {
            try requests.check(maximizeRequest)
        }
        XCTAssertEqual(window.frame, screen)
        try perform(.restore, on: window, with: operation)
        XCTAssertEqual(window.frame, start)
    }

    func testAlmostMaximizeFinishesWhenAnAnimationReadTimesOut() throws {
        let window = SimulatedWindow(frame: screen, screen: screen)
        let base = window.makeOperation()
        var animationTimeout: Float = 0
        var animationReads = 0
        var animationWrites = 0
        let operation = WindowAccessibilityOperation(
            attributeReader: { element, attribute in
                XCTAssertEqual(animationTimeout, 0, "A timed-out frame must not fall back to individual reads")
                return base.attributeReader(element, attribute)
            },
            frameReader: { _ in
                guard animationTimeout > 0 else { return (.attributeUnsupported, []) }
                animationReads += 1
                return (.cannotComplete, [])
            },
            attributeWriter: { element, attribute, value in
                if animationTimeout > 0 { animationWrites += 1 }
                return base.attributeWriter(element, attribute, value)
            },
            messagingTimeoutSetter: { element, timeout in
                if CFEqual(element, window.element), timeout < 0.1 { animationTimeout = timeout }
                return .success
            },
            retryWaiter: { _ in XCTFail("Animation reads must not retry") },
            animationWaiter: { _ in XCTFail("The first animation frame timed out") },
            uptimeProvider: { 1 }
        )
        try operation.perform(
            .action(.minimized), targetPID: window.processIdentifier, screens: [screen],
            options: .standard, pointerScreenIndex: nil, animateMaximizeTransitions: true, checkCancellation: {}
        )
        XCTAssertEqual(animationReads, 1)
        XCTAssertEqual(animationWrites, 2)
        XCTAssertEqual(animationTimeout, 0)
        XCTAssertEqual(window.frame, WindowGeometry.frame(for: .minimized, window: screen, screen: screen))
    }

    func testAlmostMaximizeKeepsMoreCenteredFramesWithBatchedReads() throws {
        func run(batched: Bool) throws -> [CGRect] {
            let window = SimulatedWindow(frame: screen, screen: screen)
            let base = window.makeOperation()
            let position = kAXPositionAttribute as CFString
            let size = kAXSizeAttribute as CFString
            var time = 1.0
            var animationActive = false
            var frames: [CGRect] = []
            let readFrame: WindowAccessibilityOperation.FrameReader = { element in
                if animationActive { time += 0.010 }
                let values = [position, size].compactMap { base.attributeReader(element, $0).value }
                return (.success, values)
            }
            let operation = WindowAccessibilityOperation(
                attributeReader: { element, attribute in
                    if animationActive, CFEqual(attribute, position) || CFEqual(attribute, size) {
                        time += 0.010
                    }
                    return base.attributeReader(element, attribute)
                },
                frameReader: batched ? readFrame : nil,
                attributeWriter: { element, attribute, value in
                    let error = base.attributeWriter(element, attribute, value)
                    if animationActive {
                        time += 0.002
                        if CFEqual(attribute, position) { frames.append(window.frame) }
                    }
                    return error
                },
                messagingTimeoutSetter: { element, timeout in
                    if CFEqual(element, window.element) { animationActive = timeout > 0 }
                    return .success
                },
                animationWaiter: { time += $0 },
                uptimeProvider: { time }
            )
            try operation.perform(
                .action(.minimized), targetPID: window.processIdentifier, screens: [screen],
                options: .standard, pointerScreenIndex: nil, animateMaximizeTransitions: true,
                checkCancellation: {}
            )
            XCTAssertEqual(window.frame, WindowGeometry.frame(for: .minimized, window: screen, screen: screen))
            return frames
        }

        let separate = try run(batched: false)
        let batched = try run(batched: true)
        XCTAssertGreaterThan(batched.count, separate.count)
        for frame in batched {
            XCTAssertEqual(frame.midX, screen.midX, accuracy: 0.5)
            XCTAssertEqual(frame.midY, screen.midY, accuracy: 0.5)
        }
    }

    /// A nonresizable window keeps its size, centered in the requested area and on screen.
    func testFixedSizeWindowKeepsItsSizeCenteredInEveryLayout() throws {
        let size = CGSize(width: 740, height: 826)
        for start in starts(size: size) {
            let window = SimulatedWindow(
                frame: start,
                screen: screen,
                minimumSize: size,
                maximumSize: size
            )
            let operation = window.makeOperation()
            for action in layouts {
                let layout = WindowGeometry.frame(for: action, window: window.frame, screen: screen)
                let expected = action == .center
                    ? layout
                    : WindowScreenGeometry.frame(centering: size, in: layout, screen: screen)
                try perform(action, on: window, with: operation)
                XCTAssertEqual(window.frame, expected, "\(action) from \(start)")
            }
        }
    }

    /// Terminal rounds its size to a character cell and keeps that size against the edges the
    /// layout touches.
    func testGridSnappingWindowStaysAgainstTheLayoutEdges() throws {
        let window = SimulatedWindow(
            frame: CGRect(x: 500, y: 250, width: 640, height: 420),
            screen: screen,
            resizeIncrement: CGSize(width: 7, height: 16)
        )
        let operation = window.makeOperation()

        try perform(.rightHalf, on: window, with: operation)
        XCTAssertEqual(window.frame.maxX, screen.maxX, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, screen.minY)
        XCTAssertEqual(window.frame.width, screen.width / 2, accuracy: 7)

        try perform(.leftHalf, on: window, with: operation)
        XCTAssertEqual(window.frame.minX, screen.minX)
        XCTAssertEqual(window.frame.minY, screen.minY)

        try perform(.maximize, on: window, with: operation)
        XCTAssertEqual(window.frame.origin, screen.origin)

        try perform(.bottomHalf, on: window, with: operation)
        XCTAssertEqual(window.frame.maxY, screen.maxY, accuracy: 0.5)
        XCTAssertEqual(window.waits, 0)
    }

    func testFixedWidthWindowKeepsAcceptedHeight() throws {
        let laptop = CGRect(x: 0, y: 30, width: 1_440, height: 870)
        let size = CGSize(width: 740, height: 667)
        let window = SimulatedWindow(
            frame: CGRect(origin: CGPoint(x: 680, y: 60), size: size),
            screen: laptop,
            minimumSize: CGSize(width: 740, height: 200),
            maximumSize: CGSize(width: 740, height: 10_000)
        )
        let operation = window.makeOperation()

        try operation.perform(.leftHalf, targetPID: window.processIdentifier, screens: [laptop], checkCancellation: {})
        XCTAssertEqual(window.frame, CGRect(x: 0, y: 30, width: size.width, height: laptop.height))

        try operation.perform(.maximize, targetPID: window.processIdentifier, screens: [laptop], checkCancellation: {})
        XCTAssertEqual(window.frame.size, CGSize(width: size.width, height: laptop.height))
    }

    /// A terminal whose width is already the layout's width rounded to its cells still takes the
    /// layout's height; its unchanged width is not mistaken for a fixed one.
    func testGridWindowAlreadyAtTheLayoutWidthStillTakesItsHeight() throws {
        let window = SimulatedWindow(
            frame: CGRect(x: 0, y: 30, width: 837, height: 400),
            screen: screen,
            resizeIncrement: CGSize(width: 7, height: 16)
        )
        try perform(.leftHalf, on: window, with: window.makeOperation())
        XCTAssertEqual(window.frame.minX, screen.minX)
        XCTAssertEqual(window.frame.width, 837)
        XCTAssertEqual(window.frame.height, screen.height, accuracy: 16)
    }

    /// A window that changed on both axes but stopped at its maximum size keeps what it reached
    /// instead of snapping back to its old size.
    func testWindowAtItsMaximumSizeKeepsWhatItReached() throws {
        let window = SimulatedWindow(
            frame: CGRect(x: 500, y: 250, width: 600, height: 400),
            screen: screen,
            maximumSize: CGSize(width: 1_000, height: 700)
        )
        try perform(.maximize, on: window, with: window.makeOperation())
        XCTAssertEqual(window.frame, CGRect(x: 0, y: 30, width: 1_000, height: 700))
    }

    /// A constrained resize does not prevent later layouts from using the new limits.
    func testLaterLayoutAppliesAfterSizeLimitsChange() throws {
        let window = SimulatedWindow(
            frame: CGRect(x: 900, y: 300, width: 740, height: 600),
            screen: screen,
            minimumSize: CGSize(width: 740, height: 200),
            maximumSize: CGSize(width: 740, height: 10_000)
        )
        let operation = window.makeOperation()
        try perform(.maximize, on: window, with: operation)
        XCTAssertEqual(window.frame.size, CGSize(width: 740, height: screen.height))

        window.minimumSize = CGSize(width: 200, height: 150)
        window.maximumSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        try perform(.leftHalf, on: window, with: operation)
        XCTAssertEqual(window.frame, CGRect(x: 0, y: 30, width: 840, height: 1_020))
    }

    /// Pressing a half again cycles its width, even when the window already filled that half
    /// before Broccoli placed it.
    func testPressingAHalfTheWindowAlreadyFillsCyclesItsSize() throws {
        let window = SimulatedWindow(frame: CGRect(x: 0, y: 30, width: 840, height: 1_020), screen: screen)
        let operation = window.makeOperation()

        try perform(.leftHalf, on: window, with: operation)
        XCTAssertEqual(window.writes, [], "Already in place")

        try perform(.leftHalf, on: window, with: operation)
        XCTAssertEqual(window.frame, CGRect(x: 0, y: 30, width: 560, height: 1_020))
    }

    func testNextDisplayFollowsTheArrangementLeftToRight() {
        let middle = CGRect(x: 0, y: 30, width: 1_440, height: 870)
        let right = CGRect(x: 1_440, y: 0, width: 1_920, height: 1_080)
        let left = CGRect(x: -1_280, y: 100, width: 1_280, height: 800)
        let screens = [middle, right, left]

        XCTAssertEqual(WindowAccessibilityOperation.neighboringScreenIndex(of: 0, in: screens, forward: true), 1)
        XCTAssertEqual(WindowAccessibilityOperation.neighboringScreenIndex(of: 1, in: screens, forward: true), 2)
        XCTAssertEqual(WindowAccessibilityOperation.neighboringScreenIndex(of: 2, in: screens, forward: true), 0)
        XCTAssertEqual(WindowAccessibilityOperation.neighboringScreenIndex(of: 0, in: screens, forward: false), 2)
    }
}
