import Foundation

/// Where `tack mark` and `tack edit` read their batch.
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
        MarkBatch(try BatchEnvelope(reading: input, boardPath: boardPath, origin: Node.Origin.batch))
    }

    private init(_ envelope: BatchEnvelope) {
        source = envelope.source
        revision = envelope.revision
        ops = envelope.ops
    }

    /// `board` after every op, applied in order to the sheet `target` means, as one transaction; that sheet;
    /// and each op's id, in op order. Labels, panel ids, mark ids and the board's space are that sheet's:
    /// an op reaches nothing on another one, and a create takes no id a mark of another one has.
    /// `board` must be at the batch's revision, and below `Revision.last` once every op has passed.
    /// `boardPath` names the board in refusals.
    func apply(
        to board: Board, on target: SheetTarget = .only, at boardPath: String, generateID: () -> MarkID = MarkID.generate
    ) throws(TackError) -> (board: Board, sheet: BoardSheet, ids: [MarkID]) {
        let sheet = try board.sheet(target, at: boardPath)
        let place = board.place(of: sheet, at: boardPath)
        guard board.revision == revision else {
            throw .revisionConflict(source: source, place: place, found: board.revision, expected: revision)
        }
        let spaces = MarkSpaces(sheet, at: place)
        var marks = sheet.marks
        // Reserve even later references so a generated id cannot change what an edit selects.
        // Inspect only strings here. Report malformed fields when their op is reached.
        var reserved = Set(board.sheets.flatMap(\.marks).map(\.id.rawValue))
        for node in ops {
            if case .object(let fields) = node.value, case .string(let value)? = fields["id"] {
                reserved.insert(value)
            }
        }
        var ids: [MarkID] = []
        // List shows the board before this batch, so a listed id may already be gone.
        func editFix() -> String {
            if ops.count == 1 && marks.isEmpty { return "There is nothing to edit\(place.sheet == nil ? "" : " on this sheet"). Send no batch." }
            if ids.isEmpty && !sheet.marks.isEmpty {
                return "Copy only the intended mark's id from \(place.listCommand) or, if that mark is absent, drop this op and send no batch if no ops remain."
            }
            return "Use an id from \(place.listCommand) that is still present at this step, or drop this op."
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
                let otherSheet = board.sheets.first { $0.id != sheet.id && $0.marks.contains { $0.id == id } }
                guard slot == nil, otherSheet == nil else {
                    throw .markExists(source: source, at: node.location + ".id", id: id, board: boardPath, otherSheet: otherSheet?.name)
                }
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
        let marked = sheet.replacingMarks(marks)
        return (board.putting(marked), marked, ids)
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

/// The command that lists the sheet `sheet` means of the board at the path `board`.
public func markListCommand(_ board: String, sheet: SheetTarget = .only) -> String {
    "tack list \(shellQuoted(board))\(sheetOption(sheet))"
}

/// What follows the board in a command, as a shell takes it, to choose the sheet `sheet` means: a space and the option,
/// or nothing for a board's only sheet.
public func sheetOption(_ sheet: SheetTarget) -> String {
    switch sheet {
    case .only: ""
    case .named(let name): " --sheet \(shellQuoted(name.rawValue))"
    case .id(let id): " --sheet-id \(id)"
    }
}

/// Quote `text` as one argument of zsh, bash, sh or fish, including any embedded single quotes and backslashes.
public func shellQuoted(_ text: String) -> String {
    // By scalars: an accent after a quote joins it into one character, which is still a quote to the shell. Both stand
    // escaped outside the quotes: inside them fish reads two backslashes as one, and the others as two.
    "'" + text.unicodeScalars.map { $0 == "'" || $0 == "\\" ? "'\\\($0)'" : String($0) }.joined() + "'"
}

/// Each panel's image of one sheet in its original pixels and the sheet in the layout's bounds.
/// Both indexes describe the same locked revision, across all the sheet's rounds.
private struct MarkSpaces {
    let place: SheetPlace
    let panels: [PanelID: BoardLayout.Placement]
    let labels: [String: [PanelID]]
    /// The space of marks on the board itself: nil for a sheet with no size, which has none.
    let board: SceneRect?

    init(_ sheet: BoardSheet, at place: SheetPlace) {
        self.place = place
        let layout = BoardLayout(sheet)
        panels = Dictionary(uniqueKeysWithValues: layout.placements.map { ($0.panel.id, $0) })
        var labels: [String: [PanelID]] = [:]
        for picture in layout.placements {
            if let label = picture.panel.label { labels[label, default: []].append(picture.panel.id) }
        }
        self.labels = labels
        board = layout.isEmpty ? nil : layout.bounds
    }

    private var panelFix: String {
        if panels.isEmpty {
            return "Add an image with tack add, then use the revision and set \"on\" to the panel id string from \(place.listCommand)."
        }
        return "Set \"on\" to a panel id string from \(place.listCommand)."
    }

    /// Resolve a target to the panel id to store (nil for the board) and the space
    /// for checking the shape. A label must select exactly one panel across all rounds.
    func place(_ target: MarkTarget, source: String, at path: String, comesBack: Bool = false) throws(TackError) -> (panel: PanelID?, space: MarkSpace?) {
        let panel: PanelID
        switch target {
        case .board:
            guard let board else { throw .markOnEmptyBoard(source: source, at: path, place: place) }
            return (nil, MarkSpace(name: "board", area: board))
        case .panel(let id):
            panel = id
        case .label(let label):
            guard let matches = labels[label], let id = matches.first else {
                let hasLabel = labels.contains { $0.value.count == 1 && !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let fix = hasLabel ? "Run \(place.listCommand) to see the labels." : panelFix
                throw .invalidMarks(source: source, at: path + ".label", problem: "no panel labelled \"\(label)\". \(fix)")
            }
            guard matches.count == 1 else {
                throw .invalidMarks(
                    source: source, at: path + ".label",
                    problem: "\"\(label)\" matched \(matches.count) panels. \(panelFix)")
            }
            panel = id
        }
        guard let picture = panels[panel] else {
            throw .markPanelNotFound(source: source, at: path, id: panel, fix: panelFix)
        }
        if comesBack || picture.panel.transform.isIdentity {
            let size = picture.nativeSize
            return (panel, MarkSpace(name: panel.rawValue, area: SceneRect(x: 0, y: 0, width: size.width, height: size.height)))
        }
        return (panel, MarkSpace(name: panel.rawValue, area: picture.nativeCrop, mapping: picture.mapping))
    }
}

extension Mark {
    /// A finished shape has its lengths, colours and geometry checked by its value types.
    /// Its points and the box of a note must also fit the sheet where it is written. A note that comes back is as the board had
    /// it, which can be with a box past the edge.
    func check(on sheet: BoardSheet, at place: SheetPlace, comesBack: Bool) throws(TackError) {
        let spaces = MarkSpaces(sheet, at: place)
        let target = panel.map(MarkTarget.panel) ?? .board
        let source = "Mark"
        guard let space = try spaces.place(target, source: source, at: "on", comesBack: comesBack).space else {
            throw .picturesChanged(place: place)
        }
        switch shape {
        case .note(let note) where comesBack: try space.check(note.at, source: source, at: "at")
        case .note(let note): try space.check(note, source: source, at: "at")
        case .rect(let box, _), .circle(let box, _):
            try space.check(box.from, source: source, at: "from")
            try space.check(box.to, source: source, at: "to")
        case .line(let line, _), .arrow(let line, _), .dashed(let line, _):
            try space.check(line.from, source: source, at: "from")
            try space.check(line.to, source: source, at: "to")
        case .pen(let path, _):
            for (index, point) in path.points.enumerated() {
                try space.check(point, source: source, at: "points[\(index)]")
            }
        }
    }
}

private enum MarkOp: String {
    case create
    /// Puts a whole new record in the slot of the mark with its id.
    case replace
    case delete
}

/// The styles a create or replace op may leave out, and the values they then take.
public enum MarkDefaults {
    public static let strokeWidth = MarkLength(10)!
    public static let strokeColor = MarkColor("#ff3b30")!
    public static let noteSize = MarkLength(40)!
    public static let noteColor = MarkColor("#1a1a1a")!
    public static let noteFill = MarkColor("#ffe27a")!

    /// min(700, the longest line's length in Unicode scalars x size x 0.6 + 2 x size), with lines
    /// split at LF.
    public static func noteWidth(_ text: NoteText, size: MarkLength) -> MarkLength {
        // A split always gives at least one line.
        let longest = text.rawValue.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(\.count).max()!
        // 2 x size is positive, so the sum is positive, or infinite and then 700.
        return MarkLength(min(700, Double(longest) * size.value * 0.6 + 2 * size.value))!
    }
}
