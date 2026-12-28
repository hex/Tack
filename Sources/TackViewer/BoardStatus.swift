import Foundation
import TackCore

/// A board as read from its folder at one moment.
public struct BoardSnapshot: Sendable {
    public let folder: BoardFolder
    public let board: Board
    /// The folder it was read from.
    public let folderID: FileID
}

/// The tab of one sheet, as a window shows it.
public struct SheetTab: Equatable, Sendable {
    public let id: SheetID
    public let name: SheetName
    /// Whether the window shows the sheet.
    public let isShown: Bool
    /// Whether the sheet's images or marks changed, or the sheet was made, since the window last showed it.
    public let hasChanges: Bool
    /// The number of the key that goes to the sheet, while the tab says it.
    public internal(set) var number: Int?

    /// The tab with `name` as its name.
    func renamed(_ name: SheetName) -> SheetTab {
        SheetTab(id: id, name: name, isShown: isShown, hasChanges: hasChanges)
    }
}

/// What a window says of the sheet it shows where the others are out of sight.
public struct SheetSummary: Equatable, Sendable {
    public let id: SheetID
    public let name: SheetName
    /// Its place among the board's sheets, the first of which is 1.
    public let position: Int
    /// How many sheets the board has.
    public let count: Int
    /// Whether another sheet has changes.
    public let othersHaveChanges: Bool
}

/// The board a window shows, which of its sheets, and the problem line beside it, built from every reading
/// of board.json and every tab chosen. A newer revision of the folder on screen replaces the board on
/// screen, and so does any revision of another folder at the board's path: that is a new board. A failed
/// read or an older revision is a problem, and the last good board stays on screen; a good read at the
/// revision on screen or newer clears it. A sheet that changes while another one shows has changes until
/// it is shown. New pictures on another sheet wait for the window to be free.
public struct BoardStatus: Sendable {
    public enum Update: Hashable, Sendable {
        case unchanged
        /// The problem line changed; the board on screen did not.
        case problemChanged
        /// Another board replaced the one on screen and cleared the problem line, and the sheet shown looks
        /// the same on both: what the canvas draws stays.
        case sheetKept
        /// The sheet shown is another one, or it changed with the board that replaced the one on screen and
        /// cleared the problem line. `fit` is true for a sheet with something on it shown for the first time or in
        /// place of one that had nothing, or came from another folder.
        case board(fit: Bool)
        /// The sheet shown is another one, looked at before: it comes back at this view.
        case back(to: SheetView)
    }

    /// The board on screen: nil until a read succeeds.
    public private(set) var shown: BoardSnapshot?
    /// Why the board on screen may differ from the one on disk; nil when it does not.
    public private(set) var problem: TackError?
    /// The sheet the window shows, one of the board's on screen. Until a read succeeds, the one to show then, or nil
    /// for the first.
    private var sheet: SheetID?
    /// The board the window whose place this one takes showed last; nil once a read succeeds.
    private var replaced: BoardSnapshot?
    /// The sheets not shown that changed, or were made, since the window last showed them.
    private var changed: Set<SheetID> = []
    /// Where each sheet not shown was left, those with nothing on them excepted: they have nothing to look at.
    private var views: [SheetID: SheetView] = [:]

    private let followsPictures: Bool
    private var waiting: (sheet: SheetID, pictures: Set<PanelID>)?
    private var imports: Set<RoundID> = []
    private var restoring: BoardEdit?

    /// Shows `sheet` once a read succeeds, or the first sheet when the board has none of that id.
    public init(showing sheet: SheetID? = nil, followsPictures: Bool = true) {
        self.followsPictures = followsPictures
        self.sheet = sheet
    }

    /// What a window shows that takes the place of the one `status` is of, left looking at `view`, because their board
    /// moved: the same sheet where it was left, with the dots and the views of the others, once a read of the board at
    /// its place now succeeds.
    public init(replacing status: BoardStatus, leaving view: SheetView?) {
        followsPictures = status.followsPictures
        replaced = status.shown
        sheet = status.sheet
        changed = status.changed
        views = status.views
        if let left = status.shownSheet, !left.isEmpty { views[left.id] = view }
    }

