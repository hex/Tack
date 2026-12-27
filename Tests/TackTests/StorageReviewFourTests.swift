import Darwin
import Foundation
@testable import TackCore
import Testing

// Guard tests for the storage of temporary boards: Save, recovery after a crash, Save As, directory
// reads, boards on other volumes and extra files in a draft or board folder.

/// Volumes these tests copy and save to, each a disk image attached for the run and named by an
/// environment variable: an APFS volume other than the one the temporary folders are on, an MS-DOS
/// (FAT32) and an ExFAT volume, as a USB stick is formatted, and a Mac OS Extended volume. A test that
/// needs one is off without it.
private let otherAPFS = ProcessInfo.processInfo.environment["TACK_R4_APFS"]
private let fatVolume = ProcessInfo.processInfo.environment["TACK_R4_FAT"]
private let exfatVolume = ProcessInfo.processInfo.environment["TACK_R4_EXFAT"]
private let hfsVolume = ProcessInfo.processInfo.environment["TACK_R4_HFS"]

/// The name of a record temporary a crash left: a draft writes its record as
/// .draft.json.<uuid>.tmp and renames it to draft.json.
private let strayRecord = ".draft.json.30000000-0000-4000-8000-000000000003.tmp"

/// The name of a board creation folder a crash left: a draft builds its board as
/// .Untitled.tack.<uuid>.creating and renames it to Untitled.tack.
private let strayCreation = ".Untitled.tack.80000000-0000-4000-8000-000000000008.creating"

/// A draft at revision 2 in `fixture`'s store: a first round of a.png and b.png, then a round of c.png.
private func twoRoundDraft(_ fixture: DraftFixture) throws -> Draft {
    let (draft, _) = try fixture.store.createDraft([try fixture.image("a.png", shade: 1), try fixture.image("b.png", shade: 2)])
    _ = try draft.appendRound([try fixture.image("c.png", width: 4, height: 4, shade: 3)], as: .generate())
    return draft
}

/// Makes a board creation folder in the folder at `folder` as a crash while a draft built its board
/// leaves it: an empty images folder and an empty board's board.json.
private func plantCreation(in folder: String) throws {
    try #require(mkdir("\(folder)/\(strayCreation)", 0o755) == 0)
    try #require(mkdir("\(folder)/\(strayCreation)/images", 0o755) == 0)
    try BoardFile.encode(.empty).write(to: URL(filePath: "\(folder)/\(strayCreation)/board.json"))
}

@Test("review4: a save after a Trash check has listed the draft's folder moves the board, Finder's files in it included, and removes the folder")
func review4SaveAfterListingMovesBoardWithExtras() throws {
    let fixture = try DraftFixture()
    let destination = fixture.folder.path("Saved.tack")
    let (saved, inode, folder) = try { () throws -> (DraftSaved, ino_t, String) in
        let draft = try twoRoundDraft(fixture)
        let board = draft.boardURL.filePath
        try Data("finder".utf8).write(to: URL(filePath: "\(board)/.DS_Store"))
        try Data("finder".utf8).write(to: URL(filePath: "\(board)/images/.DS_Store"))
        var info = stat()
        try #require(stat(board, &info) == 0)
        // The closure stands in for the Trash and moves nothing: Trash is only asked, which lists the folder.
        #expect(try draft.withFolderToTrash { $0.filePath } == draft.folder.filePath)
        return (try draft.move(to: URL(filePath: destination)), info.st_ino, draft.folder.filePath)
    }()
    #expect(saved == DraftSaved(board: URL(filePath: destination), folderLeft: nil))
    #expect(!FileManager.default.fileExists(atPath: folder))
    var moved = stat()
    #expect(stat(destination, &moved) == 0 && moved.st_ino == inode)
    #expect(try listing(destination) == [".DS_Store", "board.json", "images", "thumbnails"])
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read().revision == Revision(2))
    #expect(try fixture.store.recoverableDrafts() == [])
}

@Test("review4: a save whose draft folder holds a record temporary a crash left, which Trash takes as the draft's own, removes the draft's folder, and recovery then finds nothing")
func review4SaveRemovesFolderHoldingItsOwnRecordTemporary() throws {
    let fixture = try DraftFixture()
    let destination = fixture.folder.path("Saved.tack")
    let (saved, folder) = try { () throws -> (DraftSaved, String) in
        let draft = try twoRoundDraft(fixture)
        // A whole record, as a crash between its write and its rename leaves it.
        try draft.readRecord().encoded().write(to: draft.folder.appending(path: strayRecord))
        #expect(try draft.withFolderToTrash { $0.filePath } == draft.folder.filePath)
        return (try draft.move(to: URL(filePath: destination)), draft.folder.filePath)
    }()
    #expect(saved == DraftSaved(board: URL(filePath: destination), folderLeft: nil))
    #expect(!FileManager.default.fileExists(atPath: folder))
    let found = try fixture.store.recoverableDrafts()
    #expect(found == [])
    // A second scan finds what the first found: nothing settles the folder in between.
    #expect(try fixture.store.recoverableDrafts() == found)
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read().revision == Revision(2))
}

@Test("review4: a save whose draft folder holds a board creation folder a crash left, which Trash takes as the draft's own, removes it with the draft's folder, when saved and when recovery settles a save stopped after its rename; one holding a file the draft did not make stays, named, with its bytes")
func review4SaveCleansCreationRemnant() throws {
    let fixture = try DraftFixture()
    let direct = fixture.folder.path("Direct.tack")
    let directFolder = try { () throws -> String in
        let draft = try twoRoundDraft(fixture)
        try plantCreation(in: draft.folder.filePath)
        #expect(try draft.withFolderToTrash { $0.filePath } == draft.folder.filePath)
        #expect(try draft.move(to: URL(filePath: direct)) == DraftSaved(board: URL(filePath: direct), folderLeft: nil))
        return draft.folder.filePath
    }()
    #expect(!FileManager.default.fileExists(atPath: directFolder))
    #expect(try BoardFolder.open(at: URL(filePath: direct)).read().revision == Revision(2))

    // A save stopped after its rename, before it removed the draft's folder: recovery finishes it.
    let settled = fixture.folder.path("Settled.tack")
    let (settledID, settledFolder) = try { () throws -> (DraftID, String) in
        let draft = try twoRoundDraft(fixture)
        try plantCreation(in: draft.folder.filePath)
        try BoardDestination.with(URL(filePath: settled)) { (target) throws(DraftStoreError) in
            let inode = try draft.recordMove(to: target)
            try draft.publishMove(to: target, inode: inode)
        }
        return (draft.id, draft.folder.filePath)
    }()
    #expect(try fixture.store.recoverableDrafts() == [FoundDraft(name: settledID.rawValue, state: .saved(board: settled, folderLeft: nil))])
    #expect(!FileManager.default.fileExists(atPath: settledFolder))
    #expect(try fixture.store.recoverableDrafts() == [])
    #expect(try BoardFolder.open(at: URL(filePath: settled)).read().revision == Revision(2))

    let kept = fixture.folder.path("Kept.tack")
    let draft = try twoRoundDraft(fixture)
    let folder = draft.folder.filePath
    try plantCreation(in: folder)
    try Data("foreign".utf8).write(to: URL(filePath: "\(folder)/\(strayCreation)/foreign"))
    let manifest = try fileBytes("\(folder)/\(strayCreation)/board.json")
    #expect(try draft.move(to: URL(filePath: kept)) == DraftSaved(board: URL(filePath: kept), folderLeft: .unknownEntries([strayCreation])))
    #expect(try listing(folder) == [strayCreation, "draft.json"])
    #expect(try listing("\(folder)/\(strayCreation)") == ["board.json", "foreign", "images"])
    #expect(try listing("\(folder)/\(strayCreation)/images") == [])
    #expect(try fileBytes("\(folder)/\(strayCreation)/foreign") == Data("foreign".utf8))
    #expect(try fileBytes("\(folder)/\(strayCreation)/board.json") == manifest)
}

