import Darwin
import Foundation
import TackCore

/// What a window says came of what was asked from it, or of work on its board.
public enum WindowNews: Equatable, Sendable {
    /// The temporary board asked for did not open.
    case notOpened(OpeningRefusal)
    /// Images were added as a round, and these thumbnail files could not be written.
    case added([ThumbnailWarning])
    /// Images were not added, for the store's reason, or may not have been: the verdict read as the add failed
    /// says which.
    case notAdded(DraftStoreError, DropCommit)
    /// A write of this kind runs on the window's temporary board: another does not start.
    case busy(DraftWork.Kind)
    /// "Save this temporary board?" is open on the window's temporary board: no write starts.
    case deciding
    /// The board was saved: the window is the saved board's.
    case saved(DraftSaved)
    /// The board was saved, and cannot be read where it is now: the window is the saved board's.
    case notReopened(DraftSaved, TackError)
    /// The board was not saved, and stays temporary, as it was.
    case notSaved(SaveFailure)
    /// The board was not moved to the Trash, and stays temporary, as it was.
    case notTrashed(TrashFailure)
    /// A copy of the board was made.
    case copied(BoardCopied)
    /// No copy of the board was made.
    case notCopied(SaveFailure)
    /// The folder chosen to save or copy the board in could not be checked at this destination: neither starts.
    case folderNotChecked(destination: URL, DraftStoreError)
    /// The app waits to quit: no copy starts.
    case quitting
    /// Export… or Export Selection… made no PNG of the board, for this reason.
    case notExported(reason: String)
    /// Share… shared no PNG of the board, for this reason.
    case notShared(reason: String)
    /// A sheet was made or renamed by hand, which its tab shows.
    case sheetChanged
    /// The plus beside the tabs made no sheet, for this reason.
    case sheetNotMade(SheetRefusal)
    /// The sheet of this name was not given the one typed for it, for this reason.
    case notRenamed(SheetName, to: String, SheetRefusal)
    /// What is on a sheet was edited by hand, which the board shows.
    case edited
    /// A label typed holds a line break or a control character.
    case labelNotOneLine
    /// The words typed over an Open comment are blank.
    case commentBlank
    /// The words typed for a comment have so many bytes more than one holds.
    case commentTooLong(by: Int)
    /// The picture of a comment typed has no pixel like the one typed for its pin.
    case notAPixel(PinEntry.Failure)
    /// A press missed the picture the person is to point at for the pin of a comment, which says what to do.
    case pinMissed(String)
    /// A press or a drag with a drawing tool made no mark, which says why or what to do.
    case notDrawn(String)
    /// This edit was not made, or may not have been, for this reason.
    case notEdited(BoardEdit, EditRefusal)
    /// The Open comments were not sent, or may have been, for this reason.
    case notSent(EditRefusal)
    /// The clipboard did not take this batch of comments.
    case batchNotCopied(Int64)
    /// Images were not added to a saved board, for this reason.
    case notPut(RoundRefusal)
    /// Images may have been added to a saved board.
    case mayHavePut
    /// Nothing was pasted, for this reason.
    case notPasted(PasteRefusal)

