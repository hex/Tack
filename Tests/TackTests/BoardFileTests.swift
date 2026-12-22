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

/// The largest two are too large for Int64; one fits UInt64 and one fits no integer type.
@Test("A board.json from a newer format is refused, naming both versions, whatever its shape",
      arguments: ["3", "9223372036854775808", "99999999999999999999"])
func newerFormatIsRefused(_ format: String) {
    #expect(throws: TackError.unsupportedFormat(file: "/boards/b.tack/board.json", found: format, supported: 2)) {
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
          "format" : 2,
          "marks" : [

          ],
          "revision" : 2,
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

        """)
    #expect(try parse(encoded) == board)
}
