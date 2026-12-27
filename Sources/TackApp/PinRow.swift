import AppKit
import TackCore
import TackViewer

/// Where a comment being typed is on its picture: on all of it, or at a pixel whose two coordinates can be typed here, and the
/// button to point at one.
@MainActor
final class PinRow: NSView, NSTextFieldDelegate {
    private static let height = 24.0
    private static let gap = 6.0
    /// Room for five digits after the letter.
    private static let fieldWidth = 62.0

    private let choice = NSPopUpButton(frame: .zero, pullsDown: false)
    let x: PixelField
    let y: PixelField
    private let aimButton: ActionButton
    /// Runs with each change of the pin made here, nil for the whole picture.
    var onPlace: (PinEntry?) -> Void = { _ in }
    /// Return in a coordinate, and Escape.
    var onApply: () -> Void = {}
    var onCancel: () -> Void = {}

    /// Starts at `pin`, or on the whole picture without one. `onAim` runs when the person wants to point at a pixel of `picture`,
    /// which has `size`.
    init(_ pin: PinEntry?, on picture: String, of size: PixelSize, onAim: @escaping () -> Void) {
        x = PixelField("X", help: "Pixels from the left edge of \(picture), 0 to \(size.width - 1)")
        y = PixelField("Y", help: "Pixels from the top edge of \(picture), 0 to \(size.height - 1)")
        aimButton = ActionButton(
            symbol: "mappin.and.ellipse", named: "Place Pin", size: NSSize(width: 28, height: Self.height), onPress: onAim)
        super.init(frame: .zero)
        choice.addItems(withTitles: ["Whole Picture", "Pin"])
        choice.isBordered = false
        choice.font = .systemFont(ofSize: 12, weight: .medium)
        choice.target = self
        choice.action = #selector(choose)
        choice.cell?.setAccessibilityLabel("Place")
        for view in [choice, x, y, aimButton] as [NSView] { addSubview(view) }
        for field in [x, y] { field.text.delegate = self }
        show(pin)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the editor of a comment makes the row of its pin")
    }

    override var isFlipped: Bool { true }

    private var isPin: Bool { choice.indexOfSelectedItem == 1 }
    /// The coordinates as typed now.
    private var typed: PinEntry { PinEntry(x: x.typed, y: y.typed) }

    var isEnabled = true {
        didSet {
            choice.isEnabled = isEnabled
            aimButton.isEnabled = isEnabled
            for field in [x, y] { field.text.isEditable = isEnabled }
        }
    }

    /// Has Tab go from `before` through what takes the keyboard here, from left to right, and on to `after`.
    func takeTab(from before: NSView, to after: NSView) {
        var last = before
        for view in [choice, x.text, y.text, aimButton, after] as [NSView] {
            last.nextKeyView = view
            last = view
        }
    }

    /// Shows `pin` when that is not what is typed here already.
    func show(_ pin: PinEntry?) {
        guard pin != (isPin ? typed : nil) || x.isHidden == isPin else { return }
        choice.selectItem(at: pin == nil ? 0 : 1)
        if let pin { (x.typed, y.typed) = (pin.x, pin.y) }
        for field in [x, y] { field.isHidden = pin == nil }
    }

    /// The coordinates typed before come back with Pin.
    @objc private func choose() {
        let pin = isPin ? typed : nil
        for field in [x, y] { field.isHidden = pin == nil }
        onPlace(pin)
        if pin != nil { x.takeKeyboard() }
    }

    func controlTextDidChange(_ notification: Notification) { onPlace(typed) }

