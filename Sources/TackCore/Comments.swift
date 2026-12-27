/// A pixel counted from the top left of a picture, starting at zero.
public struct CommentPixel: Hashable, Sendable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// Where a change to a comment has it on its picture.
public enum CommentPlacing: Hashable, Sendable {
    /// Where it is.
    case kept
    /// On the whole picture.
    case whole
    case pixel(CommentPixel)

    /// On `pixel`, or on the whole picture without one.
    init(_ pixel: CommentPixel?) { self = pixel.map(Self.pixel) ?? .whole }

    fileprivate func pixel(from now: CommentPixel?) -> CommentPixel? {
        switch self {
        case .kept: now
        case .whole: nil
        case .pixel(let pixel): pixel
        }
    }
}

/// A drawing on the picture, in its original pixels.
public enum CommentDrawing: Hashable, Sendable {
    case arrow(MarkSegment, Stroke)
    case rect(MarkBox, Stroke)

    public static let limit = 32

    /// A drawing can reach the right and bottom edges of its picture.
    public static func accepts(_ drawings: [CommentDrawing], in size: PixelSize) -> Bool {
        let area = SceneRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        let space = MarkSpace(name: "Picture", area: area)
        return drawings.count <= limit && drawings.allSatisfy { $0.fits(space) }
    }

    private func fits(_ space: MarkSpace) -> Bool {
        switch self {
        case .arrow(let line, _): space.holds(line.from) && space.holds(line.to)
        case .rect(let box, _): space.holds(box.from) && space.holds(box.to)
        }
    }
}

/// What the picture showed when reviewed or sent. Its panel id stays on the comment.
public struct CommentTarget: Hashable, Sendable {
    public let sheet: SheetID
    public let label: BoardLabel?
    public let image: ImageRef
    public let size: PixelSize

    /// The pictures on all the sheets, including those with no comments.
    public static func pictures(in sheets: [BoardSheet]) -> [PanelID: Self] {
        var pictures: [PanelID: Self] = [:]
        for sheet in sheets {
            for round in sheet.rounds {
                for panel in round.panels {
                    pictures[panel.id] = Self(
                        sheet: sheet.id, label: panel.label.flatMap(BoardLabel.init), image: panel.image, size: panel.size)
                }
            }
        }
        return pictures
    }
}

/// One person's words about a picture or a pixel in it.
public struct Comment: Hashable, Sendable {
    /// The most bytes its words can have.
    public static let longest = 4096

    /// Whether `text` says nothing, which no comment does.
    public static func isBlank(_ text: String) -> Bool { !text.contains { !$0.isWhitespace } }

    public enum State: Hashable, Sendable {
        case open
        case sent(batch: Int64, target: CommentTarget)
        case done(batch: Int64, target: CommentTarget, reply: String?)

        public var batch: Int64? {
            switch self {
            case .open: nil
            case .sent(let number, _), .done(let number, _, _): number
            }
        }

        public var target: CommentTarget? {
            switch self {
            case .open: nil
            case .sent(_, let target), .done(_, let target, _): target
            }
        }
    }

    public let number: Int64
    public let panel: PanelID
    public let at: CommentPixel?
    public let text: String
    public let drawings: [CommentDrawing]
    public let state: State

    /// Words match only byte for byte, even when two spellings look alike.
    public static func == (left: Self, right: Self) -> Bool {
        guard left.number == right.number, left.panel == right.panel, left.at == right.at,
              left.text.utf8.elementsEqual(right.text.utf8), left.drawings == right.drawings, left.state == right.state
        else { return false }
        if case .done(_, _, let a) = left.state, case .done(_, _, let b) = right.state {
            return a.map { Array($0.utf8) } == b.map { Array($0.utf8) }
        }
        return true
    }

    fileprivate func with(_ state: State) -> Self {
        Self(number: number, panel: panel, at: at, text: text, drawings: drawings, state: state)
    }

    fileprivate func check(in targets: [PanelID: CommentTarget]) throws(CommentRefusal) {
        guard let target = state.target ?? targets[panel] else { throw .missingPicture(number) }
        guard text.utf8.count <= Self.longest, !Self.isBlank(text) else { throw .text(number) }
        let size = target.size
        if let at, !(0..<size.width).contains(at.x) || !(0..<size.height).contains(at.y) { throw .pixel(number) }
        guard CommentDrawing.accepts(drawings, in: size) else { throw .drawings(number) }
        if case .done(_, _, let reply?) = state {
            guard reply.utf8.count <= 512, BoardLabel(reply)?.isOneLine ?? true else { throw .reply(number) }
        }
    }
}

