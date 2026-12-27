import Darwin
import Foundation
import os
@testable import TackCore
import Testing

/// A draft store in a temporary folder, beside the images the tests drop on it.
struct DraftFixture {
    let folder: TemporaryFolder
    let store: DraftStore

    init() throws {
        folder = try TemporaryFolder()
        store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
    }

    var root: String { folder.path("Drafts") }

    /// Writes an image named `name` and gives the request that imports it with no label.
    func image(_ name: String, width: Int = 8, height: Int = 6, shade: Int) throws -> ImportRequest {
        try writeImage(folder.path(name), width: width, height: height, shade: shade)
        return ImportRequest(source: folder.url.appending(path: name), label: nil)
    }
}

@Test("A drop with no images, or with one image refused, makes no draft: the store is left as it was")
func refusedFirstDropMakesNoDraft() throws {
    let fixture = try DraftFixture()
    #expect(throws: DraftStoreError.tack(.nothingToAdd)) { try fixture.store.createDraft([]) }
    #expect(!FileManager.default.fileExists(atPath: fixture.root))

    let good = try fixture.image("good.png", shade: 1)
    try Data("not an image".utf8).write(to: fixture.folder.url.appending(path: "notes.png"))
    let bad = ImportRequest(source: fixture.folder.url.appending(path: "notes.png"), label: nil)
    #expect(throws: DraftStoreError.tack(.notAnImage(path: fixture.folder.path("notes.png")))) {
        try fixture.store.createDraft([good, bad])
    }
    #expect(try listing(fixture.root) == [])
}

@Test("A later drop adds one round in one row at the next revision; a refused drop leaves board.json and the stored images as they were")
func laterDropAddsOneRound() throws {
    let fixture = try DraftFixture()
    let first = try fixture.image("first.png", shade: 1)
    let (draft, _) = try fixture.store.createDraft([first])

    let second = try fixture.image("second.png", width: 4, height: 4, shade: 2)
    let third = try fixture.image("third.png", width: 3, height: 7, shade: 3)
    let added = try draft.appendRound([second, third], as: .generate())
    let board = try BoardFolder.open(at: draft.boardURL).read()
    #expect(board == added.board)
    #expect(board.revision == Revision(2))
    #expect(board.rounds.count == 2)
    #expect(board.rounds.last == added.round)
    #expect(added.round.columns == ColumnCount(2))
    #expect(added.round.panels.map(\.size) == [PixelSize(width: 4, height: 4), PixelSize(width: 3, height: 7)])

    let boardFile = draft.boardURL.appending(path: "board.json").filePath
    let boardBefore = try fileBytes(boardFile)
    let imagesBefore = try listing(draft.boardURL.appending(path: "images").filePath)
    let fourth = try fixture.image("fourth.png", shade: 4)
    let missing = ImportRequest(source: fixture.folder.url.appending(path: "gone.png"), label: nil)
    #expect(throws: DraftStoreError.tack(.imageNotFound(path: fixture.folder.path("gone.png")))) {
        try draft.appendRound([fourth, missing], as: .generate())
    }
    #expect(try fileBytes(boardFile) == boardBefore)
    #expect(try listing(draft.boardURL.appending(path: "images").filePath) == imagesBefore)
}

/// Writes `name`, a mark batch that makes one rect mark, `id`, on `panel`, against `revision`.
func writeRectBatch(_ name: String, revision: Int, id: String, on panel: PanelID, in folder: TemporaryFolder) throws {
    let op: [String: Any] = ["op": "create", "id": id, "type": "rect", "on": panel.rawValue, "from": [1, 1], "to": [3, 2]]
    let batch = try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": [op]])
    try batch.write(to: folder.url.appending(path: name))
}

/// Starts a process that takes the lease of the draft folder `draftFolder` with lockf, as another
/// copy of Tack would, and holds it until it is killed or a minute passes; returns once it holds it.
private func holdLeaseElsewhere(_ draftFolder: String, in folder: TemporaryFolder) throws -> RunningCommand {
    let holder = try RunningCommand(
        "/bin/sh", ["-c", #"exec 9< "$1" && /usr/bin/lockf -s -t 0 9 && echo held && exec /bin/sleep 60"#, "sh", draftFolder],
        in: folder)
    let deadline = ContinuousClock.now + .seconds(10)
    while try String(contentsOfFile: holder.stdoutPath, encoding: .utf8) != "held\n" {
        try #require(ContinuousClock.now < deadline, "the other process did not take the lease")
        usleep(10_000)
    }
    return holder
}

@Test("A draft's lease keeps another process out while this one holds it and is free once it lets go; held by another process, it refuses this one until that process dies; tack add and tack mark write to the board whoever holds it")
func leaseKeepsOutAnotherProcess() throws {
    let fixture = try DraftFixture()
    // The only reference to the draft, so that setting it to nil lets go of the lease.
    var held: Draft? = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let id = try #require(held).id
    let draftFolder = try #require(held).folder.filePath
    let boardURL = try #require(held).boardURL
    let board = boardURL.filePath
    let panel = try #require(try BoardFolder.open(at: boardURL).read().rounds.first?.panels.first)
    let tryLease = ["-s", "-k", "-n", "-t", "0", draftFolder, "/usr/bin/true"]

    // lockf exits with EX_TEMPFAIL, 75, when another process holds the lock.
    #expect(try RunningCommand("/usr/bin/lockf", tryLease, in: fixture.folder).finish().status == 75)
    try writeImage(fixture.folder.path("b.png"), width: 4, height: 4, shade: 2)
    #expect(try tack("add", board, "b.png", in: fixture.folder).status == 0)
    try writeRectBatch("mark.json", revision: 2, id: "m-00000000-0000-4000-8000-000000000001", on: panel.id, in: fixture.folder)
    #expect(try tack("mark", board, "mark.json", in: fixture.folder).status == 0)

    held = nil
    #expect(try RunningCommand("/usr/bin/lockf", tryLease, in: fixture.folder).finish().status == 0)

    let holder = try holdLeaseElsewhere(draftFolder, in: fixture.folder)
    #expect(throws: DraftStoreError.inUse(draft: draftFolder)) { try fixture.store.openDraft(id) }
    #expect(try tack("add", board, "b.png", in: fixture.folder).status == 0)
    #expect(kill(holder.pid, SIGKILL) == 0)
    #expect(try holder.finish().status == 128 + SIGKILL)

    let reopened = try fixture.store.openDraft(id)
    #expect(reopened.boardURL == boardURL)
    #expect(try BoardFolder.open(at: reopened.boardURL).read().revision == Revision(4))
    #expect(try RunningCommand("/usr/bin/lockf", tryLease, in: fixture.folder).finish().status == 75)
}

/// The device and inode of the entry at `path`, links not followed.
func identity(_ path: String) throws -> [UInt64] {
    var info = stat()
    try #require(lstat(path, &info) == 0, "lstat \(path)")
    return [UInt64(info.st_dev), UInt64(info.st_ino)]
}

/// A draft holding two rounds and a mark, at revision 3, made with tack add and tack mark as an agent
/// would add to it.
func markedDraft(_ fixture: DraftFixture) throws -> Draft {
    let (draft, added) = try fixture.store.createDraft([try fixture.image("a.png", shade: 1), try fixture.image("b.png", shade: 2)])
    try writeImage(fixture.folder.path("c.png"), width: 4, height: 4, shade: 3)
    #expect(try tack("add", draft.boardURL.filePath, "c.png=Labelled", in: fixture.folder).status == 0)
    try writeRectBatch("mark.json", revision: 2, id: "m-00000000-0000-4000-8000-000000000001", on: added.round.panels[1].id, in: fixture.folder)
    #expect(try tack("mark", draft.boardURL.filePath, "mark.json", in: fixture.folder).status == 0)
    return draft
}

@Test("Saving a draft moves its board, the same folder, to the destination on the same volume with every round and mark; a writer holding the folder open follows it; the draft's folder is gone from the store")
func saveMovesTheBoard() throws {
    let fixture = try DraftFixture()
    let draft = try markedDraft(fixture)
    let source = draft.boardURL.filePath
    let before = try BoardFolder.open(at: draft.boardURL).read()
    #expect(before.revision == Revision(3))
    #expect(before.marks.count == 1)
    let identityBefore = try identity(source)
    let writer = open(source, O_SEARCH | O_CLOEXEC)
    try #require(writer >= 0)
    defer { close(writer) }

    let destination = fixture.folder.url.appending(path: "Saved.tack")
    let saved = try draft.move(to: destination)

    #expect(saved == DraftSaved(board: destination, folderLeft: nil))
    #expect(try identity(destination.filePath) == identityBefore)
    #expect(try BoardFolder.open(at: destination).read() == before)
    #expect(!FileManager.default.fileExists(atPath: source))
    #expect(try listing(fixture.root) == [])
    // A writer that held the folder open writes into it at its new path.
    let probe = openat(writer, "written-after-the-move", O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
    #expect(probe >= 0)
    close(probe)
    #expect(FileManager.default.fileExists(atPath: fixture.folder.path("Saved.tack/written-after-the-move")))
    #expect(try tack("list", "Saved.tack", in: fixture.folder).output(ListOutput.self).revision == 3)
}

@Test("Saving to a name a file, a folder or a link that leads nowhere already has is refused, as is a name without .tack; the draft and what is there stay as they were")
func saveRefusesATakenName() throws {
    let fixture = try DraftFixture()
    let draft = try markedDraft(fixture)
    let before = try BoardFolder.open(at: draft.boardURL).read()
    try Data("a file".utf8).write(to: fixture.folder.url.appending(path: "file.tack"))
    try FileManager.default.createDirectory(atPath: fixture.folder.path("folder.tack/inside"), withIntermediateDirectories: true)
    try #require(symlink("nowhere", fixture.folder.path("dangling.tack")) == 0)

    for name in ["file.tack", "folder.tack", "dangling.tack"] {
        #expect(throws: DraftStoreError.tack(.boardExists(path: fixture.folder.path(name)))) {
            try draft.move(to: fixture.folder.url.appending(path: name))
        }
    }
    #expect(throws: DraftStoreError.tack(.boardNameWithoutExtension(path: fixture.folder.path("Saved")))) {
        try draft.move(to: fixture.folder.url.appending(path: "Saved"))
    }

    #expect(try fileBytes(fixture.folder.path("file.tack")) == Data("a file".utf8))
    #expect(try listing(fixture.folder.path("folder.tack")) == ["inside"])
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.folder.path("dangling.tack")) == "nowhere")
    #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Saved")))
    #expect(try BoardFolder.open(at: draft.boardURL).read() == before)
    #expect(try draft.readRecord().state == .holding(board: identity(draft.boardURL.filePath)[1], drop: .init(round: before.rounds[0].id, base: Revision(0))))

    // A name taken after the check and before the rename is refused by the rename itself, also by an
    // empty folder, which a plain rename would replace.
    let late = fixture.folder.url.appending(path: "late.tack")
    try BoardDestination.with(late) { (destination) throws(DraftStoreError) in
        try destination.checkFree()
        let inode = try draft.recordMove(to: destination)
        #expect(mkdir(late.filePath, 0o755) == 0)
        #expect(throws: DraftStoreError.tack(.boardExists(path: late.filePath))) { try draft.publishMove(to: destination, inode: inode) }
    }
    #expect(try listing(late.filePath) == [])
    #expect(try BoardFolder.open(at: draft.boardURL).read() == before)
    #expect(try draft.readRecord().state == .holding(board: identity(draft.boardURL.filePath)[1], drop: .init(round: before.rounds[0].id, base: Revision(0))))
}

