import Foundation
import TackCore

/// What is made and renamed by hand in a window's tabs: the name being typed for a sheet, and the sheet the plus made,
/// until the window goes to it. The window tells it of every reading, of every tab chosen and of what came of each
/// change it asks for.
public struct SheetEditing: Sendable {
    /// The name being typed for a sheet. It keeps the folder and the sheet it began with, and what is typed: no reading
    /// changes them.
    public struct NameEdit: Equatable, Sendable {
        fileprivate enum Stage: Equatable {
            case typing
            /// This name, as it was typed, is being written, or is written next. The field stays until that ends, and
            /// longer when it is refused or something else was typed since, unless the focus left it.
            case writing(SheetName, hasFocus: Bool)
        }

        public let sheet: SheetID
        public fileprivate(set) var text: String
        fileprivate let folder: FileID
        /// The name the new one takes the place of: the one the sheet had when the edit began, or the one an error said
        /// it was given since.
        fileprivate var from: SheetName
        fileprivate var stage = Stage.typing
    }

    /// What committing the name typed gives.
    public enum Commit: Equatable, Sendable {
        /// Nothing is left to write: no name is typed, it is the one the sheet had, or it is being written already.
        case nothing
        case write(SheetChange)
        /// No sheet can have the name typed.
        case refused(WindowNews)
    }

    /// A sheet to go to once it is made and read.
    private struct NewSheet: Sendable {
        let press: PlusPress
        let folder: FileID
        /// How many requests for a sheet the window had answered when the plus was pressed.
        let answered: Int
        var made: WrittenSheet?
    }

    private var edit: NameEdit?
    /// The sheet the last press of the plus asks for, until the window goes to it, or a choice made since keeps it away.
    private var newSheet: NewSheet?
    /// The sheet renamed last, until a reading brings its name: its tab has it before.
    private var renamed: WrittenSheet?

    public init() {}

    /// The name being typed, while its field is in the tab.
    public var field: NameEdit? {
        if case .writing(_, hasFocus: false) = edit?.stage { nil } else { edit }
    }

    /// The sheet shown, for a PNG of it, as `status` gives it, with the name written for it since the last reading. One
    /// that is still being written is not its name yet.
    public func picturedSheet(of status: BoardStatus) -> PicturedSheet? {
        guard let sheet = status.picturedSheet, let renamed, renamed.id == sheet.id, sheet.name != nil else { return status.picturedSheet }
        return PicturedSheet(id: sheet.id, name: renamed.name, folderID: sheet.folderID)
    }

    /// The tab of each sheet `status` shows, with the name being written, or written since the last reading, in place of
    /// the one read.
    public func tabs(of status: BoardStatus) -> [SheetTab] {
        status.tabs.map { tab in
            if case .writing(let name, _) = edit?.stage, edit?.sheet == tab.id { return tab.renamed(name) }
            if let renamed, renamed.id == tab.id { return tab.renamed(renamed.name) }
            return tab
        }
    }

    // MARK: - Typing a name

    /// Starts typing a name for the sheet `id` of the board `status` shows, from the one its tab has. The window goes to
    /// no sheet being made then. Nothing while another is typed, and for a sheet the board does not have.
    public mutating func begin(_ id: SheetID, in status: BoardStatus) {
        guard edit == nil, let folder = status.shown?.folderID, let tab = tabs(of: status).first(where: { $0.id == id }) else { return }
        newSheet = nil
        edit = NameEdit(sheet: id, text: tab.name.rawValue, folder: folder, from: tab.name)
    }

    /// The name typed is `text` now.
    public mutating func type(_ text: String) {
        edit?.text = text
    }

    /// Commits the name typed: with Return, which keeps it typed when it is refused, or, `leaving`, because the focus
    /// leaves its field, which ends the edit whatever comes of it. The name the sheet had is not written again. While a
    /// name is being written Return does nothing, and leaving gives what was typed since, to write in its place next.
    public mutating func commit(leaving: Bool) -> Commit {
        guard let edit else { return .nothing }
        if case .writing(let written, _) = edit.stage {
            guard leaving else { return .nothing }
            guard edit.text != written.rawValue, let name = SheetName(edit.text) else {
                cancel()
                return edit.text == written.rawValue
                    ? .nothing : .refused(.notRenamed(written, to: edit.text, .failed(.invalidSheetName(edit.text))))
            }
            self.edit?.stage = .writing(name, hasFocus: false)
            return .write(SheetChange(kind: .rename(edit.sheet, from: written, to: name), folder: edit.folder))
        }
        guard let name = SheetName(edit.text) else {
            if leaving { self.edit = nil }
            return .refused(.notRenamed(edit.from, to: edit.text, .failed(.invalidSheetName(edit.text))))
        }
        guard name != edit.from else {
            self.edit = nil
            return .nothing
        }
        self.edit?.stage = .writing(name, hasFocus: !leaving)
        return .write(SheetChange(kind: .rename(edit.sheet, from: edit.from, to: name), folder: edit.folder))
    }

