import AppKit
import TackCore
import TackViewer

/// The words of a note being typed, in the note's own box over the board, set as they will lie there. It keeps the cursor, what is
/// selected and what can be undone while the board moves below it, the sheets of the window go elsewhere, and a write is refused.
@MainActor
final class NoteEditor: NSView, NSTextViewDelegate {
    /// How the note looks, in pixels of what it is on.
    struct Setting: Equatable {
        var box: SceneSize
        /// Of the words.
        var size: Double
        var colour: MarkColor
        var fill: MarkColor
    }

    /// A scroll the words need none of moves the board.
    private final class Scroll: NSScrollView {
        override func scrollWheel(with event: NSEvent) {
            let isWhole = (documentView?.frame.height ?? 0) <= contentView.bounds.height + 1
            if isWhole { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
        }
        override func magnify(with event: NSEvent) { nextResponder?.magnify(with: event) }
    }

    /// The accent's line around the box, in points.
    private static let edge = 2.0
    /// The least size of the words on the screen, in points. A note smaller than that is typed larger than it is.
    private static let leastSize = 11.0

    private let scroll = Scroll()
    private let text = TypedText(usingTextLayoutManager: false)
    /// Of what is typed here, and gone with it.
    private let typing = UndoManager()
    private var setting: Setting?
    private let onType: (String) -> Void
    private let onApply: () -> Void
    private let onCancel: () -> Void
    /// Tab from the words, and Shift-Tab.
    var onLeave: (_ backward: Bool) -> Void = { _ in }

    /// Starts from `words`. `onType` runs with what is typed each time that changes, `onApply` as Cmd-Return is pressed, here or where
    /// the window hands on a key, and `onCancel` with Escape.
    init(_ words: String, onType: @escaping (String) -> Void, onApply: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onType = onType
        self.onApply = onApply
        self.onCancel = onCancel
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = Self.edge
        layer?.borderColor = NSColor.controlAccentColor.inDarkWindow
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        // The view of the board alone zooms it.
        (scroll.minMagnification, scroll.maxMagnification) = (0.0001, 10_000)
        scroll.focusRingType = .none
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.focusRingType = .none
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.string = words
        text.setAccessibilityLabel(NoteField.note.name)
        text.delegate = self
        text.unregisterDraggedTypes()
        scroll.documentView = text
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes the editor of a note")
    }

    override var isFlipped: Bool { true }

    var hasKeyboard: Bool { window?.firstResponder === text }

    func takeKeyboard() {
        window?.makeFirstResponder(text)
        text.unregisterDraggedTypes()
    }

    /// Whether the words can be changed. What is selected stays, also to be copied.
    var isEditable: Bool {
        get { text.isEditable }
        set {
            guard newValue != text.isEditable else { return }
            text.isEditable = newValue
            text.isSelectable = true
        }
    }

    /// Whether an input method composes something, which is not to be written yet.
    var isComposing: Bool { text.hasMarkedText() }

    /// Takes what an input method composes as it is, for what is typed to be written from outside.
    func endComposition() {
        guard isComposing else { return }
        text.unmarkText()
        text.inputContext?.discardMarkedText()
        onType(text.string)
    }

    // MARK: - Where it lies

    /// Lies over the note, whose corner is at `corner` of `canvas` with `zoom` points to each of its pixels, as far as that is inside
    /// `area` there, and else as near to it as `area` has room. The words are set as `setting` has it.
    func lie(at corner: ViewPoint, zoom: Double, in area: ViewRect, of canvas: NSView, as setting: Setting) {
        set(as: setting)
        let shown = max(zoom, Self.leastSize / setting.size)
        let magnification = CGFloat(shown)
        let isZoomed = abs(scroll.magnification - magnification) > 1e-9 * magnification
        let size = NSSize(width: min(setting.box.width * shown, area.width), height: min(setting.box.height * shown, area.height))
        let place = NSRect(
            x: min(max(corner.x, area.x), area.maxX - size.width), y: min(max(corner.y, area.y), area.maxY - size.height),
            width: size.width, height: size.height)
        let next = superview?.convert(place, from: canvas) ?? place
        let isResized = next.size != frame.size
        if next != frame { frame = next }
        guard isZoomed || isResized else { return }
        scroll.frame = bounds
        if isZoomed { scroll.magnification = magnification }
        text.scrollRangeToVisible(text.selectedRange())
    }

    /// Sets the words as the board does: in the font of notes, each line as high as the others, with its letters in the middle.
    private func set(as next: Setting) {
        guard next != setting else { return }
        let before = setting
        setting = next
        layer?.backgroundColor = next.fill.cgColor
        if before?.box != next.box || before?.size != next.size {
            let padding = min(next.size / 2, next.box.width / 4)
            text.textContainerInset = NSSize(width: padding, height: padding)
            (text.minSize, text.maxSize) = (NSSize(next.box), NSSize(width: next.box.width, height: .greatestFiniteMagnitude))
            text.setFrameSize(NSSize(next.box))
        }
        // An input method composes on in the words as they are.
        guard before?.size != next.size || before?.colour != next.colour else { return }
        let colour = NSColor(cgColor: next.colour.cgColor) ?? .black
        text.insertionPointColor = colour
        let font = NSFont.systemFont(ofSize: next.size)
        let advance = 1.4 * next.size
        let lines = NSMutableParagraphStyle()
        (lines.minimumLineHeight, lines.maximumLineHeight) = (advance, advance)
        lines.lineBreakStrategy = []
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: colour, .paragraphStyle: lines,
            .baselineOffset: (advance - CTFontGetAscent(font) - CTFontGetDescent(font)) / 2,
        ]
        text.defaultParagraphStyle = lines
        text.typingAttributes = attributes
        if let storage = text.textStorage, storage.length > 0 {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    // MARK: - The keys

    func undoManager(for view: NSTextView) -> UndoManager? { typing }

    func textDidChange(_ notification: Notification) { onType(text.string) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard hasKeyboard, !isComposing, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.keyCode == 36 || event.keyCode == 76 else { return super.performKeyEquivalent(with: event) }
        onApply()
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(cancelOperation(_:)): onCancel()
        case #selector(insertTab(_:)): onLeave(false)
        case #selector(insertBacktab(_:)): onLeave(true)
        default: return false
        }
        return true
    }
}

extension NSSize {
    fileprivate init(_ size: SceneSize) { self.init(width: size.width, height: size.height) }
}
