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
    /// Absent when disabled, so the default renderer has its original layer hierarchy.
    private(set) var colourGradientLayer: CAGradientLayer?
    private var hostedContent: NSView?
    private var appliedColourPreferences: LauncherGlassColourPreferences?
    private var appliedGradientBounds: CGRect?
    private var appliedGradientScale: CGFloat?
    private let stabilizesMaterial: Bool

    private struct MaterialPathKey: Equatable {
        let bounds: CGRect
        let isDark: Bool
    }
    private var appliedMaterialPathKey: MaterialPathKey?

    private static let nativePathSelector = NSSelectorFromString("_setPath:")
    private typealias SetNativePath = @convention(c) (AnyObject, Selector, CGPath?) -> Void

    /// PRIVATE: The native reference uses regular glass's large profile. AppKit's default instead
    /// thickens with the growing path extent on macOS 27. Hold a fixed sizing extent
    /// without changing the visible contour. This stabilizes the native material; it is not
    /// an AppKit API for a private maximum-material recipe. Unverified releases keep defaults.
    private static let setNativePath: SetNativePath? = {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27,
              let method = class_getInstanceMethod(NSGlassEffectView.self, nativePathSelector),
              let types = method_getTypeEncoding(method),
              String(cString: types) == "v24@0:8r^{CGPath=}16" else { return nil }
        return unsafeBitCast(method_getImplementation(method), to: SetNativePath.self)
    }()

    init(frame frameRect: NSRect = .zero, interactive: Bool = false, stabilizesMaterial: Bool = true) {
        self.stabilizesMaterial = stabilizesMaterial
        super.init(frame: frameRect)
        // Keep this argument source-compatible with live and preview callers. The surface is
        // passive in both: it must never paint a local response lens around editable content.
        _ = interactive

        // Configure the persistent surface once. Resizing must not select a different style
        // or tint; only the effective appearance selects the native material tint.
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

    /// The expanded panel's measured continuous radius, clamped so a short panel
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
        if let colourGradientLayer { layoutColourGradient(colourGradientLayer) }
        updateNativeMaterialPath()
    }

    /// A closed, zero-length subpath changes the extent AppKit uses for its native material
    /// without adding filled area. The rounded contour, glass frame, and content remain the
    /// actual launcher size, so the native rim and controls follow the same visible edge.
    static func nativeMaterialPath(in rect: CGRect) -> CGPath? {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return nil }
        let radius = LauncherLiquidGlassMetrics.surfaceCornerRadius(forHeight: rect.height)
        let style: RoundedCornerStyle = rect.height > Self.barHeight ? .continuous : .circular
        let path = CGMutablePath()
        path.addPath(RoundedRectangle(cornerRadius: radius, style: style).path(in: rect).cgPath)
        let anchor = CGPoint(
            x: rect.midX,
            y: rect.minY - max(0, LauncherLiquidGlassMetrics.fixedMaterialExtent - rect.height)
        )
        path.move(to: anchor)
        path.addLine(to: anchor)
        path.closeSubpath()
        return path
    }

    private func updateNativeMaterialPath() {
        guard stabilizesMaterial, let setNativePath = Self.setNativePath else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let key = MaterialPathKey(bounds: glass.bounds, isDark: isDark)
        guard key != appliedMaterialPathKey else { return }
        appliedMaterialPathKey = key
        // Light retains its existing native material; switching back clears our path once.
        let path = isDark ? Self.nativeMaterialPath(in: glass.bounds) : nil
        setNativePath(glass, Self.nativePathSelector, path)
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

    func updateAppearance(_ theme: LauncherThemeDescriptor) {
        // Preserve the system's readable material under accessibility overrides.
        let eligible = theme.design == .liquidGlass
            && !theme.environment.reducesTransparency && !theme.environment.increasesContrast
        updateColourGradient(eligible ? theme.glassColour : nil)
        updateTint()
    }

    private func updateTint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let tint = LauncherLiquidGlassMetrics.glassTint(isDark: isDark)
        if glass.tintColor != tint { glass.tintColor = tint }
        updateNativeMaterialPath()
    }

    private func updateColourGradient(_ customization: LauncherGlassColourPreferences?) {
        var colour = customization ?? LauncherGlassColourPreferences()
        colour.sanitize()
        guard colour.enabled, colour.strength > 0 else {
            guard let colourGradientLayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            colourGradientLayer.removeFromSuperlayer()
            self.colourGradientLayer = nil
            appliedColourPreferences = nil
            appliedGradientBounds = nil
            appliedGradientScale = nil
            CATransaction.commit()
            return
        }
        guard appliedColourPreferences != colour || colourGradientLayer == nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gradient: CAGradientLayer
        if let colourGradientLayer {
            gradient = colourGradientLayer
        } else {
            gradient = CAGradientLayer()
            gradient.startPoint = CGPoint(x: 0.5, y: 1)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            // Use the existing content clip. A second inset rounded mask leaves a
            // hard strip beside the native rim, making the edge read as two contours.
            contentHost.layer?.insertSublayer(gradient, at: 0)
            colourGradientLayer = gradient
        }
        gradient.colors = LauncherLiquidGlassMetrics.glassColourGradient(colour)
        appliedColourPreferences = colour
        layoutColourGradient(gradient)
        CATransaction.commit()
    }

    private func layoutColourGradient(_ gradient: CAGradientLayer) {
        let scale = window?.backingScaleFactor ?? 2
        guard appliedGradientBounds != contentHost.bounds || appliedGradientScale != scale else { return }
        appliedGradientBounds = contentHost.bounds
        appliedGradientScale = scale
        // Keep the fade anchored to the search band. Stretching it with the results
        // would turn the whole expanded panel into a coloured sheet again.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.contentsScale = scale
        gradient.frame = contentHost.bounds
        gradient.locations = LauncherLiquidGlassMetrics.glassColourGradientLocations(forHeight: bounds.height)
        CATransaction.commit()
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
