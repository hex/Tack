import TackCore

/// What the Comments card shows across the sheets of one board.
public struct CommentList: Equatable, Sendable {
    /// A comment as it reads in the list, and where to find its picture now.
    public struct Row: Equatable, Sendable {
        public let item: Comment
        /// The picture as sent for Sent and Done, as it is now for Open.
        public let target: CommentTarget
        public let sheet: String
        public let picture: String
        /// Nil when the picture is gone. Reveal by the item's panel id on this sheet.
        public let revealSheet: SheetID?
        /// Whether the picture is on the board as it was drawn on, and shows the shapes.
        public let showsDrawings: Bool

        public var canEdit: Bool { item.state == .open }
        public var canRemove: Bool { item.state == .open }
        public var text: String { item.text }
        /// Each shape drawn on the picture, in paint order, with its ends in pixels of that.
        public var drawings: [String] { item.drawings.map { "\($0.kind) \($0.ends)" } }
        /// The same for the list: how many there are, or each one where `isWhole` or the picture no longer shows them. Nil without any.
        public func drawn(isWhole: Bool) -> String? {
            guard !drawings.isEmpty else { return nil }
            if isWhole || !showsDrawings { return drawings.joined(separator: "\n") }
            return drawings.count == 1 ? "1 drawing" : "\(drawings.count) drawings"
        }

        public var reply: String? {
            guard case .done(_, _, let reply) = item.state else { return nil }
            return reply
        }

        public var state: String {
            switch item.state {
            case .open: "Open"
            case .sent: "Sent"
            case .done: "Done"
            }
        }

        /// The full words, even when the row has room for only the start of them.
        public var accessibilityLabel: String {
            var words = "#\(item.number), \(state), \(sheet), \(picture)"
            if let at = item.at { words += ", pin (\(at.x),\(at.y)) from top left" }
            words += ", \(text)"
            if let reply, !reply.isEmpty { words += ", Reply: \(reply)" }
            return words
        }
    }

    /// The heading stays even when every row under it has moved to Done.
    public struct Batch: Equatable, Sendable {
        public let batch: CommentBatch
        public let sent: [Row]

        public var status: String { batch.claimedRevision == nil ? "Queued" : "Claimed by waiter" }
        public var heading: String { "Batch \(batch.number) · \(status)" }
        public var copyLabel: String { "Copy Again, batch \(batch.number)" }
    }

    public let open: [Row]
    /// Newest first. Copy Again takes the whole batch by number, including its Done comments.
    public let batches: [Batch]
    public let done: [Row]

    /// One number of a picture: on its pixel for a pin, or else beside the label. It is grey once Done.
    public struct Badge: Equatable, Sendable {
        public let number: Int64
        /// The pixel the comment is on; nil for one on the whole picture.
        public let at: CommentPixel?
        public let isDone: Bool
        public var isPin: Bool { at != nil }
    }

    /// The comments on one picture, in number order across all three sections.
    public struct Badges: Equatable, Sendable {
        public fileprivate(set) var items: [Badge] = []

        /// The numbers beside the label: those of the comments on the whole picture.
        public var ofWhole: Badges { Badges(items: items.filter { !$0.isPin }) }

        /// How many the last place stands for, or zero when every number fits.
        public func overflow(in places: Int) -> Int {
            places >= items.count ? 0 : items.count - (max(1, places) - 1)
        }
    }

    private let bySheet: [SheetID: [PanelID: Badges]]

    /// A sent comment still belongs on the picture where it is now, even on another sheet.
    public func badges(on sheet: SheetID) -> [PanelID: Badges] { bySheet[sheet] ?? [:] }

    /// Whether a comment on a pixel has its picture on the board.
    public var hasPins: Bool { bySheet.values.contains { $0.values.contains { $0.items.contains(where: \.isPin) } } }

    /// Whether a comment has shapes that show on its picture once it is chosen.
    public var hasDrawings: Bool {
        [open, batches.flatMap(\.sent), done].contains { $0.contains { $0.showsDrawings && !$0.item.drawings.isEmpty } }
    }

    /// The comment `number`, in whichever section it is; nil when it is not there.
    public func row(_ number: Int64) -> Row? {
        [open, batches.flatMap(\.sent), done].lazy.compactMap { $0.first { $0.item.number == number } }.first
    }

    public var buttonCount: String { String(open.count) }
    public var sendTitle: String { open.isEmpty ? "Send" : "Send \(buttonCount)" }

    /// The sheets and comments belong to the same reading. Only an Open comment needs its picture to be there.
    public init(_ comments: Comments, sheets: [BoardSheet]) throws(CommentRefusal) {
        let pictures = CommentTarget.pictures(in: sheets)
        var names: [SheetID: String] = [:]
        var positions: [PanelID: Int] = [:]
        for sheet in sheets {
            names[sheet.id] = sheet.name.rawValue
            var position = 0
            for round in sheet.rounds {
                for panel in round.panels {
                    position += 1
                    positions[panel.id] = position
                }
            }
        }

        var open: [Row] = []
        var sent: [Int64: [Row]] = [:]
        var done: [Row] = []
        var badges: [SheetID: [PanelID: Badges]] = [:]
        for item in comments.items {
            let live = pictures[item.panel]
            guard let target = item.state.target ?? live else { throw .missingPicture(item.number) }
            // A person knows a picture by its label or its place, never by its id.
            let picture = switch positions[item.panel] {
            case let position?: target.label?.text ?? "Picture \(position)"
            case nil: target.label.map { "\($0.text) (deleted)" } ?? "Deleted picture"
            }
            let row = Row(item: item, target: target, sheet: names[target.sheet] ?? "Deleted sheet",
                          picture: picture, revealSheet: live?.sheet,
                          showsDrawings: live?.image == target.image && live?.size == target.size)
            switch item.state {
            case .open: open.append(row)
            case .sent(let number, _): sent[number, default: []].append(row)
            case .done: done.append(row)
            }
            if let live {
                let isDone = if case .done = item.state { true } else { false }
                let badge = Badge(number: item.number, at: item.at, isDone: isDone)
                badges[live.sheet, default: [:]][item.panel, default: Badges()].items.append(badge)
            }
        }
        bySheet = badges
        self.open = open
        batches = comments.batches.reversed().map { Batch(batch: $0, sent: sent[$0.number] ?? []) }
        self.done = done
    }

