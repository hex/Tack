import Foundation

/// Where `tack mark` reads its batch.
public enum MarkInput: Sendable {
    /// The file at this absolute URL.
    case file(URL)
    /// Standard input, to its end.
    case standardInput
}

/// A `tack mark` batch: the revision of the board it was made against, and ops that the board
/// applies in order as one transaction. Reading checks the envelope and key uniqueness. Each op is checked as it
/// is applied, against the board as the ops before it left it.
public struct MarkBatch {
    /// How refusals name the batch: its file's absolute path, or "stdin".
    let source: String
    let revision: Revision
    let ops: [Node]

    /// Reads `input` to its end and checks the batch's envelope: an object holding exactly a
    /// revision, a whole number, and ops, a nonempty array.
    public static func read(_ input: MarkInput, boardPath: String? = nil) throws(TackError) -> MarkBatch {
        switch input {
        case .file(let url):
            let path = url.filePath
            return try MarkBatch(readFile(path), source: path, boardPath: boardPath)
        case .standardInput:
            return try MarkBatch(readToEnd(STDIN_FILENO, path: "stdin"), source: "stdin", boardPath: boardPath)
        }
    }

    private init(_ data: Data, source: String, boardPath: String?) throws(TackError) {
        // Foundation reads JSON in UTF-16 and UTF-32 too. ASCII text in those holds NUL bytes, which
        // JSON text in UTF-8 never holds, so a batch with one is refused as not UTF-8.
        guard !data.contains(0), String(validating: data, as: UTF8.self) != nil else {
            throw .invalidMarks(source: source, at: ".", problem: "not valid JSON: not UTF-8. Send UTF-8 JSON without zero bytes.")
        }
        let root = try Node.document(data, origin: .batch(source))
        try Self.checkKeys(data, root: root)
        try root.refuseUnknownKeys(allowed: ["ops", "revision"])
        let list = boardPath.map(markListCommand) ?? "tack list <board.tack>"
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
        self.source = source
    }

    /// Foundation checks syntax but folds repeated keys. Walk the original UTF-8 once,
    /// keeping a separate key set per open object and an element index per open array.
    private static func checkKeys(_ data: Data, root: Node) throws(TackError) {
        var stack: [(node: Node, keys: Set<String>, index: Int)] = []
        var node = root
        var i = data.startIndex
        while i < data.endIndex {
            let start = i
            let byte = data[i]
            i += 1
            switch byte {
            case 123, 91: // { or [
                stack.append((node, [], byte == 91 ? 0 : -1))
                if byte == 91 { node = Node(value: .null, path: node.path + "[0]", origin: root.origin) }
            case 125, 93: // } or ]
                node = stack.removeLast().node
            case 44: // comma
                let top = stack.count - 1
                if stack[top].index >= 0 {
                    stack[top].index += 1
                    node = Node(value: .null, path: stack[top].node.path + "[\(stack[top].index)]", origin: root.origin)
                }
            case 34: // string
                while data[i] != 34 {
                    if data[i] == 92 { i += 1 } // skip the escaped byte
                    i += 1
                }
                i += 1
                let end = i
                while i < data.endIndex && data[i] <= 32 { i += 1 }
                guard i < data.endIndex, data[i] == 58 else { continue } // only keys precede a colon
                let token = data[start..<end]
                let key = token.contains(92)
                    ? try Node.document(token, origin: root.origin).string()
                    : String(decoding: token.dropFirst().dropLast(), as: UTF8.self)
                let top = stack.count - 1
                let object = stack[top].node
                guard stack[top].keys.insert(key).inserted else {
                    if key.utf8.count > object.displayLimit {
                        throw object.failure("repeated key is a long string", fix: "Remove every occurrence of this key.")
                    }
                    let quoted = Node.quotedKey(key)
                    throw object.failure("repeated key \(quoted)",
                        fix: "Keep one value for \(quoted) if this key is allowed here, or remove every occurrence of it.")
                }
                node = object.child(key, .null)
            default: break
            }
        }
    }

