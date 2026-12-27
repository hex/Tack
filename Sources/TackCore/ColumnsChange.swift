/// Another number of columns for a round, whose pictures stay in it in their order.
public struct ColumnsChange: Hashable, Sendable {
    /// The sheet the round is on.
    public let sheet: SheetID
    /// The round with the columns it had before.
    private let from: Round
    /// The columns it gets.
    public let to: ColumnCount

    public init(of round: Round, on sheet: SheetID, to columns: ColumnCount) {
        self.sheet = sheet
        from = round
        to = columns
    }

    public var round: RoundID { from.id }

    /// The change that takes this one back.
    var reversed: ColumnsChange { ColumnsChange(of: from.with(columns: to), on: sheet, to: from.columns) }

    /// `sheet` with the change made on it. The labels stay as they are there. Nil when it does not have the round, or has it with
    /// other columns or other pictures than it had before.
    func made(on sheet: BoardSheet) -> BoardSheet? {
        guard sheet.id == self.sheet, let place = sheet.rounds.firstIndex(where: { $0.starts(as: from, isWhole: true) }) else { return nil }
        var rounds = sheet.rounds
        rounds[place] = rounds[place].with(columns: to)
        return sheet.with(rounds: rounds)
    }

    /// Whether `sheet` has the round as the change leaves it: it could be taken back.
    func isMade(on sheet: BoardSheet) -> Bool { reversed.made(on: sheet) != nil }
}

extension Round {
    /// The round with `columns` as its columns.
    fileprivate func with(columns: ColumnCount) -> Round {
        // It has as many panels as before.
        Round(id: id, label: label, columns: columns, panels: panels)!
    }
}