@Test("review4: recovery after a crash in a first drop before its record was in place finds nothing added, in an empty draft folder and in one holding only the record's temporary, changes neither, and Trash takes each whole")
func review4RecoveryOfFirstDropStoppedBeforeItsRecord() throws {
    let fixture = try DraftFixture()
    let empty = "10000000-0000-4000-8000-000000000001"
    let temporaryOnly = "20000000-0000-4000-8000-000000000002"
    let temporary = ".draft.json.40000000-0000-4000-8000-000000000004.tmp"
    try #require(mkdir(fixture.root, 0o700) == 0)
    try #require(mkdir("\(fixture.root)/\(empty)", 0o700) == 0)
    try #require(mkdir("\(fixture.root)/\(temporaryOnly)", 0o700) == 0)
    let record = DraftRecord(
        id: try #require(DraftID(rawValue: temporaryOnly)), created: Date(timeIntervalSince1970: 1_700_000_000), state: .reserved
    ).encoded()
    try record.write(to: URL(filePath: "\(fixture.root)/\(temporaryOnly)/\(temporary)"))

    let found = [FoundDraft(name: empty, state: .nothingAdded), FoundDraft(name: temporaryOnly, state: .nothingAdded)]
    #expect(try fixture.store.recoverableDrafts() == found)
    #expect(try fixture.store.recoverableDrafts() == found)
    #expect(try listing(fixture.root) == [empty, temporaryOnly])
    #expect(try listing("\(fixture.root)/\(empty)") == [])
    #expect(try listing("\(fixture.root)/\(temporaryOnly)") == [temporary])
    #expect(try fileBytes("\(fixture.root)/\(temporaryOnly)/\(temporary)") == record)

    // Opening is how a draft reaches the Trash. A private folder stands in for the Trash.
    let trash = fixture.folder.path("Trash")
    try #require(mkdir(trash, 0o700) == 0)
    for name in [empty, temporaryOnly] {
        var calls: [String] = []
        let draft = try fixture.store.openDraft(try #require(DraftID(rawValue: name)))
        let moved = try draft.withFolderToTrash { (url) -> String in
            calls.append(url.filePath)
            let target = "\(trash)/\(name)"
            #expect(rename(url.filePath, target) == 0)
            return target
        }
        #expect(calls == ["\(fixture.root)/\(name)"])
        #expect(moved == "\(trash)/\(name)")
    }
    #expect(try listing(trash) == [empty, temporaryOnly])
    #expect(try listing("\(trash)/\(empty)") == [])
    #expect(try listing("\(trash)/\(temporaryOnly)") == [temporary])
    #expect(try fileBytes("\(trash)/\(temporaryOnly)/\(temporary)") == record)
    #expect(try fixture.store.recoverableDrafts() == [])
}

@Test("review4: a draft a crash stopped after its board was made and before its record named the board is found with nothing added, and its Trash is refused for that board")
func review4RecoveryOfDraftStoppedBeforeItsRecordNamedItsBoard() throws {
    let fixture = try DraftFixture()
    let id = try { () throws -> DraftID in
        let draft = try fixture.store.reserveDraft()
        _ = try draft.createBoard()
        return draft.id
    }()
    #expect(try fixture.store.recoverableDrafts() == [FoundDraft(name: id.rawValue, state: .nothingAdded)])
    let reopened = try fixture.store.openDraft(id)
    #expect(throws: DraftStoreError.notADraft(folder: reopened.folder.filePath, .holdsMore([DraftStore.boardName]))) {
        try reopened.withFolderToTrash { $0 }
    }
}

@Test("review4: recovery lists the store from its start each time, with drafts added and removed between scans")
func review4RecoveryListsTheStoreEachTime() throws {
    let fixture = try DraftFixture()
    func released(_ name: String, shade: Int) throws -> (String, RoundID) {
        let made = try fixture.store.createDraft([try fixture.image(name, shade: shade)])
        return (made.draft.id.rawValue, made.added.round.id)
    }
    func found() throws -> [String: FoundState] {
        Dictionary(uniqueKeysWithValues: try fixture.store.recoverableDrafts().map { ($0.name, $0.state) })
    }
    let (first, firstRound) = try released("a.png", shade: 1)
    let (second, secondRound) = try released("b.png", shade: 2)
    let both: [String: FoundState] = [
        first: .recoverable(revision: Revision(1), lastDrop: .committed(firstRound)),
        second: .recoverable(revision: Revision(1), lastDrop: .committed(secondRound)),
    ]
    #expect(try found() == both)
    #expect(try found() == both)
    let (third, thirdRound) = try released("c.png", shade: 3)
    try FileManager.default.removeItem(atPath: "\(fixture.root)/\(first)")
    let later: [String: FoundState] = [
        second: .recoverable(revision: Revision(1), lastDrop: .committed(secondRound)),
        third: .recoverable(revision: Revision(1), lastDrop: .committed(thirdRound)),
    ]
    #expect(try found() == later)
    #expect(try found() == later)
}

@Test("review4: Trash reads the draft's folder again each time it is asked, seeing entries added and removed since it was last asked")
func review4TrashSeesEntriesChangedBetweenAsks() throws {
    let fixture = try DraftFixture()
    let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
    let folder = draft.folder.filePath
    #expect(try draft.withFolderToTrash { $0.filePath } == folder)
    try Data("x".utf8).write(to: URL(filePath: "\(folder)/.DS_Store"))
    #expect(throws: DraftStoreError.notADraft(folder: folder, .holdsMore([".DS_Store"]))) { try draft.withFolderToTrash { $0 } }
    try FileManager.default.removeItem(atPath: "\(folder)/.DS_Store")
    try Data("x".utf8).write(to: URL(filePath: "\(folder)/notes.txt"))
    #expect(throws: DraftStoreError.notADraft(folder: folder, .holdsMore(["notes.txt"]))) { try draft.withFolderToTrash { $0 } }
    try FileManager.default.removeItem(atPath: "\(folder)/notes.txt")
    #expect(try draft.withFolderToTrash { $0.filePath } == folder)
}

/// A draft folder without a record in a store of its own, holding what `plant` puts in it.
private struct RecordlessCase {
    let fixture: DraftFixture
    let id: DraftID
    var folder: String { fixture.store.folder(of: id).filePath }

    init(_ plant: (RecordlessCase) throws -> Void = { _ in }) throws {
        fixture = try DraftFixture()
        id = try #require(DraftID(rawValue: "50000000-0000-4000-8000-000000000005"))
        try #require(mkdir(fixture.root, 0o700) == 0)
        try #require(mkdir(fixture.store.folder(of: id).filePath, 0o700) == 0)
        try plant(self)
    }

    func path(_ name: String) -> String { "\(folder)/\(name)" }

    /// This draft's reserved record, created at 2023-11-14T22:13:20Z, as draft.json holds one.
    var reserved: Data { DraftRecord(id: id, created: Date(timeIntervalSince1970: 1_700_000_000), state: .reserved).encoded() }
}

