import AppKit
import TackViewer

/// What a handle of the picture that leads does with it.
enum PictureHandle: Equatable {
    case move, scale
    /// Moves an edge or a corner of the crop being chosen.
    case crop(CropDrag.Handle)
}

/// A handle of the picture that leads, over the board. A drag of it is the board's from the button going down until it comes up, and a
/// click, Return or Space has numbers typed.
@MainActor
class BoardHandle: HoverButton {
    /// Has the mouse from the button going down on it until it comes up.
    var onMouse: (NSEvent) -> Void = { _ in }
    /// Runs when its numbers are to be typed.
    var onType: () -> Void = {}

    /// `name` is what it is called and `help` what it does, both for assistive technology, and `toolTip` what the pointer says.
    init(side: Double, name: String, help: String, toolTip: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        isBordered = false
        title = ""
        isHidden = true
        self.toolTip = toolTip
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityLabel(name)
        cell?.setAccessibilityHelp(help)
        target = self
        action = #selector(type)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("what lies over a board makes its handles itself")
    }

    @objc private func type() { onType() }

    // MARK: - The mouse

    /// The board has it: a click of the button would wait for the mouse to come up.
    override func mouseDown(with event: NSEvent) {
        highlight(true)
        onMouse(event)
    }

    override func mouseDragged(with event: NSEvent) {
        onMouse(event)
    }

    override func mouseUp(with event: NSEvent) {
        highlight(false)
        onMouse(event)
    }

    // MARK: - The keyboard

    /// Return and Space have its numbers typed. Its other keys are the board's.
    override func keyDown(with event: NSEvent) {
        switch BoardKey(event) {
        case .return, .space: onType()
        default: nextResponder?.keyDown(with: event)
        }
    }
}
