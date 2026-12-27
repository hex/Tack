import Foundation
@testable import TackCore
import Testing

private let markA = "m-00000000-0000-4000-8000-000000000001"
private let markB = "m-00000000-0000-4000-8000-000000000002"
private let markC = "m-00000000-0000-4000-8000-000000000003"
private let markD = "m-00000000-0000-4000-8000-000000000004"
private let markE = "m-00000000-0000-4000-8000-000000000005"
private let markF = "m-00000000-0000-4000-8000-000000000006"
private let markG = "m-00000000-0000-4000-8000-000000000007"

/// `text` parsed as JSON, to compare documents whatever their key order and spacing. An extra or a
/// missing key makes two documents differ; so does the order of an array.
private func json(_ text: String) throws -> NSObject {
    try #require(JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) as? NSObject)
}

/// An op of `kind` that sends `record` without its styles, all of which are their defaults.
private func op(_ kind: String, _ record: [String: Any]) -> [String: Any] {
    var op = record.filter { !["size", "width", "color", "fill"].contains($0.key) }
    // Stored board records omit on. A write must name that space explicitly.
    if op["on"] == nil { op["on"] = "board" }
    op["op"] = kind
    return op
}

/// b.tack holding one round with image.png, an upright 200x100 PNG labelled Front by default: revision 1.
private struct MarkFixture {
    let folder: TemporaryFolder
    let round: String
    let panel: String
    let image: String

    /// `onNewBoard` runs on b.tack while it is empty, before the image is added.
    init(label: String? = "Front", onNewBoard: (TemporaryFolder) throws -> Void = { _ in }) throws {
        folder = try TemporaryFolder()
        try #require(try tack("new", "b.tack", in: folder).status == 0)
        try onNewBoard(folder)
        try writeImage(folder.path("image.png"), width: 200, height: 100)
        let imageArgument = label.map { "image.png=" + $0 } ?? "image.png"
        let added = try tack("add", "b.tack", imageArgument, in: folder).output(AddOutput.self)
        try #require(added.revision == 1 && added.panels.count == 1)
        round = added.round
        panel = added.panels[0].id
        image = added.panels[0].image
    }

    var board: String { folder.path("b.tack") }
    var boardFile: String { folder.path("b.tack/board.json") }
    var batchFile: String { folder.path("batch.json") }

    /// Writes the batch to batch.json and runs `tack mark` on it, by its relative path.
    func mark(revision: Int, _ ops: [[String: Any]]) throws -> CommandResult {
        try writeBatch("batch.json", revision: revision, ops)
        return try tack("mark", "b.tack", "batch.json", in: folder)
    }

    func writeBatch(_ name: String, revision: Int, _ ops: [[String: Any]]) throws {
        let batch = try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": ops])
        try batch.write(to: URL(fileURLWithPath: folder.path(name)))
    }

    /// Creates `records` in one batch at revision 1, which moves the board to revision 2.
    func seed(_ records: [[String: Any]]) throws {
        let seeded = try mark(revision: 1, records.map { op("create", $0) })
        try #require(seeded.status == 0, "\(seeded.stderr)")
    }

    func list() throws -> NSObject {
        try json(tack("list", "b.tack", in: folder).stdout)
    }

    /// The board's one sheet, as receipts and list name it.
    let sheet = ["id": "s-00000000-0000-4000-8000-000000000000", "name": "Sheet 1"]

    /// The receipt of a mark that leaves the board at `revision`.
    func ok(_ revision: Int, _ ids: [String]) -> NSObject {
        ["board": board, "revision": revision, "sheet": sheet, "ids": ids] as NSDictionary
    }

    /// The round holding the panel `panel`, whose cell starts `y` px down the board.
    func roundListed(_ round: String, _ panel: String, y: Int) -> [String: Any] {
        [
            "id": round, "columns": 1, "cellPitch": ["width": 280, "height": 228],
            "panels": [[
                "id": panel, "label": "Front", "image": image, "width": 200, "height": 100, "row": 0, "column": 0,
                "imageFrame": ["x": 0, "y": y + 48, "width": 200, "height": 100],
                "labelFrame": ["x": 0, "y": y, "width": 200, "height": 48],
            ]],
        ]
    }

    /// What list gives at `revision` with `marks`: the fixture's round, then `moreRounds`.
    func listed(
        _ revision: Int, _ marks: [[String: Any]], height: Int = 148, moreRounds: [[String: Any]] = []
    ) -> NSObject {
        [
            "board": board, "revision": revision, "sheet": sheet, "bounds": ["x": 0, "y": 0, "width": 200, "height": height],
            "rounds": [roundListed(round, panel, y: 0)] + moreRounds, "marks": marks,
        ] as NSDictionary
    }

    /// N: a note on the board, every style its default.
    func note(_ id: String, text: String = "Hi", width: Int = 128) -> [String: Any] {
        ["id": id, "type": "note", "at": [5, 8], "text": text, "size": 40, "width": width, "color": "#1a1a1a", "fill": "#ffe27a"]
    }

    /// Sx: a mark of two points on the panel, every style its default.
    func twoPoint(_ id: String, _ type: String) -> [String: Any] {
        ["id": id, "type": type, "on": panel, "from": [1.5, 2], "to": [10, 20], "width": 10, "color": "#ff3b30"]
    }

    /// K: a pen stroke on the board from corner to corner of its bounds.
    var pen: [String: Any] {
        ["id": markG, "type": "pen", "points": [[0, 0], [200, 148]], "width": 10, "color": "#ff3b30"]
    }
}

/// Expects the refusal every failing command gives: status 1, nothing on stdout, exactly one error
/// line holding `code` and `message`, and board.json at `boardFile` still holding `before`.
private func expectRefusal(
    _ result: CommandResult, _ code: String, _ message: String, boardFile: String, before: Data,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    #expect(result.status == 1, sourceLocation: sourceLocation)
    #expect(result.stdout == "", sourceLocation: sourceLocation)
    #expect(result.stderr == errorLine(code, message), sourceLocation: sourceLocation)
    #expect(try fileBytes(boardFile) == before, sourceLocation: sourceLocation)
}

@Test("A format 1 board is refused: this version of Tack reads formats 2 and 3 only")
func formatOneIsRefused() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    let boardFile = folder.path("b.tack/board.json")
    let formatOne = Data(#"{"format":1,"revision":0,"rounds":[]}"#.utf8)
    try formatOne.write(to: URL(fileURLWithPath: boardFile))
    try expectRefusal(
        tack("list", "b.tack", in: folder), "unsupported-format",
        "\(boardFile) has format 1; this version of Tack reads formats 2 and 3 only", boardFile: boardFile, before: formatOne)
}

