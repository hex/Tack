import AppKit
import TackCore
import TackViewer

/// A stroke as its inspector shows it.
struct StrokeNumbers {
    /// What it is called.
    let name: String
    /// What it is on.
    let place: String
    let form: MarkForm
    /// Why it is left to review; nil for one typed from the start.
    var reason: String?
    /// Whether it is a mark of the board, which can go onto something else.
    var isOnBoard = false
}

extension StrokeNumbers {
    init(_ draft: StrokeDrawing.Draft) {
        self.init(
            name: draft.form.tool.name, place: draft.place, form: draft.form, reason: draft.reason, isOnBoard: draft.original != nil)
    }
}

/// The numbers of one stroke, in glass beside the picture it is on: one typed from the start, one of the board typed again, or one that
/// did not get onto the board, with the reason. What is typed stays as it is until it is applied or given up.
@MainActor
final class StrokeInspector: CommentSurface, NSTextFieldDelegate {
    private static let rowHeight = 24.0
    private static let gap = 6.0
    private static let margin = 12.0
    /// The most rows of the path of a pen to show at once.
    private static let mostRows = 7.5
    /// The least width of a field that has room for the colour beside its digits, and of the one with the width of the line.
    private static let leastWithSwatch = 116.0
    private static let leastOfWidth = 72.0

    private final class Numbers: NSView {
        override var isFlipped: Bool { true }
    }

    private let tool: NSTextField
    /// What the stroke is on, for one of the board to be chosen again.
    private let target: NSView
    /// In the order they are read.
    private var fields: [(field: MarkField, view: PixelField)]
    /// The fields of where the stroke is. The path of a pen can have more points than `scroll` has room for.
    private let numbers = Numbers()
    private let scroll = NSScrollView()
    /// Adds a point to the path of a pen; nil for the other tools.
    private let pointButton: ActionButton?
    /// The colour typed.
    private let swatch = NSView()
    private let swatches: [Swatch]
    private let reason = WrappingLabel("")
    /// Why the stroke is left to review; empty for one typed from the start.
    private let why: String
    private let cancelButton: ActionButton
    private let applyButton: MainButton
    private let onType: (String, MarkField) -> Void
    private let onApply: () -> Void
    private let onCancel: () -> Void

    /// Shows `stroke` first. `onType` runs with the text of a field each time that changes, `onAddPoint` when the path of a pen is to
    /// have one more, `onRetarget` with the picture that the stroke is to go onto, one of `places`, or nil for the background, and
    /// `onApply` and `onCancel` when it is to be written or given up.
    init(
        _ stroke: StrokeNumbers, onType: @escaping (String, MarkField) -> Void, onAddPoint: @escaping () -> Void = {},
        places: @escaping () -> [MarkPlace] = { [] }, onRetarget: @escaping (PanelID?) -> Void = { _ in },
        onApply: @escaping () -> Void, onCancel: @escaping () -> Void
    ) {
        why = stroke.reason ?? ""
        self.onType = onType
        self.onApply = onApply
        self.onCancel = onCancel
        tool = NSTextField(labelWithString: stroke.name)
        target = stroke.isOnBoard ? TargetPicker(places: places, onChoose: onRetarget) : Self.targetLabel()
        fields = []
        pointButton = stroke.form.tool == .pen ? ActionButton(title: "Add Point", onPress: onAddPoint) : nil
        swatches = Swatch.colours.map { name, colour in Swatch(colour, named: name) { onType(colour.rawValue, .colour) } }
        cancelButton = ActionButton(title: stroke.reason == nil ? "Cancel" : "Discard", onPress: onCancel)
        applyButton = MainButton(title: "Apply", onPress: onApply)
        super.init(radius: 14)
        tool.font = .systemFont(ofSize: 13, weight: .semibold)
        reason.font = .systemFont(ofSize: 12)
        reason.textColor = .systemOrange
        reason.stringValue = why
        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = 5
        swatch.layer?.borderWidth = 1
        swatch.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = numbers
        pointButton?.lead(with: "plus")
        pointButton?.imageHugsTitle = true
        for view in [tool, target, scroll, reason, cancelButton, applyButton] as [NSView] { face.addSubview(view) }
        if let pointButton { face.addSubview(pointButton) }
        addFields(of: stroke.form)
        for view in [swatch] + swatches { face.addSubview(view) }
        showPlace(of: stroke)
        showTexts(of: stroke.form)
    }

    private func showPlace(of stroke: StrokeNumbers) {
        setAccessibilityLabel("\(stroke.name) on \(stroke.place)")
        say(stroke.place, on: stroke.form.panel, in: target)
    }

    /// Adds the fields of `form` that are not there, each in its place.
    private func addFields(of form: MarkForm) {
        for (index, field) in form.fields.enumerated() where index == fields.count || fields[index].field != field {
            let view = PixelField(field.name, help: Self.help(for: field, of: form.size))
            view.text.delegate = self
            fields.insert((field, view), at: index)
            (field == .width || field == .colour ? face : numbers).addSubview(view)
        }
    }

    /// Shows the numbers of `form` and its colour. The origin of a path follows its points until one is typed.
    private func showTexts(of form: MarkForm) {
        for (field, view) in fields {
            let text = form.text(for: field)
            if view.typed != text { view.typed = text }
        }
        let colour = form.colour
        swatch.layer?.backgroundColor = colour?.cgColor
        for swatch in swatches { swatch.isChosen = swatch.colour == colour }
    }

