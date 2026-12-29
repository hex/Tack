import AppKit
import TackCore
import TackViewer

/// A handle of the crop being chosen: on a corner of what stays, or along a side of it. A drag moves that side, a click or Space has its
/// edge typed, the arrow keys move it by a pixel of the image, and Return applies the crop.
@MainActor
final class CropHandle: BoardHandle {
    let handle: CropDrag.Handle
    var onApply: () -> Void = {}
    var onNudge: (FlipDirection) -> Void = { _ in }
    private(set) var hasKeyboard = false
    /// Runs when it gets or loses the keyboard.
    var onFocus: () -> Void = {}

    init(_ handle: CropDrag.Handle) {
        self.handle = handle
        super.init(
            side: DrawnBoard.scaleHandleSide, name: handle.name,
            help: "Drag to crop the picture, press to type the edge, or move it with the arrow keys", toolTip: handle.name)
        focusRingType = .none
    }

    /// What shows of it, which `CropFrame` draws, in the middle of all that takes a press.
    var knob: NSRect {
        let size: NSSize = switch handle {
        case .left, .right: NSSize(width: 6, height: min(24, bounds.height - 4))
        case .top, .bottom: NSSize(width: min(24, bounds.width - 4), height: 6)
        case .topLeft, .topRight, .bottomLeft, .bottomRight: NSSize(width: 10, height: 10)
        }
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    override var fillShape: ButtonShape { ButtonShape(frame: knob, radius: min(knob.width, knob.height) / 2) }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        needsLayout = true
    }

    // Nothing of its own to draw: one along a side is made longer or shorter with each move of the mouse.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    // MARK: - The mouse and the keyboard

    /// The arrow keys go on with what the mouse began.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool { follow(super.becomeFirstResponder(), having: true) }

    override func resignFirstResponder() -> Bool { follow(super.resignFirstResponder(), having: false) }

    /// Notes that it has the keyboard or not once it `changed` to that, which it gives back. The window itself says so only after this.
    private func follow(_ changed: Bool, having keyboard: Bool) -> Bool {
        if changed {
            hasKeyboard = keyboard
            onFocus()
        }
        return changed
    }

    override func keyDown(with event: NSEvent) {
        switch BoardKey(event) {
        case .return: onApply()
        case .arrow(let direction, _): onNudge(direction)
        default: super.keyDown(with: event)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .frameResize(position: handle.position, directions: .all))
    }
}

private extension CropDrag.Handle {
    /// What assistive technology calls it, by where it is as the picture shows.
    var name: String {
        switch self {
        case .left: "Crop Left Edge"
        case .top: "Crop Top Edge"
        case .right: "Crop Right Edge"
        case .bottom: "Crop Bottom Edge"
        case .topLeft: "Crop Top Left Corner"
        case .topRight: "Crop Top Right Corner"
        case .bottomLeft: "Crop Bottom Left Corner"
        case .bottomRight: "Crop Bottom Right Corner"
        }
    }

    var position: NSCursor.FrameResizePosition {
        switch self {
        case .left: .left
        case .top: .top
        case .right: .right
        case .bottom: .bottom
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
    }
}

/// The crop of a picture while it is chosen: a shade over what it leaves out, a line around what stays, and the handles on that.
@MainActor
final class CropFrame: FloatingView {
    private let shade = CAShapeLayer()
    private let line = CAShapeLayer()
    private let knobs = CAShapeLayer()
    /// The one that has the mouse or the keys.
    private let chosenKnob = CAShapeLayer()
    let handles = CropDrag.Handle.allCases.map { CropHandle($0) }
    /// All of the picture on the sheet, and what of it stays; nil while no crop is chosen.
    private var crop: (whole: SceneRect, kept: SceneRect)?
    /// Runs with what is about to be hidden, which may have the keyboard.
    var onHide: (NSView) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        for shape in [shade, line, knobs, chosenKnob] {
            shape.fillColor = nil
            // Under what lights up on a handle.
            shape.zPosition = -1
            layer?.addSublayer(shape)
        }
        shade.fillRule = .evenOdd
        shade.fillColor = canvasColor.copy(alpha: 0.6)
        line.lineWidth = BoardOverlay.lineWidth
        for shape in [knobs, chosenKnob] { shape.lineWidth = 1.5 }
        knobs.fillColor = .white
        chosenKnob.strokeColor = .white
        for handle in handles {
            handle.onFocus = { [weak self] in self?.showKnobs() }
            addSubview(handle)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("what lies over a board makes the frame of a crop itself")
    }

    override var isFlipped: Bool { true }

    /// Shows `crop` where `drawn` has the sheet, or none.
    func show(_ crop: (whole: SceneRect, kept: SceneRect)?, on drawn: DrawnBoard?) {
        self.crop = crop
        if let drawn { follow(drawn) }
        if crop == nil, !isHidden { onHide(self) }
        isHidden = crop == nil
    }

    /// Has it go with the board, as `drawn` shows that.
    func follow(_ drawn: DrawnBoard) {
        guard let crop else { return }
        let kept = NSRect(drawn.viewRect(of: crop.kept))
        // As far as it is in view: close by, a picture can be many times as large as that.
        let area = bounds.insetBy(dx: -Self.reachInStep, dy: -Self.reachInStep)
        let whole = NSRect(drawn.viewRect(of: crop.whole)).intersection(area), inView = kept.intersection(area)
        let left = CGMutablePath()
        if !whole.isEmpty { left.addRect(whole) }
        if !inView.isEmpty { left.addRect(inView) }
        shade.path = left
        line.path = CGPath(rect: kept, transform: nil)
        let places = drawn.cropHandles(on: crop.kept)
        for view in handles {
            // One that the mouse holds stays, wherever that is by now.
            guard let place = places[view.handle] else {
                if !view.isHidden, !view.isHighlighted {
                    onHide(view)
                    view.isHidden = true
                }
                continue
            }
            if view.frame != NSRect(place) { view.frame = NSRect(place) }
            view.isHidden = false
        }
        showKnobs()
    }

    private func showKnobs() {
        let accent = NSColor.controlAccentColor.inDarkWindow
        line.strokeColor = accent
        knobs.strokeColor = accent
        chosenKnob.fillColor = accent
        let (others, chosen) = (CGMutablePath(), CGMutablePath())
        for view in handles where !view.isHidden {
            let knob = view.convert(view.knob, to: self).insetBy(dx: 0.75, dy: 0.75), radius = min(knob.width, knob.height) / 2
            let isChosen = view.isHighlighted || view.hasKeyboard
            (isChosen ? chosen : others).addRoundedRect(in: knob, cornerWidth: radius, cornerHeight: radius)
        }
        knobs.path = others
        chosenKnob.path = chosen
    }
}
