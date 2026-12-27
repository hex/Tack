import CryptoKit
import Darwin
import Foundation
@testable import TackCore
import Testing

/// Every entry under `path`, links not followed, by its path below it: "dir", "link:<target>" or
/// "file:<sha256 of its bytes>".
private func tree(_ path: String) throws -> [String: String] {
    var found: [String: String] = [:]
    func walk(_ relative: String) throws {
        let full = relative.isEmpty ? path : "\(path)/\(relative)"
        for name in try FileManager.default.contentsOfDirectory(atPath: full) {
            let child = relative.isEmpty ? name : "\(relative)/\(name)"
            let childPath = "\(path)/\(child)"
            var info = stat()
            try #require(lstat(childPath, &info) == 0)
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                found[child] = "dir"
                try walk(child)
            case S_IFLNK:
                found[child] = "link:" + (try FileManager.default.destinationOfSymbolicLink(atPath: childPath))
            default:
                found[child] = "file:" + SHA256.hash(data: try fileBytes(childPath)).map { String(format: "%02x", $0) }.joined()
            }
        }
    }
    try walk("")
    return found
}

/// A fresh draft with one image, for one Trash case.
private final class TrashCase {
    let fixture: DraftFixture
    let draft: Draft
    private(set) var calls: [String] = []

    init() throws {
        fixture = try DraftFixture()
        draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 6)]).draft
    }

    var folder: String { draft.folder.filePath }
    func path(_ name: String) -> String { "\(folder)/\(name)" }
    func outside(_ name: String) -> String { fixture.folder.path(name) }

    func trash() -> Result<Int32, DraftStoreError> {
        let target = fixture.folder.path("moved")
        return Result { () throws(DraftStoreError) in
            try draft.withFolderToTrash { url in
                self.calls.append(url.filePath)
                return rename(url.filePath, target)
            }
        }
    }
}

private enum TrashOutcome {
    case moved
    case refused([String])
}

private let remnantUUID = "12345678-1234-4234-8234-123456789abc"
private let recordRemnant = ".draft.json.\(remnantUUID).tmp"
private let creationRemnant = ".Untitled.tack.\(remnantUUID).creating"

