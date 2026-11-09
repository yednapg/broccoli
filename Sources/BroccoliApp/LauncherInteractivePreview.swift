@preconcurrency import AppKit
import SwiftUI

/// A safe Settings-only host for the real descriptor-backed launcher surface.
///
/// It deliberately owns no coordinator, action executor, usage store, or callbacks that can
/// execute results. Its wallpaper canvas stays fixed while the native surface changes size.
@MainActor
struct LauncherInteractivePreview: View {
    let preferences: LauncherAppearancePreferences
    @ObservedObject var renderer: LauncherPreviewRenderer
    let interactive: Bool

    init(
        preferences: LauncherAppearancePreferences,
        renderer: LauncherPreviewRenderer,
        interactive: Bool = true
    ) {
        self.preferences = preferences
        self.renderer = renderer
        self.interactive = interactive
    }

    var body: some View {
        let configuration = renderer.interactiveConfiguration(for: preferences)
        LauncherInlinePreviewLayout {
            LauncherInteractivePreviewRepresentable(
                configuration: configuration,
                interactive: interactive
            )
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Settings-only scene geometry. The production launcher retains its native measurements.
enum LauncherInlinePreviewGeometry {
    static let launcherWidthFraction: CGFloat = 0.76
    static let maximumLauncherWidth: CGFloat = 460
    static let sceneHeight: CGFloat = 250
    static let wallpaperMargin: CGFloat = 24
    static let backdropCornerRadius: CGFloat = 12

    static func fittedSize(_ nativeSize: NSSize, availableWidth: CGFloat) -> NSSize {
        guard nativeSize.width.isFinite, nativeSize.height.isFinite, availableWidth.isFinite,
              nativeSize.width > 0, nativeSize.height > 0, availableWidth > 0 else { return .zero }
        return NSSize(width: availableWidth, height: nativeSize.height * availableWidth / nativeSize.width)
    }

    static func sceneSize(availableWidth: CGFloat) -> NSSize {
        guard availableWidth.isFinite, availableWidth > 0 else { return .zero }
        return NSSize(width: availableWidth, height: sceneHeight)
    }

    static func launcherFrame(
        _ nativeSize: NSSize, in bounds: NSRect, referenceHeight: CGFloat? = nil
    ) -> NSRect {
        if let referenceHeight, nativeSize.width > 0, referenceHeight > 0 {
            let scale = min(min(maximumLauncherWidth, bounds.width * launcherWidthFraction) / nativeSize.width,
                            max(0, bounds.height - wallpaperMargin * 2) / referenceHeight)
            let size = NSSize(width: nativeSize.width * scale, height: nativeSize.height * scale)
            return NSRect(x: bounds.midX - size.width / 2,
                          y: bounds.maxY - wallpaperMargin - size.height,
                          width: size.width, height: size.height)
        }
        var size = fittedSize(nativeSize, availableWidth: min(
            maximumLauncherWidth, bounds.width * launcherWidthFraction))
        let maximumHeight = max(0, bounds.height - wallpaperMargin * 2)
        if size.height > maximumHeight {
            size.width *= maximumHeight / size.height
            size.height = maximumHeight
        }
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}

private struct LauncherInlinePreviewLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        LauncherInlinePreviewGeometry.sceneSize(availableWidth: proposal.width
            ?? SettingsShellLayout.detailContentWidth - SettingsShellLayout.detailHorizontalPadding * 2)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }
}

@MainActor
private struct LauncherInteractivePreviewRepresentable: NSViewRepresentable {
    let configuration: LauncherInteractivePreviewConfiguration
    let interactive: Bool

    func makeNSView(context: Context) -> LauncherPreviewSceneView {
        LauncherPreviewSceneView(
            configuration: configuration,
            interactive: interactive
        )
    }

    func updateNSView(_ nsView: LauncherPreviewSceneView, context: Context) {
        nsView.launcher.update(configuration: configuration, interactive: interactive, fillsWidth: true)
        nsView.needsLayout = true
    }
}

/// Maps native launcher coordinates into Settings while preserving AppKit event conversion.
/// Its occupied bounds follow the measured surface inside the fixed wallpaper canvas.
@MainActor
final class LauncherInteractivePreviewHostView: NSView {
    private let iconProvider = LauncherPreviewIconProvider()
    private let scaleView = NSView()
    private(set) var content: LauncherPreviewContentView?
    private var identity: LauncherPreviewRenderIdentity?
    private var preferences: LauncherAppearancePreferences?
    private var interactive: Bool?
    private var fillsWidth: Bool?
    private var nativeSize: NSSize = .zero
    private var stageSize: NSSize = .zero
    private var activationObserver: NSObjectProtocol?
    private var surfaceFrameObserver: NSObjectProtocol?
    private var isSynchronizingNativeSize = false
    private var sizeNotificationPending = false
    var onNativeSizeChanged: ((NSSize) -> Void)? {
        didSet { scheduleSizeNotification() }
    }

    var hostedContentFrame: NSRect? { content == nil ? nil : scaleView.frame }
    var hostedNativeSize: NSSize { nativeSize }
    var hostedSurfaceFrame: NSRect? {
        guard let surface = content?.subviews.first else { return nil }
        return convert(surface.bounds, from: surface)
    }

    init(
        configuration: LauncherInteractivePreviewConfiguration,
        interactive: Bool,
        fillsWidth: Bool
    ) {
        super.init(frame: .zero)
        scaleView.translatesAutoresizingMaskIntoConstraints = true
        scaleView.autoresizingMask = []
        addSubview(scaleView)
        iconProvider.onIconLoaded = { [weak self] _ in self?.content?.refreshIcons() }
        update(configuration: configuration, interactive: interactive, fillsWidth: fillsWidth)
    }

    required init?(coder: NSCoder) { nil }

    var referencePanelHeight: CGFloat { content?.referencePanelHeight ?? nativeSize.height }

    func update(
        configuration: LauncherInteractivePreviewConfiguration,
        interactive: Bool,
        fillsWidth: Bool
    ) {
        guard identity != configuration.identity
                || preferences != configuration.preferences
                || self.interactive != interactive
                || self.fillsWidth != fillsWidth else { return }
        let canUpdateInPlace = preferences?.hasSameLayout(as: configuration.preferences) == true
            && self.interactive == interactive
            && (content?.surfaceKind == configuration.descriptor.surface || configuration.preferences.design == .minimal)
        identity = configuration.identity
        preferences = configuration.preferences
        self.interactive = interactive
        self.fillsWidth = fillsWidth
        // Match the live panel's host. Native glass owns its rounded edge and rim;
        // clipping its enclosing rectangle cuts that edge again when scaled.
        // The fixed stage is transparent outside the occupied surface.
        let usesGlass = configuration.descriptor.surface == .glass
        wantsLayer = usesGlass
        clipsToBounds = !usesGlass
        if canUpdateInPlace {
            content?.updateAppearance(configuration.descriptor)
            content?.updateFixture(configuration.fixture)
            synchronizeNativeSize()
            needsLayout = true
            return
        }
        if let surfaceFrameObserver { NotificationCenter.default.removeObserver(surfaceFrameObserver) }
        surfaceFrameObserver = nil
        content?.removeFromSuperview()

        let content = LauncherPreviewContentView(
            descriptor: configuration.descriptor,
            fixture: configuration.fixture,
            iconProvider: iconProvider,
            interactive: interactive
        )
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = []
        scaleView.addSubview(content)
        self.content = content
        stageSize = content.frame.size
        nativeSize = stageSize
        if let surface = content.subviews.first {
            surface.postsFrameChangedNotifications = true
            surfaceFrameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: surface, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.synchronizeNativeSize() }
            }
        }
        synchronizeNativeSize()
        scheduleSizeNotification()
        needsLayout = true
    }

