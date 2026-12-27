import Foundation
import TackCore

/// What is edited by hand in a board's window of what is on its sheets: the label of a picture or a round being typed, or the
/// comment on a picture, and the edits made so far, to undo and to make again. The window tells it of every reading and of what
/// came of each edit it asks for. Where the window is to go while a label or a comment is typed waits until that is written.
public struct BoardEditing: Sendable {
    /// The label being typed. It keeps the folder, the sheet and the picture or round it began with, and what is typed: no
    /// reading changes them.
    public struct LabelEdit: Equatable, Sendable {
        public let object: BoardObject
        public let sheet: SheetID
        public fileprivate(set) var text: String
        fileprivate let folder: FileID
        /// The label there was when the edit began, or the one written from this field since.
        fileprivate var from: BoardLabel?
        /// Whether what is typed is being written, and stays as it is until that ends.
        public fileprivate(set) var isWriting = false

        /// The label typed; nil for none.
        fileprivate var label: BoardLabel? { BoardLabel(text) }
    }

    /// The comment being typed: one to add on a picture, or an Open one typed again. It keeps the folder, the picture and the
    /// comment it began with, as the person saw them, and what is typed: no reading changes them.
    public struct CommentDraft: Equatable, Sendable {
        /// How the person came to point at the picture for the pin.
        public enum Aim: Equatable, Sendable {
            /// The comment began with that: given up, nothing of it stays.
            case first
            /// From what was typed: given up, that is typed on.
            case typing
        }

        /// What the person draws on the picture.
        public enum Drawing: Equatable, Sendable {
            /// More shapes, one after the other.
            case adding(CommentDrawingDraft.Tool)
            /// The one at this place in paint order again, by its numbers.
            case changing(Int)
        }

        public let picture: PanelID
        /// The Open comment typed again, or the one written from these words since; nil for one to add.
        public fileprivate(set) var seen: CommentReview?
        public fileprivate(set) var text: String
        /// The pixel its pin is on, as typed; nil for a comment on the whole picture.
        public fileprivate(set) var pin: PinEntry?
        /// How the person came to point at the picture for that; nil while they do not.
        public fileprivate(set) var aim: Aim?
        public let target: CommentTarget
        public fileprivate(set) var drawings: [CommentDrawing] = []
        /// Nil while they type.
        public fileprivate(set) var drawing: Drawing?
        /// The number a comment added gets, but for others that are written meanwhile.
        fileprivate let next: Int64
        fileprivate let folder: FileID
        /// Whether what is typed is being written, and stays as it is until that ends.
        public fileprivate(set) var isWriting = false

        /// The number it has, or gets when no other is added meanwhile.
        public var number: Int64 { seen?.item.number ?? next }
        /// The pixels of its picture as the person saw it.
        public var size: PixelSize { target.size }

        /// The pixel of its pin; nil for the whole picture.
        public func pixel() throws(PinEntry.Failure) -> CommentPixel? { try pin?.pixel(in: target.size) }

        /// A new drawing needs words or an explicit discard.
        public var needsWords: Bool { seen == nil && !drawings.isEmpty && Comment.isBlank(text) }

        /// The blank-comment refusal for a draft that has no saved version to keep.
        public var wordsPrompt: String? {
            needsWords ? "Type a comment or press Escape to discard the drawings." : nil
        }

        /// Whether the whole comment is unchanged, or a new one is empty.
        fileprivate var isAsSeen: Bool {
            guard let seen else { return drawings.isEmpty && Comment.isBlank(text) }
            guard case .success(let pixel) = Result(catching: pixel) else { return false }
            return seen.saying(text, at: pixel, drawings: drawings) == seen
        }

        /// The change that writes what is typed, at `pixel`.
        fileprivate func change(at pixel: CommentPixel?) -> OpenCommentChange {
            guard let seen else {
                return .putting(CommentReview(text, on: picture, seen: target, at: pixel, drawings: drawings, next: next))
            }
            return .changing(seen, to: seen.saying(text, at: pixel, drawings: drawings))
        }
    }

