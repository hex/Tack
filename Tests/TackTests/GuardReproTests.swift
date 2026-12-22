import CryptoKit
import Darwin
import Foundation
@testable import TackCore
import TackViewer
import Testing

// Permanent regression tests for draft rollback, Trash, manifest publication, Save and Save As,
// each built from the outside change it guards against: a moved package, a planted note, an
// editor's write, a renamed parent or an edited image.

@Test("A failed Trash cancels the waiting quit without another prompt, and a replay of the refused operation moves nothing")
func failedTrashCancelsQuitAndPreventsReplay() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let original = draft.folder.filePath
    let bucket = fixture.folder.path("bucket")
    let target = "\(bucket)/moved"
    let record = try fileBytes("\(original)/draft.json")
    var attempts: [String] = []
    func move(_ source: URL) throws(TrashRefusal) {
        attempts.append(source.filePath)
        if rename(source.filePath, target) != 0 {
            let code = errno
            throw TrashRefusal(reason: "rename errno \(code)")
        }
    }

    var session = DraftSession()
    #expect(session.register(draft) == [])
    let prompts = session.requestClose(draft.id)
    guard case .prompt(let first) = prompts.first else {
        Issue.record("no initial question")
        return
    }
    try #require(prompts == [.prompt(first)])
    try #require(first.draft == draft.id)
    let effects = session.answer(.trash, to: first)
    guard case .run(let operation) = effects.first else {
        Issue.record("no Trash operation")
        return
    }
    try #require(effects == [.run(operation)])
    try #require(operation.work == .trash)
    // The authorized operation is still running.
    let waiting = session.requestQuit()
    try #require(waiting == [])
    // The destination parent does not exist. The very same rename works later.
    let refusal = session.complete(operation.perform(movingToTrash: move))
    let error = SessionEffect.trashFailed(draft.id, .notMoved(path: original, reason: "rename errno \(ENOENT)"))
    try #require(refusal == [error, .replyToQuit(false)])
    try #require(attempts == [original])
    // The negative reply already settled the quit.
    let alreadySettled = session.cancelQuit()
    try #require(alreadySettled == [])
    try #require(try fileBytes("\(original)/draft.json") == record)
    try #require(mkdir(bucket, 0o700) == 0)
    let stale = operation.perform(movingToTrash: move)
    #expect(session.complete(stale) == [])
    let contents = try listing(bucket)
    if contents == ["moved"] {
        try #require(try fileBytes("\(target)/draft.json") == record)
    }
    #expect(contents == [], "a refused operation moved the draft on replay")
    #expect(attempts == [original], "replay called the mover again")
    try #require(try listing(fixture.root) == [draft.folder.lastPathComponent])
    #expect(try fileBytes("\(original)/draft.json") == record)

    // Only a fresh close asks again.
    let next = session.requestClose(draft.id)
    guard case .prompt(let question) = next.first else {
        Issue.record("the retained draft did not ask on a new close")
        return
    }
    try #require(next == [.prompt(question)])
    try #require(question.draft == draft.id && question != first)
    // This close has no waiting quit.
    let cancelled = session.answer(.cancel, to: question)
    #expect(cancelled == [])
}

/// Adds a missing image as the first round of the board `draft` created, and gives the refusal.
private func refusedFirstImport(_ draft: Draft, board: CreatedBoard, fixture: DraftFixture) throws -> DraftStoreError {
    let missing = fixture.folder.url.appending(path: "missing.png")
    let expected = DraftStoreError.tack(.imageNotFound(path: missing.filePath))
    let request = ImportRequest(source: missing, label: nil)
    let result = Result { () throws(DraftStoreError) in try draft.addFirstRound([request], to: board) }
    let failure: DraftStoreError? = switch result {
    case .failure(let error): error
    case .success: nil
    }
    let actual = try #require(failure)
    try #require(actual == expected)
    return actual
}

