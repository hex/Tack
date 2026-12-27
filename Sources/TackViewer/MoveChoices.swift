import TackCore

/// The places a menu offers to move what is selected to, as they were when it opened: before a picture or a round that
/// stays, to an end, or to another sheet.
public struct MoveChoices: Sendable {
    public struct Choice: Sendable {
        public let title: String
        /// What assistive technology calls it: what is moved, and where to.
        public let spoken: String
        fileprivate let way: SheetMove.Way
        /// Whether something changes with it. What is selected can be in that place already.
        public let isOffered: Bool
    }

    /// The choices in one round, or all of them.
    public struct Group: Sendable {
        /// What the round is called; nil where there is only one group.
        public let title: String?
        public let choices: [Choice]
    }

    public let groups: [Group]
    private let sheet: BoardSheet
    private let folder: FileID
    private let selected: BoardSelection.Kept

    /// The move `choice` stands for, of what was selected as the menu opened. Nil when it changes nothing.
    public func move(_ choice: Choice) -> BoardEditing.Move? {
        SheetMove(choice.way, of: sheet).map { BoardEditing.Move(move: $0, folder: folder, selected: selected) }
    }
}

extension MoveChoices {
    /// The places on `sheet` for `movers`, which are on it: the pictures that stay and the end of each round, or for a round the
    /// other rounds and the end of the sheet.
    init(placesFor movers: Movers, on sheet: BoardSheet, in folder: FileID, selected: BoardSelection.Kept) {
        let words = MoveWords(sheet)
        let idle = LocalMove.idleGap(for: movers, on: sheet.rounds)
        func choice(_ title: String, _ move: LocalMove) -> Choice {
            Choice(title: title, spoken: words.asking(for: .within(move)), way: .within(move), isOffered: move != idle)
        }
        groups = switch movers {
        case .pictures(let ids):
            sheet.rounds.map { round in
                Group(
                    title: sheet.rounds.count > 1 ? words.name(of: round.id) : nil,
                    choices: round.panels.filter { !ids.contains($0.id) }.map {
                        choice(words.name(of: $0.id), .pictures(ids, round: round.id, before: $0.id))
                    } + [choice("End of \(words.name(of: round.id))", .pictures(ids, round: round.id, before: nil))])
            }
        case .round(let id):
            [Group(
                title: nil,
                choices: sheet.rounds.filter { $0.id != id }.map { choice(words.name(of: $0.id), .round(id, before: $0.id)) }
                    + [choice("End of Sheet", .round(id, before: nil))])]
        }
        (self.sheet, self.folder, self.selected) = (sheet, folder, selected)
    }

    /// The other sheets of `board` for `movers`, which are on `sheet`, in the order and by the names of `tabs`.
    init(
        sheetsFor movers: Movers, on sheet: BoardSheet, among tabs: [SheetTab], of board: Board, in folder: FileID,
        selected: BoardSelection.Kept
    ) {
        let words = MoveWords(sheet)
        groups = [Group(title: nil, choices: tabs.compactMap { tab in
            guard tab.id != sheet.id, let other = board.sheets.first(where: { $0.id == tab.id }) else { return nil }
            let way = SheetMove.Way.away(movers, to: other, name: tab.name)
            return Choice(title: tab.name.rawValue, spoken: words.asking(for: way), way: way, isOffered: true)
        })]
        (self.sheet, self.folder, self.selected) = (sheet, folder, selected)
    }
}

/// Says what is moved on a sheet, and where to, by the places and the labels things have there.
private struct MoveWords {
    private let pictures: [PanelID: String]
    private let rounds: [RoundID: (name: String, count: Int)]

    init(_ sheet: BoardSheet) {
        pictures = Dictionary(uniqueKeysWithValues: sheet.rounds.flatMap(\.panels).enumerated().map { index, panel in
            (panel.id, panel.spokenPlace(at: index))
        })
        rounds = Dictionary(uniqueKeysWithValues: sheet.rounds.enumerated().map { index, round in
            (round.id, ("Round \(index + 1)" + (round.label.map { ", \($0)" } ?? ""), round.panels.count))
        })
    }

    /// What is named is on the sheet.
    func name(of picture: PanelID) -> String { pictures[picture]! }
    func name(of round: RoundID) -> String { rounds[round]!.name }

    func asking(for way: SheetMove.Way) -> String { "Move \(words(for: way))" }
    func telling(of way: SheetMove.Way) -> String { "Moved \(words(for: way))" }

    private func words(for way: SheetMove.Way) -> String {
        switch way {
        case .within(.pictures(let ids, let round, let before)):
            "\(words(for: .pictures(ids))) \(before.map { "before \(name(of: $0))" } ?? "to the end of \(name(of: round))")"
        case .within(.round(let id, let before)):
            "\(words(for: .round(id))) \(before.map { "before \(name(of: $0))" } ?? "to the end of the sheet")"
        case .within(.gather(let ids, _, _, _)): "\(words(for: .pictures(ids))) to a round of \(ids.count == 1 ? "its" : "their") own"
        case .away(let movers, _, let name): "\(words(for: movers)) to sheet \(name)"
        }
    }

    private func words(for movers: Movers) -> String {
        switch movers {
        case .pictures(let ids):
            guard ids.count == 1, let id = ids.first else { return "\(ids.count) pictures" }
            let name = name(of: id)
            return name.contains(",") ? "\(name)," : name
        case .round(let id):
            let count = rounds[id]!.count
            return "\(name(of: id)), \(count) \(count == 1 ? "picture" : "pictures"),"
        }
    }
}

extension BoardEdit {
    /// What assistive technology says once the edit is made; nil when it says nothing.
    public var announcement: String? {
        switch kind {
        case .move(let move, _): MoveWords(move.seen).telling(of: move.way)
        case .repack(let change, let sheet, _):
            "Repacked \(MoveWords(sheet).name(of: change.round)) in \(change.to.value) \(change.to.value == 1 ? "column" : "columns")"
        case .comment(.taking(let comment)): "Removed comment #\(comment.item.number)"
        // Of a comment typed its row is read out, which gets the keyboard.
        // The window announces the geometry as the picture changes.
        case .comment, .label, .deletion, .picture, .mark, .step: nil
        }
    }
}