@Test("review4: a draft folder without a record is a first drop stopped before its record only while it is empty or holds one record temporary that is empty or holds the start, or all, of this draft's reserved record as it is written; any other is a problem opening refuses, and one opened for the Trash is refused, its mover never run, once it holds more, a record included; a draft whose record goes after it was opened with one is refused too")
func review4RecordlessTrashRechecksContents() throws {
    let temporary = ".draft.json.60000000-0000-4000-8000-000000000006.tmp"
    let second = ".draft.json.70000000-0000-4000-8000-000000000007.tmp"
    let date = Data("2023-11-14T22:13:20Z".utf8)
    func dateStart(_ t: RecordlessCase) throws -> Int { try #require(t.reserved.range(of: date)).lowerBound }
    func write(_ bytes: Data, to name: String, in t: RecordlessCase) throws { try bytes.write(to: URL(filePath: t.path(name))) }
    let other = try #require(DraftID(rawValue: "00000000-0000-4000-8000-000000000009"))

    let taken: [(String, (RecordlessCase) throws -> Void)] = [
        ("an empty folder", { _ in }),
        ("an empty record temporary", { t in try write(Data(), to: temporary, in: t) }),
        ("the start of the record, cut inside its date", { t in try write(t.reserved.prefix(try dateStart(t) + 9), to: temporary, in: t) }),
        ("the start of the record, past its date", { t in try write(t.reserved.prefix(try dateStart(t) + 30), to: temporary, in: t) }),
        ("the whole record", { t in try write(t.reserved, to: temporary, in: t) }),
    ]
    for (label, plant) in taken {
        let t = try RecordlessCase(plant)
        let before = try listing(t.folder)
        #expect(try t.fixture.store.recoverableDrafts() == [FoundDraft(name: t.id.rawValue, state: .nothingAdded)], "\(label)")
        let draft = try t.fixture.store.openDraft(t.id)
        let unrecorded = DraftStoreError.notADraft(folder: t.folder, .recordMissing)
        #expect(throws: unrecorded, "\(label)") { try draft.appendRound([try t.fixture.image("a.png", shade: 1)], as: .generate()) }
        #expect(throws: unrecorded, "\(label)") { try draft.move(to: URL(filePath: t.fixture.folder.path("Saved.tack"))) }
        #expect(throws: unrecorded, "\(label)") { try draft.copyBoard(to: URL(filePath: t.fixture.folder.path("Copy.tack"))) }
        #expect(throws: unrecorded, "\(label)") { try draft.lastDrop() }
        #expect(try listing(t.folder) == before, "\(label)")
        let target = t.fixture.folder.path("Trash")
        var calls = 0
        #expect(try draft.withFolderToTrash { (url) -> Int32 in
            calls += 1
            return rename(url.filePath, target)
        } == 0, "\(label)")
        #expect(calls == 1, "\(label)")
        #expect(try listing(target) == before, "\(label)")
    }

    let refused: [(String, (RecordlessCase) throws -> Void)] = [
        ("a file the draft did not make", { t in try write(Data("keep".utf8), to: "notes.txt", in: t) }),
        ("bytes that are not the start of a record", { t in try write(Data("{}".utf8), to: temporary, in: t) }),
        ("a date that is not one", { t in
            try write(t.reserved.prefix(try dateStart(t)) + Data("2023-1x".utf8), to: temporary, in: t)
        }),
        ("the start of a date in a month that is not one", { t in
            try write(t.reserved.prefix(try dateStart(t)) + Data("2023-19".utf8), to: temporary, in: t)
        }),
        ("the start of a date on a day its month does not have", { t in
            try write(t.reserved.prefix(try dateStart(t)) + Data("2023-02-3".utf8), to: temporary, in: t)
        }),
        ("the start of a date at an hour that is not one", { t in
            try write(t.reserved.prefix(try dateStart(t)) + Data("2023-11-14T24".utf8), to: temporary, in: t)
        }),
        ("the whole record with a space after it", { t in try write(t.reserved + Data(" ".utf8), to: temporary, in: t) }),
        ("a whole record of this draft holding a board", { t in
            let holding = DraftRecord(
                id: t.id, created: Date(timeIntervalSince1970: 1_700_000_000),
                state: .holding(board: 7, drop: .init(round: .generate(), base: Revision(0))))
            try write(holding.encoded(), to: temporary, in: t)
        }),
        ("another draft's reserved record", { t in
            try write(DraftRecord(id: other, created: Date(timeIntervalSince1970: 1_700_000_000), state: .reserved).encoded(), to: temporary, in: t)
        }),
        ("a link to the record's bytes", { t in
            try t.reserved.write(to: URL(filePath: t.fixture.folder.path("record.json")))
            try #require(symlink(t.fixture.folder.path("record.json"), t.path(temporary)) == 0)
        }),
        ("two record temporaries", { t in
            try write(Data(), to: temporary, in: t)
            try write(Data(), to: second, in: t)
        }),
        ("a board", { t in _ = try BoardFolder.create(at: URL(filePath: t.path(DraftStore.boardName))) }),
    ]
    for (label, plant) in refused {
        let t = try RecordlessCase(plant)
        let before = try listing(t.folder)
        #expect(try t.fixture.store.recoverableDrafts() == [FoundDraft(name: t.id.rawValue, state: .problem(.recordMissing))], "\(label)")
        #expect(throws: DraftStoreError.notADraft(folder: t.folder, .recordMissing), "\(label)") { try t.fixture.store.openDraft(t.id) }
        #expect(try listing(t.folder) == before, "\(label)")
    }

    let grown: [(String, (RecordlessCase) throws -> Void, [String])] = [
        ("a file the draft did not make", { t in try write(Data("keep".utf8), to: "foreign", in: t) }, ["foreign"]),
        ("a link at a record temporary's name", { t in
            try #require(symlink(t.fixture.folder.path("record.json"), t.path(temporary)) == 0)
        }, [temporary]),
        ("another draft's record temporary", { t in
            try write(DraftRecord(id: other, created: Date(timeIntervalSince1970: 1_700_000_000), state: .reserved).encoded(), to: temporary, in: t)
        }, [temporary]),
        ("two record temporaries", { t in
            try write(Data(), to: temporary, in: t)
            try write(Data(), to: second, in: t)
        }, [temporary, second]),
        ("a board", { t in _ = try BoardFolder.create(at: URL(filePath: t.path(DraftStore.boardName))) }, [DraftStore.boardName]),
        ("a record", { t in try write(t.reserved, to: DraftStore.recordName, in: t) }, [DraftStore.recordName]),
    ]
    for (label, plant, names) in grown {
        let t = try RecordlessCase()
        let draft = try t.fixture.store.openDraft(t.id)
        try plant(t)
        let before = try listing(t.folder)
        let bytes = before.filter { $0 != DraftStore.boardName }.map { try? fileBytes(t.path($0)) }
        var calls = 0
        #expect(throws: DraftStoreError.notADraft(folder: t.folder, .holdsMore(names)), "\(label)") {
            try draft.withFolderToTrash { _ in calls += 1 }
        }
        #expect(calls == 0, "\(label)")
        #expect(try listing(t.folder) == before, "\(label)")
        #expect(before.filter { $0 != DraftStore.boardName }.map { try? fileBytes(t.path($0)) } == bytes, "\(label)")
    }

    // A draft opened with its record, whose record then goes, is not a first drop stopped before it.
    let fixture = try DraftFixture()
    let live = try fixture.store.reserveDraft()
    try #require(unlink(live.folder.appending(path: DraftStore.recordName).filePath) == 0)
    var calls = 0
    #expect(throws: DraftStoreError.notADraft(folder: live.folder.filePath, .recordMissing)) {
        try live.withFolderToTrash { _ in calls += 1 }
    }
    #expect(calls == 0)
    #expect(try listing(live.folder.filePath) == [])
}

@Test("review4: every start of a reserved record, cut after any byte, is a first drop stopped before its record", arguments: [
    "2023-11-14T22:13:20Z", "2024-02-29T23:59:59Z", "2026-04-30T09:05:07Z", "2027-10-31T10:40:00Z",
])
func review4RecordCutAfterAnyByte(created: String) throws {
    let t = try RecordlessCase()
    let date = try #require(ISO8601DateFormatter().date(from: created))
    let record = DraftRecord(id: t.id, created: date, state: .reserved).encoded()
    try #require(record.range(of: Data(created.utf8)) != nil)
    let temporary = URL(filePath: t.path(".draft.json.60000000-0000-4000-8000-000000000006.tmp"))
    for count in 0...record.count {
        try record.prefix(count).write(to: temporary)
        #expect(try t.fixture.store.recoverableDrafts() == [FoundDraft(name: t.id.rawValue, state: .nothingAdded)], "\(count) bytes")
    }
}