/// An Open comment and the picture the person saw with it.
public struct CommentReview: Hashable, Sendable {
    public let item: Comment
    public let target: CommentTarget
}

extension CommentReview {
    /// A comment of `text` on the picture `panel`, at a pixel of it or on the whole, seen as `target` has it, to be put on a
    /// board where `number` is the next one.
    public init(
        _ text: String, on panel: PanelID, seen target: CommentTarget, at pixel: CommentPixel? = nil,
        drawings: [CommentDrawing] = [], next number: Int64
    ) {
        self.init(item: Comment(number: number, panel: panel, at: pixel, text: text, drawings: drawings, state: .open), target: target)
    }

    /// The same comment with `text` for its words, at `pixel` of its picture, or on the whole of it.
    public func saying(_ text: String, at pixel: CommentPixel?, drawings: [CommentDrawing]? = nil) -> CommentReview {
        CommentReview(
            item: Comment(number: item.number, panel: item.panel, at: pixel, text: text,
                          drawings: drawings ?? item.drawings, state: item.state),
            target: target)
    }
}

/// The comments sent together, in number order. A waiter claims the whole batch once.
public struct CommentBatch: Hashable, Sendable {
    public let number: Int64
    public let sentRevision: Revision
    public let items: [Int64]
    public let claimedRevision: Revision?
}

/// What prevented reading or changing the comments, with the number in question.
public enum CommentRefusal: Error, Equatable, Sendable {
    case nextNumber(Int64), nextBatch(Int64)
    case commentOrder(Int64), batchOrder(Int64), batchItems(Int64)
    case membership(comment: Int64, batch: Int64)
    case sentRevision(Int64), claimedRevision(Int64)
    case missingPicture(Int64), pixel(Int64), text(Int64), drawings(Int64), reply(Int64)
    case changed(Int64), notSent(Int64), repeated(Int64)
    case tooManyComments(Int64), tooManyBatches(Int64), tooManyOpen(Int64), replyCount
    case revisionConflict, revisions
}

/// A board's comments and batches in increasing number order. Removing a comment leaves its number spent.
public struct Comments: Hashable, Sendable {
    public private(set) var nextNumber: Int64 = 1
    public private(set) var nextBatch: Int64 = 1
    public private(set) var items: [Comment] = []
    public private(set) var batches: [CommentBatch] = []

    public init() {}

    public var openPanels: Set<PanelID> { Set(items.lazy.filter { $0.state == .open }.map(\.panel)) }
    public var frozenImages: Set<ImageRef> { Set(items.compactMap { $0.state.target?.image }) }

    /// How many revisions every write must leave for waiters, even if all the comments are Done.
    public var requiredRevisions: Int { batches.count { $0.claimedRevision == nil } }

    /// The comments read from a board, checked against all its pictures and its revision.
    init(
        nextNumber: Int64, nextBatch: Int64, items: [Comment], batches: [CommentBatch],
        targets: [PanelID: CommentTarget], revision: Revision
    ) throws(CommentRefusal) {
        guard items.count <= 10_000 else { throw .tooManyComments(items[10_000].number) }
        guard batches.count <= 10_000 else { throw .tooManyBatches(batches[10_000].number) }
        var previous: Int64 = 0
        var open = 0
        var membership: [Int64: Int64] = [:]
        for item in items {
            guard item.number > previous else { throw .commentOrder(item.number) }
            previous = item.number
            try item.check(in: targets)
            if let batch = item.state.batch {
                membership[item.number] = batch
            } else {
                open += 1
                guard open <= 100 else { throw .tooManyOpen(item.number) }
            }
        }
        guard nextNumber > previous else { throw .nextNumber(nextNumber) }

        previous = 0
        var sent = Revision(0)
        var claimed = Revision(0)
        var queued = false
        var used: Set<Revision> = []
        for batch in batches {
            let number = batch.number
            guard number > previous else { throw .batchOrder(number) }
            previous = number
            guard batch.sentRevision > sent, batch.sentRevision <= revision,
                  used.insert(batch.sentRevision).inserted else { throw .sentRevision(number) }
            sent = batch.sentRevision
            if let claim = batch.claimedRevision {
                guard !queued, claim > sent, claim > claimed, claim <= revision,
                      used.insert(claim).inserted else { throw .claimedRevision(number) }
                claimed = claim
            } else {
                queued = true
            }
            guard (1...100).contains(batch.items.count) else { throw .batchItems(number) }
            var last: Int64 = 0
            for item in batch.items {
                guard item > last else { throw .batchItems(number) }
                guard membership.removeValue(forKey: item) == number else { throw .membership(comment: item, batch: number) }
                last = item
            }
        }
        guard nextBatch > previous else { throw .nextBatch(nextBatch) }
        if let number = membership.keys.min(), let batch = membership[number] {
            throw .membership(comment: number, batch: batch)
        }
        self.nextNumber = nextNumber
        self.nextBatch = nextBatch
        self.items = items
        self.batches = batches
        try checkRevision(revision)
    }