    /// What is being typed on the board.
    private enum Typed {
        case label(LabelEdit)
        case comment(CommentDraft)

        var isWriting: Bool {
            get {
                switch self {
                case .label(let edit): edit.isWriting
                case .comment(let draft): draft.isWriting
                }
            }
            set {
                switch self {
                case .label(var edit):
                    edit.isWriting = newValue
                    self = .label(edit)
                case .comment(var draft):
                    draft.isWriting = newValue
                    self = .comment(draft)
                }
            }
        }
    }

    /// What committing the label or the comment typed gives, a deletion, a move, other columns for a round, or a step through the
    /// edits.
    public enum Commit: Equatable, Sendable {
        /// Nothing is left to write.
        case nothing
        case write(BoardEdit)
        /// What is typed is being written.
        case waits
        /// What is typed stays.
        case refused(WindowNews)
    }

    /// Where the person can have a window go.
    public enum Destination: Equatable, Sendable {
        case sheet(SheetID)
        case allSheets
    }

    /// What may have landed on the board in `folder`, and the revision on screen when that came out.
    private struct Doubt: Sendable {
        enum What: Sendable {
            case edit(BoardEdit)
            /// Images dropped on the window, as these pieces.
            case images(SheetPieces)
            /// The Open comments, sent as one batch.
            case send
        }

        let what: What
        let folder: FileID
        let revision: Revision
        /// Whether the board is read again since, from the start.
        var isReread = false

        /// What of it can be undone; nil for a Send.
        var change: BoardChange? {
            switch what {
            case .edit(let edit): edit.change
            case .images(let pieces): .putting(pieces)
            case .send: nil
            }
        }
    }

    /// A round made of the pictures selected, which the window did not show yet.
    private struct UnnamedRound {
        let id: RoundID
        let sheet: SheetID
        let folder: FileID
        /// The revision it is on the board from.
        let revision: Revision
        /// What was selected as it was asked for.
        let selected: BoardSelection.Kept
    }

    private var typed: Typed?
    public private(set) var note: NoteDraft?
    private var noteWrite: BoardEdit?
    public var isWritingNote: Bool { noteWrite != nil }
    /// Whether `edit` writes the note typed.
    public func isOfNote(_ edit: BoardEdit) -> Bool { noteWrite?.kind == edit.kind }
    public private(set) var history: EditHistory
    /// Where the window is to go once what is typed is written: what was asked for last.
    private var destination: Destination?
    /// Whether the person has the window go somewhere, and numbers are written before that.
    private var isLeaving = false
    /// While there is one nothing is written: a reading tells whether that is on the board.
    private var doubt: Doubt?
    /// The round made of pictures whose label is typed once the window shows it.
    private var unnamed: UnnamedRound?
    /// Whether the button is down from a press beside what is typed.
    private var isPressedBeside = false

    /// `history` is that of the window whose place this one takes.
    public init(after history: EditHistory = EditHistory()) {
        self.history = history
    }

    /// The label being typed, while its field shows.
    public var field: LabelEdit? { if case .label(let edit) = typed { edit } else { nil } }

    /// The comment being typed.
    public var comment: CommentDraft? { if case .comment(let draft) = typed { draft } else { nil } }

    public var isTyping: Bool { typed != nil || note != nil }

    // MARK: - Typing a note

    /// A new note starts in the picture or background where the person pressed.
    @MainActor
    public mutating func beginNote(_ form: NoteForm, in status: BoardStatus) -> NoteDraft? {
        guard arranges else { return nil }
        note = NoteDraft(form, editing: nil, in: status)
        return note
    }

    /// Edit a note by its id on this sheet.
    @MainActor
    public mutating func editNote(_ id: MarkID, in status: BoardStatus) -> NoteDraft? {
        guard arranges, let sheet = status.shownSheet, let mark = sheet.marks.first(where: { $0.id == id }),
              case .note(let words) = mark.shape else { return nil }
        let form = NoteForm(note: words, panel: mark.panel, space: BoardLayout(sheet).bounds.size)
        note = NoteDraft(form, editing: mark, in: status)
        return note
    }

