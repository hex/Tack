import AppKit
import TackCore
import TackViewer

private extension PictureField {
    /// What is typed there, for assistive technology and under the pointer.
    var help: String {
        switch self {
        case .x: "Pixels from the left edge of the sheet to the picture"
        case .y: "Pixels from the top edge of the sheet to the label over the picture"
        case .scale: "How large the picture shows: 1 is a pixel of it to a pixel of the sheet, and 0.5 half as wide and as high"
        case .left: "Pixels from the left edge of the image to the left edge of the crop"
        case .top: "Pixels from the top edge of the image to the top edge of the crop"
        case .right: "Pixels from the left edge of the image to the right edge of the crop"
        case .bottom: "Pixels from the top edge of the image to the bottom edge of the crop"
        }
    }

    /// What is before the digits, where that is not all of the name.
    var sign: String? {
        switch self {
        case .left: "Left"
        case .top: "Top"
        case .right: "Right"
        case .bottom: "Bottom"
        case .x, .y, .scale: nil
        }
    }

    /// What it is typed for, with those beside it.
    var purpose: String {
        switch self {
        case .x, .y: "Place"
        case .scale: "Scale"
        case .left, .top, .right, .bottom: "Crop"
        }
    }
}

/// The place, the scale or the crop of the picture that leads in numbers, in glass beside it. What is typed shows on the board at once, and stays
/// in its field until it is applied or given up.
@MainActor
final class PictureInspector: CommentSurface, NSTextFieldDelegate {
    private static let rowHeight = 24.0
    private static let gap = 6.0
    private static let margin = 12.0

    private let name = NSTextField(labelWithString: "")
    private let fields: [(field: PictureField, view: PixelField)]
    private let reason = WrappingLabel("")
    private let cancelButton: ActionButton
    private let applyButton: MainButton
    private let onType: (String, PictureField) -> Void
    private let onApply: () -> Void
    private let onCancel: () -> Void

    /// Has a field for each of `numbers`. `onType` runs with the text of a field each time that changes, `onApply` and `onCancel` when
    /// what is typed is to be written or given up.
    init(
        for numbers: [PictureField], onType: @escaping (String, PictureField) -> Void, onApply: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onType = onType
        self.onApply = onApply
        self.onCancel = onCancel
        fields = numbers.map { ($0, PixelField($0.name, sign: $0.sign, help: $0.help)) }
        cancelButton = ActionButton(title: "Cancel", onPress: onCancel)
        applyButton = MainButton(title: "Apply", onPress: onApply)
        super.init(radius: 14)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        reason.font = .systemFont(ofSize: 12)
        reason.textColor = .systemOrange
        for view in [name] + fields.map(\.view) + [reason, cancelButton, applyButton] as [NSView] { face.addSubview(view) }
        for (_, view) in fields { view.text.delegate = self }
        applyButton.isEnabled = true
    }

    /// Shows what `text` has for each field of the picture called `picture`.
    func show(_ picture: String, _ text: (PictureField) -> String) {
        if name.stringValue != picture {
            name.stringValue = picture
            setAccessibilityLabel("\(fields[0].field.purpose) of \(picture)")
        }
        for (field, view) in fields where view.typed != text(field) { view.typed = text(field) }
    }

    /// Has what was refused go by the board as it is now: `words` say why it would be, and nil that it would not.
    func update(reason words: String?) {
        guard !reason.stringValue.isEmpty, reason.stringValue != words ?? "" else { return }
        reason.stringValue = words ?? ""
        onResize()
    }

    /// Says why the numbers are not applied, and has the one that is about typed again.
    func refuse(_ words: String, at field: PictureField?) {
        reason.stringValue = words
        onResize()
        announce(words)
        if let field { takeKeyboard(at: field) }
    }

    /// Has `field` typed, or the first one.
    func takeKeyboard(at field: PictureField? = nil) {
        (field.flatMap { field in fields.first { $0.field == field } } ?? fields.first)?.view.takeKeyboard()
    }

    /// Places the contents and gives the height for the window to use at this width.
    func fit(width: CGFloat) -> CGFloat {
        let inside = max(1, width - 2 * Self.margin), side = fields.count == 1 ? inside : (inside - Self.gap) / 2
        name.frame = NSRect(x: Self.margin, y: 11, width: inside, height: 17)
        var y = 36.0
        // Two to a row.
        for (index, (_, view)) in fields.enumerated() {
            let (row, column) = index.quotientAndRemainder(dividingBy: 2)
            view.frame = NSRect(
                x: Self.margin + CGFloat(column) * (side + Self.gap), y: y + CGFloat(row) * (Self.rowHeight + Self.gap), width: side,
                height: Self.rowHeight)
        }
        y += CGFloat((fields.count + 1) / 2) * (Self.rowHeight + Self.gap)
        reason.isHidden = reason.stringValue.isEmpty
        if !reason.isHidden {
            let height = reason.height(at: inside)
            reason.frame = NSRect(x: Self.margin, y: y + 2, width: inside, height: height)
            y += height + 8
        }
        let button = min(74, (inside - 8) / 2)
        applyButton.frame = NSRect(x: width - Self.margin - button, y: y + 4, width: button, height: 30)
        cancelButton.frame = NSRect(x: applyButton.frame.minX - 8 - button, y: y + 4, width: button, height: 30)
        return y + 4 + 30 + Self.margin
    }

    // MARK: - The keys

    func controlTextDidChange(_ notification: Notification) {
        guard let (field, view) = fields.first(where: { $0.view.text === notification.object as? NSTextField }) else { return }
        // What was refused is not what is there now.
        update(reason: nil)
        onType(view.typed, field)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        for (_, view) in fields where view.text === notification.object as? NSTextField { view.showFocus(false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(insertNewline(_:)): onApply()
        case #selector(cancelOperation(_:)): onCancel()
        default: return false
        }
        return true
    }

    /// With the keyboard on a button of it.
    override func cancelOperation(_ sender: Any?) { onCancel() }
}
