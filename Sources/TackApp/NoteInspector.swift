import AppKit
import TackCore
import TackViewer

/// The numbers and the colours of the note being typed, in glass beside it, with what is wrong with them, and what the note on the
/// board says by now when somebody else changed it.
@MainActor
final class NoteInspector: CommentSurface, NSTextFieldDelegate {
    private static let rowHeight = 24.0
    private static let gap = 6.0
    private static let margin = 12.0
    /// The least width of a field with room for all digits of a colour.
    private static let leastForColour = 92.0
    /// The most of what the board says to show at once, in points.
    private static let mostOfTheirs = 72.0

    /// Those a note is read well on in its own dark letters, the one it starts with first.
    private static let fills = [
        ("Yellow", MarkDefaults.noteFill), ("Orange", MarkColor("#ffc48a")!), ("Pink", MarkColor("#ffb3c7")!), ("Purple", MarkColor("#d6c2ff")!),
        ("Blue", MarkColor("#a9d8ff")!), ("Green", MarkColor("#b9ecb0")!), ("Gray", MarkColor("#d9d9d9")!), ("White", MarkColor("#ffffff")!),
    ]

    private let name = NSTextField(labelWithString: NoteField.note.name)
    /// What the note is on, for one of the board to be chosen again.
    private let target: NSView
    private let fields: [(field: NoteField, view: PixelField)]
    private let swatches: [Swatch]
    private let reason = WrappingLabel("")
    /// Takes the place on offer when the note does not fit where it is.
    private let moveButton: ActionButton
    private var offered: ScenePoint?
    /// What the board says, and the button to go on from that.
    private let theirsName = NSTextField(labelWithString: "On the board now")
    private let theirs = WrappingLabel("")
    private lazy var theirsArea = scrollView(of: theirs)
    private let reviewButton: ActionButton
    private var seen: Mark?
    private let cancelButton: ActionButton
    private let applyButton: MainButton
    private let onType: (String, NoteField) -> Void
    private let onApply: () -> Void
    private let onCancel: () -> Void
    /// Tab from the last field, and Shift-Tab from the first.
    var onLeave: () -> Void = {}

    /// `isOnBoard` for a note of the board, which can go onto another of `places`: `onRetarget` runs with that picture, or with nil for the
    /// background. `onType` runs with the text of a field each time that changes, `onMove` with the origin on offer once the person takes
    /// it, `onReview` with the note of the board that shows here once the person has seen it, and `onApply` and
    /// `onCancel` when the note is to be written or given up.
    init(
        isOnBoard: Bool, places: @escaping () -> [MarkPlace], onRetarget: @escaping (PanelID?) -> Void,
        onType: @escaping (String, NoteField) -> Void, onMove: @escaping (ScenePoint) -> Void,
        onReview: @escaping (Mark) -> Void, onApply: @escaping () -> Void, onCancel: @escaping () -> Void
    ) {
        self.onType = onType
        self.onApply = onApply
        self.onCancel = onCancel
        target = isOnBoard ? TargetPicker(places: places, onChoose: onRetarget) : Self.targetLabel()
        fields = [NoteField.originX, .originY, .width, .size, .textColour, .fill].map { field in
            (field, PixelField(field.name, sign: field == .textColour ? "Text" : nil, help: Self.help(for: field)))
        }
        swatches = Self.fills.map { name, colour in Swatch(colour, named: "\(name) Fill") { onType(colour.rawValue, .fill) } }
        var move: () -> Void = {}, review: () -> Void = {}
        moveButton = ActionButton(title: "") { move() }
        reviewButton = ActionButton(title: "Review") { review() }
        cancelButton = ActionButton(title: "Cancel", onPress: onCancel)
        applyButton = MainButton(title: "Apply", onPress: onApply)
        super.init(radius: 14)
        move = { [weak self] in if let offered = self?.offered { onMove(offered) } }
        review = { [weak self] in if let seen = self?.seen { onReview(seen) } }
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        theirsName.font = .systemFont(ofSize: 11.5, weight: .medium)
        theirsName.textColor = Self.quiet
        theirs.font = .systemFont(ofSize: 12)
        theirs.isSelectable = true
        reviewButton.toolTip = "Keep your words, and have Apply replace these"
        reason.font = .systemFont(ofSize: 12)
        reason.textColor = .systemOrange
        for (_, view) in fields { view.text.delegate = self }
        let views: [NSView] = [name, target] + fields.map(\.view) + swatches
            + [reason, moveButton, theirsName, theirsArea, reviewButton, cancelButton, applyButton]
        for view in views { face.addSubview(view) }
    }

    private static func help(for field: NoteField) -> String {
        switch field {
        case .originX: "Pixels from the left edge"
        case .originY: "Pixels from the top edge"
        case .width, .size: "Pixels"
        case .textColour, .fill: "Six hex digits"
        case .note: preconditionFailure("the words of a note are typed on the board")
        }
    }

    /// Says that the note is on `place`, which `picture` is, or the background with nil.
    func show(place: String, of picture: PanelID?) {
        setAccessibilityLabel("Note on \(place)")
        say(place, on: picture, in: target)
        onResize()
    }

