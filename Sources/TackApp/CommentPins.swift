import AppKit
import TackCore
import TackViewer

/// The pins of the comments on the sheet shown, each a numbered bubble with its tip on its pixel. Of those that lie over each
/// other the highest number is in front, or the one chosen, and takes the press.
@MainActor
final class CommentPins: FloatingView {
    override var isFlipped: Bool { true }

    private let pins: SheetPins
    private var bubbles: [Int64: PinBubble] = [:]
    /// Those that show, and room for those of the next frame.
    private var shown: [PinBadge] = []
    private var entering: [PinBadge] = []
    /// The number of the comment chosen on the card.
    var chosen: Int64? {
        didSet {
            guard chosen != oldValue else { return }
            if let oldValue { bubbles[oldValue]?.layer?.zPosition = 0 }
            if let chosen { bubbles[chosen]?.layer?.zPosition = 1 }
        }
    }
    /// The number of the comment being typed, whose pin shows where that is typed to be. It is away here from the next frame on.
    var typed: Int64?
    /// The pin filled under the pointer.
    private var pointedAt: PinBubble?

    init(_ groups: [PanelID: CommentList.Badges], layout: BoardLayout, frame: NSRect, press: @escaping (Int64) -> Void) {
        pins = SheetPins(groups, layout: layout)
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        for badge in pins.badges {
            let bubble = PinBubble(badge.number, isDone: badge.isDone) { press(badge.number) }
            bubbles[badge.number] = bubble
            addSubview(bubble)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the board makes the pins of its comments")
    }

    func follow(_ drawn: DrawnBoard) {
        entering.removeAll(keepingCapacity: true)
        pins.put(on: drawn, into: &entering)
        if let typed { entering.removeAll { $0.number == typed } }
        for pin in shown { bubbles[pin.number]?.isInView = false }
        for pin in entering { bubbles[pin.number]?.put(pin, scale: drawn.viewport.backingScale) }
        for pin in shown {
            if let bubble = bubbles[pin.number], !bubble.isInView { bubble.isHidden = true }
        }
        swap(&shown, &entering)
        if pointedAt != nil { pointAt(window?.mouseLocationOutsideOfEventStream) }
    }

    /// Fills the pin a click at `point` of the window lands on, and no other: pins lie over each other, and other things over
    /// them. While a comment is typed a click opens none.
    func pointAt(_ point: NSPoint?) {
        let next = typed == nil ? point.flatMap { window?.view(at: $0) as? PinBubble } : nil
        guard next !== pointedAt else { return }
        pointedAt?.setPointedAt(false)
        next?.setPointedAt(true)
        pointedAt = next
    }

    /// The ink of a bubble alone takes the press: its corners and the gaps between bubbles belong to what is below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHiddenOrHasHiddenAncestor, let superview else { return nil }
        let local = convert(point, from: superview)
        return PinBadge.hit(ViewPoint(x: local.x, y: local.y), in: shown, chosen: chosen).flatMap { bubbles[$0] }
    }
}

/// One pin, white around its edge so that it can be seen on any picture.
@MainActor
final class PinBubble: ActionButton {
    private static let rim = 1.5
    /// The corner on the pixel is all but square.
    private static let tipRadius = 1.5

    private let digits: CommentDigits
    private let color: NSColor
    private var leans = (left: false, down: false)
    var isInView = false

    init(_ number: Int64, isDone: Bool, onPress: @escaping () -> Void) {
        digits = CommentDigits(number, isDone: isDone)
        color = commentColor(isDone: isDone)
        super.init(title: "", onPress: onPress)
        isHidden = true
        isBordered = false
        wantsLayer = true
        let shade = NSShadow()
        shade.shadowColor = .black.withAlphaComponent(0.45)
        shade.shadowBlurRadius = 3
        shadow = shade
        cell?.setAccessibilityLabel(digits.label)
    }

    /// Has it where `pin` is in the view, on whole pixels of a screen of `scale`, and in sight.
    func put(_ pin: PinBadge, scale: Double) {
        isInView = true
        func aligned(_ value: Double) -> Double { (value * scale).rounded() / scale }
        let next = NSRect(x: aligned(pin.frame.x), y: aligned(pin.frame.y), width: pin.frame.width, height: pin.frame.height)
        if frame.size != next.size {
            frame = next
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: next.height / 2, cornerHeight: next.height / 2, transform: nil)
        } else if frame.origin != next.origin {
            setFrameOrigin(next.origin)
        }
        if leans != (pin.leansLeft, pin.leansDown) {
            leans = (pin.leansLeft, pin.leansDown)
            needsDisplay = true
        }
        if isHidden { isHidden = false }
    }

    /// The outline `inset` points inside its edge, with its tip where it leans from. A button counts from its top left corner.
    private func outline(inset: Double = 0) -> NSBezierPath {
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let path = CGMutablePath()
        let corners = [
            (NSPoint(x: rect.minX, y: rect.minY), isTip: !leans.left && leans.down),
            (NSPoint(x: rect.maxX, y: rect.minY), isTip: leans.left && leans.down),
            (NSPoint(x: rect.maxX, y: rect.maxY), isTip: leans.left && !leans.down),
            (NSPoint(x: rect.minX, y: rect.maxY), isTip: !leans.left && !leans.down),
        ]
        path.move(to: NSPoint(x: rect.midX, y: rect.minY))
        for index in [1, 2, 3, 0] {
            let (corner, isTip) = corners[index]
            path.addArc(tangent1End: corner, tangent2End: corners[(index + 1) % 4].0, radius: isTip ? Self.tipRadius : rect.height / 2)
        }
        path.closeSubpath()
        return NSBezierPath(cgPath: path)
    }

    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: bounds.height / 2) }
    override var tracksPointer: Bool { false }
    override var wantsUpdateLayer: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        outline().fill()
        color.setFill()
        outline(inset: Self.rim).fill()
        let words = digits.words
        let size = words.size()
        words.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { outline().fill() }
}