    /// What the window says; nil when there is nothing left to say.
    public var message: String? {
        switch self {
        case .notOpened(let refusal): refusal.message
        case .added(let warnings): warnings.isEmpty ? nil : "Images added. Some previews couldn’t be saved."
        case .notAdded(let error, .notCommitted): "Couldn’t add the images. \(sentence(error.message)) No round was added."
        case .notAdded(_, .committed): "The images were added, but an error followed."
        case .notAdded(_, .mayHaveBeenRemoved): LastDrop.mayHaveBeenRemovedMessage
        case .notAdded(let error, .recordNamesOther), .notAdded(let error, .unreadable):
            "Couldn’t add the images. \(sentence(error.message)) Whether a round was added is not known: look at the board before you add them again."
        case .busy(let kind): "\(kind.underWay). Try again when it finishes."
        case .deciding: "Answer “Save this temporary board?” first."
        case .saved(let saved):
            saved.folderLeft.map { "Board saved at \(saved.board.filePath). Its temporary folder stays: \(sentence($0.message))" }
        case .notReopened(let saved, let error):
            "Board saved at \(saved.board.filePath) but couldn’t reopen it. \(sentence(error.message))"
        case .notSaved(.otherVolume): "This location is on another disk. Save a copy here or choose a location on this disk."
        case .notSaved(let failure): "Couldn’t save the board. \(failure.reason)"
        case .notTrashed(.refused(let error)): "Couldn’t move the board to the Trash. \(sentence(error.message))"
        case .notTrashed(.notMoved(_, let reason)): "Couldn’t move the board to the Trash. \(sentence(reason))"
        case .copied(let copied):
            (["Copy saved as \(quoted(copied.board.filePath)). The original stays open. Later changes won’t be shared."] + copied.warnings)
                .joined(separator: " ")
        case .notCopied(let failure): "Couldn’t save a copy. \(failure.reason)"
        case .folderNotChecked(let destination, _):
            "Tack couldn’t check the save folder at \(destination.deletingLastPathComponent().filePath). Choose a folder again."
        case .quitting: "Tack is about to quit. Cancel that to save a copy."
        case .notExported(let reason): "Couldn’t export the board. \(sentence(reason))"
        case .notShared(let reason): "Couldn’t share the board. \(sentence(reason))"
        case .sheetChanged: nil
        case .sheetNotMade(let refusal): "Couldn’t make a sheet. \(refusal.reason)"
        case .edited: nil
        case .labelNotOneLine: "Use one line of text."
        case .commentBlank: "A comment can’t be blank. Press Escape to keep the one there was."
        case .commentTooLong(let excess):
            "Too long by \(excess) \(excess == 1 ? "byte" : "bytes"). A comment holds \(Comment.longest) bytes."
        case .notAPixel(let failure): failure.message
        case .pinMissed(let advice), .notDrawn(let advice): advice
        case .notEdited(let edit, let refusal): edit.message(of: refusal)
        case .notSent(.mayHaveLanded): "The comments may have been sent. Reload before trying again."
        case .notSent(let refusal) where refusal.isConflict: "The comments changed. Review them again."
        case .notSent(let refusal): "Couldn’t send the comments. \(refusal.reason)"
        case .batchNotCopied(let number): "Couldn’t copy batch \(number). Try again."
        case .notPut(let refusal): "Couldn’t add the images. \(refusal.reason) No round was added."
        case .mayHavePut: "The images may have been added. Reload before trying again."
        case .notPasted(let refusal): "Couldn’t paste. \(refusal.reason)"
        case .notRenamed(let name, to: let typed, let refusal):
            "Couldn’t rename \(inQuotes(name.rawValue))\(typed == name.rawValue || typed.allSatisfy(\.isWhitespace) ? "" : " to \(inQuotes(typed))"). \(refusal.reason)"
        }
    }

    /// What the window offers beside `message`, in order.
    public var offers: [NewsOffer] {
        switch self {
        case .notAdded(_, .notCommitted): [.addAgain]
        case .notReopened(let saved, _): [.reveal(saved.board), .retry]
        case .notSaved(.otherVolume): [.saveAs]
        case .notEdited(let edit, let refusal): edit.offers(after: refusal)
        case .mayHavePut, .notSent(.mayHaveLanded): [.reload]
        case .notOpened, .added, .notAdded, .busy, .deciding, .saved, .notSaved, .notTrashed, .copied, .notCopied, .folderNotChecked,
             .quitting, .notExported, .notShared, .sheetChanged, .sheetNotMade, .notRenamed, .edited, .labelNotOneLine, .commentBlank,
             .commentTooLong, .notAPixel, .pinMissed, .notDrawn, .notSent, .batchNotCopied, .notPut, .notPasted: []
        }
    }

