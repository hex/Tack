import AppKit

/// Tells when it gets and loses the keyboard, which a text view's delegate hears of only once something is typed. Edit > Undo
/// and Redo are of what is typed in it.
@MainActor
final class TypedText: NSTextView {
    var onFocus: (Bool) -> Void = { _ in }

    @objc func undo(_ sender: Any?) { undoManager?.undo() }
    @objc func redo(_ sender: Any?) { undoManager?.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): isEditable && undoManager?.canUndo == true
        case #selector(redo(_:)): isEditable && undoManager?.canRedo == true
        default: super.validateUserInterfaceItem(item)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onFocus(false) }
        return gave
    }
}
