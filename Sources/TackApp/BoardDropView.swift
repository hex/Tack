import AppKit
import TackCore
import TackViewer

/// The content of a window that takes drops: while a drag is over it, it says what a drop does, or why it does
/// nothing. A drop copies, and nothing is read from disk before it. It takes them between `takeDrops` and
/// `stopTakingDrops`, but none while a question or a panel is open on the window. On the blank board it has the keyboard, and
/// takes Edit > Paste.
@MainActor
final class BoardDropView: NSView {
    private var hint: (([OfferedItem]) -> DropHint)?
    private var onDrop: (([OfferedItem]) -> Void)?
    private var feedback: ((DropHint?, Int) -> Void)?
    private let outline = DropFeedbackView()
    /// The board under the title row; nil in a window with none. The free part of that row lies over it and lets the mouse
    /// through: the window is dragged there, and what is scrolled there moves the board.
    weak var board: NSView?
    /// What shows over the board, or in a window with none, while there are no pictures: a press on the free part of it gives the
    /// keyboard to the board, or to this view where it pastes.
    weak var emptyBoard: NSView?
    /// Whether a paste starts now, and what starts it, on the blank board; nil in every other window, where the board pastes.
    private var pasting: (starts: () -> Bool, start: () -> Void)?
    /// The button going down in the strip along the window's top edge, until it comes up or drags the window.
    private var titlePress: NSEvent?
    /// Where on the screen the second click of a double-click went down in the strip along the window's top edge, until
    /// it comes up or drags.
    private var stripPress: NSPoint?

    /// Takes drops of files. Text, web addresses, pixels and files still to be written are taken note of too, to
    /// say why they do nothing. `feedback` is given the hint for a drag over the window and how many images a drop
    /// adds, and nil and none once the drag is gone; without it, a border and the hint's words cover the window.
    func takeDrops(
        hint: @escaping ([OfferedItem]) -> DropHint, onDrop: @escaping ([OfferedItem]) -> Void,
        feedback: ((DropHint?, Int) -> Void)? = nil
    ) {
        self.hint = hint
        self.onDrop = onDrop
        self.feedback = feedback ?? { [weak self] hint, _ in self?.showOutline(hint) }
        let promised = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        registerForDraggedTypes([.fileURL, .URL, .string, .png, .tiff] + promised)
    }

    /// Takes Edit > Paste while it has the keyboard and `starts` says that one starts.
    func takePastes(when starts: @escaping () -> Bool, onPaste: @escaping () -> Void) {
        pasting = (starts, onPaste)
    }

    /// Takes no more drops, also of a drag over it now, and no more pastes, as when its window closes.
    func stopTakingDrops() {
        pasting = nil
        unregisterDraggedTypes()
        hint = nil
        onDrop = nil
        feedback?(nil, 0)
        feedback = nil
    }

    private func showOutline(_ hint: DropHint?) {
        if let hint { outline.show(hint.text, over: self) } else { outline.removeFromSuperview() }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let offer = offeredItems(on: sender.draggingPasteboard)
        guard var hint = hint?(offer) else { return [] }
        if window?.attachedSheet != nil {
            hint = .answerFirst
        } else if hint.takes, !sender.draggingSourceOperationMask.contains(.copy) {
            hint = .filesOnly
        }
        feedback?(hint, hint.images(in: offer))
        return hint.takes ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        feedback?(nil, 0)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        feedback?(nil, 0)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        feedback?(nil, 0)
        guard let onDrop, window?.attachedSheet == nil else { return false }
        onDrop(offeredItems(on: sender.draggingPasteboard))
        return true
    }

    override var acceptsFirstResponder: Bool { pasting != nil }

    private var pastes: Bool { window?.firstResponder === self && pasting?.starts() == true }

    /// Edit > Paste: the files or the image on the clipboard, as a drop of them.
    @objc func paste(_ sender: Any?) {
        if pastes { pasting?.start() }
    }