@Test("review4: a draft opened for the Trash only refuses every other operation, changing nothing, also once a record and the board it names are put in its folder; opened again, it saves that board")
func review4TrashOnlyDraftRefusesRestoredRecord() throws {
    let t = try RecordlessCase()
    var held: Draft? = try t.fixture.store.openDraft(t.id)
    let draft = { () throws -> Draft in try #require(held) }
    let source = try t.fixture.store.createDraft([try t.fixture.image("a.png", shade: 1)])
    var board = stat()
    try #require(lstat(source.draft.boardURL.filePath, &board) == 0)
    try #require(rename(source.draft.boardURL.filePath, t.path(DraftStore.boardName)) == 0)
    let record = DraftRecord(
        id: t.id, created: Date(timeIntervalSince1970: 1_700_000_000),
        state: .holding(board: UInt64(board.st_ino), drop: .init(round: source.added.round.id, base: Revision(0)))).encoded()
    try record.write(to: URL(filePath: t.path(DraftStore.recordName)))
    let saved = t.fixture.folder.path("Saved.tack")
    let image = try t.fixture.image("b.png", shade: 2)

    let unrecorded = DraftStoreError.notADraft(folder: t.folder, .recordMissing)
    #expect(throws: unrecorded) { try draft().appendRound([image], as: .generate()) }
    #expect(throws: unrecorded) { try draft().copyBoard(to: URL(filePath: t.fixture.folder.path("Copy.tack"))) }
    #expect(throws: unrecorded) { try draft().lastDrop() }
    #expect(throws: unrecorded) { try draft().move(to: URL(filePath: saved)) }
    #expect(throws: DraftStoreError.notADraft(folder: t.folder, .holdsMore([DraftStore.boardName, DraftStore.recordName]))) {
        try draft().withFolderToTrash { $0 }
    }
    #expect(try listing(t.folder) == [DraftStore.boardName, DraftStore.recordName])
    #expect(try fileBytes(t.path(DraftStore.recordName)) == record)
    #expect(try BoardFolder.open(at: URL(filePath: t.path(DraftStore.boardName))).read().revision == Revision(1))
    #expect(!FileManager.default.fileExists(atPath: saved))
    #expect(!FileManager.default.fileExists(atPath: t.fixture.folder.path("Copy.tack")))

    held = nil
    #expect(try t.fixture.store.openDraft(t.id).move(to: URL(filePath: saved)) == DraftSaved(board: URL(filePath: saved), folderLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: saved)).read().revision == Revision(1))
}

@Test("review4: a draft a crash stopped while it built its board, leaving the hidden folder it builds the board in, is found with nothing added and goes to the Trash")
func review4RecoveryOfDraftStoppedWhileBuildingItsBoard() throws {
    let fixture = try DraftFixture()
    let id = try { () throws -> DraftID in
        let draft = try fixture.store.reserveDraft()
        let building = draft.folder.appending(path: ".Untitled.tack.70000000-0000-4000-8000-000000000007.creating").filePath
        try #require(mkdir(building, 0o755) == 0)
        try #require(mkdir("\(building)/images", 0o755) == 0)
        try BoardFile.encode(.empty).write(to: URL(filePath: "\(building)/board.json"))
        return draft.id
    }()
    let found = try fixture.store.recoverableDrafts()
    #expect(found == [FoundDraft(name: id.rawValue, state: .nothingAdded)])
    let reopened = try fixture.store.openDraft(id)
    #expect(try reopened.withFolderToTrash { $0.filePath } == reopened.folder.filePath)
}

/// Makes folders in the folder at `base`, each named with at most 201 bytes, so that the last one's path
/// is `bytes` bytes long; gives that path.
private func longFolder(in base: String, bytes: Int) throws -> String {
    var path = base
    while bytes - path.utf8.count > 202 {
        path += "/" + String(repeating: "a", count: 200)
        try #require(mkdir(path, 0o755) == 0)
    }
    path += "/" + String(repeating: "c", count: bytes - path.utf8.count - 1)
    try #require(mkdir(path, 0o755) == 0)
    return path
}

/// The name of `bytes` bytes, ".tack" included, that a board gets in the folder at `folder` for its
/// path to be `total` bytes long.
private func boardName(in folder: String, total: Int) -> String {
    String(repeating: "b", count: total - folder.utf8.count - 1 - ".tack".utf8.count) + ".tack"
}

