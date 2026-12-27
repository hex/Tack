import AppKit
import QuartzCore

/// The rounded rectangle that is filled of a button, in the button's own coordinates.
struct ButtonShape {
    let frame: NSRect
    let radius: CGFloat

    /// The largest circle in the middle of `button`.
    @MainActor
    static func circle(in button: NSButton) -> ButtonShape {
        let bounds = button.bounds
        let side = min(bounds.width, bounds.height)
        let frame = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        return ButtonShape(frame: frame, radius: side / 2)
    }
}

/// The flat fill of a button under the pointer, and the stronger one of a button pressed. A button with a bezel has none: the
/// system draws those, and shows no pointer on them. It comes and goes at once, as the system's does.
@MainActor
private final class ButtonFill: NSResponder {
    /// How much of white they are: what macOS 27 has for a button in a dark window that shows its bezel under the pointer alone.
    private static let opacity = (over: Float(0.08), pressed: Float(0.16))

    private weak var button: NSButton?
    private let fill = CALayer()
    private var over = false
    private var pressed = false
    /// The button went away under the pointer: it has no fill until the pointer comes over it again.
    private var waitsForExit = false

    init(on button: NSButton, tracksPointer: Bool) {
        self.button = button
        super.init()
        button.wantsLayer = true
        fill.backgroundColor = CGColor(gray: 1, alpha: 1)
        fill.opacity = 0
        fill.zPosition = 1
        if tracksPointer {
            button.addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a button makes its fill itself")
    }

    /// Has the fill take `shape`.
    func fit(_ shape: ButtonShape) {
        guard let layer = button?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if fill.superlayer !== layer { layer.addSublayer(fill) }
        fill.frame = shape.frame.isEmpty ? .zero : shape.frame
        fill.cornerRadius = shape.radius
    }

    override func mouseEntered(with event: NSEvent) { point(true) }
    override func mouseExited(with event: NSEvent) {
        guard let button, button.window != nil, !button.isHiddenOrHasHiddenAncestor else { return }
        point(false)
    }

    /// There may have been no exit event while the button was out of sight.
    func resume() {
        guard waitsForExit, let button, let window = button.window else { return }
        let location = button.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if !button.visibleRect.contains(location) { waitsForExit = false }
    }

    /// The pointer is over the button now, or not any more.
    func point(_ inside: Bool) {
        if !inside { waitsForExit = false }
        guard inside != over, !waitsForExit else { return }
        over = inside
        change()
    }

    /// The button is pressed now, or let go.
    func press(_ down: Bool) {
        guard pressed != down else { return }
        pressed = down
        change()
    }

    /// Has the button with no fill, at once.
    func clear() {
        if over { waitsForExit = true }
        over = false
        pressed = false
        show(0)
    }

    private func change() {
        guard let button, button.window != nil, !button.isHiddenOrHasHiddenAncestor, button.isEnabled else { return clear() }
        guard !button.isBordered else { return }
        show(pressed ? Self.opacity.pressed : over ? Self.opacity.over : 0)
    }

    private func show(_ opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.opacity = opacity
        CATransaction.commit()
    }
}

/// A button without a bezel, filled quietly under the pointer and more strongly while it is pressed, as the system does it. One
/// that is given a bezel looks as the system draws it.
@MainActor
class HoverButton: NSButton {
    /// What is filled of it.
    var fillShape: ButtonShape { .circle(in: self) }
    /// Whether it follows the pointer itself; one that does not is told with `setPointedAt`.
    var tracksPointer: Bool { true }
    private lazy var fill = ButtonFill(on: self, tracksPointer: tracksPointer)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            fill.fit(fillShape)
            fill.resume()
        }
    }

    override func layout() {
        super.layout()
        if window != nil { fill.fit(fillShape) }
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        fill.press(flag)
    }

    // A cell can track the press itself without asking the button to highlight.
    override func mouseDown(with event: NSEvent) {
        fill.press(true)
        defer { fill.press(false) }
        super.mouseDown(with: event)
    }

    override func performClick(_ sender: Any?) {
        fill.press(true)
        defer { fill.press(false) }
        super.performClick(sender)
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { fill.resume() } else { fill.clear() }
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        fill.clear()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        fill.resume()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window != nil { fill.clear() }
        super.viewWillMove(toWindow: newWindow)
    }

    /// The pointer is where a click lands on the button, or not any more.
    func setPointedAt(_ inside: Bool) { fill.point(inside) }

    /// Has it with no fill, at once.
    func clearFill() { fill.clear() }
}

/// A menu's button without a bezel. The menu takes the press: only the pointer fills the button.
@MainActor
class HoverPopUpButton: NSPopUpButton {
    /// What is filled of it.
    var fillShape: ButtonShape { .circle(in: self) }
    private lazy var fill = ButtonFill(on: self, tracksPointer: true)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            fill.fit(fillShape)
            fill.resume()
        }
    }

    override func layout() {
        super.layout()
        if window != nil { fill.fit(fillShape) }
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { fill.resume() } else { fill.clear() }
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        fill.clear()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        fill.resume()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window != nil { fill.clear() }
        super.viewWillMove(toWindow: newWindow)
    }
}