    /// The paths and the system's or Tack's errors behind `message`, or nil when it names them all.
    public var details: String? {
        switch self {
        case .notOpened(.notReopened(let refusal)): refusal.details
        case .added(let warnings) where !warnings.isEmpty:
            warnings.map { "\($0.image.path): \($0.error.message)" }.joined(separator: "\n")
        case .notAdded(.notAddedAgain, .mayHaveBeenRemoved): nil
        case .notAdded(let error, .committed), .notAdded(let error, .mayHaveBeenRemoved): sentence(error.message)
        case .notAdded(_, .unreadable(let error)): "What its record says can’t be read: \(sentence(error.message))"
        case .notAdded(_, .recordNamesOther(nil)): "Its record names no round as the last begun on it."
        case .notAdded(_, .recordNamesOther(.committed(let round)?)), .notAdded(_, .recordNamesOther(.notCommitted(let round)?)),
             .notAdded(_, .recordNamesOther(.mayHaveBeenRemoved(let round)?)):
            "Its record names another round as the last begun on it: \(round.rawValue)."
        case .notSaved(let failure), .notCopied(let failure): failure.path
        case .folderNotChecked(_, let error): sentence(error.message)
        case .notTrashed(.notMoved(let path, _)): path
        case .copied(let copied): copied.board.filePath
        case .notReopened(let saved, _): saved.folderLeft.map { "The temporary folder stays: \(sentence($0.message))" }
        case .notOpened, .added, .notAdded, .busy, .deciding, .saved, .notTrashed, .quitting, .notExported, .notShared, .sheetChanged,
             .sheetNotMade, .notRenamed, .edited, .labelNotOneLine, .commentBlank, .commentTooLong, .notAPixel, .pinMissed,
             .notDrawn, .notEdited, .notSent, .batchNotCopied, .notPut, .mayHavePut, .notPasted: nil
        }
    }
}

/// What a window offers to do beside what it says.
public enum NewsOffer: Equatable, Sendable {
    /// Add the drop that was not added again.
    case addAgain
    /// Copy the board to a place chosen then.
    case saveAs
    /// Show the board at this URL in the Finder.
    case reveal(URL)
    /// Read the window's board again.
    case retry
    /// Read the window's board again before anything else is edited on it.
    case reload
    /// Leave the edits to undo and to make again as they are.
    case cancel
    /// Forget this edit, which can no longer be undone or made again.
    case skip(HistoryStep, EditHistory.Entry)

    public var title: String {
        switch self {
        case .addAgain: "Add Again"
        case .saveAs: "Save As…"
        case .reveal: "Reveal in Finder"
        case .retry: "Retry"
        case .reload: "Reload"
        case .cancel: "Cancel"
        case .skip: "Skip"
        }
    }
}

extension SaveFailure {
    /// Why nothing was made at the place chosen, and what to do about it.
    fileprivate var reason: String {
        switch self {
        case .collision(let path): "\(quoted(path)) exists already. Choose another name or place."
        case .unsafePlacement(let destination, let container):
            "\(quoted(destination)) would be inside \(quoted(container)), where no board goes. Choose another place."
        case .otherVolume: "The place chosen is on another disk."
        case .emptyBoard: "Nothing was ever added to it."
        case .failed(let error): sentence(error.message)
        }
    }

    /// The path `reason` names by its last name alone, or nil.
    fileprivate var path: String? {
        switch self {
        case .collision(let path), .unsafePlacement(let path, _), .otherVolume(let path): path
        case .emptyBoard, .failed: nil
        }
    }
}

extension SheetRefusal {
    /// Why the board's sheets are as they were, and what to do about it.
    fileprivate var reason: String {
        switch self {
        case .anotherBoard: "Another board is at its path now."
        case .quitting: "Tack is about to quit."
        case .failed(.invalidSheetName(let text)):
            text.allSatisfy(\.isWhitespace)
                ? "A sheet’s name can’t be blank."
                : "A sheet’s name can’t start or end with a space, or hold a line break or a control character."
        case .failed(.duplicateSheet): "Another sheet has that name."
        case .failed(.sheetRenamed(_, let found, _)):
            "Meanwhile it was renamed \(inQuotes(found.rawValue)), and keeps that name until you rename it again."
        case .failed(.sheetIDNotFound): "It is no longer on the board."
        case .failed(let error): sentence(error.message)
        }
    }
}

