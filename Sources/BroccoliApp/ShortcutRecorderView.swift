@preconcurrency import AppKit
import Carbon

final class ShortcutRecorderControl: NSView {
    private enum Metrics {
        static let intrinsicSize = NSSize(width: 132, height: 30)
        static let cornerRadius: CGFloat = 6
        static let horizontalTextInset: CGFloat = 8
    }

    var configuration: HotKeyConfiguration? = .commandSpace {
        didSet {
            needsDisplay = true
            updateAccessibilityState()
        }
    }
    var onChange: ((HotKeyConfiguration) -> Bool)?
    /// When set, Delete while recording removes the shortcut. Leave it nil for a shortcut
    /// that must always exist, such as the one that opens Broccoli.
    var onClear: (() -> Bool)? {
        didSet { updateAccessibilityState() }
    }
    private(set) var isRecording = false

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { Metrics.intrinsicSize }
    override var focusRingMaskBounds: NSRect { bounds }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureAccessibility()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureAccessibility()
    }

    override func mouseDown(with event: NSEvent) {
        _ = beginRecording()
    }

    /// Command-modified keystrokes are offered to the window as key equivalents before the
    /// first responder receives `keyDown`. Consume them while recording so Command–Arrow is
    /// captured as that two-key gesture; the plus signs in `displayName` are typography only.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    /// Moves keyboard focus to the recorder and enters recording mode.
    ///
    /// The operation intentionally fails without changing state when the control is not in a
    /// window or cannot become first responder. This makes it safe for an external “Change…”
    /// button to call while the Settings hierarchy is being installed or removed.
    @discardableResult
    func beginRecording() -> Bool {
        guard let window, window.makeFirstResponder(self) else {
            setRecording(false)
            return false
        }
        setRecording(true)
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch ShortcutRecorderInput.resolve(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            isRecording: isRecording,
            allowsClearing: onClear != nil
        ) {
        case .beginRecording:
            _ = beginRecording()
        case .cancel:
            setRecording(false)
        case .moveFocus(let backward):
            setRecording(false)
            if backward { window?.selectPreviousKeyView(self) }
            else { window?.selectNextKeyView(self) }
        case .clear:
            setRecording(false)
            if onClear?() == true { configuration = nil }
            else { NSSound.beep(); needsDisplay = true }
        case .record(let value):
            setRecording(false)
            if onChange?(value) != false { configuration = value }
            else { NSSound.beep(); needsDisplay = true }
        case .reject:
            NSSound.beep()
        case .unhandled:
            super.keyDown(with: event)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            needsDisplay = true
            setKeyboardFocusRingNeedsDisplay(bounds)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            setRecording(false)
            setKeyboardFocusRingNeedsDisplay(bounds)
        }
        return resigned
    }

    override func accessibilityPerformPress() -> Bool {
        beginRecording()
    }

    override func drawFocusRingMask() {
        NSBezierPath(
            roundedRect: bounds.insetBy(dx: 1, dy: 1),
            xRadius: Metrics.cornerRadius,
            yRadius: Metrics.cornerRadius
        ).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let lineWidth: CGFloat = isRecording ? 2 : 1
        let drawingBounds = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let path = NSBezierPath(
            roundedRect: drawingBounds,
            xRadius: Metrics.cornerRadius,
            yRadius: Metrics.cornerRadius
        )
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = lineWidth
        path.stroke()
        let text = isRecording ? "Type shortcut…" : configuration?.displayName ?? "Record Shortcut"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: isRecording || configuration != nil
                ? NSColor.labelColor
                : NSColor.secondaryLabelColor,
        ]
        let size = text.size(withAttributes: attributes)
        let availableWidth = max(0, drawingBounds.width - Metrics.horizontalTextInset * 2)
        let textRect = NSRect(
            x: drawingBounds.midX - min(size.width, availableWidth) / 2,
            y: floor(drawingBounds.midY - size.height / 2),
            width: min(size.width, availableWidth),
            height: ceil(size.height)
        )
        text.draw(
            in: textRect,
            withAttributes: attributes
        )
    }

    private func configureAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Global shortcut")
        focusRingType = .exterior
        updateAccessibilityState()
    }

    private func setRecording(_ value: Bool) {
        guard isRecording != value else {
            updateAccessibilityState()
            return
        }
        isRecording = value
        needsDisplay = true
        noteFocusRingMaskChanged()
        updateAccessibilityState()
    }

    private func updateAccessibilityState() {
        setAccessibilityValue(isRecording ? "Recording" : configuration?.displayName ?? "None")
        let help: String
        switch (isRecording, onClear != nil) {
        case (true, true): help = "Recording. Press a shortcut, Delete to remove it, or Escape to cancel."
        case (true, false): help = "Recording. Press a shortcut, or Escape to cancel."
        case (false, _): help = "Press Space or Return to record a shortcut."
        }
        setAccessibilityHelp(help)
    }
}

/// Resolves recorder input without touching the window or installing an event monitor.
/// An idle, focused recorder never interprets an ordinary modified key as a new binding.
enum ShortcutRecorderInput: Equatable {
    case beginRecording
    case cancel
    case moveFocus(backward: Bool)
    case clear
    case record(HotKeyConfiguration)
    case reject
    case unhandled

    static func resolve(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isRecording: Bool,
        allowsClearing: Bool
    ) -> Self {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == UInt16(kVK_Tab), flags.subtracting(.shift).isEmpty {
            return .moveFocus(backward: flags.contains(.shift))
        }
        guard isRecording else {
            if flags.isEmpty,
               [UInt16(kVK_Space), UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter)].contains(keyCode) {
                return .beginRecording
            }
            return .unhandled
        }
        if keyCode == UInt16(kVK_Escape) { return .cancel }
        if allowsClearing, flags.isEmpty,
           [UInt16(kVK_Delete), UInt16(kVK_ForwardDelete)].contains(keyCode) { return .clear }
        var carbonModifiers: UInt32 = 0
        if flags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
        if flags.contains(.control) { carbonModifiers |= UInt32(controlKey) }
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return .reject }
        return .record(HotKeyConfiguration(keyCode: UInt32(keyCode), modifiers: carbonModifiers))
    }
}
