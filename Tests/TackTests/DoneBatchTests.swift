import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private func batch(_ text: String, for board: CommentedBoard) throws -> DoneBatch {
    let file = board.folder.url.appending(path: "done.json")
    try Data(text.utf8).write(to: file)
    return try DoneBatch.read(.file(file), boardPath: board.url.filePath)
}

@Test("A write to another sheet makes the reply stale and leaves the board at 10")
func staleDoneBatch() throws {
    let board = try CommentedBoard("A")
    try board.comment([5: "A"], at: 8)
    try board.send()
    let reply = try batch(#"{"revision":9,"ops":[{"number":5,"reply":"Softened in B."}]}"#, for: board)
    try board.run("add", "Review.tack", "--new-sheet", "Other", "A.png=B")
    let before = try board.bytes
    #expect(try board.onDisk.revision == Revision(10))
    #expect(throws: TackError.comments(.revisionConflict, board: board.url.filePath)) { try board.opened.done(reply) }
    #expect(try board.bytes == before)
}

@Test("An Open comment between two Sent ones refuses all three replies")
func openCommentRefusesDoneBatch() throws {
    let board = try CommentedBoard("A")
    try board.comment([5: "A", 6: "A"])
    try board.send()
    _ = try board.opened.addComment("More", on: board.picture("A"), seen: board.shown("A"))
    let before = try board.bytes
    let replies = try batch(#"{"revision":9,"ops":[{"number":5},{"number":7},{"number":6}]}"#, for: board)
    #expect(throws: TackError.comments(.notSent(7), board: board.url.filePath)) { try board.opened.done(replies) }
    #expect(try board.bytes == before)
}

@Test("Done keeps reply order in the receipt and leaves one delivery in the original order")
func doneBeforeClaim() throws {
    let board = try CommentedBoard("A")
    let identity = try board.identity
    defer { removeRegistration(of: identity) }
    try board.comment([5: "A", 6: "A"], at: 8)
    try board.send()
    let replies = try batch(#"{"revision":9,"ops":[{"number":6},{"number":5,"reply":"$HOME * Softened in B."}]}"#, for: board)
    let receipt = try board.opened.done(replies)
    #expect(receipt.board == board.url.filePath)
    #expect(receipt.revision == 10)
    #expect(receipt.done == [6, 5])
    let folder = try board.opened
    let delivery = try folder.wait(until: .now, in: .current())
    let data = try JSONEncoder().encode(delivery)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["batch"] as? Int == 3)
    #expect(json["revision"] as? Int == 11)
    #expect(json["new"] as? Bool == true)
    let items = try #require(json["comments"] as? [[String: Any]])
    try #require(items.compactMap { $0["number"] as? Int } == [5, 6])
    #expect(items.allSatisfy { $0["done"] as? Bool == true })
    #expect(items[0]["reply"] as? String == "$HOME * Softened in B.")
    #expect(items[1]["reply"] == nil)
    #expect(throws: TackError.waitTimeout(board: folder.path)) { try folder.wait(until: .now, in: .current()) }
}

@Test("tack done marks a comment Done with its reply and prints the revision written and the numbers. The same batch again is refused for its revision, and at the next one for its comment")
func doneCommand() throws {
    let board = try CommentedBoard("A")
    try board.comment([5: "A", 6: "A"], at: 8)
    try board.send()
    let path = board.url.filePath
    func done(at revision: Int) throws -> CommandResult {
        let file = board.folder.url.appending(path: "done.json")
        try Data(#"{"revision":\#(revision),"ops":[{"number":5,"reply":"Softened."}]}"#.utf8).write(to: file)
        return try tack(["done", "Review.tack", "-"], in: board.folder, stdin: file.filePath)
    }
    let first = try done(at: 9)
    #expect(first.status == 0 && first.stderr == "")
    #expect(try JSONSerialization.jsonObject(with: Data(first.stdout.utf8)) as? NSDictionary
        == ["board": path, "revision": 10, "done": [5]] as NSDictionary)
    let after = try board.onDisk
    #expect(CommentList(of: after).done.map(\.reply) == ["Softened."])
    #expect(after.comments.items.map(\.number) == [5, 6] && after.comments.items[1].state.batch == 3)
    let bytes = try board.bytes
    for (revision, code, message) in [
        (9, "revision-conflict", "The board revision changed. Run tack comments '\(path)' and rebuild the batch."),
        (10, "comment-not-sent", "Comment 5 is missing, Open or already Done. Run tack comments '\(path)' and choose Sent comments."),
    ] {
        #expect(try done(at: revision) == CommandResult(status: 1, stdout: "", stderr: errorLine(code, message)))
    }
    #expect(try board.bytes == bytes)
}

@Test("The batch names the exact field of an unknown key, a repeated key or a bad reply")
func doneBatchFields() throws {
    let board = try CommentedBoard("A")
    let long = String(repeating: "é", count: 257)
    for (fields, field) in [
        (#""extra":true"#, "extra"), (#""number":6"#, "number"),
        (#""reply":"one\ntwo""#, "reply"), (#""reply":"\#(long)""#, "reply"),
    ] {
        do {
            _ = try batch(#"{"revision":9,"ops":[{"number":5,\#(fields)}]}"#, for: board)
            Issue.record("Accepted \(field)")
        } catch let TackError.invalidEdit(_, at, problem) {
            if field == "number" {
                #expect(at == ".ops[0]")
                #expect(problem.contains(#"repeated key "number""#))
            } else {
                #expect(at == ".ops[0].\(field)")
            }
        }
    }
}
