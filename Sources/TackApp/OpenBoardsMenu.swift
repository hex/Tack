import AppKit
import TackViewer

/// The boards open, by project, in the menu of the Dock icon, in the menu a board's name opens and at the end of the Window
/// menu. The boards' windows are left out of the lists of windows AppKit and the Dock make, which know no projects.
@MainActor
final class OpenBoardsMenu: NSObject, NSMenuDelegate {
    private let boards: () -> [ProjectBoard]
    private let window: (WindowID) -> NSWindow?
    /// What it put in the Window menu the last time.
    private var added: [NSMenuItem] = []

    /// `boards` gives the boards open in window order, and `window` the window of one, nil once it closed.
    init(of boards: @escaping () -> [ProjectBoard], in window: @escaping (WindowID) -> NSWindow?) {
        self.boards = boards
        self.window = window
    }

    /// A menu of them alone, for the Dock icon or a board's name; nil with no board open.
    func makeMenu() -> NSMenu? {
        let items = items()
        guard !items.isEmpty else { return nil }
        let menu = NSMenu()
        menu.items = items
        return menu
    }

    /// The Window menu is about to open.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in added where item.menu === menu { menu.removeItem(item) }
        added = items()
        guard !added.isEmpty else { return }
        added.insert(.separator(), at: 0)
        for item in added { menu.addItem(item) }
    }

    private func items() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        for section in ProjectBoard.sections(boards()) {
            if let name = section.name {
                items.append(.sectionHeader(title: name))
            } else if !items.isEmpty {
                items.append(.separator())
            }
            for board in section.boards {
                guard let window = window(board.window) else { continue }
                let item = NSMenuItem(title: board.title, action: #selector(choose(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = board.window
                // As AppKit marks windows: a check for the one in front, a diamond for one in the Dock.
                item.state = window.isMiniaturized ? .mixed : window.isMainWindow ? .on : .off
                item.mixedStateImage = NSImage(systemSymbolName: "diamond", accessibilityDescription: "Minimized")
                items.append(item)
            }
        }
        return items
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let id = item.representedObject as? WindowID else { preconditionFailure("a board's item holds its window's id") }
        // The board may have closed while the menu was open.
        guard let window = window(id) else { return }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        bringForward(window, key: true)
    }
}
