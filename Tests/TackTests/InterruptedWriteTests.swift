import Foundation
import Testing
import TackCore

/// A write that fails after the images are stored stands in for a crash at that point: the board
/// folder is made read-only while images/ stays writable, so the add gets as far as writing
/// board.json and no further.
@Test("A board.json write that fails leaves the old board.json whole, and only images it already names")
func failedWriteLeavesTheBoardWhole() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("first.png"), width: 5, height: 5, shade: 1)
    try writeImage(folder.path("second.png"), width: 6, height: 6, shade: 2)
    #expect(try tack("add", "b.tack", "first.png=First", in: folder).status == 0)
    let boardBefore = try fileBytes(folder.path("b.tack/board.json"))
    let storedBefore = try listing(folder.path("b.tack/images"))

    #expect(chmod(folder.path("b.tack"), 0o555) == 0)
    let result = try tack("add", "b.tack", "second.png=Second", in: folder)
    #expect(chmod(folder.path("b.tack"), 0o755) == 0)

    #expect(result.status == 1)
    #expect(result.stdout == "")
    #expect(result.error == ["error": "io", "message": "write \(folder.path("b.tack/board.json")): Permission denied"])
    #expect(try fileBytes(folder.path("b.tack/board.json")) == boardBefore)
    let board = try BoardFile.parse(fileBytes(folder.path("b.tack/board.json")), file: "board.json")
    let named = Set(board.rounds.flatMap(\.panels).map { String($0.image.path.dropFirst("images/".count)) })
    #expect(named == Set(storedBefore))
    // The second image was stored before the write was tried; an unnamed stored image is allowed.
    #expect(try listing(folder.path("b.tack/images")).count == 2)
    #expect(try listing(folder.path("b.tack")) == ["board.json", "images", "thumbnails"])
}

/// board.json is replaced by renaming a new file over it, never rewritten in place, so a reader that
/// opened it before an add goes on reading the whole old board.
@Test("A reader that opened board.json before an add still reads the whole old board after the add")
func openReaderKeepsTheOldBoard() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("first.png"), width: 5, height: 5, shade: 1)
    try writeImage(folder.path("second.png"), width: 6, height: 6, shade: 2)
    #expect(try tack("add", "b.tack", "first.png=First", in: folder).status == 0)
    let boardFile = folder.path("b.tack/board.json")
    let boardBefore = try fileBytes(boardFile)
    let reader = try #require(FileHandle(forReadingAtPath: boardFile))

    #expect(try tack("add", "b.tack", "second.png=Second", in: folder).status == 0)

    try reader.seek(toOffset: 0)
    let seenByReader = try #require(try reader.readToEnd())
    try reader.close()
    #expect(seenByReader == boardBefore)
    #expect(try BoardFile.parse(seenByReader, file: "board.json").revision == Revision(1))
    #expect(try BoardFile.parse(fileBytes(boardFile), file: "board.json").revision == Revision(2))
}