    /// A write holds the latest destination until publication. A refusal leaves the draft open, and leads nowhere.
    @MainActor
    public mutating func applyNote(
        in status: BoardStatus, before: BoardSelection.Kept = .init()
    ) throws(NoteDraft.Failure) -> Commit {
        guard let note else { return .nothing }
        guard !isWritingNote else { return .waits }
        let change: MarkChange?
        do throws(NoteDraft.Failure) {
            change = try note.apply(in: status)
        } catch {
            destination = nil
            throw error
        }
        guard let change, let id = change.to?.id else {
            self.note = nil
            return .nothing
        }
        let after = BoardSelection.Kept(mark: id, on: note.sheet, in: note.folder)
        let result = mark(change, in: note.folder, before: before, after: after)
        switch result {
        case .write(let edit): noteWrite = edit
        case .refused: destination = nil
        case .nothing, .waits: break
        }
        return result
    }

    /// Commits what is typed, a note too. One that cannot be applied stays open, and the window goes nowhere for it.
    @MainActor
    public mutating func commit(in status: BoardStatus, before: BoardSelection.Kept = .init()) throws(NoteDraft.Failure) -> Commit {
        note == nil ? commit() : try applyNote(in: status, before: before)
    }

    /// Has the window go to `destination` once what is typed is written, a note too, as `commit(in:before:)` commits it.
    @MainActor
    public mutating func go(
        to destination: Destination, in status: BoardStatus, before: BoardSelection.Kept = .init()
    ) throws(NoteDraft.Failure) -> Commit {
        isLeaving = false
        self.destination = destination
        return try commit(in: status, before: before)
    }

    public mutating func discardNote() {
        if !isWritingNote { note = nil }
    }

    // MARK: - Typing a label

    /// Starts typing a label for `object` on the sheet `status` shows, from the one it has. Nothing while something else is
    /// typed, and for what is not on the sheet.
    public mutating func begin(_ object: BoardObject, in status: BoardStatus) {
        guard !isTyping, let folder = status.shown?.folderID, let sheet = status.shownSheet, sheet.has(object) else { return }
        let label = sheet.label(of: object)
        typed = .label(LabelEdit(object: object, sheet: sheet.id, text: label?.text ?? "", folder: folder, from: label))
    }

    /// What is typed is `text` now. Nothing changes while it is being written.
    public mutating func type(_ text: String) {
        switch typed {
        case .label(var edit) where !edit.isWriting:
            edit.text = text
            typed = .label(edit)
        case .comment(var draft) where !draft.isWriting:
            draft.text = text
            typed = .comment(draft)
        case .label, .comment, nil: break
        }
    }

    /// An unchanged label or comment and a new comment without words or drawings end without a write.
    /// A refused edit stays open. While pointing, the comment keeps its previous place. While drawing, it has the shapes set by then.
    /// Notes wait for Apply.
    public mutating func commit() -> Commit {
        endAim()
        endDrawing()
        if note != nil { return .waits }
        guard let typed else { return .nothing }
        guard !typed.isWriting else { return .waits }
        let write: BoardEdit
        switch typed {
        case .label(let edit):
            guard edit.label != edit.from else { return ending() }
            guard edit.label?.isOneLine ?? true else { return refusing(.labelNotOneLine) }
            write = BoardEdit(kind: .label(LabelChange(edit.object, on: edit.sheet, from: edit.from, to: edit.label)), folder: edit.folder)
        case .comment(let draft):
            guard !draft.isAsSeen else { return ending() }
            guard !Comment.isBlank(draft.text) else { return refusing(.commentBlank) }
            let excess = draft.text.utf8.count - Comment.longest
            guard excess <= 0 else { return refusing(.commentTooLong(by: excess)) }
            let pixel: CommentPixel?
            do throws(PinEntry.Failure) {
                pixel = try draft.pixel()
            } catch {
                return refusing(.notAPixel(error))
            }
            write = BoardEdit(kind: .comment(draft.change(at: pixel)), folder: draft.folder)
        }
        if let news = refusal(of: write) { return refusing(news) }
        self.typed?.isWriting = true
        return .write(write)
    }