extension BoardEdit {
    /// What the window says once the edit was refused for `refusal`: of a conflict what to do about it, and of anything else
    /// the reason.
    fileprivate func message(of refusal: EditRefusal) -> String {
        switch (kind, refusal) {
        case (_, .mayHaveLanded): "The edit may have landed. Reload before trying again."
        case (.step(.undo, _), _) where refusal.isConflict: "Can’t undo because the board changed."
        case (.step(.redo, _), _) where refusal.isConflict: "Can’t redo because the board changed."
        case (.deletion, .failed(.comments(.changed, _))), (.deletion, .failed(.openComments)): "The comments changed. Review them again."
        case (.deletion, _) where refusal.isConflict: "The pictures or marks changed. Review them again."
        case (.deletion, _): "Couldn’t delete. \(refusal.reason)"
        case (.move(let move, _), .failed(let error)) where move.isOffElsewhere(error): "That sheet changed. Choose it again."
        case (.move(let move, _), .failed(.orderChanged)) where move.ownRound != nil: "The order changed. Make the round again."
        case (.move(let move, _), _) where move.ownRound != nil && refusal.isConflict: "The pictures or marks changed. Make the round again."
        case (.move(let move, _), _) where move.ownRound != nil: "Couldn’t make the round. \(refusal.reason)"
        case (.move, .failed(.orderChanged)): "The order changed. Move again."
        case (.repack, _) where refusal.isConflict: "The round changed. Repack it again."
        case (.repack, _): "Couldn’t repack. \(refusal.reason)"
        case (.move, _) where refusal.isConflict: "The pictures or marks changed. Review them again."
        case (.move, _): "Couldn’t move. \(refusal.reason)"
        case (.label, .failed(.labelChanged)): "The label changed. Copy your text or press Escape."
        case (.label, _) where refusal.isConflict, (.picture, _) where refusal.isConflict:
            HeldPictures.changed
        case (.picture, _): refusal.reason
        case (.comment(.putting), .failed(.comments(.missingPicture, _))): "The picture is gone. Copy your text or press Escape."
        case (.comment(.putting), .failed(.comments(.tooManyOpen, _))): "100 comments wait to be sent already. Send them first."
        case (.comment(.putting), _) where refusal.isConflict: "The picture changed. Copy your text or press Escape."
        case (.comment(.changing), _) where refusal.isConflict: "The comment changed. Copy your text or press Escape."
        case (.comment(.taking), _) where refusal.isConflict: "The comment changed. Review it again."
        case (.comment(.putting), _): "Couldn’t add the comment. \(refusal.reason)"
        case (.comment(.changing), _): "Couldn’t change the comment. \(refusal.reason)"
        case (.comment(.taking), _): "Couldn’t remove the comment. \(refusal.reason)"
        case (.mark, _) where refusal.isConflict: "The picture or mark changed. Review it again."
        case (.mark(let change, _, _), _):
            "Couldn’t \(change.from == nil ? "add" : change.to == nil ? "remove" : "change") the mark. \(refusal.reason)"
        case (.step(.undo, _), _): "Couldn’t undo. \(refusal.reason)"
        case (.step(.redo, _), _): "Couldn’t redo. \(refusal.reason)"
        case (.label, _): "Couldn’t change the label. \(refusal.reason)"
        }
    }

    fileprivate func offers(after refusal: EditRefusal) -> [NewsOffer] {
        if refusal == .mayHaveLanded { return [.reload] }
        guard case .step(let step, let entry) = kind, refusal.isConflict else { return [] }
        return [.cancel, .skip(step, entry)]
    }
}

extension WindowNews {
    /// Whether it is about what is typed of a comment, and goes beside that.
    public var isOfTypedComment: Bool {
        switch self {
        case .commentBlank, .commentTooLong, .notAPixel: true
        case .notEdited(let edit, let refusal): edit.isOfTypedComment && offers.isEmpty && refusal != .mayHaveLanded
        default: false
        }
    }
}

extension SheetMove {
    /// Whether `error` says that the sheet the move goes to is gone or has another name.
    fileprivate func isOffElsewhere(_ error: TackError) -> Bool {
        guard case .away(_, let target, _) = way else { return false }
        return switch error {
        case .sheetRenamed: true
        case .sheetIDNotFound(let id, _): id == target.id
        default: false
        }
    }
}

extension EditRefusal {
    /// Why the board is as it was.
    fileprivate var reason: String {
        switch self {
        case .quitting: "Tack is about to quit."
        case .busy: "Tack is still at work on the board."
        case .failed(let error): sentence(error.message)
        case .anotherBoard, .mayHaveLanded: preconditionFailure("what a window says of \(self) gives no reason")
        }
    }
}

