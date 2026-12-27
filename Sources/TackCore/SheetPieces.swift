/// Something a sheet holds in a list: a round, a picture of a round or a mark.
protocol SheetElement: Hashable, Sendable {
    associatedtype ID: Hashable, Sendable
    var id: ID { get }
    /// Whether `other` is the same, each text byte for byte.
    func isExactly(_ other: Self) -> Bool
}

extension Panel: SheetElement {
    /// The same picture, position and transform, with a label that matches byte for byte.
    public func isExactly(_ other: Panel) -> Bool {
        self == other && label.map { Array($0.utf8) } == other.label.map { Array($0.utf8) }
    }
}

extension Round: SheetElement {
    /// Whether `other` is the same round with the same pictures in the same order, each label byte for byte.
    public func isExactly(_ other: Round) -> Bool {
        self == other && zip(panels, other.panels).allSatisfy { $0.isExactly($1) }
    }
}

extension Mark: SheetElement {
    /// Whether `other` is the same mark, a note's text byte for byte.
    public func isExactly(_ other: Mark) -> Bool {
        guard self == other else { return false }
        guard case .note(let note) = shape, case .note(let same) = other.shape else { return true }
        return note.text.rawValue.utf8.elementsEqual(same.text.rawValue.utf8)
    }
}

extension BoardSheet {
    /// Whether `other` has the same rounds and the same marks in the same order, each text byte for byte.
    func holdsExactly(what other: BoardSheet) -> Bool {
        rounds.elementsEqual(other.rounds) { $0.isExactly($1) } && marks.elementsEqual(other.marks) { $0.isExactly($1) }
    }
}

/// Elements that stand side by side in a list, and what is on either side of them there, which tells where they go.
struct Run<Element: SheetElement>: Hashable, Sendable {
    let elements: [Element]
    /// Nil for a run at the start of the list.
    let before: Element.ID?
    /// Nil for a run at its end.
    let after: Element.ID?
}

extension Array where Element: SheetElement {
    /// The elements `isTaken` holds for, in runs as long as they can be: what is on either side of one is not taken.
    func runs(where isTaken: (Element) -> Bool) -> [Run<Element>] {
        var runs: [Run<Element>] = []
        var start = startIndex
        while let first = self[start...].firstIndex(where: isTaken) {
            let end = self[first...].firstIndex { !isTaken($0) } ?? endIndex
            runs.append(Run(
                elements: [Element](self[first..<end]), before: first > startIndex ? self[first - 1].id : nil,
                after: end < endIndex ? self[end].id : nil))
            start = end
        }
        return runs
    }

    /// Whether the elements of `ids` are in the list in that order. One can be named twice in a row.
    private func holds(_ ids: [Element.ID]) -> Bool {
        let places = Dictionary(uniqueKeysWithValues: enumerated().map { ($1.id, $0) })
        let found = ids.compactMap { places[$0] }
        return found.count == ids.count && zip(found, found.dropFirst()).allSatisfy { $0 <= $1 }
    }

    /// The list without the elements of `runs`. Nil when one of them is gone or changed, when what was on either side of a
    /// run is gone, or when they stand in another order. What else is in the list stays, wherever it is.
    fileprivate func taking(_ runs: [Run<Element>]) -> [Element]? {
        guard holds(runs.flatMap { [$0.before].compactMap(\.self) + $0.elements.map(\.id) + [$0.after].compactMap(\.self) }) else { return nil }
        let taken = Dictionary(uniqueKeysWithValues: runs.flatMap(\.elements).map { ($0.id, $0) })
        guard allSatisfy({ element in taken[element.id].map(element.isExactly) ?? true }) else { return nil }
        return filter { taken[$0.id] == nil }
    }

    /// The list with `runs` put back: each right after what was before it, or right before what was after it when it was first,
    /// or first when nothing was on either side. Nil when what was on either side of one is gone, or stands in another order.
    func puttingBack(_ runs: [Run<Element>]) -> [Element]? {
        guard holds(runs.flatMap { [$0.before, $0.after].compactMap(\.self) }) else { return nil }
        return runs.reduce(into: self) { list, run in
            // What was on either side of each run was in no other one, so it is in the list.
            let place = if let before = run.before {
                list.firstIndex { $0.id == before }! + 1
            } else if let after = run.after {
                list.firstIndex { $0.id == after }!
            } else {
                startIndex
            }
            list.insert(contentsOf: run.elements, at: place)
        }
    }
}

/// Pictures of one sheet, with the marks on them, as they are there and with what is on either side of them: all it takes to
/// take them off the sheet and to put them back where they were, whatever else changed on the board. A round whose pictures
/// are all among them comes and goes with its label and its columns.
public struct SheetPieces: Hashable, Sendable {
    public let sheet: SheetID
    /// The rounds that come and go whole.
    private let rounds: [Run<Round>]
    /// The pictures of rounds that keep others, by their round.
    private let pictures: [RoundID: [Run<Panel>]]
    private let marks: [Run<Mark>]
    /// The Open comments that go off the board and come back with the pictures. Pieces that stay on it have none.
    public private(set) var comments: [CommentReview] = []

