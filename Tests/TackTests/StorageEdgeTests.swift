import Darwin
import Foundation
import Testing
@testable import TackCore

/// The first entry of `folder` whose name passes `matches`, in the order the folder lists them.
private func firstEntry(in folder: String, matching matches: (String) -> Bool) -> String? {
    guard let entries = opendir(folder) else { return nil }
    defer { closedir(entries) }
    while let entry = readdir(entries) {
        let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
            String(decoding: bytes.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
        }
        if matches(name) { return name }
    }
    return nil
}

/// Publishes `staged`, giving what publishing gave.
private func publishing(_ staged: consuming StagedBoard) -> Result<Void, TackError> {
    do throws(TackError) {
        try staged.publish()
        return .success(())
    } catch {
        return .failure(error)
    }
}

@Test("A new whose board's name is taken while it builds the board, and whose working folder another folder takes the place of, fails with board-exists and removes only what it made")
func failedNewRemovesOnlyWhatItMade() throws {
    let folder = try TemporaryFolder()
    try FileManager.default.createDirectory(atPath: folder.path("stand-in"), withIntermediateDirectories: false)
    try Data("kept".utf8).write(to: folder.url.appending(path: "stand-in/sentinel.txt"))
    let staged = try BoardFolder.stage(at: folder.url.appending(path: "b.tack"))
    let stage = staged.staging.lastPathComponent
    #expect(renamex_np(staged.staging.filePath, folder.path("stand-in"), UInt32(RENAME_SWAP)) == 0)
    #expect(mkdir(folder.path("b.tack"), 0o755) == 0)

    let published = publishing(staged)
    #expect(throws: TackError.boardExists(path: folder.path("b.tack"))) { try published.get() }
    #expect(try listing(folder.path(stage)) == ["sentinel.txt"])
    #expect(try fileBytes(folder.path("\(stage)/sentinel.txt")) == Data("kept".utf8))
    // The folder new built, at the stand-in's name now, holds nothing new made in it.
    #expect(try listing(folder.path("stand-in")) == [])
    #expect(try listing(folder.path("b.tack")) == [])
}

@Test("A new whose working folder another process moves aside, after swapping a file of its own in for the folder's board.json, removes only what it made: that file is kept")
func failedNewKeepsAFileSwappedIntoItsMovedWorkingFolder() throws {
    let folder = try TemporaryFolder()
    try Data("kept".utf8).write(to: folder.url.appending(path: "sentinel"))
    let staged = try BoardFolder.stage(at: folder.url.appending(path: "b.tack"))
    let stage = staged.staging.filePath
    #expect(renamex_np("\(stage)/board.json", folder.path("sentinel"), UInt32(RENAME_SWAP)) == 0)
    #expect(rename(stage, folder.path("aside")) == 0)

    let published = publishing(staged)
    #expect(throws: TackError.io(operation: "create", path: stage, errno: ENOENT)) { try published.get() }
    #expect(FileManager.default.contents(atPath: folder.path("aside/board.json")) == Data("kept".utf8))
    #expect(try listing(folder.path("aside")) == ["board.json"])
    #expect(!FileManager.default.fileExists(atPath: folder.path("b.tack")))
}

@Test("A new whose working folder another process swaps for a board of its own publishes nothing, and keeps that board whole")
func newPublishesOnlyItsOwnWorkingFolder() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 5, height: 5, shade: 1)
    let other = try BoardFolder.create(at: folder.url.appending(path: "other.tack"))
    _ = try other.addRound([ImportRequest(source: folder.url.appending(path: "a.png"), label: "A")], columns: ColumnCount(1)!)
    let otherBoard = try fileBytes(other.boardFile)
    let otherImages = try listing(other.imagesFolder.filePath)
    let staged = try BoardFolder.stage(at: folder.url.appending(path: "b.tack"))
    let stage = staged.staging.lastPathComponent
    #expect(renamex_np(staged.staging.filePath, folder.path("other.tack"), UInt32(RENAME_SWAP)) == 0)

    let published = publishing(staged)
    #expect(throws: TackError.io(operation: "create", path: folder.path("b.tack"), errno: ENOENT)) { try published.get() }
    #expect(!FileManager.default.fileExists(atPath: folder.path("b.tack")))
    #expect(try fileBytes(folder.path("\(stage)/board.json")) == otherBoard)
    #expect(try listing(folder.path("\(stage)/images")) == otherImages)
    // The folder new built, at the other board's name now, holds nothing new made in it.
    #expect(try listing(folder.path("other.tack")) == [])
}

@Test("A new whose working folder loses its images folder before the rename publishes nothing")
func newPublishesOnlyAWholeBoard() throws {
    let folder = try TemporaryFolder()
    let staged = try BoardFolder.stage(at: folder.url.appending(path: "b.tack"))
    let stage = staged.staging.filePath
    #expect(rmdir("\(stage)/images") == 0)

    let published = publishing(staged)
    #expect(throws: TackError.io(operation: "create", path: "\(stage)/images", errno: ENOENT)) { try published.get() }
    #expect(!FileManager.default.fileExists(atPath: folder.path("b.tack")))
    #expect(!FileManager.default.fileExists(atPath: stage))
}