@Test("A failed first import leaves a board moved out of the draft whole, and reports the import's error")
func failedImportKeepsRelocatedBoard() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.reserveDraft()
    let board = try draft.createBoard()
    let failure = try refusedFirstImport(draft, board: board, fixture: fixture)
    let before = try fileBytes("\(draft.boardURL.filePath)/board.json")
    let moved = fixture.folder.path("Rescued.tack")
    try #require(rename(draft.boardURL.filePath, moved) == 0)
    try #require(try listing(moved) == ["board.json", "images"])
    let result = draft.discard(after: failure, createdBoard: board)
    try #require(result == failure, "unexpected cleanup failure")
    let names = try listing(moved)
    try #require(names == ["board.json", "images"], "rollback emptied the relocated board")
    #expect(try fileBytes("\(moved)/board.json") == before)
}

@Test("A failed first import keeps a note whose name starts with a digest, and names it as left behind")
func rollbackPreservesDigestPrefixedNote() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.reserveDraft()
    let board = try draft.createBoard()
    let failure = try refusedFirstImport(draft, board: board, fixture: fixture)
    let name = String(repeating: "a", count: 64) + ".notes"
    let note = draft.boardURL.appending(path: "images/\(name)")
    let bytes = Data("keep this note".utf8)
    try bytes.write(to: note)
    try #require(try fileBytes(note.filePath) == bytes)
    let result = draft.discard(after: failure, createdBoard: board)
    #expect(result == .leftBehind(failure, folder: draft.folder.filePath,
        .unknownEntries(["Untitled.tack/images/\(name)"])))
    #expect((try? fileBytes(note.filePath)) == bytes, "rollback deleted a note named like a stored image")
}

@Test("Publishing a staged manifest refuses when an editor replaced board.json after the locked read, and keeps the editor's bytes")
func publicationPreservesInterveningManifest() throws {
    let fixture = try DraftFixture()
    let input = try fixture.image("a.png", shade: 2)
    let (work, initial) = try fixture.store.createDraft([input])
    let (draft, other) = try fixture.store.createDraft([input])
    let edited = try fileBytes("\(draft.boardURL.filePath)/board.json")
    let editor = fixture.folder.path("editor.json")
    try edited.write(to: URL(fileURLWithPath: editor))
    let board = try BoardFolder.open(at: work.boardURL)
    let stagedBytes = BoardFile.encode(initial.board.appending(other.round))
    try #require(edited != stagedBytes)
    let original = try fileBytes(board.boardFile)
    try #require(original != edited)
    let publication = try board.withHeldBoard { held, _ throws(TackError) in
        try board.withExclusiveLock(on: held.root) { () throws(TackError) -> Result<Void, TackError> in
            let read = try board.readManifest(in: held.root)
            guard read.bytes == original else {
                Issue.record("the locked read did not find board.json as it was")
                return .success(())
            }
            let stage = try board.stageBoardFile(in: held.root, contents: stagedBytes, replacing: read)
            guard rename(editor, board.boardFile) == 0 else {
                throw .io(operation: "rename", path: editor, errno: errno)
            }
            return Result { () throws(TackError) in try board.publishBoardFile(stage, in: held.root) }
        }
    }
    let landed = try fileBytes(board.boardFile)
    switch publication {
    case .success:
        try #require(landed == stagedBytes, "unexpected published bytes")
    case .failure(let error):
        #expect(error == .replaced(operation: "write", path: board.boardFile))
    }
    #expect(landed == edited, "publication overwrote the intervening manifest")
}

