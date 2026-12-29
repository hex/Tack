import AppKit
import TackCore
import TackViewer

/// The button of one sheet: its name, a small picture of it, and the dot of one that changed. This is what a tab and a cell
/// have in common; how large they are and where these lie in them is their own.
@MainActor
class SheetButton: HoverButton {
    var tab: SheetTab {
        didSet {
            guard tab != oldValue else { return }
            describe()
            if tab.isShown != oldValue.isShown, let cell { NSAccessibility.post(element: cell, notification: .valueChanged) }
        }
    }
    /// The name typed for the sheet in the field over the button, which draws none then; nil while there is no field.
    var typed: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// The picture of the sheet; an empty one shows until there is one.
    var picture: CGImage? {
        didSet { if picture !== oldValue { needsDisplay = true } }
    }
    /// Where the field lies that a name is typed in.
    let fieldSpace = NSLayoutGuide()
    /// The font of the name of the sheet shown, and of one being typed.
    let nameFont: NSFont
    private let otherNameFont: NSFont
    /// The most room a name gets.
    let widestName: Double
    /// Whether it is a cell of the row over the bar. That one comes into view at once, and stays where it is as a click gives it the
    /// focus, for the second click to find it.
    var isOverBar = false
    /// By how many sheets an arrow key moves the focus. One that is not here is the board's.
    private let arrows: [NSEvent.SpecialKey: Int]
    /// Moves the focus from this button's sheet by a number of sheets.
    private let onMove: (SheetID, Int) -> Void
    /// Has a name typed for this button's sheet.
    private let onEdit: (SheetID) -> Void
    /// Whether what the mouse moves goes to the sheet when it is let go now.
    var isTarget = false {
        didSet { if isTarget != oldValue { needsDisplay = true } }
    }

    init(
        _ tab: SheetTab, fontSize: Double, widestName: Double, arrows: [NSEvent.SpecialKey: Int],
        onMove: @escaping (SheetID, Int) -> Void, onEdit: @escaping (SheetID) -> Void
    ) {
        self.tab = tab
        nameFont = .systemFont(ofSize: fontSize, weight: .semibold)
        otherNameFont = .systemFont(ofSize: fontSize, weight: .medium)
        self.widestName = widestName
        self.arrows = arrows
        self.onMove = onMove
        self.onEdit = onEdit
        super.init(frame: .zero)
        isBordered = false
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityRole(.radioButton)
        cell?.setAccessibilitySubrole(.tabButtonSubrole)
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            setContentHuggingPriority(.required, for: axis)
            setContentCompressionResistancePriority(.required, for: axis)
        }
        addLayoutGuide(fieldSpace)
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the tabs make their buttons themselves")
    }

    private func describe() {
        let name = tab.name.rawValue
        title = name
        toolTip = width(of: name) > widestName ? name : nil
        cell?.setAccessibilityTitle(name)
        cell?.setAccessibilityLabel(tab.hasChanges ? "\(name), has changes" : name)
        cell?.setAccessibilityValue(tab.isShown ? 1 : 0)
        cell?.setAccessibilitySelected(tab.isShown)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    /// How wide `name` is on the button of the sheet shown.
    func width(of name: String) -> Double { textWidth(of: name, nameFont) }

    /// Whether the whole of it shows among the others scrolled, or as much as there is room for.
    var isInView: Bool {
        guard let visible = enclosingScrollView?.documentVisibleRect else { return false }
        let seen = visible.intersection(frame)
        return seen.width > min(frame.width, visible.width) - 1 && seen.height > min(frame.height, visible.height) - 1
    }

    /// Scrolls it into view, with some of the one beside it.
    func reveal() {
        guard let scroll = enclosingScrollView, let row = scroll.documentView else { return }
        let visible = scroll.documentVisibleRect
        let part = bounds.insetBy(dx: -24, dy: -min(24, max(0, (visible.height - bounds.height) / 2)))
        guard isOverBar else {
            scrollToVisible(part)
            return
        }
        // AppKit takes its time to scroll there, and the row takes the focus of a cell that is out of sight.
        let offset = RowFocus.offset(showing: ViewRect(convert(part, to: row)), visible: ViewRect(visible), length: row.frame.width)
        scroll.scrollAtOnce(to: NSPoint(x: offset, y: visible.minY))
    }

    // MARK: - Drawing

    override var wantsUpdateLayer: Bool { false }

    /// Draws the picture in `frame` at `opacity`, with a line around it.
    func drawPicture(in frame: NSRect, radius: Double, opacity: Double = 1, line: (width: Double, brightness: Double)) {
        drawSheetPicture(picture, in: frame, radius: radius, opacity: opacity, line: line)
    }

    /// Draws the name, from the left edge of `room` or in the middle of it, and halfway down it.
    func drawName(in room: NSRect, _ alignment: NSTextAlignment) {
        drawText(
            tab.name.rawValue, tab.isShown ? nameFont : otherNameFont, tab.isShown ? .white : TitleRow.quietColor, in: room, alignment)
    }

    /// Draws a line along the inside of `frame` that says a name is typed there.
    func drawTypingRim(_ frame: NSRect, radius: Double) {
        NSColor.keyboardFocusIndicatorColor.setStroke()
        let rim = NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
        rim.lineWidth = 2
        rim.stroke()
    }

    /// Fills `frame` with what says that the sheet is where pictures being moved go now.
    func drawTarget(_ frame: NSRect, radius: Double) {
        let shape = NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
        NSColor.controlAccentColor.withAlphaComponent(0.3).setFill()
        shape.fill()
        NSColor.controlAccentColor.setStroke()
        shape.lineWidth = 2
        shape.stroke()
    }

    // MARK: - The keyboard

    /// Tab stops at the sheet shown, whatever their number.
    override var canBecomeKeyView: Bool { tab.isShown && super.canBecomeKeyView }

    override func becomeFirstResponder() -> Bool {
        let isTaken = super.becomeFirstResponder()
        let isClicked = NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp].contains($0.type) } ?? false
        if isTaken, !(isOverBar && isClicked) { reveal() }
        return isTaken
    }

    /// Space and Return press it; on the sheet shown, Return has its name typed.
    override func keyDown(with event: NSEvent) {
        guard event.isPlainKey else { return super.keyDown(with: event) }
        if let step = event.specialKey.flatMap({ arrows[$0] }) { return onMove(tab.id, step) }
        switch (event.specialKey, event.charactersIgnoringModifiers) {
        case (.carriageReturn, _), (.enter, _): if tab.isShown { onEdit(tab.id) } else { performClick(nil) }
        case (_, " "): performClick(nil)
        default: super.keyDown(with: event)
        }
    }
}

