import AppKit
import QuartzCore

/// A damped spring in SwiftUI's terms: `response` is the period of the undamped oscillation
/// and `dampingRatio` how quickly it dies out (1 is critical damping).
struct LauncherSpring: Equatable, Sendable {
    let dampingRatio: Double
    let response: TimeInterval

    /// Angular frequency of the undamped spring, in radians per second.
    var naturalFrequency: Double { 2 * .pi / response }

    init(dampingRatio: Double, response: TimeInterval) {
        self.dampingRatio = max(0, dampingRatio)
        self.response = max(0.001, response)
    }

    init(dampingRatio: Double, naturalFrequency: Double) {
        self.init(dampingRatio: dampingRatio, response: 2 * .pi / max(0.001, naturalFrequency))
    }

    /// The largest swing past the target, as a fraction of the travel, for a motion that
    /// starts at rest.
    var peakOvershoot: Double {
        guard dampingRatio < 1 else { return 0 }
        return exp(-dampingRatio * .pi / (1 - dampingRatio * dampingRatio).squareRoot())
    }

    /// When that swing peaks, for a motion that starts at rest.
    var peakTime: TimeInterval {
        guard dampingRatio < 1 else { return .infinity }
        return .pi / (naturalFrequency * (1 - dampingRatio * dampingRatio).squareRoot())
    }
}

/// One spring motion toward `target`, solved in closed form. Position and velocity are exact
/// functions of time, so a late frame lands where it should, and a retarget carries both
/// forward without a jump.
struct LauncherSpringMotion: Equatable, Sendable {
    let spring: LauncherSpring
    private(set) var target: Double
    /// Displacement from `target` and velocity at `startTime`.
    private var initialDisplacement: Double
    private var initialVelocity: Double
    private(set) var startTime: CFTimeInterval

    init(
        spring: LauncherSpring,
        from value: Double,
        velocity: Double = 0,
        to target: Double,
        at time: CFTimeInterval
    ) {
        self.spring = spring
        self.target = target
        initialDisplacement = value - target
        initialVelocity = velocity
        startTime = time
    }

    func value(at time: CFTimeInterval) -> Double {
        target + displacementAndVelocity(after: time - startTime).displacement
    }

    func velocity(at time: CFTimeInterval) -> Double {
        displacementAndVelocity(after: time - startTime).velocity
    }

    /// Continues from the position and velocity at `time` toward a new target.
    mutating func retarget(to newTarget: Double, at time: CFTimeInterval) {
        let state = displacementAndVelocity(after: time - startTime)
        initialDisplacement = target + state.displacement - newTarget
        initialVelocity = state.velocity
        target = newTarget
        startTime = max(startTime, time)
    }

    /// True once the motion can never again stray `tolerance` or more from its target.
    func isSettled(at time: CFTimeInterval, tolerance: Double) -> Bool {
        time - startTime >= settleDuration(tolerance: tolerance)
    }

    /// Time from `startTime` after which the motion stays within `tolerance` of its target.
    func settleDuration(tolerance: Double) -> TimeInterval {
        let tolerance = max(tolerance, .ulpOfOne)
        let zeta = spring.dampingRatio
        let omega = spring.naturalFrequency
        let x0 = initialDisplacement
        let v0 = initialVelocity
        if zeta < 1 {
            // |x(t)| never exceeds the decaying envelope A·e^(−ζωt).
            let dampedFrequency = omega * (1 - zeta * zeta).squareRoot()
            let quadrature = (v0 + zeta * omega * x0) / dampedFrequency
            let amplitude = (x0 * x0 + quadrature * quadrature).squareRoot()
            guard amplitude >= tolerance, zeta > 0 else { return amplitude < tolerance ? 0 : .infinity }
            return log(amplitude / tolerance) / (zeta * omega)
        }
        // Critically damped or overdamped: no oscillation, so step forward until both the
        // displacement and the velocity it would still cover are inside the tolerance.
        var elapsed: TimeInterval = 0
        let step = 1.0 / 240
        while elapsed < 10 {
            let state = displacementAndVelocity(after: elapsed)
            if abs(state.displacement) < tolerance, abs(state.velocity) < tolerance * omega {
                return elapsed
            }
            elapsed += step
        }
        return elapsed
    }

    private func displacementAndVelocity(after elapsed: TimeInterval) -> (displacement: Double, velocity: Double) {
        let t = max(0, elapsed)
        let zeta = spring.dampingRatio
        let omega = spring.naturalFrequency
        let x0 = initialDisplacement
        let v0 = initialVelocity
        if zeta < 1 {
            let dampedFrequency = omega * (1 - zeta * zeta).squareRoot()
            let decay = exp(-zeta * omega * t)
            let quadrature = (v0 + zeta * omega * x0) / dampedFrequency
            let cosine = cos(dampedFrequency * t)
            let sine = sin(dampedFrequency * t)
            let displacement = decay * (x0 * cosine + quadrature * sine)
            let velocity = decay * (
                (quadrature * dampedFrequency - zeta * omega * x0) * cosine
                    - (x0 * dampedFrequency + zeta * omega * quadrature) * sine
            )
            return (displacement, velocity)
        }
        if zeta == 1 {
            let decay = exp(-omega * t)
            let rate = v0 + omega * x0
            return (decay * (x0 + rate * t), decay * (v0 - omega * rate * t))
        }
        let root = (zeta * zeta - 1).squareRoot()
        let fast = -omega * (zeta + root)
        let slow = -omega * (zeta - root)
        let fastWeight = (v0 - slow * x0) / (fast - slow)
        let slowWeight = x0 - fastWeight
        return (
            slowWeight * exp(slow * t) + fastWeight * exp(fast * t),
            slowWeight * slow * exp(slow * t) + fastWeight * fast * exp(fast * t)
        )
    }
}