@Test("Marks on the board and on a panel are kept as sent with their styles filled in, and list gives them back")
func marksRoundTrip() throws {
    let fixture = try MarkFixture { folder in
        let empty = try tack("list", "b.tack", in: folder)
        #expect(try json(empty.stdout) == [
            "board": folder.path("b.tack"), "revision": 0, "sheet": ["id": "s-00000000-0000-4000-8000-000000000000", "name": "Sheet 1"],
            "bounds": ["x": 0, "y": 0, "width": 0, "height": 0],
            "rounds": [], "marks": [],
        ] as NSDictionary)
    }
    // The note's text holds a letter outside ASCII, so the batch holds UTF-8 bytes of 0x80 and above.
    // Its default width is 4 scalars x 40 x 0.6 + 2 x 40 = 176.
    let marks = [
        fixture.note(markA, text: "Café", width: 176), fixture.twoPoint(markB, "circle"), fixture.twoPoint(markC, "rect"),
        fixture.twoPoint(markD, "line"), fixture.twoPoint(markE, "dashed"), fixture.twoPoint(markF, "arrow"), fixture.pen,
    ]
    let result = try fixture.mark(revision: 1, marks.map { op("create", $0) })
    #expect(result.status == 0)
    #expect(result.stderr == "")
    #expect(try json(result.stdout) == fixture.ok(2, [markA, markB, markC, markD, markE, markF, markG]))
    #expect(try fixture.list() == fixture.listed(2, marks))
    #expect(try StoredBoard(fixture.boardFile).sheet["marks"] as? NSArray == marks as NSArray)
}

@Test("One batch read from stdin creates, replaces and deletes in op order, each op seeing the ones before it, as one revision")
func oneBatchOneRevision() throws {
    let fixture = try MarkFixture()
    try fixture.seed([fixture.note(markA), fixture.note(markB), fixture.note(markC)])
    let input = fixture.folder.path("stdin.json")
    // The last op replaces the mark the first op created, which the board did not have before the batch.
    try JSONSerialization.data(withJSONObject: ["revision": 2, "ops": [
        op("create", fixture.note(markD)), op("replace", fixture.twoPoint(markA, "arrow")), ["op": "delete", "id": markB],
        op("replace", fixture.twoPoint(markD, "line")),
    ]]).write(to: URL(fileURLWithPath: input))
    let result = try tack(["mark", "b.tack", "-"], in: fixture.folder, stdin: input)
    #expect(result.status == 0)
    #expect(result.stderr == "")
    #expect(try json(result.stdout) == fixture.ok(3, [markD, markA, markB, markD]))
    #expect(try fixture.list() == fixture.listed(3, [fixture.twoPoint(markA, "arrow"), fixture.note(markC), fixture.twoPoint(markD, "line")]))
}

@Test("A batch made against an older revision is refused and writes nothing")
func staleRevisionIsRefused() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        fixture.mark(revision: 0, [op("create", fixture.note(markA))]), "revision-conflict",
        "\(fixture.batchFile) at .revision: expected 0, board has revision 1. Run tack list '\(fixture.board)' and rebuild the batch.", boardFile: fixture.boardFile, before: before)
    #expect(try fixture.list() == fixture.listed(1, []))
}

@Test("A create that names a mark the board has is refused and writes nothing")
func existingIDIsRefused() throws {
    let fixture = try MarkFixture()
    try fixture.seed([fixture.note(markA)])
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        fixture.mark(revision: 2, [op("create", fixture.note(markA))]), "mark-exists",
        "\(fixture.batchFile) at .ops[0].id: mark \(markA) is already in use at this step for \(fixture.board). Use an unused id for this create and all later references to the new mark, or use replace to edit the existing mark.", boardFile: fixture.boardFile, before: before)
}

@Test("A mark on a panel the board does not have is refused and writes nothing")
func missingPanelIsRefused() throws {
    let fixture = try MarkFixture()
    let unused = "p-00000000-0000-4000-8000-000000000099"
    var line = fixture.twoPoint(markA, "line")
    line["on"] = unused
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        fixture.mark(revision: 1, [op("create", line)]), "panel-not-found",
        "\(fixture.batchFile) at .ops[0].on: no panel \(unused). Set \"on\" to a panel id string from tack list '\(fixture.board)'.", boardFile: fixture.boardFile, before: before)
}

@Test("A batch whose second op fails writes nothing, not even its first op")
func failingBatchWritesNothing() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        fixture.mark(revision: 1, [op("create", fixture.note(markA)), ["op": "delete", "id": markC]]), "mark-not-found",
        "\(fixture.batchFile) at .ops[1].id: no mark \(markC). Use an id from tack list '\(fixture.board)' that is still present at this step, or drop this op.", boardFile: fixture.boardFile, before: before)
    #expect(try fixture.list() == fixture.listed(1, []))
}

@Test("add keeps the board's marks and adds its round under them")
func addKeepsMarks() throws {
    let fixture = try MarkFixture()
    let marks = [fixture.note(markA), fixture.twoPoint(markC, "line")]
    try fixture.seed(marks)
    let added = try tack("add", "b.tack", "image.png=Front", in: fixture.folder)
    #expect(added.status == 0)
    #expect(added.stderr == "")
    let receipt = try #require(try json(added.stdout) as? NSDictionary)
    let round = try #require(receipt["round"] as? String)
    let panel = try #require((receipt["panels"] as? [NSDictionary])?.first?["id"] as? String)
    #expect(round != fixture.round)
    #expect(panel != fixture.panel)
    #expect(receipt == [
        "board": fixture.board, "revision": 3, "sheet": fixture.sheet, "round": round,
        "panels": [["id": panel, "label": "Front", "image": fixture.image]],
    ] as NSDictionary)
    #expect(try fixture.list() == fixture.listed(3, marks, height: 376, moreRounds: [fixture.roundListed(round, panel, y: 228)]))
}

@Test("A mark on a panel takes that image's pixels: a point inside the board but outside the image is refused")
func panelPointsAreImagePixels() throws {
    let fixture = try MarkFixture()
    var line = fixture.twoPoint(markA, "line")
    line["to"] = [10, 120]
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        fixture.mark(revision: 1, [op("create", line)]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].to: point [10,120] outside \(fixture.panel) x=[0,200] y=[0,100]. Use a point inside both ranges.",
        boardFile: fixture.boardFile, before: before)
}

