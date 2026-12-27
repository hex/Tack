import Foundation

/// A `tack edit` batch: the revision of the board it was made against, and ops on one of its sheets that the board
/// applies in order as one transaction. Reading checks the envelope and key uniqueness. Each op is checked as it is
/// applied, against the sheets as the ops before it left them.
public struct EditBatch {
    private let envelope: BatchEnvelope

    /// Reads `input` to its end and checks the batch's envelope: an object holding exactly a
    /// revision, a whole number, and ops, a nonempty array.
    public static func read(_ input: MarkInput, boardPath: String? = nil) throws(TackError) -> EditBatch {
        EditBatch(envelope: try BatchEnvelope(reading: input, boardPath: boardPath, origin: Node.Origin.edit))
    }

    /// `board` after every op, applied in order to the sheet `target` means, as one transaction, or nil when they leave every
    /// sheet as it was, byte for byte; the id of that sheet; and what each op did, in op order. `board` must be at the batch's
    /// revision, also when nothing changes, and below `Revision.last` when something does. `boardPath` names the board in
    /// refusals.
    func apply(
        to board: Board, on target: SheetTarget, at boardPath: String
    ) throws(TackError) -> (board: Board?, sheet: SheetID, results: [EditResult]) {
        let sheet = try board.sheet(target, at: boardPath)
        guard board.revision == envelope.revision else {
            throw .revisionConflict(
                source: envelope.source, place: board.place(of: sheet, at: boardPath), found: board.revision, expected: envelope.revision)
        }
        var edited = EditedSheets(of: board, editing: sheet, at: boardPath)
        var results: [EditResult] = []
        for op in envelope.ops { results.append(try edited.apply(op)) }
        let changed = zip(edited.sheets, board.sheets).filter { !$0.holdsExactly(what: $1) }.map(\.0)
        guard !changed.isEmpty else { return (nil, sheet.id, results) }
        guard board.revision < .last else { throw .revisionExhausted(board: boardPath) }
        for candidate in changed { try candidate.checkLayout(source: envelope.source, at: ".ops") }
        return (board.putting(changed), sheet.id, results)
    }
}

/// What an op of an edit batch did.
public struct EditResult: Sendable {
    /// The pictures or the round it is about, in the order it names them.
    public let objects: [BoardObject]
    /// The round that pictures moved to another sheet got there; nil for any other op.
    public private(set) var newRound: RoundID?
}

private enum EditOp: String, CaseIterable {
    case label
    /// Puts pictures of the sheet in one of its rounds.
    case insert
    /// Puts a round of the sheet above another, or below all others.
    case orderRound
    /// Puts pictures or a round of the sheet below the rounds of another, with the marks on them.
    case move
    /// Takes pictures and the marks on them off the sheet.
    case deletePanel
    /// Takes a round with its pictures and the marks on them off the sheet.
    case deleteRound

    /// Sets the band origin of one picture or returns it to its grid cell.
    case place
    /// Replaces the display of a picture without moving its band origin.
    case transform

    /// Every op's name, as a message lists them.
    static let names = allCases.dropLast().map(\.rawValue).joined(separator: ", ") + " or " + allCases.last!.rawValue
}

/// The sheets of a board as the ops of a batch for one of them leave them, one after the other.
private struct EditedSheets {
    /// In the board's order.
    private(set) var sheets: [BoardSheet]
    /// Where in `sheets` the one is that the batch is for.
    private let edited: Int
    private let place: SheetPlace
    private let boardPath: String
    /// The pictures of the board with a comment not sent yet, which stay on it.
    private let commented: Set<PanelID>

    /// `sheet`, one of `board`'s, is the one the batch is for.
    init(of board: Board, editing sheet: BoardSheet, at boardPath: String) {
        sheets = board.sheets
        edited = board.sheets.firstIndex { $0.id == sheet.id }!
        place = board.place(of: sheet, at: boardPath)
        self.boardPath = boardPath
        commented = board.comments.openPanels
    }

    /// The sheet the batch is for.
    private var sheet: BoardSheet {
        get { sheets[edited] }
        set { sheets[edited] = newValue }
    }