    private mutating func ending() -> Commit {
        typed = nil
        return .nothing
    }

    private mutating func refusing(_ news: WindowNews) -> Commit {
        destination = nil
        return .refused(news)
    }

    /// Gives up what is typed. What is being written already is as good as committed.
    public mutating func cancel() {
        guard note == nil, typed?.isWriting != true else { return }
        typed = nil
        destination = nil
    }

    // MARK: - Typing a comment

    /// Starts typing a comment to add on the whole of `picture`, as `status` shows it, or with the person pointing at that first
    /// when `aiming`. Nothing while something else is typed, for a picture that is not on the board, and until a reading tells
    /// what came of the last edit.
    public mutating func begin(commentOn picture: PanelID, in status: BoardStatus, aiming: Bool = false) {
        guard arranges, let shown = status.shown, let target = CommentTarget.pictures(in: shown.board.sheets)[picture] else { return }
        typed = .comment(CommentDraft(
            picture: picture, seen: nil, text: "", aim: aiming ? .first : nil, target: target,
            next: shown.board.comments.nextNumber, folder: shown.folderID))
    }

    /// Starts typing the Open comment `number` again, from the words and the place it has. As `begin(commentOn:in:aiming:)`
    /// besides.
    public mutating func begin(commentNumbered number: Int64, in status: BoardStatus, aiming: Bool = false) {
        guard arranges, let shown = status.shown, let seen = shown.board.openComment(number) else { return }
        typed = .comment(CommentDraft(
            picture: seen.item.panel, seen: seen, text: seen.item.text, pin: seen.item.at.map(PinEntry.init), aim: aiming ? .first : nil,
            target: seen.target, drawings: seen.item.drawings, next: shown.board.comments.nextNumber, folder: shown.folderID))
    }

    /// Changes the comment typed, but while it is being written.
    private mutating func changeDraft(_ change: (inout CommentDraft) -> Void) {
        guard case .comment(var draft) = typed, !draft.isWriting else { return }
        change(&draft)
        typed = .comment(draft)
    }

    /// Replace the ordered drawings without touching the words or pin.
    @discardableResult
    public mutating func setDrawings(_ drawings: [CommentDrawing]) -> Bool {
        guard let draft = comment, draft.aim == nil, !draft.isWriting,
              CommentDrawing.accepts(drawings, in: draft.size) else { return false }
        changeDraft { $0.drawings = drawings }
        return true
    }

    /// Whether the person draws on the picture of the comment typed.
    public var isDrawing: Bool { comment?.drawing != nil }

    /// Has the person draw on the picture of the comment typed. Not while they point at it, nor past the most shapes it holds.
    public mutating func draw(_ drawing: CommentDraft.Drawing) {
        guard let draft = comment, draft.aim == nil else { return }
        switch drawing {
        case .adding: guard draft.drawings.count < CommentDrawing.limit else { return }
        case .changing(let index): guard draft.drawings.indices.contains(index) else { return }
        }
        changeDraft { $0.drawing = drawing }
    }

    /// The person is done with drawing: the words are typed on.
    public mutating func endDrawing() {
        changeDraft { $0.drawing = nil }
    }

    /// The pin of the comment typed is on `pin` now, as typed, or that is on the whole picture.
    public mutating func place(_ pin: PinEntry?) {
        changeDraft { $0.pin = pin }
    }

    /// Whether the person points at a picture for the pin of the comment typed.
    public var isAiming: Bool { comment?.aim != nil }

    /// Has the person point at the picture of the comment typed, for its pin. Not while they draw on it.
    public mutating func aim() {
        changeDraft { if $0.drawing == nil { $0.aim = $0.aim ?? .typing } }
    }

    /// The person pointed at `pixel`: the pin is there, and the words are typed on.
    public mutating func pick(_ pixel: CommentPixel) {
        changeDraft {
            $0.pin = PinEntry(pixel)
            $0.aim = nil
        }
    }