/// Opens the file at `path` for reading and closes it; gives errno when it cannot be opened, else 0.
private func openFailure(_ path: String) -> Int32 {
    let descriptor = open(path, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { return errno }
    close(descriptor)
    return 0
}

@Test("review4: new refuses a board at whose path a file the board stores would have a path too long to look up, leaving nothing, and makes one at the longest path that fits, whose stored image and thumbnail open by their paths")
func review4NewBoardKeepsImagesWithinPathLimit() throws {
    let fixture = try DraftFixture()
    let long = fixture.folder.path("long")
    try #require(mkdir(long, 0o755) == 0)
    // rm walks a tree whose paths are longer than a path can be.
    defer { _ = try? RunningCommand("/bin/rm", ["-rf", long], in: fixture.folder).finish() }
    let parent = try longFolder(in: long, bytes: 900)
    let refused = parent + "/" + boardName(in: parent, total: 1001)
    #expect(refused.utf8.count == 1001)
    // board.json's path, 1012 bytes, can be looked up; a stored image's, 1077 bytes, cannot.
    #expect(throws: TackError.io(operation: "create", path: refused, errno: ENAMETOOLONG)) {
        try BoardFolder.create(at: URL(filePath: refused))
    }
    #expect(try listing(parent) == [])

    let fitting = parent + "/" + boardName(in: parent, total: 939)
    let folder = try BoardFolder.create(at: URL(filePath: fitting))
    let added = try folder.addRound([try fixture.image("a.png", shade: 1)], columns: try #require(ColumnCount(1)))
    #expect(added.thumbnailFailures.map(\.error) == [])
    let image = added.round.panels[0].image
    #expect(folder.thumbnailPath(of: image).utf8.count == 1023)
    #expect(openFailure(folder.path(of: image)) == 0)
    #expect(openFailure(folder.thumbnailPath(of: image)) == 0)
}

@Test("review4: a board's path keeps to the bytes that leave its longest stored path, its thumbnail's, room to be looked up, counted in UTF-8 and through the real path of a folder a link leads to, also when a folder above is renamed while new builds the board: 939 bytes fit and 940 do not; an image with the longest extension a stored image can have opens by its path in a board of 939")
func review4StoredPathBoundary() throws {
    let fixture = try DraftFixture()
    let long = fixture.folder.path("long")
    try #require(mkdir(long, 0o755) == 0)
    defer { _ = try? RunningCommand("/bin/rm", ["-rf", long], in: fixture.folder).finish() }
    for name in ["limit", "bytes", "linked", "renamed"] { try #require(mkdir("\(long)/\(name)", 0o755) == 0) }

    // A path of 1023 bytes can be looked up; one of 1024 cannot, as PATH_MAX counts the terminating NUL.
    let limit = try longFolder(in: "\(long)/limit", bytes: 1000)
    var info = stat()
    #expect(lstat(limit + "/" + String(repeating: "x", count: 22), &info) == -1 && errno == ENOENT)
    #expect(lstat(limit + "/" + String(repeating: "x", count: 23), &info) == -1 && errno == ENAMETOOLONG)
    // A board whose board.json alone has a path too long to look up is refused naming board.json.
    let overlong = limit + "/" + boardName(in: limit, total: 1013)
    #expect(throws: TackError.io(operation: "create", path: overlong + "/board.json", errno: ENAMETOOLONG)) {
        try BoardFolder.create(at: URL(filePath: overlong))
    }
    #expect(try listing(limit) == [])

    // Bytes, not characters: "€" is three bytes.
    let bytes = try longFolder(in: "\(long)/bytes", bytes: 900)
    let wide = { (total: Int) in bytes + "/€" + String(repeating: "b", count: total - bytes.utf8.count - 4 - 5) + ".tack" }
    #expect(wide(940).utf8.count == 940 && wide(940).count == 938)
    #expect(throws: TackError.io(operation: "create", path: wide(940), errno: ENAMETOOLONG)) {
        try BoardFolder.create(at: URL(filePath: wide(940)))
    }
    #expect(try listing(bytes) == [])
    _ = try BoardFolder.create(at: URL(filePath: wide(939)))
    #expect(try listing(bytes) == [String(wide(939).dropFirst(bytes.utf8.count + 1))])

    // A short link to a folder whose real path is long.
    let linked = try longFolder(in: "\(long)/linked", bytes: 900)
    let link = fixture.folder.path("link")
    try #require(symlink(linked, link) == 0)
    let refusedName = boardName(in: linked, total: 940)
    #expect(throws: TackError.io(operation: "create", path: "\(linked)/\(refusedName)", errno: ENAMETOOLONG)) {
        try BoardFolder.create(at: URL(filePath: "\(link)/\(refusedName)"))
    }
    #expect(try listing(linked) == [])
    let fittingName = boardName(in: linked, total: 939)
    let folder = try BoardFolder.create(at: URL(filePath: "\(link)/\(fittingName)"))
    let added = try folder.addRound([try fixture.image("a.png", shade: 1)], columns: try #require(ColumnCount(1)))
    #expect(added.thumbnailFailures.map(\.error) == [])
    let real = BoardFolder(url: URL(filePath: "\(linked)/\(fittingName)"))
    let image = added.round.panels[0].image
    #expect(real.thumbnailPath(of: image).utf8.count == 1023)
    #expect(openFailure(real.path(of: image)) == 0)
    #expect(openFailure(real.thumbnailPath(of: image)) == 0)
    let widest = try #require(ImageRef(digest: image.digest, fileExtension: "abcdefgh"))
    let descriptor = open(real.path(of: widest), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
    let failure = errno
    #expect(descriptor >= 0, "creating the \(real.path(of: widest).utf8.count)-byte path failed with errno \(failure)")
    if descriptor >= 0 { close(descriptor) }

    // A folder above the board's renamed after new staged it, so that the board's real path is one byte
    // longer than fits, while the link it was given through still leads to that folder.
    let before = try longFolder(in: "\(long)/renamed", bytes: 900)
    let after = "\(long)/renamedx" + before.dropFirst("\(long)/renamed".utf8.count)
    let moving = fixture.folder.path("moving")
    try #require(symlink(before, moving) == 0)
    let name = boardName(in: before, total: 939)
    let staged = try BoardFolder.stage(at: URL(filePath: "\(moving)/\(name)"))
    try #require(rename("\(long)/renamed", "\(long)/renamedx") == 0)
    try #require(unlink(moving) == 0)
    try #require(symlink(after, moving) == 0)
    do throws(TackError) {
        try staged.publish()
        Issue.record("new made a board at \(after)/\(name), whose thumbnails' paths are too long to look up")
    } catch {
        #expect(error == .io(operation: "create", path: "\(after)/\(name)", errno: ENAMETOOLONG))
    }
    #expect(try listing(after) == [])
}

@Test("review4: Save refuses a destination at which a file the board stores would have a path too long to look up, as given, through a link or once a folder above it is renamed after Save recorded it, leaving the draft as it was, and saves once to a destination that fits")
func review4MoveRejectsLongDestination() throws {
    let fixture = try DraftFixture()
    let long = fixture.folder.path("long")
    try #require(mkdir(long, 0o755) == 0)
    defer { _ = try? RunningCommand("/bin/rm", ["-rf", long], in: fixture.folder).finish() }
    for name in ["given", "renamed"] { try #require(mkdir("\(long)/\(name)", 0o755) == 0) }
    let draft = try twoRoundDraft(fixture)
    let recordPath = draft.folder.appending(path: DraftStore.recordName).filePath
    let record = try fileBytes(recordPath)
    var info = stat()
    try #require(stat(draft.boardURL.filePath, &info) == 0)
    let inode = info.st_ino
    let board = try BoardFolder.open(at: draft.boardURL).read()
    #expect(board.revision == Revision(2))
    let unchanged = { (label: String) throws in
        #expect(try fileBytes(recordPath) == record, "\(label)")
        var now = stat()
        #expect(stat(draft.boardURL.filePath, &now) == 0 && now.st_ino == inode, "\(label)")
        #expect(try BoardFolder.open(at: draft.boardURL).read() == board, "\(label)")
    }

    let parent = try longFolder(in: "\(long)/given", bytes: 900)
    let refused = parent + "/" + boardName(in: parent, total: 940)
    #expect(throws: DraftStoreError.tack(.io(operation: "move", path: refused, errno: ENAMETOOLONG))) {
        try draft.move(to: URL(filePath: refused))
    }
    try unchanged("as given")
    let link = fixture.folder.path("link")
    try #require(symlink(parent, link) == 0)
    #expect(throws: DraftStoreError.tack(.io(operation: "move", path: refused, errno: ENAMETOOLONG))) {
        try draft.move(to: URL(filePath: link + "/" + boardName(in: parent, total: 940)))
    }
    try unchanged("through a link")
    #expect(try listing(parent) == [])

    let before = try longFolder(in: "\(long)/renamed", bytes: 900)
    let after = "\(long)/renamedx" + before.dropFirst("\(long)/renamed".utf8.count)
    let name = boardName(in: before, total: 939)
    let late = try BoardDestination.with(URL(filePath: "\(before)/\(name)")) { (target) throws(DraftStoreError) in
        let inode = try draft.recordMove(to: target)
        guard rename("\(long)/renamed", "\(long)/renamedx") == 0 else { throw .tack(.io(operation: "rename", path: before, errno: errno)) }
        return Result { () throws(DraftStoreError) in _ = try draft.publishMove(to: target, inode: inode) }
    }
    #expect(throws: DraftStoreError.tack(.io(operation: "move", path: "\(after)/\(name)", errno: ENAMETOOLONG))) { try late.get() }
    try unchanged("renamed above")
    #expect(try listing(after) == [])

    let fitting = parent + "/" + boardName(in: parent, total: 939)
    #expect(try draft.move(to: URL(filePath: fitting)) == DraftSaved(board: URL(filePath: fitting), folderLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: fitting)).read() == board)
    #expect(stat(fitting, &info) == 0 && info.st_ino == inode)
    #expect(!FileManager.default.fileExists(atPath: draft.folder.filePath))
}

@Test("review4: Save As refuses a destination at which a file the copy stores would have a path too long to look up, as given, through a link or once a folder above it is renamed while it copies, leaving no hidden folder and the board copied as it was, and copies once to a destination that fits")
func review4CopyRejectsLongDestination() throws {
    let fixture = try DraftFixture()
    let long = fixture.folder.path("long")
    try #require(mkdir(long, 0o755) == 0)
    defer { _ = try? RunningCommand("/bin/rm", ["-rf", long], in: fixture.folder).finish() }
    for name in ["given", "renamed"] { try #require(mkdir("\(long)/\(name)", 0o755) == 0) }
    let source = fixture.folder.path("Source.tack")
    let original = try BoardFolder.create(at: URL(filePath: source))
    let added = try original.addRound([try fixture.image("a.png", shade: 1)], columns: try #require(ColumnCount(1)))
    let entries = try listing(source)
    let manifest = try fileBytes(original.boardFile)
    let images = try listing("\(source)/images")
    let unchanged = { (label: String) throws in
        #expect(try listing(source) == entries, "\(label)")
        #expect(try fileBytes(original.boardFile) == manifest, "\(label)")
        #expect(try listing("\(source)/images") == images, "\(label)")
    }

    let parent = try longFolder(in: "\(long)/given", bytes: 900)
    let refused = parent + "/" + boardName(in: parent, total: 940)
    #expect(throws: DraftStoreError.tack(.io(operation: "copy", path: refused, errno: ENAMETOOLONG))) {
        try fixture.store.copyBoard(at: URL(filePath: source), to: URL(filePath: refused))
    }
    try unchanged("as given")
    let link = fixture.folder.path("link")
    try #require(symlink(parent, link) == 0)
    #expect(throws: DraftStoreError.tack(.io(operation: "copy", path: refused, errno: ENAMETOOLONG))) {
        try fixture.store.copyBoard(at: URL(filePath: source), to: URL(filePath: link + "/" + boardName(in: parent, total: 940)))
    }
    try unchanged("through a link")
    #expect(try listing(parent) == [])

    let before = try longFolder(in: "\(long)/renamed", bytes: 900)
    let after = "\(long)/renamedx" + before.dropFirst("\(long)/renamed".utf8.count)
    let name = boardName(in: before, total: 939)
    let late = try BoardDestination.with(URL(filePath: "\(before)/\(name)")) { (target) throws(DraftStoreError) in
        let staged = try StagedCopy(of: try CopySource(URL(filePath: source)), in: target)
        guard rename("\(long)/renamed", "\(long)/renamedx") == 0 else { throw .tack(.io(operation: "rename", path: before, errno: errno)) }
        return Result { () throws(DraftStoreError) in _ = try staged.publish(outside: fixture.store) }
    }
    #expect(throws: DraftStoreError.tack(.io(operation: "copy", path: "\(after)/\(name)", errno: ENAMETOOLONG))) { try late.get() }
    try unchanged("renamed above")
    #expect(try listing(after) == [])

    let fitting = parent + "/" + boardName(in: parent, total: 939)
    let copied = try fixture.store.copyBoard(at: URL(filePath: source), to: URL(filePath: fitting))
    #expect(copied == BoardCopied(board: URL(filePath: fitting), revision: Revision(1), flushFailed: nil, stagingLeft: nil))
    #expect(try listing(parent) == [boardName(in: parent, total: 939)])
    let copy = BoardFolder(url: URL(filePath: fitting))
    #expect(try BoardFolder.open(at: URL(filePath: fitting)).read() == added.board)
    #expect(openFailure(copy.path(of: added.round.panels[0].image)) == 0)
    try unchanged("after the copy")
}

