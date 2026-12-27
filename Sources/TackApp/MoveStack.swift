import AppKit

/// What goes with the pointer while the mouse moves pictures or a round: a few see-through cards, one on the other, with the
/// number of pictures, and below them which sheet they go to when they are let go over one. It takes no mouse, so what is
/// under the pointer is what lies below it.
@MainActor
final class MoveStack: NSView {
    private static let card = NSSize(width: 64, height: 44)
    /// How far each card lies beside the one on it.
    private static let step = 5.0
    private static let mostCards = 3
    /// Between the pointer and the cards.
    private static let gap = 12.0
    private static let badgeHeight = 20.0
    private static let captionHeight = 22.0
    /// Between the cards and the caption.
    private static let captionGap = 4.0
    private static let widestCaption = 220.0
    private static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)

    private let count: Int
    private var caption: String? {
        didSet {
            guard caption != oldValue else { return }
            fit()
            needsDisplay = true
        }
    }

    /// Of `count` pictures.
    init(of count: Int) {
        self.count = count
        super.init(frame: .zero)
        wantsLayer = true
        fit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("what moves with the mouse makes its stack itself")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Lies beside `point` of the view it is in, with `caption` below the cards when there is one.
    func show(caption: String?, at point: NSPoint) {
        self.caption = caption
        // The view it is in counts from its bottom edge up. The stack stays whole beside the right and the bottom edge.
        guard let room = superview?.bounds else { return }
        setFrameOrigin(NSPoint(
            x: max(0, min(point.x + Self.gap, room.maxX - frame.width)).rounded(),
            y: max(0, min(point.y - Self.gap - frame.height, room.maxY - frame.height)).rounded()))
    }

    private func fit() {
        setFrameSize(NSSize(
            width: max(cardsSize.width + Self.badgeHeight / 2, caption.map(width) ?? 0),
            height: cardsSize.height + Self.badgeHeight / 2 + (caption == nil ? 0 : Self.captionGap + Self.captionHeight)))
    }

    private var cardsSize: NSSize {
        let beside = Double(min(count, Self.mostCards) - 1) * Self.step
        return NSSize(width: Self.card.width + beside, height: Self.card.height + beside)
    }

    private func width(of caption: String) -> Double {
        min(NSAttributedString(string: caption, attributes: [.font: Self.font]).size().width.rounded(.up) + 20, Self.widestCaption)
    }

    override func draw(_ dirtyRect: NSRect) {
        let top = Self.badgeHeight / 2
        for index in (0..<min(count, Self.mostCards)).reversed() {
            let place = NSPoint(x: Double(index) * Self.step, y: top + Double(index) * Self.step)
            let card = NSBezierPath(roundedRect: NSRect(origin: place, size: Self.card).insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            NSColor(srgbRed: 0.34, green: 0.36, blue: 0.4, alpha: 0.72).setFill()
            card.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke()
            card.stroke()
        }
        let number = "\(count)"
        let badgeWidth = max(Self.badgeHeight, NSAttributedString(string: number, attributes: [.font: Self.font]).size().width + 12)
        draw(number, in: NSRect(
            x: min(cardsSize.width - badgeWidth / 2, bounds.width - badgeWidth), y: 0, width: badgeWidth, height: Self.badgeHeight))
        if let caption {
            draw(caption, in: NSRect(
                x: 0, y: bounds.height - Self.captionHeight, width: width(of: caption), height: Self.captionHeight))
        }
    }

    /// Draws `words` in a capsule of the accent colour that fills `frame`.
    private func draw(_ words: String, in frame: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2).fill()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        let text = NSAttributedString(
            string: words, attributes: [.font: Self.font, .foregroundColor: NSColor.white, .paragraphStyle: paragraph])
        let height = text.size().height
        text.draw(
            with: NSRect(x: frame.minX + 4, y: frame.midY - height / 2, width: frame.width - 8, height: height),
            options: .usesLineFragmentOrigin)
    }
}