    /// Checks the revision the board will have after the write.
    func checkRevision(_ revision: Revision) throws(CommentRefusal) {
        guard revision <= .last, Revision.last.value - revision.value >= UInt64(requiredRevisions) else { throw .revisions }
        if let last = batches.last, last.sentRevision > revision { throw .sentRevision(last.number) }
        if let last = batches.last(where: { $0.claimedRevision != nil }), let claim = last.claimedRevision, claim > revision {
            throw .claimedRevision(last.number)
        }
    }
}

extension Comments {
    /// The Open comments across all sheets, each with the picture it follows.
    public func review(in targets: [PanelID: CommentTarget]) throws(CommentRefusal) -> [CommentReview] {
        var seen: [CommentReview] = []
        for item in items where item.state == .open {
            guard let target = targets[item.panel] else { throw .missingPicture(item.number) }
            seen.append(CommentReview(item: item, target: target))
        }
        return seen
    }

    /// The revision of a change that leaves room for the resulting queue.
    private func publication(after revision: Revision, moreClaims: Int = 0) throws(CommentRefusal) -> Revision {
        try checkRevision(revision)
        guard revision < .last, Revision.last.value - revision.value > UInt64(requiredRevisions + moreClaims) else {
            throw .revisions
        }
        return revision.next
    }

    /// A picture may move or take another label while its comment is being written.
    private func checkPicture(_ seen: CommentTarget, for item: Comment, in targets: [PanelID: CommentTarget]) throws(CommentRefusal) {
        guard let live = targets[item.panel] else { throw .missingPicture(item.number) }
        guard live.image == seen.image, live.size == seen.size else { throw .changed(item.number) }
    }

    private func index(of seen: CommentReview, in targets: [PanelID: CommentTarget]) throws(CommentRefusal) -> Int {
        guard seen.item.state == .open, let index = items.firstIndex(of: seen.item) else { throw .changed(seen.item.number) }
        try checkPicture(seen.target, for: seen.item, in: targets)
        return index
    }

    /// A new Open comment takes the next number, even when lower numbers are free.
    public func adding(
        _ text: String, on panel: PanelID, seen: CommentTarget, at: CommentPixel? = nil, drawings: [CommentDrawing] = [],
        in targets: [PanelID: CommentTarget], after revision: Revision
    ) throws(CommentRefusal) -> Self {
        guard nextNumber < Int64.max else { throw .nextNumber(nextNumber) }
        let item = Comment(number: nextNumber, panel: panel, at: at, text: text, drawings: drawings, state: .open)
        var result = try inserting(item, seen: seen, in: targets, after: revision)
        result.nextNumber += 1
        return result
    }

    /// Undo puts an Open comment back at its own number.
    public func restoring(
        _ seen: CommentReview, in targets: [PanelID: CommentTarget], after revision: Revision
    ) throws(CommentRefusal) -> Self {
        let item = seen.item
        guard item.state == .open, item.number > 0, item.number < nextNumber,
              !items.contains(where: { $0.number == item.number }) else { throw .changed(item.number) }
        return try inserting(item, seen: seen.target, in: targets, after: revision)
    }