@Test("Saving into another board, into a folder inside one, through a link to one, into the draft store or into the draft's own folder is refused, naming the folder it would land in; nothing moves")
func saveRefusesADestinationInsideABoardOrTheStore() throws {
    let fixture = try DraftFixture()
    let draft = try markedDraft(fixture)
    let before = try BoardFolder.open(at: draft.boardURL).read()
    #expect(try tack("new", "Other.tack", in: fixture.folder).status == 0)
    try #require(symlink("Other.tack", fixture.folder.path("link")) == 0)
    let other = fixture.folder.path("Other.tack")

    let refusals: [(destination: String, container: String)] = [
        (fixture.folder.path("Other.tack/Saved.tack"), other),
        (fixture.folder.path("Other.tack/images/Saved.tack"), other),
        (fixture.folder.path("link/Saved.tack"), other),
        ("\(fixture.root)/Saved.tack", fixture.root),
        ("\(draft.folder.filePath)/Saved.tack", fixture.root),
        ("\(draft.boardURL.filePath)/Saved.tack", draft.boardURL.filePath),
    ]
    for refusal in refusals {
        #expect(throws: DraftStoreError.destinationInside(destination: refusal.destination, container: refusal.container)) {
            try draft.move(to: URL(fileURLWithPath: refusal.destination))
        }
    }
    #expect(try listing(other) == ["board.json", "images"])
    #expect(try listing(fixture.root) == [draft.id.rawValue])
    #expect(try listing(draft.folder.filePath) == ["Untitled.tack", "draft.json"])
    #expect(try BoardFolder.open(at: draft.boardURL).read() == before)
}

@Test("A first drop that fails after its round committed, as when the board folder's flush fails, keeps its draft for recovery")
func failedFirstDropKeepsItsCommittedRound() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.reserveDraft()
    let board = try draft.createBoard()
    let added = try draft.addFirstRound([try fixture.image("a.png", shade: 1)], to: board)
    let flushFailed = DraftStoreError.tack(.io(operation: "flush", path: draft.boardURL.filePath, errno: EIO))
    #expect(draft.discard(after: flushFailed, createdBoard: board)
        == .leftBehind(flushFailed, folder: draft.folder.filePath, .roundCommitted(revision: Revision(1))))
    #expect(try BoardFolder.open(at: draft.boardURL).read() == added.board)
    #expect(try draft.readRecord().state == .holding(board: board.inode, drop: .init(round: added.round.id, base: Revision(0))))
}

@Test("A first drop refused after tack add committed a round to the new board keeps its draft and that round")
func refusedFirstDropKeepsARoundTackAdded() throws {
    let fixture = try DraftFixture()
    let other = try fixture.store.reserveDraft()
    let otherBoard = try other.createBoard()
    try writeImage(fixture.folder.path("cli.png"), width: 4, height: 4, shade: 2)
    #expect(try tack("add", other.boardURL.filePath, "cli.png=From tack", in: fixture.folder).status == 0)
    let refused = DraftStoreError.tack(.imageNotFound(path: fixture.folder.path("gone.png")))
    #expect(throws: refused) {
        try other.addFirstRound([ImportRequest(source: URL(fileURLWithPath: fixture.folder.path("gone.png")), label: nil)], to: otherBoard)
    }
    #expect(other.discard(after: refused, createdBoard: otherBoard)
        == .leftBehind(refused, folder: other.folder.filePath, .roundCommitted(revision: Revision(1))))
    #expect(try BoardFolder.open(at: other.boardURL).read().rounds.map { $0.panels.map(\.label) } == [["From tack"]])
}

