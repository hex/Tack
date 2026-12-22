import AppKit
import TackCore
import TackViewer

/// The content of a window that takes drops: while a drag is over it, it says what a drop does, or why it does
/// nothing. A drop copies, and nothing is read from disk before it. It takes them between `takeDrops` and
/// `stopTakingDrops`.
@MainActor
final class BoardDropView: NSView {
    private var hint: (([OfferedItem]) -> DropHint)?
    private var onDrop: (([OfferedItem]) -> Void)?
    private var feedback: ((DropHint?, Int) -> Void)?
    private let outline = DropFeedbackView()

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

    /// Takes no more drops, also of a drag over it now, as when its window closes.
    func stopTakingDrops() {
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
        if hint.takes, !sender.draggingSourceOperationMask.contains(.copy) { hint = .filesOnly }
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
        guard let onDrop else { return false }
        onDrop(offeredItems(on: sender.draggingPasteboard))
        return true
    }
}

/// The items of `pasteboard`, in the order the drag holds them.
@MainActor
private func offeredItems(on pasteboard: NSPasteboard) -> [OfferedItem] {
    (pasteboard.pasteboardItems ?? []).map { item in
        guard let text = item.string(forType: .fileURL) ?? item.string(forType: .URL), let url = URL(string: text)
        else { return .notAFile }
        // The Finder can name a file by its number on the disk: its path takes the place of that.
        return .url((url as NSURL).filePathURL ?? url)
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
