import AppKit
import TackViewer

/// The button at the left end of the bar at a window's bottom edge that says which sheet the window shows: a small picture
/// of it, its name, its place among the board's sheets, and a dot while another one has changes. The arrow on it points
/// where the row of all the sheets opens, and down while that is open. A long name is cut before its place is, and the
/// button's help then says the whole of it. The dot lies in room of its own, so nothing moves as it comes and goes.
@MainActor
final class ShownSheetButton: HoverButton {
    static let height = 44.0
    /// Between the button's edges and what is drawn of it.
    private static let inset = 6.0
    private static let padding = 8.0
    private static let gap = 8.0
    private static let pictureSize = NSSize(width: 34, height: 20)
    private static let arrowWidth = 10.0
    private static let dotSide = 6.0
    /// The colour of the sheet's place. Over a white image, and under the pointer, it has 4.6 times the light of what is
    /// behind it.
    private static let placeColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9)
    private static let nameFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let placeFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)

    /// The sheet shown; nil until the board is read.
    var summary: SheetSummary? {
        didSet { if summary != oldValue { describe() } }
    }
    /// The picture of the sheet shown; an empty one shows until there is one.
    var picture: CGImage? {
        didSet { if picture !== oldValue { needsDisplay = true } }
    }
    /// Whether the row of the sheets is open.
    var isOpen = false {
        didSet { if isOpen != oldValue { describe() } }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the sheets at the bottom edge make their button themselves")
    }

    private var place: String { summary.map { "\($0.position) of \($0.count)" } ?? "" }

    private func describe() {
        let name = summary?.name.rawValue ?? ""
        toolTip = textWidth(of: name, Self.nameFont) > nameRoom ? name : nil
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityLabel(
            "\(name), \(place)" + (summary?.othersHaveChanges == true ? ", another sheet has changes" : ""))
        cell?.setAccessibilityExpanded(isOpen)
        needsDisplay = true
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        describe()
    }

    // MARK: - Drawing

    private var outline: NSRect { bounds.insetBy(dx: Self.inset, dy: Self.inset) }
    override var fillShape: ButtonShape { ButtonShape(frame: outline, radius: outline.height / 2) }
    private var pictureFrame: NSRect {
        NSRect(
            origin: NSPoint(x: outline.minX + Self.padding, y: bounds.midY - Self.pictureSize.height / 2), size: Self.pictureSize)
    }
    private var dotFrame: NSRect {
        NSRect(
            x: outline.maxX - Self.padding - Self.dotSide, y: bounds.midY - Self.dotSide / 2, width: Self.dotSide,
            height: Self.dotSide)
    }
    private var arrowFrame: NSRect {
        NSRect(x: dotFrame.minX - Self.gap - Self.arrowWidth, y: bounds.minY, width: Self.arrowWidth, height: bounds.height)
    }
    /// Where the name and the place lie.
    private var words: NSRect {
        let start = pictureFrame.maxX + Self.gap
        return NSRect(x: start, y: bounds.minY, width: max(0, arrowFrame.minX - Self.gap - start), height: bounds.height)
    }
    private var nameRoom: Double { max(0, words.width - Self.gap - textWidth(of: place, Self.placeFont)) }

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let summary else { return }
        NSColor.white.withAlphaComponent(0.08).setFill()
        shape.fill()
        drawSheetPicture(picture, in: pictureFrame, radius: 4, line: (1, 0.4))
        let nameWidth = min(textWidth(of: summary.name.rawValue, Self.nameFont), nameRoom)
        let placeStart = words.minX + nameWidth + Self.gap
        drawText(
            summary.name.rawValue, Self.nameFont, .white,
            in: NSRect(x: words.minX, y: words.minY, width: nameWidth, height: words.height))
        drawText(
            place, Self.placeFont, Self.placeColor, in: NSRect(x: placeStart, y: words.minY, width: words.width, height: words.height))
        drawArrow(isOpen ? "chevron.down" : "chevron.up", Self.placeColor, in: arrowFrame)
        if summary.othersHaveChanges {
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: dotFrame).fill()
        }
    }

    private var shape: NSBezierPath {
        NSBezierPath(roundedRect: outline, xRadius: outline.height / 2, yRadius: outline.height / 2)
    }

    override var focusRingMaskBounds: NSRect { outline }

    override func drawFocusRingMask() {
        shape.fill()
    }

    // MARK: - The keyboard

    /// Space and Return press it.
    override func keyDown(with event: NSEvent) {
        switch BoardKey(event) {
        case .return, .space: performClick(nil)
        default: super.keyDown(with: event)
        }
    }
}
