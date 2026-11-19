@preconcurrency import AppKit
import BroccoliCore
import Foundation
import Synchronization

private enum SearchFieldCommand {
    case up
    case down
    case execute
    case enterSelectedMode
    case reveal
    case preferences
    case executeIndex(Int)
    /// Escape. It may only narrow back out of a filter or a mode.
    case cancel
    case dismiss
    case cycleCategory(forward: Bool)
    case toggleFileTypes
}

/// Control-Tab and Control-Shift-Tab step through the category chips. Tab already enters
/// the highlighted mode, and Command with a digit runs a visible row.
enum LauncherCategoryShortcut {
    static let tabKeyCode: UInt16 = 48

    /// `true` to step forward, `false` back, or `nil` when the event is not the shortcut.
    static func direction(for event: NSEvent) -> Bool? {
        guard event.type == .keyDown, event.keyCode == tabKeyCode else { return nil }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch flags {
        case .control: return true
        case [.control, .shift]: return false
        default: return nil
        }
    }
}

enum LauncherNumericShortcut {
    /// Command-number shortcuts use the digit keys. Visible Results can be 10, but there is
    /// no tenth digit, so the badges and the key equivalents both stop at 9.
    static let maximum = 9

    static func limit(visibleResultCount: Int) -> Int {
        min(maximum, max(0, visibleResultCount))
    }

    static func row(for characters: String, visibleResultCount: Int) -> Int? {
        guard let number = Int(characters),
              (1...limit(visibleResultCount: visibleResultCount)).contains(number) else { return nil }
        return number - 1
    }

    static func label(forRow row: Int, visibleResultCount: Int) -> String? {
        guard (0..<limit(visibleResultCount: visibleResultCount)).contains(row) else { return nil }
        return "⌘\(row + 1)"
    }

    /// The wheel can leave partial rows at either edge. Those rows get no shortcut.
    static func fullyVisibleRows(offset: CGFloat, pitch: CGFloat, count: Int) -> Range<Int> {
        guard pitch > 0, count > 0 else { return 0..<0 }
        let first = max(0, Int(ceil((offset - 0.5) / pitch)))
        let end = max(first, Int(floor((offset + 0.5) / pitch)) + count)
        return first..<end
    }
}

/// Holding an arrow walks the list. The gap is only wide enough to stop the fastest
/// system repeat from skipping rows; a normal hold keeps the user's key-repeat pace.
struct LauncherArrowRepeatGate {
    private(set) var lastMove: ContinuousClock.Instant?
    var interval: Duration = .milliseconds(40)

    @MainActor
    static func isRepeatingKeyEvent(_ event: NSEvent?) -> Bool {
        event?.type == .keyDown && event?.isARepeat == true
    }

    mutating func allow(isRepeat: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        if !isRepeat {
            lastMove = now
            return true
        }
        if let lastMove, lastMove.duration(to: now) < interval {
            return false
        }
        lastMove = now
        return true
    }
}

enum LauncherSelection {
    static func nextRow(
        currentRow: Int,
        movingUp: Bool,
        results: [RankedResult]
    ) -> Int? {
        let selectable = results.indices.filter { results[$0].entry.kind != .status }
        guard !selectable.isEmpty else { return nil }
        if currentRow < 0 { return movingUp ? selectable.last : selectable.first }
        return movingUp
            ? selectable.last(where: { $0 < currentRow })
            : selectable.first(where: { $0 > currentRow })
    }

    static func preferredRow(
        preservingEntryID entryID: String?,
        in results: [RankedResult]
    ) -> Int? {
        if let entryID,
           let retainedRow = results.firstIndex(where: {
               $0.entry.id == entryID && $0.entry.kind != .status
           }) {
            return retainedRow
        }
        return results.firstIndex(where: { $0.entry.kind != .status })
    }
}

/// Frame calculations are intentionally independent from AppKit window mutation so the
/// launcher's screen position contract can be regression-tested. Result changes may alter
/// only the bottom edge; the top edge is invariant until the user reopens or repositions the
/// launcher.
enum LauncherPanelGeometry {
    /// A panel whose center is this close to the visible frame's center opens and settles
    /// centered, so a drag that ends near the middle does not leave it a few points off.
    static let horizontalCenterSnapDistance: CGFloat = 20

    static func resizing(_ frame: NSRect, toHeight height: CGFloat) -> NSRect {
        let height = max(0, height)
        return NSRect(
            x: frame.minX,
            y: frame.maxY - height,
            width: frame.width,
            height: height
        )
    }

    static func positionedFrame(
        in visibleFrame: NSRect,
        preferredWidth: CGFloat,
        height: CGFloat,
        originX: CGFloat,
        originY: CGFloat
    ) -> NSRect {
        let width = min(preferredWidth, max(0, visibleFrame.width - 80))
        let height = max(0, height)
        let availableWidth = max(0, visibleFrame.width - width)
        let x = visibleFrame.minX + originX * availableWidth
        let topInset = originY * visibleFrame.height
        let frame = NSRect(
            x: x,
            y: visibleFrame.maxY - height - topInset,
            width: width,
            height: height
        )
        return clamped(snappedToHorizontalCenter(frame, in: visibleFrame), to: visibleFrame)
    }

    static func snappedToHorizontalCenter(_ frame: NSRect, in visibleFrame: NSRect) -> NSRect {
        guard abs(frame.midX - visibleFrame.midX) <= horizontalCenterSnapDistance else { return frame }
        var frame = frame
        frame.origin.x = visibleFrame.midX - frame.width / 2
        return frame
    }

    /// Keeps the panel inside `visibleFrame` without changing its size. A panel taller than
    /// the visible frame stays top-aligned so the search field remains reachable.
    static func clamped(_ frame: NSRect, to visibleFrame: NSRect) -> NSRect {
        var frame = frame
        if frame.maxX > visibleFrame.maxX {
            frame.origin.x = visibleFrame.maxX - frame.width
        }
        if frame.minX < visibleFrame.minX {
            frame.origin.x = visibleFrame.minX
        }
        if frame.maxY > visibleFrame.maxY {
            frame.origin.y = visibleFrame.maxY - frame.height
        }
        if frame.minY < visibleFrame.minY, frame.height <= visibleFrame.height {
            frame.origin.y = visibleFrame.minY
        }
        return frame
    }

    /// Remaining-width `x` (0 = leading, 0.5 = centered) and top-inset fraction `y`.
    static func normalizedOrigin(for frame: NSRect, in visibleFrame: NSRect) -> (x: CGFloat, y: CGFloat) {
        let availableWidth = visibleFrame.width - frame.width
        let x: CGFloat
        if availableWidth > 0 {
            x = (frame.minX - visibleFrame.minX) / availableWidth
        } else {
            x = CGFloat(LauncherAppearancePreferences.defaultOriginX)
        }
        let y = visibleFrame.height > 0
            ? (visibleFrame.maxY - frame.maxY) / visibleFrame.height
            : CGFloat(LauncherAppearancePreferences.defaultOriginY)
        return (min(1, max(0, x)), min(1, max(0, y)))
    }

    static func committedPlacement(
        frame: NSRect,
        visibleFrame: NSRect
    ) -> (frame: NSRect, originX: CGFloat, originY: CGFloat) {
        let frame = clamped(snappedToHorizontalCenter(frame, in: visibleFrame), to: visibleFrame)
        let origin = normalizedOrigin(for: frame, in: visibleFrame)
        return (frame, origin.x, origin.y)
    }

    /// Search typing and result-row clicks must keep their own mouse tracking.
    /// A category chip keeps its click; the gaps between chips are chrome.
    @MainActor
    static func isDraggableChrome(
        hitView: NSView?,
        searchField: NSView,
        resultsView: NSView
    ) -> Bool {
        guard let hitView else { return true }
        if hitView === searchField || hitView.isDescendant(of: searchField) { return false }
        if hitView === resultsView || hitView.isDescendant(of: resultsView) { return false }
        if hitView is LauncherCategoryChipButton { return false }
        return true
    }
}

/// Every launcher design uses one native AppKit search field so its magnifier, query,
/// placeholder, clear button, and accessibility semantics cannot drift between themes.
/// The metrics scale as one optical unit: changing a theme's query size also changes the
/// symbol canvas and cancel control while retaining the same compact icon-to-text rhythm.
@MainActor
struct LauncherSearchMetrics: Equatable {
    // NSTextView rounds its inset to whole points. A fractional allowance moves the
    // editor and placeholder onto different pixels on a 1x display.
    static let sharedEmptyInsertionPointLeadingGap: CGFloat = 2
    /// The reference interface gives the search glyph nearly the same optical height as its query text.
    /// SF Symbols include transparent side bearings. A 34-point drawing box produces a
    /// roughly 29-point visible magnifier, matching the reference interface's optical scale beside 26-point
    /// type. A 10-point box gap resolves to approximately 15 visible points, eliminating
    /// the detached icon-to-query spacing visible in the previous build.
    static let native = LauncherSearchMetrics(fontSize: 26)
    static let figmaLiquidGlass = LauncherSearchMetrics(
        fontSize: LauncherLiquidGlassMetrics.searchFontSize,
        symbolSize: LauncherLiquidGlassMetrics.searchSymbolSize,
        symbolPointSize: LauncherLiquidGlassMetrics.searchSymbolPointSize,
        symbolTextGap: LauncherLiquidGlassMetrics.searchSymbolTextGap,
        textLeadingCompensation: LauncherLiquidGlassMetrics.searchTextHorizontalOffset,
        symbolDrawingScale: LauncherLiquidGlassMetrics.searchSymbolDrawingScale,
        symbolDrawingVerticalScale: LauncherLiquidGlassMetrics.searchSymbolDrawingVerticalScale,
        symbolVerticalOffset: LauncherLiquidGlassMetrics.searchSymbolVerticalOffset,
        resultIconSize: LauncherLiquidGlassMetrics.searchResultIconSize,
        resultIconCenterInset: LauncherLiquidGlassMetrics.searchResultIconCenterInset,
        resultAccessoryVerticalOffset: LauncherLiquidGlassMetrics.searchResultAccessoryVerticalOffset,
        completionHighlightHeight: LauncherLiquidGlassMetrics.searchCompletionHighlightHeight,
        completionHighlightCornerRadius: LauncherLiquidGlassMetrics.searchCompletionHighlightCornerRadius,
        completionHighlightTrailingPadding: LauncherLiquidGlassMetrics.searchCompletionHighlightTrailingPadding
    )
    static let figmaMinimal = LauncherSearchMetrics(
        fontSize: LauncherMinimalMetrics.searchFontSize,
        fontWeight: LauncherMinimalMetrics.searchFontWeight,
        symbolSize: 0,
        symbolPointSize: 0,
        symbolTextGap: LauncherMinimalMetrics.searchSymbolTextGap,
        textLeadingCompensation: LauncherMinimalMetrics.nativeTextLeadingCompensation,
        queryLeadingInset: LauncherMinimalMetrics.queryLeadingInset,
        cancelTrailingInset: 0,
        symbolDrawingScale: LauncherMinimalMetrics.searchSymbolDrawingScale,
        symbolDrawingVerticalScale: LauncherMinimalMetrics.searchSymbolDrawingVerticalScale,
        centersCaret: true
    )

    let fontSize: CGFloat
    let fontWeight: NSFont.Weight
    let symbolSize: CGFloat
    let symbolPointSize: CGFloat
    let symbolTextGap: CGFloat
    let textLeadingCompensation: CGFloat
    /// Leading inset of the query when the field has no magnifier and no scope token.
    let queryLeadingInset: CGFloat
    let cancelTrailingInset: CGFloat
    let emptyInsertionPointLeadingGap: CGFloat
    let symbolDrawingScale: CGFloat
    let symbolDrawingVerticalScale: CGFloat
    /// Positive in the flipped field: moves the magnifier down from the line-box center.
    let symbolVerticalOffset: CGFloat
    /// Centers the caret, which runs from the font's ascender to its descender, instead of
    /// the rounded-up line box. The caret is drawn from the top of that box, so centering
    /// the box leaves the caret high.
    let centersCaret: Bool
    /// Side of the selected result's icon at the field's trailing end. Zero means the field
    /// never shows one, and the query runs up to the clear button.
    let resultIconSize: CGFloat
    /// Distance from the clear button's trailing edge to the trailing icon's center.
    let resultIconCenterInset: CGFloat
    /// Positive in the flipped field: moves the trailing icon and the completion highlight
    /// down from the field's center.
    let resultAccessoryVerticalOffset: CGFloat
    let completionHighlightHeight: CGFloat
    let completionHighlightCornerRadius: CGFloat
    let completionHighlightTrailingPadding: CGFloat

    init(
        fontSize: CGFloat,
        fontWeight: NSFont.Weight = .regular,
        symbolSize: CGFloat? = nil,
        symbolPointSize: CGFloat? = nil,
        symbolTextGap: CGFloat = 10,
        textLeadingCompensation: CGFloat = 0,
        queryLeadingInset: CGFloat = 0,
        cancelTrailingInset: CGFloat = 2,
        symbolDrawingScale: CGFloat = 1,
        symbolDrawingVerticalScale: CGFloat = 1,
        symbolVerticalOffset: CGFloat = 0,
        centersCaret: Bool = false,
        resultIconSize: CGFloat = 0,
        resultIconCenterInset: CGFloat = 0,
        resultAccessoryVerticalOffset: CGFloat = 0,
        completionHighlightHeight: CGFloat = 0,
        completionHighlightCornerRadius: CGFloat = 0,
        completionHighlightTrailingPadding: CGFloat = 0
    ) {
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.symbolSize = symbolSize ?? fontSize + 8
        self.symbolPointSize = symbolPointSize ?? (symbolSize ?? fontSize + 8) - 2
        self.symbolTextGap = symbolTextGap
        self.textLeadingCompensation = textLeadingCompensation
        self.queryLeadingInset = queryLeadingInset
        self.cancelTrailingInset = cancelTrailingInset
        self.emptyInsertionPointLeadingGap = Self.sharedEmptyInsertionPointLeadingGap
        self.symbolDrawingScale = symbolDrawingScale
        self.symbolDrawingVerticalScale = symbolDrawingVerticalScale
        self.symbolVerticalOffset = symbolVerticalOffset
        self.centersCaret = centersCaret
        self.resultIconSize = resultIconSize
        self.resultIconCenterInset = resultIconCenterInset
        self.resultAccessoryVerticalOffset = resultAccessoryVerticalOffset
        self.completionHighlightHeight = completionHighlightHeight
        self.completionHighlightCornerRadius = completionHighlightCornerRadius
        self.completionHighlightTrailingPadding = completionHighlightTrailingPadding
    }

    var cancelSize: CGFloat { min(20, max(16, fontSize * 0.7)) }
    var font: NSFont { .systemFont(ofSize: fontSize, weight: fontWeight) }
}

/// Composites a view's ink by adding it to what is beneath it or subtracting it, as
/// SwiftUI's `.plusLighter` and `.plusDarker` do, so neutral ink takes its hue from the
/// surface instead of imposing one.
///
/// The raw values are Core Animation's compositing filter names. They are undocumented;
/// Core Image's public blend filters are ignored as a layer's `compositingFilter`.
enum LauncherInkBlend: String {
    case plusLighter = "plusL"
    case plusDarker = "plusD"

    @MainActor
    static func apply(_ blend: LauncherInkBlend?, to view: NSView) {
        if let blend {
            view.wantsLayer = true
            view.layer?.compositingFilter = blend.rawValue
        } else if view.layer?.compositingFilter != nil {
            view.layer?.compositingFilter = nil
        }
    }

    @MainActor
    static func applied(to view: NSView) -> LauncherInkBlend? {
        (view.layer?.compositingFilter as? String).flatMap(LauncherInkBlend.init(rawValue:))
    }
}

/// The completion's highlight and letters. Both draw inside the blended search field, so
/// they take its blend: lifts in Dark, subtractions in Light.
struct LauncherSearchCompletionInk: Equatable {
    let highlight: NSColor
    let text: NSColor
}

/// Draws the shared horizontal header rule as actual one-point ink, without rotating or
/// resampling a layer and softening the endpoints on Retina.
@MainActor
final class LauncherHeaderSeparatorView: NSView {
    var color: NSColor = .clear { didSet { needsDisplay = true } }
    var lineThickness: CGFloat = 1 { didSet { needsDisplay = true } }
    var angleDegrees: CGFloat = 0 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 0, bounds.height > 0, color.alphaComponent > 0 else { return }
        let halfLine = lineThickness / 2
        let rise = abs(tan(angleDegrees * .pi / 180) * bounds.width)
        let leftY = min(bounds.height - halfLine, halfLine + rise)
        let rightY = halfLine
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: leftY))
        path.line(to: NSPoint(x: bounds.width, y: rightY))
        path.lineWidth = lineThickness
        color.setStroke()
        path.stroke()
    }
}

@MainActor
struct LauncherSearchGeometry {
    /// Space between the fixed magnifier and the scope token that follows it.
    static let leadingAccessoryTextGap: CGFloat = 10

    let bounds: NSRect
    var metrics: LauncherSearchMetrics = .native
    /// Width of a scope token drawn after the magnifier. Every mode uses this slot.
    var leadingAccessoryWidth: CGFloat = 0

    /// The magnifier stays on the field's leading edge. A scope token, when present,
    /// sits after it, and the query follows the token.
    func leadingAccessoryRect(height: CGFloat) -> NSRect {
        NSRect(
            x: metrics.symbolSize > 0
                ? searchButtonRect.maxX + Self.leadingAccessoryTextGap
                : bounds.minX + metrics.queryLeadingInset,
            y: bounds.midY - height / 2,
            width: leadingAccessoryWidth,
            height: height
        )
    }

    var searchButtonRect: NSRect {
        NSRect(
            x: bounds.minX,
            y: bounds.midY - metrics.symbolSize / 2 + metrics.symbolVerticalOffset,
            width: metrics.symbolSize,
            height: metrics.symbolSize
        )
    }

    var cancelButtonRect: NSRect {
        NSRect(
            x: bounds.maxX - metrics.cancelTrailingInset - metrics.cancelSize,
            y: bounds.midY - metrics.cancelSize / 2,
            width: metrics.cancelSize,
            height: metrics.cancelSize
        )
    }

    /// The selected result's icon, centered a fixed distance inside the clear button's
    /// trailing edge. A field that can show one keeps the query clear of it even while the
    /// clear button shows, so the text never reflows as the selection changes.
    var resultIconRect: NSRect? {
        guard metrics.resultIconSize > 0 else { return nil }
        let side = metrics.resultIconSize
        let centerX = bounds.maxX - metrics.cancelTrailingInset - metrics.resultIconCenterInset
        return NSRect(
            x: centerX - side / 2,
            y: bounds.midY - side / 2 + metrics.resultAccessoryVerticalOffset,
            width: side,
            height: side
        )
    }

    /// The completion highlight's vertical band.
    var completionHighlightBand: (minY: CGFloat, height: CGFloat) {
        let height = metrics.completionHighlightHeight
        return (bounds.midY - height / 2 + metrics.resultAccessoryVerticalOffset, height)
    }

    var searchTextRect: NSRect {
        let leadingAnchor = leadingAccessoryWidth > 0
            ? leadingAccessoryRect(height: 0).maxX
            : searchButtonRect.maxX
        let gap = metrics.symbolSize > 0 || leadingAccessoryWidth > 0
            ? metrics.symbolTextGap + metrics.textLeadingCompensation
            : metrics.queryLeadingInset
        let leading = leadingAnchor + gap
        let trailing = min(cancelButtonRect.minX, resultIconRect?.minX ?? .infinity) - 10
        let font = metrics.font
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let textRectHeight = min(bounds.height, lineHeight)
        // Rounded to a Retina pixel, as the field's own editor rect is, so the caret's top
        // edge stays sharp and does not move between layouts.
        let top = metrics.centersCaret
            ? ((bounds.midY - min(textRectHeight, font.ascender - font.descender) / 2) * 2).rounded() / 2
            : bounds.midY - textRectHeight / 2
        return NSRect(
            x: leading,
            y: top,
            width: max(0, trailing - leading),
            height: textRectHeight
        )
    }
}

final class LauncherNativeSearchFieldCell: NSSearchFieldCell {
    var searchMetrics: LauncherSearchMetrics = .native
    var leadingAccessoryWidth: CGFloat = 0
    var reservedStatusWidth: CGFloat = 0
    /// The selected result's icon replaces the clear button, which then tracks no clicks.
    var showsResultIcon = false

    func geometry(forBounds rect: NSRect) -> LauncherSearchGeometry {
        LauncherSearchGeometry(
            bounds: rect,
            metrics: searchMetrics,
            leadingAccessoryWidth: leadingAccessoryWidth
        )
    }

    func editorRect(forBounds rect: NSRect, isEmpty _: Bool) -> NSRect {
        let textRect = searchTextRect(forBounds: rect)
        // The empty caret and the typed query share this gap. Shifting the editor again
        // after text entry pulled the query back toward the magnifier and the scope token.
        let leadingAllowance = searchMetrics.emptyInsertionPointLeadingGap
        return NSRect(
            x: textRect.minX - leadingAllowance,
            y: textRect.minY,
            width: textRect.width + leadingAllowance,
            height: textRect.height
        )
    }

    func configureFieldEditor(_ text: NSText, isEmpty _: Bool) {
        guard let editor = text as? NSTextView else { return }
        // AppKit restores the shared field editor's default five-point fragment padding when
        // the results panel collapses after the final backspace. Reapply the search geometry
        // after every native edit/select pass so the caret cannot move into the placeholder.
        editor.usesAdaptiveColorMappingForDarkAppearance = false
        if !editor.hasMarkedText(), editor.font != searchMetrics.font { editor.font = searchMetrics.font }
        if editor.textContainer?.lineFragmentPadding != 0 {
            editor.textContainer?.lineFragmentPadding = 0
        }
        let inset = NSSize(
            width: searchMetrics.emptyInsertionPointLeadingGap,
            height: 0
        )
        if editor.textContainerInset != inset { editor.textContainerInset = inset }
    }

    func synchronizeEditorGeometry(_ text: NSText, in control: NSView) {
        guard let editor = text as? NSTextView, !editor.hasMarkedText(),
              let clip = editor.superview as? NSClipView, let parent = clip.superview else { return }
        // AppKit may restore the shared editor's native padding after the edit callback.
        // Restore its text origin together with its viewport on every layout pass.
        configureFieldEditor(editor, isEmpty: editor.string.isEmpty)
        let rect = parent.backingAlignedRect(
            control.convert(editorRect(forBounds: control.bounds, isEmpty: editor.string.isEmpty), to: parent),
            options: .alignAllEdgesNearest)
        if clip.frame != rect { clip.frame = rect }
        // A shared field editor remains horizontally resizable after a long query.
        // Without a viewport-sized minimum, TextKit shrinks it again after layout and
        // NSClipView compensates with a negative scroll origin, shifting the caret.
        editor.minSize = rect.size
        let textWidth = (editor.string as NSString).size(withAttributes: [.font: searchMetrics.font]).width
        let width = textWidth <= rect.width ? rect.width : max(rect.width, editor.frame.width)
        let editorFrame = NSRect(origin: .zero, size: NSSize(width: width, height: rect.height))
        if editor.frame != editorFrame { editor.frame = editorFrame }
        if textWidth <= rect.width || clip.bounds.origin.x < 0 {
            clip.bounds.origin.x = 0
        }
        if clip.bounds.origin.y != 0 {
            clip.bounds.origin.y = 0
        }
    }

    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        var result = geometry(forBounds: rect).searchTextRect
        result.size.width = max(0, result.width - reservedStatusWidth)
        return result
    }

    override func searchButtonRect(forBounds rect: NSRect) -> NSRect {
        geometry(forBounds: rect).searchButtonRect
    }

    override func cancelButtonRect(forBounds rect: NSRect) -> NSRect {
        showsResultIcon ? .zero : geometry(forBounds: rect).cancelButtonRect
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        searchTextRect(forBounds: rect)
    }

    override func edit(
        withFrame aRect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        event: NSEvent?
    ) {
        let isEmpty = textObj.string.isEmpty
        super.edit(
            withFrame: editorRect(forBounds: aRect, isEmpty: isEmpty),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            event: event
        )
        configureFieldEditor(textObj, isEmpty: isEmpty)
        synchronizeEditorGeometry(textObj, in: controlView)
    }

    override func select(
        withFrame aRect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        let isEmpty = textObj.string.isEmpty
        super.select(
            withFrame: editorRect(forBounds: aRect, isEmpty: isEmpty),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
        configureFieldEditor(textObj, isEmpty: isEmpty)
        synchronizeEditorGeometry(textObj, in: controlView)
    }
}

