import AppKit
import TackViewer

/// Fills a menu with the places to move what is selected on a board to, as they are each time it opens, and has the move made
/// that is chosen there. A place where what is selected is already is off.
@MainActor
final class MoveMenu: NSObject, NSMenuDelegate {
    private let choices: () -> MoveChoices?
    private let pick: (BoardEditing.Move) -> Void
    /// Those the menu shows.
    private var shown: MoveChoices?

    init(choices: @escaping () -> MoveChoices?, pick: @escaping (BoardEditing.Move) -> Void) {
        self.choices = choices
        self.pick = pick
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        shown = choices()
        for group in shown?.groups ?? [] {
            if let title = group.title { menu.addItem(.sectionHeader(title: title)) }
            for choice in group.choices {
                let item = NSMenuItem(title: choice.title, action: choice.isOffered ? #selector(choose(_:)) : nil, keyEquivalent: "")
                item.target = self
                item.setAccessibilityLabel(choice.spoken)
                item.representedObject = choice
                menu.addItem(item)
            }
        }
    }

    /// None of its items has a key, so it is not filled to look for one.
    func menuHasKeyEquivalent(
        _ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        action: UnsafeMutablePointer<Selector?>
    ) -> Bool {
        false
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? MoveChoices.Choice else { preconditionFailure("the item of a place holds its choice") }
        if let move = shown?.move(choice) { pick(move) }
    }
}