@Test("A failed first drop removes only what it made, through the folder it holds: not a folder put at its path, not entries it did not make, named as an import's copy or not, and not a record already there")
func failedFirstDropRemovesOnlyWhatItMade() throws {
    let fixture = try DraftFixture()
    let failure = DraftStoreError.tack(.imageNotFound(path: fixture.folder.path("gone.png")))

    let moved = try fixture.store.reserveDraft()
    let path = moved.folder.filePath
    try #require(rename(path, fixture.folder.path("aside")) == 0)
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    try Data("keep".utf8).write(to: URL(fileURLWithPath: "\(path)/sentinel"))
    #expect(moved.discard(after: failure, createdBoard: nil) == .leftBehind(failure, folder: path, .folderReplaced))
    #expect(try listing(path) == ["sentinel"])
    #expect(try listing(fixture.folder.path("aside")) == ["draft.json"])

    let crowded = try fixture.store.reserveDraft()
    try Data("keep".utf8).write(to: crowded.folder.appending(path: "sentinel"))
    #expect(crowded.discard(after: failure, createdBoard: nil)
        == .leftBehind(failure, folder: crowded.folder.filePath, .unknownEntries(["sentinel"])))
    #expect(try listing(crowded.folder.filePath) == ["draft.json", "sentinel"])

    let occupied = try fixture.store.reserveDraft()
    try Data("not a board".utf8).write(to: occupied.boardURL)
    #expect(throws: DraftStoreError.tack(.boardExists(path: occupied.boardURL.filePath))) { try occupied.createBoard() }
    #expect(occupied.discard(after: failure, createdBoard: nil)
        == .leftBehind(failure, folder: occupied.folder.filePath, .unknownEntries(["Untitled.tack"])))
    #expect(try fileBytes(occupied.boardURL.filePath) == Data("not a board".utf8))

    let recorded = try fixture.store.reserveDraft()
    let recordBefore = try fileBytes(recorded.folder.appending(path: "draft.json").filePath)
    #expect(throws: DraftStoreError.tack(.io(operation: "write", path: recorded.folder.appending(path: "draft.json").filePath, errno: EEXIST))) {
        var placed = false
        try recorded.writeFirstRecord(DraftRecord(id: recorded.id, created: Date(), state: .reserved), placed: &placed)
    }
    #expect(try fileBytes(recorded.folder.appending(path: "draft.json").filePath) == recordBefore)

    let packed = try fixture.store.reserveDraft()
    let packedBoard = try packed.createBoard()
    try Data("keep".utf8).write(to: packed.boardURL.appending(path: "sentinel"))
    try Data("keep".utf8).write(to: packed.boardURL.appending(path: "images/notes.txt"))
    try Data("keep".utf8).write(to: packed.boardURL.appending(path: "images/.import-notes.tmp"))
    #expect(packed.discard(after: failure, createdBoard: packedBoard) == .leftBehind(
        failure, folder: packed.folder.filePath,
        .unknownEntries(["Untitled.tack/images/.import-notes.tmp", "Untitled.tack/images/notes.txt", "Untitled.tack/sentinel"])))
    #expect(try listing(packed.boardURL.filePath) == ["board.json", "images", "sentinel"])
    #expect(try listing(packed.boardURL.appending(path: "images").filePath) == [".import-notes.tmp", "notes.txt"])

    let clean = try fixture.store.reserveDraft()
    let board = try clean.createBoard()
    #expect(clean.discard(after: failure, createdBoard: board) == failure)
    #expect(!FileManager.default.fileExists(atPath: clean.folder.filePath))
}

@Test("A new draft folder whose lease another process takes first is left to that process and named, empty or not")
func newFolderTakenElsewhereIsNamed() throws {
    let fixture = try DraftFixture()
    let empty = try fixture.store.makeDraftFolder()
    let emptyPath = fixture.store.folder(of: empty).filePath
    let holder = try holdLeaseElsewhere(emptyPath, in: fixture.folder)
    #expect(throws: DraftStoreError.leftBehind(.inUse(draft: emptyPath), folder: emptyPath, .heldElsewhere)) {
        try fixture.store.holdNewFolder(empty)
    }
    #expect(try listing(emptyPath) == [])
    #expect(kill(holder.pid, SIGKILL) == 0)
    _ = try holder.finish()

    let crowded = try fixture.store.makeDraftFolder()
    let crowdedPath = fixture.store.folder(of: crowded).filePath
    try Data("keep".utf8).write(to: URL(fileURLWithPath: "\(crowdedPath)/sentinel"))
    let other = try holdLeaseElsewhere(crowdedPath, in: fixture.folder)
    defer {
        kill(other.pid, SIGKILL)
        _ = try? other.finish()
    }
    #expect(throws: DraftStoreError.leftBehind(.inUse(draft: crowdedPath), folder: crowdedPath, .heldElsewhere)) {
        try fixture.store.holdNewFolder(crowded)
    }

    let replaced = try fixture.store.makeDraftFolder()
    let replacedPath = fixture.store.folder(of: replaced).filePath
    try #require(rmdir(replacedPath) == 0)
    try #require(symlink(fixture.folder.url.filePath, replacedPath) == 0)
    #expect(throws: DraftStoreError.leftBehind(
        .notADraft(folder: replacedPath, .notAFolder), folder: replacedPath,
        .removalFailed(.io(operation: "remove", path: replacedPath, errno: ENOTDIR)))
    ) { try fixture.store.holdNewFolder(replaced) }
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: replacedPath) == fixture.folder.url.filePath)
    #expect(try listing(crowdedPath) == ["sentinel"])
}

/// Makes the folder the draft `id` would have in `fixture`'s store, holding a board with one round
/// and `record` as draft.json, or no draft.json when `record` is nil.
private func draftFolder(_ id: String, record: String?, in fixture: DraftFixture) throws -> String {
    let path = "\(fixture.root)/\(id)"
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    try writeImage(fixture.folder.path("\(id).png"), width: 4, height: 4, shade: 5)
    #expect(try tack("new", "\(path)/Untitled.tack", in: fixture.folder).status == 0)
    #expect(try tack("add", "\(path)/Untitled.tack", "\(id).png", in: fixture.folder).status == 0)
    if let record { try Data(record.utf8).write(to: URL(fileURLWithPath: "\(path)/draft.json")) }
    return path
}

@Test("Opening a draft is refused unless its folder is a folder, not a link, holding a record that names it; the board inside is left as it was")
func openingADraftNeedsItsRecord() throws {
    let fixture = try DraftFixture()
    let missing = "00000000-0000-4000-8000-000000000001"
    let malformed = "00000000-0000-4000-8000-000000000002"
    let foreign = "00000000-0000-4000-8000-000000000003"
    let linked = "00000000-0000-4000-8000-000000000004"
    let missingPath = try draftFolder(missing, record: nil, in: fixture)
    let malformedPath = try draftFolder(malformed, record: "{", in: fixture)
    let foreignPath = try draftFolder(
        foreign, record: #"{"created":"2026-12-20T00:00:00Z","format":1,"id":"\#(missing)","state":"draft"}"#, in: fixture)
    try #require(symlink(foreignPath, "\(fixture.root)/\(linked)") == 0)
    let before = try fileBytes("\(missingPath)/Untitled.tack/board.json")

    #expect(throws: DraftStoreError.notADraft(folder: missingPath, .recordMissing)) {
        try fixture.store.openDraft(DraftID(rawValue: missing)!)
    }
    #expect(throws: DraftStoreError.notADraft(folder: malformedPath, .recordInvalid("it is not a draft record"))) {
        try fixture.store.openDraft(DraftID(rawValue: malformed)!)
    }
    #expect(throws: DraftStoreError.notADraft(folder: foreignPath, .recordInvalid("it names draft \(missing)"))) {
        try fixture.store.openDraft(DraftID(rawValue: foreign)!)
    }
    #expect(throws: DraftStoreError.notADraft(folder: "\(fixture.root)/\(linked)", .notAFolder)) {
        try fixture.store.openDraft(DraftID(rawValue: linked)!)
    }
    #expect(try fileBytes("\(missingPath)/Untitled.tack/board.json") == before)

    let linkedRecord = "00000000-0000-4000-8000-000000000005"
    let linkedRecordPath = try draftFolder(linkedRecord, record: nil, in: fixture)
    let elsewhere = fixture.folder.path("record.json")
    try Data(#"{"created":"2026-12-20T00:00:00Z","format":1,"id":"\#(linkedRecord)","state":"draft"}"#.utf8)
        .write(to: URL(fileURLWithPath: elsewhere))
    try #require(symlink(elsewhere, "\(linkedRecordPath)/draft.json") == 0)
    #expect(throws: DraftStoreError.notADraft(folder: linkedRecordPath, .recordNotAFile)) {
        try fixture.store.openDraft(DraftID(rawValue: linkedRecord)!)
    }

    let piped = "00000000-0000-4000-8000-000000000006"
    let pipedPath = try draftFolder(piped, record: nil, in: fixture)
    try #require(mkfifo("\(pipedPath)/draft.json", 0o600) == 0)
    #expect(throws: DraftStoreError.notADraft(folder: pipedPath, .recordNotAFile)) {
        try fixture.store.openDraft(DraftID(rawValue: piped)!)
    }
}