private final class LauncherSearchPlaceholderView: NSTextView {
    var attributedString: NSAttributedString {
        get { textStorage?.copy() as? NSAttributedString ?? NSAttributedString() }
        set { applyAttributedString(newValue) }
    }

    override init(frame frameRect: NSRect) {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: frameRect.size)
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        super.init(frame: frameRect, textContainer: container)
        configurePlaceholderLayout()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configurePlaceholderLayout()
    }

    private func configurePlaceholderLayout() {
        drawsBackground = false
        isEditable = false
        isSelectable = false
        isRichText = false
        importsGraphics = false
        isHorizontallyResizable = false
        isVerticallyResizable = false
        usesAdaptiveColorMappingForDarkAppearance = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = true
    }

    /// `isRichText = false` paints `textColor`, not attributed foreground. The magnifier is
    /// already a baked device-ink bitmap; this view must use that same color as its only ink.
    private func applyAttributedString(_ string: NSAttributedString) {
        textStorage?.setAttributedString(string)
        guard string.length > 0 else {
            textColor = .clear
            return
        }
        if let font = string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
            self.font = font
        }
        if let color = string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor {
            textColor = color
            typingAttributes[.foregroundColor] = color
        }
        needsDisplay = true
    }

    override var allowsVibrancy: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The scope shown after the fixed magnifier for every launcher mode. The label keeps its
/// intrinsic size and Auto Layout centers it, so the title is optically centered in the
/// pill at any font metrics; the pill's width follows the title.
final class LauncherSearchScopeTokenView: NSView {
    static let height: CGFloat = 26
    static let horizontalPadding: CGFloat = 10
    static let cornerRadius: CGFloat = 8

    private let label = NSTextField(labelWithString: "")
    var onPress: ((LauncherSearchScopeTokenView) -> Void)? {
        didSet {
            setAccessibilityElement(onPress != nil)
            setAccessibilityRole(.menuButton)
            setAccessibilityLabel("File Search Types")
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.setAccessibilityElement(false)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    var title: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            invalidateIntrinsicContentSize()
        }
    }

    var titleFrame: NSRect { label.alignmentRect(forFrame: label.frame) }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: ceil(label.intrinsicContentSize.width) + Self.horizontalPadding * 2,
            height: Self.height
        )
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        onPress != nil && super.hitTest(point) != nil ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onPress?(self)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress(self)
        return true
    }
}

/// Draws the search field's magnifier and clear button in a layer of their own, so that ink
/// can take a blend the typed query and caret do not. The field's button cells stay
/// transparent and keep tracking clicks.
private final class LauncherSearchAccessoryInkView: NSView {
    weak var field: NSSearchField?
    var showsCancelButton = false {
        didSet { if showsCancelButton != oldValue { needsDisplay = true } }
    }
    /// Draws the images' shapes in this color instead of their own.
    var tint: NSColor? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { field?.isFlipped ?? true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let field, let cell = field.cell as? NSSearchFieldCell else { return }
        drawImage(of: cell.searchButtonCell, in: cell.searchButtonRect(forBounds: field.bounds))
        if showsCancelButton {
            drawImage(of: cell.cancelButtonCell, in: cell.cancelButtonRect(forBounds: field.bounds))
        }
    }

