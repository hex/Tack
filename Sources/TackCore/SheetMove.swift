/// What is moved on a board.
public enum Movers: Hashable, Sendable {
    /// Pictures, each by itself, also when they are all a round has. At least one.
    case pictures(Set<PanelID>)
    /// A round as one, with its label and its columns.
    case round(RoundID)
}

/// A move within one sheet, told by what stays: wherever else what is moved was, it is taken out first.
public enum LocalMove: Hashable, Sendable {
    /// The pictures go side by side, in reading order, into `round`, right before the picture `before` that stays there, or
    /// to its end.
    case pictures(Set<PanelID>, round: RoundID, before: PanelID?)
    /// The round goes right above the round `before`, or below all others.
    case round(RoundID, before: RoundID?)
    /// The pictures go side by side, in reading order, into a round of their own with this id, these columns and no label. It goes
    /// right below the first round one of them is in, which is right above the round `before`, or below all others.
    case gather(Set<PanelID>, into: RoundID, columns: ColumnCount, before: RoundID?)
}

extension Round {
    /// The round on the receiving sheet, with its pictures in their grid cells.
    fileprivate var onGrid: Round {
        guard panels.contains(where: { $0.position != nil }) else { return self }
        return Round(id: id, label: label, columns: columns, panels: panels.map { $0.placed(at: nil) })!
    }
}

extension BoardSheet {
    /// The sheet once `move` is made on it. A round that keeps none of its pictures is gone. Nil when something the move
    /// names is not on the sheet, or not where the move has it. The marks and their order stay.
    func making(_ move: LocalMove) -> BoardSheet? {
        switch move {
        case .pictures(let ids, let target, let before):
            let moved = rounds.flatMap(\.panels).compactMap { ids.contains($0.id) ? $0.placed(at: nil) : nil }
            guard moved.count == ids.count, let receiving = rounds.first(where: { $0.id == target }) else { return nil }
            let stay = receiving.panels.filter { !ids.contains($0.id) }
            guard let place = before.map({ before in stay.firstIndex { $0.id == before } }) ?? stay.endIndex else { return nil }
            return with(rounds: rounds.compactMap { round in
                let panels = round.id == target
                    ? stay[..<place] + moved + stay[place...] : round.panels.filter { !ids.contains($0.id) }[...]
                return Round(id: round.id, label: round.label, columns: round.columns, panels: Array(panels))
            })
        case .round(let id, let before):
            guard let moved = rounds.first(where: { $0.id == id }) else { return nil }
            var others = rounds.filter { $0.id != id }
            guard let place = before.map({ before in others.firstIndex { $0.id == before } }) ?? others.endIndex else { return nil }
            others.insert(moved, at: place)
            return with(rounds: others)
        case .gather(let ids, let id, let columns, let before):
            let gathered = rounds.flatMap(\.panels).compactMap { ids.contains($0.id) ? $0.placed(at: nil) : nil }
            guard gathered.count == ids.count, !rounds.contains(where: { $0.id == id }),
                  let first = rounds.firstIndex(where: { $0.panels.contains { ids.contains($0.id) } }),
                  rounds[(first + 1)...].first?.id == before, let own = Round(id: id, columns: columns, panels: gathered)
            else { return nil }
            var next: [Round?] = rounds.map { round in
                Round(id: round.id, label: round.label, columns: round.columns, panels: round.panels.filter { !ids.contains($0.id) })
            }
            next.insert(own, at: first + 1)
            return with(rounds: next.compactMap(\.self))
        }
    }
}

extension Round {
    /// Whether the round has the columns `seen` had, and its pictures first, in that order, of that size, and placed and shown
    /// as there. What was added after those counts only when `isWhole`. Labels do not count.
    func starts(as seen: Round, isWhole: Bool) -> Bool {
        guard id == seen.id, columns == seen.columns,
              isWhole ? panels.count == seen.panels.count : panels.count >= seen.panels.count else { return false }
        return zip(panels, seen.panels).allSatisfy { (panel: Panel, then: Panel) -> Bool in
            panel.id == then.id && panel.image == then.image && panel.size == then.size
                && panel.position == then.position && panel.transform == then.transform
        }
    }
}

