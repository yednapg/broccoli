import AppKit
import QuartzCore
import ObjectiveC
import SwiftUI

/// One persistent regular glass follows the launcher's bounds through every resize.
/// Its material and content ownership stay unchanged when the search capsule expands.
/// Nothing material sits beneath it, and no container merges it with another glass.
///
/// Controls overlay the glass as siblings, matching the earlier Dark renderer. Native
/// glass's content pipeline isolates additive/subtractive ink from its backdrop, making
/// the divider, selection, and text draw their raw gray instead of blending over glass.
/// The content clip follows the surface's corner geometry; the native window supplies
/// the shadow and contact line. The glass alone draws its rim in both appearances.
@MainActor
final class LauncherLiquidGlassSurfaceView: NSView {
    static let cornerRadius = LauncherLiquidGlassMetrics.cornerRadius
    static let expandedCornerRadius = LauncherLiquidGlassMetrics.expandedCornerRadius
    static let cornerCurve = LauncherLiquidGlassMetrics.cornerCurve
    static let expandedCornerCurve = LauncherLiquidGlassMetrics.expandedCornerCurve
    static let barHeight = LauncherLiquidGlassMetrics.searchHeight

    /// The same visible glass fills both the compact capsule and expanded panel.
    let glass = NSGlassEffectView()
    let contentHost = NSView()
    private var hostedContent: NSView?
    init(frame frameRect: NSRect = .zero, interactive: Bool = false) {
        super.init(frame: frameRect)
        // Keep this argument source-compatible with live and preview callers. The surface is
        // passive in both: it must never paint a local response lens around editable content.
        _ = interactive

        // Configure the persistent surface once. Resizing must not select a different style
        // or tint; only the appearance selects the tint.
        glass.style = LauncherLiquidGlassMetrics.glassStyle
        glass.cornerRadius = Self.cornerRadius
        addSubview(glass)
        contentHost.wantsLayer = true
        contentHost.layer?.cornerRadius = Self.cornerRadius
        contentHost.layer?.cornerCurve = Self.cornerCurve
        contentHost.layer?.masksToBounds = true
        addSubview(contentHost, positioned: .above, relativeTo: glass)
        layoutSurface()
        updateTint()
    }

    required init?(coder: NSCoder) { nil }

    /// A collapse's spring briefly squashes the bar below its rest height. Clamp the
    /// nominal radius while retaining the compact capsule's round ends.
    static func cornerRadius(forHeight height: CGFloat) -> CGFloat {
        min(cornerRadius, max(0, height) / 2)
    }

    /// The expanded panel's corner. Spotlight's continuous radius, clamped so a short panel
    /// cannot overlap its arcs.
    static func expandedCornerRadius(forHeight height: CGFloat) -> CGFloat {
        min(expandedCornerRadius, max(0, height) / 2)
    }

    /// Expansion changes only geometry. It never swaps or hides the visible glass.
    var isExpanded: Bool { bounds.height > Self.barHeight }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutSurface()
    }

    override func layout() {
        super.layout()
        layoutSurface()
        // Detached previews can resolve a new appearance without delivering the change
        // callback before capture.
        updateTint()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutSurface()
    }

    /// Runs inside the panel's per-frame geometry transaction, so the glass follows the
    /// window's edge on the same frame.
    private func layoutSurface() {
        for view in [glass, contentHost] where view.frame != bounds { view.frame = bounds }

        let radius = LauncherLiquidGlassMetrics.surfaceCornerRadius(forHeight: bounds.height)
        let curve = LauncherLiquidGlassMetrics.surfaceCornerCurve(forHeight: bounds.height)
        if glass.cornerRadius != radius { glass.cornerRadius = radius }
        if contentHost.layer?.cornerRadius != radius { contentHost.layer?.cornerRadius = radius }
        if contentHost.layer?.cornerCurve != curve { contentHost.layer?.cornerCurve = curve }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    /// After an appearance change the glass fades its content for 0.6 seconds, even in a
    /// hidden window. Presentation is instant, so a fade still running then is finished.
    func finishAppearanceFade() {
        contentHost.layer?.removeAnimation(forKey: kCATransition)
    }

    private func updateTint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let tint = LauncherLiquidGlassMetrics.glassTint(isDark: isDark)
        if glass.tintColor != tint { glass.tintColor = tint }
    }

    func setContentView(_ view: NSView) {
        hostedContent?.removeFromSuperview()
        hostedContent = view
        layoutSurface()
        view.frame = contentHost.bounds
        view.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentHost.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
    }
}
