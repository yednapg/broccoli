@preconcurrency import AppKit

/// A chip's fill and label ink, with the blend each composites with over the glass.
struct LauncherCategoryChipInk: Equatable {
    let fill: NSColor
    let fillBlend: LauncherInkBlend?
    let label: NSColor
    let labelBlend: LauncherInkBlend?
}

/// Each chip keeps its label's advance plus padding, rounded up to a Retina pixel. The row
/// starts at the leading inset and scrolls when it does not fit; extra space never stretches
/// the shorter labels into wider controls. Edges land on the nearest pixel.
enum LauncherCategoryChipLayout {
    static func frames(naturalWidths: [CGFloat]) -> [(x: CGFloat, width: CGFloat)] {
        let metrics = LauncherLiquidGlassMetrics.self
        let inset = metrics.categoryChipLeadingInset
        let spacing = metrics.categoryChipSpacing
        var frames: [(x: CGFloat, width: CGFloat)] = []
        var x = inset
        for width in naturalWidths {
            let minX = pixelRounded(x)
            frames.append((minX, pixelRounded(x + width) - minX))
            x += width + spacing
        }
        return frames
    }

    private static func pixelRounded(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }
}

/// The Liquid Glass row of result-category chips between the header rule and the results.
/// It spans the panel's full width and scrolls sideways, so a row longer than the panel is
/// clipped by the glass edge, as the reference interface's is. The live launcher and the Settings preview
/// both use it; only the live launcher makes the chips clickable.
@MainActor
final class LauncherCategoryChipBar: NSView {
    var onSelect: ((LauncherResultCategory) -> Void)?
    /// The preview shows the chips without acting on clicks.
    var isInteractive = true

    private let scrollView = NSScrollView()
    private let document = LauncherCategoryChipDocumentView()
    private var buttons: [LauncherResultCategory: LauncherCategoryChipButton] = [:]
    private(set) var chips: LauncherCategoryChips = .none
    private var ink: (resting: LauncherCategoryChipInk, active: LauncherCategoryChipInk)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.documentView = document
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        addSubview(scrollView)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Result Categories")
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isInteractive ? super.hitTest(point) : nil
    }

    /// The visible chips, in order.
    var chipButtons: [LauncherCategoryChipButton] {
        chips.categories.compactMap { buttons[$0] }
    }
    func configure(_ chips: LauncherCategoryChips, theme: LauncherThemeDescriptor) {
        let nextInk = (resting: theme.categoryChipInk(isActive: false), active: theme.categoryChipInk(isActive: true))
        let categoriesChanged = chips.categories != self.chips.categories
        guard categoriesChanged || chips.active != self.chips.active || ink.map({ $0 != nextInk }) ?? true else { return }
        self.chips = chips
        ink = nextInk
        for (category, button) in buttons where !chips.categories.contains(category) {
            button.isHidden = true
        }
        for category in chips.categories {
            let button = buttons[category] ?? makeButton(for: category)
            button.isHidden = false
            button.apply(ink: category == chips.active ? nextInk.active : nextInk.resting, isActive: category == chips.active)
        }
        layoutChips()
        if categoriesChanged {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        scrollActiveChipVisible()
    }

    override func layout() {
        super.layout()
        layoutChips()
    }

    private func makeButton(for category: LauncherResultCategory) -> LauncherCategoryChipButton {
        let button = LauncherCategoryChipButton(category: category)
        button.target = self
        button.action = #selector(chipClicked(_:))
        document.addSubview(button)
        buttons[category] = button
        return button
    }

    @objc private func chipClicked(_ sender: LauncherCategoryChipButton) {
        // The coordinator decides the filter; the button shows only what it is told.
        sender.state = sender.category == chips.active ? .on : .off
        onSelect?(sender.category)
    }

    private func layoutChips() {
        let metrics = LauncherLiquidGlassMetrics.self
        let buttons = chipButtons
        let frames = LauncherCategoryChipLayout.frames(naturalWidths: buttons.map(\.chipWidth))
        for (button, frame) in zip(buttons, frames) {
            button.frame = NSRect(
                x: frame.x,
                y: metrics.categoryChipTopInset,
                width: frame.width,
                height: metrics.categoryChipHeight
            )
        }
        let contentWidth = frames.last.map { $0.x + $0.width + metrics.categoryChipLeadingInset } ?? 0
        document.frame = NSRect(x: 0, y: 0, width: max(bounds.width, contentWidth), height: bounds.height)
    }

    private func scrollActiveChipVisible() {
        guard let active = chips.active, let button = buttons[active] else { return }
        let inset = LauncherLiquidGlassMetrics.categoryChipLeadingInset
        document.scrollToVisible(button.frame.insetBy(dx: -inset, dy: 0))
    }
}