/// How wide `text` is in `font`.
func textWidth(of text: String, _ font: NSFont) -> Double {
    NSAttributedString(string: text, attributes: [.font: font]).size().width.rounded(.up)
}

/// Draws `text` in one line halfway down `room`, cut in the middle where that is too narrow for it.
@MainActor
func drawText(_ text: String, _ font: NSFont, _ color: NSColor, in room: NSRect, _ alignment: NSTextAlignment = .natural) {
    let paragraph = NSMutableParagraphStyle()
    // The number at a name's end stays when a long name is cut.
    paragraph.lineBreakMode = .byTruncatingMiddle
    paragraph.alignment = alignment
    let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    let height = line.size().height
    line.draw(
        with: NSRect(x: room.minX, y: room.midY - height / 2, width: room.width, height: height), options: .usesLineFragmentOrigin)
}

/// Draws the small arrow `symbol` in the middle of `frame`.
@MainActor
func drawArrow(_ symbol: String, _ color: NSColor, in frame: NSRect) {
    let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let arrow = PanelArt.symbol(symbol).withSymbolConfiguration(configuration) else {
        preconditionFailure("a chevron takes a size and a colour")
    }
    arrow.draw(in: NSRect(
        x: frame.midX - arrow.size.width / 2, y: frame.midY - arrow.size.height / 2, width: arrow.size.width,
        height: arrow.size.height))
}

/// Draws `picture`, that of a sheet, in `frame` at `opacity`, with a line around it; an empty one when there is none.
@MainActor
func drawSheetPicture(
    _ picture: CGImage?, in frame: NSRect, radius: Double, opacity: Double = 1, line: (width: Double, brightness: Double)
) {
    let shape = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    // Behind the panels it is darker than the images' own ground.
    NSColor(srgbRed: 0.086, green: 0.086, blue: 0.086, alpha: 1).setFill()
    frame.fill()
    if let picture {
        NSImage(cgImage: picture, size: frame.size)
            .draw(in: frame, from: .zero, operation: .sourceOver, fraction: opacity, respectFlipped: true, hints: nil)
    }
    NSGraphicsContext.restoreGraphicsState()
    let rim = NSBezierPath(
        roundedRect: frame.insetBy(dx: -line.width / 2, dy: -line.width / 2),
        xRadius: radius + line.width / 2, yRadius: radius + line.width / 2)
    rim.lineWidth = line.width
    NSColor.white.withAlphaComponent(line.brightness).setStroke()
    rim.stroke()
}

/// Draws `number`, that of the key that goes to a sheet, in a dark circle `side` wide in the middle of `frame`, the picture of the sheet.
@MainActor
func drawSheetNumber(_ number: Int, on frame: NSRect, side: Double) {
    // Over a white picture white has 9 times the light of it.
    NSColor.black.withAlphaComponent(0.72).setFill()
    NSBezierPath(ovalIn: NSRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)).fill()
    drawSheetNumber(number, at: NSPoint(x: frame.midX, y: frame.midY), fontSize: (side * 0.6).rounded())
}

/// Draws `number` with its middle at `point` of a flipped view.
@MainActor
func drawSheetNumber(_ number: Int, at point: NSPoint, fontSize: Double) {
    let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    let text = NSAttributedString(string: "\(number)", attributes: [.font: font, .foregroundColor: NSColor.white])
    text.draw(at: NSPoint(x: point.x - text.size().width / 2, y: point.y + font.capHeight / 2 - font.ascender))
}
