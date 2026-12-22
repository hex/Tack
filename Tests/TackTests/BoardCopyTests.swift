import Darwin
import Foundation
@testable import TackCore
import Testing

/// A source board in `fixture`'s draft store at revision 3: a first round of a.png, b.png and a.png
/// again, a round tack add made with a label, and a mark tack mark made.
private func sourceBoard(_ fixture: DraftFixture) throws -> Draft {
    let a = try fixture.image("a.png", shade: 1)
    let (draft, added) = try fixture.store.createDraft([a, try fixture.image("b.png", shade: 2), a])
    try writeImage(fixture.folder.path("c.png"), width: 4, height: 4, shade: 3)
    #expect(try tack("add", draft.boardURL.filePath, "c.png=Labelled", in: fixture.folder).status == 0)
    try writeRectBatch("mark.json", revision: 2, id: "m-00000000-0000-4000-8000-000000000001", on: added.round.panels[1].id, in: fixture.folder)
    #expect(try tack("mark", draft.boardURL.filePath, "mark.json", in: fixture.folder).status == 0)
    return draft
}

/// What `tack list` prints for the board at `board`, with that path written as BOARD.
private func listed(_ board: String, in fixture: DraftFixture) throws -> String {
    let result = try tack("list", board, in: fixture.folder)
    #expect(result.status == 0)
    return result.stdout.replacingOccurrences(of: board, with: "BOARD")
}

/// The PNG `tack export` writes for the board at `board`, 400 pixels wide.
private func exported(_ board: String, as name: String, in fixture: DraftFixture) throws -> Data {
    #expect(try tack("export", board, "--width", "400", name, in: fixture.folder).status == 0)
    return try fileBytes(fixture.folder.path(name))
}

@Test("Save As holds the revision it read while tack add and tack mark go on writing to the original, which keeps everything they wrote")
func copyHoldsOneRevision() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let source = draft.boardURL.filePath
    let destination = fixture.folder.path("Copy.tack")
    let captured = try CopySource(draft.boardURL)
    let imagesBefore = try listing("\(source)/images")

    try writeImage(fixture.folder.path("d.png"), width: 5, height: 5, shade: 9)
    #expect(try tack("add", source, "d.png", in: fixture.folder).status == 0)
    let round = try BoardFolder.open(at: draft.boardURL).read().rounds[0].panels[0].id
    try writeRectBatch("later.json", revision: 4, id: "m-00000000-0000-4000-8000-000000000002", on: round, in: fixture.folder)
    #expect(try tack("mark", source, "later.json", in: fixture.folder).status == 0)

    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        try staged.publish(outside: fixture.store)
        #expect(staged.removeStaging() == nil)
    }
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == captured.board)
    #expect(captured.board.revision == Revision(3))
    #expect(try listing("\(destination)/images") == imagesBefore)
    let original = try BoardFolder.open(at: draft.boardURL).read()
    #expect(original.revision == Revision(5))
    #expect(original.rounds.count == 3)
    #expect(original.marks.count == 2)
}

@Test("Save As refuses an image the board names that is missing, a link or bytes its digest does not name, by the image's path, and leaves nothing at the destination or beside it")
func copyRefusesUnsafeImages() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let board = try BoardFolder.open(at: draft.boardURL).read()
    let image = board.rounds[0].panels[1].image
    let path = try BoardFolder.open(at: draft.boardURL).path(of: image)
    let bytes = try fileBytes(path)
    let destination = URL(filePath: fixture.folder.path("Copy.tack"))
    let elsewhere = fixture.folder.path("elsewhere.png")
    try bytes.write(to: URL(filePath: elsewhere))

    try FileManager.default.removeItem(atPath: path)
    try #require(symlink(elsewhere, path) == 0)
    #expect(throws: DraftStoreError.copyRefused(path: path, .imageNotAFile)) { try fixture.store.copyBoard(at: draft.boardURL, to: destination) }

    try FileManager.default.removeItem(atPath: path)
    #expect(throws: DraftStoreError.copyRefused(path: path, .imageMissing)) { try fixture.store.copyBoard(at: draft.boardURL, to: destination) }

    // The SHA-256 of "abc", from FIPS 180-2's first example.
    try Data("abc".utf8).write(to: URL(filePath: path))
    let found = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    #expect(throws: DraftStoreError.copyRefused(path: path, .imageAltered(found: found))) {
        try fixture.store.copyBoard(at: draft.boardURL, to: destination)
    }
    #expect(!FileManager.default.fileExists(atPath: destination.filePath))
    #expect(try listing(fixture.folder.url.filePath).filter { $0.hasSuffix(".copying") } == [])
}