/// The test holds the board's write lock while the writers start, so each one has read the board
/// before any of them can write.
@Test("Of marks made against one revision and run at once, one lands and the others are refused with revision-conflict")
func competingWritersOneWins() throws {
    let fixture = try MarkFixture()
    let ids = [markA, markB, markC, markD]
    for id in ids {
        try fixture.writeBatch("\(id).json", revision: 1, [op("create", fixture.note(id))])
    }
    let lock = open(fixture.board, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try #require(lock >= 0)
    defer { close(lock) }
    try #require(flock(lock, LOCK_EX) == 0)
    let running = try ids.map { id in (id: id, command: try startTack(["mark", "b.tack", "\(id).json"], in: fixture.folder)) }
    // Time for every writer to read the board and wait on the lock.
    usleep(500_000)
    try #require(flock(lock, LOCK_UN) == 0)
    let results = try running.map { (id: $0.id, result: try $0.command.finish()) }
    let winners = results.filter { $0.result.status == 0 }
    try #require(winners.count == 1, "\(results.map(\.result))")
    let winner = winners[0]
    #expect(winner.result.stderr == "")
    #expect(try json(winner.result.stdout) == fixture.ok(2, [winner.id]))
    for loser in results where loser.id != winner.id {
        #expect(loser.result.status == 1)
        #expect(loser.result.stdout == "")
        let batch = fixture.folder.path("\(loser.id).json")
        #expect(loser.result.stderr == errorLine("revision-conflict",
            "\(batch) at .revision: expected 1, board has revision 2. Run tack list '\(fixture.board)' and rebuild the batch."))
    }
    #expect(try fixture.list() == fixture.listed(2, [fixture.note(winner.id)]))
}

/// A batch file whose bytes are not a JSON object written in UTF-8, and the problem a refusal names
/// at its root.
struct BadBatchDocument: CustomTestStringConvertible, Sendable {
    let testDescription: String
    let bytes: [UInt8]
    let problem: String
}

/// A batch a board at revision 1 would take, as UTF-16 code units.
private let deleteBatchUTF16 = Array(#"{"revision":1,"ops":[{"op":"delete","id":"\#(markA)"}]}"#.utf16)

private let badBatchDocuments = [
    BadBatchDocument(testDescription: "a bare array", bytes: Array("[]".utf8), problem: "expected an object, found an array. Use a JSON object with revision and ops."),
    BadBatchDocument(
        testDescription: "UTF-16 with a byte order mark", bytes: [0xFE, 0xFF] + deleteBatchUTF16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] },
        problem: "not valid JSON: not UTF-8. Send UTF-8 JSON without zero bytes."),
    BadBatchDocument(
        testDescription: "UTF-16 without a byte order mark", bytes: deleteBatchUTF16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] },
        problem: "not valid JSON: not UTF-8. Send UTF-8 JSON without zero bytes."),
    BadBatchDocument(
        testDescription: "a byte UTF-8 never uses, and no zero byte", bytes: Array(#"{"revision":1,"ops":""#.utf8) + [0xFF] + Array(#""}"#.utf8),
        problem: "not valid JSON: not UTF-8. Send UTF-8 JSON without zero bytes."),
]

@Test("Batch paths and duplicate errors abbreviate keys over 40 UTF-8 bytes")
func longBatchKeysStayOutOfErrors() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let key = #""{\"revision\":1,\"ops\":[{\"op\":\"create\",\"type\":\"line\",\"on\":\"board\",\"from\":[0,0],\"to\":[1,1]}]}""#
    for (batch, problem) in [
        ("{\(key):1,\(key):2}", "at .: repeated key is a long string. Remove every occurrence of this key."),
        ("{\(key):1}", "at .[a long string]: unknown key. Remove this key."),
        (#"{"a long string":1}"#, "at .[\"a long string\"]: unknown key. Remove this key."),
        (#"{"abcdefghijklmnopqrstuvwxyzabcdefghijklmé":{"x":1,"x":2}}"#,
         "at .[a long string]: repeated key \"x\". Keep one value for \"x\" if this key is allowed here, or remove every occurrence of it."),
        (#"{"abcdefghijklmnopqrstuvwxyzabcdefghijklmn":1}"#,
         "at .abcdefghijklmnopqrstuvwxyzabcdefghijklmn: unknown key. Remove this key."),
    ] {
        try Data(batch.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
        try expectRefusal(
            tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
            "\(fixture.batchFile) \(problem)", boardFile: fixture.boardFile, before: before)
    }
}

@Test("A repeated root key keeps its slash in the problem and the fix")
func repeatedRootKeyKeepsSlash() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let batch = #"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}],"a/b":1,"a/b":2}"#
    try Data(batch.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
    try expectRefusal(
        tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
        "\(fixture.batchFile) at .: repeated key \"a/b\". Keep one value for \"a/b\" if this key is allowed here, or remove every occurrence of it.",
        boardFile: fixture.boardFile, before: before)
}

@Test("Repeated keys name their containing object even inside an unknown field")
func repeatedBatchKeyNamesObject() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let batch = ##"{"revision":1,"ops":[{"text":"\"on\":1, \"on\":2 } \\","extra":[null,{"a":{"x":1,"x":2}}]}]}"##
    try Data(batch.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
    try expectRefusal(
        tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].extra[1].a: repeated key \"x\". Keep one value for \"x\" if this key is allowed here, or remove every occurrence of it.",
        boardFile: fixture.boardFile, before: before)
}

@Test("A batch that is not a JSON object in UTF-8 is refused with invalid-marks at its root and writes nothing",
      arguments: badBatchDocuments)
func badBatchDocumentIsRefused(_ document: BadBatchDocument) throws {
    let fixture = try MarkFixture()
    try Data(document.bytes).write(to: URL(fileURLWithPath: fixture.batchFile))
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
        "\(fixture.batchFile) at .: \(document.problem)", boardFile: fixture.boardFile, before: before)
}

private let missingTarget = #"missing. Use a panel id, {"label":"<whole label>"} or "board"."#