    /// Applies the op `node` holds.
    mutating func apply(_ node: Node) throws(TackError) -> EditResult {
        let opNode = try node.field("op", missingFix: "Use \(EditOp.names).")
        guard case .string(let name) = opNode.value, let op = EditOp(rawValue: name) else {
            throw opNode.failure("expected \(EditOp.names), found \(opNode.shown)", fix: "Use one of the listed operations.")
        }
        switch op {
        case .place, .transform:
            try node.refuseUnknownKeys(allowed: ["op", "id"] + (op == .place ? ["position"] : PictureTransform.fields))
            let idNode = try node.field("id")
            let field = op == .place
                ? try node.field("position", missingFix: "Supply [x,y] or null to return to the grid.") : nil
            let id = try idNode.id("panel", "p-", PanelID.init)
            var rounds = sheet.rounds
            for index in rounds.indices {
                let round = rounds[index]
                guard let i = round.panels.firstIndex(where: { $0.id == id }) else { continue }
                var panels = round.panels
                let panel = panels[i]
                if let field {
                    let band = BoardLayout.labelBandHeight(cellWidth: panels.map(\.transform.displayed.width).max()!)
                    let position = try field.orNull { pair throws(TackError) in
                        try pair.position(for: panel.transform.displayed, band: band)
                    }
                    panels[i] = panel.placed(at: position)
                } else {
                    panels[i] = panel.transformed(by: try node.transform(for: panel.size))
                }
                rounds[index] = Round(id: round.id, label: round.label, columns: round.columns, panels: panels)!
                sheet = sheet.with(rounds: rounds)
                try sheet.checkLayout(source: node.origin.name, at: field?.path ?? node.path)
                return EditResult(objects: [.picture(id)])
            }
            throw notFound(.picture(id), at: idNode)
        case .label:
            try node.refuseUnknownKeys(allowed: ["op", "id", "label"])
            let (idNode, labelNode) = (try node.field("id"), try node.field("label"))
            let object = try idNode.labelledObject()
            guard sheet.has(object) else { throw notFound(object, at: idNode) }
            sheet = sheet.labelling(object, try labelNode.label())
            return EditResult(objects: [object])
        case .insert:
            try node.refuseUnknownKeys(allowed: ["op", "panels", "round", "before"])
            let (panelsNode, roundNode, beforeNode) = (try node.field("panels"), try node.field("round"), try node.field("before"))
            let ids = try panels(panelsNode)
            let receiving = try round(roundNode)
            let before = try beforeNode.orNull { node throws(TackError) in try node.id("panel", "p-", PanelID.init) }
            if let before, ids.contains(before) || !receiving.panels.contains(where: { $0.id == before }) {
                throw invalidGap(before: .picture(before), at: beforeNode)
            }
            // The pictures and the round are on the sheet, and the picture they go before stays in the round.
            sheet = sheet.making(.pictures(Set(ids), round: receiving.id, before: before))!
            return EditResult(objects: ids.map(BoardObject.picture))
        case .orderRound:
            try node.refuseUnknownKeys(allowed: ["op", "round", "before"])
            let (roundNode, beforeNode) = (try node.field("round"), try node.field("before"))
            let moved = try round(roundNode).id
            let before = try beforeNode.orNull { node throws(TackError) in try node.id("round", "r-", RoundID.init) }
            if let before, before == moved || !sheet.has(.round(before)) { throw invalidGap(before: .round(before), at: beforeNode) }
            // The round is on the sheet, and so is the other one it goes above.
            sheet = sheet.making(.round(moved, before: before))!
            return EditResult(objects: [.round(moved)])
        case .move:
            try node.refuseUnknownKeys(allowed: ["op", "panels", "round", "to"])
            switch (try node.optionalField("panels"), try node.optionalField("round")) {
            case (let panelsNode?, nil):
                let ids = try panels(panelsNode)
                let moved = move(.pictures(Set(ids)), to: try destination(try node.field("to")))
                return EditResult(objects: ids.map(BoardObject.picture), newRound: moved.id)
            case (nil, let roundNode?):
                let id = try round(roundNode).id
                _ = move(.round(id), to: try destination(try node.field("to")))
                return EditResult(objects: [.round(id)])
            case (nil, nil), (_?, _?):
                throw node.failure(
                    "expected exactly one of panels and round", fix: "Supply panels for pictures or round for a whole round.")
            }
        case .deletePanel:
            try node.refuseUnknownKeys(allowed: ["op", "panels"])
            let panelsNode = try node.field("panels")
            let ids = try panels(panelsNode)
            if let first = ids.firstIndex(where: commented.contains) {
                throw openComments(on: ids[first], at: try panelsNode.elements()[first])
            }
            take(Set(ids))
            return EditResult(objects: ids.map(BoardObject.picture))
        case .deleteRound:
            try node.refuseUnknownKeys(allowed: ["op", "round"])
            let roundNode = try node.field("round")
            let round = try round(roundNode)
            if let panel = round.panels.first(where: { commented.contains($0.id) }) { throw openComments(on: panel.id, at: roundNode) }
            take(Set(round.panels.map(\.id)))
            return EditResult(objects: [.round(round.id)])
        }
    }