@Test("Save As refuses a taken name, also one taken just before its rename, and a place inside the original, another board or the draft store, leaving what is there and nothing beside it")
func copyRefusesTakenNamesAndPlaces() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    try Data("a file".utf8).write(to: URL(filePath: fixture.folder.path("file.tack")))
    try FileManager.default.createDirectory(atPath: fixture.folder.path("folder.tack/inside"), withIntermediateDirectories: true)
    try #require(symlink("nowhere", fixture.folder.path("dangling.tack")) == 0)
    for (target, error) in [
        (fixture.folder.path("file.tack"), DraftStoreError.tack(.boardExists(path: fixture.folder.path("file.tack")))),
        (fixture.folder.path("folder.tack"), .tack(.boardExists(path: fixture.folder.path("folder.tack")))),
        (fixture.folder.path("dangling.tack"), .tack(.boardExists(path: fixture.folder.path("dangling.tack")))),
        ("\(draft.boardURL.filePath)/Inside.tack", .destinationInside(destination: "\(draft.boardURL.filePath)/Inside.tack", container: draft.boardURL.filePath)),
        ("\(fixture.root)/Inside.tack", .destinationInside(destination: "\(fixture.root)/Inside.tack", container: fixture.root)),
    ] {
        #expect(throws: error) { try fixture.store.copyBoard(at: draft.boardURL, to: URL(filePath: target)) }
    }
    #expect(try fileBytes(fixture.folder.path("file.tack")) == Data("a file".utf8))
    #expect(try listing(fixture.folder.path("folder.tack")) == ["inside"])
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.folder.path("dangling.tack")) == "nowhere")

    let late = fixture.folder.path("Late.tack")
    var lateFolder: [UInt64] = []
    let captured = try CopySource(draft.boardURL)
    try BoardDestination.with(URL(filePath: late)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        #expect(mkdir(late, 0o755) == 0)
        var info = stat()
        #expect(lstat(late, &info) == 0)
        lateFolder = [UInt64(info.st_dev), UInt64(info.st_ino)]
        #expect(throws: DraftStoreError.tack(.boardExists(path: late))) { try staged.publish(outside: fixture.store) }
    }
    #expect(try identity(late) == lateFolder)
    #expect(try listing(late) == [])
    #expect(try listing(fixture.folder.url.filePath).filter { $0.hasSuffix(".copying") } == [])
    #expect(try listing(draft.boardURL.filePath).contains("board.json"))
}

@Test("A Save As stopped before its rename leaves no board at the destination, only its hidden folder; stopped after, the copy is in place and the empty hidden folder stays")
func copyStoppedOnEachSideOfTheRename() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let board = try BoardFolder.open(at: draft.boardURL).read()
    let before = fixture.folder.path("Before.tack")
    let after = fixture.folder.path("After.tack")
    var beforeStaging = ""
    var afterStaging = ""
    try BoardDestination.with(URL(filePath: before)) { (target) throws(DraftStoreError) in
        beforeStaging = try StagedCopy(of: try CopySource(draft.boardURL), in: target).stagingName
    }
    try BoardDestination.with(URL(filePath: after)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: try CopySource(draft.boardURL), in: target)
        try staged.publish(outside: fixture.store)
        afterStaging = staged.stagingName
    }
    #expect(!FileManager.default.fileExists(atPath: before))
    #expect(try listing(fixture.folder.path(beforeStaging)) == ["Before.tack"])
    #expect(try BoardFolder.open(at: URL(filePath: after)).read() == board)
    #expect(try listing(fixture.folder.path(afterStaging)) == [])
    #expect(try BoardFolder.open(at: draft.boardURL).read() == board)
}

/// A mounted volume other than the one the tests' temporary folders are on, named by
/// TACK_SECOND_VOLUME, as a disk image attached for the run gives; the test that needs one is off
/// without it.
private let secondVolume = ProcessInfo.processInfo.environment["TACK_SECOND_VOLUME"]