@Test("A new whose working folder's board.json another file takes the place of before the rename publishes nothing, and keeps that file")
func newPublishesOnlyTheBoardFileItWrote() throws {
    let folder = try TemporaryFolder()
    try Data("kept".utf8).write(to: folder.url.appending(path: "stand-in"))
    let staged = try BoardFolder.stage(at: folder.url.appending(path: "b.tack"))
    let stage = staged.staging.filePath
    #expect(renamex_np("\(stage)/board.json", folder.path("stand-in"), UInt32(RENAME_SWAP)) == 0)

    let published = publishing(staged)
    #expect(throws: TackError.io(operation: "create", path: folder.path("b.tack"), errno: ENOENT)) { try published.get() }
    #expect(!FileManager.default.fileExists(atPath: folder.path("b.tack")))
    #expect(FileManager.default.contents(atPath: "\(stage)/board.json") == Data("kept".utf8))
    #expect(try listing(stage) == ["board.json"])
}

@Test("A new that cannot look up its board's path reports the system error, before it builds the board and after")
func newReportsALookupItCannotMake() throws {
    let folder = try TemporaryFolder()
    let url = folder.url.appending(path: "b.tack")
    // Without search permission on the folder that holds it, nothing at the board's path can be looked up.
    #expect(chmod(folder.url.filePath, 0o600) == 0)
    let early = Result { () throws(TackError) in try BoardFolder.create(at: url) }
    #expect(chmod(folder.url.filePath, 0o755) == 0)
    #expect(throws: TackError.io(operation: "create", path: url.filePath, errno: EACCES)) { try early.get() }

    let staged = try BoardFolder.stage(at: url)
    let stage = staged.staging.filePath
    #expect(chmod(folder.url.filePath, 0o600) == 0)
    let published = publishing(staged)
    #expect(chmod(folder.url.filePath, 0o755) == 0)
    #expect(throws: TackError.io(operation: "create", path: url.filePath, errno: EACCES)) { try published.get() }
    #expect(!FileManager.default.fileExists(atPath: url.filePath))
    // The working folder, which rmdir could not reach, holds nothing new made in it.
    #expect(try listing(stage) == [])
}

@Test("A board.json write whose temporary file another file takes the place of before the rename is refused, and board.json stays as it was")
func writeRefusesASubstitutedTemporaryBoardFile() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("first.png"), width: 5, height: 5, shade: 1)
    let board = try BoardFolder.create(at: folder.url.appending(path: "b.tack"))
    let (written, _, _, _) = try board.addRound([ImportRequest(source: folder.url.appending(path: "first.png"), label: "First")], columns: ColumnCount(1)!)
    let before = try fileBytes(board.boardFile)
    try Data().write(to: folder.url.appending(path: "stand-in"))

    let attempt = try board.withHeldBoard { held, _ throws(TackError) in
        let temporary = try board.stageBoardFile(in: held.root, contents: BoardFile.encode(.empty), replacing: board.readManifest(in: held.root))
        let swapped = renamex_np("\(board.path)/\(temporary.name)", folder.path("stand-in"), UInt32(RENAME_SWAP)) == 0
        let replaced = Result { () throws(TackError) in try board.publishBoardFile(temporary, in: held.root) }
        return (temporary: temporary.name, swapped: swapped, replaced: replaced)
    }
    #expect(attempt.swapped)
    #expect(throws: TackError.replaced(operation: "write", path: board.boardFile)) { try attempt.replaced.get() }
    #expect(try fileBytes(board.boardFile) == before)
    #expect(try board.read() == written)
    #expect(try fileBytes("\(board.path)/\(attempt.temporary)") == Data())
}

@Test("A publish whose first copy's rename fails leaves an entry another process put at a later copy's name")
func publishLeavesAnEntryPutAtACopysName() throws {
    let folder = try TemporaryFolder()
    for (index, name) in ["a.png", "b.png"].enumerated() {
        try writeImage(folder.path(name), width: 5 + index, height: 5, shade: 1 + index)
    }
    let board = try BoardFolder.create(at: folder.url.appending(path: "b.tack"))
    let images = board.imagesFolder.filePath
    let request = { (name: String) in ImportRequest(source: folder.url.appending(path: name), label: nil) }
    try Data("kept".utf8).write(to: folder.url.appending(path: "stand-in"))

    // The first copy's rename fails, so the publish removes every copy not yet stored.
    let failed = try board.withHeldBoard { held, _ throws(TackError) in
        let staged = try ImageImport.stage(CheckedSource(request("a.png")), then: [request("b.png")], in: held.images, at: board.imagesFolder)
        let removed = unlinkat(held.images, staged[0].temporary, 0) == 0
        let swapped = renamex_np("\(images)/\(staged[1].temporary)", folder.path("stand-in"), UInt32(RENAME_SWAP)) == 0
        let published = Result { () throws(TackError) in try ImageImport.publish(staged, in: held.images, at: board.imagesFolder) }
        return (staged: staged, removed: removed, swapped: swapped, published: published)
    }
    #expect(failed.removed && failed.swapped)
    let name = "\(failed.staged[0].ref.digest).\(failed.staged[0].ref.fileExtension)"
    #expect(throws: TackError.io(operation: "store", path: "\(images)/\(name)", errno: ENOENT)) { try failed.published.get() }
    #expect(FileManager.default.contents(atPath: "\(images)/\(failed.staged[1].temporary)") == Data("kept".utf8))
}