@Test("A draft whose board was replaced by a link or a file, or whose folder was replaced at its path, refuses to add or save, and the board the link leads to is left as it was")
func replacedBoardIsRefused() throws {
    let fixture = try DraftFixture()
    try writeImage(fixture.folder.path("other.png"), width: 4, height: 4, shade: 6)
    #expect(try tack("new", "Other.tack", in: fixture.folder).status == 0)
    #expect(try tack("add", "Other.tack", "other.png", in: fixture.folder).status == 0)
    let otherBefore = try fileBytes(fixture.folder.path("Other.tack/board.json"))
    let more = try fixture.image("more.png", shade: 7)

    let linked = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    try FileManager.default.removeItem(at: linked.boardURL)
    try #require(symlink(fixture.folder.path("Other.tack"), linked.boardURL.filePath) == 0)
    #expect(throws: DraftStoreError.notADraft(folder: linked.folder.filePath, .boardNotAFolder)) { try linked.appendRound([more], as: .generate()) }
    #expect(throws: DraftStoreError.notADraft(folder: linked.folder.filePath, .boardNotAFolder)) {
        try linked.move(to: URL(fileURLWithPath: fixture.folder.path("Saved.tack")))
    }
    #expect(try fileBytes(fixture.folder.path("Other.tack/board.json")) == otherBefore)
    #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Saved.tack")))

    let filed = try fixture.store.createDraft([try fixture.image("b.png", shade: 2)]).draft
    try FileManager.default.removeItem(at: filed.boardURL)
    try Data("not a board".utf8).write(to: filed.boardURL)
    #expect(throws: DraftStoreError.notADraft(folder: filed.folder.filePath, .boardNotAFolder)) { try filed.appendRound([more], as: .generate()) }

    let missing = try fixture.store.createDraft([try fixture.image("c.png", shade: 3)]).draft
    try FileManager.default.removeItem(at: missing.boardURL)
    #expect(throws: DraftStoreError.notADraft(folder: missing.folder.filePath, .boardMissing)) { try missing.appendRound([more], as: .generate()) }

    let moved = try fixture.store.createDraft([try fixture.image("d.png", shade: 4)]).draft
    let path = moved.folder.filePath
    try #require(rename(path, fixture.folder.path("aside")) == 0)
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    #expect(try tack("new", "\(path)/Untitled.tack", in: fixture.folder).status == 0)
    let asideBefore = try fileBytes(fixture.folder.path("aside/Untitled.tack/board.json"))
    let placedBefore = try fileBytes("\(path)/Untitled.tack/board.json")
    #expect(throws: DraftStoreError.notADraft(folder: path, .folderReplaced)) { try moved.appendRound([more], as: .generate()) }
    #expect(throws: DraftStoreError.notADraft(folder: path, .folderReplaced)) {
        try moved.move(to: URL(fileURLWithPath: fixture.folder.path("Saved.tack")))
    }
    #expect(try fileBytes(fixture.folder.path("aside/Untitled.tack/board.json")) == asideBefore)
    #expect(try fileBytes("\(path)/Untitled.tack/board.json") == placedBefore)
    #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Saved.tack")))

    let swapped = try fixture.store.createDraft([try fixture.image("e.png", shade: 5)]).draft
    let saved = URL(fileURLWithPath: fixture.folder.path("Saved.tack"))
    try BoardDestination.with(saved) { (destination) throws(DraftStoreError) in
        let inode = try swapped.recordMove(to: destination)
        #expect(rename(swapped.boardURL.filePath, swapped.folder.appending(path: "first").filePath) == 0)
        #expect(mkdir(swapped.boardURL.filePath, 0o700) == 0)
        #expect(throws: DraftStoreError.notADraft(folder: swapped.folder.filePath, .boardReplaced)) {
            try swapped.moveBoard(to: destination, inode: inode)
        }
    }
    #expect(!FileManager.default.fileExists(atPath: saved.filePath))
}

@Test("Saving a draft to another volume is refused by name before anything changes, the draft's record included")
func saveRefusesAnotherVolume() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let before = try fileBytes(draft.boardURL.appending(path: "board.json").filePath)
    let record = try fileBytes(draft.folder.appending(path: "draft.json").filePath)
    // /System/Library is on the sealed system volume; the test's temporary folder is on the data volume.
    let elsewhere = URL(fileURLWithPath: "/System/Library/Saved.tack")
    #expect(throws: DraftStoreError.otherVolume(board: draft.boardURL.filePath, destination: elsewhere.filePath)) {
        try draft.move(to: elsewhere)
    }
    #expect(try fileBytes(draft.boardURL.appending(path: "board.json").filePath) == before)
    #expect(try fileBytes(draft.folder.appending(path: "draft.json").filePath) == record)
}

@Test("A failed first drop's cleanup decides under the board's writer lock: while another process holds it, nothing is removed, and once it is released a board still at revision 0 is removed")
func failedFirstDropWaitsForTheWriterLock() async throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.reserveDraft()
    let board = try draft.createBoard()
    let refused = DraftStoreError.tack(.imageNotFound(path: fixture.folder.path("gone.png")))
    let writer = try holdLeaseElsewhere(draft.boardURL.filePath, in: fixture.folder)
    let started = OSAllocatedUnfairLock(initialState: false)
    let finished = OSAllocatedUnfairLock(initialState: false)
    let cleanup = Task.detached {
        started.withLock { $0 = true }
        let result = draft.discard(after: refused, createdBoard: board)
        finished.withLock { $0 = true }
        return result
    }
    while !started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    try await Task.sleep(for: .milliseconds(300))
    #expect(!finished.withLock { $0 })
    #expect(try listing(draft.boardURL.filePath) == ["board.json", "images"])
    #expect(kill(writer.pid, SIGKILL) == 0)
    _ = try writer.finish()
    #expect(await cleanup.value == refused)
    #expect(!FileManager.default.fileExists(atPath: draft.folder.filePath))
}

@Test("A new draft's first record refused because a record appeared first leaves that record, also one that reads as this draft's; a new folder another process holds is left to it, named")
func newDraftLeavesWhatAnotherMade() throws {
    let fixture = try DraftFixture()
    let id = try fixture.store.makeDraftFolder()
    let draft = try fixture.store.holdNewFolder(id)
    let recordPath = draft.folder.appending(path: "draft.json").filePath
    let foreign = Data("written by another process\n".utf8)
    try foreign.write(to: URL(fileURLWithPath: recordPath))
    #expect(throws: DraftStoreError.leftBehind(
        .tack(.io(operation: "write", path: recordPath, errno: EEXIST)), folder: draft.folder.filePath,
        .unknownEntries(["draft.json"]))
    ) { try draft.writeFirstRecordOrDiscard() }
    #expect(try fileBytes(recordPath) == foreign)

    let other = try fixture.store.holdNewFolder(try fixture.store.makeDraftFolder())
    let otherRecordPath = other.folder.appending(path: "draft.json").filePath
    let valid = DraftRecord(id: other.id, created: Date(timeIntervalSince1970: 0), state: .reserved).encoded()
    try valid.write(to: URL(fileURLWithPath: otherRecordPath))
    #expect(throws: DraftStoreError.leftBehind(
        .tack(.io(operation: "write", path: otherRecordPath, errno: EEXIST)), folder: other.folder.filePath,
        .unknownEntries(["draft.json"]))
    ) { try other.writeFirstRecordOrDiscard() }
    #expect(try fileBytes(otherRecordPath) == valid)
}

@Test("Saving through a link to a folder records and gives the folder the board went to, also when the link is switched before the rename")
func saveNamesTheFolderItMovedTo() throws {
    let fixture = try DraftFixture()
    try FileManager.default.createDirectory(atPath: fixture.folder.path("A"), withIntermediateDirectories: false)
    try FileManager.default.createDirectory(atPath: fixture.folder.path("B"), withIntermediateDirectories: false)
    try #require(symlink(fixture.folder.path("A"), fixture.folder.path("L")) == 0)

    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let saved = try draft.move(to: URL(fileURLWithPath: fixture.folder.path("L/Saved.tack")))
    #expect(saved.board == URL(filePath: fixture.folder.path("A/Saved.tack")))

    let (switched, switchedAdded) = try fixture.store.createDraft([try fixture.image("b.png", shade: 2)])
    try BoardDestination.with(URL(fileURLWithPath: fixture.folder.path("L/Other.tack"))) { (destination) throws(DraftStoreError) in
        #expect(unlink(fixture.folder.path("L")) == 0)
        #expect(symlink(fixture.folder.path("B"), fixture.folder.path("L")) == 0)
        let inode = try switched.recordMove(to: destination)
        try switched.publishMove(to: destination, inode: inode)
    }
    #expect(try switched.readRecord().state == .moving(
        board: identity(fixture.folder.path("A/Other.tack"))[1], drop: .init(round: switchedAdded.round.id, base: Revision(0)),
        destination: fixture.folder.path("A/Other.tack")))
    #expect(try listing(fixture.folder.path("B")) == [])
}

