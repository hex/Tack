import AppKit
import TackCore
import TackViewer

/// One sheet's cell: a picture of the sheet, and the name below the middle of it. The sheet shown has a white line around
/// its picture, and one that changed a dot on the picture's top right corner. A name too long for it is cut, and its help
/// then says the whole of it.
@MainActor
final class SheetCell: SheetButton {
    /// How large the cells of one place are, and by how many cells each arrow key moves the focus there.
    @MainActor
    struct Form {
        let pictureSize: CGSize
        let pictureRadius: Double
        let nameGap: Double
        let fontSize: Double
        let arrows: [NSEvent.SpecialKey: Int]

        /// From the top down, on the window's left.
        static let left = Form(
            pictureSize: CGSize(width: 100, height: 58), pictureRadius: 8, nameGap: 6, fontSize: 11.5,
            arrows: [.upArrow: -1, .leftArrow: -1, .downArrow: 1, .rightArrow: 1])
        /// Side by side, over the bar at the window's bottom edge.
        static let bottom = Form(
            pictureSize: CGSize(width: 138, height: 80), pictureRadius: 9, nameGap: 8, fontSize: 12,
            arrows: [.leftArrow: -1, .rightArrow: 1])

        /// From the top of the picture to the bottom of the name.
        var height: Double { pictureSize.height + nameGap + nameHeight }
    }

    /// How much further the cell goes than its picture and its name, at each side: the line around the picture and the dot
    /// lie there, and so does the focus ring but for a point.
    static let margin = 5.0
    private static let nameHeight = 14.0
    private static let dotSide = 10.0
    /// How far the dot goes beyond the picture's sides, and the dark ring around it beyond the dot.
    private static let dotReach = 3.0
    private static let dotRing = 2.0
    private static let dotRingColor = NSColor(srgbRed: 0.165, green: 0.165, blue: 0.18, alpha: 1)

    private let form: Form
    private var pictureFrame: NSRect { NSRect(origin: NSPoint(x: Self.margin, y: Self.margin), size: form.pictureSize) }
    override var fillShape: ButtonShape { ButtonShape(frame: pictureFrame, radius: form.pictureRadius) }
    private var nameFrame: NSRect {
        NSRect(x: Self.margin, y: pictureFrame.maxY + form.nameGap, width: form.pictureSize.width, height: Self.nameHeight)
    }

    init(_ tab: SheetTab, form: Form, onMove: @escaping (SheetID, Int) -> Void, onEdit: @escaping (SheetID) -> Void) {
        self.form = form
        super.init(
            tab, fontSize: form.fontSize, widestName: form.pictureSize.width, arrows: form.arrows, onMove: onMove, onEdit: onEdit)
        // A field goes 2 points beyond the edges its constraints are for, which makes it as wide as the picture.
        NSLayoutConstraint.activate([
            fieldSpace.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin + 2),
            fieldSpace.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin - 2),
            fieldSpace.topAnchor.constraint(equalTo: topAnchor, constant: nameFrame.minY),
            fieldSpace.heightAnchor.constraint(equalToConstant: Self.nameHeight),
        ])
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: nameFrame.maxX + Self.margin, height: nameFrame.maxY + Self.margin)
    }

    override func draw(_ dirtyRect: NSRect) {
        let brightness = tab.isShown ? 1 : 0.18
        drawPicture(in: pictureFrame, radius: form.pictureRadius, line: (tab.isShown ? 2 : 1, brightness))
        if let number = tab.number { drawSheetNumber(number, on: pictureFrame, side: 28) }
        if tab.hasChanges { drawDot() }
        if typed == nil {
            drawName(in: nameFrame, .center)
        } else {
            drawTypingRim(nameFrame.insetBy(dx: -4, dy: -3), radius: 6)
        }
        if isTarget { drawTarget(bounds, radius: form.pictureRadius + Self.margin) }
    }

    private func drawDot() {
        let dot = NSRect(
            x: pictureFrame.maxX + Self.dotReach - Self.dotSide, y: pictureFrame.minY - Self.dotReach, width: Self.dotSide,
            height: Self.dotSide)
        Self.dotRingColor.setFill()
        NSBezierPath(ovalIn: dot.insetBy(dx: -Self.dotRing, dy: -Self.dotRing)).fill()
        NSColor.systemBlue.setFill()
        NSBezierPath(ovalIn: dot).fill()
    }

    /// Around the line of the sheet shown.
    private var outline: NSBezierPath {
        let radius = form.pictureRadius + 2
        return NSBezierPath(roundedRect: bounds.insetBy(dx: Self.margin - 2, dy: Self.margin - 2), xRadius: radius, yRadius: radius)
    }

    override var focusRingMaskBounds: NSRect { outline.bounds }

    override func drawFocusRingMask() {
        outline.fill()
    }
}

/// The plus after the cells: a dashed box with the symbol in its middle.
@MainActor
final class NewSheetCell: ActionButton {
    var cornerRadius = 8.0
    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: cornerRadius) }

    /// It draws to its edges, where a push button has room for a shadow.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let rim = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius - 0.5, yRadius: cornerRadius - 0.5)
        rim.setLineDash([3, 3], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.29).setStroke()
        rim.stroke()
        super.draw(dirtyRect)
    }

    private var outline: NSBezierPath {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        outline.fill()
    }
}