@Test("Trash takes only the record temporaries and board creation folders a stopped write leaves, checked byte for byte and kind for kind without following links, and refuses every other shape, naming it")
func trashChecksCanonicalRemnantsAndRejectsLinks() throws {
    let empty = BoardFile.encode(.empty)
    // As Tack 2026.12.2 writes an empty board.
    let formatTwo = Data("{\n  \"format\" : 2,\n  \"marks\" : [\n\n  ],\n  \"revision\" : 0,\n  \"rounds\" : [\n\n  ]\n}\n".utf8)
    func creation(_ trash: TrashCase, images: Bool = true, manifest: Data? = nil) throws {
        try #require(mkdir(trash.path(creationRemnant), 0o755) == 0)
        if images { try #require(mkdir(trash.path("\(creationRemnant)/images"), 0o755) == 0) }
        if let manifest { try manifest.write(to: URL(filePath: trash.path("\(creationRemnant)/board.json"))) }
    }
    func record(_ trash: TrashCase, _ bytes: Data) throws {
        try bytes.write(to: URL(filePath: trash.path(recordRemnant)))
    }
    let cases: [(String, (TrashCase) throws -> Void, TrashOutcome)] = [
        ("a copy of the current record", { t in try record(t, try fileBytes(t.path("draft.json"))) }, .moved),
        ("a whole record of this draft in another state", { t in
            let current = try t.draft.readRecord()
            try record(t, DraftRecord(id: t.draft.id, created: current.created, state: .reserved).encoded())
        }, .moved),
        ("a creation folder holding an empty images folder", { t in try creation(t) }, .moved),
        ("a creation folder with an empty board.json", { t in try creation(t, manifest: Data()) }, .moved),
        ("a creation folder with the first half of an empty board's board.json", { t in
            try creation(t, manifest: empty.prefix(empty.count / 2))
        }, .moved),
        ("a creation folder with an empty board's whole board.json", { t in try creation(t, manifest: empty) }, .moved),
        ("a creation folder with the first bytes of an empty format 2 board's board.json", { t in
            try creation(t, manifest: formatTwo.prefix(16))
        }, .moved),
        ("a creation folder with an empty format 2 board's whole board.json", { t in try creation(t, manifest: formatTwo) }, .moved),
        ("a creation folder with a format 2 board's board.json at another revision", { t in
            try creation(t, manifest: Data(String(decoding: formatTwo, as: UTF8.self).replacingOccurrences(of: ": 0", with: ": 1").utf8))
        }, .refused([creationRemnant])),
        ("an empty JSON object", { t in try record(t, Data("{}".utf8)) }, .refused([recordRemnant])),
        ("an empty JSON object with spaces", { t in try record(t, Data("{ }\n".utf8)) }, .refused([recordRemnant])),
        ("another draft's record", { t in
            let current = try t.draft.readRecord()
            let other = try #require(DraftID(rawValue: "00000000-0000-4000-8000-000000000009"))
            try record(t, DraftRecord(id: other, created: current.created, state: current.state).encoded())
        }, .refused([recordRemnant])),
        ("this draft's record with another creation date", { t in
            let current = try t.draft.readRecord()
            try record(t, DraftRecord(id: t.draft.id, created: current.created + 60, state: current.state).encoded())
        }, .refused([recordRemnant])),
        ("the current record with a space after it", { t in
            try record(t, try fileBytes(t.path("draft.json")) + Data(" ".utf8))
        }, .refused([recordRemnant])),
        ("the start of another record, past where it differs from the current one", { t in
            let current = try t.draft.readRecord()
            let mine = current.encoded()
            let other = DraftRecord(id: t.draft.id, created: current.created, state: .reserved).encoded()
            let differs = try #require(zip(mine, other).enumerated().first { $0.element.0 != $0.element.1 }?.offset)
            try #require(differs + 1 < other.count)
            try record(t, other.prefix(differs + 1))
        }, .refused([recordRemnant])),
        ("a link to the record", { t in try #require(symlink("draft.json", t.path(recordRemnant)) == 0) }, .refused([recordRemnant])),
        ("a link that leads nowhere", { t in try #require(symlink("gone", t.path(recordRemnant)) == 0) }, .refused([recordRemnant])),
        ("a folder at the record temporary's name", { t in try #require(mkdir(t.path(recordRemnant), 0o755) == 0) }, .refused([recordRemnant])),
        ("a creation folder holding board.json alone", { t in try creation(t, images: false, manifest: empty) }, .refused([creationRemnant])),
        ("a creation folder whose images folder holds a file", { t in
            try creation(t)
            try Data("x".utf8).write(to: URL(filePath: t.path("\(creationRemnant)/images/x.png")))
        }, .refused([creationRemnant])),
        ("a creation folder with another child", { t in
            try creation(t, manifest: empty)
            try Data("x".utf8).write(to: URL(filePath: t.path("\(creationRemnant)/notes.txt")))
        }, .refused([creationRemnant])),
        ("a creation folder whose images is a link to an empty folder", { t in
            try #require(mkdir(t.path(creationRemnant), 0o755) == 0)
            try #require(mkdir(t.outside("elsewhere"), 0o755) == 0)
            try #require(symlink(t.outside("elsewhere"), t.path("\(creationRemnant)/images")) == 0)
        }, .refused([creationRemnant])),
        ("a creation folder whose images is a file", { t in
            try #require(mkdir(t.path(creationRemnant), 0o755) == 0)
            try Data().write(to: URL(filePath: t.path("\(creationRemnant)/images")))
        }, .refused([creationRemnant])),
        ("a creation folder whose board.json is a link to an empty board's", { t in
            try creation(t)
            try empty.write(to: URL(filePath: t.outside("board.json")))
            try #require(symlink(t.outside("board.json"), t.path("\(creationRemnant)/board.json")) == 0)
        }, .refused([creationRemnant])),
        ("a creation folder whose board.json holds other bytes", { t in try creation(t, manifest: Data("{}".utf8)) }, .refused([creationRemnant])),
        ("a link to an empty folder at the creation folder's name", { t in
            try #require(mkdir(t.outside("empty"), 0o755) == 0)
            try #require(symlink(t.outside("empty"), t.path(creationRemnant)) == 0)
        }, .refused([creationRemnant])),
        ("an empty record temporary beside a note", { t in
            try record(t, Data())
            try Data("keep".utf8).write(to: URL(filePath: t.path("notes.txt")))
        }, .refused(["notes.txt"])),
        ("an empty JSON object beside a lone board.json in a creation folder", { t in
            try record(t, Data("{}".utf8))
            try creation(t, images: false, manifest: empty)
        }, .refused([creationRemnant, recordRemnant])),
    ]
    for (label, plant, outcome) in cases {
        let trash = try TrashCase()
        try plant(trash)
        let before = try tree(trash.folder)
        let result = trash.trash()
        switch outcome {
        case .moved:
            #expect(result == .success(0), "\(label): \(result)")
            #expect(trash.calls == [trash.folder], "\(label): mover calls \(trash.calls)")
            #expect(try tree(trash.outside("moved")) == before, "\(label): the moved folder differs")
        case .refused(let names):
            #expect(result == .failure(.notADraft(folder: trash.folder, .holdsMore(names))), "\(label): \(result)")
            #expect(trash.calls == [], "\(label): mover calls \(trash.calls)")
            #expect(try tree(trash.folder) == before, "\(label): the draft's folder changed")
        }
    }

    // An entry that cannot be read fails the call with its path and the system error, and nothing moves.
    for (label, name, plant) in [
        ("an unreadable record temporary", recordRemnant, { (t: TrashCase) throws in try record(t, Data()) }),
        ("an unreadable creation folder", creationRemnant, { (t: TrashCase) throws in try creation(t, images: false) }),
    ] {
        let trash = try TrashCase()
        try plant(trash)
        try #require(chmod(trash.path(name), 0o000) == 0)
        let result = trash.trash()
        try #require(chmod(trash.path(name), 0o755) == 0)
        #expect(result == .failure(.tack(.io(operation: "open", path: trash.path(name), errno: EACCES))), "\(label): \(result)")
        #expect(trash.calls == [], "\(label): mover calls \(trash.calls)")
        #expect(try listing(trash.folder).contains(name), "\(label): the entry left the draft's folder")
    }
}

/// How an editor that takes no lock changes board.json while a writer holds the board's lock.
private enum EditorChange: CaseIterable {
    /// Renames another file over board.json.
    case replace
    /// Appends a space to board.json in place, which keeps its inode.
    case appendInPlace
}

/// What a writer passes to the board's shared locked read, change and publish.
private enum WriterChange: CaseIterable {
    /// The change an add makes: a round appended.
    case add
    /// The change a mark makes: a batch applied.
    case mark
}

@Test("An add's or a mark's change, published through the locked read both share, refuses a board.json that an editor taking no lock replaced or appended to after that read, keeps the editor's bytes and leaves no temporary file; an ordinary add and mark then apply")
func addAndMarkRefuseChangesAfterLockedRead() throws {
    for editor in EditorChange.allCases {
        for writer in WriterChange.allCases {
            let label = "\(editor) during \(writer)"
            let folder = try TemporaryFolder()
            try writeImage(folder.path("a.png"), width: 5, height: 5, shade: 1)
            try writeImage(folder.path("b.png"), width: 6, height: 5, shade: 2)
            let board = try BoardFolder.create(at: folder.url.appending(path: "b.tack"))
            let first = try board.addRound([ImportRequest(source: folder.url.appending(path: "a.png"), label: nil)], columns: ColumnCount(1)!)
            let note: [String: Any] = ["id": "m-00000000-0000-4000-8000-000000000001", "type": "note", "on": "board", "at": [1, 1], "text": "Hi", "width": 4, "size": 1]
            try JSONSerialization.data(withJSONObject: ["revision": 1, "ops": [note.merging(["op": "create"]) { $1 }]])
                .write(to: folder.url.appending(path: "batch.json"))
            let batch = try MarkBatch.read(.file(folder.url.appending(path: "batch.json")))
            let before = try fileBytes(board.boardFile)
            // Trailing JSON whitespace keeps the board while changing its bytes.
            let edited = before + Data(" ".utf8)
            try edited.write(to: folder.url.appending(path: "editor.json"))
            let entries = try listing(board.path)

            // rewriteBoard is the locked read, change and publish that addRound and mark both run: the
            // change it is given runs after its read under the lock and before it stages the next board.
            let refused = try board.withHeldBoard { held, _ throws(TackError) in
                Result { () throws(TackError) in
                    try board.rewriteBoard(in: held.root) { current throws(TackError) -> Board? in
                        switch editor {
                        case .replace:
                            guard rename(folder.path("editor.json"), board.boardFile) == 0 else {
                                throw .io(operation: "rename", path: board.boardFile, errno: errno)
                            }
                        case .appendInPlace:
                            let descriptor = Darwin.open(board.boardFile, O_WRONLY | O_APPEND | O_CLOEXEC)
                            guard descriptor >= 0, Darwin.write(descriptor, " ", 1) == 1 else {
                                throw .io(operation: "append", path: board.boardFile, errno: errno)
                            }
                            close(descriptor)
                        }
                        switch writer {
                        case .add:
                            let panel = current.rounds[0].panels[0]
                            let again = Panel(id: .generate(), label: nil, image: panel.image, size: panel.size)
                            return current.appending(Round(id: .generate(), columns: ColumnCount(1)!, panels: [again])!)
                        case .mark:
                            return try batch.apply(to: current, at: board.path).board
                        }
                    }
                }
            }
            #expect(throws: TackError.replaced(operation: "write", path: board.boardFile), "\(label)") { try refused.get() }
            #expect(try fileBytes(board.boardFile) == edited, "\(label): the editor's bytes are gone")
            #expect(try listing(board.path) == entries, "\(label): a temporary file was left behind")

            // The ordinary add and mark, end to end through their public calls, apply on top of the editor's board.
            let added = try board.addRound([ImportRequest(source: folder.url.appending(path: "b.png"), label: nil)], columns: ColumnCount(1)!)
            #expect(added.board.revision == Revision(2) && added.board.rounds.map(\.id) == [first.round.id, added.round.id], "\(label)")
            try JSONSerialization.data(withJSONObject: ["revision": 2, "ops": [note.merging(["op": "create"]) { $1 }]])
                .write(to: folder.url.appending(path: "batch.json"))
            let marked = try board.mark(MarkBatch.read(.file(folder.url.appending(path: "batch.json"))))
            #expect(marked.board.revision == Revision(3) && marked.ids.map(\.rawValue) == ["m-00000000-0000-4000-8000-000000000001"], "\(label)")
            #expect(try board.read() == marked.board, "\(label)")
        }
    }
}

@Test("A Save whose record can no longer be read once it says the save is under way moves nothing, reports the record left moving, and the record, readable again, still says so")
func unreadableMovingRecordKeepsRecoveryEvidence() throws {
    let fixture = try DraftFixture()
    let (draft, added) = try fixture.store.createDraft([try fixture.image("a.png", shade: 5)])
    let record = draft.folder.appending(path: "draft.json").filePath
    let saved = fixture.folder.url.appending(path: "Saved.tack")
    let attempt = try BoardDestination.with(saved) { (destination) throws(DraftStoreError) in
        let inode = try draft.recordMove(to: destination)
        let denied = chmod(record, 0) == 0
        let result = Result { () throws(DraftStoreError) in _ = try draft.publishMove(to: destination, inode: inode) }
        let restored = chmod(record, 0o644) == 0
        return (inode: inode, denied: denied, restored: restored, result: result)
    }
    try #require(attempt.denied && attempt.restored)
    let unreadable = DraftStoreError.tack(.io(operation: "open", path: record, errno: EACCES))
    #expect(throws: DraftStoreError.leftBehind(unreadable, folder: draft.folder.filePath, .recordLeftMoving(unreadable))) {
        try attempt.result.get()
    }
    #expect(try listing(draft.folder.filePath) == ["Untitled.tack", "draft.json"])
    #expect(try BoardFolder.open(at: draft.boardURL).read() == added.board)
    #expect(!FileManager.default.fileExists(atPath: saved.filePath))
    #expect(try draft.readRecord().state == .moving(
        board: attempt.inode, drop: .init(round: added.round.id, base: Revision(0)), destination: saved.filePath))

    // Recovery reads the record as a save that never moved the board, sets it back, and a Save then lands.
    _ = try draft.settle()
    #expect(try draft.readRecord().state == .holding(board: attempt.inode, drop: .init(round: added.round.id, base: Revision(0))))
    let landed = try draft.move(to: saved)
    #expect(landed.board == saved && landed.folderLeft == nil)
    #expect(try BoardFolder.open(at: saved).read() == added.board)
}

@Test("A Save and a Save As whose destination's folder is renamed after the board is staged or its move recorded land once, at the folder's new path, and give that path")
func saveAndCopyKeepPlacementOnFlushWarning() throws {
    let fixture = try DraftFixture()
    let (draft, added) = try fixture.store.createDraft([try fixture.image("a.png", shade: 4)])

    let copyBefore = fixture.folder.path("Copy Before"), copyAfter = fixture.folder.path("Copy After")
    try #require(mkdir(copyBefore, 0o755) == 0)
    let copied = try BoardDestination.with(URL(filePath: "\(copyBefore)/Copy.tack")) { (destination) throws(DraftStoreError) in
        let staged = try StagedCopy(of: CopySource(draft.boardURL), in: destination)
        let renamed = rename(copyBefore, copyAfter) == 0
        let published = try staged.publish(outside: fixture.store)
        return (renamed: renamed, board: published.board, flushFailed: published.flushFailed, stagingLeft: staged.removeStaging())
    }
    #expect(copied.renamed)
    #expect(copied.board == URL(filePath: "\(copyAfter)/Copy.tack") && copied.flushFailed == nil && copied.stagingLeft == nil)
    #expect(try listing(copyAfter) == ["Copy.tack"])
    #expect(try BoardFolder.open(at: copied.board).read() == added.board)

    let saveBefore = fixture.folder.path("Save Before"), saveAfter = fixture.folder.path("Save After")
    try #require(mkdir(saveBefore, 0o755) == 0)
    let saved = try BoardDestination.with(URL(filePath: "\(saveBefore)/Saved.tack")) { (destination) throws(DraftStoreError) in
        let inode = try draft.recordMove(to: destination)
        let renamed = rename(saveBefore, saveAfter) == 0
        let published = try draft.publishMove(to: destination, inode: inode)
        return (inode: inode, renamed: renamed, board: published.board, flushFailed: published.flushFailed)
    }
    #expect(saved.renamed)
    #expect(saved.board == "\(saveAfter)/Saved.tack" && saved.flushFailed == nil)
    #expect(try listing(saveAfter) == ["Saved.tack"])
    #expect(try BoardFolder.open(at: URL(filePath: saved.board)).read() == added.board)
    #expect(try draft.readRecord().state == .moving(
        board: saved.inode, drop: .init(round: added.round.id, base: Revision(0)), destination: saved.board))
    #expect(draft.forget(move: saved.inode, to: saved.board) == nil)
    #expect(!FileManager.default.fileExists(atPath: draft.folder.filePath))
}

@Test("A new whose working folder cannot be opened once made, or whose images folder cannot be looked up once made, reports that error and leaves nothing beside the board's path; each failure is simulated once")
func stageFailurePreservesFirstErrorAndCleansOwnedDirectories() throws {
    for (call, injected) in [(StageCall.openStage, EMFILE), (StageCall.statImages, EIO)] {
        let folder = try TemporaryFolder()
        let parent = folder.path("parent")
        try #require(mkdir(parent, 0o755) == 0)
        var calls = 0
        var listed: [String] = []
        var listingFailed = false
        let result = Result { () throws(TackError) in
            _ = try BoardFolder.stage(at: URL(filePath: "\(parent)/b.tack")) { asked in
                guard asked == call else { return nil }
                calls += 1
                do { listed = try listing(parent) } catch { listingFailed = true }
                return injected
            }
        }
        #expect(calls == 1 && !listingFailed, "\(call)")
        try #require(listed.count == 1 && listed[0].hasPrefix(".tack-") && listed[0].hasSuffix(".creating"), "\(call): \(listed)")
        let expected: TackError = switch call {
        case .openStage: .io(operation: "create a board in", path: parent, errno: EMFILE)
        case .statImages: .io(operation: "create", path: "\(parent)/\(listed[0])/images", errno: EIO)
        }
        #expect(throws: expected, "\(call)") { try result.get() }
        #expect(try listing(parent) == [], "\(call)")
    }
}

/// A draft holding one drop of three images, each of its own shade.
private func threeImageDraft(_ fixture: DraftFixture) throws -> (draft: Draft, board: Board) {
    let made = try fixture.store.createDraft(
        [try fixture.image("one.png", shade: 10), try fixture.image("two.png", shade: 120), try fixture.image("three.png", shade: 230)])
    return (made.draft, made.added.board)
}

@Test("A Save As of a three-image board whose destination's folder is renamed after the copy is built lands once, whole, at the folder's new path, and gives that path")
func copySamplesParentAfterValidation() throws {
    let fixture = try DraftFixture()
    let (draft, board) = try threeImageDraft(fixture)
    let source = draft.boardURL.filePath
    let sourceImages = try listing("\(source)/images")
    let before = fixture.folder.path("Before"), after = fixture.folder.path("After")
    try #require(mkdir(before, 0o755) == 0)
    let copied = try BoardDestination.with(URL(filePath: "\(before)/Copy.tack")) { (destination) throws(DraftStoreError) in
        let staged = try StagedCopy(of: CopySource(draft.boardURL), in: destination)
        let renamed = rename(before, after) == 0
        let published = try staged.publish(outside: fixture.store)
        return (renamed: renamed, board: published.board, flushFailed: published.flushFailed, stagingLeft: staged.removeStaging())
    }
    #expect(copied.renamed)
    #expect(copied.board == URL(filePath: "\(after)/Copy.tack") && copied.flushFailed == nil && copied.stagingLeft == nil)
    #expect(try listing(after) == ["Copy.tack"])
    #expect(try BoardFolder.open(at: copied.board).read() == board)
    #expect(try listing("\(after)/Copy.tack/images") == sourceImages)
    for name in sourceImages {
        #expect(try fileBytes("\(after)/Copy.tack/images/\(name)") == fileBytes("\(source)/images/\(name)"), "\(name)")
    }
}

@Test("A Save As whose staged copy has only its last image, by name, edited in place after the copy was checked is refused before its rename, and nothing reaches the destination")
func saveAsRefusesAnInPlaceEditOfTheLastStagedImage() throws {
    let fixture = try DraftFixture()
    let (draft, _) = try threeImageDraft(fixture)
    let source = draft.boardURL.filePath
    let sourceBytes = try listing("\(source)/images").map { try fileBytes("\(source)/images/\($0)") }
    let destination = fixture.folder.path("Copy.tack")
    let attempt = try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: CopySource(draft.boardURL), in: target)
        let last = staged.imageFiles.keys.sorted().last ?? ""
        let path = "\(staged.boardPath)/images/\(last)"
        var info = stat()
        let edited = Darwin.open(path, O_WRONLY | O_CLOEXEC)
        let wrote = edited >= 0 && pwrite(edited, "edited", 6, 0) == 6
        if edited >= 0 { close(edited) }
        let sameFile = lstat(path, &info) == 0 && UInt64(info.st_ino) == staged.imageFiles[last]
        let result = Result { () throws(DraftStoreError) in _ = try staged.publish(outside: fixture.store) }
        return (last: last, wrote: wrote, sameFile: sameFile, boardPath: staged.boardPath, result: result)
    }
    #expect(!attempt.last.isEmpty && attempt.wrote && attempt.sameFile)
    #expect(throws: DraftStoreError.copyRefused(path: attempt.boardPath, .copyDiffers)) { try attempt.result.get() }
    #expect(!FileManager.default.fileExists(atPath: destination))
    #expect(try listing("\(source)/images").map { try fileBytes("\(source)/images/\($0)") } == sourceBytes)
}

