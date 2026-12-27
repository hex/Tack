import AppKit
import TackViewer

/// The handle on the lower right corner of the picture selected alone: a drag of it scales the picture from the corner across, and a
/// click has the scale typed.
@MainActor
final class ScaleHandle: BoardHandle {
    /// How large the dot that shows of it is, in points.
    private static let dotSide = 10.0

    init() {
        super.init(
            side: DrawnBoard.scaleHandleSide, name: "Scale Picture", help: "Drag to scale the picture, or press to type its scale",
            toolTip: "Scale Picture")
    }

    override var fillShape: ButtonShape { ButtonShape(frame: dot, radius: dot.height / 2) }

    private var dot: NSRect {
        let inset = (bounds.width - Self.dotSide) / 2
        return bounds.insetBy(dx: inset, dy: inset)
    }

    // MARK: - Drawing

    override var wantsUpdateLayer: Bool { false }

    /// As the handles of a mark, and filled while it is pressed.
    override func draw(_ dirtyRect: NSRect) {
        (isHighlighted ? NSColor.controlAccentColor : .white).setFill()
        NSBezierPath(ovalIn: dot).fill()
        (isHighlighted ? NSColor.white : .controlAccentColor).setStroke()
        let edge = NSBezierPath(ovalIn: dot.insetBy(dx: 0.75, dy: 0.75))
        edge.lineWidth = 1.5
        edge.stroke()
    }

    override var focusRingMaskBounds: NSRect { dot }

    override func drawFocusRingMask() {
        NSBezierPath(ovalIn: dot).fill()
    }

    // MARK: - The pointer

    var cursor: NSCursor { .frameResize(position: .bottomRight, directions: .all) }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }
}