    /// Of a board without comments.
    public static let empty = CommentList()

    private init() {
        (open, batches, done, bySheet) = ([], [], [], [:])
    }

    /// The comments of `board`. Reading or writing it already refused an Open comment without its picture.
    public init(of board: Board) {
        guard !board.comments.items.isEmpty else {
            self = .empty
            return
        }
        do {
            self = try CommentList(board.comments, sheets: board.sheets)
        } catch {
            preconditionFailure("revision \(board.revision.value) has an Open comment without its picture: \(error)")
        }
    }

    /// What is told once of the comments that are Done here and were not in `earlier`, a reading before; nil when there are none.
    /// A single one has its reply with it. The replies to several are in the list.
    public func answers(since earlier: CommentList) -> String? {
        let known = Set(earlier.done.map(\.item.number))
        let answered = done.filter { !known.contains($0.item.number) }
        guard let first = answered.first else { return nil }
        guard answered.count == 1 else { return "\(answered.count) comments are done." }
        let news = "Comment #\(first.item.number) is done."
        guard let reply = first.reply, !reply.isEmpty else { return news }
        return "\(news) \(reply)"
    }

    /// The sentence after the question about deleting these pictures and their attached marks.
    public func deletion(of pictures: Set<PanelID>) -> String? {
        let count = open.count { pictures.contains($0.item.panel) }
        guard count > 0 else { return nil }
        let comments = count == 1 ? "open comment is" : "\(count) open comments are"
        return pictures.count == 1 ? "Its \(comments) deleted with it." : "Their \(comments) deleted with them."
    }
}

extension BoardSheet {
    /// What a person knows `picture` by: its label, or else its place on the sheet. Nil when it is not on it.
    public func name(of picture: PanelID) -> String? {
        let panels = rounds.flatMap(\.panels)
        guard let index = panels.firstIndex(where: { $0.id == picture }) else { return nil }
        return panels[index].label.flatMap(BoardLabel.init)?.text ?? "Picture \(index + 1)"
    }
}

/// What the card knows about a waiter for this board.
public enum CommentWaiter: Equatable, Sendable {
    case waiting, absent, unknown

    public var line: String {
        switch self {
        case .waiting: "An agent is waiting"
        case .absent: "No agent is waiting"
        case .unknown: "Waiting status unknown"
        }
    }
}

/// One window's Send button. Only the end of a Send started here can ask for a copy.
public struct CommentSend: Sendable {
    private enum Result: Sendable {
        case queued, unknown, failed
        case copying(earlier: Bool), copied(earlier: Bool)
    }

    private var pending: [Int64]?
    private var last: (batch: Int64, result: Result)?

    public init() {}

    public var isPending: Bool { pending != nil }

    /// True once for a press with Open comments to send.
    public mutating func begin(_ list: CommentList) -> Bool {
        guard !isPending, !list.open.isEmpty else { return false }
        pending = list.open.map(\.item.number)
        last = nil
        return true
    }

    /// The write failed or its outcome is in doubt. A reading alone never asks for a copy.
    public mutating func cancel() {
        pending = nil
    }

    /// The batch to copy once, if any. Both facts about the queue are from the write under lock.
    /// A claim can already be on screen by the time the write reports back.
    public mutating func published(_ batch: CommentBatch, waiter: CommentWaiter, earlierQueued: Bool) -> Int64? {
        guard pending == batch.items else { return nil }
        pending = nil
        switch waiter {
        case .unknown:
            last = (batch.number, .unknown)
        case .waiting where !earlierQueued:
            last = (batch.number, .queued)
        case .absent, .waiting:
            last = (batch.number, .copying(earlier: waiter == .waiting))
            return batch.number
        }
        return nil
    }

    /// The card closed: when it is back it says who waits then.
    public mutating func forget() {
        last = nil
    }

    /// The clipboard answered for this batch.
    public mutating func copied(_ success: Bool, batch: Int64) {
        guard let last, last.batch == batch, case .copying(let earlier) = last.result else { return }
        self.last = (batch, success ? .copied(earlier: earlier) : .failed)
    }

    /// Only a recorded claim says a waiter took the batch. Once there are comments to send again it is about those.
    public func message(in list: CommentList) -> String? {
        guard let last, list.open.isEmpty else { return nil }
        if let batch = list.batches.first(where: { $0.batch.number == last.batch }), batch.batch.claimedRevision != nil {
            if case .failed = last.result { return "Couldn’t copy. Claimed by waiter." }
            return batch.status
        }
        return switch last.result {
        case .queued: "Queued"
        case .unknown: CommentWaiter.unknown.line
        case .copying: nil
        case .copied(false): "No agent is waiting. Copied for your chat, and kept for the next agent that waits."
        case .copied(true): "An earlier batch is waiting. Copied for your chat."
        case .failed: "Couldn’t copy. Your comments are queued."
        }
    }
}