extension LocalMove {
    /// Whether `now` has what the move goes by as the person saw it on `seen`: of pictures the rounds they are in and the one
    /// they go into, and of a round its own pictures and the order of the rounds. What was added at the end since counts only
    /// for a move to that end, and for pictures that get a round of their own in each round they are in.
    fileprivate func finds(_ now: BoardSheet, as seen: BoardSheet) -> Bool {
        switch self {
        case .pictures(let ids, let target, let before):
            return now.has(seen.rounds.filter { $0.id == target || $0.panels.contains { ids.contains($0.id) } }) { before == nil && $0 == target }
        case .round(let id, let before):
            let (order, was) = (now.rounds.map(\.id), seen.rounds.map(\.id))
            guard before == nil ? order == was : order.starts(with: was), let round = seen.rounds.first(where: { $0.id == id })
            else { return false }
            return now.rounds.contains { $0.starts(as: round, isWhole: true) }
        case .gather(let ids, _, _, _):
            return now.has(seen.rounds.filter { $0.panels.contains { ids.contains($0.id) } }) { _ in true }
        }
    }
}

/// Pieces that go from one place of the board to another, on one sheet or from one sheet to another.
public struct PlaceChange: Hashable, Sendable {
    /// The same pictures as they are before and after.
    let from, to: SheetPieces
    /// The sheet they were on as they were moved by hand, which the window that moved them shows as they come back too.
    let origin: SheetID

    /// The change that takes this one back.
    var reversed: PlaceChange { PlaceChange(from: to, to: from, origin: origin) }

    /// The sheets the change alters, as it leaves them. Nil when one is gone, when the pieces are not there as they were to go,
    /// when what was on either side of them is not there to put them back, and when one of their ids is on the board besides.
    func made(on board: Board) -> [BoardSheet]? {
        guard let source = board.sheets.first(where: { $0.id == from.sheet }) else { return nil }
        guard from.sheet != to.sheet else { return from.moved(to: to, on: source, of: board).map { [$0] } }
        guard let target = board.sheets.first(where: { $0.id == to.sheet }), let left = from.taken(from: source),
              to.isOff(board.sheets.map { $0.id == left.id ? left : $0 }), let there = to.putBack(on: target)
        else { return nil }
        return [left, there]
    }

    /// Whether `board` has the pieces where the change leaves them.
    func isMade(on board: Board) -> Bool {
        guard let sheet = board.sheets.first(where: { $0.id == to.sheet }) else { return false }
        return from.sheet == to.sheet ? to.arePlaced(on: sheet) : to.isOn(sheet)
    }
}

/// A move of pictures or of a round of one sheet, as the person saw them when it was asked for.
public struct SheetMove: Hashable, Sendable {
    public enum Way: Hashable, Sendable {
        case within(LocalMove)
        /// Below the rounds of another sheet, with the marks on them. `sheet` is that one as the person saw it, and `name` the
        /// name it was offered by.
        case away(Movers, to: BoardSheet, name: SheetName)
    }

    public let way: Way
    /// The sheet they are on, as the person saw it.
    public let seen: BoardSheet
    /// The id of the round pictures are put together in on another sheet.
    private let gathered: RoundID
    /// What of the board changes, as long as the sheets are as the person saw them.
    public let change: PlaceChange
    /// The sheets that change, as the move leaves them.
    let sheets: [BoardSheet]

    /// Pictures or a round of `sheet` going `way`. Nil when that changes nothing, and when `sheet` does not have what it names.
    public init?(_ way: Way, of sheet: BoardSheet) {
        self.init(way, of: sheet, gathering: .generate())
    }

    /// The round of their own the pictures get on their sheet; nil for any other move.
    public var ownRound: RoundID? {
        if case .within(.gather(_, let round, _, _)) = way { round } else { nil }
    }