@Test("Save As copies a board to another volume, building it there; Save refuses that volume by name", .enabled(if: secondVolume != nil))
func copyToAnotherVolume() throws {
    let volume = try #require(secondVolume)
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let board = try BoardFolder.open(at: draft.boardURL).read()
    let target = "\(volume)/tack-tests-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: target) }
    try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: false)
    let destination = "\(target)/Copy.tack"

    let copied = try fixture.store.copyBoard(at: draft.boardURL, to: URL(filePath: destination))
    #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(3), flushFailed: nil, stagingLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == board)
    #expect(try listing("\(destination)/images") == listing("\(draft.boardURL.filePath)/images"))
    #expect(try listing(target) == ["Copy.tack"])
    #expect(try listed(destination, in: fixture) == listed(draft.boardURL.filePath, in: fixture))

    let saved = "\(target)/Saved.tack"
    #expect(throws: DraftStoreError.otherVolume(board: draft.boardURL.filePath, destination: saved)) {
        try draft.move(to: URL(filePath: saved))
    }
    #expect(try BoardFolder.open(at: draft.boardURL).read() == board)
}

@Test("Save As copies the board to the destination with its revision, rounds, ids, labels, marks and each image once, without thumbnails; tack list and tack export read the copy as the original; the original stays as it was")
func copyKeepsTheBoard() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let source = draft.boardURL.filePath
    let board = try BoardFolder.open(at: draft.boardURL).read()
    #expect(board.revision == Revision(3))
    let sourceFiles = try listing("\(source)/images")
    #expect(sourceFiles.count == 3)
    let boardBytes = try fileBytes("\(source)/board.json")
    let destination = fixture.folder.path("Copy.tack")

    let copied = try fixture.store.copyBoard(at: draft.boardURL, to: URL(filePath: destination))

    #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(3), flushFailed: nil, stagingLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == board)
    #expect(try listing(destination) == ["board.json", "images"])
    #expect(try listing("\(destination)/images") == sourceFiles)
    for name in sourceFiles {
        #expect(try fileBytes("\(destination)/images/\(name)") == fileBytes("\(source)/images/\(name)"))
        #expect(try identity("\(destination)/images/\(name)") != identity("\(source)/images/\(name)"))
    }
    #expect(try listed(destination, in: fixture) == listed(source, in: fixture))
    #expect(try exported(destination, as: "copy.png", in: fixture) == exported(source, as: "source.png", in: fixture))
    #expect(try fileBytes("\(source)/board.json") == boardBytes)
    let sourceImage = try fileBytes("\(source)/images/\(sourceFiles[0])")
    try Data("changed".utf8).write(to: URL(filePath: "\(destination)/images/\(sourceFiles[0])"))
    #expect(try fileBytes("\(source)/images/\(sourceFiles[0])") == sourceImage)
    #expect(try listing(fixture.folder.url.filePath).filter { $0.hasSuffix(".copying") } == [])
}

@Test("A Save As refused at its rename removes only the copy it made from its hidden folder, leaving an entry put there and naming it")
func refusedCopyRemovesOnlyWhatItMade() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let destination = fixture.folder.path("Copy.tack")
    let captured = try CopySource(draft.boardURL)
    var stagingPath = ""
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        stagingPath = staged.stagingPath
        #expect(FileManager.default.createFile(atPath: "\(stagingPath)/sentinel", contents: Data("keep".utf8)))
        #expect(mkdir(destination, 0o755) == 0)
        #expect(throws: DraftStoreError.leftBehind(.tack(.boardExists(path: destination)), folder: stagingPath, .unknownEntries(["sentinel"]))) {
            try staged.publish(outside: fixture.store)
        }
    }
    #expect(try listing(stagingPath) == ["sentinel"])
    #expect(try fileBytes("\(stagingPath)/sentinel") == Data("keep".utf8))
    #expect(try listing(destination) == [])
}