private struct ReuseReceipt: Decodable {
    struct Panel: Decodable {
        let image: String
    }

    let revision: UInt64
    let panels: [Panel]
}

/// What a case puts at a stored image's name, or in place of the images folder, before the same
/// image is added again; and what that add must give.
private struct ReuseCase {
    let label: String
    /// Changes the board, given the folder, the stored image's path and its bytes; gives a check of
    /// the conflicting object for after the add.
    let plant: (TemporaryFolder, String, Data) throws -> (() throws -> Bool)
    /// The add's stderr for a refusal, given the stored image's path and the board's path; nil when the add must land.
    let refusal: ((String, String) -> String)?
}

@Test("An add of an image already stored reuses the file at its name only when that file, opened without following a link or waiting on a pipe, is a readable regular file whose bytes hash to the digest; otherwise it is refused before any round is written, the entry stays as it was, and the next add takes the lock")
func reusedImageRequiresVerifiedBytes() throws {
    let kept: (TemporaryFolder, String, Data) throws -> (() throws -> Bool) = { _, stored, bytes in { try fileBytes(stored) == bytes } }
    let cases: [ReuseCase] = [
        ReuseCase(label: "exact good reuse", plant: kept, refusal: nil),
        ReuseCase(label: "removed before the add", plant: { _, stored, bytes in
            try #require(unlink(stored) == 0)
            return { try fileBytes(stored) == bytes }
        }, refusal: nil),
        ReuseCase(label: "dangling link", plant: { _, stored, _ in
            try #require(unlink(stored) == 0 && symlink("missing.png", stored) == 0)
            return { try FileManager.default.destinationOfSymbolicLink(atPath: stored) == "missing.png" }
        }, refusal: { stored, _ in errorLine("io", "store \(stored): Too many levels of symbolic links") }),
        ReuseCase(label: "live link to the same bytes", plant: { folder, stored, bytes in
            try bytes.write(to: folder.url.appending(path: "elsewhere.png"))
            try #require(unlink(stored) == 0 && symlink(folder.path("elsewhere.png"), stored) == 0)
            return {
                try FileManager.default.destinationOfSymbolicLink(atPath: stored) == folder.path("elsewhere.png")
                    && fileBytes(folder.path("elsewhere.png")) == bytes
            }
        }, refusal: { stored, _ in errorLine("io", "store \(stored): Too many levels of symbolic links") }),
        ReuseCase(label: "empty folder", plant: { _, stored, _ in
            try #require(unlink(stored) == 0 && mkdir(stored, 0o755) == 0)
            return { try listing(stored) == [] }
        }, refusal: { stored, _ in errorLine("io", "store \(stored): File exists") }),
        ReuseCase(label: "unreadable file", plant: { _, stored, bytes in
            try #require(chmod(stored, 0) == 0)
            return {
                let restored = chmod(stored, 0o644) == 0
                return try restored && fileBytes(stored) == bytes
            }
        }, refusal: { stored, _ in errorLine("io", "store \(stored): Permission denied") }),
        ReuseCase(label: "FIFO without a writer", plant: { _, stored, _ in
            try #require(unlink(stored) == 0 && mkfifo(stored, 0o644) == 0)
            return {
                var info = stat()
                return lstat(stored, &info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO
            }
        }, refusal: { stored, _ in errorLine("io", "store \(stored): File exists") }),
        ReuseCase(label: "same-size other bytes", plant: { _, stored, bytes in
            var other = bytes
            other[other.count - 1] ^= 0xff
            try other.write(to: URL(filePath: stored))
            return { try fileBytes(stored) == other }
        }, refusal: { stored, _ in errorLine("io", "store \(stored): File exists") }),
        ReuseCase(label: "images folder redirected by a link", plant: { folder, _, _ in
            let images = folder.path("b.tack/images")
            try #require(rename(images, folder.path("aside")) == 0 && symlink(folder.path("aside"), images) == 0)
            let before = try listing(folder.path("aside"))
            return { try listing(folder.path("aside")) == before }
        }, refusal: { _, board in errorLine("io", "open \(board)/images: Not a directory") }),
    ]
    for reuse in cases {
        let folder = try TemporaryFolder()
        try writeImage(folder.path("a.png"), width: 9, height: 7, shade: 40)
        try writeImage(folder.path("b.png"), width: 7, height: 9, shade: 200)
        try #require(try tack("new", "b.tack", in: folder).status == 0, "\(reuse.label)")
        let first = try tack("add", "b.tack", "a.png", in: folder)
        let stored = try #require(try first.output(ReuseReceipt.self).panels.first?.image, "\(reuse.label)")
        let board = folder.path("b.tack")
        let bytes = try fileBytes(stored)
        let boardBefore = try fileBytes("\(board)/board.json")
        let unchanged = try reuse.plant(folder, stored, bytes)

        let again = try startTack(["add", "b.tack", "a.png"], in: folder).finish(limit: .seconds(20))
        if let refusal = reuse.refusal {
            #expect(again == CommandResult(status: 1, stdout: "", stderr: refusal(stored, board)), "\(reuse.label)")
            #expect(try fileBytes("\(board)/board.json") == boardBefore, "\(reuse.label)")
        } else {
            #expect(again.status == 0, "\(reuse.label): \(again.stderr)")
            let receipt = try again.output(ReuseReceipt.self)
            #expect(receipt.revision == 2 && receipt.panels.map(\.image) == [stored], "\(reuse.label)")
        }
        #expect(try unchanged(), "\(reuse.label): the entry at the stored image's name changed")
        if reuse.label == "images folder redirected by a link" {
            try Data(noteBatch(1).utf8).write(to: URL(filePath: folder.path("mark.json")))
            let linked = CommandResult(status: 1, stdout: "", stderr: errorLine("io", "open \(board)/images: Not a directory"))
            #expect(try tack("mark", "b.tack", "mark.json", in: folder) == CommandResult(
                status: 1, stdout: "", stderr: errorLine("io", "open \(board)/images: Not a directory. Check the path and read permissions, including the board's images folder.")))
            #expect(try tack("export", "b.tack", "--width", "10", "out.png", in: folder) == linked)
            #expect(try fileBytes("\(board)/board.json") == boardBefore && !FileManager.default.fileExists(atPath: folder.path("out.png")))
        }
        // The lock is free again: an add of another image lands, unless the images folder is a link.
        if reuse.label != "images folder redirected by a link" {
            let next = try startTack(["add", "b.tack", "b.png"], in: folder).finish(limit: .seconds(20))
            #expect(next.status == 0, "\(reuse.label): \(next.stderr)")
        }
    }

    // A conflicting entry removed after a refused add leaves the name free: the next add stores the image again.
    let cleared = try TemporaryFolder()
    try writeImage(cleared.path("a.png"), width: 9, height: 7, shade: 40)
    try #require(try tack("new", "b.tack", in: cleared).status == 0)
    let stored = try #require(try tack("add", "b.tack", "a.png", in: cleared).output(ReuseReceipt.self).panels.first?.image)
    let bytes = try fileBytes(stored)
    var other = bytes
    other[other.count - 1] ^= 0xff
    try other.write(to: URL(filePath: stored))
    let refused = try startTack(["add", "b.tack", "a.png"], in: cleared).finish(limit: .seconds(20))
    #expect(refused == CommandResult(status: 1, stdout: "", stderr: errorLine("io", "store \(stored): File exists")))
    try #require(unlink(stored) == 0)
    let restored = try startTack(["add", "b.tack", "a.png"], in: cleared).finish(limit: .seconds(20))
    #expect(try restored.output(ReuseReceipt.self).revision == 2)
    #expect(try fileBytes(stored) == bytes)

    // One add naming one image twice, and an add through another name for the board, reuse the image it stores.
    let folder = try TemporaryFolder()
    try writeImage(folder.path("c.png"), width: 5, height: 6, shade: 90)
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try #require(symlink(folder.path("b.tack"), folder.path("alias.tack")) == 0)
    let twice = try tack("add", "b.tack", "c.png", "c.png", in: folder)
    let images = try twice.output(ReuseReceipt.self).panels.map(\.image)
    #expect(images.count == 2 && images[0] == images[1])
    #expect(try listing(folder.path("b.tack/images")).count == 1)
    let aliased = try tack("add", "alias.tack", "c.png", in: folder)
    #expect(try aliased.output(ReuseReceipt.self).revision == 2)
    #expect(try listing(folder.path("b.tack/images")).count == 1)
}