    /// `board` after every op, applied in order, as one transaction; and each op's id, in op order.
    /// `board` must be at the batch's revision, and below `Revision.last` once every op has passed.
    /// `boardPath` names the board in refusals.
    func apply(
        to board: Board, at boardPath: String, generateID: () -> MarkID = MarkID.generate
    ) throws(TackError) -> (board: Board, ids: [MarkID]) {
        guard board.revision == revision else {
            throw .revisionConflict(source: source, board: boardPath, found: board.revision, expected: revision)
        }
        let spaces = MarkSpaces(board, at: boardPath)
        var marks = board.marks
        // Reserve even later references so a generated id cannot change what an edit selects.
        // Inspect only strings here. Report malformed fields when their op is reached.
        var reserved = Set(marks.map(\.id.rawValue))
        for node in ops {
            if case .object(let fields) = node.value, case .string(let value)? = fields["id"] {
                reserved.insert(value)
            }
        }
        var ids: [MarkID] = []
        // List shows the board before this batch, so a listed id may already be gone.
        func editFix() -> String {
            if ops.count == 1 && marks.isEmpty { return "There is nothing to edit. Send no batch." }
            if ids.isEmpty && !board.marks.isEmpty {
                return "Copy only the intended mark's id from \(markListCommand(boardPath)) or, if that mark is absent, drop this op and send no batch if no ops remain."
            }
            return "Use an id from \(markListCommand(boardPath)) that is still present at this step, or drop this op."
        }

        for node in ops {
            let opFix = "Use create, replace or delete."
            let opNode = try node.field("op", missingFix: opFix)
            guard let op = MarkOp(rawValue: try opNode.string(fix: opFix)) else {
                throw opNode.failure("expected create, replace or delete, found \(opNode.shown)", fix: opFix)
            }
            let id: MarkID
            if let field = try node.optionalField("id") {
                guard case .string(let value) = field.value else {
                    let fix = op == .create ? "Omit id or use \"m-\" and a lowercase UUID." : editFix()
                    throw field.failure("expected a string, found \(field.shown). \(fix)")
                }
                guard let explicit = MarkID(rawValue: value) else {
                    let fix = op == .create ? "Omit id or supply a valid mark id." : editFix()
                    throw field.failure("expected \"m-\" and a lowercase UUID, found \(field.shown). \(fix)")
                }
                id = explicit
            } else if op == .create {
                var candidate = generateID()
                while !reserved.insert(candidate.rawValue).inserted {
                    candidate = generateID()
                }
                id = candidate
            } else {
                throw node.child("id", .null).failure("missing", fix: editFix())
            }
            let slot = marks.firstIndex { $0.id == id }
            func missingMark() -> TackError {
                .markNotFound(source: source, at: node.location + ".id", id: id, fix: editFix())
            }
            switch op {
            case .create:
                try node.refuseUnknownKeys(allowed: ["op", "id"] + MarkKind.anyRecordKeys)
                guard slot == nil else { throw .markExists(source: source, at: node.location + ".id", id: id, board: boardPath) }
                marks.append(try record(node, id, in: spaces))
            case .replace:
                try node.refuseUnknownKeys(allowed: ["op", "id"] + MarkKind.anyRecordKeys)
                guard let slot else { throw missingMark() }
                marks[slot] = try record(node, id, in: spaces)
            case .delete:
                try node.refuseUnknownKeys(allowed: ["op", "id"])
                guard let slot else { throw missingMark() }
                marks.remove(at: slot)
            }
            ids.append(id)
        }
        guard board.revision < .last else { throw .revisionExhausted(board: boardPath) }
        return (board.replacingMarks(marks), ids)
    }

    /// Decode a create or replace record with default styles for omitted fields.
    /// Resolve the target before reading the shape so its points use the right space.
    private func record(_ node: Node, _ id: MarkID, in spaces: MarkSpaces) throws(TackError) -> Mark {
        try node.markBody(id: id, otherKeys: ["op", "id"], styles: .defaulted) { onNode throws(TackError) in
            let target = try MarkTarget(onNode, in: node)
            return try spaces.place(target, source: source, at: node.location + ".on")
        }
    }
}

/// A batch target. Only the resolved panel id, if any, belongs in a stored mark.
private enum MarkTarget {
    case board
    case panel(PanelID)
    case label(String)