    public var board: Board? { shown?.board }

    /// The sheet the window shows; nil until a read succeeds.
    public var shownSheet: BoardSheet? { board?.sheets.first { $0.id == sheet } }

    /// The sheet shown, for a PNG of it asked for now; nil when nothing is on it, or none is shown.
    public var picturedSheet: PicturedSheet? {
        guard let shown, let shownSheet, !shownSheet.isEmpty else { return nil }
        return PicturedSheet(
            id: shownSheet.id, name: shown.board.sheets.count > 1 ? shownSheet.name : nil, folderID: shown.folderID)
    }

    /// The tab of each sheet, in the board's order; none until a read succeeds.
    public var tabs: [SheetTab] {
        (board?.sheets ?? []).map {
            SheetTab(id: $0.id, name: $0.name, isShown: $0.id == sheet, hasChanges: changed.contains($0.id))
        }
    }

    /// Sums up the sheet shown among `tabs`, those of all the board's sheets; nil when none is.
    public static func summary(of tabs: [SheetTab]) -> SheetSummary? {
        guard let index = tabs.firstIndex(where: \.isShown) else { return nil }
        return SheetSummary(
            id: tabs[index].id, name: tabs[index].name, position: index + 1, count: tabs.count,
            othersHaveChanges: tabs.contains { $0.hasChanges && !$0.isShown })
    }

    public mutating func apply(_ reading: Result<BoardSnapshot, TackError>) -> Update {
        switch reading {
        case .failure(let error):
            return report(error)
        case .success(let snapshot):
            guard let shown, shown.folderID == snapshot.folderID else {
                waiting = nil
                restoring = nil
                if self.shown != nil { imports = [] }
                else { imports.subtract(snapshot.board.sheets.flatMap(\.rounds).map(\.id)) }
                self.shown = snapshot
                problem = nil
                if let replaced, replaced.folderID == snapshot.folderID {
                    noteChanges(since: replaced.board)
                } else {
                    changed = []
                    views = [:]
                }
                replaced = nil
                let sheets = snapshot.board.sheets
                return show(sheets.first { $0.id == sheet } ?? sheets[0])
            }
            let current = shown.board.revision
            if snapshot.board.revision > current {
                return replace(shown.board, with: snapshot)
            }
            if snapshot.board.revision == current {
                return report(nil)
            }
            return report(.olderRevision(file: snapshot.folder.boardFile, shown: current, found: snapshot.board.revision))
        }
    }

    /// Takes the board as an edit made in the window left it, ahead of the reading that brings it. One no newer than the board
    /// on screen, or in another folder, changes nothing.
    public mutating func take(_ written: WrittenBoard) -> Update {
        guard let shown, shown.folderID == written.snapshot.folderID, written.snapshot.board.revision > shown.board.revision
        else { return .unchanged }
        return apply(.success(written.snapshot))
    }

    /// Shows the sheet `id` in place of the one shown, which was left looking at `view`: nil when it showed
    /// nothing yet. Changes nothing for the sheet shown and for one the board does not have.
    public mutating func select(_ id: SheetID, leaving view: SheetView?) -> Update {
        guard id != sheet, let left = shownSheet, let next = board?.sheets.first(where: { $0.id == id }) else { return .unchanged }
        views[left.id] = left.isEmpty ? nil : view
        return show(next)
    }

    /// Has `next`, one of the board's sheets, on screen in place of another one or of nothing.
    private mutating func show(_ next: BoardSheet) -> Update {
        if waiting?.sheet == next.id { waiting = nil }
        sheet = next.id
        changed.remove(next.id)
        if let view = views.removeValue(forKey: next.id) { return .back(to: view) }
        return .board(fit: !next.isEmpty)
    }

    /// Takes `snapshot`, a newer revision of `board`, the one on screen.
    private mutating func replace(_ board: Board, with snapshot: BoardSnapshot) -> Update {
        shown = snapshot
        problem = nil
        noteChanges(since: board)
        if followsPictures { notePictures(since: board, in: snapshot) }
        guard let now = shownSheet, let was = board.sheets.first(where: { $0.id == sheet }) else {
            return show(snapshot.board.sheets[0])
        }
        return showTheSame(was, now) ? .sheetKept : .board(fit: was.isEmpty && !now.isEmpty)
    }