@Test("review4: Save As of a draft whose board holds Finder's files and temporaries a crash left copies board.json and the images the board names only, and leaves the draft as it was")
func review4CopyLeavesOutExtraFiles() throws {
    let fixture = try DraftFixture()
    let draft = try twoRoundDraft(fixture)
    let board = draft.boardURL.filePath
    let extras = [
        ".DS_Store", "images/.DS_Store", "images/.import-50000000-0000-4000-8000-000000000005.tmp",
        ".board.json.60000000-0000-4000-8000-000000000006.tmp",
    ]
    for extra in extras { try Data("extra".utf8).write(to: URL(filePath: "\(board)/\(extra)")) }
    let before = try BoardFolder.open(at: draft.boardURL).read()
    let record = try fileBytes(draft.folder.appending(path: "draft.json").filePath)
    let destination = fixture.folder.path("Copy.tack")
    let copied = try draft.copyBoard(to: URL(filePath: destination))
    #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(2), flushFailed: nil, stagingLeft: nil))
    #expect(try listing(destination) == ["board.json", "images"])
    let stored = try listing("\(board)/images").filter { !$0.hasPrefix(".") }
    #expect(stored.count == 3)
    #expect(try listing("\(destination)/images") == stored)
    #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == before)
    #expect(try fileBytes(draft.folder.appending(path: "draft.json").filePath) == record)
    #expect(try listing(fixture.folder.url.filePath).filter { $0.hasSuffix(".copying") } == [])
    for extra in extras { #expect(FileManager.default.fileExists(atPath: "\(board)/\(extra)"), "\(extra) left the draft's board") }
}

@Test("review4: a Save As refused because its staged copy gained Finder's files names each one where it is, in the copy's folder and in its images folder, and leaves them")
func review4RefusedCopyNamesExtraFilesAtEachDepth() throws {
    let fixture = try DraftFixture()
    let draft = try twoRoundDraft(fixture)
    let captured = try CopySource(draft.boardURL)
    let destination = fixture.folder.path("Copy.tack")
    for planted in [["images/.DS_Store"], [".DS_Store", "images/.DS_Store"]] {
        var stagingPath = ""
        try BoardDestination.with(URL(filePath: destination)) { (target) throws(DraftStoreError) in
            let staged = try StagedCopy(of: captured, in: target)
            stagingPath = staged.stagingPath
            for name in planted {
                #expect(FileManager.default.createFile(atPath: "\(staged.boardPath)/\(name)", contents: Data("x".utf8)))
            }
            let left = planted.map { "Copy.tack/\($0)" }
            #expect(throws: DraftStoreError.leftBehind(
                .copyRefused(path: staged.boardPath, .copyDiffers), folder: staged.stagingPath, .unknownEntries(left))
            ) { try staged.publish(outside: fixture.store) }
        }
        #expect(try listing(stagingPath) == ["Copy.tack"])
        #expect(try listing("\(stagingPath)/Copy.tack") == (planted.count == 2 ? [".DS_Store", "images"] : ["images"]))
        #expect(try listing("\(stagingPath)/Copy.tack/images") == [".DS_Store"])
        #expect(!FileManager.default.fileExists(atPath: destination))
    }
}

/// The names of the entries of the folder at `path`, hidden ones and AppleDouble files included, as
/// readdir gives them, sorted.
private func entryNames(_ path: String) throws -> [String] {
    let directory = try #require(opendir(path), "opendir \(path) failed with errno \(errno)")
    defer { closedir(directory) }
    var names: [String] = []
    while let entry = readdir(directory) {
        let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if name != "." && name != ".." { names.append(name) }
    }
    return names.sorted()
}

/// Save As of a draft at revision 2 to the root of `volume` and to a private folder in it, twice, then
/// Save to `volume`, which a rename cannot reach, then Save As of the board Save makes of the draft in
/// the temporary folder. `format` names the volume's format when Save As must refuse it before it
/// writes anything there; nil, Save As copies the board. Each folder holds a folder named as Save As
/// names the hidden folder it builds a copy in, which must stay as it is.
private func copyDraftThenRefuseSave(to volume: String, refusedAs format: String?) throws {
    let fixture = try DraftFixture()
    let draft = try twoRoundDraft(fixture)
    let board = try BoardFolder.open(at: draft.boardURL).read()
    let images = try listing("\(draft.boardURL.filePath)/images")
    #expect(images.count == 3)
    let recordPath = draft.folder.appending(path: "draft.json").filePath
    let record = try fileBytes(recordPath)
    let tag = UUID().uuidString.prefix(8)
    let child = "\(volume)/Private-\(tag)"
    try #require(mkdir(child, 0o700) == 0)
    defer { try? FileManager.default.removeItem(atPath: child) }
    let unchanged = { (label: String) throws in
        #expect(try listing("\(draft.boardURL.filePath)/images") == images, "\(label)")
        #expect(try BoardFolder.open(at: draft.boardURL).read() == board, "\(label)")
        #expect(try fileBytes(recordPath) == record, "\(label)")
    }
    for folder in [volume, child] {
        let sentinel = "\(folder)/.tack-\(UUID().uuidString.lowercased()).copying"
        try #require(mkdir(sentinel, 0o755) == 0)
        defer { try? FileManager.default.removeItem(atPath: sentinel) }
        try Data("sentinel".utf8).write(to: URL(filePath: "\(sentinel)/keep"))
        let sentinelEntries = try entryNames(sentinel)
        let destination = "\(folder)/Copy-\(tag).tack"
        defer { try? FileManager.default.removeItem(atPath: destination) }
        let before = try entryNames(folder)
        guard let format else {
            let copied = try draft.copyBoard(to: URL(filePath: destination))
            #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(2), flushFailed: nil, stagingLeft: nil))
            #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == board)
            #expect(try listing(destination) == ["board.json", "images"])
            #expect(try listing("\(destination)/images") == images)
            #expect(try entryNames(folder) == (before + ["Copy-\(tag).tack"]).sorted())
            try unchanged("copied to \(folder)")
            continue
        }
        for attempt in 1...2 {
            #expect(throws: DraftStoreError.tack(.unsupportedVolume(path: destination, format: format)), "attempt \(attempt)") {
                try draft.copyBoard(to: URL(filePath: destination))
            }
            #expect(try entryNames(folder) == before, "attempt \(attempt) in \(folder)")
            #expect(try entryNames(sentinel) == sentinelEntries)
            #expect(try fileBytes("\(sentinel)/keep") == Data("sentinel".utf8))
            try unchanged("attempt \(attempt) in \(folder)")
        }
    }

    let saved = "\(volume)/Saved-\(tag).tack"
    #expect(throws: DraftStoreError.otherVolume(board: draft.boardURL.filePath, destination: saved)) {
        try draft.move(to: URL(filePath: saved))
    }
    try unchanged("Save to \(volume)")
    #expect(!FileManager.default.fileExists(atPath: saved))

    let home = fixture.folder.path("Saved.tack")
    #expect(try draft.move(to: URL(filePath: home)) == DraftSaved(board: URL(filePath: home), folderLeft: nil))
    let destination = "\(child)/Copy-saved-\(tag).tack"
    defer { try? FileManager.default.removeItem(atPath: destination) }
    let before = try entryNames(child)
    guard let format else {
        let copied = try fixture.store.copyBoard(at: URL(filePath: home), to: URL(filePath: destination))
        #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(2), flushFailed: nil, stagingLeft: nil))
        #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == board)
        return
    }
    #expect(throws: DraftStoreError.tack(.unsupportedVolume(path: destination, format: format))) {
        try fixture.store.copyBoard(at: URL(filePath: home), to: URL(filePath: destination))
    }
    #expect(try entryNames(child) == before)
    #expect(try BoardFolder.open(at: URL(filePath: home)).read() == board)
}

