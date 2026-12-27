import Foundation
import Testing
import TackCore

private let digestA = String(repeating: "a", count: 64)
private let digestB = String(repeating: "0123456789abcdef", count: 4)

/// A valid format 2 board with two rounds; cases below break one value of it.
private func boardJSON(
    format: String = "2",
    revision: String = #""revision": 2,"#,
    firstPanel: String = #"{"id": "p-00000000-0000-4000-8000-000000000001", "label": "A Today", "image": "images/\#(digestA).png", "width": 922, "height": 2054}"#,
    firstRoundExtra: String = "",
    columns: String = "2",
    secondRoundPanelID: String = "p-00000000-0000-4000-8000-000000000003"
) -> String {
    """
    {"format": \(format), \(revision) "rounds": [
      {"id": "r-00000000-0000-4000-8000-00000000000a", "columns": \(columns),\(firstRoundExtra) "panels": [
        \(firstPanel),
        {"id": "p-00000000-0000-4000-8000-000000000002", "label": null, "image": "images/\(digestB).jpeg", "width": 2860, "height": 2054}
      ]},
      {"id": "r-00000000-0000-4000-8000-00000000000b", "columns": 1, "panels": [
        {"id": "\(secondRoundPanelID)", "image": "images/\(digestA).png", "width": 732, "height": 1278}
      ]}
    ], "marks": []}
    """
}

/// A valid format 3 board with two sheets, each holding one panel and a line on it; cases below break
/// one value of it.
private func sheetsJSON(
    firstSheetExtra: String = "",
    secondSheetID: String = "s-00000000-0000-4000-8000-000000000002",
    secondSheetName: String = "Step 2",
    secondSheetRoundID: String = "r-00000000-0000-4000-8000-00000000000b",
    secondSheetMarkOn: String = "p-00000000-0000-4000-8000-000000000002"
) -> String {
    func contents(round: String, panel: String, mark: String, on: String) -> String {
        """
        "rounds": [{"id": "\(round)", "columns": 1, "panels": [
          {"id": "\(panel)", "label": "A", "image": "images/\(digestA).png", "width": 200, "height": 100}]}],
        "marks": [{"id": "\(mark)", "type": "line", "on": "\(on)", "from": [1, 2], "to": [3, 4], "width": 10, "color": "#ff3b30"}]
        """
    }
    let first = contents(
        round: "r-00000000-0000-4000-8000-00000000000a", panel: "p-00000000-0000-4000-8000-000000000001",
        mark: "m-00000000-0000-4000-8000-000000000001", on: "p-00000000-0000-4000-8000-000000000001")
    let second = contents(
        round: secondSheetRoundID, panel: "p-00000000-0000-4000-8000-000000000002",
        mark: "m-00000000-0000-4000-8000-000000000002", on: secondSheetMarkOn)
    return """
        {"format": 3, "revision": 2, "sheets": [
          {"id": "s-00000000-0000-4000-8000-000000000001", "name": "Caf\u{e9}", \(firstSheetExtra) \(first)},
          {"id": "\(secondSheetID)", "name": "\(secondSheetName)", \(second)}
        ]}
        """
}

/// The comment records of `commentsJSON`: 5, Open on the board's one picture, and 1, sent in batch 1 about a picture gone since.
private func openComment(at: String = "[921, 2053]", drawings: [String] = Array(repeating: arrow(), count: 32), extra: String = "") -> String {
    #"{"number": 5, "panel": "p-00000000-0000-4000-8000-000000000001", "at": \#(at), "text": "Soften", \#(extra) "drawings": [\#(drawings.joined(separator: ","))]}"#
}

private func arrow(to: String = "[922, 2054]") -> String {
    ##"{"type": "arrow", "from": [0, 0], "to": \##(to), "width": 2, "color": "#abcdef"}"##
}

private func sentComment(batch: Int = 1) -> String {
    #"{"number": 1, "panel": "p-00000000-0000-4000-8000-000000000009", "text": "Less", "drawings": [], "batch": \#(batch), "sheet": "s-00000000-0000-4000-8000-000000000009", "label": null, "image": "images/\#(digestB).png", "size": [200, 100]}"#
}

