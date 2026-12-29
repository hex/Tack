import AppKit
import TackCore
import TackViewer

/// One sheet's tab: a small picture of the sheet, when it shows one, and the name. A name too long for it is cut, and its
/// help then says the whole of it. The dot of a sheet that changed lies in the room every tab has after its name, and every
/// name has the room of the bolder one of the tab shown, so nothing moves as either comes and goes.
@MainActor
final class SheetTabButton: SheetButton {
    /// The least room a name gets while it is typed.
    private static let narrowestTyped = 24.0
    /// The room at the side of the name, where no picture is.
    private static let padding = 16.0
    /// Between the picture and the tab's edges, and between it and the name.
    private static let pictureInset = 5.0
    private static let pictureGap = 9.0
    private static let dotSide = 6.0
    /// The gap between the name and the dot.
    private static let dotGap = 6.0

    /// Whether it has room for a picture before the name.
    var showsPicture = false {
        didSet {
            guard showsPicture != oldValue else { return }
            nameStart.constant = leading
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    private lazy var nameStart = fieldSpace.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading)
    private var leading: Double {
        showsPicture ? Self.pictureInset + SheetPreview.size.width + Self.pictureGap : Self.padding
    }
    /// How high a tab is, and how round, with a picture before its name or with the name alone.
    struct Form {
        let height: Double
        let cornerRadius: Double

        @MainActor
        init(withPicture: Bool) {
            height = withPicture ? SheetPreview.size.height + 2 * pictureInset : 26
            cornerRadius = withPicture ? 9 : 7
        }
    }

    private var form: Form { Form(withPicture: showsPicture) }
    private var cornerRadius: Double { form.cornerRadius }
    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: cornerRadius) }

    init(_ tab: SheetTab, onMove: @escaping (SheetID, Int) -> Void, onEdit: @escaping (SheetID) -> Void) {
        super.init(tab, fontSize: 13, widestName: 168, arrows: [.leftArrow: -1, .rightArrow: 1], onMove: onMove, onEdit: onEdit)
        // What is typed starts where the name did. Some of the room after it is for the insertion point.
        NSLayoutConstraint.activate([
            nameStart,
            fieldSpace.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 6 - Self.padding),
            fieldSpace.topAnchor.constraint(equalTo: topAnchor),
            fieldSpace.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override var intrinsicContentSize: NSSize {
        let name = typed.map { max(width(of: $0), Self.narrowestTyped) } ?? width(of: tab.name.rawValue)
        return NSSize(width: leading + min(name, widestName) + Self.padding, height: form.height)
    }

    private var pictureFrame: NSRect {
        NSRect(origin: NSPoint(x: Self.pictureInset, y: Self.pictureInset), size: SheetPreview.size)
    }

    override func draw(_ dirtyRect: NSRect) {
        if tab.isShown {
            NSColor.white.withAlphaComponent(0.15).setFill()
            outline.fill()
        }
        if showsPicture {
            drawPicture(
                in: pictureFrame, radius: 5, opacity: tab.isShown ? 1 : 0.85, line: tab.isShown ? (1.5, 0.82) : (1, 0.18))
        }
        if let number = tab.number {
            if showsPicture {
                drawSheetNumber(number, on: pictureFrame, side: 20)
            } else {
                // In the room before the name, which stays where it is.
                drawSheetNumber(number, at: NSPoint(x: Self.padding / 2, y: bounds.midY), fontSize: 11)
            }
        }
        if tab.hasChanges {
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: NSRect(
                x: bounds.maxX - Self.padding + Self.dotGap, y: bounds.midY - Self.dotSide / 2,
                width: Self.dotSide, height: Self.dotSide)).fill()
        }
        if typed == nil {
            drawName(in: NSRect(x: leading, y: 0, width: bounds.width - leading - Self.padding, height: bounds.height), .natural)
        } else {
            drawTypingRim(bounds, radius: cornerRadius)
        }
        if isTarget { drawTarget(bounds, radius: cornerRadius) }
    }

    private var outline: NSBezierPath {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        outline.fill()
    }
}