private let lastRevision: UInt64 = 9_223_372_036_854_775_807

/// b.tack holding a.png, 100 by 100, as its one round, with board.json then written at `revision`;
/// beside it b.png, another image, and junk.png, which is not one.
private func boardAtRevision(_ revision: UInt64) throws -> (folder: TemporaryFolder, board: String) {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 100, height: 100, shade: 30)
    try writeImage(folder.path("b.png"), width: 100, height: 100, shade: 220)
    try Data("not an image".utf8).write(to: URL(filePath: folder.path("junk.png")))
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try #require(try tack("add", "b.tack", "a.png", in: folder).status == 0)
    let board = folder.path("b.tack")
    let read = try BoardFolder.open(at: URL(filePath: board)).read()
    try BoardFile.encode(Board(revision: Revision(revision), rounds: read.rounds, marks: read.marks))
        .write(to: URL(filePath: "\(board)/board.json"))
    return (folder, board)
}

/// A batch at `revision` of one op of kind `op` creating a note on the board.
private func noteBatch(_ revision: UInt64, op: String = "create") -> String {
    #"{"revision":\#(revision),"ops":[{"op":"\#(op)","id":"m-00000000-0000-4000-8000-000000000001","type":"note","on":"board","at":[5,8],"text":"Hi","width":80,"size":16}]}"#
}