/// A valid format 3 board at revision 7 with one picture of 922x2054 and two comments; cases below break one value of it.
private func commentsJSON(nextNumber: Int = 6, open: String = openComment(), sent: String = sentComment(), claimed: Int = 4) -> String {
    """
    {"format": 3, "revision": 7, "sheets": [{"id": "s-00000000-0000-4000-8000-000000000000", "name": "Sheet 1", "marks": [], "rounds": [
      {"id": "r-00000000-0000-4000-8000-00000000000a", "columns": 1, "panels": [
        {"id": "p-00000000-0000-4000-8000-000000000001", "label": "A", "image": "images/\(digestA).png", "width": 922, "height": 2054}]}]}],
     "comments": {"nextNumber": \(nextNumber), "nextBatch": 2, "items": [\(sent), \(open)],
       "batches": [{"number": 1, "sentRevision": 3, "claimedRevision": \(claimed), "items": [1]}]}}
    """
}

private func parse(_ json: String) throws(TackError) -> Board {
    try BoardFile.parse(Data(json.utf8), file: "/boards/b.tack/board.json")
}

struct MalformedCase: CustomTestStringConvertible, Sendable {
    let json: String
    let at: String
    let problem: String
    var testDescription: String { at + ": " + problem }
}

private let malformedCases: [MalformedCase] = [
    MalformedCase(json: "{", at: ".", problem: "not valid JSON: Unexpected end of file during JSON parse. around line 1, column 0."),
    MalformedCase(json: #"{"format": 1,,}"#, at: ".", problem: "not valid JSON: No string key for value in object around line 1, column 13."),
    MalformedCase(json: "1", at: ".", problem: "expected an object, found 1"),
    MalformedCase(json: "[]", at: ".", problem: "expected an object, found an array"),
    MalformedCase(json: boardJSON(format: "0"), at: ".format", problem: "expected a whole number of at least 1, found 0"),
    MalformedCase(json: boardJSON(format: #""1""#), at: ".format", problem: #"expected a whole number of at least 1, found "1""#),
    MalformedCase(json: boardJSON(format: "1.0"), at: ".format", problem: "expected a whole number of at least 1, found 1.0"),
    MalformedCase(json: boardJSON(format: "1e0"), at: ".format", problem: "expected a whole number of at least 1, found 1.0"),
    MalformedCase(json: boardJSON(format: "true"), at: ".format", problem: "expected a whole number of at least 1, found true"),
    MalformedCase(json: boardJSON(format: "-99999999999999999999"), at: ".format", problem: "expected a whole number of at least 1, found -99999999999999999999"),
    MalformedCase(json: boardJSON(revision: ""), at: ".revision", problem: "missing"),
    MalformedCase(json: boardJSON(revision: #""revision": -1,"#), at: ".revision", problem: "expected a whole number of at least 0, found -1"),
    MalformedCase(json: boardJSON(columns: "0"), at: ".rounds[0].columns", problem: "expected a whole number of at least 1, found 0"),
    MalformedCase(json: boardJSON(columns: "2.0"), at: ".rounds[0].columns", problem: "expected a whole number of at least 1, found 2.0"),
    MalformedCase(json: boardJSON(firstRoundExtra: #" "extra": true,"#), at: ".rounds[0].extra", problem: "unknown key"),
    MalformedCase(json: boardJSON(firstRoundExtra: #" "a.\"b": true,"#), at: #".rounds[0].["a.\"b"]"#, problem: "unknown key"),
    MalformedCase(
        json: boardJSON(firstPanel: #"{"id": "p-00000000-0000-4000-8000-000000000001", "image": "images/\#(digestA).png", "width": -5, "height": 2054}"#),
        at: ".rounds[0].panels[0].width", problem: "expected a whole number from 1 to 16384, found -5"),
    MalformedCase(
        json: boardJSON(firstPanel: #"{"id": "p-00000000-0000-4000-8000-000000000001", "image": "images/\#(digestA).png", "width": 922, "height": 16385}"#),
        at: ".rounds[0].panels[0].height", problem: "expected a whole number from 1 to 16384, found 16385"),
    MalformedCase(
        json: boardJSON(firstPanel: #"{"id": "p-00000000-0000-4000-8000-000000000001", "image": "../escape.png", "width": 922, "height": 2054}"#),
        at: ".rounds[0].panels[0].image", problem: #"expected "images/<sha256>.<extension>", found "../escape.png""#),
    MalformedCase(
        json: boardJSON(firstPanel: #"{"id": "P-00000000-0000-4000-8000-000000000001", "image": "images/\#(digestA).png", "width": 922, "height": 2054}"#),
        at: ".rounds[0].panels[0].id", problem: #"expected "p-" and a lowercase UUID, found "P-00000000-0000-4000-8000-000000000001""#),
    MalformedCase(
        json: boardJSON(firstPanel: #"{"id": "p-00000000-0000-4000-8000-000000000001", "label": "", "image": "images/\#(digestA).png", "width": 922, "height": 2054}"#),
        at: ".rounds[0].panels[0].label", problem: #"expected a non-empty string or null, found """#),
    MalformedCase(
        json: boardJSON(secondRoundPanelID: "p-00000000-0000-4000-8000-000000000001"),
        at: ".rounds[1].panels[0].id", problem: "duplicate panel id p-00000000-0000-4000-8000-000000000001"),
    MalformedCase(
        json: #"{"format": 2, "revision": 0, "rounds": [{"id": "r-00000000-0000-4000-8000-00000000000a", "columns": 1, "panels": []}], "marks": []}"#,
        at: ".rounds[0].panels", problem: "expected at least one panel"),
    MalformedCase(json: #"{"format": 3, "revision": 0, "sheets": []}"#, at: ".sheets", problem: "expected at least one sheet"),
    MalformedCase(json: #"{"format": 3, "revision": 0, "sheets": [], "marks": []}"#, at: ".marks", problem: "unknown key"),
    MalformedCase(json: sheetsJSON(firstSheetExtra: #""position": [0, 0],"#), at: ".sheets[0].position", problem: "unknown key"),
    MalformedCase(
        json: sheetsJSON(secondSheetID: "s-00000000-0000-4000-8000-000000000001"),
        at: ".sheets[1].id", problem: "duplicate sheet id s-00000000-0000-4000-8000-000000000001"),
    // "é" as one scalar on the first sheet, as "e" and a combining accent on the second.
    MalformedCase(json: sheetsJSON(secondSheetName: #"Caf\u0065\u0301"#), at: ".sheets[1].name", problem: "duplicate sheet name \"Cafe\u{301}\""),
    MalformedCase(
        json: sheetsJSON(secondSheetName: "Step 2 "), at: ".sheets[1].name",
        problem: "expected a name that is not blank, with no whitespace at either end and no line break or control character, found \"Step 2 \""),
    MalformedCase(
        json: sheetsJSON(secondSheetRoundID: "r-00000000-0000-4000-8000-00000000000a"),
        at: ".sheets[1].rounds[0].id", problem: "duplicate round id r-00000000-0000-4000-8000-00000000000a"),
    MalformedCase(
        json: sheetsJSON(secondSheetMarkOn: "p-00000000-0000-4000-8000-000000000001"),
        at: ".sheets[1].marks[0].on", problem: "unknown panel p-00000000-0000-4000-8000-000000000001"),
    MalformedCase(
        json: commentsJSON(open: openComment(at: "[922, 60]")), at: ".comments.items[1].at",
        problem: "expected a pixel of the picture, which is 922x2054 px, found [922,60]"),
    MalformedCase(
        json: commentsJSON(open: openComment(drawings: Array(repeating: arrow(), count: 33))), at: ".comments.items[1].drawings",
        problem: "expected at most 32 drawings, found 33"),
    MalformedCase(
        json: commentsJSON(open: openComment(drawings: [arrow(), arrow(to: "[923, 5]")])), at: ".comments.items[1].drawings",
        problem: "expected drawings inside the picture, which is 922x2054 px"),
    MalformedCase(
        json: commentsJSON(open: openComment(drawings: [arrow(to: "[0, 0]")])), at: ".comments.items[1].drawings[0].to",
        problem: "expected distinct endpoints"),
    MalformedCase(json: commentsJSON(open: openComment(extra: #""reply": "Done","#)), at: ".comments.items[1].reply", problem: "unknown key"),
    MalformedCase(json: commentsJSON(open: openComment(extra: #""text": "Soften","#)), at: ".comments.items[1]", problem: #"repeated key "text""#),
    MalformedCase(json: commentsJSON(sent: sentComment(batch: 3)), at: ".comments.batches[0].items[0]", problem: "comment 1 was not sent in batch 1"),
    MalformedCase(
        json: commentsJSON(claimed: 8), at: ".comments.batches[0].claimedRevision",
        problem: "expected a revision after the send and the claim before it and no later than the board's, which is 7, found 8"),
    MalformedCase(
        json: commentsJSON(nextNumber: 5), at: ".comments.nextNumber", problem: "expected a number above every comment's, found 5"),
]

@Test("Identical repeated keys in a stored board still parse")
func repeatedStoredRevision() throws {
    let board = try parse(boardJSON(revision: #""revision":2,"revision":2,"#))
    #expect(board.revision.value == 2)
}

@Test("Stored image and revision errors show the complete decoded value")
func storedErrorsShowLongValues() throws {
    let image = boardJSON(firstPanel: #"{"id":"p-00000000-0000-4000-8000-000000000001","image":"images/0123456789012345678901234567890123456789.png","width":922,"height":2054}"#)
    let revision = boardJSON(revision: #""revision":123456789012345678901234567890123456789012345,"#)
    for (document, expected) in [
        (image, #"at .rounds[0].panels[0].image: expected "images/<sha256>.<extension>", found "images/0123456789012345678901234567890123456789.png""#),
        (revision, "at .revision: expected a whole number of at least 0, found 123456789012345678901234567890123456789000000"),
    ] {
        let folder = try TemporaryFolder()
        try #require(try tack("new", "b.tack", in: folder).status == 0)
        let file = folder.path("b.tack/board.json")
        try Data(document.utf8).write(to: URL(fileURLWithPath: file))
        let result = try tack("list", "b.tack", in: folder)
        #expect(result == CommandResult(status: 1, stdout: "", stderr: errorLine("malformed-board", "\(file) \(expected)")))
    }
}

@Test("A malformed board.json is refused, naming the JSON path and the value at fault", arguments: malformedCases)
func malformedBoardNamesThePath(_ example: MalformedCase) {
    #expect(throws: TackError.malformedBoard(file: "/boards/b.tack/board.json", at: example.at, problem: example.problem)) {
        try parse(example.json)
    }
}

@Test("Comments are read up to the last pixel of a picture and to 32 drawings, and written back as they were, byte for byte")
func commentsAreReadAndWritten() throws {
    let full = try parse(commentsJSON())
    #expect(full.comments.items.map(\.number) == [1, 5] && full.comments.items[1].at == CommentPixel(x: 921, y: 2053))
    #expect(full.comments.items[1].drawings.count == 32)

    let stored = """
        {
          "comments" : {
            "batches" : [
              {
                "claimedRevision" : 4,
                "items" : [
                  1
                ],
                "number" : 1,
                "sentRevision" : 3
              },
              {
                "items" : [
                  3
                ],
                "number" : 2,
                "sentRevision" : 6
              }
            ],
            "items" : [
              {
                "batch" : 1,
                "done" : true,
                "drawings" : [

                ],
                "image" : "images/\(digestB).jpeg",
                "label" : null,
                "number" : 1,
                "panel" : "p-00000000-0000-4000-8000-000000000009",
                "reply" : "See D.",
                "sheet" : "s-00000000-0000-4000-8000-000000000009",
                "size" : [
                  200,
                  100
                ],
                "text" : "Less"
              },
              {
                "at" : [
                  199,
                  0
                ],
                "batch" : 2,
                "drawings" : [

                ],
                "image" : "images/\(digestA).png",
                "label" : "Cafe\u{301}",
                "number" : 3,
                "panel" : "p-00000000-0000-4000-8000-000000000001",
                "sheet" : "s-00000000-0000-4000-8000-000000000000",
                "size" : [
                  200,
                  100
                ],
                "text" : "Cafe\u{301} \\"tone\\"\\nagain"
              },
              {
                "drawings" : [
                  {
                    "color" : "#abcdef",
                    "from" : [
                      0,
                      0.5
                    ],
                    "to" : [
                      922,
                      2054
                    ],
                    "type" : "arrow",
                    "width" : 2
                  },
                  {
                    "color" : "#ff3b30",
                    "from" : [
                      1,
                      2
                    ],
                    "to" : [
                      3,
                      4
                    ],
                    "type" : "rect",
                    "width" : 10
                  }
                ],
                "number" : 5,
                "panel" : "p-00000000-0000-4000-8000-000000000001",
                "text" : "Soften"
              }
            ],
            "nextBatch" : 3,
            "nextNumber" : 9
          },
          "format" : 3,
          "revision" : 7,
          "sheets" : [
            {
              "id" : "s-00000000-0000-4000-8000-000000000000",
              "marks" : [

              ],
              "name" : "Sheet 1",
              "rounds" : [
                {
                  "columns" : 1,
                  "id" : "r-00000000-0000-4000-8000-00000000000a",
                  "panels" : [
                    {
                      "height" : 2054,
                      "id" : "p-00000000-0000-4000-8000-000000000001",
                      "image" : "images/\(digestA).png",
                      "label" : "B",
                      "width" : 922
                    }
                  ]
                }
              ]
            }
          ]
        }

        """
    let board = try parse(stored)
    let items = board.comments.items
    #expect(items.map(\.state.batch) == [1, 2, nil])
    #expect(items.map(\.state.target?.sheet.rawValue) == ["s-00000000-0000-4000-8000-000000000009", "s-00000000-0000-4000-8000-000000000000", nil])
    #expect(items.map(\.state.target?.image.path) == ["images/\(digestB).jpeg", "images/\(digestA).png", nil])
    #expect(items.map(\.state.target?.label) == [nil, BoardLabel("Cafe\u{301}"), nil])
    #expect(board.comments.batches.map(\.claimedRevision) == [Revision(4), nil] && board.comments.nextNumber == 9)
    #expect(BoardFile.encode(board) == Data(stored.utf8))
}

/// The largest two are too large for Int64; one fits UInt64 and one fits no integer type.
@Test("A board.json from a newer format is refused, naming both versions, whatever its shape",
      arguments: ["4", "9223372036854775808", "99999999999999999999"])
func newerFormatIsRefused(_ format: String) {
    #expect(throws: TackError.unsupportedFormat(file: "/boards/b.tack/board.json", found: format, supported: [2, 3])) {
        try parse(#"{"format": \#(format), "pages": "a shape format 1 never had"}"#)
    }
}

@Test("A valid board.json parses to its values, and encoding writes it back in a fixed form")
func parseAndEncode() throws {
    let board = try parse(boardJSON())
    #expect(board.revision == Revision(2))
    #expect(board.rounds.map(\.id.rawValue) == ["r-00000000-0000-4000-8000-00000000000a", "r-00000000-0000-4000-8000-00000000000b"])
    #expect(board.rounds.map(\.columns.value) == [2, 1])
    let panels = board.rounds.flatMap(\.panels)
    #expect(panels.map(\.label) == ["A Today", nil, nil])
    #expect(panels.map(\.image.path) == ["images/\(digestA).png", "images/\(digestB).jpeg", "images/\(digestA).png"])
    #expect(panels.map(\.size.width) == [922, 2860, 732])
    #expect(panels.map(\.size.height) == [2054, 2054, 1278])

    let encoded = String(decoding: BoardFile.encode(board), as: UTF8.self)
    #expect(encoded == """
        {
          "format" : 3,
          "revision" : 2,
          "sheets" : [
            {
              "id" : "s-00000000-0000-4000-8000-000000000000",
              "marks" : [

              ],
              "name" : "Sheet 1",
              "rounds" : [
                {
                  "columns" : 2,
                  "id" : "r-00000000-0000-4000-8000-00000000000a",
                  "panels" : [
                    {
                      "height" : 2054,
                      "id" : "p-00000000-0000-4000-8000-000000000001",
                      "image" : "images/\(digestA).png",
                      "label" : "A Today",
                      "width" : 922
                    },
                    {
                      "height" : 2054,
                      "id" : "p-00000000-0000-4000-8000-000000000002",
                      "image" : "images/\(digestB).jpeg",
                      "label" : null,
                      "width" : 2860
                    }
                  ]
                },
                {
                  "columns" : 1,
                  "id" : "r-00000000-0000-4000-8000-00000000000b",
                  "panels" : [
                    {
                      "height" : 1278,
                      "id" : "p-00000000-0000-4000-8000-000000000003",
                      "image" : "images/\(digestA).png",
                      "label" : null,
                      "width" : 732
                    }
                  ]
                }
              ]
            }
          ]
        }

        """)
    #expect(try parse(encoded) == board)
}
