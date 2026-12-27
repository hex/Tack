import Foundation
import TackCore

/// The board as Send left it, and the batch it made.
public struct SentBoard: Equatable, Sendable {
    public let written: WrittenBoard
    let sent: SentComments
}

/// A Send of the comments a person saw Open on the saved board of a window, to make now. The app makes it off the main thread,
/// then gives what came of it to `AppRouting.sent`.
public final class SendWrite: Equatable, Sendable {
    public let window: WindowID
    private let reviewed: [CommentReview]
    private let folder: FileID
    private let board: URL

    /// `reviewed` are all the Open comments of the board in `folder`, one at least.
    init(_ reviewed: [CommentReview], in folder: FileID, on board: URL, window: WindowID) {
        precondition(!reviewed.isEmpty, "\(window) has no comments to send")
        self.reviewed = reviewed
        self.folder = folder
        self.board = board
        self.window = window
    }

    public static func == (left: SendWrite, right: SendWrite) -> Bool { left === right }

    /// Makes the batch, here: it blocks on the board's files.
    public func perform() -> CompletedSend {
        perform { board, reviewed, folder throws(TackError) in try board.sendComments(reviewed, in: folder) }
    }

    /// The same, where `send` makes the batch of the comments given, on the board given while it is in that folder.
    func perform(_ send: (BoardFolder, [CommentReview], FileID) throws(TackError) -> SentComments?) -> CompletedSend {
        CompletedSend(write: self, outcome: Result { () throws(TackError) in
            let found = try BoardFolder.open(at: board)
            guard let sent = try send(found, reviewed, folder) else {
                preconditionFailure("\(reviewed.count) comments to send, and none sent")
            }
            return SentBoard(
                written: WrittenBoard(snapshot: BoardSnapshot(folder: found, board: sent.board, folderID: folder)), sent: sent)
        }.mapError { EditRefusal($0, at: board, in: folder) })
    }
}

/// A Send and what came of it. Only `SendWrite.perform` makes one.
public struct CompletedSend: Sendable {
    let write: SendWrite
    let outcome: Result<SentBoard, EditRefusal>

    fileprivate init(write: SendWrite, outcome: Result<SentBoard, EditRefusal>) {
        self.write = write
        self.outcome = outcome
    }
}

extension CommentSend {
    /// A batch to put on the clipboard as text.
    public struct Copy: Equatable, Sendable {
        public let batch: Int64
        public let message: String

        public init(batch: Int64, message: String) {
            self.batch = batch
            self.message = message
        }
    }

    /// What came of the Send begun here. Gives the batch to copy, once, when nobody waits for it or who does takes an earlier one.
    public mutating func ended(_ outcome: Result<SentBoard, EditRefusal>) -> Copy? {
        guard case .success(let board) = outcome else {
            cancel()
            return nil
        }
        let sent = board.sent
        guard let batch = sent.board.comments.batches.first(where: { $0.number == sent.batch }) else {
            preconditionFailure("the board lacks the batch \(sent.batch) just sent")
        }
        let (waiter, earlierQueued): (CommentWaiter, Bool) = switch sent.delivery {
        case .waiter: (.waiting, false)
        case .message: sent.isWaitedFor ? (.waiting, true) : (.absent, false)
        case .unknown: (.unknown, false)
        }
        return published(batch, waiter: waiter, earlierQueued: earlierQueued).map { Copy(batch: $0, message: sent.message) }
    }
}

extension BoardSnapshot {
    /// The batch `number` as text to paste, as it was sent, whether it is claimed or not. Nil when the board has no such batch.
    public func message(ofBatch number: Int64) -> String? {
        do throws(CommentRefusal) {
            let output = try CommentsOutput(
                board: folder.path, revision: board.revision, comments: board.comments,
                pictures: CommentTarget.pictures(in: board.sheets))
            return output.wait(batch: number, new: false)?.message
        } catch {
            preconditionFailure("revision \(board.revision) has an Open comment without its picture: \(error)")
        }
    }
}