extension RoundRefusal {
    /// Why the board is as it was.
    fileprivate var reason: String {
        switch self {
        case .anotherBoard: "Another board is at its path now."
        case .quitting: "Tack is about to quit."
        case .failed(.sheetIDNotFound): "The sheet is no longer on the board."
        case .failed(let error): sentence(error.message)
        }
    }
}

extension PasteRefusal {
    /// Why nothing came of the paste, and what to do about it.
    fileprivate var reason: String {
        switch self {
        case .clipboardChanged: "The clipboard changed meanwhile. Paste again."
        case .noBytes: "The clipboard no longer holds the image. Copy it again."
        case .image(.notAnImage): "The clipboard holds no image Tack can read."
        case .image(.tooLarge(let width, let height)):
            "The image is \(width)x\(height) px; each side must be at most \(PixelSize.maxSide) px."
        case .image(.cutShort): "The image is cut short. Copy it again."
        case .image(.notEncoded): "The image can’t be made a PNG."
        case .failed(let reason): sentence(reason)
        }
    }
}

extension BoardCopied {
    /// What went wrong once the copy was made: it stands.
    var warnings: [String] {
        [
            flushFailed.map { "It may not survive a power loss: \(sentence($0.message))" },
            stagingLeft.map { "Part of the work to make it is left: \(sentence($0.message))" },
        ].compactMap(\.self)
    }
}

extension DraftWork.Kind {
    fileprivate var underWay: String {
        switch self {
        case .adding: "Still adding images"
        case .saving: "Still saving"
        case .copying: "Still saving a copy"
        case .trashing: "Still moving the board to the Trash"
        }
    }
}

extension OpeningRefusal {
    /// Why no temporary board opened.
    var message: String {
        switch self {
        case .notMade(let error): "Couldn’t start a temporary board. \(sentence(error.message))"
        case .notReopened(let refusal): refusal.message
        case .busy: DraftRequest.busyMessage
        case .retired(_, .saved(let board)): "This temporary board was saved at \(board.filePath)."
        case .retired(_, .trashed): "This temporary board was moved to the Trash."
        case .quitting: "Tack is about to quit, so it opens no temporary board."
        }
    }
}

/// What a drag over a window shows before the drop, told by the names dragged alone: the drop looks at the
/// files, and may refuse what this takes.
public struct DropHint: Equatable, Sendable {
    public let text: String
    /// Whether a drop would be looked at; what it does not take is refused in `text`.
    public let takes: Bool

    init(text: String, takes: Bool) {
        self.text = text
        self.takes = takes
    }

    /// The hint for `offer` over `target`.
    init(_ offer: [OfferedItem], over target: DropTarget) {
        let files = offer.compactMap { item -> URL? in
            guard case .url(let url) = item, url.isFileURL else { return nil }
            return url
        }
        let boards = files.filter { $0.pathExtension == BoardFolder.fileExtension }
        if files.isEmpty || files.count < offer.count {
            self.init(text: DropRefusal.filesOnly.message, takes: false)
        } else if !boards.isEmpty {
            let alone = files.count == 1
            self.init(text: alone ? "Open Board" : DropRefusal.oneBoardOnly.message, takes: alone)
        } else {
            switch target {
            case .blankBoard: self.init(text: "Start Temporary Board", takes: true)
            case .draft, .savedBoard: self.init(text: "Add as New Round", takes: true)
            }
        }
    }
}

extension DraftRequest {
    /// What a window says when another copy of Tack holds the temporary board asked for.
    public static let busyMessage = "This temporary board is open in another copy of Tack."
}

extension DropRefusal {
    /// What the window an offer came from says of why it did nothing, in the design's words: the item
    /// by its name, a temporary board by its path, and the reason.
    public var message: String {
        switch self {
        case .filesOnly: "Drop files from Finder. Save the image to disk first."
        case .oneBoardOnly: "Drop one board by itself, or drop images together."
        case .folder(let path): "Folder \(quoted(path)) can’t be added. Drop image files or one Tack board."
        case .notAnImage(let path): "Couldn’t add \(quoted(path)). It isn’t a regular file. No round was added."
        case .lookup(let path, let errno): "Can’t read \(quoted(path)). \(String(cString: strerror(errno)))."
        case .board(let error): "Can’t open \(error.boardPath.map(quoted) ?? "the board"). \(sentence(error.message))"
        case .noSheetShown: "This window shows no sheet yet. Try again once it does."
        case .notATemporaryBoard(let path): "Can’t open \(path): it is in Tack’s folder of temporary boards, but is not one."
        case .temporaryBoard(let error): "Can’t open this temporary board: \(error.message)."
        case .emptyTemporaryBoard(let path): "Can’t open the temporary board at \(path): nothing was ever added to it."
        case .unrecordedTemporaryBoard(let path):
            "Can’t open the temporary board at \(path): its record names none of the rounds on it, so whose they are is not known."
        }
    }
}