    /// The person types the pixel rather than point at it: the pin stays where it is until then.
    public mutating func typePixel() {
        changeDraft {
            $0.pin = $0.pin ?? PinEntry(x: "", y: "")
            $0.aim = nil
        }
    }

    /// Gives up pointing. What was typed before that is as it was, and a comment begun with it is not typed any more.
    public mutating func giveUpAim() {
        if comment?.aim == .first { cancel() } else { endAim() }
    }

    private mutating func endAim() {
        changeDraft { $0.aim = nil }
    }

    /// Takes the Open comment `number` off, as `status` shows it. Nothing while something is typed, and when it is not Open there.
    public func remove(commentNumbered number: Int64, in status: BoardStatus) -> Commit {
        guard !isTyping, let shown = status.shown, let seen = shown.board.openComment(number) else { return .nothing }
        return making(BoardEdit(kind: .comment(.taking(seen)), folder: shown.folderID))
    }

    // MARK: - What waits for what is typed

    /// Has the window go to `destination` once what is typed is written, in place of where it was to go before, and commits
    /// that. With nothing typed there is nothing to write, and `takeDestination` gives it at once.
    public mutating func go(to destination: Destination) -> Commit {
        isLeaving = false
        self.destination = destination
        return commit()
    }

    /// The person has the window go elsewhere, and the numbers of a mark or of pictures are written first. Either `go` follows, or
    /// `dropDestination` where they are refused.
    public mutating func leave() { isLeaving = true }

    /// Whether a sheet asked for from outside can show: not while something is typed, nor between those numbers and where the person goes.
    public var answersRequests: Bool { !isTyping && !isLeaving }

    /// Has the window go nowhere once what is typed is written: something asked for since goes before it.
    public mutating func dropDestination() {
        isLeaving = false
        destination = nil
    }

    /// Where the window goes now, once: nil while something is typed, and when it was asked to go nowhere.
    public mutating func takeDestination() -> Destination? {
        guard !isTyping else { return nil }
        defer { destination = nil }
        return destination
    }

    /// The button went down in the window. A press beside what is typed commits it and is not to reach what is there, nor is what
    /// follows it until the button is up: true for one. It `passes` on what is typed, and on what goes on working meanwhile.
    public mutating func press(passes: Bool) -> Bool {
        isPressedBeside = isTyping && !passes
        return isPressedBeside
    }

    /// Whether what the mouse does now belongs to a press beside what is typed.
    public var takesMouse: Bool { isPressedBeside }

    /// The button came up. True when that press began beside what is typed.
    public mutating func release() -> Bool {
        defer { isPressedBeside = false }
        return isPressedBeside
    }

    // MARK: - Deleting

    /// Pictures or a round to delete, as they were when the person asked for it.
    public struct Deletion: Equatable, Sendable {
        /// What is asked before anything goes; nil when they go at once.
        public let question: String?
        fileprivate let edit: BoardEdit
    }

    /// What deleting what `selection` has selected on the sheet `status` shows is: the pictures or the round, with the marks and the
    /// Open comments on them. A round, several pictures, a picture with a mark or an Open comment on it and the last one on the
    /// sheet are asked about first. Nil with nothing selected and while something is typed.
    public func deletion(of selection: BoardSelection, in status: BoardStatus) -> Deletion? {
        guard !isTyping, let shown = status.shown, let sheet = status.shownSheet else { return nil }
        let round = selection.round.flatMap { round in sheet.rounds.first { $0.id == round } }
        let ids = Set(round?.panels.map(\.id) ?? selection.pictures)
        guard let pieces = SheetPieces(ids, of: sheet)?.withComments(of: shown.board) else { return nil }
        let isAsked = round != nil || pieces.needQuestion(on: sheet)
        let question = [pieces.question, CommentList(of: shown.board).deletion(of: ids)].compactMap(\.self).joined(separator: " ")
        return Deletion(
            question: isAsked ? question : nil,
            edit: BoardEdit(kind: .deletion(pieces, isConfirmed: isAsked, selected: selection.kept), folder: shown.folderID))
    }

