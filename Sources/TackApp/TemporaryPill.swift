import AppKit
import TackViewer

/// Says that a board is temporary, for its window's title row, with Save… and a menu of the other commands on it.
@MainActor
final class TemporaryPill: NSStackView {
    private let id: WindowID
    private let coordinator: AppCoordinator
    private let words = NSTextField(labelWithString: "Temporary board")
    /// How wide it is with its words.
    private(set) lazy var wholeWidth = fittingSize.width
    /// Whether it leaves its words out. Assistive technology has them all the same.
    var isBrief = false {
        didSet { if isBrief != oldValue { words.isHidden = isBrief } }
    }

    init(save: ActionButton, id: WindowID, coordinator: AppCoordinator) {
        self.id = id
        self.coordinator = coordinator
        super.init(frame: .zero)
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemOrange.inDarkWindow
        dot.layer?.cornerRadius = 4
        words.font = .systemFont(ofSize: 13, weight: .medium)
        words.isSelectable = true
        save.makeCapsule()
        save.bezelColor = .systemBlue
        for view in [dot, words, save, moreButton()] { addArrangedSubview(view) }
        spacing = 8
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(words.stringValue)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a temporary board's window makes its pill itself")
    }

    private func moreButton() -> NSPopUpButton {
        let more = HoverPopUpButton(frame: .zero, pullsDown: true)
        more.isBordered = false
        (more.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        more.toolTip = "More choices"
        // Assistive technology is shown a button's cell, not its view.
        more.cell?.setAccessibilityLabel("More choices")
        // The first item is the button's own face.
        more.addItem(withTitle: "")
        more.lastItem?.image = PanelArt.symbol("ellipsis")
        for (title, action) in [("Copy Board Path", #selector(copyPath(_:))), ("Reveal in Finder", #selector(reveal(_:)))] {
            more.addItem(withTitle: title)
            more.lastItem?.target = self
            more.lastItem?.action = action
        }
        more.menu?.addItem(.separator())
        // A line to read. The button gives it an action of its own, which would have it on.
        more.autoenablesItems = false
        more.addItem(withTitle: saveMovesBoard)
        more.lastItem?.isEnabled = false
        more.widthAnchor.constraint(equalToConstant: 28).isActive = true
        more.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return more
    }

    @objc private func copyPath(_ sender: Any?) {
        coordinator.copyBoardPath(of: id)
    }

    @objc private func reveal(_ sender: Any?) {
        coordinator.revealBoard(of: id)
    }
}
