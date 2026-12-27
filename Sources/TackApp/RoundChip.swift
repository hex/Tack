import AppKit
import TackCore
import TackViewer

/// The chip that stands for a round, on the label band of its first picture: it says the round's label, or its place while
/// it has none. It shows while the pointer is on that band or on it, while it has the keyboard and while its round is
/// selected. Else it is there for Tab and for assistive technology alone, and takes no click.
@MainActor
final class RoundChip: HoverButton {
    private static let height = 24.0
    private static let padding = 10.0
    /// Between the first picture's label and the chip.
    private static let gap = 8.0
    /// A name that makes it wider than this is cut.
    private static let widest = 220.0
    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    /// Over a white image the name has twelve times the light of what is behind it.
    static let ground = NSColor(srgbRed: 0.15, green: 0.15, blue: 0.165, alpha: 0.94)

    var round: BoardSelection.RoundTag {
        didSet { if !round.reads(as: oldValue) { describe() } }
    }
    /// Whether the pointer is on the round's first label band, or on the chip.
    var isPointedAt = false {
        didSet { if isPointedAt != oldValue { showOrHide() } }
    }
    /// Whether its label is being typed in a field that takes its place.
    var isEdited = false {
        didSet { if isEdited != oldValue { showOrHide() } }
    }
    private var hasKeyboard = false {
        didSet { showOrHide() }
    }
    private let onFocus: (RoundID) -> Void
    /// Has the mouse from the button going down on it until it comes up.
    var onMouse: (NSEvent) -> Void = { _ in }
    /// Runs when it comes to show, for it to be put in its place.
    var onShow: (RoundChip) -> Void = { _ in }
    /// How much of the band the first picture's label takes, in pixels of the board.
    private var labelWidth = 0.0
    private var width = 0.0

    /// `onFocus` hears when the keyboard comes to it.
    init(_ round: BoardSelection.RoundTag, onFocus: @escaping (RoundID) -> Void) {
        self.round = round
        self.onFocus = onFocus
        super.init(frame: .zero)
        isBordered = false
        title = ""
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("what lies over a board makes its chips itself")
    }

    /// Whether it is to be seen, and takes a click.
    private(set) var isShown = false

    private func showOrHide() {
        let wasShown = isShown
        isShown = !isEdited && (isPointedAt || hasKeyboard || round.isSelected)
        // Not hidden: Tab and assistive technology would pass it by.
        alphaValue = isShown ? 1 : 0
        guard isShown != wasShown else { return }
        if isShown { onShow(self) } else { clearFill() }
    }

    private func describe() {
        labelWidth = round.labelOfFirst.map {
            LabelText($0, bandWidth: round.band.size.width, bandHeight: round.band.size.height, color: labelTextColor).width
        } ?? 0
        let nameWidth = NSAttributedString(string: round.name, attributes: [.font: Self.nameFont]).size().width.rounded(.up)
        width = min(nameWidth + 2 * Self.padding, Self.widest)
        toolTip = nameWidth + 2 * Self.padding > Self.widest ? round.name : nil
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityLabel(round.spokenName)
        cell?.setAccessibilityValue(
            "\(round.count) \(round.count == 1 ? "picture" : "pictures")" + (round.isSelected ? ", selected" : ""))
        cell?.setAccessibilitySelected(round.isSelected)
        needsDisplay = true
        showOrHide()
    }

    /// Its place on `band`, where the view shows the round's first label band at `scale` points to a pixel: after the label there, or
    /// as near to its end as fits.
    func place(on band: ViewRect, scale: Double) -> NSRect {
        let label = labelWidth > 0 ? labelWidth * scale + Self.gap : 0
        return NSRect(
            x: max(band.x, min(band.x + label, band.maxX - width)).rounded(), y: (band.y + band.height / 2 - Self.height / 2).rounded(),
            width: width, height: Self.height)
    }

    func put(at place: NSRect) {
        if place != frame { frame = place }
    }

    /// Of a chip that does not show, a click goes to what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? { isShown ? super.hitTest(point) : nil }

    // MARK: - The mouse

    override var tracksPointer: Bool { false }
    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: bounds.height / 2) }

    /// The board has it, as on a picture: a click selects the round, and a drag moves it.
    override func mouseDown(with event: NSEvent) {
        highlight(true)
        onMouse(event)
    }

    override func mouseDragged(with event: NSEvent) {
        onMouse(event)
    }

    override func mouseUp(with event: NSEvent) {
        setPointedAt(window?.view(at: event.locationInWindow) === self)
        highlight(false)
        onMouse(event)
    }

    // MARK: - Drawing

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        Self.ground.setFill()
        shape(inset: 0).fill()
        let line = round.isSelected ? 2.0 : 1
        (round.isSelected ? NSColor.controlAccentColor : .white.withAlphaComponent(0.25)).setStroke()
        let rim = shape(inset: line / 2)
        rim.lineWidth = line
        rim.stroke()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .center
        let name = NSAttributedString(
            string: round.name, attributes: [.font: Self.nameFont, .foregroundColor: NSColor.white, .paragraphStyle: paragraph])
        let height = name.size().height
        name.draw(
            with: NSRect(x: Self.padding, y: bounds.midY - height / 2, width: bounds.width - 2 * Self.padding, height: height),
            options: .usesLineFragmentOrigin)
    }

    private func shape(inset: Double) -> NSBezierPath {
        let frame = bounds.insetBy(dx: inset, dy: inset)
        return NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        shape(inset: 0).fill()
    }

    // MARK: - The keyboard

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        hasKeyboard = true
        onFocus(round.id)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        hasKeyboard = false
        return true
    }

    /// Its keys are the board's, which knows that it has the keyboard.
    override func keyDown(with event: NSEvent) {
        nextResponder?.keyDown(with: event)
    }
}