@Test("A Save whose destination's parent is renamed after the record names it records and lands at the parent's new path")
func saveRecordsRenamedParent() throws {
    let fixture = try DraftFixture()
    let (draft, added) = try fixture.store.createDraft([try fixture.image("a.png", shade: 4)])
    let old = fixture.folder.path("Before")
    let new = fixture.folder.path("After")
    try #require(mkdir(old, 0o700) == 0)
    let proposed = URL(fileURLWithPath: "\(old)/Saved.tack")
    let inode = try BoardDestination.with(proposed) { (destination) throws(DraftStoreError) -> UInt64 in
        let expected = try draft.recordMove(to: destination)
        guard rename(old, new) == 0 else {
            throw .tack(.io(operation: "rename", path: old, errno: errno))
        }
        if let failure = try draft.publishMove(to: destination, inode: expected).flushFailed {
            throw .tack(failure)
        }
        return expected
    }
    let landed = "\(new)/Saved.tack"
    var info = stat()
    try #require(lstat(landed, &info) == 0)
    try #require(info.st_ino == inode)
    try #require(try listing(new) == ["Saved.tack"])
    try #require(try BoardFolder.open(at: URL(fileURLWithPath: landed)).read() == added.board)
    let drop = DraftRecord.Drop(round: added.round.id, base: Revision(0))
    let state = try draft.readRecord().state
    let current = DraftRecord.State.moving(board: inode, drop: drop, destination: landed)
    if state != current {
        try #require(state == .moving(board: inode, drop: drop, destination: proposed.filePath),
            "unexpected recovery record")
    }
    #expect(state == current, "recovery still names the former destination parent")
}

@Test("A repeated import refuses a dangling link at its stored image's name before committing, and leaves the link and board.json as they were")
func repeatedImportRefusesDanglingImage() throws {
    let fixture = try DraftFixture()
    let input = try fixture.image("a.png", shade: 5)
    let (draft, added) = try fixture.store.createDraft([input])
    let board = try BoardFolder.open(at: draft.boardURL)
    let image = try #require(added.round.panels.first).image
    let path = board.path(of: image)
    let before = try fileBytes(board.boardFile)
    try #require(rename(path, fixture.folder.path("original.png")) == 0)
    try #require(symlink("missing.png", path) == 0)
    let round = RoundID.generate()
    try #require(round != added.round.id)
    let result = Result { () throws(DraftStoreError) in try draft.appendRound([input], as: round) }
    switch result {
    case .success(let appended):
        try #require(appended.round.id == round)
        try #require(appended.round.panels.map(\.image) == [image])
        try #require(appended.board.revision == Revision(2))
    case .failure(let error):
        #expect(error == .tack(.io(operation: "store", path: path, errno: ELOOP)))
    }
    #expect(try board.read().revision == Revision(1), "add committed a second round naming a missing image")
    #expect(try fileBytes(board.boardFile) == before)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: path) == "missing.png")
}

@Test("Trash refuses a folder holding a note at a record temporary's name, and leaves the note")
func trashRefusesRecordDirectoryWithNote() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 6)]).draft
    let ordinary = draft.folder.appending(path: "notes.txt")
    let bytes = Data("keep this directory".utf8)
    try bytes.write(to: ordinary)
    let target = fixture.folder.path("moved")
    var calls: [String] = []
    func move(_ source: URL) -> Int32 {
        calls.append(source.filePath)
        return rename(source.filePath, target)
    }
    let control = Result { () throws(DraftStoreError) in try draft.withFolderToTrash(move) }
    let ordinaryError = DraftStoreError.notADraft(folder: draft.folder.filePath, .holdsMore(["notes.txt"]))
    try #require(control == .failure(ordinaryError))
    try #require(calls == [])
    let name = ".draft.json.12345678-1234-4234-8234-123456789abc.tmp"
    let folder = draft.folder.appending(path: name)
    try #require(mkdir(folder.filePath, 0o700) == 0)
    let note = folder.appending(path: "notes.txt")
    try #require(rename(ordinary.filePath, note.filePath) == 0)
    let expected = DraftStoreError.notADraft(folder: draft.folder.filePath, .holdsMore([name]))
    try #require(try fileBytes(note.filePath) == bytes)
    let result = Result { () throws(DraftStoreError) in try draft.withFolderToTrash(move) }
    if case .success(let status) = result {
        try #require(status == 0, "fixture rename failed")
        try #require(try fileBytes("\(target)/\(name)/notes.txt") == bytes)
    }
    #expect(result == .failure(expected))
    #expect(calls == [])
    #expect((try? fileBytes(note.filePath)) == bytes, "a folder passed as a record temporary")
}