@Test("A save whose draft folder holds an entry the draft did not make keeps the folder and its record, which still says where the board went")
func saveKeepsAFolderHoldingMore() throws {
    let fixture = try DraftFixture()
    let (draft, added) = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)])
    try Data("keep".utf8).write(to: draft.folder.appending(path: "sentinel"))
    let destination = fixture.folder.path("Saved.tack")
    let saved = try draft.move(to: URL(filePath: destination))
    #expect(saved == DraftSaved(board: URL(filePath: destination), folderLeft: .unknownEntries(["sentinel"])))
    #expect(try listing(draft.folder.filePath) == ["draft.json", "sentinel"])
    #expect(try draft.readRecord().state
        == .moving(board: identity(destination)[1], drop: .init(round: added.round.id, base: Revision(0)), destination: destination))
}

@Test("A draft whose record says a save is under way is not opened for changes until recovery settles it")
func openingRefusesAnUnfinishedSave() throws {
    let fixture = try DraftFixture()
    let destination = fixture.folder.path("Saved.tack")
    let (id, folder) = try startedSave(in: fixture, to: destination)
    #expect(throws: DraftStoreError.notADraft(folder: folder, .saveUnfinished(destination: destination))) {
        try fixture.store.openDraft(id)
    }
}

/// Makes a draft in `fixture`'s store and saves it to `destination` up to the rename, stopping before
/// its folder is removed, and releases its lease; gives its id and its board.
private func stoppedAfterRename(in fixture: DraftFixture, to destination: String) throws -> (DraftID, Board) {
    let made = try fixture.store.createDraft([try fixture.image("\(UUID().uuidString).png", shade: 3)])
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let inode = try made.draft.recordMove(to: target)
        try made.draft.publishMove(to: target, inode: inode)
    }
    return (made.draft.id, made.added.board)
}

/// Makes a draft in `fixture`'s store whose record says a save to `destination` is under way, with
/// its board still in its folder, and releases its lease; gives its id and folder.
private func startedSave(in fixture: DraftFixture, to destination: String) throws -> (DraftID, String) {
    let draft = try fixture.store.createDraft([try fixture.image("\(UUID().uuidString).png", shade: 1)]).draft
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        _ = try draft.recordMove(to: target)
    }
    return (draft.id, draft.folder.filePath)
}

@Test("Recovery lists each draft in the store with what it holds, leaves unrelated entries out and changes none of them")
func recoveryListsEachDraft() throws {
    let fixture = try DraftFixture()
    // The draft is let go once made, so its lease is free for recovery.
    let (kept, keptRound) = try { () throws -> (DraftID, RoundID) in
        let made = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)])
        return (made.draft.id, made.added.round.id)
    }()
    let empty = try fixture.store.reserveDraft().id
    let held = try fixture.store.createDraft([try fixture.image("b.png", shade: 2)]).draft.id
    let holder = try holdLeaseElsewhere(fixture.store.folder(of: held).filePath, in: fixture.folder)
    defer {
        kill(holder.pid, SIGKILL)
        _ = try? holder.finish()
    }
    let linked = "00000000-0000-4000-8000-000000000001"
    let unrecorded = "00000000-0000-4000-8000-000000000002"
    let late = "ffffffff-ffff-4fff-bfff-ffffffffffff"
    _ = try draftFolder(late, record: nil, in: fixture)
    _ = try draftFolder(unrecorded, record: nil, in: fixture)
    try #require(symlink(fixture.store.folder(of: kept).filePath, "\(fixture.root)/\(linked)") == 0)
    try FileManager.default.createDirectory(atPath: "\(fixture.root)/notes", withIntermediateDirectories: false)
    try Data("x".utf8).write(to: URL(filePath: "\(fixture.root)/.DS_Store"))
    let before = try listing(fixture.root)

    let found = try fixture.store.recoverableDrafts()
    let expected: [String: FoundState] = [
        kept.rawValue: .recoverable(revision: Revision(1), lastDrop: .committed(keptRound)),
        empty.rawValue: .nothingAdded,
        held.rawValue: .inUse,
        linked: .problem(.notAFolder),
        unrecorded: .problem(.recordMissing),
        late: .problem(.recordMissing),
    ]
    #expect(Dictionary(uniqueKeysWithValues: found.map { ($0.name, $0.state) }) == expected)
    #expect(found.map(\.name).filter { [linked, unrecorded, late].contains($0) } == [linked, unrecorded, late])
    #expect(try listing(fixture.root) == before)
    #expect(try fixture.store.recoverableDrafts() == found)
}

@Test("Recovery settles a save stopped on either side of its rename: before it, the draft is a draft again; after it, the board is reported saved where it went and the draft's folder goes")
func recoverySettlesAnInterruptedSave() throws {
    let fixture = try DraftFixture()
    let beforePath = fixture.folder.path("Before.tack")
    let (before, _) = try startedSave(in: fixture, to: beforePath)

    let afterPath = fixture.folder.path("After.tack")
    let (afterID, afterBoard) = try stoppedAfterRename(in: fixture, to: afterPath)

    let lostPath = fixture.folder.path("Lost.tack")
    let (lost, lostFolder) = try startedSave(in: fixture, to: lostPath)
    try #require(rename("\(lostFolder)/Untitled.tack", fixture.folder.path("Elsewhere.tack")) == 0)

    let beforeFirst = try BoardFolder.open(at: fixture.store.folder(of: before).appending(path: "Untitled.tack")).read().rounds[0].id
    #expect(try foundByName(fixture) == [
        before.rawValue: .recoverable(revision: Revision(1), lastDrop: .committed(beforeFirst)),
        afterID.rawValue: .saved(board: afterPath, folderLeft: nil),
        lost.rawValue: .problem(.saveUnresolved(destination: lostPath)),
    ])
    let beforeBoard = "\(fixture.store.folder(of: before).filePath)/Untitled.tack"
    let beforeRound = try BoardFolder.open(at: URL(filePath: beforeBoard)).read().rounds[0].id
    #expect(try fixture.store.openDraft(before).readRecord().state
        == .holding(board: identity(beforeBoard)[1], drop: .init(round: beforeRound, base: Revision(0))))
    #expect(!FileManager.default.fileExists(atPath: fixture.store.folder(of: afterID).filePath))
    #expect(try BoardFolder.open(at: URL(filePath: afterPath)).read() == afterBoard)
    #expect(try listing(lostFolder) == ["draft.json"])
    #expect(!FileManager.default.fileExists(atPath: beforePath))
}

@Test("A draft can go to the Trash only through the folder its lease holds, with its own record and no save under way")
func trashTakesOnlyTheHeldDraft() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    #expect(try draft.withFolderToTrash { $0 } == draft.folder)

    let moved = try fixture.store.createDraft([try fixture.image("b.png", shade: 2)]).draft
    let path = moved.folder.filePath
    try #require(rename(path, fixture.folder.path("aside")) == 0)
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    #expect(throws: DraftStoreError.notADraft(folder: path, .folderReplaced)) { try moved.withFolderToTrash { $0 } }

    let saving = try fixture.store.createDraft([try fixture.image("c.png", shade: 3)]).draft
    let destination = fixture.folder.path("Saved.tack")
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        _ = try saving.recordMove(to: target)
    }
    #expect(throws: DraftStoreError.notADraft(folder: saving.folder.filePath, .saveUnfinished(destination: destination))) {
        try saving.withFolderToTrash { $0 }
    }

    let foreign = try fixture.store.createDraft([try fixture.image("d.png", shade: 4)]).draft
    try Data("{".utf8).write(to: foreign.folder.appending(path: "draft.json"))
    #expect(throws: DraftStoreError.notADraft(folder: foreign.folder.filePath, .recordInvalid("it is not a draft record"))) {
        try foreign.withFolderToTrash { $0 }
    }
}