private final class LauncherCategoryChipDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// One category chip: a toggle button whose state is the active filter. It never takes
/// keyboard focus, so typing stays in the search field.
@MainActor
final class LauncherCategoryChipButton: NSButton {
    let category: LauncherResultCategory
    private let fill = NSView()
    private let label: LauncherCategoryChipLabelView
    private var fillColor: NSColor = .clear

    init(category: LauncherResultCategory) {
        self.category = category
        label = LauncherCategoryChipLabelView(title: category.title)
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.pushOnPushOff)
        imagePosition = .noImage
        // The cell draws nothing but tracks clicks across the whole chip. A borderless cell
        // with no title or image otherwise has no area to click.
        isTransparent = true
        refusesFirstResponder = true
        focusRingType = .none
        if let cell = cell as? NSButtonCell {
            cell.highlightsBy = []
            cell.showsStateBy = []
        }
        fill.wantsLayer = true
        fill.layer?.cornerRadius = LauncherLiquidGlassMetrics.categoryChipCornerRadius
        fill.layer?.cornerCurve = .circular
        fill.autoresizingMask = [.width, .height]
        label.autoresizingMask = [.width, .height]
        addSubview(fill)
        addSubview(label)
        // Without a title or border AppKit reports an unknown role. A chip is a toggle button.
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.toggle)
        setAccessibilityLabel(category.title)
    }

    required init?(coder: NSCoder) { nil }

    /// The label's advance plus the padding on each side, rounded up to a Retina pixel.
    var chipWidth: CGFloat { Self.naturalWidth(advance: label.advance) }

    static func naturalWidth(title: String) -> CGFloat {
        naturalWidth(advance: LauncherCategoryChipLabelView(title: title).advance)
    }

    private static func naturalWidth(advance: CGFloat) -> CGFloat {
        let padding = LauncherLiquidGlassMetrics.categoryChipHorizontalPadding
        return ((advance + padding * 2) * 2).rounded(.up) / 2
    }

    var titleBaseline: CGFloat { label.baseline }
    var currentInk: (fill: NSColor, label: NSColor) { (fillColor, label.color) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fill.frame = bounds
        label.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    func apply(ink: LauncherCategoryChipInk, isActive: Bool) {
        state = isActive ? .on : .off
        setAccessibilityValue(isActive ? 1 : 0)
        setAccessibilitySelected(isActive)
        setAccessibilityHelp(isActive ? "Show all results" : "Show only \(category.title)")
        fillColor = ink.fill
        updateFill()
        LauncherInkBlend.apply(ink.fillBlend, to: fill)
        label.color = ink.label
        LauncherInkBlend.apply(ink.labelBlend, to: label)
    }

    private func updateFill() {
        var color = NSColor.clear.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { color = fillColor.cgColor }
        fill.layer?.backgroundColor = color
    }
}

/// Draws a chip's title with its cap height centered in the chip, which is where the reference interface's
/// letters sit; centering the line box puts them half a point low. Drawing the line directly
/// avoids a text field's own insets moving it off that baseline.
private final class LauncherCategoryChipLabelView: NSView {
    private let line: CTLine
    let advance: CGFloat
    private let font = NSFont.systemFont(ofSize: LauncherLiquidGlassMetrics.categoryChipFontSize)
    var color: NSColor = .labelColor { didSet { needsDisplay = true } }

    init(title: String) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: attributes))
        advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Measured down from the chip's top edge.
    var baseline: CGFloat {
        (bounds.height + font.capHeight) / 2
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(color.cgColor)
        context.textMatrix = .identity
        context.translateBy(x: (bounds.width - advance) / 2, y: baseline)
        context.scaleBy(x: 1, y: -1)
        CTLineDraw(line, context)
    }
}