@Test("A new refused because its board's name was taken keeps the empty folder another process put at its working folder's name")
func collisionKeepsReplacementStageDirectory() throws {
    let folder = try TemporaryFolder()
    let destination = folder.path("New.tack")
    let aside = folder.path("aside")
    let staged = try BoardFolder.stage(at: folder.url.appending(path: "New.tack"))
    let stage = staged.staging.filePath
    let stageName = staged.staging.lastPathComponent
    try #require(rename(stage, aside) == 0)
    try #require(mkdir(stage, 0o755) == 0)
    var replacement = stat()
    try #require(lstat(stage, &replacement) == 0)
    try #require(try listing(stage) == [])
    try #require(mkdir(destination, 0o755) == 0)

    var refusal: TackError?
    do throws(TackError) {
        try staged.publish()
    } catch {
        refusal = error
    }
    try #require(refusal == .boardExists(path: destination))
    try #require(try listing(destination) == [])
    var current = stat()
    let status = lstat(stage, &current)
    try #require(status == 0, "collision cleanup removed the empty replacement folder")
    #expect(current.st_dev == replacement.st_dev && current.st_ino == replacement.st_ino,
            "the replacement folder changed identity")
    #expect(try listing(folder.path(stageName)) == [], "cleanup changed the empty replacement")
}

@Test("Save As refuses an image edited in place in the staged copy after the copy passed its digest check")
func saveAsRefusesInPlaceImageEdit() throws {
    let fixture = try DraftFixture()
    let input = try fixture.image("original.png", shade: 1)
    let (draft, _) = try fixture.store.createDraft([input])
    _ = try fixture.image("edited.png", shade: 240)
    let edited = try fileBytes(fixture.folder.path("edited.png"))
    let source = draft.boardURL.filePath
    let names = try listing("\(source)/images")
    try #require(names.count == 1)
    let relative = "images/\(names[0])"
    let original = try fileBytes("\(source)/\(relative)")
    try #require(original != edited)
    let captured = try CopySource(draft.boardURL)
    let destination = fixture.folder.path("Copy.tack")

    let check = try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) -> Result<Void, any Error> in
        let staged = try StagedCopy(of: captured, in: target)
        // Setup errors stay apart from publication errors inside the typed destination closure.
        return Result {
            let path = "\(staged.boardPath)/\(relative)"
            try #require(try fileBytes(path) == original)
            var before = stat()
            try #require(lstat(path, &before) == 0)
            try #require(staged.imageFiles[names[0]] == UInt64(before.st_ino))
            // Written without the atomic replacement option, so the file keeps its inode.
            try edited.write(to: URL(filePath: path))
            var after = stat()
            try #require(lstat(path, &after) == 0)
            try #require(before.st_dev == after.st_dev && before.st_ino == after.st_ino)
            try #require(try fileBytes(path) == edited)

            var refusal: DraftStoreError?
            do throws(DraftStoreError) {
                try staged.publish(outside: fixture.store)
            } catch {
                refusal = error
            }
            if refusal == nil {
                try #require(try fileBytes("\(destination)/\(relative)") == edited)
            }
            #expect(refusal == .copyRefused(path: staged.boardPath, .copyDiffers),
                    "Save As did not refuse the edited image under its original digest")
            var landed = stat()
            let status = lstat(destination, &landed)
            let failure = errno
            #expect(status == -1 && failure == ENOENT, "the altered copy reached the destination")
        }
    }
    try check.get()
    #expect(try fileBytes("\(source)/\(relative)") == original, "Save As changed the source image")
}