/// board.json's bytes, and the names in images/ and thumbnails/v1/.
private func boardState(_ board: String) throws -> [String] {
    [String(decoding: try fileBytes("\(board)/board.json"), as: UTF8.self)]
        + (try listing("\(board)/images")) + ["|"] + (try listing("\(board)/thumbnails/v1"))
}

@Test("An add or a mark on a board at revision 9223372036854775807 is refused with revision-exhausted after the board's own checks and every earlier failure, and changes no file; a board one below takes one more change")
func addAndMarkRefuseExhaustedRevision() throws {
    let (folder, board) = try boardAtRevision(lastRevision)
    let before = try boardState(board)
    let exhausted = CommandResult(status: 1, stdout: "", stderr: errorLine(
        "revision-exhausted", "\(board) is at the last revision, 9223372036854775807, and takes no more changes"))
    let batchFile = folder.path("mark.json")
    #expect(try tack("list", "b.tack", in: folder).status == 0)

    #expect(try tack("add", "b.tack", "b.png", in: folder) == exhausted)
    #expect(try boardState(board) == before)
    try Data(noteBatch(lastRevision).utf8).write(to: URL(filePath: batchFile))
    #expect(try tack("mark", "b.tack", "mark.json", in: folder) == CommandResult(
        status: 1, stdout: "", stderr: errorLine("revision-exhausted",
            "\(board) is at the last revision, 9223372036854775807, and takes no more changes. Create a separate board with tack new <board.tack>.")))
    #expect(try boardState(board) == before)

    // Earlier failures come first.
    #expect(try tack("add", "b.tack", "junk.png", in: folder)
        == CommandResult(status: 1, stdout: "", stderr: errorLine("not-an-image", "\(folder.path("junk.png")) is not an image")))
    try Data(noteBatch(lastRevision - 1).utf8).write(to: URL(filePath: batchFile))
    #expect(try tack("mark", "b.tack", "mark.json", in: folder) == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "revision-conflict", "\(batchFile) at .revision: expected 9223372036854775806, board has revision 9223372036854775807. Run tack list '\(board)' and rebuild the batch.")))
    try Data(noteBatch(lastRevision, op: "paint").utf8).write(to: URL(filePath: batchFile))
    #expect(try tack("mark", "b.tack", "mark.json", in: folder) == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "invalid-marks", "\(batchFile) at .ops[0].op: expected create, replace or delete, found \"paint\". Use create, replace or delete.")))
    #expect(try boardState(board) == before)

    // An add of a round the board has already is given that round back.
    let held = try BoardFolder.open(at: URL(filePath: board))
    let existing = try #require(try held.read().rounds.first)
    let root = Darwin.open(board, O_SEARCH | O_CLOEXEC)
    try #require(root >= 0)
    defer { close(root) }
    let replay = try tack { () throws(TackError) in
        try held.addRound(
            [ImportRequest(source: URL(filePath: folder.path("a.png")), label: nil)], columns: ColumnCount(1)!,
            id: existing.id, to: .sheet(.only), in: root, recording: nil)
    }
    #expect(replay.round == existing && replay.board.revision == Revision(lastRevision))
    #expect(try boardState(board) == before)

    // One below the last: one add, and separately one mark, land at the last revision, which reads back.
    for change in ["add", "mark"] {
        let (below, belowBoard) = try boardAtRevision(lastRevision - 1)
        try Data(noteBatch(lastRevision - 1).utf8).write(to: URL(filePath: below.path("mark.json")))
        let landed = change == "add" ? try tack("add", "b.tack", "b.png", in: below) : try tack("mark", "b.tack", "mark.json", in: below)
        #expect(landed.status == 0, "\(change): \(landed.stderr)")
        #expect(try BoardFolder.open(at: URL(filePath: belowBoard)).read().revision == Revision(lastRevision), "\(change)")
        #expect(try tack("list", "b.tack", in: below).status == 0, "\(change)")
        #expect(try tack("add", "b.tack", "b.png", in: below) == CommandResult(status: 1, stdout: "", stderr: errorLine(
            "revision-exhausted", "\(belowBoard) is at the last revision, 9223372036854775807, and takes no more changes")), "\(change)")
    }
}