@Test("Save As copies only the board at the path given: a link in its place, or a board.json that is a link to another board's, is refused by name and nothing is copied")
func copyTakesOnlyTheBoardGiven() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let other = fixture.folder.path("Other.tack")
    try FileManager.default.copyItem(atPath: draft.boardURL.filePath, toPath: other)
    let panel = try BoardFolder.open(at: draft.boardURL).read().rounds[0].panels[0].id
    try writeRectBatch("other.json", revision: 3, id: "m-00000000-0000-4000-8000-000000000009", on: panel, in: fixture.folder)
    #expect(try tack("mark", other, "other.json", in: fixture.folder).status == 0)
    let destination = URL(filePath: fixture.folder.path("Copy.tack"))

    let linked = fixture.folder.path("Linked.tack")
    try #require(symlink(other, linked) == 0)
    #expect(throws: DraftStoreError.copyRefused(path: linked, .sourceNotAFolder)) {
        try fixture.store.copyBoard(at: URL(filePath: linked), to: destination)
    }

    let manifested = fixture.folder.path("Manifested.tack")
    try FileManager.default.copyItem(atPath: draft.boardURL.filePath, toPath: manifested)
    try FileManager.default.removeItem(atPath: "\(manifested)/board.json")
    try #require(symlink("\(other)/board.json", "\(manifested)/board.json") == 0)
    #expect(throws: DraftStoreError.copyRefused(path: "\(manifested)/board.json", .boardFileNotAFile)) {
        try fixture.store.copyBoard(at: URL(filePath: manifested), to: destination)
    }
    #expect(!FileManager.default.fileExists(atPath: destination.filePath))
    #expect(try listing(fixture.folder.url.filePath).filter { $0.hasSuffix(".copying") } == [])
}

@Test("A draft's Save As copies the board its record names, opened without following a link, refuses a board put in its place, and leaves the draft as it was")
func draftCopyTakesItsOwnBoard() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let board = try BoardFolder.open(at: draft.boardURL).read()
    let record = try draft.readRecord()
    let aside = fixture.folder.path("Aside.tack")
    try #require(rename(draft.boardURL.filePath, aside) == 0)
    try FileManager.default.copyItem(atPath: aside, toPath: draft.boardURL.filePath)
    let destination = fixture.folder.path("Copy.tack")
    #expect(throws: DraftStoreError.notADraft(folder: draft.folder.filePath, .boardReplaced)) {
        try draft.copyBoard(to: URL(filePath: destination))
    }
    #expect(!FileManager.default.fileExists(atPath: destination))

    try FileManager.default.removeItem(atPath: draft.boardURL.filePath)
    try #require(rename(aside, draft.boardURL.filePath) == 0)
    let copied = try draft.copyBoard(to: URL(filePath: destination))
    #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(3), flushFailed: nil, stagingLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == board)
    #expect(try draft.readRecord() == record)
    #expect(try BoardFolder.open(at: draft.boardURL).read() == board)
}

@Test("A Save As whose staged copy changed after it was checked is refused before its rename, when a folder took the copy's place or a staged image went, and nothing reaches the destination")
func changedCopyIsNotPublished() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let captured = try CopySource(draft.boardURL)
    let destination = fixture.folder.path("Copy.tack")
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        #expect(rename(staged.boardPath, "\(staged.stagingPath)/aside") == 0)
        #expect(mkdir(staged.boardPath, 0o755) == 0)
        #expect(throws: DraftStoreError.leftBehind(
            .copyRefused(path: staged.boardPath, .copyDiffers), folder: staged.stagingPath, .unknownEntries(["Copy.tack", "aside"]))
        ) { try staged.publish(outside: fixture.store) }
    }
    #expect(!FileManager.default.fileExists(atPath: destination))

    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        let image = staged.imageFiles.keys.sorted()[0]
        #expect(unlink("\(staged.boardPath)/images/\(image)") == 0)
        #expect(throws: DraftStoreError.copyRefused(path: staged.boardPath, .copyDiffers)) { try staged.publish(outside: fixture.store) }
        #expect(!FileManager.default.fileExists(atPath: staged.stagingPath))
    }
    #expect(!FileManager.default.fileExists(atPath: destination))
}