    init(_ node: Node?, in op: Node) throws(TackError) {
        let forms = #"Use a panel id, {"label":"<whole label>"} or "board"."#
        guard let node else { throw op.child("on", .null).failure("missing. " + forms) }
        switch node.value {
        case .string("board"):
            self = .board
        case .string(let value):
            guard let id = PanelID(rawValue: value) else {
                throw node.failure("invalid target \(node.shown). " + forms)
            }
            self = .panel(id)
        case .object(let fields) where fields.count == 1 && fields["label"] != nil:
            let label = try node.field("label")
            guard case .string(let text) = label.value else {
                throw label.failure("expected a string, found \(label.shown). Use a nonblank whole panel label.")
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw label.failure("blank label. Use a nonblank whole panel label.")
            }
            self = .label(text)
        default:
            throw node.failure("invalid target \(node.shown). " + forms)
        }
    }
}

/// Quote the board path as one shell argument, including any embedded single quotes.
public func markListCommand(_ board: String) -> String {
    let path = board.replacingOccurrences(of: "'", with: "'\\''")
    return "tack list '\(path)'"
}

/// Each panel's image in its original pixels and the board in the layout's bounds.
/// Both indexes describe the same locked revision, across all rounds.
private struct MarkSpaces {
    let boardPath: String
    let panels: [PanelID: PixelSize]
    let labels: [String: [PanelID]]
    /// Nil for a board with no panels, which has no board space.
    let board: SceneRect?

    init(_ board: Board, at boardPath: String) {
        self.boardPath = boardPath
        var sizes: [PanelID: PixelSize] = [:]
        var labels: [String: [PanelID]] = [:]
        for round in board.rounds {
            for panel in round.panels {
                sizes[panel.id] = panel.size
                if let label = panel.label { labels[label, default: []].append(panel.id) }
            }
        }
        panels = sizes
        self.labels = labels
        self.board = board.rounds.isEmpty ? nil : BoardLayout(board: board).bounds
    }

    private var panelFix: String {
        if panels.isEmpty {
            return "Add an image with tack add, then use the revision and set \"on\" to the panel id string from \(markListCommand(boardPath))."
        }
        return "Set \"on\" to a panel id string from \(markListCommand(boardPath))."
    }

    /// Resolve a target to the panel id to store (nil for the board) and the space
    /// for checking the shape. A label must select exactly one panel across all rounds.
    func place(_ target: MarkTarget, source: String, at path: String) throws(TackError) -> (panel: PanelID?, space: MarkSpace?) {
        let panel: PanelID
        switch target {
        case .board:
            guard let board else { throw .markOnEmptyBoard(source: source, at: path, board: boardPath) }
            return (nil, MarkSpace(name: "board", area: board))
        case .panel(let id):
            panel = id
        case .label(let label):
            guard let matches = labels[label], let id = matches.first else {
                let hasLabel = labels.contains { $0.value.count == 1 && !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let fix = hasLabel ? "Run \(markListCommand(boardPath)) to see the labels." : panelFix
                throw .invalidMarks(source: source, at: path + ".label", problem: "no panel labelled \"\(label)\". \(fix)")
            }
            guard matches.count == 1 else {
                throw .invalidMarks(
                    source: source, at: path + ".label",
                    problem: "\"\(label)\" matched \(matches.count) panels. \(panelFix)")
            }
            panel = id
        }
        guard let size = panels[panel] else {
            throw .markPanelNotFound(source: source, at: path, id: panel, fix: panelFix)
        }
        return (panel, MarkSpace(name: panel.rawValue, area: SceneRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))))
    }
}

private enum MarkOp: String {
    case create
    /// Puts a whole new record in the slot of the mark with its id.
    case replace
    case delete
}

/// The styles a create or replace op may leave out, and the values they then take.
enum MarkDefaults {
    static let strokeWidth = MarkLength(10)!
    static let strokeColor = MarkColor("#ff3b30")!
    static let noteSize = MarkLength(40)!
    static let noteColor = MarkColor("#1a1a1a")!
    static let noteFill = MarkColor("#ffe27a")!

    /// min(700, the longest line's length in Unicode scalars x size x 0.6 + 2 x size), with lines
    /// split at LF.
    static func noteWidth(_ text: NoteText, size: MarkLength) -> MarkLength {
        // A split always gives at least one line.
        let longest = text.rawValue.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(\.count).max()!
        // 2 x size is positive, so the sum is positive, or infinite and then 700.
        return MarkLength(min(700, Double(longest) * size.value * 0.6 + 2 * size.value))!
    }
}