extension DropRefusal {
    /// The path offered and the system's or Tack's error behind `message`, or nil when it names them all.
    public var details: String? {
        switch self {
        case .folder(let path), .notAnImage(let path): path
        case .lookup(let path, let errno): "\(path): \(String(cString: strerror(errno)))"
        case .board(let error): "\(error.code): \(error.message)"
        case .filesOnly, .oneBoardOnly, .noSheetShown, .notATemporaryBoard, .temporaryBoard, .emptyTemporaryBoard,
             .unrecordedTemporaryBoard: nil
        }
    }
}

extension DraftStoreError {
    /// What went wrong, in words that name the paths involved.
    public var message: String {
        switch self {
        case .tack(let error): error.message
        case .inUse(let draft): "the temporary board at \(draft) is open in another copy of Tack"
        case .destinationInside(let destination, let container): "\(destination) is inside \(container), where no board goes"
        case .destinationFolderChanged(let path): "The save folder at \(path) changed. Nothing was saved. Choose the folder again."
        case .copyRefused(let path, let problem): "\(path) \(problem.message)"
        case .otherVolume(_, let destination): "\(destination) is on another disk. Save a copy there, or choose a place on this disk"
        case .notADraft(let folder, let problem): "\(folder) is not a temporary board Tack can use: \(problem.message)"
        case .notAddedAgain(.mayHaveBeenRemoved): LastDrop.mayHaveBeenRemovedMessage
        case .notAddedAgain: "Its record names another round as the last begun on it"
        case .leftBehind(let error, let folder, let leftover): "\(error.message); \(folder) stays: \(leftover.message)"
        }
    }
}

extension LastDrop {
    static let mayHaveBeenRemovedMessage = "The images dropped last may have been removed again. Check the board."
}

extension CopyProblem {
    fileprivate var message: String {
        switch self {
        case .imageMissing: "is missing"
        case .imageNotAFile: "is not a file"
        case .imageAltered(let found): "is not the image the board names: its bytes hash to \(found)"
        case .copyDiffers: "differs from the board, read back before it was put in place"
        case .sourceNotAFolder: "is not a board’s folder"
        case .boardFileNotAFile: "is not a file"
        }
    }
}

extension DraftProblem {
    var message: String {
        switch self {
        case .notAFolder: "it is a link or a file"
        case .recordMissing: "it holds no draft.json"
        case .recordNotAFile: "its draft.json is not a file"
        case .saveUnfinished(let destination): "a save to \(destination) is under way"
        case .saveUnresolved(let destination): "a save to \(destination) did not finish, and its board is neither in its folder nor there"
        case .boardUnreadable(let error): "its board cannot be read: \(error.message)"
        case .unreadable(let error): error.message
        case .recordInvalid(let reason): "its draft.json is invalid: \(reason)"
        case .folderReplaced: "another folder is at its path now"
        case .boardMissing: "it holds no \(DraftStore.boardName)"
        case .boardNotAFolder: "its \(DraftStore.boardName) is not a folder"
        case .boardReplaced: "its \(DraftStore.boardName) is another folder than the one its record names"
        case .boardNotMade: "its first drop stopped before its board was made"
        case .boardRolledBack(let revision, let base): "its board.json went back to revision \(revision), below revision \(base), where its last drop began"
        case .holdsMore(let names): "it holds entries its record does not name: \(names.joined(separator: ", "))"
        }
    }
}

