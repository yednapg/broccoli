@preconcurrency import AppKit
import QuartzCore

/// Screen coordinates become overlay-local coordinates, including displays left of or
/// below the main display. Only the reference size and display geometry determine the
/// guides. The dragged window's origin must never enter this calculation.
struct LauncherAlignmentGuideGeometry: Equatable {
    let leadingX: CGFloat
    let trailingX: CGFloat
    let topY: CGFloat

    init(referenceSize: NSSize, visibleFrame: NSRect) {
        let reference = LauncherPanelGeometry.positionedFrame(
            in: visibleFrame, preferredWidth: referenceSize.width, height: referenceSize.height,
            originX: CGFloat(LauncherAlignmentMetrics.referenceOriginX),
            originY: CGFloat(LauncherAlignmentMetrics.referenceOriginY))
        leadingX = reference.minX - visibleFrame.minX - LauncherAlignmentMetrics.edgeOffset
        trailingX = reference.maxX - visibleFrame.minX + LauncherAlignmentMetrics.edgeOffset
        topY = reference.maxY - visibleFrame.minY + LauncherAlignmentMetrics.edgeOffset
    }

    func path(in bounds: NSRect) -> CGPath {
        let path = CGMutablePath()
        for x in [leadingX, trailingX] {
            path.move(to: NSPoint(x: x, y: bounds.minY))
            path.addLine(to: NSPoint(x: x, y: bounds.maxY))
        }
        path.move(to: NSPoint(x: bounds.minX, y: topY))
        path.addLine(to: NSPoint(x: bounds.maxX, y: topY))
        return path
    }
}

/// A noninteractive overlay below the launcher. It never moves the launcher or takes
/// keyboard ownership from its field editor; Window Server still owns the drag.
@MainActor
final class LauncherAlignmentGuides {
    private(set) var panel: NSPanel?

    isolated deinit { panel?.orderOut(nil) }

    func update(referenceSize: NSSize, visibleFrame: NSRect,
                level: NSWindow.Level, appearance: NSAppearance?) {
        guard !visibleFrame.isEmpty else { hide(); return }
        if panel == nil {
            let panel = LauncherAlignmentPanel(
                contentRect: visibleFrame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isMovable = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.contentView = LauncherAlignmentGridView()
            panel.setAccessibilityElement(false)
            self.panel = panel
        }
        guard let panel, let grid = panel.contentView as? LauncherAlignmentGridView else { return }
        let guideLevel = NSWindow.Level(rawValue: level.rawValue - 1)
        if panel.level != guideLevel { panel.level = guideLevel }
        if panel.appearance !== appearance { panel.appearance = appearance }
        if panel.frame != visibleFrame { panel.setFrame(visibleFrame, display: false) }
        let changed = grid.configure(
            referenceSize: referenceSize, visibleFrame: visibleFrame,
            increasesContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        if !panel.isVisible { panel.orderFrontRegardless() }
        // Commit the guide pixels before Window Server takes over native drag tracking.
        // Deferring this to the next ordinary display pass can leave the overlay blank.
        panel.displayIfNeeded()
        if changed { CATransaction.flush() }
    }

    func hide() {
        panel?.orderOut(nil)
        // A drag-only window should not retain a screen-sized backing store at idle.
        panel = nil
    }
}

private final class LauncherAlignmentPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class LauncherAlignmentGridView: NSView {
    private(set) var guideGeometry: LauncherAlignmentGuideGeometry?
    let guideLayer = CAShapeLayer()
    private var lastSize: NSSize?
    private var lastColor: CGColor?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        wantsLayer = true
        layer?.masksToBounds = true
        guideLayer.fillColor = nil
        guideLayer.lineWidth = LauncherAlignmentMetrics.lineWidth
        guideLayer.lineDashPattern = [NSNumber(value: Double(LauncherAlignmentMetrics.dashLength)),
                                      NSNumber(value: Double(LauncherAlignmentMetrics.dashGap))]
        layer?.addSublayer(guideLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Reuses the same fixed shape throughout a drag on one display.
    @discardableResult
    func configure(referenceSize: NSSize, visibleFrame: NSRect, increasesContrast: Bool) -> Bool {
        let geometry = LauncherAlignmentGuideGeometry(referenceSize: referenceSize, visibleFrame: visibleFrame)
        var color = NSColor(white: LauncherAlignmentMetrics.grayLevel,
                            alpha: LauncherAlignmentMetrics.opacity).cgColor
        if increasesContrast {
            effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.labelColor.cgColor }
        }
        let scale = window?.backingScaleFactor ?? 1
        guard guideGeometry != geometry || lastSize != visibleFrame.size || lastColor != color
                || guideLayer.contentsScale != scale else { return false }
        guideGeometry = geometry
        lastSize = visibleFrame.size
        lastColor = color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guideLayer.frame = NSRect(origin: .zero, size: visibleFrame.size)
        guideLayer.contentsScale = scale
        guideLayer.path = geometry.path(in: guideLayer.bounds)
        guideLayer.strokeColor = color
        CATransaction.commit()
        return true
    }
}