    private func drawImage(of button: NSButtonCell?, in rect: NSRect) {
        guard let button, let image = button.image, rect.width > 0, rect.height > 0 else { return }
        guard let tint, let context = NSGraphicsContext.current?.cgContext else {
            button.drawImage(image, withFrame: rect, in: self)
            return
        }
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        button.drawImage(image, withFrame: rect, in: self)
        tint.setFill()
        rect.fill(using: .sourceIn)
        context.endTransparencyLayer()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Caps the blended placeholder, magnifier, and clear button: the same glyphs in an opaque
/// gray, composited with darken, so each channel of the ink beneath stops at that gray and
/// glyph-free areas stay untouched. It sits above the search field as a sibling. Inside a
/// field whose own layer blends, it would darken only the field's ink, not the glass.
private final class LauncherSearchInkCeilingView: NSView {
    /// Core Animation's darken compositing filter; like `LauncherInkBlend`, an undocumented
    /// name. An unknown name composites normally, which would paint opaque gray glyphs.
    static let compositingFilter = "darkenBlendMode"

    weak var field: NSSearchField? {
        didSet { accessories.field = field }
    }
    let placeholder = LauncherSearchPlaceholderView(frame: .zero)
    let accessories = LauncherSearchAccessoryInkView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.compositingFilter = Self.compositingFilter
        addSubview(accessories)
        addSubview(placeholder, positioned: .above, relativeTo: accessories)
        setAccessibilityElement(false)
        placeholder.setAccessibilityElement(false)
        accessories.setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { field?.isFlipped ?? true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }
    /// Edge constraints align alignment rects. Sharing the field's insets makes the frames,
    /// and so every glyph, coincide with the field's.
    override var alignmentRectInsets: NSEdgeInsets { field?.alignmentRectInsets ?? NSEdgeInsetsZero }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The selected result's title completion: a rounded highlight from the caret, and the rest
/// of the title on the query's baseline. It sits inside the search field, whose blend
/// composites both onto the glass. The letters add to the highlight beneath them, so the
/// two stack the way the reference interface's do.
private final class LauncherSearchCompletionView: NSView {
    struct Layout: Equatable {
        var text: String
        var font: NSFont
        /// The first letter's origin on the baseline.
        var origin: NSPoint
        var maximumTextWidth: CGFloat
        var highlight: NSRect
        var cornerRadius: CGFloat
    }

    var layout: Layout? {
        didSet { if layout != oldValue { needsDisplay = true } }
    }
    var ink: LauncherSearchCompletionInk? {
        didSet { if ink != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    static func line(_ text: String, font: NSFont, color: NSColor, maximumWidth: CGFloat) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        guard CTLineGetTypographicBounds(line, nil, nil, nil) > maximumWidth else { return line }
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        return CTLineCreateTruncatedLine(line, Double(maximumWidth), .end, ellipsis) ?? line
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout, let ink, let context = NSGraphicsContext.current?.cgContext else { return }
        ink.highlight.setFill()
        NSBezierPath(
            roundedRect: layout.highlight,
            xRadius: layout.cornerRadius,
            yRadius: layout.cornerRadius
        ).fill()
        let line = Self.line(layout.text, font: layout.font, color: ink.text, maximumWidth: layout.maximumTextWidth)
        context.saveGState()
        // Glyphs drawn straight through a blend mode lose their antialiasing. Draw them
        // normally into a layer, and add that layer to the highlight.
        context.setBlendMode(.plusLighter)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setBlendMode(.normal)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = layout.origin
        CTLineDraw(line, context)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The selected result's icon at the search field's trailing end. Like the ink ceiling, it
/// sits above the field as a sibling: inside the field, its blend would wash out full-color
/// artwork. It is decorative; the selected row already announces the result.
private final class LauncherSearchResultIconView: NSView {
    weak var field: NSSearchField?
    var image: NSImage? {
        didSet { if image !== oldValue { needsDisplay = true } }
    }
    var iconRect: NSRect = .zero {
        didSet { if iconRect != oldValue { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { field?.isFlipped ?? true }
    override var isOpaque: Bool { false }
    override var allowsVibrancy: Bool { false }
    override var alignmentRectInsets: NSEdgeInsets { field?.alignmentRectInsets ?? NSEdgeInsetsZero }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, !iconRect.isEmpty else { return }
        image.draw(
            in: iconRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The selected result as the search field shows it: the icon at the trailing end and
/// the title the completion continues.
struct LauncherSearchFieldResult {
    let title: String
    let kind: SearchKind
    let icon: NSImage?
}

final class LauncherNativeSearchField: NSSearchField {
    /// Editing claims this nonactivating panel's keyboard focus without activating its app.
    override var needsPanelToBecomeKey: Bool {
        isEnabled && isEditable && super.acceptsFirstResponder
    }

    private let centeredPlaceholderView = LauncherSearchPlaceholderView(frame: .zero)
    private let accessoryInkView = LauncherSearchAccessoryInkView(frame: .zero)
    private let inkCeilingView = LauncherSearchInkCeilingView(frame: .zero)
    private(set) var accessoryInkCeiling: NSColor?
    private let inlineSuggestionView = LauncherSearchPlaceholderView(frame: .zero)
    private let completionView = LauncherSearchCompletionView(frame: .zero)
    private let resultIconView = LauncherSearchResultIconView(frame: .zero)
    private let scopeTokenView = LauncherSearchScopeTokenView(frame: .zero)
    private(set) var centeredPlaceholderAttributedString: NSAttributedString?
    private(set) var inlineSuggestionText: String?
    private var inlineSuggestionAccessibilityLabel: String?
    private var inlineSuggestionAllowsTruncation = true
    private var selectedResult: LauncherSearchFieldResult?
    private var lastEditedQuery = ""
    private(set) var suppressCompletion = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureCenteredPlaceholderView()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureCenteredPlaceholderView()
    }

    /// Called from the text-change callback, so placeholder visibility follows the query
    /// without overriding `stringValue`, which AppKit reads on every keystroke.
    func noteQueryChanged(isEditing: Bool = false) {
        let query = stringValue
        if !isEditing || query != lastEditedQuery {
            // A completion can replace the deleted letter on screen and hide the caret,
            // making a successful Backspace look like it did nothing.
            suppressCompletion = isEditing && query.count < lastEditedQuery.count
            lastEditedQuery = query
        }
        updateCenteredPlaceholderVisibility()
        needsLayout = true
    }

    var searchMetrics: LauncherSearchMetrics = .native {
        didSet {
            (cell as? LauncherNativeSearchFieldCell)?.searchMetrics = searchMetrics
            font = searchMetrics.font
            needsLayout = true
            needsDisplay = true
            accessoryInkView.needsDisplay = true
            inkCeilingView.accessories.needsDisplay = true
        }
    }

    /// The cell's magnifier and clear button draw only through the accessory ink layer.
    func installAccessoryImages() {
        let cell = cell as? NSSearchFieldCell
        cell?.searchButtonCell?.isTransparent = true
        cell?.cancelButtonCell?.isTransparent = true
        accessoryInkView.needsDisplay = true
        inkCeilingView.accessories.needsDisplay = true
    }

    override var isHidden: Bool {
        didSet {
            syncInkCeiling()
            layoutResultIcon()
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        // Both overlays sit above the field, outside its blend, and share its frame.
        let overlays: [NSView] = [inkCeilingView, resultIconView]
        guard inkCeilingView.superview !== superview || superview == nil else { return }
        overlays.forEach { $0.removeFromSuperview() }
        guard let superview else { return }
        var below: NSView = self
        for overlay in overlays {
            overlay.translatesAutoresizingMaskIntoConstraints = false
            superview.addSubview(overlay, positioned: .above, relativeTo: below)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: trailingAnchor),
                overlay.topAnchor.constraint(equalTo: topAnchor),
                overlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            below = overlay
        }
    }

    /// Mirrors the placeholder and accessories into the ceiling, in the ceiling's gray.
    private func syncInkCeiling() {
        inkCeilingView.isHidden = accessoryInkCeiling == nil || isHidden
        guard let ceiling = accessoryInkCeiling else { return }
        let placeholder = NSMutableAttributedString(
            attributedString: centeredPlaceholderAttributedString ?? NSAttributedString()
        )
        placeholder.addAttribute(
            .foregroundColor,
            value: ceiling,
            range: NSRange(location: 0, length: placeholder.length)
        )
        if !inkCeilingView.placeholder.attributedString.isEqual(to: placeholder) {
            inkCeilingView.placeholder.attributedString = placeholder
        }
        inkCeilingView.placeholder.isHidden = centeredPlaceholderView.isHidden
        inkCeilingView.placeholder.frame = centeredPlaceholderView.frame
        inkCeilingView.accessories.frame = bounds
        inkCeilingView.accessories.showsCancelButton = accessoryInkView.showsCancelButton
        if inkCeilingView.accessories.tint != ceiling {
            inkCeilingView.accessories.tint = ceiling
        }
    }

    /// The native placeholder changes baseline when AppKit installs its field editor. Store the
    /// launcher placeholder separately so the cell can draw it at one focus-independent center.
    func setCenteredPlaceholder(_ placeholder: NSAttributedString?) {
        centeredPlaceholderAttributedString = placeholder?.copy() as? NSAttributedString
        if let placeholder = centeredPlaceholderAttributedString {
            // NSSearchField can retain and redraw its last native placeholder after the shared
            // field editor is installed. Keep that native layout value, but make its ink clear;
            // the focus-independent child view below is the only visible placeholder.
            let nativePlaceholder = NSMutableAttributedString(attributedString: placeholder)
            nativePlaceholder.addAttribute(
                .foregroundColor,
                value: NSColor.clear,
                range: NSRange(location: 0, length: nativePlaceholder.length)
            )
            placeholderAttributedString = nativePlaceholder
        } else {
            // Nil restores NSSearchField's built-in "Search" prompt. An empty string
            // leaves the collapsed bar with only the caret.
            let blank = NSAttributedString(string: "")
            placeholderAttributedString = blank
            placeholderString = ""
        }
        centeredPlaceholderView.attributedString =
            centeredPlaceholderAttributedString ?? NSAttributedString()
        updateCenteredPlaceholderVisibility()
        needsLayout = true
    }

    private func configureCenteredPlaceholderView() {
        accessoryInkView.field = self
        inkCeilingView.field = self
        inkCeilingView.isHidden = true
        resultIconView.field = self
        resultIconView.isHidden = true
        addSubview(accessoryInkView, positioned: .above, relativeTo: nil)
        addSubview(centeredPlaceholderView, positioned: .above, relativeTo: accessoryInkView)
        addSubview(completionView, positioned: .above, relativeTo: centeredPlaceholderView)
        inlineSuggestionView.isHidden = true
        inlineSuggestionView.setAccessibilityRole(.staticText)
        addSubview(inlineSuggestionView, positioned: .above, relativeTo: completionView)
        scopeTokenView.isHidden = true
        addSubview(scopeTokenView, positioned: .above, relativeTo: inlineSuggestionView)
        // The shared field editor reports caret moves, selections, and marked text here.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editorSelectionDidChange(_:)),
            name: NSTextView.didChangeSelectionNotification,
            object: nil
        )
    }

    @objc private func editorSelectionDidChange(_ notification: Notification) {
        guard let editor = currentEditor(), notification.object as AnyObject? === editor else { return }
        layoutCompletion()
        // The editor updates its caret after reporting the change; the next layout pass
        // settles the caret against the completion again.
        needsLayout = true
    }

    /// Shows the selected result's icon and title completion, or clears them. The field
    /// shows them only while the query has text, and the completion only while the query
    /// is a prefix of the title and the caret rests at its end.
    func setSelectedResult(_ result: LauncherSearchFieldResult?) {
        selectedResult = result
        updateCenteredPlaceholderVisibility()
        layoutResultIcon()
        layoutCompletion()
    }

    func setCompletionInk(_ ink: LauncherSearchCompletionInk?) {
        completionView.ink = ink
        layoutCompletion()
    }

    private var showsResultIcon: Bool {
        searchMetrics.resultIconSize > 0
            && selectedResult?.icon != nil
            && LauncherSearchFieldAccessoryPolicy.hasVisibleQuery(stringValue)
    }

    /// Shows a scope token after the magnifier, or removes it. The magnifier stays put.
    /// The cell reserves the token's width, so the text, caret, placeholder, and inline
    /// suggestion follow the token through the shared search geometry.
    func setScope(_ title: String?, onPress: ((LauncherSearchScopeTokenView) -> Void)? = nil) {
        scopeTokenView.title = title ?? ""
        scopeTokenView.onPress = onPress
        scopeTokenView.isHidden = title == nil
        (cell as? LauncherNativeSearchFieldCell)?.leadingAccessoryWidth = searchGeometry.leadingAccessoryWidth
        needsLayout = true
        needsDisplay = true
        accessoryInkView.needsDisplay = true
        inkCeilingView.accessories.needsDisplay = true
    }

    func setInlineSuggestion(
        _ text: String?,
        color: NSColor,
        accessibilityLabel: String? = nil,
        allowsTruncation: Bool = true
    ) {
        inlineSuggestionText = text
        inlineSuggestionAccessibilityLabel = accessibilityLabel
        inlineSuggestionAllowsTruncation = allowsTruncation
        inlineSuggestionView.attributedString = NSAttributedString(
            string: text ?? "",
            attributes: [
                .font: searchMetrics.font,
                .foregroundColor: color,
            ]
        )
        inlineSuggestionView.setAccessibilityLabel(accessibilityLabel)
        inlineSuggestionView.isHidden = text == nil
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func accessibilityHelp() -> String? {
        let help = super.accessibilityHelp()
        // Inline statuses are not part of NSSearchField's editable accessibility value.
        // Keep them available both while visible and while composing marked text.
        guard let inlineSuggestionAccessibilityLabel else { return help }
        return [help, inlineSuggestionAccessibilityLabel].compactMap { $0 }.joined(separator: ". ")
    }

    /// Measure the entire editable query, even when AppKit has scrolled its editor.
    /// A clipped or partly visible answer must remain an ordinary selectable result.
    func canFitInlineSuggestion(_ text: String) -> Bool {
        LauncherInlineSuggestionLayout.fits(
            query: stringValue,
            suggestion: text,
            font: searchMetrics.font,
            availableWidth: searchTextBounds.width,
            textOriginX: searchTextBounds.minX
        )
    }

    private func updateCenteredPlaceholderVisibility() {
        let isEmpty = stringValue.isEmpty
        centeredPlaceholderView.isHidden = !isEmpty
            || centeredPlaceholderAttributedString == nil
            || !inlineSuggestionView.isHidden
            || (currentEditor() as? NSTextView)?.hasMarkedText() == true
        // NSSearchFieldCell shows its clear button only while the field has text. The
        // selected result's icon takes its place.
        let showsResultIcon = showsResultIcon
        (cell as? LauncherNativeSearchFieldCell)?.showsResultIcon = showsResultIcon
        accessoryInkView.showsCancelButton = !isEmpty && !showsResultIcon
        syncInkCeiling()
    }

    /// `field` blends everything the field draws, including the typed query and caret.
    /// `accessories` blends only the placeholder, magnifier, and clear button; it is not
    /// applied again inside a blended field. `accessoryCeiling` caps the blended placeholder,
    /// magnifier, and clear button at that color, channel by channel; `nil` leaves them
    /// uncapped.
    func setInkBlend(
        field: LauncherInkBlend?,
        accessories: LauncherInkBlend?,
        accessoryCeiling: NSColor? = nil
    ) {
        LauncherInkBlend.apply(field, to: self)
        let accessoryBlend = field == nil ? accessories : nil
        LauncherInkBlend.apply(accessoryBlend, to: centeredPlaceholderView)
        LauncherInkBlend.apply(accessoryBlend, to: accessoryInkView)
        accessoryInkCeiling = accessoryCeiling
        syncInkCeiling()
    }

    var placeholderInkBlend: LauncherInkBlend? { LauncherInkBlend.applied(to: centeredPlaceholderView) }
    var accessoryInkBlend: LauncherInkBlend? { LauncherInkBlend.applied(to: accessoryInkView) }
    /// The magnifier and clear button as drawn; the button cells themselves draw nothing.
    var accessoryInkLayerView: NSView { accessoryInkView }
    /// The darkened copy of the placeholder, magnifier, and clear button above the field.
    var accessoryInkCeilingView: NSView { inkCeilingView }
    var accessoryInkCeilingPlaceholder: NSAttributedString? {
        inkCeilingView.placeholder.isHidden ? nil : inkCeilingView.placeholder.attributedString
    }
    var accessoryInkCeilingShowsCancelButton: Bool { inkCeilingView.accessories.showsCancelButton }

    override func layout() {
        super.layout()
        updateStatusReservation()
        if let editor = currentEditor(), let cell = cell as? LauncherNativeSearchFieldCell {
            cell.synchronizeEditorGeometry(editor, in: self)
        }
        accessoryInkView.frame = bounds
        // Placeholder and live query now use the same TextKit layout engine. Keeping their
        // outer rectangles identical removes the baseline difference between direct string
        // drawing and NSTextView rendering.
        centeredPlaceholderView.frame = searchTextBounds
        syncInkCeiling()
        if !scopeTokenView.isHidden {
            scopeTokenView.frame = backingAlignedRect(
                searchGeometry.leadingAccessoryRect(height: LauncherSearchScopeTokenView.height),
                options: .alignAllEdgesNearest
            )
        }
        layoutInlineSuggestion()
        // An empty status occupies the same line as the prompt. Decide visibility
        // after laying it out so neither the prompt nor its ink-ceiling copy overlaps it.
        updateCenteredPlaceholderVisibility()
        layoutResultIcon()
        layoutCompletion()
    }

    private func layoutResultIcon() {
        let icon = showsResultIcon ? selectedResult?.icon : nil
        resultIconView.image = icon
        // Not pixel-aligned: the artwork is resampled to this size anyway, and rounding a
        // 32.5-point side would shrink it or move its center.
        resultIconView.iconRect = icon == nil ? .zero : searchGeometry.resultIconRect ?? .zero
        resultIconView.isHidden = icon == nil || isHidden
    }

    private func layoutCompletion() {
        completionView.frame = bounds
        completionView.layout = completionLayout()
        completionView.isHidden = completionView.layout == nil
        updateInsertionPointForCompletion()
    }

    /// The reference interface shows no caret beside its completion. The field editor draws its caret with
    /// an `NSTextInsertionIndicator` placed in this field, which ignores a clear insertion
    /// point color, so the caret is hidden through the indicator's display mode while the
    /// completion shows. Without an indicator the caret simply stays visible.
    private var hiddenInsertionIndicators: [NSTextInsertionIndicator] = []

    private func updateInsertionPointForCompletion() {
        guard !completionView.isHidden, currentEditor() != nil else {
            restoreInsertionIndicators()
            return
        }
        for indicator in insertionIndicators(in: self) where indicator.displayMode != .hidden {
            indicator.displayMode = .hidden
            if !hiddenInsertionIndicators.contains(where: { $0 === indicator }) {
                hiddenInsertionIndicators.append(indicator)
            }
        }
    }

    private func restoreInsertionIndicators() {
        for indicator in hiddenInsertionIndicators where indicator.displayMode == .hidden {
            indicator.displayMode = .automatic
        }
        hiddenInsertionIndicators.removeAll()
    }

    private func insertionIndicators(in view: NSView) -> [NSTextInsertionIndicator] {
        view.subviews.flatMap { subview -> [NSTextInsertionIndicator] in
            if let indicator = subview as? NSTextInsertionIndicator { return [indicator] }
            return insertionIndicators(in: subview)
        }
    }

    var hidesInsertionPointForCompletion: Bool {
        let indicators = insertionIndicators(in: self)
        return !indicators.isEmpty && indicators.allSatisfy { $0.displayMode == .hidden }
    }

    /// The caret comes back before the window's shared field editor moves to another field.
    override func textDidEndEditing(_ notification: Notification) {
        restoreInsertionIndicators()
        super.textDidEndEditing(notification)
    }

    private var editorAllowsCompletion: Bool {
        guard let editor = currentEditor() as? NSTextView else { return true }
        return LauncherSearchFieldAccessoryPolicy.editorAllowsCompletion(
            hasMarkedText: editor.hasMarkedText(),
            selection: editor.selectedRange(),
            length: editor.string.utf16.count
        )
    }

    private func completionLayout() -> LauncherSearchCompletionView.Layout? {
        guard !suppressCompletion, let selectedResult, completionView.ink != nil,
              searchMetrics.completionHighlightHeight > 0,
              let text = LauncherSearchFieldAccessoryPolicy.completionText(
                  title: selectedResult.title,
                  kind: selectedResult.kind,
                  query: stringValue
              ),
              editorAllowsCompletion
        else { return nil }
        let textBounds = searchTextBounds
        let caretX = queryEndX(in: textBounds)
        // The highlight stops where the query's own rectangle does, short of the icon, and
        // the letters truncate inside it.
        let padding = searchMetrics.completionHighlightTrailingPadding
        let maximumTextWidth = textBounds.maxX - padding - caretX
        guard maximumTextWidth >= 24 else { return nil }
        let font = searchMetrics.font
        let textWidth = min(
            maximumTextWidth,
            CGFloat(CTLineGetTypographicBounds(
                LauncherSearchCompletionView.line(text, font: font, color: .black, maximumWidth: maximumTextWidth),
                nil, nil, nil
            ))
        )
        // The reference interface's highlight starts on the caret's pixel and ends a fixed padding after
        // the last letter's advance.
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let minX = ceil(caretX * scale) / scale
        let maxX = min(textBounds.maxX, ceil((caretX + textWidth + padding) * scale) / scale)
        let band = searchGeometry.completionHighlightBand
        let highlight = backingAlignedRect(
            NSRect(x: minX, y: band.minY, width: maxX - minX, height: band.height),
            options: .alignAllEdgesNearest
        )
        return LauncherSearchCompletionView.Layout(
            text: text,
            font: font,
            origin: NSPoint(x: caretX, y: queryBaselineY(in: textBounds)),
            maximumTextWidth: maximumTextWidth,
            highlight: highlight,
            cornerRadius: searchMetrics.completionHighlightCornerRadius
        )
    }

    /// The typed query's baseline: from the live field editor, or where TextKit sets it in
    /// the query's rectangle when nothing is being edited.
    private func queryBaselineY(in textBounds: NSRect) -> CGFloat {
        if let editor = currentEditor() as? NSTextView,
           let layoutManager = editor.layoutManager,
           let textContainer = editor.textContainer,
           layoutManager.numberOfGlyphs > 0 {
            layoutManager.ensureLayout(for: textContainer)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
            let baseline = editor.textContainerOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: 0).y
            return convert(NSPoint(x: 0, y: baseline), from: editor).y
        }
        let storage = NSTextStorage(string: "X", attributes: [.font: searchMetrics.font])
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: textBounds.size)
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        layoutManager.ensureLayout(for: container)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return textBounds.minY + fragment.minY + layoutManager.location(forGlyphAt: 0).y
    }

    /// The completion as drawn, or `nil` while it is hidden.
    var completionText: String? { completionView.isHidden ? nil : completionView.layout?.text }
    var completionHighlightFrame: NSRect? { completionView.isHidden ? nil : completionView.layout?.highlight }
    var completionTextOrigin: NSPoint? { completionView.isHidden ? nil : completionView.layout?.origin }
    var completionLayerView: NSView { completionView }
    /// The selected result's icon as drawn, or `nil` while the clear button shows instead.
    var resultIconFrame: NSRect? { resultIconView.isHidden ? nil : resultIconView.iconRect }
    var resultIcon: NSImage? { resultIconView.isHidden ? nil : resultIconView.image }
    var resultIconLayerView: NSView { resultIconView }
    var showsClearButton: Bool { accessoryInkView.showsCancelButton }

    private func updateStatusReservation() {
        guard let cell = cell as? LauncherNativeSearchFieldCell else { return }
        let marked = (currentEditor() as? NSTextView)?.hasMarkedText() == true
        guard !marked else { return }
        let fullBounds = backingAlignedRect(searchGeometry.searchTextRect, options: .alignAllEdgesNearest)
        let width: CGFloat
        if inlineSuggestionAllowsTruncation, let text = inlineSuggestionText, !marked {
            let suffix = ceil((text as NSString).size(withAttributes: [.font: searchMetrics.font]).width)
                + LauncherInlineSuggestionLayout.queryGap + LauncherInlineSuggestionLayout.trailingPadding
            let queryWidth = (stringValue as NSString).size(withAttributes: [.font: searchMetrics.font]).width
            width = queryWidth + suffix > fullBounds.width ? min(suffix, max(0, fullBounds.width - 32)) : 0
        } else { width = 0 }
        cell.reservedStatusWidth = width
    }

    private func layoutInlineSuggestion() {
        guard (currentEditor() as? NSTextView)?.hasMarkedText() != true,
              let inlineSuggestionText, !inlineSuggestionText.isEmpty,
              inlineSuggestionAllowsTruncation || canFitInlineSuggestion(inlineSuggestionText) else {
            inlineSuggestionView.frame = .zero
            inlineSuggestionView.isHidden = true
            return
        }

        let textBounds = backingAlignedRect(searchGeometry.searchTextRect, options: .alignAllEdgesNearest)
        let reservation = (cell as? LauncherNativeSearchFieldCell)?.reservedStatusWidth ?? 0
        let originX = inlineSuggestionAllowsTruncation
            ? min(ceil(queryEndX(in: searchTextBounds) + LauncherInlineSuggestionLayout.queryGap),
                  reservation > 0 ? textBounds.maxX - reservation + LauncherInlineSuggestionLayout.queryGap : textBounds.maxX)
            : LauncherInlineSuggestionLayout.suggestionOriginX(
                query: stringValue, font: searchMetrics.font, textOriginX: textBounds.minX
            )
        let availableWidth = floor(textBounds.maxX - originX)
        let suggestionSize = (inlineSuggestionText as NSString).size(
            withAttributes: [.font: searchMetrics.font]
        )
        let suggestionWidth = ceil(suggestionSize.width) + LauncherInlineSuggestionLayout.trailingPadding
        guard availableWidth >= min(24, suggestionWidth) else {
            inlineSuggestionView.frame = .zero
            inlineSuggestionView.isHidden = true
            return
        }

        let height = min(textBounds.height, ceil(suggestionSize.height))
        inlineSuggestionView.frame = backingAlignedRect(
            NSRect(
                x: originX,
                y: textBounds.midY - height / 2,
                width: min(suggestionWidth, availableWidth),
                height: height
            ),
            options: .alignAllEdgesNearest
        )
        inlineSuggestionView.isHidden = false
    }

    private func queryEndX(in textBounds: NSRect) -> CGFloat {
        if let editor = currentEditor() as? NSTextView,
           let window = editor.window {
            if let textContainer = editor.textContainer {
                editor.layoutManager?.ensureLayout(for: textContainer)
            }
            var actualRange = NSRange(location: NSNotFound, length: 0)
            let endRange = NSRange(location: editor.string.utf16.count, length: 0)
            let screenRect = editor.firstRect(
                forCharacterRange: endRange,
                actualRange: &actualRange
            )
            if screenRect.height > 0 {
                let windowRect = window.convertFromScreen(screenRect)
                return convert(windowRect, from: nil).maxX
            }
        }

        let queryWidth = (stringValue as NSString).size(
            withAttributes: [.font: searchMetrics.font]
        ).width
        return min(textBounds.maxX, textBounds.minX + queryWidth)
    }

    var inlineSuggestionFrame: NSRect? {
        inlineSuggestionView.isHidden ? nil : inlineSuggestionView.frame
    }

    private var searchGeometry: LauncherSearchGeometry {
        LauncherSearchGeometry(
            bounds: bounds,
            metrics: searchMetrics,
            leadingAccessoryWidth: scopeTokenView.isHidden ? 0 : scopeTokenView.intrinsicContentSize.width
        )
    }

    override var searchButtonBounds: NSRect {
        backingAlignedRect(searchGeometry.searchButtonRect, options: .alignAllEdgesNearest)
    }

    override var searchTextBounds: NSRect {
        var rect = searchGeometry.searchTextRect
        rect.size.width = max(0, rect.width - ((cell as? LauncherNativeSearchFieldCell)?.reservedStatusWidth ?? 0))
        return backingAlignedRect(rect, options: .alignAllEdgesNearest)
    }

    override var cancelButtonBounds: NSRect {
        backingAlignedRect(searchGeometry.cancelButtonRect, options: .alignAllEdgesNearest)
    }

    var scopeTokenFrame: NSRect? {
        scopeTokenView.isHidden ? nil : scopeTokenView.frame
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        updateCenteredPlaceholderVisibility()
        configureCurrentFieldEditor()
        // A transparent field editor can otherwise leave a one-frame trace of the previous
        // query while AppKit resizes the result panel. Repaint the complete text stack after
        // every replacement or deletion instead of relying on the editor's narrow dirty rect.
        needsDisplay = true
        currentEditor()?.needsDisplay = true
        currentEditor()?.superview?.needsDisplay = true
        needsLayout = true
    }

    /// Preserve native editing attributes. The cell synchronizes the editor and
    /// clip view against its shared rectangle during editing and subsequent layout.
    func configureCurrentFieldEditor() {
        guard let editor = currentEditor() as? NSTextView else { return }
        (cell as? LauncherNativeSearchFieldCell)?.configureFieldEditor(
            editor,
            isEmpty: editor.string.isEmpty
        )
        needsLayout = true
    }
}

@MainActor
enum LauncherNativeSearchFieldStyle {
    static func mainPlaceholderText(for design: LauncherDesign) -> String {
        design == .minimal ? "" : "Search Broccoli"
    }

    static func placeholder(
        _ string: String,
        metrics: LauncherSearchMetrics,
        color: NSColor
    ) -> NSAttributedString {
        NSAttributedString(
            string: string,
            attributes: [
                .font: metrics.font,
                .foregroundColor: color,
            ]
        )
    }

    /// Preserve the optical canvas while baking device ink. Hierarchical symbols such as
    /// `xmark.circle.fill` keep their knockout only when drawn as a template; a single
    /// palette color fills the X and the cancel control reads as a solid disc.
    private static func nativeSymbol(
        named name: String,
        pointSize: CGFloat,
        weight: NSFont.Weight,
        size: CGFloat,
        drawingScale: CGFloat = 1,
        drawingVerticalScale: CGFloat = 1,
        tint: NSColor? = nil
    ) -> NSImage? {
        guard let base = NSImage(
            systemSymbolName: name,
            accessibilityDescription: nil
        ) else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let symbol = base.withSymbolConfiguration(configuration) else { return nil }
        symbol.isTemplate = true
        let outputSize = NSSize(width: size, height: size)
        let image = NSImage(size: outputSize, flipped: false) { rect in
            // Never let an optical scale request extend the SF Symbol beyond its button canvas.
            // AppKit clips that overflow, most visibly at the magnifier handle.
            let drawingSize = NSSize(
                width: min(rect.width, rect.width * drawingScale),
                height: min(rect.height, rect.height * drawingVerticalScale)
            )
            let drawingRect = NSRect(
                x: rect.midX - drawingSize.width / 2,
                y: rect.midY - drawingSize.height / 2,
                width: drawingSize.width,
                height: drawingSize.height
            )
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            symbol.draw(
                in: drawingRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
            if let tint {
                context.saveGState()
                context.setBlendMode(.sourceIn)
                tint.setFill()
                context.fill(rect)
                context.restoreGState()
            }
            return true
        }
        image.isTemplate = tint == nil
        image.alignmentRect = NSRect(origin: .zero, size: outputSize)
        return image
    }

    static func apply(to searchField: NSSearchField, fontSize: CGFloat = 26) {
        apply(
            to: searchField,
            metrics: LauncherSearchMetrics(fontSize: fontSize),
            iconColor: .labelColor
        )
    }

    static func apply(
        to searchField: NSSearchField,
        metrics: LauncherSearchMetrics,
        iconColor: NSColor,
        placeholderColor: NSColor? = nil,
        placeholderText: String = "Search"
    ) {
        let cell = (searchField.cell as? LauncherNativeSearchFieldCell) ?? LauncherNativeSearchFieldCell(textCell: "")
        cell.searchMetrics = metrics
        if searchField.cell !== cell { searchField.cell = cell }
        (searchField as? LauncherNativeSearchField)?.searchMetrics = metrics
        let defaultPlaceholder = placeholder(
            placeholderText,
            metrics: metrics,
            color: placeholderColor ?? iconColor
        )
        if let searchField = searchField as? LauncherNativeSearchField {
            searchField.setCenteredPlaceholder(placeholderText.isEmpty ? nil : defaultPlaceholder)
        } else {
            searchField.placeholderAttributedString = defaultPlaceholder
        }
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.controlSize = .large
        searchField.font = metrics.font
        searchField.focusRingType = .none
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        if metrics.symbolSize > 0, let magnifier = nativeSymbol(
            named: "magnifyingglass",
            pointSize: metrics.symbolPointSize,
            weight: .regular,
            size: metrics.symbolSize,
            drawingScale: metrics.symbolDrawingScale,
            drawingVerticalScale: metrics.symbolDrawingVerticalScale,
            tint: iconColor
        ) {
            cell.searchButtonCell?.image = magnifier
            cell.searchButtonCell?.imageScaling = .scaleProportionallyUpOrDown
            cell.searchButtonCell?.imageDimsWhenDisabled = false
            cell.searchButtonCell?.highlightsBy = []
            cell.searchButtonCell?.showsStateBy = []
        } else {
            cell.searchButtonCell?.image = nil
        }
        if let cancel = nativeSymbol(
            named: "xmark.circle.fill",
            pointSize: 15,
            weight: .regular,
            size: metrics.cancelSize,
            tint: iconColor
        ) {
            cell.cancelButtonCell?.image = cancel
            cell.cancelButtonCell?.imageScaling = .scaleProportionallyUpOrDown
            cell.cancelButtonCell?.imageDimsWhenDisabled = false
            cell.cancelButtonCell?.highlightsBy = []
            cell.cancelButtonCell?.showsStateBy = []
        }
        (searchField as? LauncherNativeSearchField)?.installAccessoryImages()
        searchField.cell?.lineBreakMode = .byTruncatingTail
        searchField.setAccessibilityRole(.textField)
        searchField.setAccessibilitySubrole(.searchField)
    }
}

private final class LauncherPanel: NSPanel {
    var onCommand: ((SearchFieldCommand) -> Void)?
    var offersFileTypeShortcut = false
    var numericShortcutLimit = LauncherNumericShortcut.maximum
    /// Return `true` to consume the mouse-down and hand the move to Window Server.
    var onPotentialMove: ((NSEvent) -> Bool)?
    /// Radius of the window's own rounded shape, or `nil` for AppKit's. WindowServer clips
    /// the backdrop blur, the shadow, and the shadow's rim to that shape, not to rounded
    /// content inside a rectangular window.
    var cornerMaskRadius: CGFloat? {
        didSet { rebuildCornerMaskIfNeeded() }
    }
    /// Expanded Liquid Glass uses continuous corners; its compact ends and Minimal's
    /// window outline are circular.
    var cornerMaskContinuous = false {
        didSet { rebuildCornerMaskIfNeeded() }
    }
    private var appliedCornerMask: LauncherWindowCornerMask.Key?
    private var suppressCornerMaskRebuild = false
    private var cornerMask: NSImage?
    private var cornerMasks: [LauncherWindowCornerMask.Key: NSImage] = [:]
    private var cornerMaskOrder: [LauncherWindowCornerMask.Key] = []

    func setCornerMask(radius: CGFloat?, continuous: Bool) {
        suppressCornerMaskRebuild = true
        cornerMaskContinuous = continuous
        cornerMaskRadius = radius
        suppressCornerMaskRebuild = false
        // Height and display scale can change even while the nominal radius stays fixed.
        rebuildCornerMaskIfNeeded()
    }

    private func rebuildCornerMaskIfNeeded() {
        guard !suppressCornerMaskRebuild else { return }
        let key = cornerMaskRadius.map {
            LauncherWindowCornerMask.key(radius: $0, continuous: cornerMaskContinuous,
                                         height: frame.height, scale: backingScaleFactor)
        }
        guard key != appliedCornerMask else { return }
        appliedCornerMask = key
        if let key, let radius = cornerMaskRadius {
            if let cached = cornerMasks[key] {
                cornerMask = cached
            } else {
                let mask = LauncherWindowCornerMask.image(
                    radius: radius, continuous: cornerMaskContinuous,
                    height: frame.height, scale: backingScaleFactor)
                // Spring frames can produce many transient radii and short heights. Keep
                // their cache bounded instead of retaining a new bitmap on every resize.
                if cornerMaskOrder.count == 16 {
                    cornerMasks.removeValue(forKey: cornerMaskOrder.removeFirst())
                }
                cornerMaskOrder.append(key)
                cornerMasks[key] = mask
                cornerMask = mask
            }
        } else {
            cornerMask = nil
        }
        let changed = NSSelectorFromString("_cornerMaskChanged")
        if responds(to: changed) { _ = perform(changed) }
        invalidateShadow()
    }

    /// Asks WindowServer for the reference interface's deep shadow where the system supports it.
    var usesDeepShadow: Bool {
        get { deepShadow.load(ordering: .relaxed) }
        set {
            guard newValue != usesDeepShadow else { return }
            if newValue { Self.installDeepShadow() }
            deepShadow.store(newValue, ordering: .relaxed)
            invalidateShadow()
        }
    }
    /// AppKit calls the shadow method directly, outside Swift's actor checks, so the flag it
    /// reads is atomic.
    private let deepShadow = Atomic<Bool>(false)

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Geometry already clamps live presentation to the visible frame. Returning the
        // requested rect unchanged lets automated tests keep the panel off-screen; AppKit
        // would otherwise snap `(0, 0)` and negative origins to the bottom-left of the desktop.
        frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, onPotentialMove?(event) == true {
            return
        }
        // Handled before the field editor or the window's key-view loop sees it: Control-Tab
        // would otherwise move focus out of the search field.
        if let forward = LauncherCategoryShortcut.direction(for: event) {
            onCommand?(.cycleCategory(forward: forward))
            return
        }
        super.sendEvent(event)
    }

    /// AppKit reads this private method for the window's shape.
    @objc(_cornerMask)
    func launcherCornerMask() -> NSImage? {
        cornerMask ?? Self.systemCornerMask(for: self)
    }

    private static func systemCornerMask(for window: NSWindow) -> NSImage? {
        let selector = NSSelectorFromString("_cornerMask")
        guard let method = class_getInstanceMethod(NSWindow.self, selector) else { return nil }
        typealias Function = @convention(c) (AnyObject, Selector) -> NSImage?
        let implementation = unsafeBitCast(method_getImplementation(method), to: Function.self)
        return implementation(window, selector)
    }

    /// PRIVATE: WindowServer takes the window's shadow type from `-[NSWindow shadowOptions]`,
    /// which the reference interface's own window overrides. AppKit answers 2 for a borderless window with
    /// a shadow, a token shadow, and 1 for a titled window: the deep shadow the reference interface's
    /// capsule uses. (0 is no shadow and 4 a small one; 3 is rejected, and 5, 6, 7, and 9 crash.)
    /// This was measured only on macOS 27, so the method is added only there, only once
    /// Liquid Glass is applied, and only when AppKit implements it with the expected
    /// signature. Otherwise it returns AppKit's own answer.
    private nonisolated static let deepShadowOptions: UInt64 = 1
    private nonisolated static let shadowOptionsSelector = NSSelectorFromString("shadowOptions")
    private static var didInstallDeepShadow = false

    private static func installDeepShadow() {
        guard #available(macOS 27, *), !didInstallDeepShadow else { return }
        didInstallDeepShadow = true
        guard let inherited = class_getInstanceMethod(NSPanel.self, shadowOptionsSelector),
              let types = method_getTypeEncoding(inherited),
              String(cString: types) == "Q16@0:8" else { return }
        let shadowOptions: @convention(block) @Sendable (LauncherPanel) -> UInt64 = { panel in
            panel.deepShadow.load(ordering: .relaxed)
                ? deepShadowOptions
                : systemShadowOptions(for: panel)
        }
        class_addMethod(
            LauncherPanel.self,
            shadowOptionsSelector,
            imp_implementationWithBlock(shadowOptions),
            types
        )
    }

    private nonisolated static func systemShadowOptions(for window: NSWindow) -> UInt64 {
        guard let method = class_getInstanceMethod(NSPanel.self, shadowOptionsSelector) else { return 0 }
        typealias Function = @convention(c) (AnyObject, Selector) -> UInt64
        let implementation = unsafeBitCast(method_getImplementation(method), to: Function.self)
        return implementation(window, shadowOptionsSelector)
    }

    override func cancelOperation(_ sender: Any?) { onCommand?(.cancel) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if offersFileTypeShortcut,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
           event.charactersIgnoringModifiers?.lowercased() == "t" {
            onCommand?(.toggleFileTypes)
            return true
        }
        if let forward = LauncherCategoryShortcut.direction(for: event) {
            onCommand?(.cycleCategory(forward: forward))
            return true
        }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "," {
            onCommand?(.preferences)
            return true
        }
        // Command-Q closes the launcher rather than terminating the background utility.
        // The Quit Broccoli action and the Settings app menu still quit.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "q" {
            onCommand?(.dismiss)
            return true
        }
        if event.modifierFlags.contains(.command),
           let characters = event.charactersIgnoringModifiers,
           let row = LauncherNumericShortcut.row(
               for: characters,
               visibleResultCount: numericShortcutLimit
           ) {
            onCommand?(.executeIndex(row))
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class LauncherResultsScrollView: NSScrollView {
    var onScroll: (() -> Void)?
    private var lastOriginY: CGFloat = 0

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard clipView === contentView, clipView.bounds.minY != lastOriginY else { return }
        lastOriginY = clipView.bounds.minY
        onScroll?()
    }
}

/// The reference interface's location line for an application, built from the path the catalog stored.
/// A typical application at `/Applications/Safari.app` reads "Macintosh HD › Applications"
/// when that volume's display name is Macintosh HD. No path is invented when the entry
/// stores none. The live row and the Settings preview both use it.
enum LauncherApplicationLocation {
    static func line(for entry: SearchEntry) -> String? {
        guard entry.kind == .application,
              case .application(let path, _) = entry.target else { return nil }
        return line(forCatalogPath: path)
    }

    static func line(forCatalogPath path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        let parent = file.deletingLastPathComponent().standardizedFileURL
        guard parent.path != file.path else { return nil }
        let volume = volumeRoot(of: file)
        let manager = FileManager.default
        var folders: [String] = []
        var current = parent
        while current.path != volume.path {
            let name = manager.displayName(atPath: current.path)
            if !name.isEmpty { folders.append(name) }
            let next = current.deletingLastPathComponent().standardizedFileURL
            if next.path == current.path { break }
            current = next
        }
        let volumeName = manager.displayName(atPath: volume.path)
        let names = (volumeName.isEmpty ? [] : [volumeName]) + folders.reversed()
        guard !names.isEmpty else { return nil }
        return names.joined(separator: " › ")
    }

    /// `/Volumes/Name/…` lives on that volume. Every other absolute path lives on `/`.
    private static func volumeRoot(of file: URL) -> URL {
        let components = file.pathComponents
        if components.count >= 3, components[1] == "Volumes" {
            return URL(fileURLWithPath: "/Volumes/\(components[2])").standardizedFileURL
        }
        return URL(fileURLWithPath: "/")
    }
}

/// The production launcher row used by both the live panel and its inert Settings preview.
/// Keeping one implementation prevents screenshot and interactive previews from drifting away
/// from the actual icon, typography, shortcut, selection, and accessibility treatment.
final class ResultRowView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("BroccoliResultRow")
    static let statusIconSize = LauncherLiquidGlassMetrics.statusIconSize
    private(set) var clipboardItemID: String?

    /// Settings artwork and file thumbnails can carry different transparent margins.
    /// Measure each source once; live rows and previews reuse the same bounded result.
    private static let liquidNativeIcons: NSCache<NSImage, NSImage> = {
        let cache = NSCache<NSImage, NSImage>()
        cache.countLimit = 128
        cache.totalCostLimit = 4 * 1_024 * 1_024
        return cache
    }()

    private enum IconNormalization: Equatable {
        case legacy
        case minimalSymbol
        case liquidSymbol
        case liquidArtwork
    }

    private let iconSlot = NSLayoutGuide()
    /// Liquid Glass's rounded selection band, which fills the result row.
    private let selectionBand = ResultSelectionBandView()
    private var selectionBandTopConstraint: NSLayoutConstraint!
    private var selectionBandBottomConstraint: NSLayoutConstraint!
    private let resultIcon = ResultIconView()
    private let settingsBadge = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private var numericShortcut: String?
    private var returnHintTarget: ExecutableTarget = .none
    /// Made the first time this row is a result Tab acts on, so other rows carry no extra views.
    private var tabHint: LauncherTabHintView?
    private let textGroupGuide = NSLayoutGuide()
    private var iconLeadingConstraint: NSLayoutConstraint!
    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    private var iconDrawingWidthConstraint: NSLayoutConstraint!
    private var iconDrawingHeightConstraint: NSLayoutConstraint!
    private var settingsBadgeSizeConstraint: NSLayoutConstraint!
    private var titleLeadingConstraint: NSLayoutConstraint!
    private var titleTopConstraint: NSLayoutConstraint!
    private var subtitleTopConstraint: NSLayoutConstraint!
    private var subtitleBottomConstraint: NSLayoutConstraint!
    private var textGroupCenterConstraint: NSLayoutConstraint!
    private var titleCenterConstraint: NSLayoutConstraint!
    private var shortcutCenterConstraint: NSLayoutConstraint!
    private var shortcutTrailingConstraint: NSLayoutConstraint!
    private var fileHintWidth: NSLayoutConstraint!
    private var fileHintFullWidth: CGFloat = 0
    private var fileHintSymbolWidth: CGFloat = 0
    private var titleToShortcutConstraint: NSLayoutConstraint!
    private var subtitleToShortcutConstraint: NSLayoutConstraint!
    private var titleToEdgeConstraint: NSLayoutConstraint!
    private var subtitleToEdgeConstraint: NSLayoutConstraint!
    private var titleToTabHintConstraint: NSLayoutConstraint?
    private var subtitleToTabHintConstraint: NSLayoutConstraint?
    /// What ends the row: the Tab hint, the numeric shortcut, or nothing.
    private enum TrailingContent { case tabHint, shortcut, edge }
    private var trailingContent: TrailingContent?
    private var reservesShortcutColumn = false
    /// The hint this row shows while selected, or `nil` when Tab does nothing here.
    private var tabHintPhrase: String?
    private var selected = false
    private var selectionColor = NSColor.controlAccentColor
    private var selectionBandInkBlend: LauncherInkBlend?
    /// The theme this row last configured, so a later selection refresh can re-read the band.
    private var bandTheme: LauncherThemeDescriptor?
    /// The panel installs this so the band follows the coordinator's flag at paint time.
    var selectionBandColor: ((LauncherThemeDescriptor) -> NSColor)?
    private var selectedTextColor = NSColor.alternateSelectedControlTextColor
    private var selectedShortcutTextColor = NSColor.alternateSelectedControlTextColor
    private var selectionRecolorsContent = true
    private var titleTextColor = NSColor.labelColor
    private var subtitleTextColor = NSColor.secondaryLabelColor
    private var shortcutTextColor = NSColor.tertiaryLabelColor
    private var usesFullWidthSelectionBackground = false

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSelectionBackground()
        updateColors()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateSelectionBackground()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        selectionBand.translatesAutoresizingMaskIntoConstraints = false
        addSubview(selectionBand)
        selectionBandTopConstraint = selectionBand.topAnchor.constraint(equalTo: topAnchor)
        selectionBandBottomConstraint = selectionBand.bottomAnchor.constraint(equalTo: bottomAnchor)
        NSLayoutConstraint.activate([
            selectionBand.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectionBand.trailingAnchor.constraint(equalTo: trailingAnchor),
            selectionBandTopConstraint,
            selectionBandBottomConstraint,
        ])
        resultIcon.translatesAutoresizingMaskIntoConstraints = false
        resultIcon.imageScaling = .scaleProportionallyUpOrDown
        resultIcon.imageAlignment = .alignCenter
        settingsBadge.translatesAutoresizingMaskIntoConstraints = false
        settingsBadge.imageScaling = .scaleProportionallyUpOrDown
        settingsBadge.isHidden = true
        settingsBadge.setAccessibilityElement(false)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 17, weight: .regular)
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false
        shortcutLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        shortcutLabel.alignment = .right
        addLayoutGuide(iconSlot)
        addSubview(resultIcon)
        addSubview(settingsBadge, positioned: .above, relativeTo: resultIcon)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(shortcutLabel)
        addLayoutGuide(textGroupGuide)
        titleTopConstraint = titleLabel.topAnchor.constraint(equalTo: textGroupGuide.topAnchor)
        subtitleTopConstraint = subtitleLabel.topAnchor.constraint(
            equalTo: titleLabel.bottomAnchor
        )
        subtitleBottomConstraint = subtitleLabel.bottomAnchor.constraint(
            equalTo: textGroupGuide.bottomAnchor
        )
        textGroupCenterConstraint = textGroupGuide.centerYAnchor.constraint(
            equalTo: centerYAnchor
        )
        titleCenterConstraint = titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        titleToShortcutConstraint = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: shortcutLabel.leadingAnchor,
            constant: -12
        )
        subtitleToShortcutConstraint = subtitleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: shortcutLabel.leadingAnchor,
            constant: -12
        )
        titleToEdgeConstraint = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: trailingAnchor,
            constant: -12
        )
        subtitleToEdgeConstraint = subtitleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: trailingAnchor,
            constant: -12
        )
        shortcutCenterConstraint = shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        shortcutTrailingConstraint = shortcutLabel.trailingAnchor.constraint(
            equalTo: trailingAnchor,
            constant: -12
        )
        fileHintWidth = shortcutLabel.widthAnchor.constraint(equalToConstant: LauncherThemeDescriptor.minimumShortcutWidth)
        fileHintWidth.priority = .init(999)
        iconLeadingConstraint = iconSlot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4)
        iconWidthConstraint = iconSlot.widthAnchor.constraint(equalToConstant: 40)
        iconHeightConstraint = iconSlot.heightAnchor.constraint(equalToConstant: 40)
        iconDrawingWidthConstraint = resultIcon.widthAnchor.constraint(equalToConstant: 40)
        iconDrawingHeightConstraint = resultIcon.heightAnchor.constraint(equalToConstant: 40)
        settingsBadgeSizeConstraint = settingsBadge.widthAnchor.constraint(
            equalToConstant: LauncherLiquidGlassMetrics.resultSettingsBadgeSize
        )
        titleLeadingConstraint = titleLabel.leadingAnchor.constraint(
            equalTo: iconSlot.trailingAnchor,
            constant: 4
        )
        NSLayoutConstraint.activate([
            iconLeadingConstraint,
            iconSlot.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,
            resultIcon.centerXAnchor.constraint(equalTo: iconSlot.centerXAnchor),
            resultIcon.centerYAnchor.constraint(equalTo: iconSlot.centerYAnchor),
            iconDrawingWidthConstraint,
            iconDrawingHeightConstraint,
            settingsBadge.trailingAnchor.constraint(equalTo: resultIcon.trailingAnchor),
            settingsBadge.bottomAnchor.constraint(equalTo: resultIcon.bottomAnchor),
            settingsBadgeSizeConstraint,
            settingsBadge.heightAnchor.constraint(equalTo: settingsBadge.widthAnchor),
            titleLeadingConstraint,
            textGroupGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            textGroupGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleTopConstraint,
            subtitleTopConstraint,
            subtitleBottomConstraint,
            textGroupCenterConstraint,
            titleToShortcutConstraint,
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleToShortcutConstraint,
            shortcutTrailingConstraint,
            shortcutCenterConstraint,
            shortcutLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: LauncherThemeDescriptor.minimumShortcutWidth),
        ])
        updateColors()
    }

