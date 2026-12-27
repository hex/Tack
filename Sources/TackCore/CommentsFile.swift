/// The `comments` of board.json.
struct CommentsDocument: Encodable {
    private struct Batch: Encodable {
        let number: Int64
        let sentRevision: UInt64
        /// Written only once a waiter claimed the batch.
        let claimedRevision: UInt64?
        let items: [Int64]
    }

    private let nextNumber: Int64
    private let nextBatch: Int64
    private let items: [Item]
    private let batches: [Batch]

    /// Nil for a board nobody ever commented on, which has no such key. One whose comments are all gone keeps the numbers to
    /// come.
    init?(_ comments: Comments) {
        guard comments != Comments() else { return nil }
        nextNumber = comments.nextNumber
        nextBatch = comments.nextBatch
        items = comments.items.map(Item.init)
        batches = comments.batches.map {
            Batch(number: $0.number, sentRevision: $0.sentRevision.value, claimedRevision: $0.claimedRevision?.value, items: $0.items)
        }
    }

    private struct Item: Encodable {
        let comment: Comment

        private enum CodingKeys: String, CodingKey {
            case number, panel, at, text, drawings, batch, sheet, label, image, size, done, reply
        }

        /// Writes what the comment was sent with only once it was, and then an absent label as an explicit null.
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(comment.number, forKey: .number)
            try container.encode(comment.panel.rawValue, forKey: .panel)
            try container.encodeIfPresent(comment.at.map { [$0.x, $0.y] }, forKey: .at)
            try container.encode(comment.text, forKey: .text)
            try container.encode(comment.drawings.map(DrawingRecord.init), forKey: .drawings)
            guard let batch = comment.state.batch, let target = comment.state.target else { return }
            try container.encode(batch, forKey: .batch)
            try container.encode(target.sheet.rawValue, forKey: .sheet)
            try container.encode(target.label?.text, forKey: .label)
            try container.encode(target.image.path, forKey: .image)
            try container.encode([target.size.width, target.size.height], forKey: .size)
            guard case .done(_, _, let reply) = comment.state else { return }
            try container.encode(true, forKey: .done)
            try container.encodeIfPresent(reply, forKey: .reply)
        }
    }
}

extension Node {
    /// The comments this value holds, those of a board with `sheets` at `revision`.
    func comments(on sheets: [BoardSheet], at revision: Revision) throws(TackError) -> Comments {
        try refuseUnknownKeys(allowed: ["nextNumber", "nextBatch", "items", "batches"])
        let (nextNumber, nextBatch) = (try field("nextNumber").integer(atLeast: 1), try field("nextBatch").integer(atLeast: 1))
        var items: [Comment] = []
        for node in try field("items").elements() { items.append(try node.comment()) }
        var batches: [CommentBatch] = []
        for node in try field("batches").elements() { batches.append(try node.commentBatch()) }
        let pictures = CommentTarget.pictures(in: sheets)
        do throws(CommentRefusal) {
            return try Comments(
                nextNumber: nextNumber, nextBatch: nextBatch, items: items, batches: batches, targets: pictures, revision: revision)
        } catch {
            throw try failure(error, items: items, batches: batches, pictures: pictures, revision: revision)
        }
    }