/// What the volume at `volume` does with the calls Save As and new rely on: a rename that replaces
/// nothing, and an inode that stays one file's while bytes are written to it.
private func probeVolume(_ volume: String) throws -> (renameExclusive: Int32, inodeKept: Bool) {
    let tag = UUID().uuidString.prefix(8)
    let from = "\(volume)/probe-\(tag)-from", to = "\(volume)/probe-\(tag)-to", file = "\(volume)/probe-\(tag)-file"
    defer { rmdir(from); rmdir(to); unlink(file) }
    try #require(mkdir(from, 0o755) == 0)
    let renamed = renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
    let descriptor = open(file, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
    try #require(descriptor >= 0)
    defer { close(descriptor) }
    var empty = stat(), written = stat()
    try #require(fstat(descriptor, &empty) == 0)
    let bytes = Array("some bytes".utf8)
    try #require(write(descriptor, bytes, bytes.count) == bytes.count)
    try #require(fsync(descriptor) == 0)
    try #require(stat(file, &written) == 0)
    return (renamed, empty.st_ino == written.st_ino)
}

@Test("review4: a volume Tack cannot keep a board on is named by its format, FAT32 for msdos and ExFAT for exfat, in an unsupported-volume error naming the board's path; APFS, Mac OS Extended, NTFS and SMB volumes are not refused by name, the temporary folder's volume passes and a volume that cannot be read is an io error")
func review4VolumeMessages() throws {
    #expect(unsupportedFormat(ofFileSystemType: "msdos") == "FAT32")
    #expect(unsupportedFormat(ofFileSystemType: "exfat") == "ExFAT")
    for type in ["apfs", "hfs", "ntfs", "smbfs"] { #expect(unsupportedFormat(ofFileSystemType: type) == nil, "\(type)") }
    let board = "/Volumes/STICK/Board.tack"
    let fat = TackError.unsupportedVolume(path: board, format: "FAT32")
    #expect(fat.code == "unsupported-volume")
    #expect(fat.message == "Cannot write \u{201C}/Volumes/STICK/Board.tack\u{201D} on a FAT32 volume. Choose an APFS or Mac OS Extended volume.")
    let exfat = TackError.unsupportedVolume(path: board, format: "ExFAT")
    #expect(exfat.code == "unsupported-volume")
    #expect(exfat.message == "Cannot write \u{201C}/Volumes/STICK/Board.tack\u{201D} on an ExFAT volume. Choose an APFS or Mac OS Extended volume.")

    let fixture = try DraftFixture()
    let folder = open(fixture.folder.url.filePath, O_SEARCH | O_DIRECTORY | O_CLOEXEC)
    try #require(folder >= 0)
    defer { close(folder) }
    try checkSupportedVolume(folder, board: fixture.folder.path("Board.tack"))
    #expect(throws: TackError.io(operation: "stat", path: board, errno: EBADF)) { try checkSupportedVolume(-1, board: board) }
}

/// Makes a board at the root of `volume` and in a private folder in it, adds a round to each and
/// copies each back to the temporary folder with Save As; or, when `format` names the volume's
/// format, checks that new refuses both, as a call and as a command, before it writes anything there.
private func newBoardOnVolumeThenCopyHome(_ volume: String, refusedAs format: String?) throws {
    let fixture = try DraftFixture()
    let tag = UUID().uuidString.prefix(8)
    let child = "\(volume)/Private-\(tag)"
    try #require(mkdir(child, 0o700) == 0)
    defer { try? FileManager.default.removeItem(atPath: child) }
    for folder in [volume, child] {
        let path = "\(folder)/Board-\(tag).tack"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let before = try entryNames(folder)
        guard let format else {
            let board = try BoardFolder.create(at: URL(filePath: path))
            let added = try board.addRound([try fixture.image("a.png", shade: 1)], columns: try #require(ColumnCount(1)))
            #expect(added.board.revision == Revision(1))
            #expect(added.thumbnailFailures.map(\.error) == [])
            #expect(try listing(path) == ["board.json", "images", "thumbnails"])
            let destination = fixture.folder.path("Back-\(folder == volume ? "root" : "child").tack")
            let copied = try fixture.store.copyBoard(at: URL(filePath: path), to: URL(filePath: destination))
            #expect(copied == BoardCopied(board: URL(filePath: destination), revision: Revision(1), flushFailed: nil, stagingLeft: nil))
            #expect(try BoardFolder.open(at: URL(filePath: destination)).read() == added.board)
            continue
        }
        let refusal = TackError.unsupportedVolume(path: path, format: format)
        #expect(throws: refusal) { try BoardFolder.create(at: URL(filePath: path)) }
        #expect(try entryNames(folder) == before, "new in \(folder)")
        let command = try tack("new", path, in: fixture.folder)
        #expect(command == CommandResult(status: 1, stdout: "", stderr: errorLine("unsupported-volume", refusal.message)))
        #expect(try entryNames(folder) == before, "tack new in \(folder)")
    }
}

/// Makes a board in the temporary folder holding one round, copies it to the root of `volume` with
/// cp -R, as Finder copies a folder, and opens and reads the copy there; an add to it, through either
/// add and as a command, is refused by `format`, the volume's format, and changes nothing, and Save
/// As copies it back to the temporary folder.
private func boardCopiedToVolumeRefusesAdds(_ volume: String, format: String) throws {
    let fixture = try DraftFixture()
    let source = fixture.folder.path("Source.tack")
    let made = try BoardFolder.create(at: URL(filePath: source))
    let first = try made.addRound([try fixture.image("a.png", shade: 1)], columns: try #require(ColumnCount(1)))
    let path = "\(volume)/Copied-\(UUID().uuidString.prefix(8)).tack"
    defer { try? FileManager.default.removeItem(atPath: path) }
    let copied = try RunningCommand("/bin/cp", ["-R", source, path], in: fixture.folder).finish()
    #expect(copied == CommandResult(status: 0, stdout: "", stderr: ""))
    let folder = try BoardFolder.open(at: URL(filePath: path))
    #expect(try folder.read() == first.board)
    let entries = try entryNames(path)
    let manifest = try fileBytes(folder.boardFile)
    let images = try entryNames("\(path)/images")
    let thumbnails = try entryNames("\(path)/thumbnails/v1")
    let unchanged = { (label: String) throws in
        #expect(try entryNames(path) == entries, "\(label)")
        #expect(try fileBytes(folder.boardFile) == manifest, "\(label)")
        #expect(try entryNames("\(path)/images") == images, "\(label)")
        #expect(try entryNames("\(path)/thumbnails/v1") == thumbnails, "\(label)")
        let board = try folder.read()
        #expect(board.revision == Revision(1) && board.rounds.count == 1, "\(label)")
    }

    let refusal = TackError.unsupportedVolume(path: path, format: format)
    let second = try fixture.image("b.png", shade: 2)
    #expect(throws: refusal) { try folder.addRound([second], columns: try #require(ColumnCount(1))) }
    try unchanged("add")
    let root = open(path, O_SEARCH | O_CLOEXEC)
    try #require(root >= 0)
    defer { close(root) }
    // A round the board already has is given back without an import, after its thumbnails are written.
    #expect(throws: refusal) { try folder.addRound([second], columns: try #require(ColumnCount(1)), id: first.round.id, to: .sheet(.only), in: root, recording: nil) }
    #expect(throws: refusal) { try folder.addRound([second], columns: try #require(ColumnCount(1)), id: .generate(), to: .sheet(.only), in: root, recording: nil) }
    try unchanged("add through the board's folder")
    let command = try tack("add", path, fixture.folder.path("b.png"), in: fixture.folder)
    #expect(command == CommandResult(status: 1, stdout: "", stderr: errorLine("unsupported-volume", refusal.message)))
    try unchanged("tack add")

    let home = fixture.folder.path("Home.tack")
    let back = try fixture.store.copyBoard(at: URL(filePath: path), to: URL(filePath: home))
    #expect(back == BoardCopied(board: URL(filePath: home), revision: Revision(1), flushFailed: nil, stagingLeft: nil))
    #expect(try BoardFolder.open(at: URL(filePath: home)).read() == first.board)
}

/// The tests that write to the volumes named by TACK_R4_*, one at a time: several write at the same
/// volume's root and compare its entries before and after.
@Suite("review4: volumes in the test run", .serialized)
struct ReviewFourVolumeTests {
    @Test("review4: Save As copies a draft to the root of another APFS volume, and to a folder in it, and Save to that volume is refused by name with the draft's record as it was", .enabled(if: otherAPFS != nil))
    func review4CopyAndSaveToOtherAPFSVolume() throws { try copyDraftThenRefuseSave(to: try #require(otherAPFS), refusedAs: nil) }

    @Test("review4: Save As to the root of an MS-DOS (FAT32) volume, as a USB stick is formatted, or to a folder in it, is refused by its format before it writes anything there, and Save to it is refused by name", .enabled(if: fatVolume != nil))
    func review4CopyAndSaveToFATVolume() throws { try copyDraftThenRefuseSave(to: try #require(fatVolume), refusedAs: "FAT32") }

    @Test("review4: Save As to the root of an ExFAT volume, as a USB stick is formatted, or to a folder in it, is refused by its format before it writes anything there, and Save to it is refused by name", .enabled(if: exfatVolume != nil))
    func review4CopyAndSaveToExFATVolume() throws { try copyDraftThenRefuseSave(to: try #require(exfatVolume), refusedAs: "ExFAT") }

    @Test("review4: Save As copies a draft to the root of a Mac OS Extended volume, and to a folder in it, and Save to it is refused by name", .enabled(if: hfsVolume != nil))
    func review4CopyAndSaveToHFSVolume() throws { try copyDraftThenRefuseSave(to: try #require(hfsVolume), refusedAs: nil) }

    @Test("review4: recovery does not take a board on another volume that has the recorded inode for a finished save, since a save is a rename on the draft's volume", .enabled(if: otherAPFS != nil))
    func review4RecoveryRefusesSaveOnOtherVolume() throws {
        let volume = try #require(otherAPFS)
        let fixture = try DraftFixture()
        let elsewhere = "\(volume)/Elsewhere-\(UUID().uuidString.prefix(8)).tack"
        defer { try? FileManager.default.removeItem(atPath: elsewhere) }
        _ = try BoardFolder.create(at: URL(filePath: elsewhere))
        var info = stat()
        try #require(stat(elsewhere, &info) == 0)
        let id = try { () throws -> DraftID in
            let draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
            let record = try draft.readRecord()
            guard case .holding(let board, let drop) = record.state else {
                Issue.record("the draft's record says \(record.state)")
                return draft.id
            }
            #expect(board != UInt64(info.st_ino))
            try draft.writeRecord(DraftRecord(
                id: draft.id, created: record.created, state: .moving(board: UInt64(info.st_ino), drop: drop, destination: elsewhere)))
            return draft.id
        }()
        #expect(try fixture.store.recoverableDrafts() == [FoundDraft(name: id.rawValue, state: .problem(.saveUnresolved(destination: elsewhere)))])
        #expect(try listing(fixture.store.folder(of: id).filePath) == ["Untitled.tack", "draft.json"])
        #expect(try BoardFolder.open(at: URL(filePath: elsewhere)).read().revision == Revision(0))
    }

    @Test("review4: of the volumes in the test run, APFS and Mac OS Extended rename without replacing and keep a file's inode as it is written, and FAT32 and ExFAT, as macOS mounts them, do neither", .enabled(if: [otherAPFS, fatVolume, exfatVolume, hfsVolume].allSatisfy { $0 != nil }), arguments: [
        ("APFS", otherAPFS, Int32(0), true), ("FAT32", fatVolume, ENOTSUP, false), ("ExFAT", exfatVolume, ENOTSUP, false),
        ("HFS+", hfsVolume, Int32(0), true),
    ])
    func review4VolumeKeepsRenameAndInode(_ kind: String, _ volume: String?, _ renameExclusive: Int32, _ inodeKept: Bool) throws {
        let probed = try probeVolume(try #require(volume, "\(kind)"))
        #expect(probed.renameExclusive == renameExclusive, "\(kind): renamex_np with RENAME_EXCL gave errno \(probed.renameExclusive)")
        #expect(probed.inodeKept == inodeKept, "\(kind): a file's inode \(probed.inodeKept ? "stayed" : "changed") once bytes were written to it")
    }

    @Test("review4: new and add make a board on another APFS volume, at its root and in a folder in it, and Save As copies it back", .enabled(if: otherAPFS != nil))
    func review4BoardOnOtherAPFSVolume() throws { try newBoardOnVolumeThenCopyHome(try #require(otherAPFS), refusedAs: nil) }

    @Test("review4: new refuses a board on an MS-DOS (FAT32) volume, at its root or in a folder in it, by its format, before it writes anything there", .enabled(if: fatVolume != nil))
    func review4BoardOnFATVolume() throws { try newBoardOnVolumeThenCopyHome(try #require(fatVolume), refusedAs: "FAT32") }

    @Test("review4: new refuses a board on an ExFAT volume, at its root or in a folder in it, by its format, before it writes anything there", .enabled(if: exfatVolume != nil))
    func review4BoardOnExFATVolume() throws { try newBoardOnVolumeThenCopyHome(try #require(exfatVolume), refusedAs: "ExFAT") }

    @Test("review4: new and add make a board on a Mac OS Extended volume, at its root and in a folder in it, and Save As copies it back", .enabled(if: hfsVolume != nil))
    func review4BoardOnHFSVolume() throws { try newBoardOnVolumeThenCopyHome(try #require(hfsVolume), refusedAs: nil) }

    @Test("review4: a board copied onto an MS-DOS (FAT32) volume opens and reads there, refuses an add by the volume's format with nothing changed, and Save As copies it back", .enabled(if: fatVolume != nil))
    func review4BoardCopiedToFATTakesAnAdd() throws { try boardCopiedToVolumeRefusesAdds(try #require(fatVolume), format: "FAT32") }

    @Test("review4: a board copied onto an ExFAT volume opens and reads there, refuses an add by the volume's format with nothing changed, and Save As copies it back", .enabled(if: exfatVolume != nil))
    func review4BoardCopiedToExFATTakesAnAdd() throws { try boardCopiedToVolumeRefusesAdds(try #require(exfatVolume), format: "ExFAT") }
}
