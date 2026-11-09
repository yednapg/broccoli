@preconcurrency import AppKit

/// The real launcher draws over one reference still. Desktop and Space changes do
/// not replace its backdrop or trigger image work; no desktop capture is involved.
@MainActor
final class LauncherPreviewSceneView: NSView {
    let wallpaper = LauncherPreviewWallpaperView()
    let launcher: LauncherInteractivePreviewHostView
    private let wallpaperProvider: LauncherPreviewWallpaperProvider
    private var wallpaperTask: Task<Void, Never>?

    init(
        configuration: LauncherInteractivePreviewConfiguration,
        interactive: Bool,
        wallpaperProvider: LauncherPreviewWallpaperProvider = .shared
    ) {
        self.wallpaperProvider = wallpaperProvider
        launcher = LauncherInteractivePreviewHostView(
            configuration: configuration, interactive: interactive, fillsWidth: true)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = LauncherInlinePreviewGeometry.backdropCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(wallpaper)
        addSubview(launcher, positioned: .above, relativeTo: wallpaper)
        launcher.onNativeSizeChanged = { [weak self] _ in self?.needsLayout = true }
        if let thumbnail = wallpaperProvider.cachedThumbnail { apply(thumbnail) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        wallpaper.frame = bounds
        launcher.frame = LauncherInlinePreviewGeometry.launcherFrame(launcher.hostedNativeSize, in: bounds,
                                                                      referenceHeight: launcher.referencePanelHeight)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wallpaperTask?.cancel()
        wallpaperTask = nil
        guard window != nil, wallpaper.image == nil else { return }
        if let thumbnail = wallpaperProvider.cachedThumbnail {
            apply(thumbnail)
            return
        }
        let provider = wallpaperProvider
        wallpaperTask = Task { @MainActor [weak self] in
            let thumbnail = await provider.thumbnail()
            guard !Task.isCancelled, let self else { return }
            if let thumbnail { self.apply(thumbnail) }
            self.wallpaperTask = nil
        }
    }

    private func apply(_ thumbnail: LauncherPreviewWallpaperLoader.Thumbnail) {
        wallpaper.image = NSImage(cgImage: thumbnail.image, size: thumbnail.sourceSize)
    }

    deinit { wallpaperTask?.cancel() }
}

/// Decorative and noninteractive. The image fills the scene with a centered proportional crop.
@MainActor
final class LauncherPreviewWallpaperView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    private var fill: NSColor = .windowBackgroundColor

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityElement(false)
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(options: [NSWorkspace.DesktopImageOptionKey: Any]) {
        fill = (options[.fillColor] as? NSColor ?? .windowBackgroundColor).withAlphaComponent(1)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        bounds.fill()
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