    /// A comment record: Open without a batch, and with one what the comment was sent with, too.
    private func comment() throws(TackError) -> Comment {
        let (batchNode, doneNode) = (try optionalField("batch"), try optionalField("done"))
        let sentKeys = batchNode == nil ? [] : ["batch", "sheet", "label", "image", "size", "done"]
        let doneKeys = batchNode == nil || doneNode == nil ? [] : ["reply"]
        try refuseUnknownKeys(allowed: ["number", "panel", "at", "text", "drawings"] + sentKeys + doneKeys)
        let number = try field("number").integer(atLeast: 1)
        let panel = try field("panel").panelID()
        let at = try optionalField("at").map { (node) throws(TackError) in
            let (x, y) = try node.pair(in: 0...Int64(PixelSize.maxSide - 1), of: "x and y")
            return CommentPixel(x: x, y: y)
        }
        let text = try field("text").string()
        var drawings: [CommentDrawing] = []
        for node in try field("drawings").elements() { drawings.append(try node.drawing()) }
        var state = Comment.State.open
        if let batchNode {
            let batch = try batchNode.integer(atLeast: 1)
            let sheet = try field("sheet").sheetID()
            let label = try field("label").labelOrNull()
            let image = try field("image").imageRef()
            let (width, height) = try field("size").pair(in: 1...Int64(PixelSize.maxSide), of: "a width and a height")
            // Both sides were range-checked against the same limit PixelSize enforces.
            let target = CommentTarget(sheet: sheet, label: label, image: image, size: PixelSize(width: width, height: height)!)
            state = .sent(batch: batch, target: target)
            if let doneNode {
                guard case .bool(true) = doneNode.value else { throw doneNode.failure("expected true, found \(doneNode.shown)") }
                let reply = try optionalField("reply").map { (node) throws(TackError) in try node.string() }
                state = .done(batch: batch, target: target, reply: reply)
            }
        }
        return Comment(number: number, panel: panel, at: at, text: text, drawings: drawings, state: state)
    }

    /// An arrow or a rect of a comment, with its width and its colour and no id. Whether it lies in the picture is not told here.
    private func drawing() throws(TackError) -> CommentDrawing {
        let typeNode = try field("type")
        guard let kind = MarkKind(rawValue: try typeNode.string()), kind == .arrow || kind == .rect else {
            throw typeNode.failure("expected arrow or rect, found \(typeNode.shown)")
        }
        try refuseUnknownKeys(allowed: ["type"] + kind.keys)
        switch try markShape(kind, styles: .required, space: nil) {
        case .arrow(let segment, let stroke): return .arrow(segment, stroke)
        case .rect(let box, let stroke): return .rect(box, stroke)
        case let shape: preconditionFailure("a record of type \(kind) made \(shape)")
        }
    }

    private func commentBatch() throws(TackError) -> CommentBatch {
        try refuseUnknownKeys(allowed: ["number", "sentRevision", "claimedRevision", "items"])
        let number = try field("number").integer(atLeast: 1)
        let sent = Revision(UInt64(try field("sentRevision").integer(atLeast: 1)))
        let claimed = try optionalField("claimedRevision").map { (node) throws(TackError) in
            Revision(UInt64(try node.integer(atLeast: 1)))
        }
        var items: [Int64] = []
        for node in try field("items").elements() { items.append(try node.integer(atLeast: 1)) }
        return CommentBatch(number: number, sentRevision: sent, items: items, claimedRevision: claimed)
    }

    /// Two whole numbers in `range`, which errors call `names`.
    private func pair(in range: ClosedRange<Int64>, of names: String) throws(TackError) -> (Int, Int) {
        let numbers = try elements()
        guard numbers.count == 2 else { throw failure("expected \(names), found \(numbers.count) elements") }
        return (Int(try numbers[0].integer(in: range)), Int(try numbers[1].integer(in: range)))
    }

