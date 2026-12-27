import AppKit
import TackCore
import TackViewer

/// The field over a board in which the label of a picture or a round is typed. It lies on the label band of the picture, or
/// where the chip of the round is, and where that is out of sight at the nearest edge of what is in sight. It opens with
/// all of the label selected. Return and Tab commit what is typed, and so does the focus leaving it; Escape gives it up.
@MainActor
final class LabelField: NSView {
    enum Event {
        /// This is the label typed now.
        case type(String)
        case commit
        case giveUp
    }

    private static let height = 28.0
    private static let leastWidth = 180.0
    private static let padding = 6.0
    private static let ground = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)

    let object: BoardObject
    /// Whether what is typed stays as it is, because it is being written.
    var isFrozen: Bool {
        get { text.isFrozen }
        set { text.isFrozen = newValue }
    }
    private let text: TypedLabel
    /// Nil once it is closed.
    private var onEvent: ((Event) -> Void)?

    /// Opens with `label` in it, empty when there is none and then with `placeholder` shown. Assistive technology calls it
    /// `name`.
    init(_ object: BoardObject, label: String, placeholder: String, name: String, onEvent: @escaping (Event) -> Void) {
        self.object = object
        self.onEvent = onEvent
        text = TypedLabel(string: label)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.leastWidth, height: Self.height))
        wantsLayer = true
        layer?.backgroundColor = Self.ground.cgColor
        layer?.borderColor = NSColor.controlAccentColor.inDarkWindow
        layer?.borderWidth = 2
        layer?.cornerRadius = 7
        text.placeholderString = placeholder
        text.font = .systemFont(ofSize: 13)
        text.textColor = .white
        text.isBordered = false
        text.drawsBackground = false
        text.focusRingType = .none
        text.usesSingleLineMode = true
        text.lineBreakMode = .byClipping
        text.cell?.isScrollable = true
        text.cell?.setAccessibilityLabel(name)
        text.delegate = self
        addSubview(text)
        layOutText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("what lies over a board makes the field of a label itself")
    }

    /// Puts it over `place`, as wide as that, and inside `area`: both in the view it lies in.
    func place(over place: NSRect, in area: NSRect) {
        let width = min(max(place.width, Self.leastWidth), area.width)
        let next = NSRect(
            x: max(area.minX, min(place.minX, area.maxX - width)).rounded(),
            y: max(area.minY, min(place.midY - Self.height / 2, area.maxY - Self.height)).rounded(),
            width: width, height: Self.height)
        if next != frame { frame = next }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layOutText()
    }

    /// Puts the text in the middle, clear of the sides.
    private func layOutText() {
        let height = text.intrinsicContentSize.height
        text.frame = NSRect(
            x: Self.padding, y: (bounds.height - height) / 2, width: bounds.width - 2 * Self.padding, height: height)
    }

    /// Gives it the keyboard, with all of its text selected.
    func takeKeyboard() {
        window?.makeFirstResponder(text)
        // What is dropped on the window goes to the board also here, and never into the label.
        text.currentEditor()?.unregisterDraggedTypes()
    }

    /// Takes it away. Gives whether the keyboard was in it.
    func close() -> Bool {
        onEvent = nil
        let hadKeyboard = text.currentEditor().map { $0 === window?.firstResponder } ?? false
        removeFromSuperview()
        return hadKeyboard
    }

    /// Beside the text, where a press would else be the board's.
    override func mouseDown(with event: NSEvent) {
        if text.currentEditor() == nil { takeKeyboard() }
    }
}

extension LabelField: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        // The editor's own text: asking the field for it would end what an input method composes.
        guard let typed = text.currentEditor()?.string else { return }
        onEvent?(.type(typed))
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        onEvent?(.commit)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertTab(_:)), #selector(insertBacktab(_:)): onEvent?(.commit)
        case #selector(cancelOperation(_:)): onEvent?(.giveUp)
        default: return false
        }
        return true
    }
}

/// The text of a label being typed. Its editor asks it before each change.
@MainActor
private final class TypedLabel: NSTextField {
    var isFrozen = false

    @objc(textView:shouldChangeTextInRange:replacementString:)
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool { !isFrozen }
}