    /// The watcher can bring a write before the writer answers. A drop has its round id already,
    /// and a step that puts pictures back selects those pictures or their whole round.
    public mutating func adding(_ drop: Drop) {
        imports.insert(drop.round)
    }

    public mutating func adding(_ write: RoundWrite) {
        if write.folder == shown?.folderID { adding(write.drop) }
    }

    public mutating func writing(_ write: EditWrite) {
        guard write.edit.folder == shown?.folderID, case .putting = write.edit.change else { return }
        restoring = write.edit
    }

    /// The edit's own reading, or the reading that settled a doubtful write, has been taken.
    public mutating func finishRestoring() { restoring = nil }

    private mutating func notePictures(since before: Board, in snapshot: BoardSnapshot) {
        let known = Set(before.panels.map(\.id))
        if let pending = waiting {
            let target = snapshot.board.sheets.first { $0.id == pending.sheet }
            let left = pending.pictures.intersection((target?.rounds ?? []).flatMap(\.panels).map(\.id))
            waiting = left.isEmpty ? nil : (pending.sheet, left)
        }
        for found in snapshot.board.sheets {
            var added: Set<PanelID> = []
            for round in found.rounds {
                guard imports.remove(round.id) == nil, found.id != sheet else { continue }
                for picture in round.panels where !known.contains(picture.id) { added.insert(picture.id) }
            }
            guard !added.isEmpty else { continue }
            if let restoring, case .putting(let pieces) = restoring.change, pieces.sheet == found.id {
                if let id = pieces.round, let round = found.rounds.first(where: { $0.id == id }) {
                    added.subtract(round.panels.map(\.id))
                } else if let selected = restoring.selects {
                    var selection = BoardSelection()
                    selection.read(found, in: snapshot.folderID)
                    selection.restore(selected)
                    added.subtract(selection.pictures)
                }
            }
            guard !added.isEmpty else { continue }
            if waiting?.sheet == found.id { waiting?.pictures.formUnion(added) }
            else { waiting = (found.id, added) }
        }
    }

    public var hasNewPictures: Bool { waiting != nil }

    public mutating func stopWaiting() { waiting = nil }

    /// Show the whole sheet, even if it had a view before the pictures came.
    mutating func followPictures(leaving: () -> SheetView?) -> Update {
        guard let waiting, problem == nil else { return .unchanged }
        self.waiting = nil
        views[waiting.sheet] = nil
        return select(waiting.sheet, leaving: leaving())
    }

    /// Notes which sheets not shown changed or were made since `before`, an older revision of the board on screen, and
    /// forgets the view of one that has nothing left to look at.
    private mutating func noteChanges(since before: Board) {
        let sheets = board?.sheets ?? []
        for found in sheets where found.id != sheet {
            let was = before.sheets.first { $0.id == found.id }
            if was.map({ showTheSame($0, found) }) != true { changed.insert(found.id) }
        }
        views = views.filter { left in sheets.contains { $0.id == left.key && !$0.isEmpty } }
    }

    private mutating func report(_ newProblem: TackError?) -> Update {
        guard newProblem != problem else { return .unchanged }
        problem = newProblem
        return .problemChanged
    }
}

/// The lines of a window's problem strip, each `code: message`: the board's problem first, then each
/// reason the window cannot draw marks, the marks it refuses first, then each image that failed. At
/// most `shown` lines, and one more counting the rest. With at most one board problem, a mark's line
/// is among the first two.
public func problemLines(board: TackError?, marks: [TackError], images: [TackError], shown: Int) -> [String] {
    let problems = (board.map { [$0] } ?? []) + marks + images
    var lines = problems.prefix(shown).map { "\($0.code): \($0.message)" }
    if problems.count > shown {
        lines.append("and \(problems.count - shown) more")
    }
    return lines
}