    /// Shows the numbers of `form`, and `current`, the note as the board has it by now, while the person has not seen that.
    func show(_ form: NoteForm, current: Mark?) {
        for (field, view) in fields {
            let text = form.text(for: field)
            if view.typed != text { view.typed = text }
        }
        for swatch in swatches { swatch.isChosen = swatch.colour == form.fill }
        let isSeen = if let current, let seen { current.isExactly(seen) } else { current == nil && seen == nil }
        guard !isSeen else { return }
        seen = current
        if case .note(let note) = current?.shape { theirs.stringValue = note.text.rawValue }
        onResize()
    }

    /// Whether anything can be changed: not while the note is being written.
    func allowChanges(_ allowed: Bool) {
        for (_, view) in fields { view.text.isEditable = allowed }
        for button in swatches + [moveButton, reviewButton, cancelButton] as [NSButton] { button.isEnabled = allowed }
        applyButton.isEnabled = allowed
    }

    /// Says why the note is not applied, for `error` with another place on offer when there is one.
    func refuse(_ words: String, for error: NoteFormError? = nil) {
        reason.stringValue = words
        offered = error?.suggestion
        moveButton.title = error?.offer ?? ""
        onResize()
        announce(words)
    }

    /// What was refused is not what is there now.
    func takeBackRefusal() {
        guard !reason.stringValue.isEmpty else { return }
        reason.stringValue = ""
        offered = nil
        onResize()
    }

    /// Gives `field` the keyboard, or the first one.
    func takeKeyboard(at field: NoteField? = nil) {
        (fields.first { $0.field == field } ?? fields[0]).view.takeKeyboard()
    }

    /// Gives the last field the keyboard.
    func takeKeyboardFromBehind() { fields[fields.count - 1].view.takeKeyboard() }

    /// Places the contents and gives the height for the window to use at this width.
    func fit(width: CGFloat) -> CGFloat {
        let inside = max(1, width - 2 * Self.margin)
        let side = (inside - Self.gap) / 2, row = Self.rowHeight + Self.gap
        let title = min(ceil(name.fittingSize.width), side)
        name.frame = NSRect(x: Self.margin, y: 11, width: title, height: 17)
        placeTarget(target, at: Self.margin + title + 8, width: max(0, inside - title - 8))
        var y = 36.0
        var x = Self.margin
        for (field, view) in fields {
            // In a narrow window each colour has a line of its own.
            let isWhole = side < Self.leastForColour && [.textColour, .fill].contains(field)
            view.frame = NSRect(x: x, y: y, width: isWhole ? inside : side, height: Self.rowHeight)
            let endsLine = isWhole || x > Self.margin
            x = endsLine ? Self.margin : x + side + Self.gap
            y += endsLine ? row : 0
        }
        // The dots of the first and the last line up with the edges of the fields.
        let (first, step) = (Self.margin - Swatch.edge, (inside + 2 * Swatch.edge - Swatch.side) / CGFloat(swatches.count - 1))
        for (index, swatch) in swatches.enumerated() {
            swatch.frame = NSRect(x: first + CGFloat(index) * step, y: y, width: Swatch.side, height: Swatch.side)
        }
        y += Swatch.side + Self.gap
        for view in [theirsName, theirsArea, reviewButton] as [NSView] { view.isHidden = seen == nil }
        if seen != nil {
            let words = min(theirs.height(at: inside), Self.mostOfTheirs)
            theirsName.frame = NSRect(x: Self.margin, y: y + 2, width: inside, height: 15)
            theirsArea.frame = NSRect(x: Self.margin, y: y + 20, width: inside, height: words)
            reviewButton.frame = NSRect(x: Self.margin, y: y + 26 + words, width: min(80, inside), height: Self.rowHeight)
            y += 26 + words + row
        }
        reason.isHidden = reason.stringValue.isEmpty
        if !reason.isHidden {
            let words = reason.height(at: inside)
            reason.frame = NSRect(x: Self.margin, y: y + 2, width: inside, height: words)
            y += words + 8
        }
        moveButton.isHidden = offered == nil
        if offered != nil {
            moveButton.frame = NSRect(x: Self.margin, y: y, width: inside, height: Self.rowHeight)
            y += row
        }
        let button = min(74, (inside - 8) / 2)
        applyButton.frame = NSRect(x: width - Self.margin - button, y: y + 4, width: button, height: 30)
        cancelButton.frame = NSRect(x: applyButton.frame.minX - 8 - button, y: y + 4, width: button, height: 30)
        return y + 4 + 30 + Self.margin
    }

    // MARK: - The keys

    func controlTextDidChange(_ notification: Notification) {
        guard let (field, view) = fields.first(where: { $0.view.text === notification.object as? NSTextField }) else { return }
        onType(view.typed, field)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        for (_, view) in fields where view.text === notification.object as? NSTextField { view.showFocus(false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(insertNewline(_:)): if applyButton.isEnabled { onApply() }
        case #selector(cancelOperation(_:)): if cancelButton.isEnabled { onCancel() }
        // Tab goes round: from the words through the fields, and with the keyboard set to reach them through the buttons.
        case #selector(insertTab(_:)) where control === fields[fields.count - 1].view.text && !NSApp.isFullKeyboardAccessEnabled: onLeave()
        case #selector(insertBacktab(_:)) where control === fields[0].view.text: onLeave()
        default: return false
        }
        return true
    }

    /// With the keyboard on a button of it.
    override func cancelOperation(_ sender: Any?) { if cancelButton.isEnabled { onCancel() } }
}
