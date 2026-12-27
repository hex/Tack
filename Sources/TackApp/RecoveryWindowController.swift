import AppKit
import QuartzCore
import TackViewer

/// The temporary boards a crash left, as routing lists them: for each, when it last changed, what the scan
/// found, its folder and its current choices. Closes once there is nothing to show; closed
/// before that, it leaves the boards as they are.
@MainActor
final class RecoveryWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let rows = TopDownStackView()
    private let coordinator: AppCoordinator
    private var shown: RecoveryList?
    private var tiles: [RecoveryTile] = []
    private let heading = PanelArt.heading("")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private var fading = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 380),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Buttons come and go with what it says, and Tab is to reach them.
        window.autorecalculatesKeyViewLoop = true
        window.minSize = NSSize(width: 420, height: 200)
        window.delegate = self

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 10
        rows.wantsLayer = true
        notice.isSelectable = true
        for line in [heading, notice] {
            rows.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        }
        rows.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        rows.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = rows
        window.contentView = scroll
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])
        window.center()
    }

    /// Shows `list` in place of what was shown, and closes once it is empty.
    func show(_ list: RecoveryList) {
        guard list != shown else { return }
        shown = list
        if !fading { update(list) }
    }

    /// Keep a departing tile in the layout until it has faded. A scan that finishes during
    /// the fade replaces the pending list, so no completion can restore an old set of buttons.
    private func update(_ list: RecoveryList) {
        let leaving = tiles.filter { tile in !list.entries.contains { $0.id == tile.entry.id } }
        guard !leaving.isEmpty else { return arrange(list, moving: false) }
        fading = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduced ? 0.15 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            for tile in leaving { tile.animator().alphaValue = 0 }
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, let latest = self.shown else { return }
                self.fading = false
                self.arrange(latest, moving: !reduced)
            }
        }
    }

    private func arrange(_ list: RecoveryList, moving: Bool) {
        guard !list.isEmpty else { return window.close() }
        window.title = list.title
        heading.stringValue = list.title
        notice.stringValue = list.message ?? ""
        notice.isHidden = list.message == nil
        for tile in tiles where !list.entries.contains(tile.entry) {
            tile.preview.stop()
            tile.removeFromSuperview()
        }
        let next = list.entries.map { entry in
            let tile = tiles.first { $0.entry == entry } ?? RecoveryTile(entry: entry)
            tile.alphaValue = 1
            tile.show(list.choices(for: entry)) { [weak self] choice in
                guard let self, self.shown?.choices(for: entry).contains(choice) == true else { return }
                self.coordinator.choose(choice, for: entry)
            }
            return tile
        }
        let start = rows.arrangedSubviews.prefix { !($0 is RecoveryTile) }.count
        for (index, tile) in next.enumerated() {
            let position = start + index
            if position < rows.arrangedSubviews.count, rows.arrangedSubviews[position] === tile { continue }
            tile.removeFromSuperview()
            rows.insertArrangedSubview(tile, at: position)
            tile.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -40).isActive = true
        }
        tiles = next
        NSAnimationContext.runAnimationGroup { context in
            context.duration = moving ? 0.2 : 0
            context.allowsImplicitAnimation = moving
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            rows.layoutSubtreeIfNeeded()
        }
    }

    func windowWillClose(_ notification: Notification) {
        shown = nil
        for tile in tiles {
            tile.preview.stop()
            tile.removeFromSuperview()
        }
        tiles.removeAll()
        coordinator.recoveryClosed()
    }
}

/// The scan supplies the row's words. Only the available actions change while work is in flight.
@MainActor
private final class RecoveryTile: NSStackView {
    let entry: RecoveryEntry
    let preview: BoardPreviews
    private let actions = NSStackView()
    private var choices: [RecoveryChoice]?
    private var choose: ((RecoveryChoice) -> Void)?

    init(entry: RecoveryEntry) {
        self.entry = entry
        preview = BoardPreviews(entry: entry)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        layer?.cornerRadius = 14
        edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        spacing = 12
        alignment = .centerY

        let date = NSTextField(wrappingLabelWithString: entry.dateLine { $0.formatted(date: .long, time: .shortened) })
        date.font = .systemFont(ofSize: 13, weight: .semibold)
        let message = NSTextField(wrappingLabelWithString: entry.message)
        message.font = .systemFont(ofSize: 13)
        message.textColor = .secondaryLabelColor
        let folder = NSTextField(labelWithString: entry.folder.filePath)
        folder.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        folder.textColor = .secondaryLabelColor
        folder.lineBreakMode = .byTruncatingMiddle
        folder.maximumNumberOfLines = 1
        folder.toolTip = entry.folder.filePath
        let words = NSStackView()
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 4
        for line in [date, message, folder] {
            line.isSelectable = true
            line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            // The words take the width the row has left: a line hugs less than the buttons do.
            line.setContentHuggingPriority(.init(1), for: .horizontal)
            words.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true
        }
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addArrangedSubview(preview)
        addArrangedSubview(words)
        addArrangedSubview(actions)
        // The row grows with words taller than the preview, wrapped in a narrow window.
        words.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: edgeInsets.top).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Recovery makes a tile from a scan entry")
    }

    func show(_ offered: [RecoveryChoice], choose: @escaping (RecoveryChoice) -> Void) {
        guard choices != offered else { return }
        choices = offered
        self.choose = choose
        for button in actions.arrangedSubviews { button.removeFromSuperview() }
        actions.isHidden = offered.isEmpty
        guard let primary = offered.first(where: {
            switch $0 {
            case .reopen, .openSaved: true
            default: false
            }
        }) else {
            actions.orientation = .vertical
            actions.alignment = .trailing
            for choice in offered {
                actions.addArrangedSubview(ActionButton(title: choice.title) { choose(choice) })
            }
            return
        }

        actions.orientation = .horizontal
        actions.alignment = .centerY
        let more = HoverPopUpButton(frame: .zero, pullsDown: true)
        more.isBordered = false
        more.widthAnchor.constraint(equalToConstant: 32).isActive = true
        more.addItem(withTitle: "")
        more.lastItem?.image = PanelArt.symbol("ellipsis")
        more.toolTip = "More choices"
        // Assistive technology is shown a button's cell, not its view.
        more.cell?.setAccessibilityLabel("More choices")
        for (index, choice) in offered.enumerated() where choice != primary {
            more.addItem(withTitle: choice.title)
            more.lastItem?.tag = index
            more.lastItem?.target = self
            more.lastItem?.action = #selector(selectChoice(_:))
        }
        actions.addArrangedSubview(more)
        let open = ActionButton(title: primary.title) { choose(primary) }
        open.bezelColor = .systemBlue
        actions.addArrangedSubview(open)
    }

    @objc private func selectChoice(_ item: NSMenuItem) {
        guard let choices, choices.indices.contains(item.tag) else { return }
        choose?(choices[item.tag])
    }
}

/// A stack whose first view is at the top of the scroll view it is in.
@MainActor
final class TopDownStackView: NSStackView {
    override var isFlipped: Bool { true }
}