    /// Makes `deletion`, its question answered when it has one.
    public func make(_ deletion: Deletion) -> Commit { making(deletion.edit) }

    /// `edit`, unless nothing is written now.
    private func making(_ edit: BoardEdit) -> Commit {
        refusal(of: edit).map(Commit.refused) ?? .write(edit)
    }

    /// One stroke, replacement or removal on the sheet and in the folder seen at the start of the edit.
    public func mark(
        _ change: MarkChange, in folder: FileID, before: BoardSelection.Kept = .init(), after: BoardSelection.Kept = .init()
    ) -> Commit {
        guard typed == nil else { return .nothing }
        return making(BoardEdit(kind: .mark(change, before: before, after: after), folder: folder))
    }

    /// One gesture on the pictures in the folder shown at the press. An idle gesture has no change.
    public func make(
        _ change: PictureChange?, in folder: FileID, before: BoardSelection.Kept = .init(), after: BoardSelection.Kept = .init()
    ) -> Commit {
        guard !isTyping, let change else { return .nothing }
        return making(BoardEdit(kind: .picture(change, before: before, after: after), folder: folder))
    }

    // MARK: - Moving

    /// Pictures or a round to move, on the board in `folder` as the window showed it when the person took hold of them or chose
    /// where they go.
    public struct Move: Equatable, Sendable {
        let move: SheetMove
        let folder: FileID
        /// What was selected then.
        let selected: BoardSelection.Kept
    }

    /// Whether pictures and rounds are put elsewhere now: not while something is typed, nor until a reading tells what came of the
    /// last edit.
    public var arranges: Bool { !isTyping && doubt == nil }

    /// Makes `move`. Nothing while something is typed.
    public func make(_ move: Move) -> Commit {
        guard !isTyping else { return .nothing }
        return making(BoardEdit(kind: .move(move.move, selected: move.selected), folder: move.folder))
    }

    // MARK: - The label of a round made of pictures

    /// The round made of the pictures selected, for its label to be typed, once: when its write is done and `status`, read since,
    /// shows it, whichever comes first. Nil when another sheet shows by then, or something else is selected than was as the round
    /// was asked for: `selected` is what is selected now. Nil too, for good, when something is typed by then, or the keyboard is
    /// `inComments`.
    public mutating func takeRoundToName(in status: BoardStatus, selected: BoardSelection.Kept, inComments: Bool = false) -> RoundID? {
        guard let unnamed, let shown = status.shown else { return nil }
        guard !isTyping, !inComments else {
            self.unnamed = nil
            return nil
        }
        let isWanted = shown.folderID == unnamed.folder && status.shownSheet?.id == unnamed.sheet && selected == unnamed.selected
        guard isWanted, status.shownSheet?.has(.round(unnamed.id)) == true else {
            // One gone again by the revision that made it, or a later one, comes no more.
            if !isWanted || shown.board.revision >= unnamed.revision { self.unnamed = nil }
            return nil
        }
        self.unnamed = nil
        return unnamed.id
    }

    // MARK: - Repacking

    /// Other columns for a round, on the board in `folder` as the window showed it when the person asked for them.
    public struct Repack: Equatable, Sendable {
        let change: ColumnsChange
        /// The sheet the round is on.
        let seen: BoardSheet
        let folder: FileID
        /// What was selected then.
        let selected: BoardSelection.Kept
    }

    /// Makes `repack`. Nothing while something is typed.
    public func make(_ repack: Repack) -> Commit {
        guard !isTyping else { return .nothing }
        return making(BoardEdit(kind: .repack(repack.change, on: repack.seen, selected: repack.selected), folder: repack.folder))
    }

    // MARK: - Undoing

