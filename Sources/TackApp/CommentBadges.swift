import AppKit
import TackCore
import TackViewer

/// How a comment's number is written on its badge.
func commentNumber(_ words: String, struck: Bool = false) -> NSAttributedString {
    var attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.white,
    ]
    if struck {
        attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        attributes[.strikethroughColor] = NSColor.white
    }
    return NSAttributedString(string: words, attributes: attributes)
}

/// A number on a band or a pin. Only a Done comment has a second way to draw it.
@MainActor
struct CommentDigits {
    private let plain: NSAttributedString
    private let struck: NSAttributedString?
    let label: String

    init(_ number: Int64, isDone: Bool) {
        plain = commentNumber(String(number))
        struck = isDone ? commentNumber(String(number), struck: true) : nil
        label = "Comment #\(number)" + (isDone ? ", Done" : "")
    }

    var words: NSAttributedString {
        if let struck, NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor { return struck }
        return plain
    }
}

/// What is behind a comment's number: blue until it is Done.
func commentColor(isDone: Bool) -> NSColor {
    isDone ? NSColor(srgbRed: 107 / 255, green: 107 / 255, blue: 112 / 255, alpha: 1) : .systemBlue
}

/// The numbers of the comments on the sheet shown: those on a whole picture at the right of its label band, and the pins. A row
/// has one band height and its pictures run left to right. Pictures that were placed are in no row.
@MainActor
final class CommentBadges: FloatingView {
    override var isFlipped: Bool { true }

    private struct Row {
        let top: Double
        let bottom: Double
        var strips: [Strip] = []
    }

    /// By picture, and where `layout` has their bands.
    private var strips: [PanelID: Strip] = [:]
    /// The same in reading order.
    private var inOrder: [Strip] = []
    private var layout: BoardLayout
    private var rows: [Row] = []
    private var placed: [Strip] = []
    private var firsts: [RoundID: Strip] = [:]
    private var visible: [Strip] = []
    private var entering: [Strip] = []
    let pins: CommentPins