@Test("A Save As whose destination folder moved into a board while the copy was built is refused at its rename, leaving nothing there; one whose folder moved elsewhere gives the path the board landed at")
func copyChecksItsPlaceAtTheRename() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let captured = try CopySource(draft.boardURL)
    let folder = fixture.folder.path("P")
    let other = fixture.folder.path("Other.tack")
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: false)
    let destination = "\(folder)/Copy.tack"
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        #expect(rename(folder, "\(other)/P") == 0)
        #expect(mkdir(folder, 0o755) == 0)
        #expect(throws: DraftStoreError.destinationInside(destination: destination, container: other)) {
            try staged.publish(outside: fixture.store)
        }
    }
    #expect(try listing("\(other)/P") == [])
    #expect(try listing(folder) == [])

    let moved = fixture.folder.path("Q")
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        #expect(rename(folder, moved) == 0)
        #expect(mkdir(folder, 0o755) == 0)
        #expect(try staged.publish(outside: fixture.store).board == URL(filePath: "\(moved)/Copy.tack"))
    }
    #expect(try BoardFolder.open(at: URL(filePath: "\(moved)/Copy.tack")).read() == captured.board)
    #expect(try listing(folder) == [])
}

@Test("Save As copies to a destination whose name is as long as the volume allows a name to be")
func copyTakesALongName() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let destination = fixture.folder.path(String(repeating: "a", count: 210) + ".tack")
    let copied = try fixture.store.copyBoard(at: draft.boardURL, to: URL(filePath: destination))
    #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(3), flushFailed: nil, stagingLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == BoardFolder.open(at: draft.boardURL).read())
}

@Test("Save As copies a board whose images folder may be searched but not listed, and names the cause when the images folder cannot be searched either")
func copyNeedsOnlyToSearchTheImagesFolder() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let images = draft.boardURL.appending(path: "images").filePath
    defer { chmod(images, 0o755) }
    try #require(chmod(images, 0o111) == 0)
    let destination = fixture.folder.path("Copy.tack")
    _ = try fixture.store.copyBoard(at: draft.boardURL, to: URL(filePath: destination))
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == BoardFolder.open(at: draft.boardURL).read())

    try #require(chmod(images, 0o000) == 0)
    #expect(throws: DraftStoreError.tack(.io(operation: "open", path: images, errno: EACCES))) {
        try fixture.store.copyBoard(at: draft.boardURL, to: URL(filePath: fixture.folder.path("Second.tack")))
    }
}

@Test("A Save As's inventory of its staged copy finds an entry put in the copy's board folder or images folder, and lists both folders whole each time it scans them")
func copyInventoryRepeatsNestedScans() throws {
    let fixture = try DraftFixture()
    let draft = try sourceBoard(fixture)
    let source = draft.boardURL.filePath
    let sourceBoard = try fileBytes("\(source)/board.json")
    let sourceImages = try listing("\(source)/images")
    try #require(!sourceImages.isEmpty)
    let destination = fixture.folder.path("Copy.tack")
    let captured = try CopySource(draft.boardURL)

    for planted in ["Copy.tack/sentinel", "Copy.tack/images/sentinel"] {
        var stagingPath = ""
        try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
            let staged = try StagedCopy(of: captured, in: target)
            stagingPath = staged.stagingPath
            #expect(FileManager.default.createFile(atPath: "\(stagingPath)/\(planted)", contents: Data("keep".utf8)), "\(planted)")
            #expect(throws: DraftStoreError.leftBehind(
                .copyRefused(path: staged.boardPath, .copyDiffers), folder: stagingPath, .unknownEntries([planted]))
            ) { try staged.publish(outside: fixture.store) }
        }
        #expect(try fileBytes("\(stagingPath)/\(planted)") == Data("keep".utf8), "\(planted)")
        #expect(try fileBytes("\(source)/board.json") == sourceBoard, "\(planted)")
        #expect(try listing("\(source)/images") == sourceImages, "\(planted)")
        #expect(!FileManager.default.fileExists(atPath: destination), "\(planted)")
    }

    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: captured, in: target)
        let scans = try tack { () throws(TackError) in
            [try entries(of: staged.board, path: staged.boardPath), try entries(of: staged.board, path: staged.boardPath),
             try entries(of: staged.images, path: "\(staged.boardPath)/images"), try entries(of: staged.images, path: "\(staged.boardPath)/images")]
        }
        #expect(scans[0].sorted() == ["board.json", "images"] && scans[1].sorted() == ["board.json", "images"])
        #expect(scans[2].sorted() == sourceImages && scans[3].sorted() == sourceImages)
        try staged.publish(outside: fixture.store)
        _ = staged.removeStaging()
    }
}