    /// The edit that takes back the last one made, or makes the last one undone again, on whichever sheet that is. Nothing
    /// while something is typed, and when there is none.
    public func step(_ step: HistoryStep, in status: BoardStatus) -> Commit {
        guard !isTyping, let folder = status.shown?.folderID, let entry = history.next(step) else { return .nothing }
        return making(BoardEdit(kind: .step(step, entry), folder: folder))
    }

    /// Forgets `entry`, which the board no longer lets `step` be done for.
    public mutating func skip(_ step: HistoryStep, of entry: EditHistory.Entry) {
        history.skip(step, of: entry)
    }

    // MARK: - What happens meanwhile

    /// The window read its board, and shows `status`. What is typed and nobody changed goes with what it is for.
    public mutating func read(_ status: BoardStatus) {
        guard let shown = status.shown else { return }
        history.read(shown.folderID)
        history.seal(by: shown.board)
        let sheets = shown.board.sheets
        // A reading that failed left an earlier board on screen, which tells nothing.
        let isTold = status.problem == nil
        if isTold, let doubt, doubt.isReread || shown.board.revision > doubt.revision || shown.folderID != doubt.folder {
            self.doubt = nil
            defer {
                if case .edit(let edit) = doubt.what, noteWrite?.kind == edit.kind { noteWrite = nil }
            }
            if shown.folderID == doubt.folder, doubt.change?.isMade(on: shown.board) == true {
                switch doubt.what {
                case .edit(let edit): landed(edit)
                case .images(let pieces): dropped(pieces, in: status)
                case .send: break
                }
            }
        }
        let isThere = switch typed {
        case .label(let edit) where edit.label == edit.from:
            shown.folderID == edit.folder && sheets.contains { $0.id == edit.sheet && $0.has(edit.object) }
        case .comment(let draft) where draft.isAsSeen:
            shown.folderID == draft.folder
                && (draft.seen.map { shown.board.openComment($0.item.number) != nil } ?? sheets.contains { $0.has(.picture(draft.picture)) })
        case .label, .comment, nil: true
        }
        // What is being written stays.
        if !isThere { cancel() }
        // Nor is there anything to point at once the picture is on another sheet.
        if isAiming, let picture = comment?.picture, status.shownSheet?.has(.picture(picture)) != true { giveUpAim() }
    }

    /// The board is read again from the start.
    public mutating func reread() {
        doubt?.isReread = true
    }

    /// Whether nothing is written until a reading tells what came of the last edit.
    public var isInDoubt: Bool { doubt != nil }

    /// Why no images are added to the saved board of the window now, and no comments sent; nil when they are.
    public var refusesImages: WindowNews? {
        switch doubt?.what {
        case .edit(let edit): edit.news(of: .mayHaveLanded)
        case .images: .mayHavePut
        case .send: .notSent(.mayHaveLanded)
        case nil: nil
        }
    }

    /// Why `edit` is not written now; nil when it is.
    private func refusal(of edit: BoardEdit) -> WindowNews? {
        switch doubt?.what {
        case .edit, .images: edit.news(of: .mayHaveLanded)
        case .send: .notSent(.mayHaveLanded)
        case nil: nil
        }
    }

    /// What came of a Send of the comments on the board in the window that shows `status`.
    public mutating func sent(_ outcome: Result<SentBoard, EditRefusal>, in status: BoardStatus) {
        guard case .failure(.mayHaveLanded) = outcome, let shown = status.shown else { return }
        doubt = Doubt(what: .send, folder: shown.folderID, revision: shown.board.revision)
    }

    /// What came of `edit`, one of those asked for here, in the window that shows `status`. A label or a comment refused is typed
    /// on, and the window goes nowhere for it.
    public mutating func ended(_ edit: BoardEdit, _ outcome: Result<WrittenBoard, EditRefusal>, in status: BoardStatus) {
        switch outcome {
        case .success(let written):
            landed(edit)
            if case .move(let move, let selected) = edit.kind, let round = move.ownRound {
                unnamed = UnnamedRound(
                    id: round, sheet: edit.change.sheet, folder: edit.folder, revision: written.snapshot.board.revision, selected: selected)
            }
        case .failure(let refusal):
            if noteWrite?.kind == edit.kind {
                destination = nil
                if refusal != .mayHaveLanded || status.board == nil { noteWrite = nil }
            }
            switch edit.kind {
            case .label, .comment(.putting), .comment(.changing):
                typed?.isWriting = false
                destination = nil
            case .comment(.taking), .deletion, .move, .repack, .picture, .mark, .step: break
            }
            if refusal == .mayHaveLanded, let revision = status.board?.revision {
                doubt = Doubt(what: .edit(edit), folder: edit.folder, revision: revision)
            }
        }
    }