    /// Shows `stroke` as it was changed here. A point added gets the keyboard.
    func show(_ stroke: StrokeNumbers) {
        let form = stroke.form
        showPlace(of: stroke)
        for (field, view) in fields { view.say(Self.help(for: field, of: form.size)) }
        let added = form.fields.count > fields.count ? form.fields[fields.count - 2] : nil
        addFields(of: form)
        showTexts(of: form)
        // What was refused is not what is there now.
        let saysRefusal = reason.stringValue != why
        reason.stringValue = why
        if added != nil || saysRefusal { onResize() }
        if let added { takeKeyboard(at: added) }
    }

    private static func help(for field: MarkField, of size: SceneSize) -> String {
        switch field {
        case .startX, .endX, .originX, .pointX: "Pixels from the left edge, 0 to \(Int(size.width))"
        case .startY, .endY, .originY, .pointY: "Pixels from the top edge, 0 to \(Int(size.height))"
        case .width: "Pixels"
        case .colour: "Six hex digits"
        }
    }

    /// Whether the stroke can be applied to what is on the board now.
    func allowApply(_ allowed: Bool) { applyButton.isEnabled = allowed }

    /// Says why the stroke is not applied, and has `field` typed again when it is about that one.
    func refuse(_ words: String, at field: MarkField?) {
        reason.stringValue = words
        onResize()
        announce(words)
        if let field { takeKeyboard(at: field) }
    }

    /// Gives `field` the keyboard, or the first one.
    func takeKeyboard(at field: MarkField? = nil) {
        (fields.first { $0.field == field } ?? fields[0]).view.takeKeyboard()
    }

    /// Places the contents and gives the height for the window to use at this width, `room` where the points of a path allow it.
    func fit(width: CGFloat, in room: CGFloat) -> CGFloat {
        let inside = max(1, width - 2 * Self.margin)
        let side = (inside - Self.gap) / 2
        let name = min(ceil(tool.fittingSize.width), side)
        tool.frame = NSRect(x: Self.margin, y: 11, width: name, height: 17)
        placeTarget(target, at: Self.margin + name + 8, width: max(0, inside - name - 8))
        let top = 36.0, row = Self.rowHeight + Self.gap
        let words = reason.stringValue.isEmpty ? 0 : reason.height(at: inside)
        let rows = CGFloat(fields.count / 2 - 1)
        let below = (pointButton == nil ? 0 : row) + row + Swatch.side + Self.gap + (words == 0 ? 0 : words + 8) + 4 + 30 + Self.margin
        let most = min((room - top - below) / row, Self.mostRows)
        // Half a row at the bottom edge says that there are more.
        let height = (rows <= most ? rows : max(1.5, (most - 0.5).rounded(.down) + 0.5)) * row
        fitNumbers(in: NSRect(x: 0, y: top, width: width, height: height), side: side)
        // Fields that scroll away end before what is below them.
        var y = top + height + (rows <= most ? 0 : Self.gap)
        if let pointButton {
            pointButton.frame = NSRect(x: Self.margin, y: y, width: inside, height: Self.rowHeight)
            y += row
        }
        // In a narrow window the colour takes room from the width of the line, which has fewer digits.
        let colour = max(side, min(Self.leastWithSwatch, inside - Self.gap - Self.leastOfWidth))
        for (field, view) in fields.suffix(2) {
            let isColour = field == .colour, width = isColour ? colour : inside - Self.gap - colour
            view.frame = NSRect(
                x: isColour ? Self.margin + inside - width : Self.margin, y: y, width: width, height: Self.rowHeight)
            guard isColour else { continue }
            swatch.frame = NSRect(x: view.frame.maxX - 19, y: view.frame.minY + 5, width: 14, height: 14)
            // Still narrower, the digits need the room.
            swatch.isHidden = width < Self.leastWithSwatch
        }
        y += row
        // The dots of the first and the last line up with the edges of the fields.
        let (first, step) = (Self.margin - Swatch.edge, (inside + 2 * Swatch.edge - Swatch.side) / CGFloat(swatches.count - 1))
        for (index, swatch) in swatches.enumerated() {
            swatch.frame = NSRect(x: first + CGFloat(index) * step, y: y, width: Swatch.side, height: Swatch.side)
        }
        y += Swatch.side + Self.gap
        if words > 0 {
            reason.frame = NSRect(x: Self.margin, y: y + 2, width: inside, height: words)
            y += words + 8
        }
        reason.isHidden = words == 0
        let button = min(74, (inside - 8) / 2)
        applyButton.frame = NSRect(x: width - Self.margin - button, y: y + 4, width: button, height: 30)
        cancelButton.frame = NSRect(x: applyButton.frame.minX - 8 - button, y: y + 4, width: button, height: 30)
        return y + 4 + 30 + Self.margin
    }

    /// Places the fields of where the stroke is in `frame`, in two columns of width `side`.
    private func fitNumbers(in frame: NSRect, side: CGFloat) {
        let place = fields.dropLast(2)
        let height = CGFloat(place.count / 2) * (Self.rowHeight + Self.gap)
        scroll.frame = frame
        // A scroller that is always there takes its room from the right column.
        let bar = height > frame.height && scroll.scrollerStyle == .legacy
            ? max(0, NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) - Self.margin + Self.gap) : 0
        numbers.setFrameSize(NSSize(width: frame.width, height: height))
        for (index, (_, view)) in place.enumerated() {
            let isLeft = index.isMultiple(of: 2)
            view.frame = NSRect(
                x: isLeft ? Self.margin : Self.margin + side + Self.gap, y: CGFloat(index / 2) * (Self.rowHeight + Self.gap),
                width: isLeft ? side : side - bar, height: Self.rowHeight)
        }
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
        case #selector(cancelOperation(_:)): onCancel()
        default: return false
        }
        return true
    }

    /// With the keyboard on a button of it.
    override func cancelOperation(_ sender: Any?) { onCancel() }
}