    /// The pictures `ids` of `sheet`, without their comments. Nil when none of them is on it.
    public init?(_ ids: Set<PanelID>, of sheet: BoardSheet) {
        func isWhole(_ round: Round) -> Bool { round.panels.allSatisfy { ids.contains($0.id) } }
        self.sheet = sheet.id
        rounds = sheet.rounds.runs(where: isWhole)
        pictures = Dictionary(uniqueKeysWithValues: sheet.rounds.filter { !isWhole($0) }.map { round in
            (round.id, round.panels.runs { ids.contains($0.id) })
        }).filter { !$0.value.isEmpty }
        marks = sheet.marks.runs { $0.panel.map(ids.contains) ?? false }
        if rounds.isEmpty, pictures.isEmpty { return nil }
    }

    /// The round `id` with all its pictures, as it is on `board`. Nil when it is not on it.
    public init?(round id: RoundID, on board: Board) {
        guard let (sheet, round) = board.round(id) else { return nil }
        self.init(Set(round.panels.map(\.id)), of: sheet)
    }

    /// The same pieces with the Open comments `board` has on them.
    public func withComments(of board: Board) -> SheetPieces {
        let ids = Set(panels.map(\.id))
        var pieces = self
        pieces.comments = board.openComments.filter { ids.contains($0.item.panel) }
        return pieces
    }

    /// The round the pieces are, when they are one whole round and no other picture.
    public var round: RoundID? { wholeRounds.count == 1 && pictures.isEmpty ? wholeRounds[0].id : nil }

    private var wholeRounds: [Round] { rounds.flatMap(\.elements) }
    private var panels: [Panel] { wholeRounds.flatMap(\.panels) + pictures.values.flatMap { $0 }.flatMap(\.elements) }
    private var allMarks: [Mark] { marks.flatMap(\.elements) }

    /// How many pictures there are, and how many marks on them.
    public var pictureCount: Int { panels.count }
    public var markCount: Int { allMarks.count }

    /// Whether taking them off `sheet` is worth a question first: when there is more than one picture, when there is a mark or an
    /// Open comment on one, and when no other picture is left there.
    public func needQuestion(on sheet: BoardSheet) -> Bool {
        pictureCount > 1 || markCount > 0 || !comments.isEmpty || pictureCount == sheet.rounds.map(\.panels.count).reduce(0, +)
    }

    /// Whether `other` has the same pictures in the same rounds and the same marks on them, each text byte for byte, and of
    /// rounds that are whole the same label and columns. What is on either side of them can differ, and so can their comments.
    func holdTheSame(as other: SheetPieces) -> Bool {
        sheet == other.sheet && wholeRounds.elementsEqual(other.wholeRounds) { $0.isExactly($1) }
            && allMarks.elementsEqual(other.allMarks) { $0.isExactly($1) } && pictures.count == other.pictures.count
            && pictures.allSatisfy { round, runs in
                other.pictures[round].map { runs.flatMap(\.elements).elementsEqual($0.flatMap(\.elements)) { $0.isExactly($1) } } ?? false
            }
    }

    /// The same pictures as they are on `sheet` now, with the marks on them, and the comments they have here. Nil when none of them
    /// is there.
    func again(on sheet: BoardSheet) -> SheetPieces? {
        var now = SheetPieces(Set(panels.map(\.id)), of: sheet)
        now?.comments = comments
        return now
    }

    /// The images of the pictures, each once.
    var images: Set<ImageRef> { Set(panels.map(\.image)) }

    /// `sheet` without the pieces. Nil when it is another sheet, when one of them is gone or changed, when a mark was put on one
    /// of the pictures since, and when what was on either side of one is gone or stands in another order.
    func taken(from sheet: BoardSheet) -> BoardSheet? {
        let ids = Set(panels.map(\.id))
        guard sheet.id == self.sheet, let marks = sheet.marks.taking(marks), !marks.contains(where: { $0.panel.map(ids.contains) ?? false }),
              let left = takingPictures(from: sheet.rounds)
        else { return nil }
        return sheet.with(rounds: left, marks: marks)
    }

    private func takingPictures(from rounds: [Round]) -> [Round]? {
        rounds.taking(self.rounds).flatMap { changingPictures(of: $0) { $0.taking($1) } }
    }

    /// `sheet` with the pieces where they were. Nil when it is another sheet, and when what was on either side of one is gone or
    /// stands in another order.
    func putBack(on sheet: BoardSheet) -> BoardSheet? {
        guard sheet.id == self.sheet, let rounds = puttingPicturesBack(on: sheet.rounds), let marks = sheet.marks.puttingBack(marks)
        else { return nil }
        return sheet.with(rounds: rounds, marks: marks)
    }

    private func puttingPicturesBack(on rounds: [Round]) -> [Round]? {
        changingPictures(of: rounds) { $0.puttingBack($1) }.flatMap { $0.puttingBack(self.rounds) }
    }

