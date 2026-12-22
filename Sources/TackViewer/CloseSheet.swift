/// What a save does to a temporary board, said wherever the app offers one.
public let saveMovesBoard = "Saving moves this board. Share its new path with anyone adding to it."

/// The sheet over a temporary board's window that asks whether to save the board before the window closes.
public struct CloseSheet: Equatable, Sendable {
    public static let question = "Save this temporary board?"

    /// Why the save or the copy chosen last was not made, or, when none was, what a save does.
    public let reason: String
    /// Its buttons, in order, the default one first.
    public let choices: [CloseChoice]

    /// The sheet shown `after` a save or a copy that just failed, or nil for the first time it asks.
    public init(after failure: WindowNews?) {
        reason = failure?.message ?? saveMovesBoard
        let copies = switch failure {
        case .notCopied: true
        default: failure?.offers.contains(.saveAs) == true
        }
        choices = copies ? [.save, .saveAs, .cancel, .moveToTrash] : [.save, .cancel, .moveToTrash]
    }
}

/// A button of the close question's sheet.
public enum CloseChoice: Equatable, Sendable {
    /// Choose where to move the board, then answer with a save there.
    case save
    /// Choose where to copy the board, then answer with a copy there: the question is asked again.
    case saveAs
    case cancel
    case moveToTrash

    public var title: String {
        switch self {
        case .save: "Save…"
        case .saveAs: "Save As…"
        case .cancel: "Cancel"
        case .moveToTrash: "Move to Trash"
        }
    }
}