    /// Index only the pictures with comments. The layout is the canvas's own.
    init(_ groups: [PanelID: CommentList.Badges], layout: BoardLayout, frame: NSRect, press: @escaping (Int64) -> Void) {
        self.layout = layout
        pins = CommentPins(groups, layout: layout, frame: NSRect(origin: .zero, size: frame.size), press: press)
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        visible.reserveCapacity(groups.count)
        entering.reserveCapacity(groups.count)
        for placement in layout.placements {
            guard let group = groups[placement.panel.id]?.ofWhole, !group.items.isEmpty else { continue }
            let strip = Strip(group, at: placement, in: self, press: press)
            strips[placement.panel.id] = strip
            inOrder.append(strip)
        }
        sort()
        // Over the numbers beside the labels, which a pin near the top of a picture reaches.
        addSubview(pins)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayChanged(_:)), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    isolated deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func displayChanged(_ notification: Notification) {
        for case let button as CommentNumber in subviews { button.needsDisplay = true }
        for bubble in pins.subviews { bubble.needsDisplay = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the board makes its comment badges")
    }

    /// Has each strip in its row of `layout`, or among those placed.
    private func sort() {
        rows.removeAll(keepingCapacity: true)
        placed.removeAll(keepingCapacity: true)
        firsts.removeAll(keepingCapacity: true)
        let placements = layout.placements
        for strip in inOrder {
            guard let placement = placements[picture: strip.picture] else { continue }
            strip.lie(at: placement)
            if placement.row == 0 && placement.column == 0 { firsts[placement.roundID] = strip }
            guard placement.panel.position == nil else {
                placed.append(strip)
                continue
            }
            let band = placement.labelFrame
            if rows.last?.top != band.minY { rows.append(Row(top: band.minY, bottom: band.maxY)) }
            rows[rows.count - 1].strips.append(strip)
        }
    }

    /// Find the first row and then the first label that can be in view. Keep both lists' storage between frames.
    func follow(_ drawn: DrawnBoard) {
        if !drawn.layout.sharesGeometry(with: layout), drawn.layout.hasPictureEdits || layout.hasPictureEdits {
            let placements = drawn.layout.placements
            // Another sheet has them in another order, or not at all, until its own numbers come.
            if !placements.arePictures(of: layout.placements) {
                inOrder.sort { placements.number(of: $0.picture) ?? .max < placements.number(of: $1.picture) ?? .max }
            }
            layout = drawn.layout
            sort()
        }
        let area = drawn.projection.visibleRect(in: drawn.viewport)
        for strip in visible { strip.inView = false }
        var y = 0, end = rows.count
        while y < end {
            let middle = (y + end) / 2
            if rows[middle].bottom <= area.minY { y = middle + 1 } else { end = middle }
        }
        while y < rows.count, rows[y].top < area.maxY {
            let strips = rows[y].strips
            var x = 0, right = strips.count
            while x < right {
                let middle = (x + right) / 2
                if strips[middle].band.maxX <= area.minX { x = middle + 1 } else { right = middle }
            }
            while x < strips.count, strips[x].band.minX < area.maxX {
                enter(strips[x], on: drawn)
                x += 1
            }
            y += 1
        }
        for strip in placed where strip.band.maxX > area.minX && strip.band.minX < area.maxX && strip.band.maxY > area.minY
            && strip.band.minY < area.maxY { enter(strip, on: drawn) }
        for strip in visible where !strip.inView { strip.hide() }
        swap(&visible, &entering)
        entering.removeAll(keepingCapacity: true)
        pins.follow(drawn)
    }

    /// Has the numbers of `strip` on its band, unless another picture lies over them there.
    private func enter(_ strip: Strip, on drawn: DrawnBoard) {
        strip.put(in: drawn.viewRect(of: strip.band))
        let middle = ViewPoint(x: strip.frame.midX, y: strip.frame.midY)
        guard !drawn.layout.hasPictureEdits || drawn.place(at: middle) == .band(strip.picture) else { return strip.hide() }
        strip.inView = true
        entering.append(strip)
    }

    /// Where the numbers on the label band of `picture` lie; nil when none show there.
    func numbers(of picture: PanelID) -> NSRect? {
        guard let strip = strips[picture], strip.inView, !strip.frame.isEmpty else { return nil }
        return strip.frame
    }

    /// The chip shares the first label band with these numbers.
    func occupied(in round: RoundID) -> NSRect? {
        guard let strip = firsts[round], strip.inView, !strip.frame.isEmpty else { return nil }
        return strip.frame
    }

    /// The fade over a label and the gaps between numbers belong to the canvas.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHiddenOrHasHiddenAncestor, let superview else { return nil }
        let local = convert(point, from: superview)
        if let pin = pins.hitTest(local) { return pin }
        for strip in visible where strip.frame.contains(local) {
            if let button = strip.button(at: local) { return button }
        }
        return nil
    }
}

/// One picture's buttons. The first number left out takes the press on the count in its place.
@MainActor
private final class Strip {
    private static let gap = 4.0
    let picture: PanelID
    private(set) var band: SceneRect
    let group: CommentList.Badges
    private let buttons: [CommentNumber]
    private let pitch: Double
    private let fade: CAGradientLayer?
    private let label: String?
    /// How much of the band the label takes.
    private var labelFraction = 0.0
    private var showing = 0
    var inView = false
    private(set) var frame = NSRect.zero

    init(_ group: CommentList.Badges, at placement: BoardLayout.Placement, in view: NSView, press: @escaping (Int64) -> Void) {
        self.group = group
        picture = placement.panel.id
        band = placement.labelFrame
        let digits = max(String(group.items.last?.number ?? 0).count, group.items.count > 1 ? String(group.items.count).count + 1 : 0)
        let width = max(22, Double(digits) * 8 + 6)
        pitch = width + Self.gap
        buttons = group.items.enumerated().map { index, badge in
            let button = CommentNumber(badge, remaining: group.items.count - index, width: width, press: press)
            view.addSubview(button)
            return button
        }
        label = placement.panel.label
        if label != nil {
            let fade = CAGradientLayer()
            fade.isHidden = true
            fade.colors = [canvasColor.copy(alpha: 0)!, canvasColor]
            fade.startPoint = .zero
            fade.zPosition = -1
            view.layer?.addSublayer(fade)
            self.fade = fade
        } else {
            fade = nil
        }
        measureLabel()
    }