    /// `sheet`, one of `board`'s, with the pictures where `other` has them on it. The marks stay as they are, those on the pictures
    /// among them. Nil when they are not where they were, when what `other` has on either side of one is gone or stands in
    /// another order, and when the board has a round of it besides.
    func moved(to other: SheetPieces, on sheet: BoardSheet, of board: Board) -> BoardSheet? {
        guard sheet.id == self.sheet, other.sheet == self.sheet, let left = takingPictures(from: sheet.rounds),
              other.arePicturesOff(left + board.sheets.filter { $0.id != sheet.id }.flatMap(\.rounds)),
              let rounds = other.puttingPicturesBack(on: left)
        else { return nil }
        return sheet.with(rounds: rounds)
    }

    /// `rounds` with the pictures of each of those that keep others as `change` makes them. Nil when one is not among them, and
    /// when `change` gives nil or leaves none.
    private func changingPictures(of rounds: [Round], _ change: ([Panel], [Run<Panel>]) -> [Panel]?) -> [Round]? {
        var changed = rounds
        for (id, runs) in pictures {
            guard let place = rounds.firstIndex(where: { $0.id == id }), let panels = change(rounds[place].panels, runs),
                  let round = Round(id: id, label: rounds[place].label, columns: rounds[place].columns, panels: panels)
            else { return nil }
            changed[place] = round
        }
        return changed
    }

    /// Whether no round, picture or mark of `sheets`, all those of a board, has the id of one of the pieces.
    func isOff(_ sheets: [BoardSheet]) -> Bool {
        arePicturesOff(sheets.flatMap(\.rounds)) && Set(allMarks.map(\.id)).isDisjoint(with: sheets.flatMap(\.marks).map(\.id))
    }

    private func arePicturesOff(_ rounds: [Round]) -> Bool {
        Set(wholeRounds.map(\.id)).isDisjoint(with: rounds.map(\.id))
            && Set(panels.map(\.id)).isDisjoint(with: rounds.flatMap(\.panels).map(\.id))
    }

    /// Whether `sheet` holds the pieces as they are, with no other mark on the pictures.
    func isOn(_ sheet: BoardSheet) -> Bool { taken(from: sheet) != nil }

    /// Whether `sheet` has the pictures as they are and where they are, whatever marks are on them.
    func arePlaced(on sheet: BoardSheet) -> Bool { sheet.id == self.sheet && takingPictures(from: sheet.rounds) != nil }
}

/// A change made by hand to what is on a sheet.
public enum BoardChange: Hashable, Sendable {
    case label(LabelChange)
    /// The pieces come off their sheet.
    case taking(SheetPieces)
    /// The pieces go on their sheet, where they were.
    case putting(SheetPieces)
    /// The pieces go to another place on their sheet, or to another sheet.
    case moving(PlaceChange)
    /// A round gets another number of columns.
    case columns(ColumnsChange)
    /// An Open comment on a picture comes, goes or gets other words.
    case comment(OpenCommentChange)
    case mark(MarkChange)
    /// Pictures change position or display together.
    case picture(PictureChange)

    /// The change that takes this one back.
    public var reversed: BoardChange {
        switch self {
        case .label(let change): .label(change.reversed)
        case .taking(let pieces): .putting(pieces)
        case .putting(let pieces): .taking(pieces)
        case .moving(let change): .moving(change.reversed)
        case .columns(let change): .columns(change.reversed)
        case .comment(let change): .comment(change.reversed)
        case .mark(let change): .mark(change.reversed)
        case .picture(let change): .picture(change.reversed)
        }
    }

    /// The sheet a window that makes the change shows. The picture of a comment can be on another one by now.
    public var sheet: SheetID {
        switch self {
        case .label(let change): change.sheet
        case .taking(let pieces), .putting(let pieces): pieces.sheet
        case .moving(let change): change.origin
        case .columns(let change): change.sheet
        case .comment(let change): change.comment.target.sheet
        case .mark(let change): change.sheet
        case .picture(let change): change.sheet
        }
    }

    /// The sheet of `board` that shows the change: that of the picture a comment is on, wherever that is by now. Nil when it is
    /// not on the board.
    public func sheet(on board: Board) -> SheetID? {
        guard case .comment(let change) = self else { return sheet }
        let picture = change.comment.item.panel
        return board.sheets.first { $0.has(.picture(picture)) }?.id
    }

    /// Whether `board` is as the change leaves it, as far as the change goes.
    public func isMade(on board: Board) -> Bool {
        let sheet = board.sheets.first { $0.id == self.sheet }
        return switch self {
        case .label(let change): sheet.map { $0.has(change.object) && $0.label(of: change.object) == change.to } ?? false
        case .taking(let pieces):
            pieces.isOff(board.sheets) && pieces.comments.allSatisfy { OpenCommentChange.taking($0).isMade(on: board.comments) }
        case .putting(let pieces):
            sheet.map(pieces.isOn) ?? false && pieces.comments.allSatisfy { OpenCommentChange.putting($0).isMade(on: board.comments) }
        case .moving(let change): change.isMade(on: board)
        case .columns(let change): sheet.map(change.isMade) ?? false
        case .comment(let change): change.isMade(on: board.comments)
        case .mark(let change): change.isMade(on: board)
        case .picture(let change): sheet.map(change.isMade) ?? false
        }
    }
}