    /// Under the free part of the title row it is this view that has the mouse, not the board.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, hit === board, convert(point, from: superview).y > bounds.height - safeAreaInsets.top else { return hit }
        return self
    }

    override func scrollWheel(with event: NSEvent) {
        if let board { board.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        if let board { board.magnify(with: event) } else { super.magnify(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        // In full screen no title bar lies over the window, also where its height is kept free.
        let titleBarHeight = safeAreaInsets.top - additionalSafeAreaInsets.top
        let inStrip = convert(event.locationInWindow, from: nil).y > bounds.height - titleBarHeight
        stripPress = event.clickCount == 2 && inStrip ? screenPoint(of: event) : nil
        titlePress = board != nil && inStrip ? event : nil
        if !inStrip, isOnEmptyBoard(event) { window?.makeFirstResponder(pasting == nil ? board : self) }
        super.mouseDown(with: event)
    }

    /// Whether `press` is on what shows while there are no pictures, and there on no button and on no words, which can be
    /// selected.
    private func isOnEmptyBoard(_ press: NSEvent) -> Bool {
        guard let emptyBoard, let superview, let hit = hitTest(superview.convert(press.locationInWindow, from: nil)) else { return false }
        return hit.isDescendant(of: emptyBoard) && !(hit is NSControl) && !(hit is NSText)
    }

    override func mouseDragged(with event: NSEvent) {
        forgetDraggedPress(event)
        // Where the window server moves the window by the strip it tells of no drag, and there is none to start here.
        if let press = titlePress {
            titlePress = nil
            window?.performDrag(with: press)
        }
        super.mouseDragged(with: event)
    }

    /// A double-click in the strip along the window's top edge does what the system's setting has one on a title bar
    /// do. This view and the ones in it cover the title bar, which draws nothing and gets no clicks of its own.
    override func mouseUp(with event: NSEvent) {
        titlePress = nil
        forgetDraggedPress(event)
        guard let window, stripPress != nil else { return super.mouseUp(with: event) }
        stripPress = nil
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        // With no other size of its own, a zoomed window fills the screen's visible area, as Fill has it.
        case nil, "Maximize", "Fill": window.performZoom(nil)
        case "Minimize": window.performMiniaturize(nil)
        // "None", and any action AppKit does not let an app ask for.
        default: break
        }
    }

    /// A second click that moves further than a hand's tremor drags, and is no double-click. The window server moves the
    /// window without telling of each step, so the button coming up tells it too.
    private func forgetDraggedPress(_ event: NSEvent) {
        guard let press = stripPress else { return }
        let point = screenPoint(of: event)
        if hypot(point.x - press.x, point.y - press.y) >= 4 { stripPress = nil }
    }

    private func screenPoint(of event: NSEvent) -> NSPoint {
        guard let window else { preconditionFailure("a view gets the mouse's events only in a window") }
        return window.convertPoint(toScreen: event.locationInWindow)
    }
}

extension BoardDropView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(paste(_:)) && pastes
    }
}

/// A border inside the window's edge, with words at its middle, over everything else in the window.
@MainActor
private final class DropFeedbackView: NSView {
    private let words = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderColor = .white.copy(alpha: 0.35)
        layer?.borderWidth = 1.5
        layer?.cornerRadius = 14
        layer?.backgroundColor = canvasColor.copy(alpha: 0.75)
        words.font = .systemFont(ofSize: 24, weight: .semibold)
        words.alignment = .center
        words.translatesAutoresizingMaskIntoConstraints = false
        addSubview(words)
        NSLayoutConstraint.activate([
            words.centerXAnchor.constraint(equalTo: centerXAnchor),
            words.centerYAnchor.constraint(equalTo: centerYAnchor),
            words.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a drop view makes its feedback itself")
    }

    func show(_ text: String, over view: NSView) {
        words.stringValue = text
        frame = view.bounds.insetBy(dx: 8, dy: 8)
        autoresizingMask = [.width, .height]
        view.addSubview(self, positioned: .above, relativeTo: nil)
    }

    /// Never in the way of the mouse.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
