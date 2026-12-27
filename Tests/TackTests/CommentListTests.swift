import Testing
@testable import TackCore
import TackViewer

private let amber = PanelID(rawValue: "p-00000000-0000-4000-8000-000000000001")!
private let gone = PanelID(rawValue: "p-00000000-0000-4000-8000-000000000002")!
private let other = PanelID(rawValue: "p-00000000-0000-4000-8000-000000000003")!
private let second = SheetID(rawValue: "s-00000000-0000-4000-8000-000000000002")!
private let image = ImageRef(path: "images/\(String(repeating: "a", count: 64)).png")!
private let size = PixelSize(width: 200, height: 100)!
private let frozen = CommentTarget(sheet: .initial, label: BoardLabel("Amber"), image: image, size: size)

private func round(_ id: PanelID, _ label: String?) -> Round {
    let panel = Panel(id: id, label: label, image: image, size: size)
    return Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel])!
}

private let sheets = [
    BoardSheet(id: .initial, name: SheetName("X")!, rounds: [], marks: []),
    BoardSheet(id: second, name: SheetName("Y")!, rounds: [round(other, "Amber"), round(amber, nil)], marks: []),
]
private let pictures = CommentTarget.pictures(in: sheets)

private func review() throws -> Comments {
    func item(_ number: Int64, _ panel: PanelID, _ state: TackCore.Comment.State) -> TackCore.Comment {
        TackCore.Comment(number: number, panel: panel, at: nil, text: "Light\nhere", drawings: [], state: state)
    }
    let items = [
        item(1, gone, .done(batch: 1, target: frozen, reply: "Fixed.")),
        item(2, amber, .sent(batch: 2, target: frozen)),
        item(3, amber, .sent(batch: 2, target: frozen)),
        item(4, amber, .done(batch: 2, target: frozen, reply: nil)),
        item(5, amber, .open), item(6, other, .open), item(7, amber, .open),
    ]
    let batches = [
        CommentBatch(number: 1, sentRevision: Revision(2), items: [1], claimedRevision: Revision(3)),
        CommentBatch(number: 2, sentRevision: Revision(5), items: [2, 3, 4], claimedRevision: nil),
    ]
    return try Comments(nextNumber: 8, nextBatch: 3, items: items, batches: batches, targets: pictures, revision: Revision(7))
}

@Test("A moved picture reveals on its new sheet but keeps its sent label. A namesake cannot stand in for one gone.")
func commentRowTargets() throws {
    let list = try CommentList(review(), sheets: sheets)
    #expect(list.open.map(\.item.number) == [5, 6, 7])
    #expect(list.buttonCount == "3" && list.sendTitle == "Send 3")
    let live = try #require(list.open.first)
    #expect(live.accessibilityLabel == "#5, Open, Y, Picture 2, Light\nhere")
    #expect(live.canEdit && live.canRemove && live.revealSheet == second)
    let sent = try #require(list.batches.first?.sent.first)
    #expect(sent.accessibilityLabel == "#2, Sent, X, Amber, Light\nhere")
    #expect(sent.revealSheet == second && !sent.canEdit && !sent.canRemove)
    #expect(list.done.map(\.item.number) == [1, 4])
    let missing = try #require(list.done.first)
    #expect(missing.revealSheet == nil && !missing.canEdit && !missing.canRemove)
    #expect(missing.target == frozen)
    #expect(missing.accessibilityLabel == "#1, Done, X, Amber (deleted), Light\nhere, Reply: Fixed.")
}

@Test("Sent groups run newest first and a claimed batch keeps Copy Again even with every comment Done")
func commentBatchHeadings() throws {
    let board = try review()
    let sent = try board.sending(board.review(in: pictures), in: pictures, after: Revision(7))
    let list = try CommentList(sent, sheets: sheets)
    #expect(list.batches.map(\.heading) == ["Batch 3 · Queued", "Batch 2 · Queued", "Batch 1 · Claimed by waiter"])
    #expect(list.batches.map { $0.sent.map(\.item.number) } == [[5, 6, 7], [2, 3], []])
    #expect(list.batches.map(\.copyLabel) == ["Copy Again, batch 3", "Copy Again, batch 2", "Copy Again, batch 1"])
    #expect(list.buttonCount == "0" && list.sendTitle == "Send")
}

@Test("A claim read before Send ends cannot undo the claim or change which batch needs copying")
func commentClaimBeforeSendEnds() throws {
    let board = try review().claiming(after: Revision(7))
    let start = try CommentList(board, sheets: sheets)
    let sent = try board.sending(board.review(in: pictures), in: pictures, after: Revision(8))
    let batch = try #require(sent.batches.last)
    let claimed = try CommentList(sent.claiming(after: Revision(9)), sheets: sheets)
    var send = CommentSend()
    let began = send.begin(start)
    let repeated = send.begin(start)
    #expect(began && !repeated)
    #expect(send.published(batch, waiter: .waiting, earlierQueued: false) == nil)
    #expect(send.message(in: claimed) == "Claimed by waiter")
    #expect(claimed.batches.first?.heading == "Batch 3 · Claimed by waiter")
    let empty = send.begin(claimed)
    #expect(!empty)
    #expect(CommentSend().message(in: claimed) == nil)
}