    override func layout() {
        updateFileHintWidth()
        super.layout()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateFileHintWidth()
    }

    private func updateFileHintWidth() {
        guard fileHintWidth?.isActive == true else { return }
        let available = bounds.width - iconLeadingConstraint.constant - iconWidthConstraint.constant
            - titleLeadingConstraint.constant + shortcutTrailingConstraint.constant
            + titleToShortcutConstraint.constant - LauncherThemeDescriptor.minimumTitleWidthBesideFileHint
        let fullHintFits = bounds.width == 0 || available >= fileHintFullWidth
        let text = fullHintFits ? "↩ Open" : "↩"
        let width = fullHintFits ? fileHintFullWidth : fileHintSymbolWidth
        if shortcutLabel.stringValue != text { shortcutLabel.stringValue = text }
        if fileHintWidth.constant != width { fileHintWidth.constant = width }
    }

    private func installedTabHint() -> LauncherTabHintView {
        if let tabHint { return tabHint }
        let hint = LauncherTabHintView()
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.isHidden = true
        addSubview(hint)
        titleToTabHintConstraint = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -12)
        subtitleToTabHintConstraint = subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            hint.trailingAnchor.constraint(
                equalTo: trailingAnchor,
                constant: -(LauncherLiquidGlassMetrics.tabHintTrailingInset
                    - LauncherLiquidGlassMetrics.resultSelectionHorizontalInset)
            ),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        tabHint = hint
        return hint
    }

    required init?(coder: NSCoder) { nil }

    /// Every Minimal result icon shares one box. Separate canvases made Settings tiles,
    /// app icons, and SF Symbols look like different sizes in the same list.
    static func minimalIconCanvasSize(for kind: SearchKind) -> CGFloat {
        _ = kind
        return LauncherMinimalMetrics.resultIconBox
    }

    static func liquidIconSize(for kind: SearchKind) -> CGFloat {
        LauncherLiquidGlassMetrics.resultIconSize
    }

    static func liquidOpticalIconSize(for kind: SearchKind) -> CGFloat {
        switch kind {
        case .action:
            LauncherLiquidGlassMetrics.resultActionIconOpticalSize
        case .clipboard:
            LauncherLiquidGlassMetrics.resultClipboardIconOpticalSize
        default:
            liquidIconSize(for: kind)
        }
    }

    /// Every Liquid row reserves one icon column; the visible body is inset within it.
    static func liquidDrawingCanvasSize(for kind: SearchKind) -> CGFloat {
        _ = kind
        return LauncherLiquidGlassMetrics.resultIconSize
    }

    static func minimalOpticalIconSize(for kind: SearchKind) -> CGFloat {
        _ = kind
        return LauncherMinimalMetrics.resultIconBody
    }

    private static func normalizedIcon(
        _ source: NSImage,
        canvasSize: CGFloat,
        opticalSize: CGFloat,
        normalization: IconNormalization = .legacy
    ) -> NSImage {
        // Native artwork keeps its aspect ratio, so measure beyond the 90-pixel Retina
        // output; coarse source-edge rounding otherwise makes its body visibly smaller.
        let samplePixels = normalization == .liquidArtwork ? 192 : 96
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: samplePixels,
            pixelsHigh: samplePixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return source }
        // SF Symbols carry an alignment rect smaller than their image. Drawing and
        // displaying that rect leaves the glyph short of the box every other icon fills.
        let measured = source.copy() as? NSImage ?? source
        measured.isTemplate = false
        measured.alignmentRect = NSRect(origin: .zero, size: measured.size)
        bitmap.size = measured.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: measured.size).fill()
        measured.draw(
            in: NSRect(origin: .zero, size: measured.size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()

        var minX = samplePixels
        var minY = samplePixels
        var maxX = -1
        var maxY = -1
        // This bitmap is nonplanar, eight-bit RGBA. Reading its alpha bytes avoids a
        // color-space conversion per pixel in Liquid Glass icon measurements.
        let measuredPixels = normalization == .legacy ? nil : bitmap.bitmapData
        for y in 0..<samplePixels {
            for x in 0..<samplePixels {
                let alpha: CGFloat
                if let measuredPixels {
                    alpha = CGFloat(measuredPixels[y * bitmap.bytesPerRow + x * 4 + 3]) / 255
                } else {
                    alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                }
                guard alpha > 0.08 else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY, measured.size.width > 0, measured.size.height > 0
        else { return source }

        let scaleX = measured.size.width / CGFloat(samplePixels)
        let scaleY = measured.size.height / CGFloat(samplePixels)
        let crop = NSRect(
            x: CGFloat(minX) * scaleX,
            // Bitmap scanlines start at the top; NSImage source rectangles start at
            // the bottom. Both symbol plates use the corrected source origin; native
            // Minimal artwork retains its established sizing path.
            y: CGFloat(normalization == .legacy ? minY : samplePixels - maxY - 1) * scaleY,
            width: CGFloat(maxX - minX + 1) * scaleX,
            height: CGFloat(maxY - minY + 1) * scaleY
        )
        // Match heights. Fitting the long side makes a square mark, such as the
        // appearance symbol, taller than a wide symbol in the same list.
        let heightFit = opticalSize / crop.height
        let matchedWidth = crop.width * heightFit
        let maximumWidth = normalization == .liquidSymbol
            ? min(canvasSize, LauncherLiquidGlassMetrics.resultIconBody) : canvasSize
        let fit = normalization == .liquidArtwork
            ? opticalSize / max(crop.width, crop.height)
            : (matchedWidth <= maximumWidth ? heightFit : maximumWidth / crop.width)
        let drawnSize = NSSize(width: crop.width * fit, height: crop.height * fit)
        let destination = NSRect(
            x: (canvasSize - drawnSize.width) / 2,
            y: (canvasSize - drawnSize.height) / 2,
            width: drawnSize.width,
            height: drawnSize.height
        )
        let normalized = NSImage(size: NSSize(width: canvasSize, height: canvasSize), flipped: false) { _ in
            measured.draw(
                in: destination,
                from: crop,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high]
            )
            return true
        }
        normalized.isTemplate = source.isTemplate
        normalized.alignmentRect = NSRect(origin: .zero, size: normalized.size)
        return normalized
    }

    private static func liquidNativeIcon(_ source: NSImage) -> NSImage {
        if let cached = liquidNativeIcons.object(forKey: source) { return cached }
        let image = normalizedIcon(
            source,
            canvasSize: LauncherLiquidGlassMetrics.resultIconSize,
            opticalSize: LauncherLiquidGlassMetrics.resultIconBody,
            normalization: .liquidArtwork
        )
        liquidNativeIcons.setObject(image, forKey: source, cost: Int(image.size.width * image.size.height * 16))
        return image
    }

    /// Both launcher designs draw SF Symbol results on the rounded Settings plate, with the
    /// glyph centered. The plate is the theme's own icon size; the corner and colors are shared.
    private static func tiledSymbol(
        _ source: NSImage,
        canvasSize: CGFloat,
        tileSize: CGFloat,
        glyphSize: CGFloat,
        isDark: Bool,
        glyphOffset: NSPoint = .zero,
        normalization: IconNormalization = .legacy
    ) -> NSImage {
        let glyph = normalizedIcon(
            source,
            canvasSize: canvasSize,
            opticalSize: glyphSize,
            normalization: normalization
        )
        let tinted = NSImage(size: NSSize(width: canvasSize, height: canvasSize), flipped: false) { rect in
            let drawn = glyph.copy() as? NSImage ?? glyph
            drawn.isTemplate = false
            drawn.draw(in: rect.offsetBy(dx: glyphOffset.x, dy: glyphOffset.y),
                       from: .zero, operation: .sourceOver, fraction: 1)
            (isDark ? NSColor.white : NSColor.black).setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        let tile = tileSize
        let radius = tile * LauncherMinimalMetrics.resultSymbolTileCornerRatio
        let tileColor = isDark
            ? LauncherMinimalMetrics.resultSymbolTileDark
            : LauncherMinimalMetrics.resultSymbolTileLight
        let image = NSImage(size: NSSize(width: canvasSize, height: canvasSize), flipped: false) { _ in
            let tileRect = NSRect(
                x: (canvasSize - tile) / 2,
                y: (canvasSize - tile) / 2,
                width: tile,
                height: tile
            )
            let path = NSBezierPath(roundedRect: tileRect, xRadius: radius, yRadius: radius)
            tileColor.setFill()
            path.fill()
            tinted.draw(
                in: NSRect(origin: .zero, size: NSSize(width: canvasSize, height: canvasSize)),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
            return true
        }
        image.isTemplate = false
        image.alignmentRect = NSRect(origin: .zero, size: image.size)
        return image
    }

    private static func usesCompactStatusIcon(for entry: SearchEntry, theme: LauncherThemeDescriptor) -> Bool {
        entry.iconKey == "status:no-results" || (theme.design == .liquidGlass && entry.kind == .status)
    }

    /// The image a row shows for `icon`: SF Symbols on the shared plate, status symbols
    /// compact, and native artwork fitted to its design's visible body. The search field's
    /// trailing icon shows the same image.
    static func displayedIcon(
        _ icon: NSImage,
        for entry: SearchEntry,
        theme: LauncherThemeDescriptor
    ) -> NSImage {
        let usesMinimalLayout = theme.design == .minimal
        let usesLiquidGlassLayout = theme.design == .liquidGlass
        let usesCompactStatusIcon = usesCompactStatusIcon(for: entry, theme: theme)
        let templatePointSize: CGFloat = if usesCompactStatusIcon {
            Self.statusIconSize
        } else if usesMinimalLayout {
            LauncherMinimalMetrics.resultTemplatePointSize
        } else if usesLiquidGlassLayout {
            Self.liquidOpticalIconSize(for: entry.kind)
        } else {
            27
        }
        let templateWeight: NSFont.Weight = if entry.kind == .clipboard || entry.kind == .action {
            .medium
        } else {
            .regular
        }
        let usesNativeArtwork = entry.kind == .application
            || entry.kind == .systemSetting
            || entry.kind == .file
        let configuredIcon = icon.isTemplate && !usesNativeArtwork
            ? (icon.withSymbolConfiguration(.init(
                pointSize: templatePointSize,
                weight: templateWeight
            )) ?? icon)
            : icon
        let usesSharedSymbolPlate = configuredIcon.isTemplate
            && !usesCompactStatusIcon
            && (usesMinimalLayout || usesLiquidGlassLayout)
        return if usesCompactStatusIcon {
            Self.normalizedIcon(
                configuredIcon,
                canvasSize: Self.statusIconSize,
                opticalSize: Self.statusIconSize,
                normalization: usesLiquidGlassLayout ? .liquidSymbol : .legacy
            )
        } else if usesSharedSymbolPlate {
            Self.tiledSymbol(
                configuredIcon,
                canvasSize: usesLiquidGlassLayout
                    ? Self.liquidIconSize(for: entry.kind)
                    : Self.minimalIconCanvasSize(for: entry.kind),
                tileSize: usesLiquidGlassLayout
                    ? LauncherLiquidGlassMetrics.resultIconBody
                    : LauncherMinimalMetrics.resultIconBody,
                glyphSize: usesLiquidGlassLayout
                    ? LauncherLiquidGlassMetrics.resultSymbolGlyphSize
                    : LauncherMinimalMetrics.resultSymbolGlyphSize,
                isDark: theme.isDark,
                glyphOffset: usesMinimalLayout && entry.kind == .clipboard
                    ? LauncherMinimalMetrics.clipboardSymbolOpticalOffset : .zero,
                normalization: usesLiquidGlassLayout ? .liquidSymbol : .minimalSymbol
            )
        } else if usesMinimalLayout {
            Self.normalizedIcon(
                configuredIcon,
                canvasSize: Self.minimalIconCanvasSize(for: entry.kind),
                opticalSize: Self.minimalOpticalIconSize(for: entry.kind)
            )
        } else if usesLiquidGlassLayout && (entry.kind == .systemSetting || entry.kind == .file) {
            Self.liquidNativeIcon(configuredIcon)
        } else {
            configuredIcon
        }
    }

    func configure(
        result: RankedResult,
        icon: NSImage,
        settingsBadge badge: NSImage? = nil,
        confirmation: Bool,
        row: Int,
        selected: Bool,
        theme: LauncherThemeDescriptor,
        shortcutSlot: Int? = nil
    ) {
        if case .clipboardItem(let id) = result.entry.target { clipboardItemID = id }
        else { clipboardItemID = nil }
        let usesMinimalLayout = theme.design == .minimal
        let usesLiquidGlassLayout = theme.design == .liquidGlass
        let usesCompactStatusIcon = Self.usesCompactStatusIcon(for: result.entry, theme: theme)
        resultIcon.symbolConfiguration = nil
        resultIcon.contentTintColor = nil
        resultIcon.image = Self.displayedIcon(icon, for: result.entry, theme: theme)
        titleLabel.stringValue = theme.displayedTitle(for: result.entry)
        let kind = LauncherSubtitleKind(entry: result.entry)
        let showsRequiredDetails = (result.entry.kind == .file && kind == nil)
            || result.entry.kind == .status || result.entry.kind == .appContent
            || result.entry.id == "app-search-status"
            || result.entry.id.hasPrefix("calculator:choice:")
        let subtitle = if confirmation {
            "Press Return again to confirm"
        } else if showsRequiredDetails || kind.map(theme.subtitleKinds.contains) == true {
            LauncherApplicationLocation.line(for: result.entry) ?? result.entry.subtitle
        } else {
            ""
        }
        subtitleLabel.stringValue = subtitle
        let showsSubtitle = !subtitle.isEmpty
        let shortcut = LauncherNumericShortcut.label(
            forRow: shortcutSlot ?? row,
            visibleResultCount: theme.visibleResultCount
        )
        reservesShortcutColumn = result.entry.kind != .status
            && (theme.showsShortcuts || LauncherReturnHint.phrase(for: result.entry.target) != nil)
        tabHintPhrase = theme.showsTabHint ? LauncherTabHint.phrase(for: result.entry) : nil
        if let tabHintPhrase {
            let hint = installedTabHint()
            hint.phrase = tabHintPhrase
        }
        subtitleLabel.isHidden = !showsSubtitle
        titleTopConstraint.isActive = false
        subtitleTopConstraint.isActive = false
        subtitleBottomConstraint.isActive = false
        textGroupCenterConstraint.isActive = false
        titleCenterConstraint.isActive = false
        titleTopConstraint.isActive = showsSubtitle
        subtitleTopConstraint.isActive = showsSubtitle
        subtitleBottomConstraint.isActive = showsSubtitle
        textGroupCenterConstraint.isActive = showsSubtitle
        titleCenterConstraint.isActive = !showsSubtitle
        numericShortcut = theme.showsShortcuts ? shortcut : nil
        returnHintTarget = result.entry.target
        bandTheme = theme
        selectedTextColor = theme.selectedTextColor
        selectedShortcutTextColor = theme.selectedShortcutTextColor
        selectionRecolorsContent = theme.selectionRecolorsContent
        titleTextColor = theme.resultTitleColor
        subtitleTextColor = theme.resultSubtitleColor
        shortcutTextColor = theme.resultShortcutColor
        usesFullWidthSelectionBackground = theme.design == .minimal
        selectionBandTopConstraint.constant = theme.resultSelectionVerticalInset
        selectionBandBottomConstraint.constant = -theme.resultSelectionVerticalInset
        selectionBand.layer?.cornerRadius = theme.resultSelectionCornerRadius
        selectionBand.layer?.cornerCurve = LauncherLiquidGlassMetrics.resultSelectionCornerCurve
        let minimalIconSize = LauncherMinimalMetrics.resultIconBox
        let minimalSlotSize = LauncherMinimalMetrics.resultIconBox
        iconLeadingConstraint.constant = usesLiquidGlassLayout
            ? LauncherLiquidGlassMetrics.resultIconSlotLeadingInset
            : (usesMinimalLayout ? LauncherMinimalMetrics.resultIconSlotLeadingInset : 4)
        let trailingInset = usesMinimalLayout
            ? LauncherMinimalMetrics.resultTrailingInset
            : (usesLiquidGlassLayout ? LauncherLiquidGlassMetrics.resultTrailingInset : 12)
        shortcutTrailingConstraint.constant = -trailingInset
        titleToEdgeConstraint.constant = -trailingInset
        subtitleToEdgeConstraint.constant = -trailingInset
        let iconSlotSize = usesLiquidGlassLayout
            ? Self.liquidIconSize(for: result.entry.kind)
            : (usesMinimalLayout ? minimalSlotSize : 40)
        let iconDrawingSize = usesCompactStatusIcon
            ? Self.statusIconSize
            : (
                usesLiquidGlassLayout
                    ? Self.liquidDrawingCanvasSize(for: result.entry.kind)
                    : (usesMinimalLayout ? minimalIconSize : 40)
            )
        iconWidthConstraint.constant = iconSlotSize
        iconHeightConstraint.constant = iconSlotSize
        iconDrawingWidthConstraint.constant = iconDrawingSize
        iconDrawingHeightConstraint.constant = iconDrawingSize
        let showsSettingsBadge = result.entry.kind == .systemSetting && badge != nil
        settingsBadge.image = showsSettingsBadge ? badge : nil
        settingsBadge.isHidden = !showsSettingsBadge
        settingsBadgeSizeConstraint.constant = usesMinimalLayout
            ? LauncherMinimalMetrics.resultSettingsBadgeSize
            : LauncherLiquidGlassMetrics.resultSettingsBadgeSize
        titleLeadingConstraint.constant = usesLiquidGlassLayout
            ? LauncherLiquidGlassMetrics.resultTitleSpacingAfterIconSlot
            : (
                usesMinimalLayout
                    ? LauncherMinimalMetrics.resultTitleSpacingAfterIconSlot
                    : 4
            )
        titleLabel.font = .systemFont(
            ofSize: usesMinimalLayout ? LauncherMinimalMetrics.resultTitleFontSize : 17,
            weight: .regular
        )
        subtitleLabel.font = .systemFont(
            ofSize: usesMinimalLayout ? LauncherMinimalMetrics.resultSubtitleFontSize : 12,
            weight: .regular
        )
        shortcutLabel.font = .systemFont(
            ofSize: usesMinimalLayout ? LauncherMinimalMetrics.resultShortcutFontSize : 13,
            weight: usesMinimalLayout ? LauncherMinimalMetrics.resultShortcutFontWeight : .semibold
        )
        let opticalLift = usesMinimalLayout ? LauncherMinimalMetrics.resultTextOpticalLift : 0
        textGroupCenterConstraint.constant = opticalLift
        titleCenterConstraint.constant = opticalLift
        shortcutCenterConstraint.constant = opticalLift
        layer?.borderWidth = 0
        layer?.borderColor = nil
        trailingContent = nil
        setSelected(selected)
        // VoiceOver reads the entry's own title, so an application is not announced as “.app”.
        setAccessibilityLabel(result.entry.title)
    }

    func setShortcutBadge(_ text: String?) {
        numericShortcut = text
        if selected, case .file = returnHintTarget { return }
        shortcutLabel.stringValue = LauncherReturnHint.badge(
            for: returnHintTarget, selected: selected, numeric: text) ?? ""
    }

    var displayedShortcutBadge: String { shortcutLabel.stringValue }

    /// Prepared rows outlive their mounted table views. Purge deleted private content too.
    func discardClipboardContent(except validIDs: Set<String>) {
        guard let clipboardItemID, !validIDs.contains(clipboardItemID) else { return }
        self.clipboardItemID = nil
        resultIcon.image = nil
        titleLabel.stringValue = ""
        subtitleLabel.stringValue = ""
        shortcutLabel.stringValue = ""
        setAccessibilityLabel(nil)
    }

    var isShowingSettingsBadge: Bool { !settingsBadge.isHidden }
    var selectionBandView: NSView { selectionBand }
    var tabHintView: LauncherTabHintView? { tabHint }
    var isShowingTabHint: Bool { tabHint?.isHidden == false }

    func setSelected(_ selected: Bool) {
        resolveSelectionColor()
        self.selected = selected
        updateSelectionBackground()
        updateTrailingContent()
        updateColors()
    }

    private func resolveSelectionColor() {
        guard let bandTheme else { return }
        let color = selectionBandColor?(bandTheme) ?? bandTheme.selectionColor
        selectionColor = color
        // The accent band uses the theme's selected text colors. The neutral band does not.
        let userAccent = bandTheme.design == .liquidGlass
            && !bandTheme.environment.increasesContrast
            && color.isEqual(NSColor.controlAccentColor)
        selectionRecolorsContent = bandTheme.selectionRecolorsContent || userAccent
        selectionBandInkBlend = userAccent ? nil : bandTheme.selectionBandInkBlend
        tabHint?.apply(bandTheme.tabHintInk(
            selectionColor: color, recolorsContent: selectionRecolorsContent
        ))
    }

    /// The selected row Tab acts on ends with the hint in place of its numeric shortcut.
    private func updateTrailingContent() {
        let returnPhrase = selected ? LauncherReturnHint.phrase(for: returnHintTarget) : nil
        shortcutLabel.stringValue = LauncherReturnHint.badge(
            for: returnHintTarget, selected: selected, numeric: numericShortcut) ?? ""
        let help = LauncherTabHint.accessibilityHelp(
            subtitle: subtitleLabel.isHidden ? "" : subtitleLabel.stringValue,
            phrase: returnPhrase == nil && selected ? tabHintPhrase : nil)
        var actionHelp = returnPhrase.map {
            help + (help.isEmpty ? "" : ". ") + "Press Return to " + $0.lowercased()
        } ?? help
        if selected, case .file = returnHintTarget {
            actionHelp += ". Press Command-Return to reveal in Finder"
            shortcutLabel.stringValue = "↩"
            fileHintSymbolWidth = max(LauncherThemeDescriptor.minimumShortcutWidth,
                                      ceil(shortcutLabel.intrinsicContentSize.width))
            shortcutLabel.stringValue = "↩ Open"
            fileHintFullWidth = max(LauncherThemeDescriptor.minimumShortcutWidth,
                                    ceil(shortcutLabel.intrinsicContentSize.width))
            fileHintWidth.isActive = true
            updateFileHintWidth()
        } else {
            fileHintWidth.isActive = false
        }
        setAccessibilityHelp(actionHelp)
        let next: TrailingContent = if selected, tabHintPhrase != nil, returnPhrase == nil {
            .tabHint
        } else if reservesShortcutColumn, !shortcutLabel.stringValue.isEmpty {
            .shortcut
        } else {
            .edge
        }
        guard next != trailingContent else { return }
        trailingContent = next
        tabHint?.isHidden = next != .tabHint
        shortcutLabel.isHidden = next != .shortcut
        titleToTabHintConstraint?.isActive = next == .tabHint
        subtitleToTabHintConstraint?.isActive = next == .tabHint
        titleToShortcutConstraint.isActive = next == .shortcut
        subtitleToShortcutConstraint.isActive = next == .shortcut
        titleToEdgeConstraint.isActive = next == .edge
        subtitleToEdgeConstraint.isActive = next == .edge

    }

    private func updateSelectionBackground() {
        var color = NSColor.clear.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = selected ? selectionColor.cgColor : NSColor.clear.cgColor
        }
        layer?.backgroundColor = NSColor.clear.cgColor
        selectionBand.layer?.backgroundColor = usesFullWidthSelectionBackground ? NSColor.clear.cgColor : color
        LauncherInkBlend.apply(
            selected && !usesFullWidthSelectionBackground ? selectionBandInkBlend : nil,
            to: selectionBand
        )

        var ancestor = superview
        while let view = ancestor, !(view is NSTableRowView) {
            ancestor = view.superview
        }
        guard let rowView = ancestor as? NSTableRowView else { return }
        rowView.wantsLayer = true
        rowView.layer?.backgroundColor = usesFullWidthSelectionBackground
            ? color
            : NSColor.clear.cgColor
        rowView.layer?.cornerRadius = 0
        rowView.layer?.borderWidth = 0
        rowView.layer?.borderColor = nil
    }

    private func updateColors() {
        let highlighted = (selected || backgroundStyle == .emphasized) && selectionRecolorsContent
        titleLabel.textColor = highlighted ? selectedTextColor : titleTextColor
        subtitleLabel.textColor = highlighted ? selectedTextColor : subtitleTextColor
        shortcutLabel.textColor = highlighted
            ? selectedShortcutTextColor
            : shortcutTextColor
        // SF Symbol action icons are template images. Let AppKit apply semantic label colors
        // in Light, Dark, and selected states. Native full-color app/Settings bitmaps must not
        // inherit the table's emphasized backgroundStyle, which otherwise flattens pane art
        // into a white SF-symbol silhouette on the selected row.
        if resultIcon.image?.isTemplate == true {
            resultIcon.cell?.backgroundStyle = backgroundStyle
            resultIcon.contentTintColor = highlighted ? selectedTextColor : .labelColor
        } else {
            resultIcon.cell?.backgroundStyle = .normal
            resultIcon.contentTintColor = nil
        }
        resultIcon.applyNativeCompositing()
    }
}

private final class ResultSelectionBandView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Full-color application and Settings pane art sits inside the HUD material. Template
/// images keep vibrancy so semantic tints work. Native bitmaps must not: vibrancy punches
/// them into a white silhouette on the selected row. They also cannot draw into the row's
/// transparent selection layer, or the same HUD punch-out leaves an empty slot on every
/// unselected row. Give native artwork its own layer so it composites over the material.
private final class ResultIconView: NSImageView {
    override var allowsVibrancy: Bool {
        image?.isTemplate == true
    }

    override var image: NSImage? {
        get { super.image }
        set {
            super.image = newValue
            applyNativeCompositing()
        }
    }

    func applyNativeCompositing() {
        let usesNativeArtwork = image?.isTemplate == false
        wantsLayer = usesNativeArtwork
        layer?.contentsGravity = .resizeAspect
        layer?.masksToBounds = false
    }
}

/// One cancellable delivery shared by AppKit tracking loops and the main dispatch executor.
/// Whichever services its deadline first consumes the callback and cancels the other source.
@MainActor
final class LauncherScheduledMotionCallback {
    private var timer: Timer?
    private var work: DispatchWorkItem?
    private var action: (@MainActor () -> Void)?

    init(after delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        self.action = action
        let timer = Timer(timeInterval: max(0, delay), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.fire() }
        }
        self.timer = timer
        self.work = work
        RunLoop.main.add(timer, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
    }

    isolated deinit {
        timer?.invalidate()
        work?.cancel()
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        work?.cancel()
        work = nil
        action = nil
    }

    private func fire() {
        guard let action else { return }
        cancel()
        action()
    }
}

/// Samples Minimal's native ease-out curve on the shared display clock. A late frame
/// catches up to the original deadline; there is no second timer competing with display.
@MainActor
final class LauncherPanelResizeAnimation {
    private let curve: NSAnimation
    private let startTime: CFTimeInterval
    private let step: @MainActor (CGFloat) -> Void
    private let completion: @MainActor () -> Void
    private var hasCompleted = false

    init(
        duration: TimeInterval,
        curve: NSAnimation.Curve,
        startTime: CFTimeInterval,
        step: @escaping @MainActor (CGFloat) -> Void,
        completion: @escaping @MainActor () -> Void
    ) {
        self.curve = NSAnimation(duration: duration, animationCurve: curve)
        self.startTime = startTime
        self.step = step
        self.completion = completion
    }

    func advance(to time: CFTimeInterval) {
        guard !hasCompleted else { return }
        let elapsed = NSAnimation.Progress(min(1, max(0, (time - startTime) / curve.duration)))
        curve.currentProgress = max(curve.currentProgress, elapsed)
        hasCompleted = curve.currentProgress >= 1
        step(CGFloat(curve.currentValue))
        if hasCompleted { completion() }
    }
}

@MainActor
final class LauncherPanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSTextFieldDelegate {
    private static let panelWidth = LauncherMinimalMetrics.width
    private static let searchHeight = LauncherMinimalMetrics.searchHeight
    private static let maximumPreparedResultRows = LauncherSearchLimits.resultSetCap
    private let panel: LauncherPanel
    private let nativeSearchField = LauncherNativeSearchField()
    // The live launcher contains a real editable search control, while its enclosing glass
    // stays passive to avoid AppKit's transient rectangular click-response lens.
    private let liquidGlassSurface = LauncherLiquidGlassSurfaceView()
    private let headerSeparator = LauncherHeaderSeparatorView()
    private let categoryBar = LauncherCategoryChipBar()
    private let tableView = NSTableView()
    private let scrollView = LauncherResultsScrollView()
    private let preparedResultRows: [ResultRowView]
    private let iconCache: IconCache
    private let themeController = LauncherThemeController()
    private let environmentProvider: @MainActor () -> LauncherAppearanceEnvironment
    private var needsPresentationIconRefresh = false
    /// AppKit's first table display is slow enough to postpone the first Minimal expansion.
    /// It is paid once while the compact bar is already visible.
    private var didScheduleExpansionWarmup = false
    private var isWarmingResultTable = false
    private(set) var hasWarmedExpansionDisplay = false
    private var lastNativeIconRefreshContext: IconRenderContext?
    private(set) var windowBackdropBlurRadius = 0
    private var theme: LauncherThemeDescriptor {
        didSet {
            panel.numericShortcutLimit = LauncherNumericShortcut.limit(
                visibleResultCount: theme.visibleResultCount
            )
        }
    }
    private var retainedContentView: NSView?
    private var results: [RankedResult] = []
    /// The coordinator's latest presentation input, before inline items are removed.
    /// Reuse it when theme geometry changes so an answer can move between field and row.
    private var appliedSearchResults: [RankedResult] = []
    private var appliedCategoryChips = LauncherCategoryChips.none
    private var appliedResizePolicy = LauncherResultResizePolicy.standard
    /// The chips above the rows. The coordinator owns the filter; this is what it last showed.
    private var categoryChips = LauncherCategoryChips.none
    private var inlineSuggestion: RankedResult?
    private var searchFieldIconMemo: (source: NSImage, kind: SearchKind, isDark: Bool, image: NSImage)?
    private var confirmationEntryID: String?
    private var isProgrammaticallyHiding = false
    private var pendingAppearance: LauncherAppearancePreferences?
    private var appliedAppearance: LauncherAppearancePreferences?
    private var contentConstraints: [NSLayoutConstraint] = []
    private var resultsTopConstraint: NSLayoutConstraint?
    private var resultsBottomConstraint: NSLayoutConstraint?
    /// Replaces the bottom constraint while a growth reveals rows or a full collapse clips them.
    private var resultsMotionHeightConstraint: NSLayoutConstraint?
    private var currentMode: LauncherMode = .main
    private var fileTypesUsesAll: Bool?
    private var presentationSessionActive = false
    /// Queued responder work belongs to one opening, never a later reopening or drag.
    private var presentationGeneration: UInt64 = 0
    /// Liquid Glass starts as one compact search capsule. Any useful match opens one stable
    /// result viewport so a single Finder/application result is never hidden in the header.
    private var liquidResultsExpanded = false
    private var arrowRepeatGate = LauncherArrowRepeatGate()
    /// Programmatic selection must not look like a click on the row.
    private var isApplyingSelection = false
    /// The newest committed geometry whose motion has not started yet. Result changes coalesce
    /// here so a burst of keystrokes schedules one transition instead of one per key.
    private var pendingResize: LauncherPendingResize?
    /// The rows already on screen stay mounted while a collapse clips them away. Clearing
    /// them first left an empty expanded surface, and only then did the window shrink.
    /// A shorter list keeps its surplus rows here until that clip finishes.
    private var holdsRowsForCollapse = false
    private var rowsHeldForClip: [RankedResult] = []
    private var expansionFlush: LauncherScheduledMotionCallback?
    /// Minimal's eased height change.
    private var resizeAnimation: LauncherPanelResizeAnimation?
    private var resizeTargetHeight: CGFloat?
    /// Both designs share one display-refresh clock. Liquid Glass height and appearance
    /// changes commit together, including a keystroke during the opening pop.
    private lazy var motionClock = LauncherMotionClock(now: motionTime) { [weak self] time in
        self?.stepMotion(at: time)
    }
    private var heightSpring: LauncherSpringMotion?
    /// Horizontal scale about the panel's center; 1 is the theme's width.
    private var appearMotion: LauncherPresentationMotion?
    /// When the last stepped frame reaches the screen. A retarget continues from there.
    private var lastMotionFrameTime: CFTimeInterval = 0
    private let expansionAnimationDuration: (@MainActor () -> TimeInterval)?
    private let motionTime: @MainActor () -> CFTimeInterval
    /// Last sampled motion setting: zero when motion is off. Minimal eases over this
    /// duration; Liquid Glass runs its springs whenever it is nonzero. apply() must not sample
    /// the environment on every keystroke; this refreshes wherever the environment is
    /// already being read.
    private var cachedExpansionAnimationDuration: TimeInterval = 0
    /// Used so a new query can pin the table to the top without wiping the user's scroll
    /// offset on every result delivery for the same query.
    private var lastAppliedQuery: String?
    /// True while Window Server is tracking a chrome-initiated `performDrag(with:)`.
    /// AppKit may swallow the matching mouse-up, so monitors and a button-state poll
    /// both call `finishNativeWindowDrag()`.
    private var isNativeWindowDragActive = false
    private var nativeDragLocalMouseUpMonitor: Any?
    private var nativeDragGlobalMouseUpMonitor: Any?
    private var nativeDragEndPoll: Timer?
    private let alignmentGuides = LauncherAlignmentGuides()

    private var searchField: NSTextField { nativeSearchField }

    var onQueryChanged: ((String) -> Void)?
    var onExecute: ((RankedResult) -> Void)?
    var onEnterAppSearch: ((AppSearchScope) -> Void)?
    /// Runs for every completed launcher presentation, including dispatch paths that
    /// intentionally suppress `onDismiss` so the previous application is not reactivated.
    var onDidHide: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Escape. Without it, Escape behaves as `onCancel`.
    var onEscape: (() -> Void)?
    var onReveal: ((RankedResult) -> Void)?
    var onPreferences: (() -> Void)?
    var onSelectionChanged: (() -> Void)?
    /// Liquid Glass reads this while painting the band. The coordinator owns the value.
    var selectionUsesAccentBand: () -> Bool = { false }
    /// An arrow or a row click. The coordinator records that the selection is now the user's.
    var onUserDirectedSelection: (() -> Void)?
    var onOriginCommitted: ((Double, Double) -> Void)?
    var onCategorySelected: ((LauncherResultCategory) -> Void)?
    var onCycleCategory: ((Bool) -> Void)?
    var onPrepareResultInteraction: (() -> Void)?
    var onChangeFileTypes: ((Bool) -> Void)?

    init(
        environmentProvider: @escaping @MainActor () -> LauncherAppearanceEnvironment = { .current },
        expansionAnimationDuration: (@MainActor () -> TimeInterval)? = nil,
        iconCache: IconCache? = nil,
        motionTime: @escaping @MainActor () -> CFTimeInterval = { CACurrentMediaTime() }
    ) {
        self.environmentProvider = environmentProvider
        self.expansionAnimationDuration = expansionAnimationDuration
        self.motionTime = motionTime
        self.iconCache = iconCache ?? IconCache()
        preparedResultRows = (0..<Self.maximumPreparedResultRows).map { _ in
            let row = ResultRowView()
            row.identifier = ResultRowView.identifier
            return row
        }
        theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal), environment: environmentProvider())
        panel = LauncherPanel(
            contentRect: NSRect(
                origin: Self.automatedTestOrigin,
                size: NSSize(width: Self.panelWidth, height: Self.searchHeight)
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.numericShortcutLimit = LauncherNumericShortcut.limit(
            visibleResultCount: theme.visibleResultCount
        )
        super.init()
        for row in preparedResultRows {
            row.selectionBandColor = { [weak self] theme in
                self?.selectionBandColor(for: theme) ?? theme.selectionColor
            }
        }
        cachedExpansionAnimationDuration = effectiveExpansionAnimationDuration
        configurePanel()
        configureContent()
        self.iconCache.onIconLoaded = { [weak self] key in self?.reloadVisibleIcon(for: key) }
        categoryBar.onSelect = { [weak self] category in self?.onCategorySelected?(category) }
    }

    var isVisible: Bool { panel.isVisible }
    var isKeyWindow: Bool { panel.isKeyWindow }
    var visibilityIsolationWindow: NSWindow { panel }
    var query: String { searchField.stringValue }
    var preparedResultRowCount: Int { preparedResultRows.count }
    var searchAccessibilityLabel: String? { searchField.accessibilityLabel() }
    var searchPlaceholder: String? { nativeSearchField.centeredPlaceholderAttributedString?.string }
    var usesNativeSearchField: Bool { searchField is LauncherNativeSearchField }
    var resultsAccessibilityLabel: String? { tableView.accessibilityLabel() }
    var isContentViewAttached: Bool {
        panel.contentView != nil && panel.contentView === retainedContentView
    }
    var isSearchSurfaceWindowBacked: Bool { liquidGlassSurface.window === panel }
    var usesDeepWindowShadow: Bool { panel.usesDeepShadow }
    var isResultViewportVisible: Bool { !scrollView.isHidden }
    /// Rows still in the table, including surplus kept only so a shrink can clip them.
    var mountedResultRowCount: Int { tableView.numberOfRows }
    /// True while a sanctioned height transition is scheduled, coalescing, or in flight.
    var isExpansionAnimationInFlight: Bool {
        resizeAnimation != nil || pendingResize != nil || heightSpring != nil
    }
    /// True while Liquid Glass's appearance pop is still moving the panel's sides.
    var isAppearMotionInFlight: Bool { appearMotion != nil }
    /// The display-refresh clock runs only while the panel is moving.
    var isMotionClockRunning: Bool { motionClock.isRunning }
    var windowCornerMaskRadius: CGFloat? { panel.cornerMaskRadius }
    var listedResultIDs: [String] { results.map(\.entry.id) }
    var selectedResultRow: Int { tableView.selectedRow }
    var resultsScrollOffset: CGFloat { scrollView.contentView.bounds.origin.y }
    var resultsVisibleRect: NSRect { tableView.visibleRect }
    var selectedResultID: String? {
        guard results.indices.contains(tableView.selectedRow) else { return nil }
        return results[tableView.selectedRow].entry.id
    }
    var inlineSuggestionText: String? {
        inlineSuggestion.map {
            LauncherInlineSuggestionManager.displayText(for: $0, query: searchField.stringValue)
        }
    }
    var searchFieldView: LauncherNativeSearchField { nativeSearchField }
    /// Whether the current design narrows a search with category chips.
    var showsCategoryChips: Bool { theme.showsCategoryChips }
    var displayedCategoryChips: LauncherCategoryChips { categoryChips }
    var categoryChipBarView: LauncherCategoryChipBar { categoryBar }
    var isCategoryRowVisible: Bool { !categoryBar.isHidden }
    var currentPanelHeight: CGFloat {
        max(0, panel.frame.height)
    }

    func applyAppearance(
        _ preferences: LauncherAppearancePreferences,
        force: Bool = false
    ) {
        let environment = environmentProvider()
        cachedExpansionAnimationDuration = effectiveExpansionAnimationDuration
        let next = themeController.descriptor(for: preferences, environment: environment)
        let sameLayout = appliedAppearance?.hasSameLayout(as: preferences) == true
            && (next.surface == theme.surface || preferences.design == .minimal)
        if sameLayout {
            guard force || appliedAppearance != preferences || theme.environment != next.environment else { return }
            pendingAppearance = nil
            appliedAppearance = preferences
            applyVisualAppearance(next)
        } else if panel.isVisible {
            // Structural changes wait until dismissal; foreground appearance still updates.
            pendingAppearance = preferences
            if var visiblePreferences = appliedAppearance {
                visiblePreferences.mode = preferences.mode
                let visibleTheme = themeController.descriptor(for: visiblePreferences, environment: environment)
                if visibleTheme.surface == theme.surface { applyVisualAppearance(visibleTheme) }
            }
        } else {
            applyAppearanceNow(preferences, descriptor: next)
        }
    }

    private func applyVisualAppearance(_ next: LauncherThemeDescriptor) {
        let selectedID = selectedResultID
        let scrollOrigin = scrollView.contentView.bounds.origin
        theme = next
        panel.appearance = theme.appearance
        liquidGlassSurface.updateAppearance(theme)
        searchField.textColor = theme.searchTextColor
        // Updating foreground attributes does not replace the field editor or its marked text.
        if let editor = searchField.currentEditor() as? NSTextView {
            editor.textColor = theme.searchTextColor
            editor.insertionPointColor = .textColor
        }
        if let surface = retainedContentView?.subviews.first {
            (surface as? LauncherMinimalMaterialSurfaceView)?.updateAppearance(
                isDark: theme.isDark,
                increasedContrast: theme.environment.increasesContrast,
                fill: theme.surfaceFill)
        }
        applyWindowBackdropBlur()
        headerSeparator.color = theme.headerSeparatorColor
        categoryBar.configure(categoryChips, theme: theme)
        LauncherNativeSearchFieldStyle.apply(
            to: nativeSearchField,
            metrics: theme.searchMetrics,
            iconColor: theme.searchIconColor,
            placeholderColor: theme.searchPlaceholderColor
        )
        applyInkBlend()
        updateModeChrome()
        lastAppliedQuery = searchField.stringValue
        apply(appliedSearchResults, preservingSelection: true, categoryChips: appliedCategoryChips,
              preservedSelectionID: selectedID, resizePolicy: appliedResizePolicy)
        scrollView.contentView.scroll(to: scrollOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        nativeSearchField.needsDisplay = true
        iconCache.prewarm(
            results.map(\.entry),
            limit: LauncherSearchLimits.iconPrewarmCap,
            context: iconContext
        )
        for row in results.indices where row < preparedResultRows.count {
            _ = tableView(tableView, viewFor: tableView.tableColumns.first, row: row)
        }
        panel.contentView?.needsDisplay = true
    }

    private func applyWindowBackdropBlur() {
        let radius = theme.windowBackdropBlurRadius
        guard radius != windowBackdropBlurRadius else { return }
        if LauncherWindowBackdropBlur.apply(radius: radius, to: panel) {
            windowBackdropBlurRadius = radius
        }
    }

    private var iconContext: IconRenderContext {
        let context = theme.iconContext
        return IconRenderContext(appearance: context.appearance,
            increasesContrast: context.increasesContrast, pointSize: context.pointSize,
            backingScale: panel.screen?.backingScaleFactor ?? context.backingScale,
            nativeAppearance: context.nativeAppearance)
    }

    func refreshDisplayedNativeIcons() {
        guard panel.isVisible else { return }
        let context = iconContext
        let entries = iconEntriesNearViewport
        // Native artwork is cached per appearance, contrast, size and scale, so an unchanged
        // context has nothing to re-sample. Re-materializing every near-viewport icon on each
        // presentation was the launch-time convoy that delayed the rows being looked at.
        guard lastNativeIconRefreshContext != context else {
            iconCache.refreshProvisionalIcons(entries, context: context)
            return
        }
        lastNativeIconRefreshContext = context
        iconCache.refreshNativeIcons(entries, context: context)
    }

    /// Icons for the on-screen rows plus a small buffer so scrolling does not flash placeholders.
    private var iconEntriesNearViewport: [SearchEntry] {
        let visible = tableView.rows(in: tableView.visibleRect)
        if visible.length > 0 {
            let start = max(results.startIndex, visible.location - 2)
            let end = min(results.endIndex, visible.location + visible.length + 2)
            return results[start..<end].map(\.entry)
        }
        let fallbackCount = min(results.count, theme.visibleResultCount + 2)
        return results.prefix(fallbackCount).map(\.entry)
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        guard let appliedAppearance else { return }
        applyAppearance(appliedAppearance, force: true)
    }

    private func applyAppearanceNow(_ preferences: LauncherAppearancePreferences, descriptor: LauncherThemeDescriptor? = nil) {
        let oldFrame = panel.frame
        cancelPendingPanelMotion()
        cancelAppearMotion()
        // Retire the old search-height contract before resizing the window. The
        // persistent native field can outlive its detached content tree.
        NSLayoutConstraint.deactivate(contentConstraints)
        pendingAppearance = nil
        appliedAppearance = preferences
        theme = descriptor ?? themeController.descriptor(for: preferences, environment: environmentProvider())
        cachedExpansionAnimationDuration = effectiveExpansionAnimationDuration
        panel.appearance = theme.appearance
        panel.hasShadow = theme.hasShadow
        panel.usesDeepShadow = theme.usesDeepWindowShadow
        if panel.hasShadow { panel.invalidateShadow() }
        applyWindowBackdropBlur()
        tableView.rowHeight = theme.rowHeight
        // Resize both axes before installing the constrained content tree. A controller is
        // born at Minimal's width; installing Liquid Glass inside that stale frame makes
        // AppKit break the content-width constraint while the hidden launcher is prepared.
        // Detach that old constrained tree first; structural changes are queued while visible,
        // so this replacement always occurs while the panel is safely ordered out.
        panel.contentView = nil
        retainedContentView = nil
        let height = desiredPanelHeight
        let preparedFrame = NSRect(
            x: oldFrame.midX - theme.width / 2,
            y: oldFrame.maxY - height,
            width: theme.width,
            height: height
        )
        panel.setFrame(preparedFrame, display: false)
        syncWindowCornerMask()
        configureContent()
        apply(appliedSearchResults, preservingSelection: true, categoryChips: appliedCategoryChips,
              resizePolicy: appliedResizePolicy)
        if panel.isVisible { position(on: panel.screen) }
    }

    /// Drop private result/query values after a scoped session has left the screen.
    func discardAppSearchContent() {
        guard case .appSearch = currentMode, !panel.isVisible else { return }
        results = []
        appliedSearchResults = []
        rowsHeldForClip = []
        inlineSuggestion = nil
        searchField.stringValue = ""
        tableView.reloadData()
    }

    func setMode(_ mode: LauncherMode, initialQuery: String = "") {
        if case .appSearch = currentMode {
            // A mode transition must not retain private rows for collapse animation.
            results = []
            rowsHeldForClip = []
            holdsRowsForCollapse = false
            tableView.reloadData()
        }
        currentMode = mode
        switch mode {
        case .fileSearch: break
        case .main, .clipboard, .appSearch: fileTypesUsesAll = nil
        }
        liquidResultsExpanded = false
        confirmationEntryID = nil
        searchField.stringValue = initialQuery
        appliedSearchResults = []
        appliedCategoryChips = .none
        appliedResizePolicy = .standard
        nativeSearchField.noteQueryChanged()
        inlineSuggestion = nil
        updateInlineSuggestionPresentation()
        updateModeChrome()
        updateSearchFieldResult()
        focusSearchField()
    }

    func updateFileTypeOption(isAvailable: Bool, usesAllTypes: Bool) {
        let option = isAvailable ? usesAllTypes : nil
        guard fileTypesUsesAll != option else { return }
        fileTypesUsesAll = option
        updateModeChrome()
    }

    func mainResultsWouldShrink(_ results: [RankedResult]) -> Bool {
        guard panel.isVisible else { return false }
        let count = results.count { $0.entry.kind != .status }
        let height = theme.panelHeight(resultCount: count, showsCategoryRow: theme.showsCategoryChips && count > 0)
        return height + 1 < (activeResizeTarget ?? panel.frame.height)
    }

    func prepareIcons(for entries: [SearchEntry], resolveNativeSettings: Bool = true) {
        iconCache.prewarm(
            entries,
            limit: LauncherSearchLimits.iconPrewarmCap,
            context: iconContext,
            resolveNativeSettings: resolveNativeSettings
        )
    }

    func setClipboardArtworkProvider(_ provider: ClipboardArtworkProvider?) {
        discardClipboardContent(except: [])
        iconCache.clipboardArtworkProvider = provider
    }

    func discardClipboardContent(except validIDs: Set<String>) {
        func wasRemoved(_ result: RankedResult) -> Bool {
            guard case .clipboardItem(let id) = result.entry.target else { return false }
            return !validIDs.contains(id)
        }
        let removedRows = results.contains(where: wasRemoved) || rowsHeldForClip.contains(where: wasRemoved)
        // The presentation input can contain rows hidden by the result cap or compact
        // main-search state. Deleted history must not return during an appearance refresh.
        appliedSearchResults.removeAll(where: wasRemoved)
        for row in preparedResultRows { row.discardClipboardContent(except: validIDs) }
        if searchFieldIconMemo?.kind == .clipboard { searchFieldIconMemo = nil }
        guard removedRows else { return }
        let selectedID = selectedResultID
        // Deleted history must not be retained by the normal collapsing-row animation.
        cancelPendingPanelMotion()
        results.removeAll(where: wasRemoved)
        rowsHeldForClip.removeAll(where: wasRemoved)
        holdsRowsForCollapse = false
        apply(appliedSearchResults, categoryChips: appliedCategoryChips, preservedSelectionID: selectedID,
              resizePolicy: appliedResizePolicy)
        for row in preparedResultRows { row.discardClipboardContent(except: validIDs) }
    }

    /// Origin used before the first live `show(on:)` and for AppKit tests. AppKit's default
    /// `(0, 0)` is the bottom-left of the desktop; constructing or interrupting a test panel
    /// must not flash the Minimal capsule there.
    static let automatedTestOrigin = NSPoint(x: -16_000, y: -16_000)

    func show(on screen: NSScreen?) {
        present(on: screen, origin: nil, animatesAppearance: true)
    }

    /// Presents a real key window off-screen so tests can use the field editor without
    /// placing the launcher on the developer's desktop.
    func showForAutomatedTests(animatesAppearance: Bool = false) {
        present(on: nil, origin: Self.automatedTestOrigin, animatesAppearance: animatesAppearance)
    }

    private var presentationForegroundPID: pid_t?

    private func present(on screen: NSScreen?, origin: NSPoint?, animatesAppearance: Bool) {
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        defer { NSAnimationContext.endGrouping() }
        presentationGeneration &+= 1
        presentationForegroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let generation = presentationGeneration
        cancelAppearMotion()
        if let appliedAppearance { applyAppearance(appliedAppearance) }
        needsPresentationIconRefresh = true
        presentationSessionActive = true
        liquidResultsExpanded = false
        // Keep Liquid Glass window-backed while hidden. Reattaching the effect hierarchy in
        // the same transaction as orderFront leaves AppKit no committed backdrop in which to
        // prepare its glass sampling, so the global-hotkey presentation can appear opaque.
        if panel.contentView !== retainedContentView {
            panel.contentView = retainedContentView
        }
        searchField.stringValue = ""
        nativeSearchField.noteQueryChanged()
        holdsRowsForCollapse = false
        rowsHeldForClip = []
        results = []
        appliedSearchResults = []
        appliedCategoryChips = .none
        appliedResizePolicy = .standard
        categoryChips = .none
        categoryBar.configure(categoryChips, theme: theme)
        lastAppliedQuery = nil
        inlineSuggestion = nil
        updateInlineSuggestionPresentation()
        tableView.reloadData()
        updateSearchFieldResult()
        resetTableScrollPosition()
        updateResultsGeometry()
        resizePanel(to: desiredPanelHeight, display: false)
        confirmationEntryID = nil
        onQueryChanged?("")
        if let origin {
            var frame = panel.frame
            frame.origin = origin
            panel.setFrame(frame, display: false)
        } else {
            position(on: screen ?? NSScreen.main ?? NSScreen.screens.first)
        }
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        // Order and focus without exposing the hidden window's inactive glass or its
        // pre-editor contents. Input is ready in this turn, before the opening is revealed.
        panel.alphaValue = 0
        // NSPanel's nonactivating style claims keyboard focus while the preceding app
        // retains its active-window appearance and menu bar ownership.
        panel.orderFront(nil)
        focusSearchField(movingCaretToEnd: true)
        if !panel.isKeyWindow { panel.makeKey() }
        if animatesAppearance { beginAppearMotion() } else { panel.alphaValue = 1 }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.contentView?.displayIfNeeded()
        if theme.surface == .glass { liquidGlassSurface.finishAppearanceFade() }
        if panel.hasShadow { panel.invalidateShadow() }
        warmFirstExpansionDisplay()
        // Menu tracking and Space transitions can delay key-window
        // commitment. Reassert the field editor on the next AppKit turn as well.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.restoreSearchFocusIfVisible()
        }
    }

    /// Pays AppKit's one-time result-table display before the first Minimal growth, so that
    /// cost does not sit between the keystroke and the start of the expansion.
    private func warmFirstExpansionDisplay() {
        guard theme.design == .minimal, !hasWarmedExpansionDisplay, !didScheduleExpansionWarmup else { return }
        didScheduleExpansionWarmup = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.performFirstExpansionWarmup() }
        }
    }

    private func performFirstExpansionWarmup() {
        didScheduleExpansionWarmup = false
        guard theme.design == .minimal, !hasWarmedExpansionDisplay,
              panel.isVisible, results.isEmpty, !isExpansionAnimationInFlight else { return }
        let originalFrame = panel.frame
        let viewportHeight = theme.resultsViewportHeight(resultCount: theme.visibleResultCount)
        isWarmingResultTable = true
        // The viewport starts at the bottom edge of the compact bar and grows downward,
        // outside the window, so this display is clipped.
        scrollView.isHidden = false
        setResultsViewportMotionHeight(viewportHeight)
        tableView.reloadData()
        panel.contentView?.layoutSubtreeIfNeeded()
        tableView.displayIfNeeded()
        if let surface = retainedContentView?.subviews.first {
            let originalSurfaceFrame = surface.frame
            surface.frame.size.height = theme.panelHeight(resultCount: theme.visibleResultCount)
            surface.layoutSubtreeIfNeeded()
            surface.frame = originalSurfaceFrame
        }
        isWarmingResultTable = false
        tableView.reloadData()
        setResultsViewportMotionHeight(nil)
        updateResultsGeometry()
        if panel.frame != originalFrame {
            panel.setFrame(originalFrame, display: false, animate: false)
        }
        hasWarmedExpansionDisplay = true
    }

    /// Reasserts the field responder after AppKit commits a delayed key-window transition.
    func restoreSearchFocusIfVisible() {
        guard panel.isVisible,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == presentationForegroundPID,
              NSApp.keyWindow == nil || NSApp.keyWindow === panel else { return }
        let responder = panel.firstResponder
        guard responder == nil || responder === panel || responder === searchField
                || responder === searchField.currentEditor() else { return }
        if !panel.isKeyWindow { panel.makeKey() }
        focusSearchField(movingCaretToEnd: false)
    }

    func dismiss(notify: Bool = true) {
        presentationGeneration &+= 1
        alignmentGuides.hide()
        guard panel.isVisible else {
            cancelPendingPanelMotion()
            cancelAppearMotion()
            motionClock.stop()
            // A panel configured with hidesOnDeactivate can become non-visible just before
            // AppKit delivers its resign-key callback. Finish any queued restyle here so the
            // next hotkey only reattaches the already-prepared view hierarchy.
            if let pendingAppearance { applyAppearanceNow(pendingAppearance) }
            finishPresentationSession(notify: notify)
            return
        }
        isProgrammaticallyHiding = true
        if isNativeWindowDragActive {
            finishNativeWindowDrag()
        }
        panel.makeFirstResponder(nil)
        panel.endEditing(for: nil)
        panel.acceptsMouseMovedEvents = false
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
        retainedContentView = panel.contentView
        // Restore opacity and rest geometry only after ordering out. Cancelling during the
        // fade must not reveal a fully bright frame before the window disappears.
        holdsRowsForCollapse = false
        rowsHeldForClip = []
        cancelPendingPanelMotion()
        cancelAppearMotion()
        motionClock.stop()
        if let pendingAppearance { applyAppearanceNow(pendingAppearance) }
        isProgrammaticallyHiding = false
        confirmationEntryID = nil
        finishPresentationSession(notify: notify)
    }

    private func finishPresentationSession(notify: Bool) {
        guard presentationSessionActive else { return }
        presentationSessionActive = false
        // Restore any temporarily hidden Broccoli windows before reactivating the app that
        // owned focus. This keeps Settings behind an external app, while allowing it to become
        // key again when Settings itself invoked the launcher.
        onDidHide?()
        if notify { onDismiss?() }
    }

    /// `categoryChips` are the main Liquid Glass search's category filter, already applied
    /// to `results` by the coordinator.
    func apply(
        _ results: [RankedResult],
        preservingSelection: Bool = false,
        categoryChips: LauncherCategoryChips = .none,
        preservedSelectionID: String? = nil,
        resizePolicy: LauncherResultResizePolicy = .standard
    ) {
        // Search completions can arrive inside another AppKit animation context. All row,
        // glass, and window changes belong to one nonanimated update, including selection.
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        defer { NSAnimationContext.endGrouping() }
        appliedSearchResults = results
        appliedCategoryChips = categoryChips
        appliedResizePolicy = resizePolicy
        let query = searchField.stringValue
        let shouldResetScroll = query != lastAppliedQuery
        lastAppliedQuery = query
        let selectionWasVisible = isResultRowFullyVisible(tableView.selectedRow)
        // A new query starts on its best match. Carrying the previous pick over let it land
        // below the visible rows while the list scrolled back to the top. Refreshes of the
        // same query, such as streamed file matches, keep the user's selection.
        let selectedEntryID: String? = if let preservedSelectionID { preservedSelectionID }
        else if preservingSelection,
                                          !shouldResetScroll,
                                          !holdsRowsForCollapse,
                                          self.results.indices.contains(tableView.selectedRow) {
            self.results[tableView.selectedRow].entry.id
        } else {
            nil
        }
        let emptyCategory = theme.showsCategoryChips
            && LauncherSearchFieldAccessoryPolicy.hasVisibleQuery(query)
            && !categoryChips.isEmpty
            ? categoryChips.active : nil
        let candidate = LauncherInlineSuggestionManager.suggestion(
            from: results, mode: currentMode, emptyCategory: emptyCategory)
        if candidate?.entry.kind == .calculator {
            // Resolve geometry only for a measured answer; ordinary search publication
            // does not need an extra layout pass.
            nativeSearchField.superview?.layoutSubtreeIfNeeded()
        }
        let calculatorFitsInline = candidate.map {
            $0.entry.kind != .calculator || nativeSearchField.canFitInlineSuggestion(
                LauncherInlineSuggestionManager.presentationText(for: $0, query: query)
            )
        } ?? true
        inlineSuggestion = LauncherInlineSuggestionManager.suggestion(
            from: results, mode: currentMode, emptyCategory: emptyCategory,
            calculatorFitsInline: calculatorFitsInline)
        let listedResults = results.filter {
            $0.entry.id != inlineSuggestion?.entry.id
        }
        // A status row cannot be selected. Showing one would open the result area with
        // nothing to act on, which is what “Continue typing” and “No files found” did.
        let hasSelectableResult = listedResults.contains { $0.entry.kind != .status }
        let visibleResults = hasSelectableResult
            ? Array(listedResults.prefix(LauncherSearchLimits.resultSetCap))
            : []
        // The reference interface keeps its initial Liquid Glass presentation as a single search capsule.
        // Recent results remain available to the other designs and specialized modes, but the
        // main Liquid Glass launcher expands only after the user supplies a query.
        let suppressesEmptyMainResults = theme.design == .liquidGlass
            && currentMode == .main
            && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let nextResults = suppressesEmptyMainResults ? [] : visibleResults
        let mountedResults = self.results + rowsHeldForClip
        // Ordinary search installs only the current result set, including when it is
        // shorter. Surplus rows from the previous query must not appear below it.
        let canClipRows = resizePolicy == .standard && panel.isVisible && cachedExpansionAnimationDuration > 0
        // A narrowed category with no rows keeps the chips over an empty list. It is not
        // a collapse, so the mounted rows are not held for the window edge to clip.
        let keepsEmptyCategory = theme.showsCategoryChips
            && currentMode == .main
            && categoryChips.active != nil
            && !categoryChips.isEmpty
        let retainsRows = canClipRows && !mountedResults.isEmpty && nextResults.isEmpty && !keepsEmptyCategory
        holdsRowsForCollapse = retainsRows
        if retainsRows, !rowsHeldForClip.isEmpty {
            // A full collapse clips every row that is already on screen, including surplus
            // from a shrink that has not finished.
            self.results = mountedResults
            rowsHeldForClip = []
        } else if !retainsRows {
            rowsHeldForClip = canClipRows && !keepsEmptyCategory && nextResults.count < mountedResults.count
                ? Array(mountedResults.dropFirst(nextResults.count))
                : []
        }
        updateInlineSuggestionPresentation()
        if retainsRows {
            // Leave the mounted rows in place. The shrinking window clips them, and the
            // table is cleared when that motion ends. The chips above them stay as well.
            updateLiquidPresentationState()
        } else {
            self.results = nextResults
            self.categoryChips = theme.showsCategoryChips && currentMode == .main
                && (!nextResults.isEmpty || keepsEmptyCategory)
                ? categoryChips
                : .none
            categoryBar.configure(self.categoryChips, theme: theme)
            updateLiquidPresentationState()
            // Pin the complete viewport before reloading rows can trigger layout. The
            // compact window must not first grow to Auto Layout's minimum list height.
            updateResultsGeometry()
            if !self.results.contains(where: { $0.entry.id == confirmationEntryID }) {
                confirmationEntryID = nil
            }
            if let inlineSuggestion,
               selectedEntryID == nil || selectedEntryID == inlineSuggestion.entry.id {
                performAutomaticSelectionChange {
                    tableView.deselectAll(nil)
                    tableView.reloadData()
                    refreshSelectionAppearance()
                }
            } else {
                // Select before reloading. A reload that finds no selection builds every
                // row unselected, and the accent then disappears and returns a moment later.
                reloadResultsPreservingSelection(selectedEntryID)
            }
            if shouldResetScroll {
                resetTableScrollPosition()
            } else if selectionWasVisible {
                scrollSelectedRowVisible()
            }
        }
        updateSearchFieldResult()
        updateHeight()
        if needsPresentationIconRefresh, !results.isEmpty {
            needsPresentationIconRefresh = false
            refreshDisplayedNativeIcons()
        }
    }

    func showConfirmation(for entryID: String) {
        let selectedID = selectedResultID
        confirmationEntryID = entryID
        reloadResultsPreservingSelection(selectedID)
    }

    func clearConfirmation() {
        guard confirmationEntryID != nil else { return }
        let selectedID = selectedResultID
        confirmationEntryID = nil
        reloadResultsPreservingSelection(selectedID)
    }

    func showError(_ error: Error, automationRelated: Bool) {
        dismiss(notify: false)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Broccoli couldn’t run that action"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        if automationRelated { alert.addButton(withTitle: "Open Privacy Settings") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func showAutomationDenied(actionTitle: String) {
        dismiss(notify: false)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(actionTitle)” Needs Automation Access"
        alert.informativeText = "macOS has denied Broccoli permission to control System Events. The action was not run. You can enable Broccoli in Privacy & Security settings."
        alert.addButton(withTitle: "Open Privacy Settings")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openAutomationPrivacySettings()
        }
    }

    func showAutomationUnavailable(actionTitle: String) {
        dismiss(notify: false)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(actionTitle)” Is Unavailable"
        alert.informativeText = "macOS System Events is not available right now. Broccoli did not run the action."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func openAutomationPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if isWarmingResultTable {
            return min(theme.visibleResultCount, preparedResultRows.count)
        }
        return results.count + rowsHeldForClip.count
    }

    private func displayedResult(at row: Int) -> RankedResult? {
        if results.indices.contains(row) { return results[row] }
        let heldIndex = row - results.count
        guard rowsHeldForClip.indices.contains(heldIndex) else { return nil }
        return rowsHeldForClip[heldIndex]
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if isWarmingResultTable, preparedResultRows.indices.contains(row) {
            return preparedResultRows[row]
        }
        guard let result = displayedResult(at: row), preparedResultRows.indices.contains(row) else {
            return nil
        }
        // Views are prepared up to the bounded result-set cap so scrolling beyond the
        // viewport never allocates row chrome on the first keystroke.
        let view = preparedResultRows[row]
        let isHeldRow = !results.indices.contains(row)
        let icon = iconCache.image(for: result.entry, context: iconContext)
        view.configure(
            result: result,
            icon: icon,
            settingsBadge: result.entry.kind == .systemSetting
                ? iconCache.systemSettingsBadge(for: icon, context: iconContext)
                : nil,
            confirmation: confirmationEntryID == result.entry.id,
            row: row,
            selected: !isHeldRow && tableView.selectedRow == row,
            theme: theme,
            shortcutSlot: isHeldRow ? LauncherNumericShortcut.maximum : shortcutSlot(for: row)
        )
        return view
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isApplyingSelection else { return }
        confirmationEntryID = nil
        refreshSelectionAppearance()
        updateHeaderSeparatorVisibility()
        updateSearchFieldResult()
        onSelectionChanged?()
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        let selectable = !holdsRowsForCollapse && resultsBelongToQuery
            && results.indices.contains(row) && results[row].entry.kind != .status
        guard selectable else { return false }
        noteUserDirectedSelection()
        if tableView.selectedRow == row {
            refreshSelectionAppearance()
        }
        return true
    }

    func tableView(
        _ tableView: NSTableView,
        selectionIndexesForProposedSelection proposedSelectionIndexes: IndexSet
    ) -> IndexSet {
        guard resultsBelongToQuery else { return tableView.selectedRowIndexes }
        guard let row = proposedSelectionIndexes.first,
              proposedSelectionIndexes.count == 1,
              results.indices.contains(row),
              results[row].entry.kind != .status else {
            return proposedSelectionIndexes
        }
        noteUserDirectedSelection()
        if tableView.selectedRow == row {
            refreshSelectionAppearance()
        }
        return proposedSelectionIndexes
    }

    func controlTextDidChange(_ obj: Notification) {
        nativeSearchField.noteQueryChanged(isEditing: true)
        confirmationEntryID = nil
        if searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            liquidResultsExpanded = false
        }
        onQueryChanged?(searchField.stringValue)
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            let movingUp = commandSelector == #selector(NSResponder.moveUp(_:))
            let event = NSApp.currentEvent
            // Accessibility and programmatic commands can arrive while AppKit is
            // processing a notification event. isARepeat is valid only for keys.
            let isRepeat = LauncherArrowRepeatGate.isRepeatingKeyEvent(event)
            guard arrowRepeatGate.allow(isRepeat: isRepeat) else { return true }
            handle(movingUp ? .up : .down)
        case #selector(NSResponder.insertNewline(_:)):
            handle(NSApp.currentEvent?.modifierFlags.contains(.command) == true ? .reveal : .execute)
        case #selector(NSResponder.insertTab(_:)):
            handle(.enterSelectedMode)
        case #selector(NSResponder.deleteBackward(_:)):
            guard canLeaveSubmode(with: textView) else { return false }
            handle(.dismiss)
        case #selector(NSResponder.cancelOperation(_:)):
            handle(.cancel)
        default:
            return false
        }
        return true
    }

    /// Tab follows the highlighted row into a mode. Other results stay on Return.
    private func selectedModeResult() -> RankedResult? {
        guard results.indices.contains(tableView.selectedRow) else { return nil }
        let selected = results[tableView.selectedRow]
        return LauncherModeController.modeEnteredByTab(on: selected.entry) == nil ? nil : selected
    }

    /// An empty Files or Clipboard field has nothing left to delete. Backspace returns to
    /// the main launcher instead of closing it.
    private func canLeaveSubmode(with textView: NSTextView) -> Bool {
        guard currentMode != .main else { return false }
        guard searchField.stringValue.isEmpty, textView.string.isEmpty else { return false }
        guard !textView.hasMarkedText() else { return false }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !isProgrammaticallyHiding else { return }
        // A click in another application already chose the next owner of focus. Hide the
        // launcher without reactivating the application that preceded Command-Space.
        dismiss(notify: false)
    }

    func windowDidMove(_ notification: Notification) {
        updateNativeDragGuides()
        // `performDrag(with:)` returns immediately. If the drag already ended without a
        // delivered mouse-up, the last move is the signal to persist origin.
        finishNativeWindowDragIfMouseIsUp()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        focusSearchField(movingCaretToEnd: false)
    }

    private func configurePanel() {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.title = "Broccoli Launcher"
        panel.setAccessibilityLabel("Broccoli Launcher")
        panel.appearance = theme.appearance
        panel.hasShadow = theme.hasShadow
        panel.animationBehavior = .none
        // Claim keyboard focus immediately; the nonactivating panel leaves its caller active.
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        // Resignation is handled explicitly by windowDidResignKey. Automatic panel hiding can
        // happen before that delegate callback and leave isVisible out of sync with the launch
        // session, causing the next global shortcut to restore an old app instead of opening.
        panel.hidesOnDeactivate = false
        panel.isMovable = true
        panel.acceptsMouseMovedEvents = false
        panel.ignoresMouseEvents = true
        panel.delegate = self
        panel.onCommand = { [weak self] command in self?.handle(command) }
        panel.onPotentialMove = { [weak self] event in
            self?.handlePotentialMove(with: event) ?? false
        }
    }

    private func configureContent() {
        // These controls survive a structural theme change. Removing them from a parent
        // does not remove their own height/width constraints, so retire our previous layout.
        NSLayoutConstraint.deactivate(contentConstraints)
        resultsMotionHeightConstraint?.isActive = false
        nativeSearchField.removeFromSuperview()
        liquidGlassSurface.removeFromSuperview()
        headerSeparator.removeFromSuperview()
        categoryBar.removeFromSuperview()
        scrollView.removeFromSuperview()
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        // NSWindow derives a fitting size from constraints installed directly below its
        // content view. A constrained effect view previously became that root, so
        // AppKit repeatedly collapsed the 432-point panel to the search field's 70-point
        // minimum. Keep the window boundary frame-based and put all constrained content one
        // level below it. The host has no intrinsic size and always follows the panel frame.
        let host = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        if theme.surface == .glass {
            // The window shadow follows the composited window contents. The glass and its
            // content clip keep everything inside the rounded outline, so rectangular corner
            // pixels never reach WindowServer. Clipping the host as well would antialias the
            // glass's own edge a second time.
            host.wantsLayer = true
        }

        // The material surface and the native window shadow must share the same boundary. An
        // inset surface inside a larger transparent window produces a separated outer rim.
        let surfaceFrame = host.bounds
        let surface: NSView
        switch theme.surface {
        case .glass:
            liquidGlassSurface.updateAppearance(theme)
            liquidGlassSurface.frame = surfaceFrame
            liquidGlassSurface.layoutSubtreeIfNeeded()
            liquidGlassSurface.setContentView(content)
            surface = liquidGlassSurface
        case .ultraThick, .opaque, .blurredFill:
            let material = LauncherMinimalMaterialSurfaceView(
                frame: host.bounds,
                isDark: theme.isDark,
                increasedContrast: theme.environment.increasesContrast,
                fill: theme.surfaceFill
            )
            material.setContentView(content)
            surface = material
        }
        surface.frame = surfaceFrame
        surface.translatesAutoresizingMaskIntoConstraints = true
        surface.autoresizingMask = [.width, .height]
        host.addSubview(surface)
        retainedContentView = host
        // A hidden NSWindow may safely retain its content hierarchy. Native glass needs this
        // persistent window association so its backdrop is ready before the next hotkey.
        panel.contentView = host

        let searchField = self.searchField
        searchField.translatesAutoresizingMaskIntoConstraints = false
        nativeSearchField.setCenteredPlaceholder(nil)
        searchField.backgroundColor = .clear
        searchField.drawsBackground = false
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.usesSingleLineMode = true
        searchField.focusRingType = .none
        LauncherNativeSearchFieldStyle.apply(
            to: nativeSearchField,
            metrics: theme.searchMetrics,
            iconColor: theme.searchIconColor,
            placeholderColor: theme.searchPlaceholderColor
        )
        searchField.textColor = theme.searchTextColor
        searchField.setAccessibilityLabel("Search Broccoli")
        searchField.setAccessibilityHelp("Type to search applications, settings, and actions")
        searchField.delegate = self
        content.addSubview(searchField)
        panel.initialFirstResponder = searchField

        if tableView.tableColumns.isEmpty {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
            column.resizingMask = .autoresizingMask
            tableView.addTableColumn(column)
        }
        tableView.headerView = nil
        tableView.rowSizeStyle = .custom
        tableView.usesAutomaticRowHeights = false
        tableView.rowHeight = theme.rowHeight
        tableView.intercellSpacing = NSSize(width: 0, height: theme.rowSpacing)
        // The custom ResultRowView owns selection chrome for every design; full-width table
        // geometry keeps its rounded selection aligned with each theme's result insets.
        // Full-width keeps the selection on the row edges. AppKit still insets the cell by
        // LauncherMinimalMetrics.resultTableHorizontalInset; the row does not add it again.
        tableView.style = theme.resultTableStyle
        tableView.selectionHighlightStyle = .none
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.setAccessibilityLabel("Search results")

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        // Bottom breathing room is already part of desiredPanelHeight. Applying it here too
        // makes the document slightly taller than the viewport and causes the visible jump.
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.onScroll = { [weak self] in
            self?.refreshShortcutBadges()
        }
        content.addSubview(scrollView)
        categoryBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(categoryBar)
        let resultsChrome: NSView = scrollView
        let hasResults = presentsResultViewport
        let resultInsets = theme.resultVerticalInsets(resultCount: hasResults ? results.count : 0)
        let resultsTopConstraint = resultsChrome.topAnchor.constraint(
            equalTo: content.topAnchor,
            constant: theme.resultsTopOffset(
                resultCount: hasResults ? results.count : 0,
                showsCategoryRow: presentsCategoryRow
            )
        )
        let resultsBottomConstraint = resultsChrome.bottomAnchor.constraint(
            equalTo: content.bottomAnchor,
            constant: -resultInsets.bottom
        )
        self.resultsTopConstraint = resultsTopConstraint
        self.resultsBottomConstraint = resultsBottomConstraint
        resultsMotionHeightConstraint = resultsChrome.heightAnchor.constraint(equalToConstant: 0)
        scrollView.isHidden = !hasResults
        let searchChrome: NSView = searchField
        let searchHeightConstraint = searchChrome.heightAnchor.constraint(
            equalToConstant: theme.searchHeight - theme.searchControlVerticalInset * 2)
        searchHeightConstraint.identifier = "Broccoli.searchHeight"
        var constraints = [
            searchChrome.trailingAnchor.constraint(
                equalTo: content.trailingAnchor,
                constant: -theme.searchHorizontalInset
            ),
            // This is the AppKit equivalent of CSS center alignment: theme height changes do
            // not require separate icon, placeholder, or baseline corrections.
            searchChrome.centerYAnchor.constraint(
                equalTo: content.topAnchor,
                constant: theme.searchCenterY
            ),
            searchHeightConstraint,
            resultsChrome.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: theme.resultHorizontalInset),
            resultsTopConstraint,
            resultsBottomConstraint,
            searchChrome.leadingAnchor.constraint(
                equalTo: content.leadingAnchor,
                constant: theme.searchLeadingInset
            ),
            // The chips scroll under the panel's own edges, so the bar spans its full width.
            categoryBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            categoryBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            categoryBar.topAnchor.constraint(equalTo: content.topAnchor, constant: theme.searchHeight),
            categoryBar.heightAnchor.constraint(equalToConstant: LauncherLiquidGlassMetrics.categoryRowHeight),
        ]
        categoryBar.isHidden = !presentsCategoryRow
        categoryBar.configure(categoryChips, theme: theme)
        constraints.append(resultsChrome.trailingAnchor.constraint(
            equalTo: content.trailingAnchor,
            constant: -theme.resultHorizontalInset
        ))
        if theme.showsHeaderSeparator {
            headerSeparator.translatesAutoresizingMaskIntoConstraints = false
            headerSeparator.color = theme.headerSeparatorColor
            headerSeparator.lineThickness = theme.headerSeparatorThickness
            headerSeparator.angleDegrees = theme.headerSeparatorAngleDegrees
            headerSeparator.isHidden = !theme.shouldShowHeaderSeparator(
                hasResults: hasResults,
                selectedRow: tableView.selectedRow
            )
            content.addSubview(headerSeparator)
            constraints += [
                headerSeparator.leadingAnchor.constraint(
                    equalTo: content.leadingAnchor,
                    constant: theme.headerSeparatorLeadingInset
                ),
                headerSeparator.trailingAnchor.constraint(
                    equalTo: content.trailingAnchor,
                    constant: -theme.headerSeparatorTrailingInset
                ),
                headerSeparator.topAnchor.constraint(
                    equalTo: content.topAnchor,
                    constant: theme.headerSeparatorTopInset
                ),
                headerSeparator.heightAnchor.constraint(
                    equalToConstant: theme.headerSeparatorLayoutHeight
                ),
            ]
        }
        contentConstraints = constraints
        NSLayoutConstraint.activate(contentConstraints)
        applyInkBlend()
        updateModeChrome()
        updateInlineSuggestionPresentation()
        tableView.rowHeight = theme.rowHeight
        tableView.reloadData()
        resetTableScrollPosition()
        refreshSelectionAppearance()
        updateHeaderSeparatorVisibility()
    }

    private func handle(_ command: SearchFieldCommand) {
        switch command {
        case .up, .down, .execute, .enterSelectedMode, .reveal, .executeIndex:
            onPrepareResultInteraction?()
            guard resultsBelongToQuery else { return }
        default: break
        }
        if holdsRowsForCollapse {
            switch command {
            case .up, .down, .enterSelectedMode, .reveal, .executeIndex: return
            case .execute:
                if let inlineSuggestion, inlineSuggestion.entry.target != .none {
                    onExecute?(inlineSuggestion)
                }
                return
            default: break
            }
        }
        switch command {
        case .up:
            revealCompactLiquidResultsIfNeeded()
            noteUserDirectedSelection()
            guard let row = LauncherSelection.nextRow(
                currentRow: tableView.selectedRow,
                movingUp: true,
                results: results
            ) else {
                refreshSelectionAppearance()
                return
            }
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            scrollSelectedRowVisible()
        case .down:
            revealCompactLiquidResultsIfNeeded()
            noteUserDirectedSelection()
            guard let row = LauncherSelection.nextRow(
                currentRow: tableView.selectedRow,
                movingUp: false,
                results: results
            ) else {
                refreshSelectionAppearance()
                return
            }
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            scrollSelectedRowVisible()
        case .execute:
            if results.indices.contains(tableView.selectedRow) {
                onExecute?(results[tableView.selectedRow])
            } else if let inlineSuggestion, inlineSuggestion.entry.target != .none {
                onExecute?(inlineSuggestion)
            }
        case .enterSelectedMode:
            guard let selected = selectedModeResult() else { return }
            if case .appSearch(let scope, _) = LauncherModeController.modeEnteredByTab(on: selected.entry) {
                onEnterAppSearch?(scope)
            } else {
                onExecute?(selected)
            }
        case .reveal:
            let row = max(0, tableView.selectedRow)
            guard results.indices.contains(row) else { return }
            onReveal?(results[row])
        case .preferences:
            onPreferences?()
        case .executeIndex(let slot):
            let row = firstFullyVisibleResultRow() + slot
            guard slot < LauncherNumericShortcut.limit(visibleResultCount: theme.visibleResultCount),
                  results.indices.contains(row),
                  shortcutSlot(for: row) == slot,
                  results[row].entry.kind != .status else { return }
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            refreshSelectionAppearance()
            onExecute?(results[row])
        case .cancel:
            if let onEscape { onEscape() } else { handle(.dismiss) }
        case .dismiss:
            if let onCancel { onCancel() } else { dismiss() }
        case .cycleCategory(let forward):
            onCycleCategory?(forward)
        case .toggleFileTypes:
            if let usesAll = fileTypesUsesAll { onChangeFileTypes?(!usesAll) }
        }
    }

    private var resultsBelongToQuery: Bool {
        currentMode != .main || lastAppliedQuery == query
    }

    private func focusSearchField(movingCaretToEnd: Bool = true) {
        guard panel.isVisible, searchField.isEnabled, searchField.isEditable,
              searchField.acceptsFirstResponder else { return }
        let previousSelection = (searchField.currentEditor() as? NSTextView)?.selectedRange()
        guard panel.makeFirstResponder(searchField) else { return }
        nativeSearchField.configureCurrentFieldEditor()
        guard let editor = searchField.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = theme.searchTextColor
        editor.textColor = theme.searchTextColor
        editor.backgroundColor = .clear
        if movingCaretToEnd {
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        } else if let previousSelection,
                  NSMaxRange(previousSelection) <= editor.string.utf16.count {
            editor.selectedRange = previousSelection
        }
    }

    private func applyInkBlend() {
        nativeSearchField.setInkBlend(
            field: theme.searchFieldInkBlend,
            accessories: theme.searchAccessoryInkBlend,
            accessoryCeiling: theme.searchAccessoryInkCeiling
        )
        nativeSearchField.setCompletionInk(theme.searchCompletionInk)
        LauncherInkBlend.apply(theme.headerSeparatorInkBlend, to: headerSeparator)
        updateSearchFieldResult()
    }

    private func updateModeChrome() {
        panel.offersFileTypeShortcut = fileTypesUsesAll != nil
        let placeholder: String
        switch currentMode {
        case .main:
            nativeSearchField.setScope(nil)
            // Minimal's collapsed bar is only the caret. The words appear when typing.
            placeholder = LauncherNativeSearchFieldStyle.mainPlaceholderText(for: theme.design)
        case .fileSearch:
            if let usesAll = fileTypesUsesAll {
                nativeSearchField.setScope(usesAll ? "All Types ▾" : "Files ▾") { [weak self] token in
                    self?.showFileTypeMenu(at: token)
                }
            } else {
                nativeSearchField.setScope("Files")
            }
            placeholder = "Search files and document contents"
        case .appSearch(let scope, _):
            nativeSearchField.setScope(scope.title)
            placeholder = "Search \(scope.title)"
        case .clipboard:
            nativeSearchField.setScope("Clipboard")
            placeholder = "Filter history"
        }
        searchField.setAccessibilityLabel(currentMode.searchTitle)
        let help: String = switch currentMode {
        case .main: "Type to search applications, settings, and actions"
        case .fileSearch:
            fileTypesUsesAll == nil
                ? "Type to search file names and paths in your selected search locations"
                : "Type to search file names and paths. Press Shift-Command-T to switch file types."
        case .appSearch(let scope, _): "Type to search \(scope.title). Press Return to open a result. Escape returns to global search."
        case .clipboard: "Type to filter clipboard history. Press Return to copy the selected item"
        }
        searchField.setAccessibilityHelp(help)
        if placeholder.isEmpty {
            nativeSearchField.setCenteredPlaceholder(nil)
        } else {
            nativeSearchField.setCenteredPlaceholder(
                LauncherNativeSearchFieldStyle.placeholder(
                    placeholder,
                    metrics: nativeSearchField.searchMetrics,
                    color: theme.searchPlaceholderColor
                )
            )
        }
    }

    private func showFileTypeMenu(at token: LauncherSearchScopeTokenView) {
        guard let usesAll = fileTypesUsesAll else { return }
        let menu = NSMenu()
        for (title, allTypes) in [("Use File Type Settings", false), ("All Types", true)] {
            let item = NSMenuItem(title: title, action: #selector(pickFileTypes(_:)), keyEquivalent: "")
            item.target = self
            item.tag = allTypes ? 1 : 0
            item.state = usesAll == allTypes ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: token.bounds.minX, y: token.bounds.minY), in: token)
    }

    @objc private func pickFileTypes(_ item: NSMenuItem) {
        onChangeFileTypes?(item.tag == 1)
    }

    /// The search field shows the selected row's icon and completes its title. The table's
    /// selection stays the only selection; the field follows it.
    private func updateSearchFieldResult() {
        let selected = !holdsRowsForCollapse && results.indices.contains(tableView.selectedRow)
            ? results[tableView.selectedRow] : nil
        let result = LauncherSearchFieldAccessoryPolicy.accessoryResult(
            selected: selected,
            showsAccessories: theme.showsSearchResultAccessories,
            mode: currentMode,
            showsInlineSuggestion: inlineSuggestion != nil
        )
        nativeSearchField.setSelectedResult(result.map { result in
            LauncherSearchFieldResult(
                title: theme.displayedTitle(for: result.entry),
                kind: result.entry.kind,
                icon: searchFieldIcon(for: result.entry)
            )
        })
    }

    /// The row's own image, so a symbol result shows the same plate. Arrow keys revisit the
    /// same few results, so the last plate is reused rather than redrawn.
    private func searchFieldIcon(for entry: SearchEntry) -> NSImage? {
        guard let source = iconCache.searchFieldIcon(for: entry, context: iconContext) else { return nil }
        if let memo = searchFieldIconMemo, memo.source === source, memo.kind == entry.kind,
           memo.isDark == theme.isDark {
            return memo.image
        }
        let image = ResultRowView.displayedIcon(source, for: entry, theme: theme)
        searchFieldIconMemo = (source, entry.kind, theme.isDark, image)
        return image
    }

    private func updateInlineSuggestionPresentation() {
        nativeSearchField.setInlineSuggestion(
            inlineSuggestion.map {
                LauncherInlineSuggestionManager.presentationText(
                    for: $0,
                    query: searchField.stringValue
                )
            },
            color: theme.resultSubtitleColor,
            accessibilityLabel: inlineSuggestion.map {
                LauncherInlineSuggestionManager.accessibilityLabel(
                    for: $0,
                    query: searchField.stringValue
                )
            },
            allowsTruncation: inlineSuggestion?.entry.kind != .calculator
        )
    }

    private func updateHeight() {
        updateResultsGeometry()
        resizePanel(to: desiredPanelHeight, display: true)
    }

    private var desiredPanelHeight: CGFloat {
        if holdsRowsForCollapse {
            return theme.searchHeight
        }
        if theme.design == .liquidGlass,
           currentMode == .main,
           !presentsResultViewport,
           !presentsCategoryRow {
            return theme.searchHeight
        }
        return theme.panelHeight(resultCount: results.count, showsCategoryRow: presentsCategoryRow)
    }

    private var presentsResultViewport: Bool {
        guard !results.isEmpty else { return false }
        guard theme.design == .liquidGlass, currentMode == .main else { return true }
        return liquidResultsExpanded
    }

    /// The chips show with the rows they narrow, stay while a collapse clips both, and
    /// stay above an empty list when the active category has no rows.
    private var presentsCategoryRow: Bool {
        guard theme.showsCategoryChips, !categoryChips.isEmpty else { return false }
        return holdsRowsForCollapse || presentsResultViewport || categoryChips.active != nil
    }

    private func updateLiquidPresentationState() {
        guard theme.design == .liquidGlass, currentMode == .main else { return }
        guard !searchField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        else {
            liquidResultsExpanded = false
            return
        }
        // A match is useful only when it is visibly presented. Always open the result region
        // for a non-empty query, including the common single-result Finder/application case.
        liquidResultsExpanded = !results.isEmpty
    }

    private func revealCompactLiquidResultsIfNeeded() {
        guard theme.design == .liquidGlass,
              currentMode == .main,
              !liquidResultsExpanded,
              results.count > 1
        else { return }
        liquidResultsExpanded = true
        updateHeight()
    }

    private func resetTableScrollPosition() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func scrollSelectedRowVisible() {
        let row = tableView.selectedRow
        guard results.indices.contains(row), row < tableView.numberOfRows else { return }
        tableView.scrollRowToVisible(row)
        refreshShortcutBadges()
    }

    private func isResultRowFullyVisible(_ row: Int) -> Bool {
        guard results.indices.contains(row), row < tableView.numberOfRows else { return false }
        let visible = scrollView.documentVisibleRect
        let rect = tableView.rect(ofRow: row)
        return rect.minY >= visible.minY - 0.5 && rect.maxY <= visible.maxY + 0.5
    }

    /// ⌘1 is whichever result is in the top slot. Only the badge text changes.
    private func refreshShortcutBadges() {
        for row in 0..<min(results.count, tableView.numberOfRows) {
            guard let view = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultRowView else { continue }
            let text = results[row].entry.kind == .status || !theme.showsShortcuts
                ? nil
                : LauncherNumericShortcut.label(
                    forRow: shortcutSlot(for: row),
                    visibleResultCount: theme.visibleResultCount
                )
            view.setShortcutBadge(text)
        }
    }

    private func firstFullyVisibleResultRow() -> Int {
        fullyVisibleShortcutRows.lowerBound
    }

    private func shortcutSlot(for row: Int) -> Int {
        let visible = fullyVisibleShortcutRows
        return visible.contains(row) ? row - visible.lowerBound : LauncherNumericShortcut.maximum
    }

    private var fullyVisibleShortcutRows: Range<Int> {
        LauncherNumericShortcut.fullyVisibleRows(offset: resultsScrollOffset,
                                                  pitch: theme.rowHeight + theme.rowSpacing,
                                                  count: theme.visibleResultCount)
    }

    private func updateResultsGeometry() {
        // While a collapse is clipping the current rows, keep the insets and the divider
        // where they were. Recomputing them for an empty query lifts the list and removes
        // the line before the window has shrunk.
        let hasResults = holdsRowsForCollapse || presentsResultViewport
        let insets = theme.resultVerticalInsets(resultCount: hasResults ? results.count : 0)
        // Replace the bottom pin before publishing larger top/bottom insets. Even a
        // hidden or Reduce Motion resize still starts in the compact content frame;
        // pinning both edges there would require a negative scroll-view height.
        if holdsRowsForCollapse {
            if resultsMotionHeightConstraint?.isActive == false, !scrollView.isHidden {
                setResultsViewportMotionHeight(scrollView.frame.height)
            }
        } else if desiredPanelHeight > panel.frame.height {
            setResultsViewportMotionHeight(theme.resultsViewportHeight(resultCount: hasResults ? results.count : 0))
        }
        resultsTopConstraint?.constant = theme.resultsTopOffset(
            resultCount: hasResults ? results.count : 0,
            showsCategoryRow: presentsCategoryRow
        )
        resultsBottomConstraint?.constant = -insets.bottom
        if !holdsRowsForCollapse, !isExpansionAnimationInFlight,
           desiredPanelHeight <= panel.frame.height {
            setResultsViewportMotionHeight(nil)
        }
        categoryBar.isHidden = !presentsCategoryRow
        scrollView.isHidden = !hasResults
        updateHeaderSeparatorVisibility()
    }

    /// While the window grows or fully collapses, the viewport keeps a fixed height, so the
    /// window's rounded bottom edge is the only thing that reveals or clips the rows. Pinned
    /// above that edge, the viewport cut the rows along a second, straight line, and its
    /// insets made AppKit enlarge a compact window to their minimum height before a growth
    /// began, so the divider appeared on an empty strip that then opened beneath it.
    private func setResultsViewportMotionHeight(_ height: CGFloat?) {
        guard let pinned = resultsBottomConstraint,
              let fixed = resultsMotionHeightConstraint
        else { return }
        if let height {
            fixed.constant = max(0, height)
            guard !fixed.isActive else { return }
            NSLayoutConstraint.deactivate([pinned])
            NSLayoutConstraint.activate([fixed])
        } else if fixed.isActive {
            // Cancellation can happen midway through growth or at a spring's short
            // collapse frame. Keep the viewport independent until the current frame
            // can contain its required top and bottom insets without negative height.
            let minimumHeight = (resultsTopConstraint?.constant ?? 0) - pinned.constant
            guard panel.frame.height >= minimumHeight else { return }
            NSLayoutConstraint.deactivate([fixed])
            NSLayoutConstraint.activate([pinned])
        }
    }

    private func updateHeaderSeparatorVisibility() {
        headerSeparator.isHidden = !theme.shouldShowHeaderSeparator(
            hasResults: holdsRowsForCollapse || presentsResultViewport || presentsCategoryRow,
            selectedRow: tableView.selectedRow
        )
        updateHeaderSeparatorFade()
    }

    /// The divider fades across the top result inset: in as a growth opens it and out as a
    /// collapse closes it, so the line never lies on the bottom rim.
    private func updateHeaderSeparatorFade() {
        let revealed = (panel.frame.height - theme.searchHeight) / max(1, theme.resultTopInset)
        let alpha = min(1, max(0, revealed))
        if headerSeparator.alphaValue != alpha { headerSeparator.alphaValue = alpha }
    }

    private var activeResizeTarget: CGFloat? {
        heightSpring.map { CGFloat($0.target) } ?? resizeTargetHeight
    }

    private func resizePanel(to height: CGFloat, display: Bool) {
        let activeTarget = activeResizeTarget
        // A shorter ordinary list and its height commit together. Animating that
        // reduction would expose empty glass below the new rows during the motion.
        let fitsImmediately = appliedResizePolicy == .ordinarySearch
            && height < max(panel.frame.height, activeTarget ?? 0)
        let motionEnabled = display && panel.isVisible && cachedExpansionAnimationDuration > 0 && !fitsImmediately
        // A file batch or catalog refresh can land without changing the viewport height.
        // Keep the current animation instead of retargeting its spring to the same place.
        if motionEnabled, activeTarget == height {
            expansionFlush?.cancel()
            expansionFlush = nil
            pendingResize = nil
            return
        }
        let frame = LauncherPanelGeometry.resizing(panel.frame, toHeight: height)
        // A spring passing through the new height still has velocity to spend; retarget it
        // rather than stopping the window dead.
        let shouldAnimate = motionEnabled && (frame.size != panel.frame.size || activeTarget != nil)
        if shouldAnimate {
            // Rows and text have already committed synchronously above this call. Only the
            // surface motion is deferred, so input and result delivery never wait for it.
            // Minimal starts its display clock now. A shrink waits briefly so a newer
            // keystroke can keep the panel open.
            // A larger target must interrupt a running shrink immediately, even
            // while the window is still taller than the new target.
            let isShrinking = height < (activeTarget ?? panel.frame.height)
            let delay = isShrinking ? LauncherMotionMetrics.shrinkDelay(for: theme.design) : 0
            let now = motionTime()
            let request = LauncherPendingResize(height: height, delay: delay, now: now, previous: pendingResize)
            guard request != pendingResize else { return }
            if theme.design == .minimal {
                // A newer result set owns the next target, including its shrink wait.
                // The abandoned animation must not commit its endpoint during that wait.
                stopResizeAnimation()
            }
            if isShrinking {
                // Keep the rows mounted and let the rising bottom edge clip them. Hiding the
                // viewport up front produced the "empty glass that collapses" flash.
                // Visibility settles when the motion ends.
                scrollView.isHidden = false
            } else {
                holdsRowsForCollapse = false
                if !rowsHeldForClip.isEmpty {
                    rowsHeldForClip = []
                    reloadResultsPreservingSelection(selectedResultID)
                }
                if presentsResultViewport {
                    setResultsViewportMotionHeight(
                        theme.resultsViewportHeight(resultCount: results.count)
                    )
                }
            }
            pendingResize = request
            if !isShrinking, theme.design == .minimal {
                expansionFlush?.cancel()
                expansionFlush = nil
                flushPendingExpansion()
            } else {
                scheduleExpansionFlush(after: max(0, request.startsAt - now))
            }
        } else {
            // Keep the viewport independent of the compact frame until the complete
            // surface hierarchy has committed its new size, including instant growth.
            cancelPendingPanelMotion(preservingResultsViewportHeight: true)
            releaseRowsHeldForClipping(clearResults: holdsRowsForCollapse)
            commitPanelFrame(frame, display: display)
            setResultsViewportMotionHeight(nil)
        }
    }

    private func scheduleExpansionFlush(after delay: TimeInterval) {
        expansionFlush?.cancel()
        expansionFlush = LauncherScheduledMotionCallback(after: delay) { [weak self] in
            self?.flushPendingExpansion()
        }
    }

    func flushPendingExpansion() {
        expansionFlush?.cancel()
        expansionFlush = nil
        // Window Server owns the frame while the pointer drags the chrome; the drag's end
        // retargets from the dropped position.
        guard !isNativeWindowDragActive, let request = pendingResize else { return }
        let startTime = request.startsAt
        pendingResize = nil
        stopResizeAnimation()
        if theme.design == .liquidGlass {
            springHeight(toward: request.height, startingAt: startTime)
            return
        }
        let startHeight = panel.frame.height
        let targetHeight = request.height
        // Use the native curve as a sampler, with frame delivery owned by the shared
        // display link. Input never waits for a blocking AppKit window animation.
        let animation = LauncherPanelResizeAnimation(
            duration: cachedExpansionAnimationDuration,
            curve: LauncherMotionMetrics.minimalExpansionAnimationCurve,
            startTime: startTime,
            step: { [weak self] progress in
                guard let self else { return }
                let height = startHeight + (targetHeight - startHeight) * progress
                let frame = LauncherPanelGeometry.resizing(self.panel.frame, toHeight: height.rounded())
                // The zero-progress callback (and subpixel repeats) has no geometry to
                // commit. Do not make it pay another layout or display before motion starts.
                guard frame != self.panel.frame else { return }
                // AppKit widens a half-point window height to a whole point, while the
                // content keeps the requested height and drops half a point below the top.
                self.applyPanelGeometry(frame, display: true)
            },
            completion: { [weak self] in
                guard let self else { return }
                self.resizeAnimation = nil
                self.resizeTargetHeight = nil
                self.finishPanelMotion()
            }
        )
        resizeAnimation = animation
        resizeTargetHeight = targetHeight
        // Prepare the frame for the next refresh immediately. Waiting for a newly created
        // display link would leave a compact bar sitting still before the first growth.
        stepMotion(at: max(motionTime(), startTime + refreshInterval))
        if resizeAnimation != nil { motionClock.start(on: panel.screen) }
    }

    private func stopResizeAnimation() {
        resizeAnimation = nil
        resizeTargetHeight = nil
        if heightSpring == nil, appearMotion == nil { motionClock.stop() }
    }

    /// Starts Liquid Glass's height spring, or bends the running one toward a new height.
    /// A retarget keeps the current height and velocity, so a newer query never jumps.
    private func springHeight(toward targetHeight: CGFloat, startingAt startTime: CFTimeInterval) {
        let now = motionTime()
        if var spring = heightSpring {
            let time = max(now, lastMotionFrameTime)
            // Commit the old spring's actual elapsed position before changing its target.
            // Otherwise a late display callback leaves the visible window behind the
            // mathematical retarget point, and the next frame jumps across that gap.
            let height = spring.isSettled(at: time, tolerance: Double(LauncherMotionMetrics.springRestTolerance))
                ? spring.target : spring.value(at: time)
            let frame = LauncherPanelGeometry.resizing(panel.frame, toHeight: CGFloat(height).rounded())
            let shapeChanged = frame.size != panel.frame.size
            applyPanelGeometry(frame, display: true)
            if shapeChanged, panel.hasShadow { panel.invalidateShadow() }
            lastMotionFrameTime = time
            spring.retarget(to: Double(targetHeight), at: time)
            heightSpring = spring
        } else {
            heightSpring = LauncherSpringMotion(
                spring: LauncherMotionMetrics.liquidGlassHeightSpring,
                from: Double(panel.frame.height),
                to: Double(targetHeight),
                at: startTime
            )
            // The display link's first callback can be two refreshes away. Commit the first
            // frame now, for the refresh it will reach, so the edge starts on the next frame
            // with the spring's small first step instead of a jump.
            stepMotion(at: max(now, startTime + refreshInterval))
        }
        if heightSpring != nil || appearMotion != nil { motionClock.start(on: panel.screen) }
    }

    /// Liquid Glass's hotkey presentation shares one epoch for its horizontal spring and
    /// whole-window fade. The ordered panel and field editor are already key and ready.
    private func beginAppearMotion() {
        appearMotion = nil
        guard theme.design == .liquidGlass, cachedExpansionAnimationDuration > 0 else {
            panel.alphaValue = 1
            return
        }
        let startTime = motionTime()
        let motion = LauncherPresentationMotion(
            spring: LauncherMotionMetrics.liquidGlassAppearSpring,
            initialScale: LauncherMotionMetrics.liquidGlassAppearInitialScale,
            initialVelocity: LauncherMotionMetrics.liquidGlassAppearInitialVelocity,
            initialOpacity: LauncherMotionMetrics.liquidGlassAppearInitialOpacity,
            fadeDuration: LauncherMotionMetrics.liquidGlassAppearFadeDuration,
            fadeExponent: LauncherMotionMetrics.liquidGlassAppearFadeExponent,
            at: startTime
        )
        appearMotion = motion
        lastMotionFrameTime = startTime
        applyPanelGeometry(
            appearFrame(scale: motion.scale(at: startTime), height: panel.frame.height),
            display: false
        ) { panel.alphaValue = motion.opacity(at: startTime) }
        motionClock.start(on: panel.screen)
    }

    private var refreshInterval: CFTimeInterval {
        1 / Double(max(1, panel.screen?.maximumFramesPerSecond ?? 60))
    }

    /// Ends the appearance pop early at the theme's width, centered where it was.
    private func cancelAppearMotion() {
        panel.alphaValue = 1
        guard appearMotion != nil else { return }
        appearMotion = nil
        applyPanelGeometry(appearFrame(scale: 1, height: panel.frame.height), display: panel.isVisible)
        if heightSpring == nil, resizeAnimation == nil { motionClock.stop() }
    }

    /// The panel at `scale` times the theme's width about its current center. Each side
    /// moves in whole points, the unit AppKit rounds a window frame to, so the center holds.
    private func appearFrame(scale: Double, height: CGFloat) -> NSRect {
        let width = theme.width
        let side = (width * (CGFloat(scale) - 1) / 2).rounded()
        let scaledWidth = width + side * 2
        let frame = panel.frame
        return NSRect(
            x: (frame.midX - scaledWidth / 2).rounded(),
            y: frame.maxY - height,
            width: scaledWidth,
            height: height
        )
    }

    /// One display frame: Minimal samples its ease-out curve; Liquid Glass samples its
    /// height and appearance springs. Geometry commits with the rows in one transaction.
    func stepMotion(at time: CFTimeInterval) {
        lastMotionFrameTime = time
        guard panel.isVisible, !isNativeWindowDragActive else {
            // Dismissal and the end of a drag commit their own geometry.
            heightSpring = nil
            appearMotion = nil
            resizeAnimation = nil
            resizeTargetHeight = nil
            panel.alphaValue = 1
            motionClock.stop()
            return
        }
        if let animation = resizeAnimation {
            animation.advance(to: time)
            if resizeAnimation == nil { motionClock.stop() }
            return
        }
        let tolerance = Double(LauncherMotionMetrics.springRestTolerance)
        var height = panel.frame.height
        var heightSettled = false
        if let spring = heightSpring {
            heightSettled = spring.isSettled(at: time, tolerance: tolerance)
            height = CGFloat(heightSettled ? spring.target : spring.value(at: time)).rounded()
        }
        var frame = LauncherPanelGeometry.resizing(panel.frame, toHeight: height)
        var appearSettled = false
        var opacity = 1.0
        if let motion = appearMotion {
            // Half a point at either side, in units of scale.
            let sideTolerance = tolerance / max(1, Double(theme.width) / 2)
            appearSettled = motion.isSettled(at: time, tolerance: sideTolerance)
            frame = appearFrame(scale: appearSettled ? 1 : motion.scale(at: time), height: height)
            opacity = appearSettled ? 1 : motion.opacity(at: time)
        }
        let shapeChanged = frame.size != panel.frame.size
        if shapeChanged || panel.alphaValue != opacity || frame != panel.frame {
            applyPanelGeometry(frame, display: true) { panel.alphaValue = opacity }
        }
        if shapeChanged, panel.hasShadow { panel.invalidateShadow() }
        if appearSettled { appearMotion = nil }
        if heightSettled {
            heightSpring = nil
            finishPanelMotion()
        }
        if heightSpring == nil, appearMotion == nil { motionClock.stop() }
    }

    /// Reduce Motion (sampled through the controller's environment) collapses the motion to
    /// the instant commit; an injected duration overrides both for deterministic tests.
    /// Liquid Glass runs its springs whenever this is nonzero.
    private var effectiveExpansionAnimationDuration: TimeInterval {
        expansionAnimationDuration?()
            ?? (environmentProvider().reducesMotion
                ? 0
                : LauncherMotionMetrics.minimalExpansionAnimationDuration)
    }

    /// The instant commit used for first presentation, dismissal, accessibility fallbacks,
    /// and any nonanimated resize. Nothing in this transaction may animate.
    private func commitPanelFrame(_ frame: NSRect, display: Bool) {
        let shapeChanged = frame.size != panel.frame.size
        applyPanelGeometry(frame, display: display) {
            scrollView.alphaValue = 1
            scrollView.isHidden = !presentsResultViewport
            categoryBar.isHidden = !presentsCategoryRow
        }
        if shapeChanged && panel.hasShadow { panel.invalidateShadow() }
    }

    /// The compact capsule has circular ends; expanded glass uses continuous corners.
    /// Keep the content clip and window silhouette on the same geometry.
    private func syncWindowCornerMask() {
        let liquidGlass = theme.design == .liquidGlass
        let radius: CGFloat?
        if liquidGlass {
            radius = LauncherLiquidGlassMetrics.surfaceCornerRadius(forHeight: panel.frame.height)
        } else if let base = theme.windowCornerMaskRadius {
            radius = min(base, panel.frame.height / 2)
        } else {
            radius = nil
        }
        panel.setCornerMask(radius: radius, continuous: liquidGlass
                            && LauncherLiquidGlassMetrics.surfaceCornerCurve(forHeight: panel.frame.height) == .continuous)
    }

    /// One nonanimated geometry transaction, shared by the instant commit and every step of
    /// the height motion so the window, its full-bleed surfaces, and the rows never diverge.
    private func applyPanelGeometry(
        _ frame: NSRect,
        display: Bool,
        beforeDisplay: () -> Void = {}
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // setFrame(display: true) draws immediately, before our glass layout finishes.
            // Commit the new geometry first; draw and refresh the native shadow afterward.
            if frame != panel.frame { panel.setFrame(frame, display: false, animate: false) }
            // Keep the mask on the surface's current corner geometry, including short
            // spring frames, before asking WindowServer to redraw the shadow.
            syncWindowCornerMask()
            let contentFrame = NSRect(origin: .zero, size: panel.frame.size)
            retainedContentView?.frame = contentFrame
            // Autoresizing only fires when the superview frame actually changes. Force
            // every full-bleed surface to the committed bounds so window clip, frost, and
            // glass never diverge.
            if let host = retainedContentView {
                for surface in host.subviews where surface.translatesAutoresizingMaskIntoConstraints {
                    surface.frame = host.bounds
                }
            }
            panel.contentView?.layoutSubtreeIfNeeded()
            updateHeaderSeparatorFade()
            beforeDisplay()
            // Geometry and its clip commit together. Let AppKit paint on its normal
            // display pass so a motion callback does not block input on synchronous drawing.
            if display && panel.isVisible { panel.contentView?.needsDisplay = true }
        }
    }

    /// Applies the post-motion state: exact committed geometry, settled result-viewport
    /// visibility, and a shadow that matches the final outline.
    private func finishPanelMotion() {
        // The previous spring can settle while a smaller search is still gathering files.
        // Leave the viewport intact until the pending resize owns the frame.
        guard pendingResize == nil else { return }
        releaseRowsHeldForClipping(clearResults: holdsRowsForCollapse)
        setResultsViewportMotionHeight(nil)
        let frame = LauncherPanelGeometry.resizing(panel.frame, toHeight: desiredPanelHeight)
        commitPanelFrame(frame, display: panel.isVisible)
        if panel.hasShadow { panel.invalidateShadow() }
    }

    /// Drops surplus rows once the window has finished clipping them. A full collapse also
    /// clears the list it was holding.
    private func releaseRowsHeldForClipping(clearResults: Bool) {
        let hadSurplus = !rowsHeldForClip.isEmpty
        let selectedID = selectedResultID
        holdsRowsForCollapse = false
        rowsHeldForClip = []
        guard clearResults || hadSurplus else { return }
        if clearResults {
            results = []
            categoryChips = .none
            categoryBar.configure(categoryChips, theme: theme)
            confirmationEntryID = nil
            tableView.reloadData()
            updateSearchFieldResult()
        } else {
            reloadResultsPreservingSelection(selectedID)
        }
        updateResultsGeometry()
    }

    /// Reloads the table without letting the accent selection drop out and return.
    private func reloadResultsPreservingSelection(_ entryID: String?) {
        let scrollOrigin = scrollView.contentView.bounds.origin
        let row = LauncherSelection.preferredRow(preservingEntryID: entryID, in: results)
        performAutomaticSelectionChange {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                defer { CATransaction.commit() }
                // Until `reloadData()` the table still has the previous row count. Selecting a
                // row beyond it raises an AppKit exception inside the search task, which leaves
                // Swift's main-actor state corrupt and crashes on the next keystroke.
                if let row, row < tableView.numberOfRows {
                    tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
                tableView.reloadData()
                if let row {
                    tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                } else {
                    tableView.deselectAll(nil)
                }
                refreshSelectionAppearance()
            }
        }
        scrollView.contentView.scroll(to: scrollOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        // The same row index can now hold a different result, which the table does not
        // report as a selection change.
        updateSearchFieldResult()
    }

    /// Drops any scheduled or in-flight transition, leaving the window frame where it is.
    /// Callers that need a specific frame commit it themselves.
    private func cancelPendingPanelMotion(preservingResultsViewportHeight: Bool = false) {
        expansionFlush?.cancel()
        expansionFlush = nil
        pendingResize = nil
        if !preservingResultsViewportHeight { setResultsViewportMotionHeight(nil) }
        stopResizeAnimation()
        heightSpring = nil
        if appearMotion == nil { motionClock.stop() }
    }

    func refreshSelectionBandColor() {
        refreshSelectionAppearance()
    }

    private func noteUserDirectedSelection() {
        guard !isApplyingSelection else { return }
        onUserDirectedSelection?()
    }

    private func performAutomaticSelectionChange(_ change: () -> Void) {
        let wasApplying = isApplyingSelection
        isApplyingSelection = true
        defer { isApplyingSelection = wasApplying }
        change()
    }

    /// Minimal and Increase Contrast already paint the accent. Liquid Glass stays on the
    /// theme's neutral band until the coordinator says the user moved the highlight.
    private func selectionBandColor(for theme: LauncherThemeDescriptor) -> NSColor {
        guard theme.design == .liquidGlass,
              !theme.environment.increasesContrast,
              selectionUsesAccentBand() else {
            return theme.selectionColor
        }
        return .controlAccentColor
    }

    private func refreshSelectionAppearance() {
        guard tableView.numberOfColumns > 0 else { return }
        for row in 0..<min(results.count, tableView.numberOfRows) {
            (tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultRowView)?
                .setSelected(row == tableView.selectedRow)
        }
    }

    private func reloadVisibleIcon(for key: String) {
        if results.indices.contains(tableView.selectedRow),
           IconCache.searchFieldIconKey(for: results[tableView.selectedRow].entry) == key {
            updateSearchFieldResult()
        }
        let reloadsSettingsBadges = key == IconCache.systemSettingsBadgeIconKey
        let rows = IndexSet(results.indices.filter {
            results[$0].entry.iconKey == key
                || (reloadsSettingsBadges && results[$0].entry.kind == .systemSetting)
        })
        guard !rows.isEmpty else { return }
        for row in rows { _ = tableView(tableView, viewFor: tableView.tableColumns.first, row: row) }
        refreshSelectionAppearance()
    }

    private func position(on screen: NSScreen?) {
        guard let screen else { return }
        let height = max(theme.searchHeight, currentPanelHeight)
        let frame = LauncherPanelGeometry.positionedFrame(
            in: screen.visibleFrame,
            preferredWidth: theme.width,
            height: height,
            originX: theme.originX,
            originY: theme.originY
        )
        panel.setFrame(frame, display: false)
    }

    private func handlePotentialMove(with event: NSEvent) -> Bool {
        guard let content = panel.contentView else { return false }
        let hit = content.hitTest(event.locationInWindow)
        if let editor = searchField.currentEditor(),
           hit === editor || hit?.isDescendant(of: editor) == true {
            return false
        }
        guard LauncherPanelGeometry.isDraggableChrome(
            hitView: hit,
            searchField: searchField,
            resultsView: scrollView
        ) else { return false }
        beginNativeWindowDrag(with: event)
        return true
    }

    /// Hands a chrome mouse-down to Window Server. The app must not `setFrame` while the
    /// pointer is down; that redraws HUD glass on every dragged event and trails the cursor.
    /// `performDrag(with:)` returns immediately and may swallow mouse-up, so end-of-drag
    /// persistence is driven by monitors, `windowDidMove`, and a button-state poll.
    private func beginNativeWindowDrag(with event: NSEvent) {
        guard !isNativeWindowDragActive else { return }
        presentationGeneration &+= 1
        // The pop ends at the theme's width before Window Server takes the frame; the drag's
        // end restarts any height change from where the window was dropped.
        cancelAppearMotion()
        stopResizeAnimation()
        heightSpring = nil
        motionClock.stop()
        isNativeWindowDragActive = true
        updateNativeDragGuides()
        installNativeDragEndObservers()
        panel.performDrag(with: event)
        if NSEvent.pressedMouseButtons & 1 == 0 {
            finishNativeWindowDrag()
        }
    }

    private func installNativeDragEndObservers() {
        removeNativeDragEndObservers()
        nativeDragLocalMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            Task { @MainActor in
                self?.finishNativeWindowDrag()
            }
            return event
        }
        nativeDragGlobalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor in
                self?.finishNativeWindowDrag()
            }
        }
        let poll = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.finishNativeWindowDragIfMouseIsUp()
            }
        }
        poll.tolerance = 0.004
        RunLoop.main.add(poll, forMode: .common)
        nativeDragEndPoll = poll
    }

    private func removeNativeDragEndObservers() {
        if let nativeDragLocalMouseUpMonitor {
            NSEvent.removeMonitor(nativeDragLocalMouseUpMonitor)
            self.nativeDragLocalMouseUpMonitor = nil
        }
        if let nativeDragGlobalMouseUpMonitor {
            NSEvent.removeMonitor(nativeDragGlobalMouseUpMonitor)
            self.nativeDragGlobalMouseUpMonitor = nil
        }
        nativeDragEndPoll?.invalidate()
        nativeDragEndPoll = nil
    }

    private func finishNativeWindowDragIfMouseIsUp() {
        guard isNativeWindowDragActive else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            updateNativeDragGuides()
            return
        }
        finishNativeWindowDrag()
    }

    private func updateNativeDragGuides() {
        guard isNativeWindowDragActive, panel.isVisible,
              let screen = clampingScreen(for: panel.frame) ?? panel.screen else { return }
        alignmentGuides.update(referenceSize: NSSize(width: theme.width, height: theme.searchHeight),
                               visibleFrame: screen.visibleFrame,
                               level: panel.level, appearance: panel.appearance)
    }

    private func finishNativeWindowDrag() {
        guard isNativeWindowDragActive else { return }
        isNativeWindowDragActive = false
        alignmentGuides.hide()
        removeNativeDragEndObservers()
        commitMove()
        if panel.isVisible { resizePanel(to: desiredPanelHeight, display: true) }
    }

    private func commitMove() {
        let screen = clampingScreen(for: panel.frame) ?? panel.screen
        guard let visibleFrame = screen?.visibleFrame else { return }
        let placement = LauncherPanelGeometry.committedPlacement(
            frame: panel.frame,
            visibleFrame: visibleFrame
        )
        if placement.frame != panel.frame {
            commitPanelFrame(placement.frame, display: panel.isVisible)
        }
        if var appearance = appliedAppearance {
            appearance.originX = Double(placement.originX)
            appearance.originY = Double(placement.originY)
            appliedAppearance = appearance
            theme = themeController.descriptor(for: appearance, environment: environmentProvider())
        }
        onOriginCommitted?(Double(placement.originX), Double(placement.originY))
    }

    private func clampingScreen(for frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if let matching = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) }) {
            return matching
        }
        return NSScreen.screens.max { lhs, rhs in
            lhs.frame.intersection(frame).area < rhs.frame.intersection(frame).area
        }
    }
}

private extension NSRect {
    var area: CGFloat { max(0, width) * max(0, height) }
}
