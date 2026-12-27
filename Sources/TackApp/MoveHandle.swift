import AppKit
import TackCore
import TackViewer

/// The handle on the label band of the picture that leads: a drag of it moves the pictures selected, and a click has their place typed.
@MainActor
final class MoveHandle: BoardHandle {
    private static let glyph = NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.white])))!

    init() {
        super.init(
            side: DrawnBoard.handleSide, name: "Move Picture",
            help: "Drag to place the picture anywhere on the sheet, or press to type its place", toolTip: "Move Picture")
    }

    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: bounds.height / 2) }

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        RoundChip.ground.setFill()
        shape(inset: 0).fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        shape(inset: 0.5).stroke()
        let size = Self.glyph.size
        Self.glyph.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
    }

    private func shape(inset: Double) -> NSBezierPath { NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset)) }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        shape(inset: 0).fill()
    }
}