@Test("A waiter busy with batch 2 leaves one copy of batch 3 for chat. A refresh never requests another.")
func commentCopyOnce() throws {
    let board = try review()
    let start = try CommentList(board, sheets: sheets)
    let sent = try board.sending(board.review(in: pictures), in: pictures, after: Revision(7))
    let batch = try #require(sent.batches.last)
    let refreshed = try CommentList(sent, sheets: sheets)
    var send = CommentSend()
    let began = send.begin(start)
    #expect(began)
    #expect(send.published(batch, waiter: .waiting, earlierQueued: true) == 3)
    #expect(send.published(batch, waiter: .waiting, earlierQueued: true) == nil)
    #expect(send.message(in: refreshed) == nil)
    send.copied(true, batch: 3)
    #expect(send.message(in: refreshed) == "An earlier batch is waiting. Copied for your chat.")
    let next = try sent.adding("Next", on: other, seen: #require(pictures[other]), in: pictures, after: Revision(8))
    #expect(try send.message(in: CommentList(next, sheets: sheets)) == nil)
    var reopened = CommentSend()
    #expect(reopened.published(batch, waiter: .absent, earlierQueued: false) == nil)
    let again = reopened.begin(start)
    #expect(again)
    #expect(reopened.published(batch, waiter: .absent, earlierQueued: true) == 3)
    reopened.copied(false, batch: 3)
    #expect(reopened.message(in: refreshed) == "Couldn’t copy. Your comments are queued.")
    let claimed = try CommentList(sent.claiming(after: Revision(8)).claiming(after: Revision(9)), sheets: sheets)
    #expect(reopened.message(in: claimed) == "Couldn’t copy. Claimed by waiter.")
}

@Test("A failed probe cannot promise a copy or a claim")
func commentWaitingWords() throws {
    let board = try review()
    let start = try CommentList(board, sheets: sheets)
    let sent = try board.sending(board.review(in: pictures), in: pictures, after: Revision(7))
    let batch = try #require(sent.batches.last)
    let list = try CommentList(sent, sheets: sheets)
    #expect(CommentWaiter.waiting.line == "An agent is waiting")
    #expect(CommentWaiter.absent.line == "No agent is waiting")
    #expect(CommentWaiter.unknown.line == "Waiting status unknown")
    var uncertain = CommentSend()
    let began = uncertain.begin(start)
    #expect(began)
    #expect(uncertain.published(batch, waiter: .unknown, earlierQueued: false) == nil)
    #expect(uncertain.message(in: list) == "Waiting status unknown")
    var absent = CommentSend()
    let started = absent.begin(start)
    #expect(started)
    #expect(absent.published(batch, waiter: .absent, earlierQueued: true) == 3)
    absent.copied(true, batch: 3)
    #expect(absent.message(in: list) == "No agent is waiting. Copied for your chat, and kept for the next agent that waits.")
}

@Test("The pictures decide whose comments, and the Open comments decide how many")
func commentDeletionWords() throws {
    let list = try CommentList(review(), sheets: sheets)
    #expect(list.deletion(of: [gone]) == nil)
    #expect(list.deletion(of: [other]) == "Its open comment is deleted with it.")
    #expect(list.deletion(of: [amber]) == "Its 2 open comments are deleted with it.")
    #expect(list.deletion(of: [other, gone]) == "Their open comment is deleted with them.")
    #expect(list.deletion(of: [other, amber]) == "Their 3 open comments are deleted with them.")
}

@Test("Badges follow the picture across sheets, interleaving Sent, Done and Open by number and leaving out deleted pictures")
func commentBadgesFollowPicture() throws {
    let target = try #require(pictures[amber])
    let board = try review().adding("Pin", on: amber, seen: target, at: CommentPixel(x: 0, y: 1),
                                    in: pictures, after: Revision(7))
    let list = try CommentList(board, sheets: sheets)
    #expect(list.badges(on: .initial).isEmpty)
    let badges = list.badges(on: second)
    #expect(badges[gone] == nil)
    #expect(badges[other]?.items.map(\.number) == [6])
    let group = try #require(badges[amber])
    #expect(group.items.map(\.number) == [2, 3, 4, 5, 7, 8])
    #expect(group.items.filter(\.isDone).map(\.number) == [4])
    #expect(group.items.filter(\.isPin).map(\.number) == [8])
}

@Test("A pin stands on its pixel also while the label over its picture is out of sight, goes where its comment goes, and takes no place beside that label")
func pinGoesWithItsPixel() throws {
    let target = try #require(pictures[amber])
    let layout = BoardLayout(rounds: sheets[1].rounds)
    let image = try #require(layout.placements.first { $0.panel.id == amber }).imageFrame
    // The picture's top left corner is in the view's top edge, 10 points from its left.
    let drawn = DrawnBoard(
        layout: layout, projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 10 - image.minX, y: -image.minY))),
        viewport: Viewport(size: ViewSize(width: 300, height: 200), backingScale: 1))
    var before: [PanelID: CommentList.Badges] = [:]
    for (x, tip) in [(0, 10.5), (1, 11.5)] {
        let board = try review().adding("Pin", on: amber, seen: target, at: CommentPixel(x: x, y: 1), in: pictures, after: Revision(7))
        let groups = try CommentList(board, sheets: sheets).badges(on: second)
        #expect(groups != before)
        before = groups
        var shown: [PinBadge] = []
        SheetPins(groups, layout: layout).put(on: drawn, into: &shown)
        #expect(shown.map(\.number) == [8] && shown.first?.tip == ViewPoint(x: tip, y: 1.5))
        let labels = try #require(groups[amber]).ofWhole
        #expect(labels.items.map(\.number) == [2, 3, 4, 5, 7] && labels.overflow(in: 5) == 0)
    }
}

@Test("The count of comments left takes one place itself only when the numbers do not all fit")
func commentBadgeOverflow() throws {
    let list = try CommentList(review(), sheets: sheets)
    let group = try #require(list.badges(on: second)[amber])
    #expect(group.overflow(in: 6) == 0)
    #expect(group.overflow(in: 5) == 0)
    #expect(group.overflow(in: 4) == 2)
    #expect(group.overflow(in: 3) == 3)
    #expect(group.overflow(in: 1) == 5)
}