@Test("An arrow intended for A Today cannot silently land in board space")
func arrowRequiresTarget() throws {
    let fixture = try MarkFixture(label: "A Today")
    let before = try fileBytes(fixture.boardFile)
    let arrow: [String: Any] = ["op": "create", "type": "arrow", "from": [10, 55], "to": [80, 90]]
    try expectRefusal(
        fixture.mark(revision: 1, [arrow]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].on: \(missingTarget)", boardFile: fixture.boardFile, before: before)
}

@Test("A replace must name a target even when the mark already has a panel")
func replaceRequiresTarget() throws {
    let fixture = try MarkFixture()
    try fixture.seed([fixture.twoPoint(markA, "line")])
    let before = try fileBytes(fixture.boardFile)
    var arrow = op("replace", fixture.twoPoint(markA, "arrow"))
    arrow.removeValue(forKey: "on")
    try expectRefusal(
        fixture.mark(revision: 2, [arrow]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].on: \(missingTarget)", boardFile: fixture.boardFile, before: before)
}

@Test("Label and board targets round-trip as a panel id and an absent key, including after replacement")
func markTargetsRoundTrip() throws {
    let fixture = try MarkFixture(label: "A Today")
    let arrow = fixture.twoPoint(markA, "arrow")
    var boardArrow = arrow
    boardArrow.removeValue(forKey: "on")
    for (revision, kind, target, expected) in [
        (1, "create", ["label": "A Today"] as Any, arrow),
        (2, "replace", "board" as Any, boardArrow),
        (3, "replace", ["label": "A Today"] as Any, arrow),
    ] {
        var request = op(kind, arrow)
        request["on"] = target
        let result = try fixture.mark(revision: revision, [request])
        try #require(result.status == 0, "\(result.stderr)")
        let listed = try #require(try fixture.list() as? NSDictionary)
        #expect(listed["marks"] as? NSArray == [expected] as NSArray)
        #expect(try StoredBoard(fixture.boardFile).sheet["marks"] as? NSArray == [expected] as NSArray)
    }
}

@Test("The Kelvin sign selects a panel labelled with capital K")
func unicodeEquivalentPanelLabel() throws {
    let fixture = try MarkFixture(label: "K")
    let batch = #"{"revision":1,"ops":[{"op":"create","type":"line","on":{"label":"\u212A"},"from":[0,0],"to":[1,1]}]}"#
    try Data(batch.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
    let result = try tack("mark", "b.tack", "batch.json", in: fixture.folder)
    try #require(result.status == 0, "\(result.stderr)")
    let listed = try #require(try fixture.list() as? NSDictionary)
    let marks = try #require(listed["marks"] as? [[String: Any]])
    #expect(marks.count == 1)
    #expect(marks.first?["on"] as? String == fixture.panel)
}

@Test("Only a whole, case-sensitive label matches, and an unlabelled panel has no fallback name")
func unknownMarkLabel() throws {
    let fixture = try MarkFixture(label: "A Today")
    _ = try tack("add", "b.tack", "image.png", in: fixture.folder).output(AddOutput.self)
    let before = try fileBytes(fixture.boardFile)
    for label in ["A", "a today", " A Today ", "image.png", "Unlabelled"] {
        var arrow = op("create", fixture.twoPoint(markA, "arrow"))
        arrow["on"] = ["label": label]
        try expectRefusal(
            fixture.mark(revision: 2, [arrow]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].on.label: no panel labelled \"\(label)\". Run tack list '\(fixture.board)' to see the labels.",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("An ambiguous label across rounds refuses the second op and leaves the first unwritten")
func ambiguousMarkLabelIsAtomic() throws {
    let fixture = try MarkFixture(label: "A Today")
    _ = try tack("add", "b.tack", "image.png=A Today", in: fixture.folder).output(AddOutput.self)
    let before = try fileBytes(fixture.boardFile)
    let first = op("create", fixture.twoPoint(markA, "line"))
    var second = op("create", fixture.twoPoint(markB, "arrow"))
    second["on"] = ["label": "A Today"]
    try expectRefusal(
        fixture.mark(revision: 2, [first, second]), "invalid-marks",
        "\(fixture.batchFile) at .ops[1].on.label: \"A Today\" matched 2 panels. Set \"on\" to a panel id string from tack list '\(fixture.board)'.",
        boardFile: fixture.boardFile, before: before)
}

@Test("A blank target label is invalid before lookup")
func blankMarkLabel() throws {
    let fixture = try MarkFixture(label: nil)
    let before = try fileBytes(fixture.boardFile)
    for label in ["", "  \t\n"] {
        var arrow = op("create", fixture.twoPoint(markA, "arrow"))
        arrow["on"] = ["label": label]
        try expectRefusal(
            fixture.mark(revision: 1, [arrow]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].on.label: blank label. Use a nonblank whole panel label.",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("A target cannot be a bare label, null or a label object with extra keys")
func invalidMarkTargetForms() throws {
    let fixture = try MarkFixture(label: "A Today")
    let before = try fileBytes(fixture.boardFile)
    let cases: [(Any, String)] = [
        ("A Today", #"invalid target "A Today""#),
        (NSNull(), "invalid target null"),
        (["label": "A Today", "id": fixture.panel], "invalid target an object"),
    ]
    for (target, problem) in cases {
        var arrow = op("create", fixture.twoPoint(markA, "arrow"))
        arrow["on"] = target
        try expectRefusal(
            fixture.mark(revision: 1, [arrow]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].on: \(problem). Use a panel id, {\"label\":\"<whole label>\"} or \"board\".",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("A stale revision fails before a missing label is looked up")
func revisionPrecedesMarkLabel() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    var arrow = op("create", fixture.twoPoint(markA, "arrow"))
    arrow["on"] = ["label": "Missing"]
    try expectRefusal(
        fixture.mark(revision: 0, [arrow]), "revision-conflict",
        "\(fixture.batchFile) at .revision: expected 0, board has revision 1. Run tack list '\(fixture.board)' and rebuild the batch.",
        boardFile: fixture.boardFile, before: before)
}

@Test("A note can touch both image edges exactly")
func noteFitsAtBothEdges() throws {
    let fixture = try MarkFixture()
    // A 60 x 24 box: two 5 px pads and one 14 px line.
    let note: [String: Any] = [
        "op": "create", "id": markA, "on": fixture.panel, "type": "note",
        "at": [140, 76], "text": "A", "width": 60, "size": 10,
    ]
    let result = try fixture.mark(revision: 1, [note])
    try #require(result.status == 0, "\(result.stderr)")
    #expect(try json(result.stdout) == fixture.ok(2, [markA]))
}

@Test("A one-pixel note overflow moves only the offending coordinate in the suggested fix")
func panelNoteOverflowsByOnePixel() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let right: [String: Any] = [
        "op": "create", "id": markA, "on": fixture.panel, "type": "note",
        "at": [141, 10], "text": "A", "width": 60, "size": 10,
    ]
    try expectRefusal(
        fixture.mark(revision: 1, [right]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 60x24 at [141,10] exceeds \(fixture.panel) 200x100. Use [140,10].",
        boardFile: fixture.boardFile, before: before)

    // The trailing LF adds a blank line, giving a 38 px box and a last fitting y of 62.
    let bottom: [String: Any] = [
        "op": "create", "id": markB, "on": fixture.panel, "type": "note",
        "at": [12, 63], "text": "A\n", "width": 60, "size": 10,
    ]
    try expectRefusal(
        fixture.mark(revision: 1, [op("create", fixture.twoPoint(markA, "line")), bottom]),
        "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[1].at: note box 60x38 at [12,63] exceeds \(fixture.panel) 200x100. Use [12,62].",
        boardFile: fixture.boardFile, before: before)
}

@Test("A note too large at every origin gives resizing advice instead of a negative coordinate")
func noteCannotFitAnywhere() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let note: [String: Any] = [
        "op": "create", "id": markA, "on": fixture.panel, "type": "note",
        "at": [0, 0], "text": "A", "width": 201, "size": 10,
    ]
    try expectRefusal(
        fixture.mark(revision: 1, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 201x24 at [0,0] cannot fit \(fixture.panel) 200x100 at any origin. "
            + "Use shorter text, a smaller size or a smaller width.",
        boardFile: fixture.boardFile, before: before)
}

@Test("Board notes use the full board height and replacement cannot overflow it")
func boardNoteReplacementChecksBounds() throws {
    let fixture = try MarkFixture()
    var note: [String: Any] = [
        "op": "create", "id": markA, "on": "board", "type": "note",
        "at": [12, 124], "text": "A", "width": 60, "size": 10,
    ]
    let created = try fixture.mark(revision: 1, [note])
    try #require(created.status == 0, "\(created.stderr)")
    let before = try fileBytes(fixture.boardFile)
    note["op"] = "replace"
    note["at"] = [12, 125]
    try expectRefusal(
        fixture.mark(revision: 2, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 60x24 at [12,125] exceeds board 200x148. Use [12,124].",
        boardFile: fixture.boardFile, before: before)
}

@Test("Omitted note width and size are filled before checking both edges")
func noteBoundsUseDefaults() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let note: [String: Any] = [
        "op": "create", "id": markA, "on": fixture.panel, "type": "note", "at": [73, 5], "text": "Hi",
    ]
    try expectRefusal(
        fixture.mark(revision: 1, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 128x96 at [73,5] exceeds \(fixture.panel) 200x100. Use [72,4].",
        boardFile: fixture.boardFile, before: before)
}

@Test("A 260 px callout at x 800 on a 900 px panel must move left to x 640")
func clippedEdgeCalloutIsRefused() throws {
    let fixture = try MarkFixture()
    try writeImage(fixture.folder.path("wide.png"), width: 900, height: 300)
    let added = try tack("add", "b.tack", "wide.png=A Today", in: fixture.folder).output(AddOutput.self)
    let panel = try #require(added.panels.first).id
    let before = try fileBytes(fixture.boardFile)
    // NoteLines gives 12 px padding and one 33.6 px line in the 236 px column.
    // The 57.6 px box fits at y 80. The last fitting x is 900 - 260 = 640.
    let note: [String: Any] = [
        "op": "create", "id": markA, "on": ["label": "A Today"], "type": "note",
        "at": [800, 80], "text": "1. Check this edge", "width": 260, "size": 24,
    ]
    try expectRefusal(
        fixture.mark(revision: 2, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 260x57.6 at [800,80] exceeds \(panel) 900x300. Use [640,80].",
        boardFile: fixture.boardFile, before: before)
}

@Test("A narrow column wraps a word even when the text contains no line breaks")
func wrappedNoteChecksEveryLine() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    // The 2 px column takes one W per line. Two 14 px lines and two 1 px pads reach y 101.
    let note: [String: Any] = [
        "op": "create", "id": markA, "on": fixture.panel, "type": "note",
        "at": [20, 71], "text": "WW", "width": 4, "size": 10,
    ]
    try expectRefusal(
        fixture.mark(revision: 1, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 4x30 at [20,71] exceeds \(fixture.panel) 200x100. Use [20,70].",
        boardFile: fixture.boardFile, before: before)
}

@Test("Generated ids are distinct lowercase UUIDs in op order and can be used to replace and delete")
func generatedMarkIDsRoundTrip() throws {
    let fixture = try MarkFixture()
    let arrow: [String: Any] = [
        "op": "create", "type": "arrow", "on": ["label": "Front"], "from": [1.5, 2], "to": [10, 20],
    ]
    let line: [String: Any] = [
        "op": "create", "type": "line", "on": fixture.panel, "from": [1.5, 2], "to": [10, 20],
    ]
    let explicit = fixture.twoPoint(markA, "rect")
    let result = try fixture.mark(revision: 1, [arrow, op("create", explicit), line])
    try #require(result.status == 0, "\(result.stderr)")
    let receipt = try #require(try json(result.stdout) as? NSDictionary)
    let ids = try #require(receipt["ids"] as? [String])
    try #require(ids.count == 3)
    #expect(ids[1] == markA)
    #expect(Set(ids).count == 3)
    for id in [ids[0], ids[2]] {
        #expect(id.hasPrefix("m-"))
        #expect(id.utf8.count == 38)
        #expect(id == id.lowercased())
        #expect(UUID(uuidString: String(id.dropFirst(2))) != nil)
    }
    #expect(try fixture.list() == fixture.listed(2, [
        fixture.twoPoint(ids[0], "arrow"), explicit, fixture.twoPoint(ids[2], "line"),
    ]))

    let replacement = fixture.twoPoint(ids[0], "circle")
    let edited = try fixture.mark(revision: 2, [
        op("replace", replacement), ["op": "delete", "id": ids[2]],
    ])
    try #require(edited.status == 0, "\(edited.stderr)")
    #expect(try json(edited.stdout) == fixture.ok(3, [ids[0], ids[2]]))
    #expect(try fixture.list() == fixture.listed(3, [replacement, explicit]))
}

@Test("Allocation skips board ids, later explicit ids and ids already generated in this batch")
func generatedMarkIDsSkipCollisions() throws {
    let fixture = try MarkFixture()
    try fixture.seed([fixture.twoPoint(markA, "line")])
    let create: [String: Any] = [
        "op": "create", "type": "arrow", "on": "board", "from": [2, 4], "to": [8, 6],
    ]
    try fixture.writeBatch("batch.json", revision: 2, [
        create, create, op("create", fixture.twoPoint(markB, "rect")),
    ])
    let batch = try MarkBatch.read(.file(URL(fileURLWithPath: fixture.batchFile)))
    let board = try BoardFolder.open(at: URL(fileURLWithPath: fixture.board)).read()
    var candidates = [markA, markB, markC, markC, markD].map { MarkID(rawValue: $0)! }
    let applied = try batch.apply(to: board, at: fixture.board, generateID: { candidates.removeFirst() })
    #expect(applied.ids.map(\.rawValue) == [markC, markD, markB])
    #expect(applied.board.marks.map(\.id.rawValue) == [markA, markC, markD, markB])
}

@Test("A replace or delete without an id cannot allocate one")
func markEditsRequireID() throws {
    let fixture = try MarkFixture()
    try fixture.seed([fixture.twoPoint(markA, "line")])
    let before = try fileBytes(fixture.boardFile)
    let replacement: [String: Any] = [
        "op": "replace", "type": "arrow", "on": fixture.panel, "from": [2, 4], "to": [8, 6],
    ]
    for edit in [replacement, ["op": "delete"]] {
        try expectRefusal(
            fixture.mark(revision: 2, [edit]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].id: missing. Copy only the intended mark's id from tack list '\(fixture.board)' or, if that mark is absent, drop this op and send no batch if no ops remain.",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("Only omission requests allocation, and a later invalid id cannot mask an earlier failure")
func invalidCreateIDIsRefused() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    var request = op("create", fixture.twoPoint(markA, "line"))
    request["id"] = NSNull()
    try expectRefusal(
        fixture.mark(revision: 1, [request]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].id: expected a string, found null. Omit id or use \"m-\" and a lowercase UUID.",
        boardFile: fixture.boardFile, before: before)
    request["id"] = "bad"
    try expectRefusal(
        fixture.mark(revision: 1, [request]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].id: expected \"m-\" and a lowercase UUID, found \"bad\". Omit id or supply a valid mark id.",
        boardFile: fixture.boardFile, before: before)
    try expectRefusal(
        fixture.mark(revision: 1, [["op": "create", "type": "arrow"], request]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].on: \(missingTarget)", boardFile: fixture.boardFile, before: before)
}

@Test("A missing revision names the list command for the board, before any op is checked")
func missingRevisionNamesListCommand() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    try Data(#"{"ops":[]}"#.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
    try expectRefusal(
        tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
        "\(fixture.batchFile) at .revision: missing. Run tack list '\(fixture.board)' and copy revision.",
        boardFile: fixture.boardFile, before: before)
}

@Test("Batch errors abbreviate long strings and integers")
func batchErrorsLimitLongValues() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    for (value, kind) in [
        (#""01234567890123456789012345678901234567890""#, "a long string"),
        ("123456789012345678901234567890123456789012345", "a long integer"),
    ] {
        let batch = #"{"revision":\#(value),"ops":[]}"#
        try Data(batch.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
        try expectRefusal(
            tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
            "\(fixture.batchFile) at .revision: expected a whole number of at least 0, found \(kind). Use the nonnegative integer revision from tack list '\(fixture.board)'.",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("A sole replacement without any marks gives no batch to retry")
func unknownReplacementNeedsNoBatch() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(
        fixture.mark(revision: 1, [op("replace", fixture.twoPoint(markC, "line"))]), "mark-not-found",
        "\(fixture.batchFile) at .ops[0].id: no mark \(markC). There is nothing to edit. Send no batch.",
        boardFile: fixture.boardFile, before: before)
}

@Test("Invalid mark fields give a concrete correction and keep the board untouched")
func markFieldCorrections() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let cases: [([String: Any], String)] = [
        (["op": "create", "font": "System"], "font: unknown key. Remove this key."),
        (["op": "paint"], #"op: expected create, replace or delete, found "paint". Use create, replace or delete."#),
        (["op": "create", "type": "box"], #"type: expected note, circle, rect, line, dashed, arrow or pen, found "box". Use one of the listed mark types."#),
        (["op": "create", "type": "line", "on": "board", "from": [1]],
         "from: expected [x,y], found an array. Supply an in-bounds point different from `to`."),
        (["op": "create", "type": "line", "on": "board", "from": [1, 2], "to": [1, 2]],
         "to: expected distinct endpoints. Change at least one coordinate of to."),
        (["op": "create", "type": "note", "on": "board", "at": [0, 0], "text": "Hi", "color": "red"],
         "color: expected # followed by six hex digits, found \"red\". Use a color such as #ff3b30."),
        (["op": "create", "type": "note", "on": "board", "at": [0, 0], "text": " "],
         "text: expected nonblank text, found \" \". Include at least one non-whitespace character."),
    ]
    for (request, problem) in cases {
        try expectRefusal(
            fixture.mark(revision: 1, [request]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].\(problem)", boardFile: fixture.boardFile, before: before)
    }
}

@Test("Missing and malformed pen points explain how to keep a nonzero segment")
func penPointCorrectionsFitOnRetry() throws {
    let cases: [(Any?, String)] = [
        (nil, "points: missing"),
        (5, "points: expected an array, found 5"),
        ([[0, 0]], "points: expected at least two points, found an array"),
        ([[0, 0], [1]], "points[1]: expected [x,y], found an array"),
        ([[0, 0], [0, NSNull()]] as [[Any]], "points[1][1]: expected a finite number, found null"),
    ]
    for (points, problem) in cases {
        let fixture = try MarkFixture()
        let before = try fileBytes(fixture.boardFile)
        var pen: [String: Any] = ["op": "create", "type": "pen", "on": "board"]
        pen["points"] = points
        try expectRefusal(
            fixture.mark(revision: 1, [pen]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].\(problem). Supply an array of in-bounds [x,y] points with finite coordinates where at least two consecutive points differ.",
            boardFile: fixture.boardFile, before: before)
        pen["points"] = [[0, 0], [0, 1]]
        let retry = try fixture.mark(revision: 1, [pen])
        #expect(retry.status == 0, "\(retry.stderr)")
    }
}

@Test("Numeric color and fill show a quoted JSON color that works on retry")
func numericColorAndFillCorrectionsFitOnRetry() throws {
    for key in ["color", "fill"] {
        let fixture = try MarkFixture()
        let before = try fileBytes(fixture.boardFile)
        var note: [String: Any] = [
            "op": "create", "type": "note", "on": "board", "at": [0, 0], "text": "Hi",
        ]
        note[key] = 5
        try expectRefusal(
            fixture.mark(revision: 1, [note]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].\(key): expected a string, found 5. Use a color such as \"#ff3b30\".",
            boardFile: fixture.boardFile, before: before)
        note[key] = "#ff3b30"
        let retry = try fixture.mark(revision: 1, [note])
        #expect(retry.status == 0, "\(retry.stderr)")
    }
}

@Test("A folder flush failure warns that the mark may have landed")
func markFlushWarnsBeforeRetry() {
    let failure = TackError.io(operation: "flush", path: "/work/b.tack", errno: EIO)
    #expect(failure.markMessage(boardPath: "/work/b.tack") == "flush /work/b.tack: Input/output error. Run tack list '/work/b.tack' and compare records before retrying.")
    let step = SheetTarget.named(SheetName("Bob's step")!)
    #expect(failure.markMessage(boardPath: "/work/b.tack", sheet: step) == "flush /work/b.tack: Input/output error. Run tack list '/work/b.tack' --sheet 'Bob'\\''s step' and compare records before retrying.")
    #expect(failure.markMessage(boardPath: "/work/b.tack", sheet: .id(.initial)) == "flush /work/b.tack: Input/output error. Run tack list '/work/b.tack' --sheet-id s-00000000-0000-4000-8000-000000000000 and compare records before retrying.")
    #expect(failure.message == "flush /work/b.tack: Input/output error")
}

@Test("A changed board file directs recovery to the caller's board path")
func markReplacementWarnsBeforeRetry() {
    let failure = TackError.replaced(operation: "write", path: "/work/b.tack/board.json")
    #expect(failure.markMessage(boardPath: "/work/Sam's board.tack") ==
        "write /work/b.tack/board.json: changed by another process since Tack checked it. Run tack list '/work/Sam'\\''s board.tack' and compare records before retrying.")
}

@Test("A string or negative revision names the board to list")
func invalidRevisionNamesListCommand() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    for value in [#""1""#, "-1"] {
        let batch = #"{"revision":\#(value),"ops":[{"op":"delete"}]}"#
        try Data(batch.utf8).write(to: URL(fileURLWithPath: fixture.batchFile))
        try expectRefusal(
            tack("mark", "b.tack", "batch.json", in: fixture.folder), "invalid-marks",
            "\(fixture.batchFile) at .revision: expected a whole number of at least 0, found \(value). Use the nonnegative integer revision from tack list '\(fixture.board)'.",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("A decimal origin and width can touch the rendered right edge exactly")
func decimalNoteTouchesRightEdge() throws {
    let fixture = try MarkFixture()
    let note: [String: Any] = [
        "op": "create", "on": ["label": "Front"], "type": "note",
        "at": [19.7, 0], "width": 180.3, "size": 10, "text": "A",
    ]
    let result = try fixture.mark(revision: 1, [note])
    #expect(result.status == 0, "\(result.stderr)")
}

@Test("Each fractional note correction works when pasted into the refused batch")
func fractionalNoteSuggestionsFit() throws {
    let fixture = try MarkFixture()
    let cases: [(width: Double, x: Double, y: Double, size: Double)] = [
        (180.3, 19.8, 0.5, 10.25),
        (120.1, 79.95, 92.4, 12.75),
        (60.7, 1.5, 99.1, 11.3),
        (199.99, 0.02, 89.2, 24.5),
        (80.4, 150.25, 50.5, 8.125),
    ]
    for (index, sample) in cases.enumerated() {
        var note: [String: Any] = [
            "op": "create", "on": fixture.panel, "type": "note", "text": "A",
            "at": [sample.x, sample.y], "width": sample.width, "size": sample.size,
        ]
        let refused = try fixture.mark(revision: index + 1, [note])
        try #require(refused.error?["error"] == "mark-out-of-bounds")
        let message = try #require(refused.error?["message"])
        let start = try #require(message.range(of: "Use ["))
        let end = try #require(message.lastIndex(of: "]"))
        let point = message[start.upperBound..<end]
        note["at"] = try JSONDecoder().decode([Double].self, from: Data("[\(point)]".utf8))
        let retry = try fixture.mark(revision: index + 1, [note])
        try #require(retry.status == 0, "\(retry.stderr)")
    }
}

@Test("Note origins beyond any panel edge get the nearest fitting box origin")
func outsideNoteOriginsGetBoxAdvice() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let cases: [([Int], String)] = [
        ([200, 10], "at [200,10] exceeds \(fixture.panel) 200x100. Use [140,10]."),
        ([-1, 100], "at [-1,100] exceeds \(fixture.panel) 200x100. Use [0,76]."),
        ([205, -2], "at [205,-2] exceeds \(fixture.panel) 200x100. Use [140,0]."),
        ([-1, -2], "at [-1,-2] exceeds \(fixture.panel) 200x100. Use [0,0]."),
    ]
    for (point, advice) in cases {
        let note: [String: Any] = [
            "op": "create", "on": fixture.panel, "type": "note",
            "at": point, "width": 60, "size": 10, "text": "A",
        ]
        try expectRefusal(fixture.mark(revision: 1, [note]), "mark-out-of-bounds",
            "\(fixture.batchFile) at .ops[0].at: note box 60x24 \(advice)",
            boardFile: fixture.boardFile, before: before)
    }
}

@Test("A note outside board bounds gets resizing advice when it cannot fit anywhere")
func outsideBoardNoteCannotFit() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let note: [String: Any] = [
        "op": "create", "on": "board", "type": "note",
        "at": [5, 148], "width": 201, "size": 10, "text": "A",
    ]
    try expectRefusal(fixture.mark(revision: 1, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 201x24 at [5,148] cannot fit board 200x148 at any origin. "
            + "Use shorter text, a smaller size or a smaller width.",
        boardFile: fixture.boardFile, before: before)
}

@Test("A finite note origin is checked against the space only after the text")
func noteTextPrecedesBoxBounds() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let note: [String: Any] = ["op": "create", "on": "board", "type": "note", "at": [-1, 0]]
    try expectRefusal(fixture.mark(revision: 1, [note]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].text: missing. Supply a nonblank string.",
        boardFile: fixture.boardFile, before: before)
}

@Test("A batch encoded as a string stays out of root, ops and operation errors")
func stringifiedBatchStaysOutOfErrors() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let batch = #"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"private draft"}]}"#
    let cases: [(Data, String)] = [
        (try JSONEncoder().encode(batch),
         ".: expected an object, found a string. Use a JSON object with revision and ops."),
        (try JSONSerialization.data(withJSONObject: ["revision": 1, "ops": batch]),
         ".ops: expected a nonempty array, found a string. Supply at least one operation in ops."),
        (try JSONSerialization.data(withJSONObject: ["revision": 1, "ops": [batch]]),
         ".ops[0]: expected an object, found a string. Use an operation object with an op key."),
    ]
    for (bytes, problem) in cases {
        try bytes.write(to: URL(fileURLWithPath: fixture.batchFile))
        let result = try tack("mark", "b.tack", "batch.json", in: fixture.folder)
        #expect(!result.stderr.contains("private draft"))
        try expectRefusal(result, "invalid-marks", "\(fixture.batchFile) at \(problem)",
                          boardFile: fixture.boardFile, before: before)
    }
}

@Test("A missing endpoint names the constraint imposed by the shape")
func missingEndpointExplainsDistinctness() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let segment = "Supply an in-bounds point different from `from`."
    let box = "Supply an in-bounds point that differs from `from` in both coordinates."
    for (type, fix) in [("line", segment), ("dashed", segment), ("arrow", segment), ("rect", box), ("circle", box)] {
        let request: [String: Any] = ["op": "create", "on": "board", "type": type, "from": [0, 0]]
        try expectRefusal(fixture.mark(revision: 1, [request]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].to: missing. \(fix)", boardFile: fixture.boardFile, before: before)
    }
}

@Test("A non-string operation or mark type lists the accepted values")
func nonStringOpAndTypeNameChoices() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    try expectRefusal(fixture.mark(revision: 1, [["op": false]]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].op: expected a string, found false. Use create, replace or delete.",
        boardFile: fixture.boardFile, before: before)
    try expectRefusal(fixture.mark(revision: 1, [["op": "create", "type": 5]]), "invalid-marks",
        "\(fixture.batchFile) at .ops[0].type: expected a string, found 5. Use note, circle, rect, line, dashed, arrow or pen.",
        boardFile: fixture.boardFile, before: before)
}

@Test("A positive note width cannot start at the panel's right edge even if addition rounds down")
func tinyNoteCannotStartAtRightEdge() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let note: [String: Any] = [
        "op": "create", "on": fixture.panel, "type": "note", "text": "A",
        "at": [200, 10], "width": 1e-15, "size": 10,
    ]
    try expectRefusal(fixture.mark(revision: 1, [note]), "mark-out-of-bounds",
        "\(fixture.batchFile) at .ops[0].at: note box 1e-15x14 at [200,10] exceeds \(fixture.panel) 200x100. Use [199.99999999999997,10].",
        boardFile: fixture.boardFile, before: before)
}

@Test("A tiny note beyond the right edge gets a usable origin strictly inside it")
func tinyNoteSuggestionFitsOnRetry() throws {
    let fixture = try MarkFixture()
    var note: [String: Any] = [
        "op": "create", "on": fixture.panel, "type": "note", "text": "A",
        "at": [201, 10], "width": 1e-15, "size": 10,
    ]
    let refused = try fixture.mark(revision: 1, [note])
    try #require(refused.error?["error"] == "mark-out-of-bounds")
    let message = try #require(refused.error?["message"])
    let start = try #require(message.range(of: "Use ["))
    let end = try #require(message.lastIndex(of: "]"))
    let point = message[start.upperBound..<end]
    #expect(point == "199.99999999999997,10")
    note["at"] = try JSONDecoder().decode([Double].self, from: Data("[\(point)]".utf8))
    let retry = try fixture.mark(revision: 1, [note])
    #expect(retry.status == 0, "\(retry.stderr)")
}

@Test("A translated space clamps a rounded correction to its minimum on each axis")
func translatedNoteOriginsRespectMinimum() throws {
    let space = MarkSpace(name: "board", area: SceneRect(x: 19.7, y: 19.7, width: 180.3, height: 180.3))
    let point = try #require(MarkPoint(x: 20, y: 20))
    let wide = SceneSize(width: 180.3, height: 24)
    let tall = SceneSize(width: 24, height: 180.3)
    #expect(space.fittingOrigin(for: wide, at: point) == ScenePoint(x: 19.7, y: 20))
    #expect(space.fittingOrigin(for: tall, at: point) == ScenePoint(x: 20, y: 19.7))
}

@Test("A last origin rounded past the far edge steps down and fits on retry")
func roundedNoteSuggestionStepsDown() throws {
    let space = MarkSpace(name: "board", area: SceneRect(x: 0, y: 0, width: 100.2, height: 100))
    let box = SceneSize(width: 16.4, height: 24)
    let point = try #require(MarkPoint(x: 90, y: 10))
    let suggested = try #require(space.fittingOrigin(for: box, at: point))
    #expect(suggested == ScenePoint(x: 83.8, y: 10))
    let retry = try #require(MarkPoint(x: suggested.x, y: suggested.y))
    #expect(space.fittingOrigin(for: box, at: retry) == suggested)
}

@Test("A short stringified batch on stdin is reported by kind alone")
func shortStringifiedBatchOnStdin() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let batch = #"{"revision":1,"ops":[{"op":"create"}]}"#
    try JSONEncoder().encode(batch).write(to: URL(fileURLWithPath: fixture.batchFile))
    let result = try tack(["mark", "b.tack", "-"], in: fixture.folder, stdin: fixture.batchFile)
    let message = try #require(result.error?["message"])
    #expect(!message.contains(batch))
    try expectRefusal(result, "invalid-marks",
        "stdin at .: expected an object, found a string. Use a JSON object with revision and ops.",
        boardFile: fixture.boardFile, before: before)
}

@Test("Missing and malformed endpoints name the opposite endpoint and the shape's constraint")
func endpointCorrectionsMatchShape() throws {
    let fixture = try MarkFixture()
    let before = try fileBytes(fixture.boardFile)
    let cases: [([String: Any], String)] = [
        (["op": "create", "type": "line", "on": "board", "from": [0, 0], "to": [1]],
         "to: expected [x,y], found an array. Supply an in-bounds point different from `from`."),
        (["op": "create", "type": "rect", "on": "board", "from": [0, 0], "to": [1]],
         "to: expected [x,y], found an array. Supply an in-bounds point that differs from `from` in both coordinates."),
        (["op": "create", "type": "line", "on": "board", "to": [0, 0]],
         "from: missing. Supply an in-bounds point different from `to`."),
        (["op": "create", "type": "circle", "on": "board", "to": [0, 0]],
         "from: missing. Supply an in-bounds point that differs from `to` in both coordinates."),
        (["op": "create", "type": "rect", "on": "board", "from": [false, 0] as [Any], "to": [0, 0]],
         "from[0]: expected a finite number, found false. Supply an in-bounds point that differs from `to` in both coordinates."),
        (["op": "create", "type": "arrow", "on": "board", "from": [0, 0], "to": [1, NSNull()] as [Any]],
         "to[1]: expected a finite number, found null. Supply an in-bounds point different from `from`."),
        (["op": "create", "type": "dashed", "on": "board", "from": NSNull(), "to": [0, 0]],
         "from: expected [x,y], found null. Supply an in-bounds point different from `to`."),
    ]
    for (request, problem) in cases {
        try expectRefusal(fixture.mark(revision: 1, [request]), "invalid-marks",
            "\(fixture.batchFile) at .ops[0].\(problem)", boardFile: fixture.boardFile, before: before)
    }
}