@Test("A first drop whose manifest write is refused removes the image it published, and the draft with it")
func rollbackRemovesOwnPublishedImage() throws {
    let fixture = try DraftFixture()
    defer { withExtendedLifetime(fixture) {} }
    let input = try fixture.image("first.png", shade: 7)
    let bytes = try fileBytes(fixture.folder.path("first.png"))
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    let name = digest + ".png"
    let draft = try fixture.store.reserveDraft()
    let created = try draft.createBoard()
    let path = draft.boardURL.filePath
    let manifest = "\(path)/board.json"
    try #require(try listing("\(path)/images") == [])
    // images/ stays writable: only staging board.json in its parent fails.
    try #require(chmod(path, 0o555) == 0)
    try #require(access(path, W_OK) == -1 && errno == EACCES)
    try #require(access("\(path)/images", W_OK) == 0)
    let attempt = Result { () throws(DraftStoreError) in try draft.addFirstRound([input], to: created) }
    try #require(chmod(path, 0o755) == 0)
    guard case .failure(let failure) = attempt else {
        Issue.record("the read-only board accepted a manifest write")
        return
    }
    try #require(failure == .tack(.io(operation: "write", path: manifest, errno: EACCES)))
    try #require(try listing("\(path)/images") == [name])
    try #require(try fileBytes("\(path)/images/\(name)") == bytes)
    try #require(try fileBytes(manifest) == BoardFile.encode(.empty))

    let result = draft.discard(after: failure, createdBoard: created)
    if result != failure {
        try #require(result == .leftBehind(failure, folder: draft.folder.filePath,
            .unknownEntries(["Untitled.tack/images/\(name)"])), "unexpected leftover")
    }
    #expect(result == failure, "rollback took its own published image for another's")
    #expect(try listing(fixture.root) == [], "a failed first drop left a draft")
}

/// Plants a note at one of a draft's temporary names, as a folder's child or as the file itself,
/// and checks that Trash refuses the draft without calling the mover and leaves the note.
private func checkTrashKeepsNote(inFolder: Bool) throws {
    let fixture = try DraftFixture()
    defer { withExtendedLifetime(fixture) {} }
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 6)]).draft
    let id = "12345678-1234-4234-8234-123456789abc"
    let name = inFolder ? ".Untitled.tack.\(id).creating" : ".draft.json.\(id).tmp"
    let relative = inFolder ? "\(name)/notes.txt" : name
    let source = draft.folder.filePath
    let target = fixture.folder.path("moved")
    if inFolder {
        try #require(mkdir("\(source)/\(name)", 0o700) == 0)
    }
    let bytes = Data("private notes\n".utf8)
    try bytes.write(to: draft.folder.appending(path: relative))
    try #require(try fileBytes("\(source)/\(relative)") == bytes)
    var calls: [String] = []
    // The mover renames within the disposable fixture.
    let result = Result { () throws(DraftStoreError) in
        try draft.withFolderToTrash { url in
            calls.append(url.filePath)
            return rename(url.filePath, target)
        }
    }
    if case .success(let status) = result {
        try #require(status == 0, "fixture rename failed")
        try #require(calls == [source])
        try #require(try fileBytes("\(target)/\(relative)") == bytes)
    }
    let refusal = DraftStoreError.notADraft(folder: source, .holdsMore([name]))
    #expect(result == .failure(refusal), "Trash accepted user bytes at \(relative)")
    #expect(calls == [], "Trash called the mover for \(name)")
    #expect((try? fileBytes("\(source)/\(relative)")) == bytes, "the note left its path")
}

@Test("Trash refuses a board creation folder holding a note")
func trashRefusesCreationFolderWithNote() throws {
    try checkTrashKeepsNote(inFolder: true)
}

@Test("Trash refuses a regular record temporary holding a note's bytes")
func trashRefusesRecordFileWithNote() throws {
    try checkTrashKeepsNote(inFolder: false)
}