@Test("An add whose board folder gets another images folder in place of the one it stored its images in, before board.json is written, is refused, and board.json stays as it was")
func addRefusesAReplacedImagesFolder() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 5, height: 5, shade: 1)
    let board = try BoardFolder.create(at: folder.url.appending(path: "b.tack"))
    let before = try fileBytes(board.boardFile)
    let images = folder.path("b.tack/images")

    // The add stores its image, then waits for the lock this holds while the images folder is replaced.
    let (started, replaced) = try board.withExclusiveLock { () throws(TackError) in
        let add = Result { try startTack(["add", "b.tack", "a.png"], in: folder) }
        // Bounded, and long enough for a loaded machine to start the add.
        let deadline = ContinuousClock.now + .seconds(60)
        while firstEntry(in: images, matching: { $0.hasSuffix(".png") && !$0.hasPrefix(".") }) == nil, ContinuousClock.now < deadline {
            usleep(1000)
        }
        let stored = firstEntry(in: images, matching: { $0.hasSuffix(".png") && !$0.hasPrefix(".") })
        return (add, stored != nil && rename(images, folder.path("b.tack/images-aside")) == 0 && mkdir(images, 0o755) == 0)
    }
    let result = try started.get().finish()

    #expect(replaced)
    #expect(result == CommandResult(status: 1, stdout: "", stderr: errorLine("io", "write \(board.boardFile): No such file or directory")))
    #expect(try fileBytes(board.boardFile) == before)
    #expect(try listing(images) == [])
}
@Test("Publishing a staged copy that another file has taken the place of stores nothing under the copy's digest and leaves that file")
func publishRefusesACopyThatIsNoLongerTheOneChecked() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("red.png"), width: 5, height: 5, shade: 255)
    try writeImage(folder.path("blue.png"), width: 5, height: 5, shade: 0)
    let board = try BoardFolder.create(at: folder.url.appending(path: "b.tack"))
    let images = board.imagesFolder.filePath
    let blue = try fileBytes(folder.path("blue.png"))

    let published = try board.withHeldBoard { held, _ throws(TackError) in
        let red = ImportRequest(source: folder.url.appending(path: "red.png"), label: nil)
        let staged = try ImageImport.stage(CheckedSource(red), then: [], in: held.images, at: board.imagesFolder)
        let swapped = renamex_np("\(images)/\(staged[0].temporary)", folder.path("blue.png"), UInt32(RENAME_SWAP)) == 0
        let result = Result { () throws(TackError) in try ImageImport.publish(staged, in: held.images, at: board.imagesFolder) }
        return (staged: staged[0], swapped: swapped, result: result)
    }
    #expect(published.swapped)
    let name = "\(published.staged.ref.digest).\(published.staged.ref.fileExtension)"
    #expect(throws: TackError.io(operation: "store", path: "\(images)/\(name)", errno: ENOENT)) { try published.result.get() }
    #expect(!FileManager.default.fileExists(atPath: "\(images)/\(name)"))
    #expect(try fileBytes("\(images)/\(published.staged.temporary)") == blue)
}

@Test("new creates a board whose name has the 255 bytes a name can have")
func newTakesTheLongestName() throws {
    let folder = try TemporaryFolder()
    let name = String(repeating: "a", count: 250) + ".tack"
    let result = try tack("new", name, in: folder)
    #expect(result.stderr == "")
    #expect(try result.output(NewOutput.self) == NewOutput(board: folder.path(name), revision: 0))
    #expect(try listing(folder.path(name)) == ["board.json", "images"])
}

@Test("new refuses a board whose board.json would have a path too long to look up, and makes nothing")
func newRefusesAPathTooLongForItsBoardFile() throws {
    let folder = try TemporaryFolder()
    // A parent of 760 bytes and a name of 255 give the board a path of 1016 bytes, within the 1023 a
    // path can have, and its board.json one of 1027, past it.
    var parent = folder.url.filePath
    while parent.utf8.count + 201 <= 760 { parent += "/" + String(repeating: "d", count: 200) }
    parent += "/" + String(repeating: "e", count: 760 - parent.utf8.count - 1)
    try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
    let board = parent + "/" + String(repeating: "a", count: 250) + ".tack"
    #expect(board.utf8.count == 1016)

    let result = try tack("new", board, in: folder)
    #expect(result == CommandResult(status: 1, stdout: "", stderr: errorLine("io", "create \(board)/board.json: File name too long")))
    #expect(try listing(parent) == [])
}