    /// Gives up the name typed. One that is being written already is as good as committed.
    public mutating func cancel() {
        guard case .writing(let name, _) = edit?.stage else {
            edit = nil
            return
        }
        edit?.stage = .writing(name, hasFocus: false)
        edit?.text = name.rawValue
    }

    // MARK: - Making a sheet

    /// The plus was pressed in the window that shows `status` and had answered `answered` requests for a sheet. Gives the
    /// change to make; nil before the first reading.
    public mutating func makeSheet(in status: BoardStatus, answered: Int) -> SheetChange? {
        guard let folder = status.shown?.folderID else { return nil }
        let press = PlusPress()
        newSheet = NewSheet(press: press, folder: folder, answered: answered)
        return SheetChange(kind: .make(press), folder: folder)
    }

    /// A tab was chosen, also the one shown already: the window stays there when the sheet being made is.
    public mutating func choose() {
        newSheet = nil
    }

    /// The sheet the plus made, for the window to go to, once: when its write is done and `status`, read since, has it,
    /// whichever comes first. Nil when another choice came after the press: a tab, or a request answered since, of which
    /// the window has answered `answered`.
    public mutating func takeNewSheet(in status: BoardStatus, answered: Int) -> SheetID? {
        guard let newSheet, let made = newSheet.made, let shown = status.shown else { return nil }
        let isWanted = newSheet.answered == answered && newSheet.folder == shown.folderID
        guard isWanted, shown.board.sheets.contains(where: { $0.id == made.id }) else {
            // One gone again by the revision that made it, or a later one, comes no more.
            if !isWanted || shown.board.revision >= made.revision { self.newSheet = nil }
            return nil
        }
        self.newSheet = nil
        return made.id
    }

    // MARK: - What happens meanwhile

    /// The window read its board, and shows `status`. The name typed ends, and what the window is to say of it is given,
    /// when its sheet is gone or another board is at the path. One being written is left to what comes of that.
    public mutating func read(_ status: BoardStatus) -> WindowNews? {
        guard let shown = status.shown else { return nil }
        if let renamed, shown.folderID != renamed.folder || shown.board.revision >= renamed.revision { self.renamed = nil }
        guard let edit else { return nil }
        let refusal: SheetRefusal
        if shown.folderID != edit.folder {
            refusal = .anotherBoard
        } else if !shown.board.sheets.contains(where: { $0.id == edit.sheet }) {
            refusal = .failed(.sheetIDNotFound(edit.sheet, board: shown.folder.path))
        } else {
            return nil
        }
        self.edit = nil
        return edit.stage == .typing ? .notRenamed(edit.from, to: edit.text, refusal) : nil
    }

    /// What came of `change`, one of those asked for here, in the window that shows `status`. What was typed since the name
    /// written is typed on, in its place. A name refused is typed on while its field has the focus and its sheet is there:
    /// from the name the sheet has now, when that is why it was refused.
    public mutating func ended(_ change: SheetChange, _ outcome: Result<WrittenSheet, SheetRefusal>, in status: BoardStatus) {
        switch (change.kind, outcome) {
        case (.make(let press), .success(let made)):
            if newSheet?.press == press { newSheet?.made = made }
        case (.make(let press), .failure):
            if newSheet?.press == press { newSheet = nil }
        case (.rename(let sheet, _, let name), .success(let written)):
            if let shown = status.shown, shown.folderID == written.folder, shown.board.revision < written.revision { renamed = written }
            // The name of another write, which comes next, is left to what comes of that one.
            guard let edit, edit.sheet == sheet, case .writing(name, _) = edit.stage else { return }
            guard edit.text != name.rawValue else {
                self.edit = nil
                return
            }
            self.edit?.stage = .typing
            self.edit?.from = written.name
        case (.rename(let sheet, _, _), .failure(let refusal)):
            guard let edit, edit.sheet == sheet, case .writing(_, let hasFocus) = edit.stage else { return }
            switch refusal {
            case .anotherBoard, .quitting, .failed(.sheetIDNotFound): self.edit = nil
            case .failed where !hasFocus: self.edit = nil
            case .failed(let error):
                self.edit?.stage = .typing
                if case .sheetRenamed(_, let found, _) = error { self.edit?.from = found }
            }
        }
    }
}
