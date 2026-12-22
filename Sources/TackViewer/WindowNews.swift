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
    /// Export as PNG… made no PNG of the board, for this reason.
    case notExported(reason: String)
    /// Share… shared no PNG of the board, for this reason.
    case notShared(reason: String)

    /// What the window says; nil when there is nothing left to say.
    public var message: String? {
        switch self {
        case .notOpened(let refusal): refusal.message
        case .added(let warnings): warnings.isEmpty ? nil : "Images added. Some previews couldn’t be saved."
        case .notAdded(let error, .notCommitted): "Couldn’t add the images. \(sentence(error.message)) No round was added."
        case .notAdded(let error, .committed): "The images were added, but an error followed. \(sentence(error.message))"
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
        }
    }

    /// What the window offers beside `message`, in order.
    public var offers: [NewsOffer] {
        switch self {
        case .notAdded(_, .notCommitted): [.addAgain]
        case .notReopened(let saved, _): [.reveal(saved.board), .retry]
        case .notSaved(.otherVolume): [.saveAs]
        case .notOpened, .added, .notAdded, .busy, .deciding, .saved, .notSaved, .notTrashed, .copied, .notCopied, .folderNotChecked,
             .quitting, .notExported, .notShared: []
        }
    }

    /// The paths and the system's or Tack's errors behind `message`, or nil when it names them all.
    public var details: String? {
        switch self {
        case .notOpened(.notReopened(let refusal)): refusal.details
        case .added(let warnings) where !warnings.isEmpty:
            warnings.map { "\($0.image.path): \($0.error.message)" }.joined(separator: "\n")
        case .notAdded(_, .unreadable(let error)): "What its record says can’t be read: \(sentence(error.message))"
        case .notAdded(_, .recordNamesOther(nil)): "Its record names no round as the last begun on it."
        case .notAdded(_, .recordNamesOther(.committed(let round)?)), .notAdded(_, .recordNamesOther(.notCommitted(let round)?)):
            "Its record names another round as the last begun on it: \(round.rawValue)."
        case .notSaved(let failure), .notCopied(let failure): failure.path
        case .folderNotChecked(_, let error): sentence(error.message)
        case .notTrashed(.notMoved(let path, _)): path
        case .copied(let copied): copied.board.filePath
        case .notReopened(let saved, _): saved.folderLeft.map { "The temporary folder stays: \(sentence($0.message))" }
        case .notOpened, .added, .notAdded, .busy, .deciding, .saved, .notTrashed, .quitting, .notExported, .notShared: nil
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

    public var title: String {
        switch self {
        case .addAgain: "Add Again"
        case .saveAs: "Save As…"
        case .reveal: "Reveal in Finder"
        case .retry: "Retry"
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
            case .draft: self.init(text: "Add as New Round", takes: true)
            case .savedBoard: self.init(text: DropRefusal.savedReadOnly.message, takes: false)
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
        case .savedReadOnly: "This board is saved. Use New Board and drop the images there to start a temporary board."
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
        case .filesOnly, .oneBoardOnly, .savedReadOnly, .notATemporaryBoard, .temporaryBoard, .emptyTemporaryBoard,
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
        case .leftBehind(let error, let folder, let leftover): "\(error.message); \(folder) stays: \(leftover.message)"
        }
    }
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
    "‘\(URL(filePath: path).lastPathComponent)’"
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
             .notExported, .notShared: .failure
        case .added(let warnings): warnings.isEmpty ? .notice : .failure
        case .saved(let saved): saved.folderLeft == nil ? .notice : .failure
        case .copied(let copied): copied.warnings.isEmpty ? .notice : .failure
        case .busy, .deciding, .quitting: .notice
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

    /// How many images a drop of `offer` would put on a board: none for a drag refused, or for a board to open.
    public func images(in offer: [OfferedItem]) -> Int {
        guard takes, case .url(let first)? = offer.first, first.pathExtension != BoardFolder.fileExtension else { return 0 }
        return offer.count
    }
}