/// The permission bits of the entry at `path`, links not followed.
private func permissions(_ path: String) -> mode_t {
    var info = stat()
    #expect(lstat(path, &info) == 0, "lstat \(path)")
    return info.st_mode & 0o7777
}

@Test("A first drop makes a private draft folder holding its record and Untitled.tack, whose one round is the batch in the order given, in one row and unlabelled, an image given twice a panel each and stored once")
func firstDropMakesADraft() throws {
    let fixture = try DraftFixture()
    // A file named "a" makes "a=b.png" read as "a" labelled "b.png" by the command line's rule.
    _ = try fixture.image("a", shade: 9)
    let first = try fixture.image("a=b.png", shade: 1)
    let second = try fixture.image("b.png", width: 5, height: 9, shade: 2)

    let (draft, added) = try fixture.store.createDraft([first, second, first])

    let draftFolder = "\(fixture.root)/\(draft.id.rawValue)"
    #expect(draft.boardURL.filePath == "\(draftFolder)/Untitled.tack")
    #expect(try listing(fixture.root) == [draft.id.rawValue])
    #expect(try listing(draftFolder) == ["Untitled.tack", "draft.json"])
    #expect(permissions(fixture.root) == 0o700)
    #expect(permissions(draftFolder) == 0o700)

    // board.json parses strictly, so it holds the board and nothing about the draft.
    let board = try BoardFolder.open(at: draft.boardURL).read()
    #expect(board == added.board)
    #expect(board.revision == Revision(1))
    #expect(board.marks == [])
    let round = try #require(board.rounds.first)
    #expect(board.rounds == [round])
    #expect(added.round == round)
    #expect(added.thumbnailFailures.isEmpty)
    #expect(round.columns == ColumnCount(3))
    #expect(round.panels.map(\.label) == [nil, nil, nil])
    #expect(round.panels.map(\.size) == [
        PixelSize(width: 8, height: 6), PixelSize(width: 5, height: 9), PixelSize(width: 8, height: 6),
    ])
    #expect(Set(round.panels.map(\.id)).count == 3)
    #expect(round.panels[0].image == round.panels[2].image)
    let package = draft.boardURL.filePath
    #expect(try listing(package) == ["board.json", "images", "thumbnails"])
    #expect(try listing("\(package)/images").sorted() == [round.panels[0].image, round.panels[1].image]
        .map { "\($0.digest.rawValue).png" }.sorted())
    #expect(try fileBytes("\(package)/\(round.panels[0].image.path)") == fileBytes(fixture.folder.path("a=b.png")))
    #expect(try fileBytes("\(package)/\(round.panels[1].image.path)") == fileBytes(fixture.folder.path("b.png")))
}

@Test("A drop added again with its round id after its result was lost adds nothing and gives that round back, also once tack add has added a round and the drop's images are gone; a drop with a new round id adds the same images again")
func repeatedDropAddsItsRoundOnce() throws {
    let fixture = try DraftFixture()
    var held: Draft? = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let id = try #require(held).id
    let image = try fixture.image("b.png", shade: 2)
    let round = RoundID.generate()
    let first = try #require(held).appendRound([image], as: round)
    held = nil
    let boardPath = "\(fixture.store.folder(of: id).filePath)/Untitled.tack"
    try writeImage(fixture.folder.path("cli.png"), width: 4, height: 4, shade: 7)
    #expect(try tack("add", boardPath, "cli.png", in: fixture.folder).status == 0)
    try FileManager.default.removeItem(atPath: fixture.folder.path("b.png"))

    let draft = try fixture.store.openDraft(id)
    #expect(try draft.lastDrop() == .committed(round))
    let repeated = try draft.appendRound([image], as: round)
    let board = try BoardFolder.open(at: URL(filePath: boardPath)).read()
    #expect(board.revision == Revision(3))
    #expect(board.rounds.count == 3)
    #expect(board.rounds[1] == first.round)
    #expect(board.rounds[2].panels.count == 1)
    #expect(repeated.round == first.round)
    #expect(repeated.board == board)

    let again = try fixture.image("b.png", shade: 2)
    let second = try draft.appendRound([again], as: RoundID.generate())
    #expect(second.board.revision == Revision(4))
    #expect(second.round.panels.map(\.image) == first.round.panels.map(\.image))
    #expect(try draft.lastDrop() == .committed(second.round.id))
}

@Test("A drop stopped after its record named its round and before the round committed is reported not committed by recovery and on reopening, and is added once when added again with that round id; once tack add added a round meanwhile, it may have been removed, and is not added")
func dropStoppedBeforeItsRoundIsAddedOnce() throws {
    let fixture = try DraftFixture()
    var held: Draft? = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let id = try #require(held).id
    let round = RoundID.generate()
    close(try #require(held).beginDrop(round))
    held = nil
    let boardPath = "\(fixture.store.folder(of: id).filePath)/Untitled.tack"
    let boardFile = URL(filePath: "\(boardPath)/board.json")
    let atBase = try fileBytes(boardFile.filePath)
    try writeImage(fixture.folder.path("cli.png"), width: 4, height: 4, shade: 7)
    #expect(try tack("add", boardPath, "cli.png", in: fixture.folder).status == 0)

    #expect(try fixture.store.recoverableDrafts()
        == [FoundDraft(name: id.rawValue, state: .recoverable(revision: Revision(2), lastDrop: .mayHaveBeenRemoved(round)))])
    let draft = try fixture.store.openDraft(id)
    #expect(try draft.lastDrop() == .mayHaveBeenRemoved(round))
    let image = try fixture.image("b.png", shade: 2)
    let changed = try fileBytes(boardFile.filePath)
    #expect(throws: DraftStoreError.notAddedAgain(.mayHaveBeenRemoved(round))) { try draft.appendRound([image], as: round) }
    #expect(try fileBytes(boardFile.filePath) == changed)

    try atBase.write(to: boardFile)
    #expect(try draft.lastDrop() == .notCommitted(round))
    let added = try draft.appendRound([image], as: round)
    let board = try BoardFolder.open(at: URL(filePath: boardPath)).read()
    #expect(board.revision == Revision(2))
    #expect(board.rounds.count == 2)
    #expect(board.rounds[1] == added.round)
    #expect(added.round.id == round)
    #expect(try draft.lastDrop() == .committed(round))
}

@Test("A scan tells a drop whose round is not on the board by the revision it began on: at that one it never committed, above it its round may have been removed, and below it the board went back, also to revision 0; a board nothing was ever added to is one still; a round is found on any sheet, also with fewer pictures than were dropped")
func scanTellsWhatCameOfADrop() throws {
    let fixture = try DraftFixture()
    var held: Draft? = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let id = try #require(held).id
    let boardFile = try #require(held).boardURL.appending(path: "board.json")
    let stored = try StoredBoard(boardFile.filePath)
    let round = RoundID.generate()
    /// Writes the board at `revision`, with the round of the drop on a second sheet when `half`, as another program would,
    /// and gives what a scan finds then.
    func found(at revision: Int, half: Bool = false) throws -> FoundState? {
        var sheets = [stored.sheet]
        if half {
            var picture = try #require(((stored.sheet["rounds"] as? [[String: Any]])?[0]["panels"] as? [[String: Any]])?[0])
            picture["id"] = PanelID.generate().rawValue
            let rounds: [[String: Any]] = [["id": round.rawValue, "columns": 2, "panels": [picture]]]
            sheets.append(["id": SheetID.generate().rawValue, "name": "Two", "rounds": rounds, "marks": [Any]()])
        }
        try JSONSerialization.data(withJSONObject: ["format": 3, "revision": revision, "sheets": sheets]).write(to: boardFile)
        return try foundByName(fixture)[id.rawValue]
    }
    _ = try found(at: 7)
    close(try #require(held).beginDrop(round))
    held = nil

    #expect(try found(at: 7) == .recoverable(revision: Revision(7), lastDrop: .notCommitted(round)))
    #expect(try found(at: 8) == .recoverable(revision: Revision(8), lastDrop: .mayHaveBeenRemoved(round)))
    #expect(try found(at: 0) == .problem(.boardRolledBack(revision: Revision(0), base: Revision(7))))
    #expect(try found(at: 8, half: true) == .recoverable(revision: Revision(8), lastDrop: .committed(round)))

    var untouched: Draft? = try fixture.store.reserveDraft()
    let untouchedID = try #require(untouched).id
    let board = try #require(untouched).createBoard()
    try #require(untouched).writeRecord(DraftRecord(
        id: untouchedID, created: Date(), state: .holding(board: board.inode, drop: .init(round: round, base: Revision(0)))))
    untouched = nil
    #expect(try foundByName(fixture)[untouchedID.rawValue] == .nothingAdded)
}

