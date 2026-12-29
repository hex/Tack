import AppKit
import TackCore
import TackViewer

/// Lies right over the board while a comment is typed, and shows the pin of that where it is to be, which nothing can press.
/// While the person points at the picture for the pin, or draws on it, this has the mouse, and all but that picture is dimmed. The
/// board can be scrolled and zoomed meanwhile, and gets no press.
@MainActor
final class AimView: NSView {
    /// What the mouse does on the picture.
    enum Task {
        case point, draw
    }

    /// What it does of a shape, and where in the view.
    enum Stroke {
        case press(ViewPoint), drag(ViewPoint), release(ViewPoint)
    }

    private let canvas: CanvasView
    private let picture: PanelID
    private let onPick: (CommentPixel) -> Void
    private let onMiss: (String) -> Void
    private let onStroke: (Stroke) -> Void
    private let bubble: PinBubble
    let number: Int64
    private let shade = CALayer()
    /// The parts of the shade above, below, left and right of the picture.
    private let sides = [CALayer(), CALayer(), CALayer(), CALayer()]
    private var pointer: NSTrackingArea?
    /// What the mouse is for here; nil while the board has it.
    private(set) var task: Task?
    private var aim: PinAim?
    /// The pixel the pin is on; nil for the whole picture.
    private var pixel: CommentPixel?
    private var drawn: DrawnBoard?

    /// Shows the pin of comment `number` on `picture`. `onPick` is given the pixel the person points at, and `onMiss` what to
    /// do after a press beside the picture. `onStroke` runs with what the mouse does while the person draws.
    init(
        for number: Int64, on picture: PanelID, over canvas: CanvasView, onPick: @escaping (CommentPixel) -> Void,
        onMiss: @escaping (String) -> Void, onStroke: @escaping (Stroke) -> Void
    ) {
        self.canvas = canvas
        self.picture = picture
        self.number = number
        self.onPick = onPick
        self.onMiss = onMiss
        self.onStroke = onStroke
        bubble = PinBubble(number, isDone: false) {}
        super.init(frame: canvas.frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        shade.opacity = 0
        for side in sides {
            side.backgroundColor = canvasColor.copy(alpha: 0.6)
            shade.addSublayer(side)
        }
        layer?.addSublayer(shade)
        bubble.cell?.setAccessibilityElement(false)
        addSubview(bubble)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes what lies over the board itself")
    }

    /// Puts it right over `overlay` in `content`, under what floats over the board.
    func fill(_ content: NSView, above overlay: NSView) {
        content.addSubview(self, positioned: .above, relativeTo: overlay)
        // Scrolling and pinching go to the canvas.
        nextResponder = canvas
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Shows the pin on `pixel`, or none, and has the mouse for `task`, when there is one.
    func show(_ pixel: CommentPixel?, for task: Task?) {
        self.pixel = pixel
        if task != self.task {
            self.task = task
            aim = task == .point ? PinAim(panel: picture) : nil
            // It comes and goes softly.
            shade.opacity = task == nil ? 0 : 1
            followPointer()
        }
        place()
    }

    func follow(_ drawn: DrawnBoard) {
        self.drawn = drawn
        aim?.follow(drawn)
        place()
        keepInStep(with: canvas)
    }

    /// Gives up the press under way. The person points on.
    func cancelPress() {
        if aim != nil { aim = PinAim(panel: picture) }
        place()
    }

    private func place() {
        guard let drawn, let placement = drawn.layout.placements.first(where: { $0.panel.id == picture }) else {
            bubble.isHidden = true
            return
        }
        if let pin = (aim?.pixel ?? pixel).flatMap({ PinBadge(number: number, at: $0, on: placement, in: drawn) }) {
            bubble.put(pin, scale: drawn.viewport.backingScale)
        } else {
            bubble.isHidden = true
        }
        guard task != nil else { return }
        let image = NSRect(drawn.viewRect(of: placement.imageFrame))
        let area = bounds.insetBy(dx: -Self.reachInStep, dy: -Self.reachInStep)
        let (left, right) = (min(max(image.minX, area.minX), area.maxX), min(max(image.maxX, area.minX), area.maxX))
        let (top, bottom) = (min(max(image.minY, area.minY), area.maxY), min(max(image.maxY, area.minY), area.maxY))
        let frames = [
            NSRect(x: area.minX, y: area.minY, width: area.width, height: top - area.minY),
            NSRect(x: area.minX, y: bottom, width: area.width, height: area.maxY - bottom),
            NSRect(x: area.minX, y: top, width: left - area.minX, height: bottom - top),
            NSRect(x: right, y: top, width: area.maxX - right, height: bottom - top),
        ]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (side, frame) in zip(sides, frames) where side.frame != frame { side.frame = frame }
        CATransaction.commit()
    }

    // MARK: - The mouse

    override func hitTest(_ point: NSPoint) -> NSView? { task != nil && frame.contains(point) ? self : nil }

    private func point(of event: NSEvent) -> ViewPoint {
        let place = convert(event.locationInWindow, from: nil)
        return ViewPoint(x: place.x, y: place.y)
    }

    override func mouseDown(with event: NSEvent) {
        if task == .draw { return onStroke(.press(point(of: event))) }
        guard let drawn else { return }
        let miss = aim?.press(at: point(of: event), in: drawn)
        place()
        if let miss { onMiss(miss) }
    }

    override func mouseDragged(with event: NSEvent) {
        if task == .draw { return onStroke(.drag(point(of: event))) }
        aim?.drag(to: point(of: event))
        place()
    }

    override func mouseUp(with event: NSEvent) {
        if task == .draw { return onStroke(.release(point(of: event))) }
        guard let drawn else { return }
        let pick = aim?.release(at: point(of: event), in: drawn)
        place()
        if let pick { onPick(pick.pixel) }
    }

    override func rightMouseDown(with event: NSEvent) {}

    // MARK: - The pointer

    /// The pointer is a crosshair over the board while the person points at the picture or draws on it.
    private func followPointer() {
        if let pointer { removeTrackingArea(pointer) }
        pointer = nil
        guard task != nil else { return NSCursor.arrow.set() }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointer = area
        if let window { showPointer(at: window.mouseLocationOutsideOfEventStream) }
    }

    private func showPointer(at point: NSPoint) {
        (window?.view(at: point) === self ? NSCursor.crosshair : NSCursor.arrow).set()
    }

    override func mouseMoved(with event: NSEvent) { showPointer(at: event.locationInWindow) }
    override func cursorUpdate(with event: NSEvent) { showPointer(at: event.locationInWindow) }
}
