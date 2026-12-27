import TackCore

/// What a saved board's window says in place of a sheet with nothing on it.
public struct EmptySheet: Hashable, Sendable {
    public let headline: String
    /// The command that adds images to the sheet, as a shell takes it.
    public let command: String
}

extension BoardStatus {
    /// What to say in place of the sheet shown, on the board at `path`; nil when it has images or marks, or none is shown.
    public func emptySheet(ofBoardAt path: String) -> EmptySheet? {
        guard let board, let shownSheet, shownSheet.isEmpty else { return nil }
        guard board.sheets.count > 1 else {
            return EmptySheet(headline: "This board has no images yet", command: addCommand(forBoardAt: path))
        }
        return EmptySheet(
            headline: "This sheet has no images yet", command: addCommand(forBoardAt: path, sheet: shownSheet.commandTarget))
    }
}
