import AppKit
import TackViewer

/// What is drawn on the picture of a comment being typed: here the person begins to draw, and corrects or removes a shape.
@MainActor
final class DrawRow: NSView {
    private static let height = 24.0
    private static let gap = 6.0

    private let tools = NSPopUpButton(frame: .zero, pullsDown: true)
    private let shapes = NSPopUpButton(frame: .zero, pullsDown: true)
    private let onDraw: (BoardEditing.CommentDraft.Drawing) -> Void
    private let onRemove: (Int) -> Void
    /// What each shape is, in paint order.
    private var labels: [String]?
    private var canAdd = true

    /// `onDraw` runs when the person wants to draw another shape, or to correct one, and `onRemove` with the place of one to take off.
    init(onDraw: @escaping (BoardEditing.CommentDraft.Drawing) -> Void, onRemove: @escaping (Int) -> Void) {
        self.onDraw = onDraw
        self.onRemove = onRemove
        super.init(frame: .zero)
        for button in [tools, shapes] {
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: .medium)
            addSubview(button)
        }
        // The first item is the title of the button.
        tools.addItems(withTitles: ["Draw on Comment"] + CommentDrawingDraft.Tool.allCases.map(\.name))
        tools.cell?.setAccessibilityLabel("Draw on Comment")
        for (index, item) in tools.itemArray.dropFirst().enumerated() {
            (item.target, item.action, item.tag) = (self, #selector(add(_:)), index)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the editor of a comment makes the row of its shapes")
    }

    override var isFlipped: Bool { true }

    var isEnabled = true {
        didSet { allowButtons() }
    }

    /// Shows the shapes of `draft`.
    func show(_ draft: BoardEditing.CommentDraft) {
        let ink = CommentDrawingDraft(draft)
        let next = ink.drawings.indices.compactMap(ink.accessibilityLabel)
        canAdd = ink.canAdd
        allowButtons()
        guard next != labels else { return }
        labels = next
        shapes.isHidden = next.isEmpty
        shapes.removeAllItems()
        shapes.addItem(withTitle: next.count == 1 ? "1 drawing" : "\(next.count) drawings")
        for (index, label) in next.enumerated() {
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            let choices = NSMenu()
            for (title, action) in [("Change…", #selector(change(_:))), ("Remove", #selector(remove(_:)))] {
                let choice = choices.addItem(withTitle: title, action: action, keyEquivalent: "")
                (choice.target, choice.tag) = (self, index)
            }
            item.submenu = choices
            shapes.menu?.addItem(item)
        }
    }

    private func allowButtons() {
        tools.isEnabled = isEnabled && canAdd
        shapes.isEnabled = isEnabled
    }

    @objc private func add(_ sender: NSMenuItem) { onDraw(.adding(CommentDrawingDraft.Tool.allCases[sender.tag])) }
    @objc private func change(_ sender: NSMenuItem) { onDraw(.changing(sender.tag)) }
    @objc private func remove(_ sender: NSMenuItem) { onRemove(sender.tag) }

    /// Has Tab go through what takes the keyboard here and on to `after`.
    func takeTab(to after: NSView) {
        tools.nextKeyView = shapes
        shapes.nextKeyView = after
    }

    /// The view Tab comes to first here.
    var first: NSView { tools }

    /// Places what is in it and gives its height at `width`: the shapes there are get a line of their own where one has no room for both.
    func fit(width: CGFloat) -> CGFloat {
        tools.frame = NSRect(x: -4, y: 0, width: min(width + 4, titleWidth(of: tools)), height: Self.height)
        guard !shapes.isHidden else { return Self.height }
        let room = titleWidth(of: shapes)
        let isWrapped = tools.frame.maxX + Self.gap + room > width
        shapes.frame = NSRect(
            x: isWrapped ? -4 : width - room, y: isWrapped ? Self.height + Self.gap : 0, width: min(width + 4, room), height: Self.height)
        return shapes.frame.maxY
    }

    /// An unbordered pop-up button is as wide as its widest item, unless told.
    private func titleWidth(of button: NSPopUpButton) -> CGFloat {
        let words = (button.itemTitle(at: 0)) as NSString
        return ceil(words.size(withAttributes: [.font: button.font as Any]).width) + 26
    }
}