    /// Has the numbers on the band of `placement`, the same picture.
    func lie(at placement: BoardLayout.Placement) {
        let size = band.size
        band = placement.labelFrame
        if band.size != size { measureLabel() }
    }

    private func measureLabel() {
        guard let label else { return }
        labelFraction = LabelText(label, bandWidth: band.size.width, bandHeight: band.size.height, color: labelTextColor).width / band.size.width
    }

    func hide() {
        if showing > 0 { buttons[showing - 1].showsCount = false }
        for index in 0..<showing { buttons[index].isHidden = true }
        showing = 0
        frame = .zero
        fade?.isHidden = true
    }

    func put(in band: ViewRect) {
        let count = min(buttons.count, Int((band.width + Self.gap) / pitch))
        guard count > 0 else {
            if showing > 0 { hide() }
            return
        }
        let width = Double(count) * pitch - Self.gap
        let x = (band.maxX - width).rounded()
        let y = min(band.y + (band.height - 22) / 2, band.maxY - 22).rounded()
        frame = NSRect(x: x, y: y, width: width, height: 22)
        if count != showing {
            if showing > 0 { buttons[showing - 1].showsCount = false }
            if showing > count {
                for index in count..<showing { buttons[index].isHidden = true }
            } else {
                for index in showing..<count { buttons[index].isHidden = false }
            }
            buttons[count - 1].showsCount = group.overflow(in: count) > 0
            showing = count
        }
        for index in 0..<count {
            let button = buttons[index]
            let origin = NSPoint(x: x + Double(index) * pitch, y: y)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
        if let fade {
            let left = max(band.x, x - 8)
            guard band.x + labelFraction * band.width > left else {
                if !fade.isHidden { fade.isHidden = true }
                return
            }
            let rect = NSRect(x: left, y: band.y, width: band.maxX - left, height: band.height)
            if fade.frame != rect {
                fade.frame = rect
                fade.endPoint = CGPoint(x: max(0.001, (x - left) / rect.width), y: 0)
            }
            if fade.isHidden { fade.isHidden = false }
        }
    }

    func button(at point: NSPoint) -> NSView? {
        let index = Int((point.x - frame.minX) / pitch)
        return index < showing ? buttons[index].hitTest(point) : nil
    }
}

/// A comment on the whole picture has square shoulders.
@MainActor
private final class CommentNumber: ActionButton {
    private let number: CommentDigits
    private let count: NSAttributedString
    private let numberOrigin: NSPoint
    private let countOrigin: NSPoint
    private let shape: NSBezierPath
    private let color: NSColor
    private let radius = 6.0
    var showsCount = false {
        didSet {
            if showsCount != oldValue { needsDisplay = true }
        }
    }

    init(_ badge: CommentList.Badge, remaining: Int, width: Double, press: @escaping (Int64) -> Void) {
        func centered(_ words: NSAttributedString) -> NSPoint {
            let size = words.size()
            return NSPoint(x: (width - size.width) / 2, y: (22 - size.height) / 2)
        }
        number = CommentDigits(badge.number, isDone: badge.isDone)
        count = commentNumber("+\(remaining)")
        numberOrigin = centered(number.words)
        countOrigin = centered(count)
        let rect = NSRect(x: 0, y: 0, width: width, height: 22)
        shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color = commentColor(isDone: badge.isDone)
        super.init(title: "") { press(badge.number) }
        frame = rect
        isHidden = true
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = radius
        cell?.setAccessibilityLabel(number.label)
    }

    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: radius) }
    override var wantsUpdateLayer: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        shape.fill()
        if showsCount { count.draw(at: countOrigin) }
        else { number.words.draw(at: numberOrigin) }
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, shape.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
}
