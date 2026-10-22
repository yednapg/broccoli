@preconcurrency import AppKit
import BroccoliCore

/// The Tab hint's phrase and keycap ink, with the blend each composites with over the band.
struct LauncherTabHintInk: Equatable {
    let text: NSColor
    let textBlend: LauncherInkBlend?
    let keycapFill: NSColor
    let keycapFillBlend: LauncherInkBlend?
    let keycapLabel: NSColor
    let keycapLabelBlend: LauncherInkBlend?
}

/// The reference interface says what Tab does at the trailing end of the selected row. Broccoli's Tab enters
/// the highlighted mode result, so a row Tab acts on names the search it opens.
enum LauncherTabHint {
    static func phrase(for entry: SearchEntry) -> String? {
        LauncherModeController.modeEnteredByTab(on: entry)?.searchTitle
    }

    /// VoiceOver hears the hint as part of the row's help, not as an element of its own.
    static func accessibilityHelp(subtitle: String, phrase: String?) -> String {
        guard let phrase, let first = phrase.first else { return subtitle }
        let hint = "Press Tab to \(first.lowercased())\(phrase.dropFirst())"
        return subtitle.isEmpty ? hint : "\(subtitle). \(hint)"
    }
}

/// The phrase followed by a “tab” keycap, as the reference interface draws it. The view is exactly the
/// keycap's height, so centering it on the row centers the keycap on the band.
@MainActor
final class LauncherTabHintView: NSView {
    private static let phraseFont = NSFont.systemFont(ofSize: LauncherLiquidGlassMetrics.tabHintFontSize)
    private static let keycapFont = NSFont.systemFont(
        ofSize: LauncherLiquidGlassMetrics.tabHintKeycapFontSize,
        weight: LauncherLiquidGlassMetrics.tabHintKeycapFontWeight
    )

    private let phraseView = LauncherTabHintLineView(font: phraseFont, alignment: .trailing)
    private let keycap = NSView()
    private let keycapLabel = LauncherTabHintLineView(font: keycapFont, alignment: .center)
    private var keycapFillColor: NSColor = .clear
    private(set) var ink: LauncherTabHintInk?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        keycap.wantsLayer = true
        keycap.layer?.cornerRadius = LauncherLiquidGlassMetrics.tabHintKeycapCornerRadius
        keycap.layer?.cornerCurve = .circular
        keycapLabel.text = LauncherLiquidGlassMetrics.tabHintKeycapLabel
        addSubview(phraseView)
        addSubview(keycap)
        addSubview(keycapLabel, positioned: .above, relativeTo: keycap)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var phrase: String {
        get { phraseView.text }
        set {
            guard newValue != phraseView.text else { return }
            phraseView.text = newValue
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    static var keycapWidth: CGFloat {
        let advance = LauncherTabHintLineView.advance(of: LauncherLiquidGlassMetrics.tabHintKeycapLabel, font: keycapFont)
        return ((advance + LauncherLiquidGlassMetrics.tabHintKeycapHorizontalPadding * 2) * 2).rounded(.up) / 2
    }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: phraseView.advance + LauncherLiquidGlassMetrics.tabHintSpacing + Self.keycapWidth,
            height: LauncherLiquidGlassMetrics.tabHintKeycapHeight
        )
    }

    /// Measured down from the view's top edge.
    var baseline: CGFloat { bounds.height / 2 + LauncherLiquidGlassMetrics.tabHintBaselineOffset }
    var keycapFrame: NSRect { keycap.frame }
    var phraseFrame: NSRect { phraseView.frame }

    override func layout() {
        super.layout()
        let width = Self.keycapWidth
        let height = LauncherLiquidGlassMetrics.tabHintKeycapHeight
        keycap.frame = NSRect(x: bounds.width - width, y: (bounds.height - height) / 2, width: width, height: height)
        keycapLabel.frame = keycap.frame
        keycapLabel.baseline = baseline - keycap.frame.minY
        phraseView.frame = NSRect(
            x: 0, y: 0,
            width: max(0, keycap.frame.minX - LauncherLiquidGlassMetrics.tabHintSpacing),
            height: bounds.height
        )
        phraseView.baseline = baseline
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateKeycapFill()
    }

    func apply(_ ink: LauncherTabHintInk) {
        guard ink != self.ink else { return }
        self.ink = ink
        phraseView.color = ink.text
        LauncherInkBlend.apply(ink.textBlend, to: phraseView)
        keycapFillColor = ink.keycapFill
        updateKeycapFill()
        LauncherInkBlend.apply(ink.keycapFillBlend, to: keycap)
        keycapLabel.color = ink.keycapLabel
        LauncherInkBlend.apply(ink.keycapLabelBlend, to: keycapLabel)
    }

    private func updateKeycapFill() {
        var color = NSColor.clear.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { color = keycapFillColor.cgColor }
        keycap.layer?.backgroundColor = color
    }
}

/// One line drawn on an explicit baseline, so a text field's own insets cannot move it.
private final class LauncherTabHintLineView: NSView {
    enum Alignment { case trailing, center }

    private let font: NSFont
    private let alignment: Alignment
    private var line: CTLine?
    private(set) var advance: CGFloat = 0
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            line = CTLineCreateWithAttributedString(Self.attributed(text, font: font))
            advance = line.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) } ?? 0
            needsDisplay = true
        }
    }
    var color: NSColor = .labelColor { didSet { needsDisplay = true } }
    /// Measured down from the view's top edge.
    var baseline: CGFloat = 0 { didSet { if baseline != oldValue { needsDisplay = true } } }

    init(font: NSFont, alignment: Alignment) {
        self.font = font
        self.alignment = alignment
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    static func advance(of text: String, font: NSFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(text, font: font)), nil, nil, nil))
    }

    private static func attributed(_ text: String, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let line, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(color.cgColor)
        context.textMatrix = .identity
        let x = switch alignment {
        case .trailing: bounds.width - advance
        case .center: (bounds.width - advance) / 2
        }
        context.translateBy(x: x, y: baseline)
        context.scaleBy(x: 1, y: -1)
        CTLineDraw(line, context)
    }
}