@Test("An add or a mark whose board reaches revision 9223372036854775807 between the board's first read and its read under the lock is refused with revision-exhausted, and board.json keeps the other writer's bytes; the image the add stored before the lock is removed unless board.json names it")
func addAndMarkRefuseRevisionReachedUnderTheLock() throws {
    let (folder, board) = try boardAtRevision(lastRevision - 1)
    let batchFile = folder.path("mark.json")
    try Data(noteBatch(lastRevision).utf8).write(to: URL(filePath: batchFile))
    let held = try BoardFolder.open(at: URL(filePath: board))
    let read = try held.read()
    let atLast = BoardFile.encode(Board(revision: Revision(lastRevision), rounds: read.rounds, marks: read.marks))
    let marked = Result { () throws(TackError) in
        let batch = try MarkBatch.read(.file(URL(filePath: batchFile)))
        try held.withHeldBoard { holding, first throws(TackError) in
            guard first.revision == Revision(lastRevision - 1), (try? atLast.write(to: URL(filePath: held.boardFile))) != nil else {
                Issue.record("the board did not start one below the last revision, or the other writer could not write")
                return
            }
            _ = try held.rewriteBoard(in: holding.root) { current throws(TackError) in try batch.apply(to: current, at: held.path).board }
        }
    }
    #expect(throws: TackError.revisionExhausted(board: board)) { try marked.get() }
    #expect(try fileBytes(held.boardFile) == atLast)

    // The add stores its image, then waits for the lock this holds while board.json reaches the last revision.
    let (addFolder, addBoard) = try boardAtRevision(lastRevision - 1)
    let images = "\(addBoard)/images"
    let imagesBefore = try listing(images)
    let addHeld = try BoardFolder.open(at: URL(filePath: addBoard))
    let addRead = try addHeld.read()
    let addAtLast = BoardFile.encode(Board(revision: Revision(lastRevision), rounds: addRead.rounds, marks: addRead.marks))
    let (started, wrote) = try addHeld.withExclusiveLock { () throws(TackError) in
        let add = Result { try startTack(["add", "b.tack", "b.png"], in: addFolder) }
        // Bounded, and long enough for a loaded machine to start the add.
        let deadline = ContinuousClock.now + .seconds(60)
        while ((try? listing(images)) ?? []).filter({ !$0.hasPrefix(".") }).count <= imagesBefore.count, ContinuousClock.now < deadline {
            usleep(1000)
        }
        return (add, (try? addAtLast.write(to: URL(filePath: addHeld.boardFile))) != nil)
    }
    let added = try started.get().finish()
    #expect(wrote)
    #expect(added == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "revision-exhausted", "\(addBoard) is at the last revision, 9223372036854775807, and takes no more changes")))
    #expect(try fileBytes(addHeld.boardFile) == addAtLast)
    #expect(try listing(images) == imagesBefore)

    // The same race with board.json naming the add's image, as another add that stored it first would.
    let (namedFolder, namedBoard) = try boardAtRevision(lastRevision - 1)
    let namedImages = "\(namedBoard)/images"
    let namedHeld = try BoardFolder.open(at: URL(filePath: namedBoard))
    let namedRead = try namedHeld.read()
    let digest = SHA256.hash(data: try fileBytes(namedFolder.path("b.png"))).map { String(format: "%02x", $0) }.joined()
    let imageDigest = try #require(ImageDigest(rawValue: digest))
    let ref = try #require(ImageRef(digest: imageDigest, fileExtension: "png"))
    let columns = try #require(ColumnCount(1))
    let size = try #require(PixelSize(width: 100, height: 100))
    let other = try #require(Round(id: .generate(), columns: columns, panels: [Panel(id: .generate(), label: nil, image: ref, size: size)]))
    let namingAtLast = BoardFile.encode(Board(revision: Revision(lastRevision), rounds: namedRead.rounds + [other], marks: namedRead.marks))
    let namedBefore = try listing(namedImages)
    let (namedStarted, namedWrote) = try namedHeld.withExclusiveLock { () throws(TackError) in
        let add = Result { try startTack(["add", "b.tack", "b.png"], in: namedFolder) }
        let deadline = ContinuousClock.now + .seconds(60)
        while ((try? listing(namedImages)) ?? []).filter({ !$0.hasPrefix(".") }).count <= namedBefore.count, ContinuousClock.now < deadline {
            usleep(1000)
        }
        return (add, (try? namingAtLast.write(to: URL(filePath: namedHeld.boardFile))) != nil)
    }
    let namedAdded = try namedStarted.get().finish()
    #expect(namedWrote)
    #expect(namedAdded == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "revision-exhausted", "\(namedBoard) is at the last revision, 9223372036854775807, and takes no more changes")))
    #expect(try listing(namedImages) == (namedBefore + ["\(digest).png"]).sorted())
    #expect(try BoardFolder.open(at: URL(filePath: namedBoard)).read().revision == Revision(lastRevision))
}


