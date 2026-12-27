import Testing
@testable import TackCore

private let picture = PanelID(rawValue: "p-00000000-0000-4000-8000-000000000001")!
private let target = CommentTarget(
    sheet: .initial, label: BoardLabel("A"), image: ImageRef(path: "images/\(String(repeating: "a", count: 64)).png")!,
    size: PixelSize(width: 922, height: 2054)!)
private let pictures = [picture: target]

private func five() throws -> Comments {
    let item = TackCore.Comment(number: 5, panel: picture, at: nil, text: "Café", drawings: [], state: .open)
    return try Comments(nextNumber: 6, nextBatch: 3, items: [item], batches: [], targets: pictures, revision: Revision(7))
}

@Test("Removing and restoring an Open comment never gives its number to another")
func restoredCommentNumbers() throws {
    let original = try five()
    let seen = try #require(try original.review(in: pictures).first)
    let removed = try original.removing(seen, in: pictures, after: Revision(7))
    #expect(removed.items.isEmpty && removed.nextNumber == 6)
    let added = try removed.adding("B", on: picture, seen: target, in: pictures, after: Revision(8))
    #expect(added.items.map(\.number) == [6])
    let restored = try added.restoring(seen, in: pictures, after: Revision(9))
    let more = try restored.adding("C", on: picture, seen: target, in: pictures, after: Revision(10))
    #expect(more.items.map(\.number) == [5, 6, 7])
    #expect(more.items.map(\.text) == ["Café", "B", "C"])
    #expect(more.nextNumber == 8 && more.openPanels == [picture])
}

@Test("Send refuses a change of spelling even when the words look the same")
func staleCommentReview() throws {
    let original = try five()
    let reviewed = try original.review(in: pictures)
    let seen = try #require(reviewed.first)
    let renamed = CommentTarget(sheet: .initial, label: BoardLabel("B"), image: target.image, size: target.size)
    #expect(throws: CommentRefusal.changed(5)) {
        try original.sending(reviewed, in: [picture: renamed], after: Revision(7))
    }
    let changed = try original.changing(seen, text: "Cafe\u{301}", in: pictures, after: Revision(7))
    #expect(throws: CommentRefusal.changed(5)) {
        try changed.sending(reviewed, in: pictures, after: Revision(8))
    }
    #expect(changed.items.map { Array($0.text.utf8) } == [[67, 97, 102, 101, 204, 129]])
    #expect(changed.batches.isEmpty && changed.nextBatch == 3 && changed.nextNumber == 6)
    #expect(throws: CommentRefusal.changed(5)) { try changed.removing(seen, in: pictures, after: Revision(8)) }
}

@Test("Two sends of one review make one batch, with one revision left for the waiter")
func sendCommentsOnce() throws {
    let original = try five()
    let reviewed = try original.review(in: pictures)
    let sent = try original.sending(reviewed, in: pictures, after: Revision(7))
    #expect(sent.batches == [CommentBatch(number: 3, sentRevision: Revision(8), items: [5], claimedRevision: nil)])
    #expect(sent.items.map(\.state) == [.sent(batch: 3, target: target)])
    #expect(sent.nextBatch == 4 && sent.openPanels.isEmpty && sent.frozenImages == [target.image])
    #expect(throws: CommentRefusal.changed(5)) { try sent.sending(reviewed, in: pictures, after: Revision(8)) }
    #expect(try sent.sending([], in: pictures, after: Revision(8)) == sent)
    #expect(throws: CommentRefusal.revisions) {
        try original.sending(reviewed, in: pictures, after: Revision(Revision.last.value - 1))
    }
}

@Test("Each claim takes the oldest queued batch")
func claimCommentsInOrder() throws {
    let original = try five()
    let sent = try original.sending(original.review(in: pictures), in: pictures, after: Revision(7))
    let added = try sent.adding("B", on: picture, seen: target, in: pictures, after: Revision(8))
    let both = try added.sending(added.review(in: pictures), in: pictures, after: Revision(9))
    #expect(both.requiredRevisions == 2)
    let first = try both.claiming(after: Revision(10))
    #expect(first.batches.map(\.claimedRevision) == [Revision(11), nil])
    #expect(first.requiredRevisions == 1)
    let second = try first.claiming(after: Revision(11))
    #expect(second.batches.map(\.claimedRevision) == [Revision(11), Revision(12)])
    #expect(second.requiredRevisions == 0)
    #expect(try second.claiming(after: Revision(12)) == second)
}

@Test("Stored comments need a batch, at most 32 drawings, a pixel in the picture and an unused next number")
func storedCommentRules() throws {
    let segment = try #require(MarkSegment(from: MarkPoint(x: 0, y: 0)!, to: MarkPoint(x: 922, y: 2054)!))
    let arrow = CommentDrawing.arrow(segment, Stroke(width: MarkLength(2)!, color: MarkColor("#abcdef")!))
    func read(
        _ state: TackCore.Comment.State, x: Int = 921, count: Int = 32, next: Int64 = 6, batches: [CommentBatch] = []
    ) throws -> Comments {
        let item = TackCore.Comment(
            number: 5, panel: picture, at: CommentPixel(x: x, y: 2053), text: "A",
            drawings: Array(repeating: arrow, count: count), state: state)
        return try Comments(nextNumber: next, nextBatch: 4, items: [item], batches: batches,
                            targets: state == .open ? pictures : [:], revision: Revision(9))
    }
    #expect(try read(.open).items.first?.drawings.count == 32)
    #expect(throws: CommentRefusal.membership(comment: 5, batch: 3)) { try read(.sent(batch: 3, target: target)) }
    #expect(throws: CommentRefusal.drawings(5)) { try read(.open, count: 33) }
    #expect(throws: CommentRefusal.pixel(5)) { try read(.open, x: 922) }
    #expect(throws: CommentRefusal.nextNumber(5)) { try read(.open, next: 5) }
    let batch = CommentBatch(number: 3, sentRevision: Revision(8), items: [5], claimedRevision: Revision(9))
    #expect(try read(.sent(batch: 3, target: target), batches: [batch]).frozenImages == [target.image])
    #expect(throws: CommentRefusal.membership(comment: 5, batch: 3)) { try read(.open, batches: [batch]) }
    let early = CommentBatch(number: 3, sentRevision: Revision(8), items: [5], claimedRevision: Revision(8))
    #expect(throws: CommentRefusal.claimedRevision(3)) { try read(.sent(batch: 3, target: target), batches: [early]) }
}

@Test("Done leaves delivery alone", arguments: [false, true])
func doneKeepsClaim(claimed: Bool) throws {
    let original = try five()
    let sent = try original.sending(original.review(in: pictures), in: pictures, after: Revision(7))
    let before = claimed ? try sent.claiming(after: Revision(8)) : sent
    let revision = Revision(claimed ? 9 : 8)
    let done = try before.finishing([(5, "Fixed")], expecting: revision, after: revision)
    #expect(done.items.map(\.state) == [.done(batch: 3, target: target, reply: "Fixed")])
    #expect(done.batches.map(\.claimedRevision) == [claimed ? Revision(9) : nil])
    #expect(done.requiredRevisions == (claimed ? 0 : 1))
    #expect(done.frozenImages == [target.image])
    #expect(throws: CommentRefusal.reply(5)) {
        try before.finishing([(5, "Two\nlines")], expecting: revision, after: revision)
    }
    #expect(throws: CommentRefusal.revisionConflict) {
        try before.finishing([(5, nil)], expecting: Revision(7), after: revision)
    }
}