    func controlTextDidEndEditing(_ notification: Notification) {
        for field in [x, y] where field.text === notification.object as? NSTextField { field.showFocus(false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(insertNewline(_:)): onApply()
        case #selector(cancelOperation(_:)): onCancel()
        default: return false
        }
        return true
    }

    /// Places what is in it and gives its height at `width`: the coordinates get a line of their own where one has no room for all.
    func fit(width: CGFloat) -> CGFloat {
        // An unbordered pop-up button is as wide as its widest item, unless told.
        let words = (choice.titleOfSelectedItem ?? "") as NSString
        let choiceWidth = ceil(words.size(withAttributes: [.font: choice.font as Any]).width) + 26
        choice.frame = NSRect(x: -4, y: 0, width: choiceWidth, height: Self.height)
        aimButton.frame = NSRect(x: width - 28, y: 0, width: 28, height: Self.height)
        guard isPin else { return Self.height }
        let start = choice.frame.maxX + Self.gap
        let isWrapped = start + 2 * (Self.fieldWidth + Self.gap) > aimButton.frame.minX
        let side = isWrapped ? (width - Self.gap) / 2 : Self.fieldWidth
        let (left, top) = isWrapped ? (0, Self.height + Self.gap) : (start, 0)
        x.frame = NSRect(x: left, y: top, width: side, height: Self.height)
        y.frame = NSRect(x: left + side + Self.gap, y: top, width: side, height: Self.height)
        return top + Self.height
    }
}

/// One coordinate of a pin, after its letter, on the dark ground of what is typed.
@MainActor
final class PixelField: NSView {
    private final class Text: NSTextField {
        var onFocus: () -> Void = {}

        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { onFocus() }
            return took
        }
    }

    private let letter: NSTextField
    let text: NSTextField

    /// Shows `sign` before what is typed, or else the name.
    init(_ name: String, sign: String? = nil, help: String) {
        letter = NSTextField(labelWithString: sign ?? name)
        let text = Text(string: "")
        self.text = text
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.30).cgColor
        layer?.borderColor = NSColor.controlAccentColor.inDarkWindow
        letter.font = .systemFont(ofSize: 11.5, weight: .medium)
        letter.textColor = CommentSurface.quiet
        letter.setAccessibilityElement(false)
        letter.cell?.setAccessibilityElement(false)
        text.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        text.isBordered = false
        text.drawsBackground = false
        text.focusRingType = .none
        text.usesSingleLineMode = true
        text.lineBreakMode = .byClipping
        text.cell?.isScrollable = true
        text.cell?.setAccessibilityLabel(name)
        text.onFocus = { [weak self] in self?.showFocus(true) }
        for view in [letter, text] { addSubview(view) }
        say(help)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the row of a pin makes its fields")
    }

    /// Says `help` of what is to be typed.
    func say(_ help: String) {
        text.cell?.setAccessibilityHelp(help)
        toolTip = help
    }

    override var isFlipped: Bool { true }

    var typed: String {
        get { text.currentEditor()?.string ?? text.stringValue }
        set { text.stringValue = newValue }
    }

    var hasKeyboard: Bool { text.currentEditor().map { $0 === window?.firstResponder } ?? false }

    /// Gives it the keyboard, with all of it selected.
    func takeKeyboard() {
        window?.makeFirstResponder(text)
        // As with the words, what is dropped on the window never goes in here.
        text.currentEditor()?.unregisterDraggedTypes()
    }

    /// Shows whether it has the keyboard, and with it comes into view where it scrolls.
    func showFocus(_ hasFocus: Bool) {
        layer?.borderWidth = hasFocus ? 2 : 0
        if hasFocus { scrollToVisible(bounds.insetBy(dx: 0, dy: -bounds.height / 2)) }
    }

    override func layout() {
        super.layout()
        let (sign, line) = (letter.intrinsicContentSize, text.intrinsicContentSize.height)
        // A label's own width clips the slanted ends of these letters.
        letter.frame = NSRect(x: 6, y: (bounds.height - sign.height) / 2, width: ceil(sign.width) + 2, height: sign.height)
        let start = letter.frame.maxX + 1
        // On half a point the digits would move as they get the keyboard, on a screen with one pixel to a point.
        let top = ((bounds.height - line) / 2).rounded(.down)
        text.frame = NSRect(x: start, y: top, width: max(0, bounds.width - start - 3), height: line)
    }

    /// Beside the digits, where a press would else do nothing.
    override func mouseDown(with event: NSEvent) { takeKeyboard() }
}