@Test("An export given two selectors, the same one twice or both in either order, exits 2 with a usage error naming both as written, in order, each with the argument after it, and writes no PNG")
func exportNamesConflictingSelectors() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 100, height: 100, shade: 70)
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try #require(try tack("add", "b.tack", "a.png", in: folder).status == 0)
    let id = try #require(try tack("list", "b.tack", in: folder).output(ListOutput.self).rounds.first?.panels.first?.id)
    let conflicts: [(arguments: [String], message: String)] = [
        (["--width", "100", "--width", "200"], #"export takes one of --width N and --panel ID, got "--width 100" and "--width 200""#),
        (["--panel", id, "--panel", id], "export takes one of --width N and --panel ID, got \"--panel \(id)\" and \"--panel \(id)\""),
        (["--width", "100", "--panel", id], "export takes one of --width N and --panel ID, got \"--width 100\" and \"--panel \(id)\""),
        (["--panel", id, "--width", "100"], "export takes one of --width N and --panel ID, got \"--panel \(id)\" and \"--width 100\""),
        // The second selector is refused before its value is read.
        (["--width", "100", "--width", "0"], #"export takes one of --width N and --panel ID, got "--width 100" and "--width 0""#),
        (["--no-marks", "--width", "100", "--no-marks", "--panel", "p-x"], #"export takes one of --width N and --panel ID, got "--width 100" and "--panel p-x""#),
    ]
    for conflict in conflicts {
        let result = try tack(["export", "b.tack"] + conflict.arguments + ["out.png"], in: folder)
        #expect(result == CommandResult(status: 2, stdout: "", stderr: errorLine("usage", conflict.message + ". Keep only one selector.")), "\(conflict.arguments)")
        #expect(!FileManager.default.fileExists(atPath: folder.path("out.png")), "\(conflict.arguments)")
    }
    // A selector last on the line, after another, is named alone.
    #expect(try tack("export", "b.tack", "out.png", "--width", "100", "--width", in: folder) == CommandResult(
        status: 2, stdout: "", stderr: errorLine("usage", #"export takes one of --width N and --panel ID, got "--width 100" and "--width". Keep only one selector."#)))
    // One selector with --no-marks twice and -- before the output still exports.
    let exported = try tack("export", "b.tack", "--no-marks", "--width", "50", "--no-marks", "--", "out.png", in: folder)
    #expect(exported.status == 0 && exported.stderr == "", "\(exported.stderr)")
    #expect(FileManager.default.fileExists(atPath: folder.path("out.png")))
    #expect(try tack("export", "b.tack", "--width", "x", "other.png", in: folder) == CommandResult(
        status: 2, stdout: "", stderr: errorLine("usage", #"--width takes a whole number from 1 to 65536, got "x". Use a width such as --width 1200."#)))
}

@Test("An add given -c more than once uses the last, wherever the options sit among the images, and refuses a bad value in any of them")
func lastColumnOptionWins() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 40, height: 30, shade: 10)
    try writeImage(folder.path("b.png"), width: 30, height: 40, shade: 200)
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    #expect(try tack("add", "b.tack", "-c", "1", "-c", "2", "a.png", "b.png", in: folder).status == 0)
    #expect(try tack("add", "b.tack", "-c", "2", "a.png", "-c", "1", "b.png", in: folder).status == 0)
    let listed = try tack("list", "b.tack", in: folder).output(ListOutput.self)
    #expect(listed.revision == 2 && listed.rounds.map(\.columns) == [2, 1])
    for arguments in [["-c", "2", "-c", "0"], ["-c", "0", "-c", "2"]] {
        #expect(try tack(["add", "b.tack"] + arguments + ["a.png"], in: folder) == CommandResult(
            status: 2, stdout: "", stderr: errorLine("usage", #"-c takes a whole number of at least 1, got "0". Use -c 1 for one column."#)), "\(arguments)")
    }
    #expect(try tack("list", "b.tack", in: folder).output(ListOutput.self).revision == 2)
}

@Test("A command that succeeds prints one JSON document on stdout and nothing on stderr and exits 0; one that fails prints nothing on stdout and one line of JSON on stderr, and exits 1, or 2 for a command line that matches no command")
func commandStreamsMatchExitStatus() throws {
    let folder = try TemporaryFolder()
    let made = try tack("new", "b.tack", in: folder)
    #expect(made.status == 0 && made.stderr == "")
    #expect(try JSONSerialization.jsonObject(with: Data(made.stdout.utf8)) as? NSDictionary
        == ["board": folder.path("b.tack"), "revision": 0] as NSDictionary)
    #expect(try tack("list", "missing.tack", in: folder) == CommandResult(
        status: 1, stdout: "", stderr: errorLine("board-not-found", "no board at \(folder.path("missing.tack"))")))
    #expect(try tack([], in: folder) == CommandResult(
        status: 2, stdout: "", stderr: errorLine("usage", "usage: tack new|add|list|comments|mark|edit|wait|done|open|export <board.tack> ... Start with tack list <board.tack>.")))
}