@Test("A commit by a second writer to a board moved out of the draft does not keep the abandoned draft")
func relocatedCommitDoesNotPinAbandonedDraft() throws {
    let fixture = try DraftFixture()
    defer { withExtendedLifetime(fixture) {} }
    let input = try fixture.image("other.png", shade: 5)
    let draft = try fixture.store.reserveDraft()
    let created = try draft.createBoard()
    let missing = fixture.folder.url.appending(path: "missing.png")
    let request = ImportRequest(source: missing, label: nil)
    let attempt = Result { () throws(DraftStoreError) in try draft.addFirstRound([request], to: created) }
    guard case .failure(let failure) = attempt else {
        Issue.record("missing source was imported")
        return
    }
    try #require(failure == .tack(.imageNotFound(path: missing.filePath)))
    let moved = fixture.folder.url.appending(path: "Moved.tack")
    try #require(rename(draft.boardURL.filePath, moved.filePath) == 0)
    let board = try BoardFolder.open(at: moved)
    // A real second writer commits before the discard.
    let added = try board.addRound([input], columns: ColumnCount(1)!)
    try #require(added.board.revision == Revision(1))
    let before = try fileBytes(board.boardFile)
    let result = draft.discard(after: failure, createdBoard: created)
    if result != failure {
        try #require(result == .leftBehind(failure, folder: draft.folder.filePath,
            .roundCommitted(revision: Revision(1))), "unexpected cleanup result")
        try #require(try listing(draft.folder.filePath) == ["draft.json"])
    }
    #expect(result == failure, "the commit elsewhere was taken for this draft's")
    #expect(try listing(fixture.root) == [], "the draft without its board survived")
    #expect(try fileBytes(board.boardFile) == before, "relocated manifest changed")
    #expect(try board.read() == added.board, "relocated commit lost")
}

@Test("A Save whose record is back to holding before the move refuses plainly, without reporting the record as left moving")
func holdingRecordRefusesMoveWithoutFalseWarning() throws {
    let fixture = try DraftFixture()
    defer { withExtendedLifetime(fixture) {} }
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 3)]).draft
    let record = draft.folder.appending(path: "draft.json").filePath
    let original = try fileBytes(record)
    let saved = fixture.folder.url.appending(path: "Saved.tack")
    let backup = fixture.folder.url.appending(path: "holding.json")
    try original.write(to: backup)
    let invalid = DraftStoreError.notADraft(folder: draft.folder.filePath,
        .recordInvalid("it says no save of the board is under way"))
    let result = try BoardDestination.with(saved) { (destination) throws(DraftStoreError) -> Result<TackError?, DraftStoreError> in
        let inode = try draft.recordMove(to: destination)
        guard rename(backup.filePath, record) == 0 else {
            throw .tack(.io(operation: "rename", path: record, errno: errno))
        }
        // The record is already back to holding.
        return Result { () throws(DraftStoreError) in try draft.publishMove(to: destination, inode: inode).flushFailed }
    }
    try #require(try fileBytes(record) == original)
    if case .failure(let error) = result, error != invalid {
        try #require(error == .leftBehind(invalid, folder: draft.folder.filePath, .recordLeftMoving(invalid)),
            "unexpected failure for the restored record")
    }
    #expect(result == .failure(invalid), "expected a plain refusal for a holding record")
    #expect(try listing(draft.folder.filePath) == ["Untitled.tack", "draft.json"], "source moved")
    #expect(!FileManager.default.fileExists(atPath: saved.filePath), "unexpected destination")
}

private enum ManifestEdit {
    /// The editor renames its file over board.json after the locked read and before staging.
    case replaceBeforeStaging
    /// The editor appends to board.json in place after staging, keeping its inode.
    case appendAfterStaging
}

