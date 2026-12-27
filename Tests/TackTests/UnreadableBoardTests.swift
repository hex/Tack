import Foundation
import Testing

@Test("add and list refuse a board.json from a newer format or with a bad value, and change nothing")
func addAndListRefuseABoardTheyCannotRead() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 3, height: 3)
    let boardFile = folder.path("b.tack/board.json")
    let contents: [(json: String, code: String, message: String)] = [
        (#"{"format": 4, "revision": 7, "pages": []}"#,
         "unsupported-format", "\(boardFile) has format 4; this version of Tack reads formats 2 and 3 only"),
        (#"{"format": 2, "revision": 1, "rounds": [{"id": "r-00000000-0000-4000-8000-000000000001", "columns": 0, "panels": []}], "marks": []}"#,
         "malformed-board", "\(boardFile) at .rounds[0].columns: expected a whole number of at least 1, found 0"),
    ]
    for content in contents {
        try? FileManager.default.removeItem(atPath: folder.path("b.tack"))
        #expect(try tack("new", "b.tack", in: folder).status == 0)
        try Data(content.json.utf8).write(to: URL(fileURLWithPath: boardFile))
        for arguments in [["list", "b.tack"], ["add", "b.tack", "a.png"]] {
            let result = try tack(arguments, in: folder)
            #expect(result.status == 1)
            #expect(result.stdout == "")
            #expect(result.error == ["error": content.code, "message": content.message])
            #expect(try fileBytes(boardFile) == Data(content.json.utf8))
            #expect(try listing(folder.path("b.tack/images")) == [])
        }
    }
}
