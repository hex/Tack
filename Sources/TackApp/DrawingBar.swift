import AppKit
import TackViewer

/// Says on which comment the person draws, has them choose what the next shape is, and ends that.
@MainActor
final class DrawingBar: CommentSurface {
    private static let gap = 10.0
    private static let height = 28.0

    private let title: NSTextField
    /// Gone while one shape alone is corrected.
    private let tools = NSPopUpButton(frame: .zero, pullsDown: false)
    private let doneButton: ActionButton
    private let onChoose: (CommentDrawingDraft.Tool) -> Void

    /// `onChoose` runs with what the next shape is to be, and `onDone` when the person is done.
    init(_ words: String, onChoose: @escaping (CommentDrawingDraft.Tool) -> Void, onDone: @escaping () -> Void) {
        title = NSTextField(labelWithString: words)
        doneButton = ActionButton(title: "Done Drawing", onPress: onDone)
        self.onChoose = onChoose
        super.init(radius: 14)
        setAccessibilityLabel("Drawing")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        tools.addItems(withTitles: CommentDrawingDraft.Tool.allCases.map(\.name))
        tools.isBordered = false
        tools.font = .systemFont(ofSize: 12, weight: .medium)
        tools.target = self
        tools.action = #selector(choose)
        tools.cell?.setAccessibilityLabel("Draw on Comment")
        for view in [title, tools, doneButton] as [NSView] { face.addSubview(view) }
        tools.nextKeyView = doneButton
    }

    /// Shows `tool` as what the next shape is, or none, and whether there is room for one.
    func show(_ tool: CommentDrawingDraft.Tool?, canAdd: Bool) {
        tools.isHidden = tool == nil
        tools.isEnabled = canAdd
        if let tool, let index = CommentDrawingDraft.Tool.allCases.firstIndex(of: tool) { tools.selectItem(at: index) }
    }

    @objc private func choose() { onChoose(CommentDrawingDraft.Tool.allCases[tools.indexOfSelectedItem]) }

    /// Places the contents in one line, or in two where that is wider than `width`, and gives the size.
    func fit(width: CGFloat) -> NSSize {
        let words = ceil(title.fittingSize.width)
        let tool = tools.isHidden ? 0 : ceil(tools.fittingSize.width) + Self.gap
        let done = ceil(doneButton.fittingSize.width)
        let whole = 14 + words + Self.gap + tool + done + 10
        let isStacked = whole > width
        let size = NSSize(width: min(width, isStacked ? max(words, tool + done) + 24 : whole), height: isStacked ? 66 : 44)
        title.frame = NSRect(x: 14, y: isStacked ? 9 : 13.5, width: min(words, size.width - 24), height: 17)
        let row = isStacked ? 31.0 : 8.0
        let button = min(done, max(1, size.width - 20 - tool))
        doneButton.frame = NSRect(x: size.width - 10 - button, y: row, width: button, height: Self.height)
        tools.frame = NSRect(x: doneButton.frame.minX - tool, y: row, width: max(0, tool - Self.gap), height: Self.height)
        return size
    }

    /// With the keyboard on a button of it.
    override func cancelOperation(_ sender: Any?) { doneButton.performClick(nil) }
}