    /// Where in `sheets` the one is that `node` names, which is not the one the batch is for.
    private func destination(_ node: Node) throws(TackError) -> Int {
        let id = try node.id("sheet", "s-", SheetID.init)
        guard id != sheet.id else { throw .sameSheet(source: node.origin.name, at: node.location, sheet: id) }
        guard let destination = sheets.firstIndex(where: { $0.id == id }) else {
            throw .editSheetNotFound(source: node.origin.name, at: node.location, id: id, board: boardPath)
        }
        return destination
    }

    /// Moves `movers`, which are on the sheet, below the rounds of the sheet at `destination`, which is another one. Returns the
    /// round they are there.
    private mutating func move(_ movers: Movers, to destination: Int) -> Round {
        let target = sheets[destination]
        let moved = SheetMove(.away(movers, to: target, name: target.name), of: sheet)!.sheets
        (sheet, sheets[destination]) = (moved[0], moved[1])
        return moved[1].rounds.last!
    }

    /// Takes the pictures `ids`, at least one and all of them on the sheet, off it with the marks on them.
    private mutating func take(_ ids: Set<PanelID>) {
        sheet = SheetPieces(ids, of: sheet)!.taken(from: sheet)!
    }

    /// The pictures of the sheet `node` lists: at least one, each once and in reading order.
    private func panels(_ node: Node) throws(TackError) -> [PanelID] {
        let unordered = node.failure(
            "expected a nonempty array of distinct panel ids in reading order", fix: "List each picture once in its order at this step.")
        guard case .array(let elements) = node.value, !elements.isEmpty else { throw unordered }
        var ids: [PanelID] = []
        for element in try node.elements() { ids.append(try element.id("panel", "p-", PanelID.init)) }
        let named = Set(ids)
        guard named.count == ids.count else { throw unordered }
        let there = sheet.rounds.flatMap(\.panels).map(\.id).filter(named.contains)
        if there.count < ids.count {
            let gone = ids.firstIndex { !there.contains($0) }!
            throw notFound(.picture(ids[gone]), at: try node.elements()[gone])
        }
        guard there == ids else { throw unordered }
        return ids
    }

    /// The round of the sheet `node` names.
    private func round(_ node: Node) throws(TackError) -> Round {
        let id = try node.id("round", "r-", RoundID.init)
        guard let round = sheet.rounds.first(where: { $0.id == id }) else { throw notFound(.round(id), at: node) }
        return round
    }

    private func invalidGap(before object: BoardObject, at node: Node) -> TackError {
        .invalidGap(source: node.origin.name, at: node.location, before: object)
    }

    private func openComments(on id: PanelID, at node: Node) -> TackError {
        .editOpenComments(source: node.origin.name, at: node.location, id: id)
    }

    private func notFound(_ object: BoardObject, at node: Node) -> TackError {
        .editObjectNotFound(source: node.origin.name, at: node.location, object: object, place: place)
    }
}

extension Node {
    /// The id this value is: `prefix` and a lowercase UUID, of which `make` makes one. `kind` is what it is the id of.
    fileprivate func id<ID>(_ kind: String, _ prefix: String, _ make: (String) -> ID?) throws(TackError) -> ID {
        guard case .string(let text) = value, let id = make(text) else {
            throw failure("expected a \(kind) id, found \(shown)", fix: "Use \(prefix) followed by a lowercase UUID.")
        }
        return id
    }

    /// What `read` makes of this value; nil for null.
    fileprivate func orNull<T>(_ read: (Node) throws(TackError) -> T) throws(TackError) -> T? {
        if case .null = value { nil } else { try read(self) }
    }

    /// The picture or the round with this value as its id.
    fileprivate func labelledObject() throws(TackError) -> BoardObject {
        if case .string(let text) = value {
            if let id = PanelID(rawValue: text) { return .picture(id) }
            if let id = RoundID(rawValue: text) { return .round(id) }
        }
        throw failure("expected a panel or round id, found \(shown)", fix: "Use p- or r- followed by a lowercase UUID.")
    }

    /// The label this value gives, with its spaces: none for null and for an empty string.
    fileprivate func label() throws(TackError) -> BoardLabel? {
        switch value {
        case .null: return nil
        case .string(let text):
            let label = BoardLabel(text)
            guard label?.isOneLine ?? true else { throw .invalidLabel(source: origin.name, at: location) }
            return label
        default: throw failure("expected a string or null, found \(shown)", fix: "Use text or null to clear the label.")
        }
    }
}
