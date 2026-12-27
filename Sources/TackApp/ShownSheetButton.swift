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
        toolTip = width(of: name, Self.nameFont) > nameRoom ? name : nil
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityLabel(
            "\(name), \(place)" + (summary?.othersHaveChanges == true ? ", another sheet has changes" : ""))
        cell?.setAccessibilityExpanded(isOpen)
        needsDisplay = true
    }

    private func width(of text: String, _ font: NSFont) -> Double {
        NSAttributedString(string: text, attributes: [.font: font]).size().width.rounded(.up)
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
    private var nameRoom: Double { max(0, words.width - Self.gap - width(of: place, Self.placeFont)) }

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let summary else { return }
        NSColor.white.withAlphaComponent(0.08).setFill()
        shape.fill()
        drawSheetPicture(picture, in: pictureFrame, radius: 4, line: (1, 0.4))
        let nameWidth = min(width(of: summary.name.rawValue, Self.nameFont), nameRoom)
        drawText(summary.name.rawValue, Self.nameFont, .white, from: words.minX, width: nameWidth)
        drawText(place, Self.placeFont, Self.placeColor, from: words.minX + nameWidth + Self.gap, width: words.width)
        drawArrow()
        if summary.othersHaveChanges {
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: dotFrame).fill()
        }
    }

    private func drawText(_ text: String, _ font: NSFont, _ color: NSColor, from x: Double, width: Double) {
        let paragraph = NSMutableParagraphStyle()
        // The number at a name's end stays when a long name is cut.
        paragraph.lineBreakMode = .byTruncatingMiddle
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        let height = line.size().height
        line.draw(with: NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height), options: .usesLineFragmentOrigin)
    }

    private func drawArrow() {
        let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Self.placeColor]))
        guard let arrow = PanelArt.symbol(isOpen ? "chevron.down" : "chevron.up").withSymbolConfiguration(configuration) else {
            preconditionFailure("a chevron takes a size and a colour")
        }
        arrow.draw(in: NSRect(
            x: arrowFrame.midX - arrow.size.width / 2, y: arrowFrame.midY - arrow.size.height / 2, width: arrow.size.width,
            height: arrow.size.height))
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
        guard event.isPlainKey else { return super.keyDown(with: event) }
        switch (event.specialKey, event.charactersIgnoringModifiers) {
        case (.carriageReturn, _), (.enter, _), (_, " "): performClick(nil)
        default: super.keyDown(with: event)
        }
    }
}
