import AppKit
import TackCore
import TackViewer

/// The glass around a comment or the list. Its contents are placed from the top down. It is away until `fade` shows it, and
/// what the mouse does on it goes no further to the board below.
@MainActor
class CommentSurface: FloatingView {
    private final class Face: NSView {
        override var isFlipped: Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func scrollWheel(with event: NSEvent) {}
        override func magnify(with event: NSEvent) {}
    }

    /// The tone the glass has over the board alone. Over a light picture it would turn light and let that through.
    private static let ground = NSColor(srgbRed: 55 / 255, green: 55 / 255, blue: 55 / 255, alpha: 1)
    /// The grey of names and headings. It keeps more than 4.5 to 1 on the ground, also in the row that is chosen.
    static let quiet = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.62)

    let face: NSView = Face()

    var hasKeyboard: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false }

    /// The one `view` is on; nil when it is on none.
    static func around(_ view: NSView) -> CommentSurface? {
        sequence(first: view, next: \.superview).first { $0 is CommentSurface } as? CommentSurface
    }

    /// While it goes it takes no press.
    override func hitTest(_ point: NSPoint) -> NSView? { fade.isShown ? super.hitTest(point) : nil }
    /// Has it come and go.
    private(set) lazy var fade = GlassFade(glass, hiding: self, drift: 10)
    private let glass: NSGlassEffectView
    /// The window can give the panel more or less room.
    var onResize: () -> Void = {}

    init(radius: CGFloat) {
        glass = glassSurface(holding: face, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0), cornerRadius: radius)
        glass.wantsLayer = true
        super.init(frame: .zero)
        // The edge of the glass shows around it.
        let ground = NSView()
        ground.translatesAutoresizingMaskIntoConstraints = false
        ground.wantsLayer = true
        ground.layer?.backgroundColor = Self.ground.cgColor
        ground.layer?.cornerRadius = radius - 1
        face.addSubview(ground)
        addSubview(glass)
        NSLayoutConstraint.activate([
            ground.leadingAnchor.constraint(equalTo: face.leadingAnchor, constant: 1),
            ground.trailingAnchor.constraint(equalTo: face.trailingAnchor, constant: -1),
            ground.topAnchor.constraint(equalTo: face.topAnchor, constant: 1),
            ground.bottomAnchor.constraint(equalTo: face.bottomAnchor, constant: -1),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Comments")
        fade.jump(to: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the board makes its comment views")
    }
}

/// The button for what a surface is there to do: blue while it can be pressed, and as any other that is off when it cannot.
@MainActor
final class MainButton: ActionButton {
    override var isEnabled: Bool {
        didSet { bezelColor = isEnabled ? .systemBlue : nil }
    }
}

extension WrappingLabel {
    /// The height of the words at this width, including line breaks the person typed.
    func height(at width: CGFloat) -> CGFloat {
        let room = NSRect(x: 0, y: 0, width: max(1, width), height: .greatestFiniteMagnitude)
        return ceil(cell?.cellSize(forBounds: room).height ?? 0)
    }
}

/// A comment being typed: its words, and where on its picture it is. The same text view keeps the selection and undo history
/// through a write, a refusal and the person pointing at the picture meanwhile.
@MainActor
final class CommentEditor: CommentSurface, NSTextViewDelegate {
    /// What takes the keyboard in it.
    enum Part {
        case words, x, y
    }

    private let name: NSTextField
    private let field: NSScrollView
    /// The dark ground under the words, with the accent's edge while they have the keyboard.
    private let well = NSView()
    private let text: NSTextView
    /// Of what is typed here, and gone with it: the window's own has the undo of other text.
    private let typing = UndoManager()
    private var isWriting = false
    private let reason = WrappingLabel("")
    private lazy var warningArea = scrollView(of: reason)
    private let pinRow: PinRow
    private let drawRow: DrawRow
    /// Whether it is one to add that has shapes by now, and is told to need words rather than let be.
    private var isDrawnOn: Bool
    private let cancelButton: ActionButton
    private let applyButton: MainButton
    private let onType: (String) -> Void
    private let onApply: (String) -> Void
    private let onCancel: () -> Void

    /// Starts from `draft`, on the picture of this name, which the person chose. `onPlace` is given the pin as it is typed, nil on
    /// the whole picture, and `onAim` runs when the person wants to point at a pixel for it. `onDraw` runs when they want to draw on the
    /// picture, and `onRemove` with the place of a shape to take off.
    init(picture: String, draft: BoardEditing.CommentDraft, onType: @escaping (String) -> Void,
         onPlace: @escaping (PinEntry?) -> Void, onAim: @escaping () -> Void,
         onDraw: @escaping (BoardEditing.CommentDraft.Drawing) -> Void, onRemove: @escaping (Int) -> Void,
         onApply: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onType = onType
        self.onApply = onApply
        self.onCancel = onCancel
        name = NSTextField(labelWithString: picture)
        let field = TypedText.scrollableTextView()
        self.field = field
        guard let editor = field.documentView as? TypedText else { preconditionFailure("a scrollable text view has text") }
        text = editor
        cancelButton = ActionButton(title: "Cancel", onPress: onCancel)
        applyButton = MainButton(title: draft.seen == nil ? "Add" : "Apply") { [weak editor] in
            if let editor, !editor.hasMarkedText() { onApply(editor.string) }
        }
        pinRow = PinRow(draft.pin, on: picture, of: draft.size, onAim: onAim)
        drawRow = DrawRow(onDraw: onDraw, onRemove: onRemove)
        isDrawnOn = Self.isDrawnOn(draft)
        super.init(radius: 14)
        name.font = .systemFont(ofSize: 11.5, weight: .medium)
        name.textColor = Self.quiet
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = picture
        reason.font = .systemFont(ofSize: 12)
        reason.textColor = .systemOrange
        warningArea.isHidden = true
        field.borderType = .noBorder
        field.drawsBackground = false
        field.autohidesScrollers = true
        well.wantsLayer = true
        well.layer?.cornerRadius = 8
        well.layer?.masksToBounds = true
        well.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.30).cgColor
        well.layer?.borderColor = NSColor.controlAccentColor.inDarkWindow
        well.addSubview(field)
        editor.onFocus = { [well] in well.layer?.borderWidth = $0 ? 2 : 0 }
        field.focusRingType = .none
        editor.drawsBackground = false
        editor.focusRingType = .none
        editor.isRichText = false
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        editor.autoresizingMask = [.width]
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.textContainerInset = NSSize(width: 5, height: 9)
        editor.font = .systemFont(ofSize: 13, weight: .medium)
        editor.textColor = .labelColor
        editor.string = draft.text
        editor.setAccessibilityLabel("Comment")
        editor.delegate = self
        editor.unregisterDraggedTypes()
        for view in [name, well, pinRow, drawRow, warningArea, cancelButton, applyButton] as [NSView] { face.addSubview(view) }
        pinRow.takeTab(from: editor, to: drawRow.first)
        drawRow.takeTab(to: applyButton)
        drawRow.show(draft)
        applyButton.nextKeyView = cancelButton
        pinRow.onPlace = { [weak self] in
            self?.takeBackRefusal()
            onPlace($0)
        }
        pinRow.onApply = { [weak self] in self?.apply() }
        pinRow.onCancel = { [weak self] in self?.cancelOperation(nil) }
        allowApply()
    }

    private func apply() {
        if applyButton.isEnabled { onApply(text.string) }
    }

    /// Without words there is nothing to add or to apply, but for shapes, which are then told to need some.
    private func allowApply() {
        applyButton.isEnabled = !isWriting && (isDrawnOn || !Comment.isBlank(text.string))
    }

    private static func isDrawnOn(_ draft: BoardEditing.CommentDraft) -> Bool { draft.seen == nil && !draft.drawings.isEmpty }

    /// Takes what an input method composes as it is, for what is typed to be written from outside.
    func endComposition() {
        guard text.hasMarkedText() else { return }
        text.unmarkText()
        text.inputContext?.discardMarkedText()
        onType(text.string)
    }

    func undoManager(for view: NSTextView) -> UndoManager? { typing }

    /// Which part has the keyboard; nil when none has.
    var part: Part? {
        if window?.firstResponder === text { return .words }
        return pinRow.x.hasKeyboard ? .x : pinRow.y.hasKeyboard ? .y : nil
    }

    /// Gives `part` the keyboard. The words keep what is selected in them.
    func takeKeyboard(at part: Part = .words) {
        switch part {
        case .words:
            window?.makeFirstResponder(text)
            text.unregisterDraggedTypes()
        case .x: pinRow.x.takeKeyboard()
        case .y: pinRow.y.takeKeyboard()
        }
    }

    /// Shows where the pin of `draft` is now, and what is drawn.
    func show(_ draft: BoardEditing.CommentDraft) {
        isDrawnOn = Self.isDrawnOn(draft)
        pinRow.show(draft.pin)
        drawRow.show(draft)
        allowApply()
        onResize()
    }

    /// What was refused is not what is there now.
    func takeBackRefusal() {
        if !warningArea.isHidden { show(writing: false) }
    }

    /// A write leaves the words selectable. A refusal gives `part` the keyboard again.
    func show(writing: Bool, refusal: String? = nil, at part: Part = .words) {
        isWriting = writing
        text.isEditable = !writing
        text.isSelectable = true
        pinRow.isEnabled = !writing
        drawRow.isEnabled = !writing
        allowApply()
        cancelButton.isEnabled = !writing
        reason.stringValue = refusal ?? ""
        warningArea.isHidden = refusal == nil
        onResize()
        if let refusal {
            takeKeyboard(at: part)
            announce(refusal)
        }
    }

    /// Places the contents and gives the height for the window to use at this width.
    func fit(width: CGFloat, maximumHeight: CGFloat) -> CGFloat {
        let inside = max(1, width - 24)
        name.frame = NSRect(x: 12, y: 12, width: inside, height: 15)
        let (pin, drawn) = (pinRow.fit(width: inside), drawRow.fit(width: inside))
        let place = pin + 6 + drawn + 8
        let warning = warningArea.isHidden ? 0 : min(reason.height(at: inside), max(16, maximumHeight - 127 - place)) + 6
        let button = min(74, max(1, (inside - 8) / 2))
        let height = min(62, max(36, maximumHeight - 85 - place - warning))
        well.frame = NSRect(x: 12, y: 33, width: inside, height: height)
        field.frame = well.bounds
        pinRow.frame = NSRect(x: 12, y: well.frame.maxY + 8, width: inside, height: pin)
        drawRow.frame = NSRect(x: 12, y: pinRow.frame.maxY + 6, width: inside, height: drawn)
        warningArea.frame = NSRect(x: 12, y: drawRow.frame.maxY + 6, width: inside, height: max(0, warning - 6))
        let y = drawRow.frame.maxY + warning + 10
        applyButton.frame = NSRect(x: width - 12 - button, y: y, width: button, height: 30)
        cancelButton.frame = NSRect(x: applyButton.frame.minX - 8 - button, y: y, width: button, height: 30)
        return y + 42
    }

    func textDidChange(_ notification: Notification) {
        takeBackRefusal()
        allowApply()
        onType(text.string)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard part != nil, !text.hasMarkedText(), text.isEditable,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.keyCode == 36 || event.keyCode == 76 else { return super.performKeyEquivalent(with: event) }
        apply()
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(cancelOperation(_:)): cancelOperation(nil)
        case #selector(insertTab(_:)): window?.selectNextKeyView(textView)
        case #selector(insertBacktab(_:)): window?.selectPreviousKeyView(textView)
        default: return false
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if cancelButton.isEnabled, !text.hasMarkedText() { onCancel() }
    }
}