    /// What `refusal` found wrong with `items` and `batches`, read from this value, and where. `pictures` are those of the board,
    /// which is at `revision`.
    private func failure(
        _ refusal: CommentRefusal, items: [Comment], batches: [CommentBatch], pictures: [PanelID: CommentTarget], revision: Revision
    ) throws(TackError) -> TackError {
        /// The comment `number` and its record. Those before the one refused each have a number of their own.
        func item(_ number: Int64) throws(TackError) -> (comment: Comment, node: Node) {
            let place = items.firstIndex { $0.number == number }!
            return (items[place], try field("items").elements()[place])
        }
        func batch(_ number: Int64) throws(TackError) -> (place: Int, node: Node) {
            let place = batches.firstIndex { $0.number == number }!
            return (place, try field("batches").elements()[place])
        }
        /// The number at `key` that is not above the one before it.
        func unordered(_ key: String, _ numbers: [Int64]) throws(TackError) -> TackError {
            let place = numbers.indices.dropFirst().first { numbers[$0] <= numbers[$0 - 1] }!
            return try field(key).elements()[place].field("number").failure(
                "expected a number above \(numbers[place - 1]), the one before it, found \(numbers[place])")
        }
        /// The picture the comment is checked against, as a message has it.
        func picture(_ comment: Comment) -> String {
            let size = (comment.state.target ?? pictures[comment.panel])!.size
            return "the picture, which is \(size.width)x\(size.height) px"
        }

        switch refusal {
        case .nextNumber(let number): return try field("nextNumber").failure("expected a number above every comment's, found \(number)")
        case .nextBatch(let number): return try field("nextBatch").failure("expected a number above every batch's, found \(number)")
        case .commentOrder: return try unordered("items", items.map(\.number))
        case .batchOrder: return try unordered("batches", batches.map(\.number))
        case .batchItems(let number):
            return try batch(number).node.field("items").failure("expected from 1 to 100 comment numbers, each above the one before it")
        case .membership(let number, let batchNumber):
            if let place = batches.first(where: { $0.number == batchNumber })?.items.firstIndex(of: number) {
                return try batch(batchNumber).node.field("items").elements()[place].failure("comment \(number) was not sent in batch \(batchNumber)")
            }
            return try item(number).node.field("batch").failure("no batch \(batchNumber) has comment \(number)")
        case .sentRevision(let number):
            let node = try batch(number).node.field("sentRevision")
            return node.failure(
                "expected a revision after the send before it, not that of a claim and no later than the board's, which is \(revision), found \(node.shown)")
        case .claimedRevision(let number):
            let (place, node) = try batch(number)
            let claimed = try node.field("claimedRevision")
            if let waiting = batches[..<place].first(where: { $0.claimedRevision == nil }) {
                return claimed.failure("batch \(waiting.number) before it is not claimed yet")
            }
            return claimed.failure(
                "expected a revision after the send and the claim before it and no later than the board's, which is \(revision), found \(claimed.shown)")
        case .missingPicture(let number):
            let (comment, node) = try item(number)
            return try node.field("panel").failure("unknown panel \(comment.panel)")
        case .pixel(let number):
            let (comment, node) = try item(number)
            return try node.field("at").failure(
                "expected a pixel of \(picture(comment)), found \(comment.at.map { "[\($0.x),\($0.y)]" } ?? "none")")
        case .text(let number):
            let (comment, node) = try item(number)
            return try node.field("text").failure("expected text that is not blank, of at most 4096 bytes, found \(comment.text.utf8.count) bytes")
        case .drawings(let number):
            let (comment, node) = try item(number)
            return try node.field("drawings").failure(
                comment.drawings.count > 32
                    ? "expected at most 32 drawings, found \(comment.drawings.count)" : "expected drawings inside \(picture(comment))")
        case .reply(let number): return try item(number).node.field("reply").failure("expected one line of at most 512 bytes")
        case .tooManyComments: return try field("items").failure("expected at most 10000 comments, found \(items.count)")
        case .tooManyBatches: return try field("batches").failure("expected at most 10000 batches, found \(batches.count)")
        case .tooManyOpen(let number): return try item(number).node.failure("expected at most 100 comments not sent")
        case .revisions:
            return try field("batches").failure(
                "the board's revision \(revision) leaves too few after it for a claim of each of the \(batches.count { $0.claimedRevision == nil }) batches not claimed")
        case .changed, .notSent, .repeated, .replyCount, .revisionConflict:
            preconditionFailure("reading comments was refused as a change to them: \(refusal)")
        }
    }
}
