import Foundation

/// What a batch of operations is around them: the revision of the board it was made against, and the ops as they are
/// written, for the board to check and apply in order.
struct BatchEnvelope {
    /// How refusals name the batch: its file's absolute path, or "stdin".
    let source: String
    let revision: Revision
    /// Never empty.
    let ops: [Node]

    /// Reads `input` to its end and checks the batch's envelope: an object holding exactly a
    /// revision, a whole number, and ops, a nonempty array, with no key twice in any object of it.
    /// `origin` makes of the batch's source what names the errors.
    init(reading input: MarkInput, boardPath: String?, origin: (String) -> Node.Origin) throws(TackError) {
        let data: Data
        switch input {
        case .file(let url):
            source = url.filePath
            data = try readFile(source)
        case .standardInput:
            source = "stdin"
            data = try readToEnd(STDIN_FILENO, path: source)
        }
        let root = try Node.distinctlyKeyedDocument(data, origin: origin(source))
        try root.refuseUnknownKeys(allowed: ["ops", "revision"])
        let list = boardPath.map { markListCommand($0) } ?? "tack list <board.tack>"
        guard let revisionNode = try root.optionalField("revision") else {
            throw root.child("revision", .null).failure("missing", fix: "Run \(list) and copy revision.")
        }
        revision = Revision(UInt64(try revisionNode.integer(
            atLeast: 0, fix: "Use the nonnegative integer revision from \(list).")))
        let opsNode = try root.field("ops")
        guard case .array(let elements) = opsNode.value, !elements.isEmpty else {
            throw opsNode.failure("expected a nonempty array, found \(opsNode.shownForContainer)", fix: "Supply at least one operation in ops.")
        }
        ops = try opsNode.elements()
    }
}