/// Adds `images` to `draft` as the round `round` again, off this thread, while this process holds the writer lock of its
/// board, and runs `meanwhile` before it lets go of the lock: once `count` files are in the images folder, or after a
/// moment when that never changes. Gives what came of it.
private func addAgain(
    _ images: [ImportRequest], as round: RoundID, on draft: Draft, storing count: Int, meanwhile: () throws -> Void
) async throws -> Result<RoundAdded, any Error> {
    let lock = open(draft.boardURL.filePath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try #require(lock >= 0 && flock(lock, LOCK_EX) == 0)
    let again = Task.detached { Result { try draft.addAgain(images, as: round, to: .id(.initial)) } }
    let deadline = ContinuousClock.now + .milliseconds(600)
    while try listing(draft.boardURL.appending(path: "images").filePath).count < count, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try meanwhile()
    close(lock)
    return await again.value
}

@Test("A drop added again is refused when, once its images are stored, the board changed since the drop began, or the draft's record names another drop: the board stays as it was then, and none of its images is left")
func dropAddedAgainIsDecidedUnderTheLock() async throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let boardFile = draft.boardURL.appending(path: "board.json")
    let image = try fixture.image("b.png", shade: 2)
    var stored = try StoredBoard(boardFile.filePath)
    stored.revision = 7
    try stored.json().write(to: boardFile)
    let round = RoundID.generate()
    close(try draft.beginDrop(round))
    let images = try listing(draft.boardURL.appending(path: "images").filePath)

    stored.revision = 8
    let advanced = try stored.json()
    let late = try await addAgain([image], as: round, on: draft, storing: images.count + 1) { try advanced.write(to: boardFile) }
    #expect(throws: DraftStoreError.notAddedAgain(.mayHaveBeenRemoved(round))) { try late.get() }
    #expect(try fileBytes(boardFile.filePath) == advanced)
    #expect(try listing(draft.boardURL.appending(path: "images").filePath) == images)

    stored.revision = 7
    let before = try stored.json()
    try before.write(to: boardFile)
    let other = RoundID.generate()
    let record = try draft.readRecord()
    let replaced = try await addAgain([image], as: round, on: draft, storing: images.count + 1) {
        try draft.writeRecord(DraftRecord(
            id: draft.id, created: record.created,
            state: .holding(board: identity(draft.boardURL.filePath)[1], drop: .init(round: other, base: Revision(7)))))
    }
    #expect(throws: DraftStoreError.notAddedAgain(.notCommitted(other))) { try replaced.get() }
    #expect(try fileBytes(boardFile.filePath) == before)
    #expect(try listing(draft.boardURL.appending(path: "images").filePath) == images)
}

@Test("A drop added again whose round was on the board when the add began, and is removed before the add has the board's writer lock, is not taken as added and not added")
func dropRemovedWhileAddedAgainIsNotAdded() async throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let boardFile = draft.boardURL.appending(path: "board.json")
    let without = try StoredBoard(boardFile.filePath)
    let round = RoundID.generate()
    let image = try fixture.image("b.png", shade: 2)
    _ = try draft.appendRound([image], as: round)
    let images = try listing(draft.boardURL.appending(path: "images").filePath)

    var removed = without
    removed.revision = 9
    let left = try removed.json()
    let again = try await addAgain([image], as: round, on: draft, storing: images.count + 1) { try left.write(to: boardFile) }
    #expect(throws: DraftStoreError.notAddedAgain(.mayHaveBeenRemoved(round))) { try again.get() }
    #expect(try fileBytes(boardFile.filePath) == left)
    #expect(try listing(draft.boardURL.appending(path: "images").filePath) == images)
}

@Test("A drop is refused, naming why, by a board put in the place of the draft's and by a board.json older than the revision the last drop began on; both are left as they are")
func dropRefusesAReplacedOrOlderBoard() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let boardFile = draft.boardURL.appending(path: "board.json").filePath
    let older = try fileBytes(boardFile)
    try writeImage(fixture.folder.path("cli.png"), width: 4, height: 4, shade: 7)
    #expect(try tack("add", draft.boardURL.filePath, "cli.png", in: fixture.folder).status == 0)
    let round = RoundID.generate()
    _ = try draft.appendRound([try fixture.image("b.png", shade: 2)], as: round)
    try older.write(to: URL(filePath: boardFile))
    let rolledBack = DraftStoreError.notADraft(folder: draft.folder.filePath, .boardRolledBack(revision: Revision(1), base: Revision(2)))
    #expect(throws: rolledBack) { try draft.appendRound([try fixture.image("c.png", shade: 3)], as: round) }
    #expect(throws: rolledBack) { try draft.lastDrop() }
    #expect(try fileBytes(boardFile) == older)

    let swapped = try fixture.store.createDraft([try fixture.image("d.png", shade: 4)]).draft
    try #require(rename(swapped.boardURL.filePath, fixture.folder.path("Aside.tack")) == 0)
    #expect(try tack("new", swapped.boardURL.filePath, in: fixture.folder).status == 0)
    #expect(try tack("add", swapped.boardURL.filePath, "cli.png", in: fixture.folder).status == 0)
    let other = try fileBytes(swapped.boardURL.appending(path: "board.json").filePath)
    #expect(throws: DraftStoreError.notADraft(folder: swapped.folder.filePath, .boardReplaced)) {
        try swapped.appendRound([try fixture.image("e.png", shade: 5)], as: .generate())
    }
    #expect(try fileBytes(swapped.boardURL.appending(path: "board.json").filePath) == other)
}

/// Makes a draft holding `name` as its one round and lets it go, so its lease is free for recovery;
/// gives its id and its board's path.
private func releasedDraft(_ name: String, shade: Int, in fixture: DraftFixture) throws -> (DraftID, String) {
    let draft = try fixture.store.createDraft([try fixture.image(name, shade: shade)]).draft
    return (draft.id, draft.boardURL.filePath)
}

/// What recovery finds in `fixture`'s store, by entry name.
private func foundByName(_ fixture: DraftFixture) throws -> [String: FoundState] {
    Dictionary(uniqueKeysWithValues: try fixture.store.recoverableDrafts().map { ($0.name, $0.state) })
}

@Test("Recovery names a draft whose board is gone, or whose board was replaced by another folder, and changes neither")
func recoveryNamesAMissingOrReplacedBoard() throws {
    let fixture = try DraftFixture()
    let (missing, missingBoard) = try releasedDraft("a.png", shade: 1, in: fixture)
    try #require(rename(missingBoard, fixture.folder.path("Away.tack")) == 0)
    let (replaced, replacedBoard) = try releasedDraft("b.png", shade: 2, in: fixture)
    try #require(rename(replacedBoard, fixture.folder.path("Aside.tack")) == 0)
    try FileManager.default.copyItem(atPath: fixture.folder.path("Aside.tack"), toPath: replacedBoard)
    let before = try listing(fixture.store.folder(of: replaced).filePath)

    #expect(try foundByName(fixture) == [
        missing.rawValue: .problem(.boardMissing),
        replaced.rawValue: .problem(.boardReplaced),
    ])
    #expect(try listing(fixture.store.folder(of: missing).filePath) == ["draft.json"])
    #expect(try listing(fixture.store.folder(of: replaced).filePath) == before)
}

