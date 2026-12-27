import Foundation

/// Replies to Sent comments across all sheets at one revision of a board.
public struct DoneBatch: Sendable {
    fileprivate let revision: Revision
    fileprivate let replies: [(number: Int64, reply: String?)]

    /// Reads the whole batch and checks its fields before opening the board.
    public static func read(_ input: MarkInput, boardPath: String? = nil) throws(TackError) -> DoneBatch {
        let batch = try BatchEnvelope(reading: input, boardPath: boardPath, origin: Node.Origin.edit)
        guard batch.ops.count <= 100 else {
            throw .invalidEdit(source: batch.source, at: ".ops", problem: "found \(batch.ops.count) replies. Supply 1 to 100.")
        }
        var replies: [(number: Int64, reply: String?)] = []
        var seen: Set<Int64> = []
        for op in batch.ops {
            guard case .object = op.value else {
                throw op.failure("expected an object, found \(op.shownForContainer)", fix: "Supply number and an optional reply.")
            }
            try op.refuseUnknownKeys(allowed: ["number", "reply"])
            let field = try op.field("number", missingFix: "Supply the number of a Sent comment.")
            let number = try field.integer(atLeast: 1, fix: "Use the positive number of a Sent comment.")
            guard seen.insert(number).inserted else {
                throw field.failure("comment \(number) is given twice", fix: "Keep one operation for this comment.")
            }
            var reply: String?
            if let words = try op.optionalField("reply") {
                let text = try words.string()
                guard text.utf8.count <= 512, BoardLabel(text)?.isOneLine ?? true else {
                    throw words.failure("invalid reply", fix: "Use one line of at most 512 UTF-8 bytes without control characters.")
                }
                reply = text
            }
            replies.append((number, reply))
        }
        return DoneBatch(revision: batch.revision, replies: replies)
    }
}

/// The board and revision written, with the comment numbers in the order given.
public struct DoneReceipt: Encodable, Sendable {
    public let board: String
    public let revision: UInt64
    public let done: [Int64]
}

extension BoardFolder {
    /// Marks every comment in the batch Done in one write, leaving queued deliveries in place.
    public func done(_ batch: DoneBatch) throws(TackError) -> DoneReceipt {
        try withHeldBoard { held, _ throws(TackError) in
            let written = try rewriteBoard(in: held.root) { board throws(TackError) -> Board? in
                let comments = try refusing { () throws(CommentRefusal) in
                    try board.comments.finishing(batch.replies, expecting: batch.revision, after: board.revision)
                }
                return board.putting(comments)
            }
            return DoneReceipt(board: path, revision: written.revision.value, done: batch.replies.map(\.number))
        }
    }
}

extension TackError {
    /// How to check what the board holds before sending replies again.
    public func doneMessage(boardPath: String) -> String {
        switch self {
        case .invalidEdit(let source, ".revision", _):
            return "\(source) at .revision: expected a nonnegative integer. Copy revision from \(commentsCommand(boardPath))."
        case .comments(.notSent(let number), _):
            return "Comment \(number) is missing, Open or already Done. Run \(commentsCommand(boardPath)) and choose Sent comments."
        case .comments(.revisionConflict, _):
            return "The board revision changed. Run \(commentsCommand(boardPath)) and rebuild the batch."
        case .io(operation: "flush", path: _, errno: _), .replaced:
            return message + ". Run \(commentsCommand(boardPath)) to check which comments are Done before retrying."
        default: return message
        }
    }
}