/// Stages a new board.json against a locked read, lets an editor change board.json as `edit` says,
/// and checks that publication refuses, keeps the editor's bytes and leaves no temporary file.
private func checkManifestEditRefused(_ edit: ManifestEdit) throws {
    let fixture = try DraftFixture()
    defer { withExtendedLifetime(fixture) {} }
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 2)]).draft
    let board = try BoardFolder.open(at: draft.boardURL)
    let path = board.boardFile
    let before = try fileBytes(path)
    // Trailing JSON whitespace keeps the board while changing its exact bytes.
    let edited = before + Data([0x20])
    let replacement = fixture.folder.path("editor.json")
    try edited.write(to: URL(fileURLWithPath: replacement))
    let proposed = BoardFile.encode(.empty)
    try #require(proposed != edited && proposed != before)
    let entries = try listing(board.path)
    let result = try board.withHeldBoard { held, _ throws(TackError) in
        try board.withExclusiveLock(on: held.root) { () throws(TackError) -> Result<Void, TackError> in
            var info = stat()
            guard lstat(path, &info) == 0 else { throw .io(operation: "stat", path: path, errno: errno) }
            let original = FileID(info)
            let read = try board.readManifest(in: held.root)
            guard read.bytes == before else {
                Issue.record("the locked read did not find board.json as it was")
                return .success(())
            }
            if edit == .replaceBeforeStaging {
                guard rename(replacement, path) == 0 else {
                    throw .io(operation: "rename", path: replacement, errno: errno)
                }
            }
            let stage = try board.stageBoardFile(in: held.root, contents: proposed, replacing: read)
            if edit == .appendAfterStaging {
                let fd = Darwin.open(path, O_WRONLY | O_APPEND | O_CLOEXEC)
                guard fd >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
                defer { close(fd) }
                var space: UInt8 = 0x20
                guard Darwin.write(fd, &space, 1) == 1 else {
                    throw .io(operation: "write", path: path, errno: errno)
                }
            }
            guard lstat(path, &info) == 0 else { throw .io(operation: "stat", path: path, errno: errno) }
            guard (FileID(info) == original) == (edit == .appendAfterStaging),
                  try readFile("board.json", in: held.root, path: path) == edited else {
                Issue.record("the editor did not establish the requested bytes and identity")
                return .success(())
            }
            return Result { () throws(TackError) in try board.publishBoardFile(stage, in: held.root) }
        }
    }
    let landed = try fileBytes(path)
    if case .success = result {
        try #require(landed == proposed, "unexpected published bytes")
    }
    let error: TackError? = switch result {
    case .failure(let failure): failure
    case .success: nil
    }
    #expect(error == .replaced(operation: "write", path: path), "publication did not refuse \(edit)")
    #expect(landed == edited, "publication overwrote \(edit)")
    #expect(try listing(board.path) == entries, "a temporary file was left behind")
}

@Test("Publication compares board.json with the locked read, never with a file sampled after it: a replacement before staging is refused")
func publicationUsesOriginalSnapshotBeforeStaging() throws {
    try checkManifestEditRefused(.replaceBeforeStaging)
}

@Test("Publication refuses board.json appended to in place after staging, which keeps its inode")
func publicationDetectsInPlaceManifestAppend() throws {
    try checkManifestEditRefused(.appendAfterStaging)
}

private let remnantID = "12345678-1234-4234-8234-123456789abc"

/// Plants a crash remnant in a draft's folder and checks that Trash moves the whole folder with one
/// call to the mover.
private func checkTrashTakesRemnant(_ label: String, plant: (String) throws -> Void) throws {
    let fixture = try DraftFixture()
    defer { withExtendedLifetime(fixture) {} }
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 6)]).draft
    let source = draft.folder.filePath
    let target = fixture.folder.path("moved")
    try plant(source)
    var calls: [String] = []
    let result = Result { () throws(DraftStoreError) in
        try draft.withFolderToTrash { url in
            calls.append(url.filePath)
            return rename(url.filePath, target)
        }
    }
    #expect(result == .success(0), "\(label): Trash refused a crash remnant: \(result)")
    #expect(calls == [source], "\(label): mover calls \(calls)")
}

@Test("Trash takes a draft holding an empty board creation folder left by a crash")
func trashAcceptsEmptyCreationFolder() throws {
    try checkTrashTakesRemnant("empty creation folder") { source in
        try #require(mkdir("\(source)/.Untitled.tack.\(remnantID).creating", 0o700) == 0)
    }
}

@Test("Trash takes a draft holding an empty record temporary left by a crash")
func trashAcceptsEmptyRecordTemporary() throws {
    try checkTrashTakesRemnant("empty record temporary") { source in
        try Data().write(to: URL(filePath: "\(source)/.draft.json.\(remnantID).tmp"))
    }
}

@Test("Trash takes a draft holding a record temporary with the first half of the current record")
func trashAcceptsCurrentRecordPrefix() throws {
    try checkTrashTakesRemnant("record prefix") { source in
        let record = try Data(contentsOf: URL(filePath: "\(source)/draft.json"))
        try record.prefix(record.count / 2).write(to: URL(filePath: "\(source)/.draft.json.\(remnantID).tmp"))
    }
}