    /// Images dropped on the window that shows `status` were put on its board as `pieces`. Undone, nothing is selected, and made
    /// again, the round is.
    public mutating func dropped(_ pieces: SheetPieces, in status: BoardStatus) {
        history.record(.putting(pieces), before: .init(), after: .init(pieces.round.map(BoardObject.round)), in: status.shown?.folderID)
    }

    /// What came of images dropped on the window that shows `status`, for the board in `folder`. They are no edit of the
    /// board shown once that is in another one.
    public mutating func added(_ outcome: RoundOutcome, in folder: FileID, status: BoardStatus) {
        guard let shown = status.shown, shown.folderID == folder else { return }
        switch outcome {
        case .added(let pieces, _, _): dropped(pieces, in: status)
        case .mayHaveLanded(let pieces): doubt = Doubt(what: .images(pieces), folder: folder, revision: shown.board.revision)
        case .refused: break
        }
    }

    /// `edit` is on the board.
    private mutating func landed(_ edit: BoardEdit) {
        switch edit.kind {
        case .label(let change):
            history.record(edit.change, before: .init(change.object), after: .init(change.object), in: edit.folder)
            guard case .label(var typing) = typed, typing.object == change.object, typing.sheet == change.sheet else { return }
            // More can have been typed while it was not known whether this is on the board.
            typing.from = change.to
            typed = typing.label == change.to ? nil : .label(typing)
        case .comment(let change):
            let comment = change.comment
            let picture = BoardSelection.Kept(.picture(comment.item.panel))
            history.record(edit.change, before: picture, after: picture, in: edit.folder)
            if case .taking = change { return }
            guard case .comment(var draft) = typed, draft.picture == comment.item.panel,
                  draft.seen.map({ $0.item.number == comment.item.number }) ?? true
            else { return }
            // As with a label.
            draft.seen = comment
            typed = draft.isAsSeen ? nil : .comment(draft)
        case .deletion(_, _, let selected):
            history.record(edit.change, before: selected, after: .init(), in: edit.folder)
        case .move(let move, let selected):
            let after = switch move.way {
            case .within(.gather(_, let round, _, _)): BoardSelection.Kept(.round(round))
            case .within: selected
            // What went to another sheet is not selected there.
            case .away: BoardSelection.Kept()
            }
            history.record(edit.change, before: selected, after: after, in: edit.folder)
        case .repack(_, _, let selected):
            history.record(edit.change, before: selected, after: selected, in: edit.folder)
        case .picture(_, let before, let after):
            history.record(edit.change, before: before, after: after, in: edit.folder)
        case .mark(_, let before, let after):
            var selected = after
            if noteWrite?.kind == edit.kind && noteWrite?.folder == edit.folder {
                if let actual = edit.madeMark, let id = actual.to?.id {
                    selected = BoardSelection.Kept(mark: id, on: actual.sheet, in: edit.folder)
                }
                noteWrite = nil
                note = nil
            }
            history.record(edit.change, before: before, after: selected, in: edit.folder)
        case .step(let step, let entry):
            history.take(step, of: entry, made: edit.madeMark)
        }
    }
}

extension SheetPieces {
    /// Asks whether to delete them.
    fileprivate var question: String {
        func count(_ number: Int, _ one: String) -> String { number == 1 ? "1 \(one)" : "\(number) \(one)s" }
        return "Delete \(count(pictureCount, "picture"))\(markCount == 0 ? "" : " and \(count(markCount, "attached mark"))")?"
    }
}
