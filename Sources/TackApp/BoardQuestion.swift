import AppKit

/// A question about the board, on a sheet of its window. Whatever has the window go on to something else answers it no.
@MainActor
final class BoardQuestion {
    /// What a yes does.
    enum Yes {
        /// Only the Delete button deletes: Return and Escape press Cancel.
        case delete
        /// Return presses Continue, and Escape Cancel.
        case goOn
    }

    private let alert: NSAlert

    /// Asks `question` on `window`, which has no other sheet. `answered` is called once, with whether it was a yes.
    init(_ question: String, for yes: Yes, on window: NSWindow, answered: @escaping @MainActor (Bool) -> Void) {
        alert = Self.alert(question, for: yes)
        alert.beginSheetModal(for: window) { [alert] response in
            alert.window.orderOut(nil)
            answered(response == .alertFirstButtonReturn)
        }
    }

    /// The question with its buttons and their keys.
    private static func alert(_ question: String, for yes: Yes) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question
        guard yes == .delete else {
            // The first button has Return, and the system gives Escape to one titled Cancel.
            for title in ["Continue", "Cancel"] { alert.addButton(withTitle: title) }
            return alert
        }
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        // A button has one key.
        alert.window.contentView?.addSubview(EscapeKey { [weak cancel] in cancel?.performClick(nil) })
        alert.window.initialFirstResponder = cancel
        return alert
    }

    func cancel() {
        alert.window.sheetParent?.endSheet(alert.window, returnCode: .cancel)
    }
}

/// Does `action` when Escape is pressed in the window it is in. It has no size.
private final class EscapeKey: NSView {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a question makes its keys itself")
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.charactersIgnoringModifiers == "\u{1b}" else { return super.performKeyEquivalent(with: event) }
        action()
        return true
    }
}