    private func inserting(
        _ item: Comment, seen: CommentTarget, in targets: [PanelID: CommentTarget], after revision: Revision
    ) throws(CommentRefusal) -> Self {
        guard items.count < 10_000 else { throw .tooManyComments(item.number) }
        guard items.count(where: { $0.state == .open }) < 100 else { throw .tooManyOpen(item.number) }
        try checkPicture(seen, for: item, in: targets)
        try item.check(in: targets)
        _ = try publication(after: revision)
        var result = self
        let index = items.firstIndex { $0.number > item.number } ?? items.endIndex
        result.items.insert(item, at: index)
        return result
    }

    /// Apply words, place and drawings together. A field left out keeps its value.
    public func changing(
        _ seen: CommentReview, text: String? = nil, place: CommentPlacing = .kept, drawings: [CommentDrawing]? = nil,
        in targets: [PanelID: CommentTarget], after revision: Revision
    ) throws(CommentRefusal) -> Self {
        let index = try index(of: seen, in: targets)
        let item = items[index]
        let edited = Comment(number: item.number, panel: item.panel, at: place.pixel(from: item.at), text: text ?? item.text,
                             drawings: drawings ?? item.drawings, state: .open)
        guard edited != item else { return self }
        try edited.check(in: targets)
        _ = try publication(after: revision)
        var result = self
        result.items[index] = edited
        return result
    }

    /// Remove only the Open comment the person saw.
    public func removing(
        _ seen: CommentReview, in targets: [PanelID: CommentTarget], after revision: Revision
    ) throws(CommentRefusal) -> Self {
        let index = try index(of: seen, in: targets)
        _ = try publication(after: revision)
        var result = self
        result.items.remove(at: index)
        return result
    }

    /// Send all Open comments together, with the exact sheet, label and image reviewed for each.
    public func sending(
        _ reviewed: [CommentReview], in targets: [PanelID: CommentTarget], after revision: Revision
    ) throws(CommentRefusal) -> Self {
        let live = try review(in: targets)
        for (now, seen) in zip(live, reviewed) where now != seen { throw .changed(seen.item.number) }
        if reviewed.count > live.count { throw .changed(reviewed[live.count].item.number) }
        if live.count > reviewed.count { throw .changed(live[reviewed.count].item.number) }
        guard !live.isEmpty else { return self }
        guard batches.count < 10_000 else { throw .tooManyBatches(nextBatch) }
        guard nextBatch < Int64.max else { throw .nextBatch(nextBatch) }
        let sent = try publication(after: revision, moreClaims: 1)
        var result = self
        for index in items.indices where items[index].state == .open {
            let item = items[index]
            guard let target = targets[item.panel] else { throw .missingPicture(item.number) }
            result.items[index] = item.with(.sent(batch: nextBatch, target: target))
        }
        result.batches.append(CommentBatch(number: nextBatch, sentRevision: sent, items: live.map(\.item.number), claimedRevision: nil))
        result.nextBatch += 1
        return result
    }

    /// Claim the oldest batch still waiting, including any comments already Done.
    public func claiming(after revision: Revision) throws(CommentRefusal) -> Self {
        guard let index = batches.firstIndex(where: { $0.claimedRevision == nil }) else { return self }
        let claimed = try publication(after: revision, moreClaims: -1)
        let batch = batches[index]
        var result = self
        result.batches[index] = CommentBatch(number: batch.number, sentRevision: batch.sentRevision,
                                             items: batch.items, claimedRevision: claimed)
        return result
    }

    /// Mark distinct Sent comments Done at the revision the writer read, leaving their delivery alone.
    public func finishing(
        _ replies: [(number: Int64, reply: String?)], expecting expected: Revision, after revision: Revision
    ) throws(CommentRefusal) -> Self {
        guard expected == revision else { throw .revisionConflict }
        guard (1...100).contains(replies.count) else { throw .replyCount }
        var seen: Set<Int64> = []
        var result = self
        for (number, reply) in replies {
            guard seen.insert(number).inserted else { throw .repeated(number) }
            guard let index = items.firstIndex(where: { $0.number == number }),
                  case .sent(let batch, let target) = items[index].state else { throw .notSent(number) }
            let done = items[index].with(.done(batch: batch, target: target, reply: reply))
            try done.check(in: [:])
            result.items[index] = done
        }
        _ = try publication(after: revision)
        return result
    }
}