/// Opening scale and opacity share one absolute epoch. A delayed first display callback
/// samples the elapsed presentation instead of restarting either part of the opening.
struct LauncherPresentationMotion: Equatable, Sendable {
    let startTime: CFTimeInterval
    private let spring: LauncherSpringMotion
    private let initialOpacity: Double
    private let fadeDuration: TimeInterval
    private let fadeExponent: Double

    init(
        spring: LauncherSpring,
        initialScale: Double,
        initialVelocity: Double,
        initialOpacity: Double,
        fadeDuration: TimeInterval,
        fadeExponent: Double = 1.5,
        at time: CFTimeInterval
    ) {
        startTime = time
        self.spring = LauncherSpringMotion(
            spring: spring, from: initialScale, velocity: initialVelocity, to: 1, at: time)
        self.initialOpacity = min(1, max(0, initialOpacity))
        self.fadeDuration = max(0, fadeDuration)
        self.fadeExponent = max(.ulpOfOne, fadeExponent)
    }

    func scale(at time: CFTimeInterval) -> Double {
        spring.value(at: time)
    }

    func opacity(at time: CFTimeInterval) -> Double {
        guard fadeDuration > 0 else { return 1 }
        let progress = min(1, max(0, (time - startTime) / fadeDuration))
        let easedProgress = 1 - pow(1 - progress, fadeExponent)
        return initialOpacity + (1 - initialOpacity) * easedProgress
    }

    func isSettled(at time: CFTimeInterval, tolerance: Double) -> Bool {
        time >= startTime + fadeDuration && spring.isSettled(at: time, tolerance: tolerance)
    }
}

/// Calls `onFrame` once per display refresh with the time that frame will reach the screen,
/// and runs only between `start` and `stop`, so a settled launcher costs nothing.
@MainActor
final class LauncherMotionClock {
    private let onFrame: @MainActor (CFTimeInterval) -> Void
    private let now: @MainActor () -> CFTimeInterval
    private var displayLink: CADisplayLink?
    private weak var linkScreen: NSScreen?
    private var fallbackTimer: Timer?

    init(now: @escaping @MainActor () -> CFTimeInterval = { CACurrentMediaTime() },
         onFrame: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.now = now
        self.onFrame = onFrame
    }

    /// The run loop keeps a paused link alive until it is invalidated.
    isolated deinit {
        displayLink?.invalidate()
        fallbackTimer?.invalidate()
    }

    var isRunning: Bool { displayLink?.isPaused == false || fallbackTimer != nil }

    /// Follows `screen`'s refresh. A window that is not on any screen yet (or a Mac with no
    /// display attached) steps at 60 Hz instead.
    func start(on screen: NSScreen?) {
        guard !isRunning else { return }
        let screen = screen ?? NSScreen.main
        if let link = displayLink, screen != nil, screen === linkScreen {
            // A paused link resumes on the next refresh; a new one can take longer to call back.
            link.isPaused = false
            return
        }
        displayLink?.invalidate()
        displayLink = nil
        linkScreen = nil
        if let screen {
            let target = LauncherMotionClockTarget(clock: self)
            let link = screen.displayLink(target: target, selector: #selector(LauncherMotionClockTarget.step(_:)))
            // Common modes keep the motion running while a menu or the field editor tracks.
            link.add(to: .main, forMode: .common)
            displayLink = link
            linkScreen = screen
        } else {
            let interval = 1.0 / 60
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(at: CACurrentMediaTime() + interval) }
            }
            RunLoop.main.add(timer, forMode: .common)
            fallbackTimer = timer
        }
    }

    /// A paused link delivers no callbacks, so an idle launcher does no per-frame work.
    func stop() {
        displayLink?.isPaused = true
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    /// Releases the display link, for when the launcher leaves the screen.
    func invalidate() {
        stop()
        displayLink?.invalidate()
        displayLink = nil
        linkScreen = nil
    }

    func tick(at targetTime: CFTimeInterval) {
        // A queued display-link callback can arrive after its predicted presentation
        // time. Evaluate the spring at the current time instead of replaying an old frame.
        onFrame(max(targetTime, now()))
    }
}

/// CADisplayLink retains its target; this weak hop lets the clock go away with its owner.
/// The link is added to the main run loop, so it calls back on the main actor.
@MainActor
private final class LauncherMotionClockTarget: NSObject {
    weak var clock: LauncherMotionClock?

    init(clock: LauncherMotionClock) {
        self.clock = clock
    }

    @objc func step(_ link: CADisplayLink) {
        guard let clock else {
            link.invalidate()
            return
        }
        clock.tick(at: link.targetTimestamp)
    }
}
