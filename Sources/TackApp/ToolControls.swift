import AppKit
import TackViewer

/// What is chosen to draw on a board, in the controls or in the menu bar.
enum DrawingChoice: Hashable {
    case tool(DrawingMode.Choice)
    case target(MarkTarget)

    static let tools = [.tool(.select), .tool(.note)] + MarkTool.allCases.map { DrawingChoice.tool(.stroke($0)) }
    static let targets = MarkTarget.allCases.map(DrawingChoice.target)

    var name: String {
        switch self {
        case .tool(.select): "Select"
        case .tool(.note): NoteField.note.name
        case .tool(.stroke(let tool)): tool.name
        case .target(let target): target.name
        }
    }

    @MainActor
    private var image: NSImage {
        func symbol(_ name: String) -> NSImage {
            let image = PanelArt.symbol(name)
            return image.withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) ?? image
        }
        return switch self {
        case .tool(.select): symbol("cursorarrow")
        case .tool(.note): symbol("note.text")
        case .tool(.stroke(.arrow)): symbol("arrow.up.right")
        case .tool(.stroke(.line)): symbol("line.diagonal")
        case .tool(.stroke(.dashed)): Self.dashedLine
        case .tool(.stroke(.rectangle)): symbol("rectangle")
        case .tool(.stroke(.circle)): symbol("circle")
        case .tool(.stroke(.pen)): symbol("scribble")
        case .target(.picture): symbol("photo")
        case .target(.background): symbol("rectangle.dashed")
        }
    }

    /// The system has no symbol for it.
    @MainActor
    private static let dashedLine: NSImage = {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 2, y: 2))
            line.line(to: NSPoint(x: 12, y: 12))
            line.lineWidth = 1.5
            line.lineCapStyle = .round
            line.setLineDash([2, 3.65], count: 2, phase: 0)
            line.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Its item in a menu.
    @MainActor
    func item(_ action: Selector, _ target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
        item.target = target
        item.representedObject = self
        item.image = image
        // AppKit hides the images of menu items unless told otherwise.
        item.preferredImageVisibility = .visible
        return item
    }
}

/// The two menus of the controls that say what the mouse does on the board: the tool, and beside it what a mark goes on. That one
/// is away in Select, and its place stays free.
@MainActor
final class ToolControls: NSView {
    private final class Menu: HoverPopUpButton {
        override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: bounds.height / 2) }
    }

    private static let height = 32.0
    /// How wide the tool and what it draws on are with their names, and each as a symbol alone.
    private static let widths: (tool: CGFloat, target: CGFloat) = (88, 104)
    private static let symbolWidth: CGFloat = 32

    private let tool = Menu(frame: .zero, pullsDown: false)
    private let target = Menu(frame: .zero, pullsDown: false)
    private let toolWidth: NSLayoutConstraint
    private let targetWidth: NSLayoutConstraint
    private let onChoose: (DrawingChoice) -> Void

    init(onChoose: @escaping (DrawingChoice) -> Void) {
        self.onChoose = onChoose
        toolWidth = tool.widthAnchor.constraint(equalToConstant: Self.widths.tool)
        targetWidth = target.widthAnchor.constraint(equalToConstant: Self.widths.target)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for (button, name, choices) in [(tool, "Tool", DrawingChoice.tools), (target, "Target", DrawingChoice.targets)] {
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: .medium)
            (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            button.toolTip = name
            // Assistive technology is shown a button's cell, not its view.
            button.cell?.setAccessibilityLabel(name)
            for choice in choices { button.menu?.addItem(choice.item(#selector(choose(_:)), self)) }
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
        }
        NSLayoutConstraint.activate([
            toolWidth, targetWidth,
            heightAnchor.constraint(equalToConstant: Self.height),
            tool.heightAnchor.constraint(equalTo: heightAnchor),
            target.heightAnchor.constraint(equalTo: heightAnchor),
            tool.topAnchor.constraint(equalTo: topAnchor),
            target.topAnchor.constraint(equalTo: topAnchor),
            tool.leadingAnchor.constraint(equalTo: leadingAnchor),
            target.leadingAnchor.constraint(equalTo: tool.trailingAnchor),
            target.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        show(.select, on: .picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes its controls itself")
    }

    /// Whether the person can choose now.
    var isEnabled = true {
        didSet { for button in [tool, target] { button.isEnabled = isEnabled } }
    }

    /// Shows what is chosen, whatever was asked for.
    func show(_ tool: DrawingMode.Choice, on target: MarkTarget) {
        for (button, choice) in [(self.tool, DrawingChoice.tool(tool)), (self.target, .target(target))] {
            guard let index = button.itemArray.firstIndex(where: { $0.representedObject as? DrawingChoice == choice }) else {
                preconditionFailure("\(choice) is in no menu of the controls")
            }
            if button.indexOfSelectedItem != index { button.selectItem(at: index) }
        }
        self.target.isHidden = tool == .select
    }

    /// Shows names beside the symbols, or symbols alone, and gives how wide both menus are then.
    func fit(withNames: Bool) -> Double {
        (toolWidth.constant, targetWidth.constant) = withNames ? Self.widths : (Self.symbolWidth, Self.symbolWidth)
        for button in [tool, target] { button.imagePosition = withNames ? .imageLeading : .imageOnly }
        return toolWidth.constant + targetWidth.constant
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? DrawingChoice else { preconditionFailure("\(item.title) chooses nothing") }
        onChoose(choice)
    }
}