@Test("Recovery reads a draft's board only through the board itself: a board with no images folder, or with board.json a link to another board's or a pipe, is named unreadable without waiting")
func recoveryReadsOnlyTheBoardItself() throws {
    let fixture = try DraftFixture()
    let (noImages, noImagesBoard) = try releasedDraft("a.png", shade: 1, in: fixture)
    try FileManager.default.removeItem(atPath: "\(noImagesBoard)/images")
    let (linked, linkedBoard) = try releasedDraft("b.png", shade: 2, in: fixture)
    let other = try markedDraft(fixture).boardURL.filePath
    try FileManager.default.removeItem(atPath: "\(linkedBoard)/board.json")
    try #require(symlink("\(other)/board.json", "\(linkedBoard)/board.json") == 0)
    let (piped, pipedBoard) = try releasedDraft("c.png", shade: 3, in: fixture)
    try FileManager.default.removeItem(atPath: "\(pipedBoard)/board.json")
    try #require(mkfifo("\(pipedBoard)/board.json", 0o644) == 0)

    let found = try foundByName(fixture)
    #expect(found[noImages.rawValue] == .problem(.boardUnreadable(.notABoard(path: noImagesBoard, missing: "images folder"))))
    #expect(found[linked.rawValue] == .problem(.boardUnreadable(.notABoard(path: linkedBoard, missing: "board.json"))))
    #expect(found[piped.rawValue] == .problem(.boardUnreadable(.notABoard(path: pipedBoard, missing: "board.json"))))
}

@Test("Recovery keeps the record of a save whose board is not found at the path it recorded without passing through a link, or is no longer a board there")
func recoveryChecksTheSavedBoardWhereItWent() throws {
    let fixture = try DraftFixture()
    let parent = fixture.folder.path("P")
    try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: false)
    let linkedPath = "\(parent)/X.tack"
    let (linked, _) = try stoppedAfterRename(in: fixture, to: linkedPath)
    try #require(rename(parent, fixture.folder.path("Q")) == 0)
    try #require(symlink(fixture.folder.path("Q"), parent) == 0)
    let emptiedPath = fixture.folder.path("Emptied.tack")
    let (emptied, _) = try stoppedAfterRename(in: fixture, to: emptiedPath)
    try FileManager.default.removeItem(atPath: "\(emptiedPath)/board.json")

    #expect(try foundByName(fixture) == [
        linked.rawValue: .problem(.saveUnresolved(destination: linkedPath)),
        emptied.rawValue: .problem(.saveUnresolved(destination: emptiedPath)),
    ])
    #expect(try listing(fixture.store.folder(of: linked).filePath) == ["draft.json"])
    #expect(try listing(fixture.store.folder(of: emptied).filePath) == ["draft.json"])
}

@Test("A save's draft folder is removed only while its record names that save, the board it moved and the destination it went to, and that board is there")
func saveForgetsOnlyItsOwnRecord() throws {
    let fixture = try DraftFixture()
    let made = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)])
    let destination = fixture.folder.path("Saved.tack")
    let inode = try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) -> UInt64 in
        let inode = try made.draft.recordMove(to: target)
        try made.draft.publishMove(to: target, inode: inode)
        return inode
    }
    let record = try made.draft.readRecord()
    guard case .moving(_, let drop, _) = record.state else {
        Issue.record("the save's record says \(record.state)")
        return
    }
    let elsewhere = DraftRecord(id: made.draft.id, created: record.created, state: .moving(
        board: inode, drop: drop, destination: fixture.folder.path("Other.tack")))
    try made.draft.writeRecord(elsewhere)
    #expect(made.draft.forget(move: inode, to: destination) == .unknownEntries(["draft.json"]))
    #expect(try made.draft.readRecord() == elsewhere)
    try made.draft.writeRecord(record)
    #expect(made.draft.forget(move: inode + 1, to: destination) == .boardNotAtDestination)
    #expect(try made.draft.readRecord() == record)
    try #require(rename("\(destination)/board.json", fixture.folder.path("board.json")) == 0)
    #expect(made.draft.forget(move: inode, to: destination) == .boardNotAtDestination)
    #expect(try made.draft.readRecord() == record)
    try #require(rename(fixture.folder.path("board.json"), "\(destination)/board.json") == 0)
    #expect(made.draft.forget(move: inode, to: destination) == nil)
    #expect(!FileManager.default.fileExists(atPath: made.draft.folder.filePath))
}

@Test("A draft whose save is under way refuses, on the object that started the save, to add a round, to start another save or to copy its board, and its record stays")
func draftUnderSaveRefusesChanges() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let destination = fixture.folder.path("Saved.tack")
    try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        _ = try draft.recordMove(to: target)
    }
    let record = try draft.readRecord()
    let unfinished = DraftStoreError.notADraft(folder: draft.folder.filePath, .saveUnfinished(destination: destination))
    let more = try fixture.image("b.png", shade: 2)
    #expect(throws: unfinished) { try draft.appendRound([more], as: .generate()) }
    #expect(throws: unfinished) { try draft.move(to: URL(filePath: fixture.folder.path("Other.tack"))) }
    #expect(throws: unfinished) { try draft.copyBoard(to: URL(filePath: fixture.folder.path("Copy.tack"))) }
    #expect(try draft.readRecord() == record)
    #expect(try BoardFolder.open(at: draft.boardURL).read().rounds.count == 1)
    #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Other.tack")))
    #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Copy.tack")))
}

@Test("A draft goes to the Trash only holding what the draft made: refused, with the Trash action never run, when its board was replaced, when its folder holds another entry, each time it is asked, or when it holds a board its record never named; a save after a refused Trash keeps the other entry, named, with the record")
func trashTakesOnlyWhatTheDraftMade() throws {
    let fixture = try DraftFixture()
    var ran: [URL] = []
    let replaced = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    try #require(rename(replaced.boardURL.filePath, fixture.folder.path("Aside.tack")) == 0)
    try FileManager.default.copyItem(atPath: fixture.folder.path("Aside.tack"), toPath: replaced.boardURL.filePath)
    #expect(throws: DraftStoreError.notADraft(folder: replaced.folder.filePath, .boardReplaced)) {
        try replaced.withFolderToTrash { ran.append($0) }
    }

    let crowded = try fixture.store.createDraft([try fixture.image("b.png", shade: 2)]).draft
    try Data("keep".utf8).write(to: crowded.folder.appending(path: "notes.txt"))
    for _ in 1...2 {
        #expect(throws: DraftStoreError.notADraft(folder: crowded.folder.filePath, .holdsMore(["notes.txt"]))) {
            try crowded.withFolderToTrash { ran.append($0) }
        }
    }
    let destination = fixture.folder.path("Crowded.tack")
    let saved = try crowded.move(to: URL(filePath: destination))
    #expect(saved == DraftSaved(board: URL(filePath: destination), folderLeft: .unknownEntries(["notes.txt"])))
    let remaining = try listing(crowded.folder.filePath)
    #expect(remaining == ["draft.json", "notes.txt"])

    let unrecorded = try fixture.store.reserveDraft()
    _ = try unrecorded.createBoard()
    #expect(throws: DraftStoreError.notADraft(folder: unrecorded.folder.filePath, .holdsMore(["Untitled.tack"]))) {
        try unrecorded.withFolderToTrash { ran.append($0) }
    }
    #expect(ran == [])

    let left = try fixture.store.createDraft([try fixture.image("c.png", shade: 3)]).draft
    let braces = ".draft.json.00000000-0000-4000-8000-000000000001.tmp"
    try Data("{}".utf8).write(to: left.folder.appending(path: braces))
    #expect(throws: DraftStoreError.notADraft(folder: left.folder.filePath, .holdsMore([braces]))) {
        try left.withFolderToTrash { ran.append($0); return 7 }
    }
    #expect(try fileBytes(left.folder.appending(path: braces).filePath) == Data("{}".utf8))
    #expect(ran == [])
    let remnant = try fixture.store.createDraft([try fixture.image("d.png", shade: 4)]).draft
    try Data().write(to: remnant.folder.appending(path: ".draft.json.00000000-0000-4000-8000-000000000002.tmp"))
    #expect(try remnant.withFolderToTrash { ran.append($0); return 7 } == 7)
    #expect(ran == [remnant.folder])
}