    private init?(_ way: Way, of sheet: BoardSheet, gathering gathered: RoundID) {
        let ids: Set<PanelID>, sheets: [BoardSheet]
        switch way {
        case .within(let move):
            guard let next = sheet.making(move), next.rounds != sheet.rounds else { return nil }
            ids = switch move {
            case .pictures(let pictures, _, _), .gather(let pictures, _, _, _): pictures
            case .round(let round, _): sheet.pictures(of: .round(round))
            }
            sheets = [next]
        case .away(let movers, let target, _):
            ids = sheet.pictures(of: movers)
            guard target.id != sheet.id, let left = SheetPieces(ids, of: sheet)?.taken(from: sheet) else { return nil }
            let round = switch movers {
            case .round(let id): sheet.rounds.first { $0.id == id }
            case .pictures:
                Round(id: gathered, columns: ColumnCount(ids.count)!, panels: sheet.rounds.flatMap(\.panels).filter { ids.contains($0.id) })
            }
            // What was taken off the sheet is there.
            sheets = [left, target.appending(round!.onGrid).with(marks: target.marks + sheet.marks.filter { $0.panel.map(ids.contains) ?? false })]
        }
        guard let from = SheetPieces(ids, of: sheet), let to = SheetPieces(ids, of: sheets[sheets.count - 1]) else { return nil }
        self.way = way
        seen = sheet
        self.gathered = gathered
        change = PlaceChange(from: from, to: to, origin: sheet.id)
        self.sheets = sheets
    }

    /// The same move on `board`, whatever else changed on it since the person saw it. Fails with sheet-not-found when a sheet of
    /// it is gone, with sheet-renamed when the one the pictures go to has another name than they were offered it by, with
    /// order-changed when what a move on one sheet goes by lies otherwise, and with pictures-changed when what goes to
    /// another sheet or gets a round of its own is not as it was, with its marks. `path` is the board's path, for errors.
    func again(on board: Board, at path: String) throws(TackError) -> SheetMove {
        let sheet = try board.sheet(.id(seen.id), at: path)
        let place = board.place(of: sheet, at: path)
        switch way {
        case .within(let move):
            guard move.finds(sheet, as: seen) else { throw .orderChanged(place: place) }
            guard ownRound == nil || isAsSeen(on: sheet) else { throw .picturesChanged(place: place) }
            guard let move = SheetMove(way, of: sheet, gathering: gathered) else { throw .orderChanged(place: place) }
            return move
        case .away(let movers, let target, let name):
            let there = try board.sheet(.id(target.id), at: path)
            guard there.name == name else { throw .sheetRenamed(from: name, found: there.name, board: path) }
            guard isAsSeen(on: sheet), let move = SheetMove(.away(movers, to: there, name: name), of: sheet, gathering: gathered)
            else { throw .picturesChanged(place: place) }
            return move
        }
    }

    /// Whether `sheet` has what is moved as the person saw it, with the marks on it.
    private func isAsSeen(on sheet: BoardSheet) -> Bool {
        change.from.again(on: sheet).map { $0.holdTheSame(as: change.from) } ?? false
    }
}

extension BoardSheet {
    /// Whether `rounds` are on the sheet in that order, each starting as it is there, and with no picture more when `isWhole` holds
    /// for it.
    fileprivate func has(_ rounds: [Round], isWhole: (RoundID) -> Bool) -> Bool {
        let ids = Set(rounds.map(\.id))
        let found = self.rounds.filter { ids.contains($0.id) }
        return found.count == rounds.count && zip(found, rounds).allSatisfy { $0.starts(as: $1, isWhole: isWhole($1.id)) }
    }

    fileprivate func pictures(of movers: Movers) -> Set<PanelID> {
        switch movers {
        case .pictures(let ids): ids
        case .round(let id): Set(rounds.first { $0.id == id }?.panels.map(\.id) ?? [])
        }
    }
}
