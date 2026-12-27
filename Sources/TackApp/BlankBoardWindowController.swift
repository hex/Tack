import AppKit
import TackCore
import TackViewer

/// The blank board, shown with no board open: a board canvas with the tiles of the app's icon, what to drop and Open
/// Board… centred on it. It opens in the middle of the screen, under the title of a temporary board's window, so it
/// reads as the board a drop on it makes, which then fills the screen. All of it takes drops, and shows a slot for each
/// image dragged over it, and with the keyboard on none of its buttons it takes what is pasted. Below the button it says why
/// a pick from it, a drop on it or a paste did nothing.
@MainActor
final class BlankBoardWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let messages = MessageView(alignment: .center, padding: 0)
    private let content = BoardDropView()
    private let id: WindowID
    private let coordinator: AppCoordinator

    init(id: WindowID, coordinator: AppCoordinator) {
        self.id = id
        self.coordinator = coordinator
        window = NSWindow(
            contentRect: defaultContentRect(on: openingScreen()),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
        window.title = BoardWindowController.temporaryTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Buttons come and go with what it says, and Tab is to reach them.
        window.autorecalculatesKeyViewLoop = true
        window.minSize = NSSize(width: 360, height: 300)
        window.delegate = self
        installContent()
    }

    func windowWillClose(_ notification: Notification) {
        content.stopTakingDrops()
        coordinator.closed(id)
    }

    private func installContent() {
        window.contentView = content
        content.wantsLayer = true
        content.layer?.backgroundColor = canvasColor

        let open = ActionButton(title: "Open Board…") { [coordinator, id] in coordinator.openBoard(from: id) }
        open.lead(with: "folder")
        open.makeCapsule()
        let board = EmptyBoardView(
            side: 299, gap: 52, topGap: 8, headline: "Drop images to start a board", line: "Or drop a Tack board to open it.",
            actions: [open, messages])
        board.frame = content.bounds
        content.addSubview(board)
        content.takeDrops { [coordinator, id] in coordinator.hint(for: $0, over: id) } onDrop: { [coordinator, id] in
            coordinator.dropped($0, on: id)
        } feedback: { [weak board] in board?.show($0, images: $1) }
        content.emptyBoard = board
        content.takePastes { [coordinator, id] in coordinator.pastes(on: id) } onPaste: { [coordinator, id] in
            if let clipping = coordinator.clipping(for: id) { coordinator.pasted(clipping, on: id) }
        }
        window.makeFirstResponder(content)
    }
}

/// Fills a menu with the system's recent boards each time it opens, after the first `keeping` items,
/// which stay: each board by its name, its path as help, or "No recent boards" disabled, then Clear
/// Menu, which empties the list and changes no file.
@MainActor
final class RecentBoardsMenu: NSObject, NSMenuDelegate {
    private let keeping: Int
    private let pick: (URL) -> Void

    init(keeping: Int, pick: @escaping (URL) -> Void) {
        self.keeping = keeping
        self.pick = pick
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        while menu.numberOfItems > keeping {
            menu.removeItem(at: keeping)
        }
        let boards = RecentBoards.list(NSDocumentController.shared.recentDocumentURLs)
        if boards.isEmpty {
            let none = NSMenuItem(title: RecentBoards.emptyTitle, action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for board in boards {
            let item = NSMenuItem(title: board.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = board.url
            item.toolTip = board.help
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: boards.isEmpty ? nil : #selector(clear(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { preconditionFailure("a recent board's item holds its URL") }
        pick(url)
    }

    @objc private func clear(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(sender)
    }
}