    /// The renderer changes its real surface when filtering, while its capture fixture keeps
    /// a fixed frame. Report only the occupied size without resizing that frame or its editor.
    private func synchronizeNativeSize() {
        guard !isSynchronizingNativeSize,
              let content, let surface = content.subviews.first else { return }
        let next = surface.frame.size
        guard next.width.isFinite, next.height.isFinite, next.width > 0, next.height > 0 else { return }
        isSynchronizingNativeSize = true
        defer { isSynchronizingNativeSize = false }
        let changed = nativeSize != next
        nativeSize = next
        if changed {
            invalidateIntrinsicContentSize()
            scheduleSizeNotification()
        }
        needsLayout = true
    }

    /// AppKit layout can change while SwiftUI is updating its representable. Publish once on
    /// the next main turn, using the newest size, to avoid state writes during layout.
    private func scheduleSizeNotification() {
        guard !sizeNotificationPending else { return }
        sizeNotificationPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sizeNotificationPending = false
            self.onNativeSizeChanged?(self.nativeSize)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        guard let window else { return }
        iconProvider.refreshPreparedIcons()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.iconProvider.refreshPreparedIcons() }
        }
    }

    deinit {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        if let surfaceFrameObserver { NotificationCenter.default.removeObserver(surfaceFrameObserver) }
    }

    override func layout() {
        super.layout()
        guard content != nil, nativeSize.width > 0, nativeSize.height > 0 else { return }
        let scale = fillsWidth == true
            ? bounds.width / nativeSize.width
            : min(bounds.width / stageSize.width, bounds.height / stageSize.height)
        // Keep the renderer’s fixed stage bounds and its field editor intact. Its surface
        // is anchored to the stage top; only this host’s occupied extent changes.
        let displayed = NSSize(width: stageSize.width * scale, height: stageSize.height * scale)
        scaleView.frame = NSRect(
            x: bounds.midX - displayed.width / 2,
            y: fillsWidth == true ? bounds.maxY - displayed.height : bounds.midY - displayed.height / 2,
            width: displayed.width,
            height: displayed.height
        )
        scaleView.bounds = NSRect(origin: .zero, size: stageSize)
    }
}