extension Leftover {
    var message: String {
        switch self {
        case .roundCommitted(let revision): "its board holds a round, at revision \(revision), so it is kept to recover"
        case .boardUnreadable(let error): "its board.json cannot be read, so it is kept to recover: \(error.message)"
        case .folderReplaced: "another folder is at its path now, so nothing was removed"
        case .heldElsewhere: "another copy of Tack holds it"
        case .flushFailed(let error): "the board moved, but the move may not survive a power loss: \(error.message)"
        case .recordLeftMoving(let error): "its record still says the board is moving: \(error.message)"
        case .unknownEntries(let names): "it holds entries Tack did not make: \(names.joined(separator: ", "))"
        case .removalFailed(let error): error.message
        case .boardNotAtDestination: "the board could not be found at its destination as the save left it, so its record stays to recover"
        }
    }
}

extension TackError {
    /// The board an error opening or reading one names: its path, or board.json's within it; nil for
    /// an error that names no board.
    fileprivate var boardPath: String? {
        switch self {
        case .boardNotFound(let path), .notABoard(let path, _), .boardNameWithoutExtension(let path): path
        case .malformedBoard(let file, _, _), .unsupportedFormat(let file, _, _): URL(filePath: file).deletingLastPathComponent().filePath
        case .io(_, let path, _), .unsupportedVolume(let path, _): path
        default: nil
        }
    }
}

/// `message` ending as a sentence, with the period it may have already.
func sentence(_ message: String) -> String {
    message.hasSuffix(".") ? message : message + "."
}

/// A path's last name in curly quotes, as the window's words name a file.
func quoted(_ path: String) -> String {
    inQuotes(URL(filePath: path).lastPathComponent)
}

/// `name` in curly quotes. One typed or pasted at length is cut.
private func inQuotes(_ name: String) -> String {
    name.count > 300 ? "‘\(name.prefix(300))…’" : "‘\(name)’"
}

extension WindowNews {
    /// What a piece of news is for the person who asked.
    public enum Kind: Sendable {
        /// Something went wrong: what was asked was refused or failed, or left something behind.
        case failure
        /// Nothing went wrong: it was done, or waits for work under way or a question to end.
        case notice
    }

    public var kind: Kind {
        switch self {
        case .notOpened, .notAdded, .notReopened, .notSaved, .notTrashed, .notCopied, .folderNotChecked,
             .notExported, .notShared, .sheetNotMade, .notRenamed, .labelNotOneLine, .commentBlank, .commentTooLong, .notAPixel,
             .notEdited, .notSent, .batchNotCopied, .notPut, .mayHavePut, .notPasted: .failure
        case .added(let warnings): warnings.isEmpty ? .notice : .failure
        case .saved(let saved): saved.folderLeft == nil ? .notice : .failure
        case .copied(let copied): copied.warnings.isEmpty ? .notice : .failure
        case .busy, .deciding, .quitting, .sheetChanged, .edited, .pinMissed, .notDrawn: .notice
        }
    }
}

/// The first sentence of `message`, without its period, and what follows it. A period inside a quoted name ends none.
public func headline(of message: String) -> (first: String, rest: String) {
    var inName = false
    for index in message.indices {
        switch message[index] {
        case "‘": inName = true
        case "’": inName = false
        case "." where !inName && message[index...].hasPrefix(". "):
            return (String(message[..<index]), String(message[index...].dropFirst(2)))
        default: break
        }
    }
    return (message.hasSuffix(".") ? String(message.dropLast()) : message, "")
}

extension DropHint {
    /// The hint for a drag whose source lets nothing be copied.
    public static let filesOnly = DropHint(text: DropRefusal.filesOnly.message, takes: false)

    /// The hint for images over the window of a saved board that shows no sheet yet.
    public static let noSheetShown = DropHint(text: DropRefusal.noSheetShown.message, takes: false)

    /// The hint for a drag over a window in which a comment is typed.
    public static let commentFirst = DropHint(text: "Finish the comment first.", takes: false)

    /// The hint for a drag over a window in which a crop is being chosen.
    public static let cropFirst = DropHint(text: HeldPictures.cropFirst, takes: false)

    /// The hint for a drag over a window that has a question or a panel open on it.
    public static let answerFirst = DropHint(text: "Answer what this window asks first.", takes: false)

    /// How many images a drop of `offer` would put on a board: none for a drag refused, or for a board to open.
    public func images(in offer: [OfferedItem]) -> Int {
        guard takes, case .url(let first)? = offer.first, first.pathExtension != BoardFolder.fileExtension else { return 0 }
        return offer.count
    }
}
