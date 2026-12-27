import Darwin
import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// `path` with links resolved, as realpath(3) gives it.
private func resolvedPath(_ path: String) throws -> String {
    let real = try #require(realpath(path, nil))
    defer { free(real) }
    return String(cString: real)
}

/// Two boards made with tack new, two images, and a temporary board holding one round, in one folder.
private struct IntakeFixture {
    let folder: TemporaryFolder
    let store: DraftStore
    let draft: Draft

    init() throws {
        folder = try TemporaryFolder()
        #expect(try tack("new", "A.tack", in: folder).status == 0)
        #expect(try tack("new", "B.tack", in: folder).status == 0)
        try writeImage(folder.path("a=b.png"), width: 2, height: 3, shade: 1)
        try writeImage(folder.path("B.png"), width: 4, height: 5, shade: 2)
        store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
        draft = try store.createDraft([ImportRequest(source: folder.url.appending(path: "B.png"), label: nil)]).draft
    }

    func url(_ name: String) -> URL { folder.url.appending(path: name) }

    /// The store and the one temporary board this process holds, as the session gives them.
    var drafts: DraftOwnership { DraftOwnership(store: store, held: [draft.id]) }

    /// The board files of A, B and the temporary board, which no intake may change.
    var boardFiles: [String] {
        [folder.path("A.tack/board.json"), folder.path("B.tack/board.json"), draft.boardURL.appending(path: "board.json").filePath]
    }
}

@Test("A lone board, through a link or not, opens at its real path, looked up again on each call; images start a temporary board on the blank board and add a round on a temporary board, in the order given with repeats and names kept as they are, and so on a saved board")
func boardRoutes() throws {
    let fixture = try IntakeFixture()
    let before = try fixture.boardFiles.map(fileBytes)
    let a = fixture.folder.path("A.tack")
    let b = fixture.folder.path("B.tack")
    let alias = fixture.url("pick")
    try #require(symlink(a, alias.filePath) == 0)

    // Finder and tack open send a URL event, which keeps its origin.
    #expect(BoardIntake.resolve(alias, origin: .urlEvent, drafts: fixture.drafts) == .open(ResolvedBoard(path: a, origin: .urlEvent)))
    #expect(BoardIntake.classify([.url(alias)], on: .blankBoard, drafts: fixture.drafts) == .open(ResolvedBoard(path: a, origin: .blankBoard)))
    // The link changes between the hover and the drop: the drop opens where it leads then.
    try #require(unlink(alias.filePath) == 0 && symlink(b, alias.filePath) == 0)
    #expect(BoardIntake.classify([.url(alias)], on: .blankBoard, drafts: fixture.drafts) == .open(ResolvedBoard(path: b, origin: .blankBoard)))
    #expect(BoardIntake.resolve(alias, origin: .urlEvent, drafts: fixture.drafts) == .open(ResolvedBoard(path: b, origin: .urlEvent)))
    // A URL event for a path that leads nowhere keeps the path, for the window to name it.
    let missing = fixture.url("Missing.tack")
    #expect(BoardIntake.resolve(missing, origin: .urlEvent, drafts: fixture.drafts) == .open(ResolvedBoard(path: missing.filePath, origin: .urlEvent)))

    // A file URL naming this machine as localhost is a local file.
    #expect(BoardIntake.classify([.url(URL(string: "file://localhost\(fixture.url("A.tack").path(percentEncoded: true))")!)], on: .blankBoard, drafts: fixture.drafts)
        == .open(ResolvedBoard(path: a, origin: .blankBoard)))

    // A lone board dropped on a board window opens on its own, also on a temporary board.
    for target in [DropTarget.draft(fixture.draft.id), .savedBoard] {
        #expect(BoardIntake.classify([.url(fixture.url("A.tack"))], on: target, drafts: fixture.drafts) == .open(ResolvedBoard(path: a, origin: .boardWindow)))
    }

    let images = [fixture.url("B.png"), fixture.url("a=b.png"), fixture.url("B.png")]
    let requests = [
        ImportRequest(source: fixture.url("B.png"), label: nil),
        ImportRequest(source: fixture.url("a=b.png"), label: nil),
        ImportRequest(source: fixture.url("B.png"), label: nil),
    ]
    #expect(BoardIntake.classify(images.map { .url($0) }, on: .blankBoard, drafts: fixture.drafts) == .startDraft(requests))
    #expect(BoardIntake.classify(images.map { .url($0) }, on: .draft(fixture.draft.id), drafts: fixture.drafts) == .addRound(to: fixture.draft.id, requests))
    #expect(BoardIntake.classify(images.map { .url($0) }, on: .savedBoard, drafts: fixture.drafts) == .addToBoard(requests))
    for target in [DropTarget.blankBoard, .draft(fixture.draft.id), .savedBoard] {
        #expect(BoardIntake.classify([], on: target, drafts: fixture.drafts) == .refused(.filesOnly))
    }

    #expect(try fixture.boardFiles.map(fileBytes) == before)
    #expect(try listing(fixture.store.root.filePath) == [fixture.draft.id.rawValue])
}

@Test("What a drag over a saved board says and what the drop does agree: two images are taken as one round, a board with an image is not, and neither changes the board")
func imagesOverASavedBoard() throws {
    let fixture = try IntakeFixture()
    let before = try fixture.boardFiles.map(fileBytes)
    let images = [fixture.url("B.png"), fixture.url("a=b.png")]
    let offer = images.map { OfferedItem.url($0) }
    #expect(DropHint(offer, over: .savedBoard) == DropHint(text: "Add as New Round", takes: true))
    #expect(DropHint(offer, over: .savedBoard).images(in: offer) == 2)
    #expect(BoardIntake.classify(offer, on: .savedBoard, drafts: fixture.drafts)
        == .addToBoard(images.map { ImportRequest(source: $0, label: nil) }))

    let mixed = [offer[0], .url(fixture.url("A.tack"))]
    #expect(DropHint(mixed, over: .savedBoard) == DropHint(text: "Drop one board by itself, or drop images together.", takes: false))
    #expect(BoardIntake.classify(mixed, on: .savedBoard, drafts: fixture.drafts) == .refused(.oneBoardOnly))
    #expect(try fixture.boardFiles.map(fileBytes) == before)
}

@Test("A board inside the store of temporary boards is never a saved board: a temporary board this process holds is shown again, one another copy of Tack holds is busy, one nobody holds is reopened, looked up without being kept, unless nothing was ever added to it or the store cannot take it, and anything else in the store is refused; the store is left as it was")
func temporaryBoardRoutes() throws {
    let fixture = try IntakeFixture()
    let d = fixture.draft
    let realBoard = d.boardURL.filePath
    func root(of id: DraftID) -> URL { fixture.store.root.appending(path: id.rawValue) }
    let toDraft = fixture.url("toDraft.tack")
    try #require(symlink(realBoard, toDraft.filePath) == 0)
    // The store's folder named through the data volume's firmlink: the same folder by device and
    // inode, under a real path of its own.
    let dataRoot = URL(filePath: "/System/Volumes/Data" + fixture.store.root.filePath, directoryHint: .isDirectory)
    var viaStore = stat(), viaData = stat()
    try #require(stat(fixture.store.root.filePath, &viaStore) == 0 && stat(dataRoot.filePath, &viaData) == 0)
    #expect(viaData.st_dev == viaStore.st_dev && viaData.st_ino == viaStore.st_ino)
    #expect(try resolvedPath(dataRoot.filePath) == dataRoot.filePath)
    // Another temporary board, its lease let go, as after a crash.
    let left = try fixture.store.createDraft([ImportRequest(source: fixture.url("B.png"), label: nil)]).draft.id
    let before = try fixture.boardFiles.map(fileBytes)

    for offer in [d.boardURL, toDraft, dataRoot.appending(path: d.id.rawValue).appending(path: d.boardURL.lastPathComponent)] {
        #expect(BoardIntake.classify([.url(offer)], on: .blankBoard, drafts: fixture.drafts) == .reuse(d.id))
        #expect(BoardIntake.classify([.url(offer)], on: .draft(d.id), drafts: fixture.drafts) == .reuse(d.id))
        #expect(BoardIntake.resolve(offer, origin: .urlEvent, drafts: fixture.drafts) == .reuse(d.id))
        // Held by this process through another lease, as another copy of Tack holds it.
        let elsewhere = DraftOwnership(store: fixture.store, held: [])
        #expect(BoardIntake.classify([.url(offer)], on: .blankBoard, drafts: elsewhere) == .busy(d.id))
        #expect(BoardIntake.resolve(offer, origin: .urlEvent, drafts: elsewhere) == .busy(d.id))
    }
    let leftBoard = fixture.store.root.appending(path: left.rawValue).appending(path: d.boardURL.lastPathComponent)
    #expect(BoardIntake.classify([.url(leftBoard)], on: .blankBoard, drafts: fixture.drafts) == .reopen(left))
    #expect(BoardIntake.resolve(leftBoard, origin: .urlEvent, drafts: fixture.drafts) == .reopen(left))
    // The lookup kept no lease: the board is still free to reopen.
    _ = try fixture.store.openDraft(left)

    // One a crash left before any round was added is not reopened: nothing was added to it, whether
    // its record names no drop yet or its first drop never committed.
    let empty = try {
        let reserved = try fixture.store.reserveDraft()
        _ = try reserved.createBoard()
        return reserved.id
    }()
    try Data("not an image".utf8).write(to: fixture.url("notes.png"))
    let uncommitted = try {
        let reserved = try fixture.store.reserveDraft()
        let created = try reserved.createBoard()
        #expect(throws: DraftStoreError.self) { try reserved.addFirstRound([ImportRequest(source: fixture.url("notes.png"), label: nil)], to: created) }
        return reserved.id
    }()
    for id in [empty, uncommitted] {
        let board = fixture.store.root.appending(path: id.rawValue).appending(path: d.boardURL.lastPathComponent)
        #expect(BoardIntake.classify([.url(board)], on: .blankBoard, drafts: fixture.drafts) == .refused(.emptyTemporaryBoard(path: board.filePath)))
        #expect(BoardIntake.resolve(board, origin: .urlEvent, drafts: fixture.drafts) == .refused(.emptyTemporaryBoard(path: board.filePath)))
    }
    // One the store cannot take is refused with the store's reason.
    let recordless = try fixture.store.createDraft([ImportRequest(source: fixture.url("B.png"), label: nil)]).draft.id
    let recordlessFolder = fixture.store.root.appending(path: recordless.rawValue)
    try #require(unlink(recordlessFolder.appending(path: "draft.json").filePath) == 0)
    let recordlessBoard = recordlessFolder.appending(path: d.boardURL.lastPathComponent)
    let noRecord = DropRefusal.temporaryBoard(.notADraft(folder: recordlessFolder.filePath, .recordMissing))
    #expect(BoardIntake.classify([.url(recordlessBoard)], on: .blankBoard, drafts: fixture.drafts) == .refused(noRecord))
    #expect(BoardIntake.resolve(recordlessBoard, origin: .urlEvent, drafts: fixture.drafts) == .refused(noRecord))
    // A record that is not one, and a board gone from its folder, each refused with the store's reason.
    let malformed = try fixture.store.createDraft([ImportRequest(source: fixture.url("B.png"), label: nil)]).draft.id
    let malformedFolder = root(of: malformed)
    try Data("not a record".utf8).write(to: malformedFolder.appending(path: "draft.json"))
    let gone = try fixture.store.createDraft([ImportRequest(source: fixture.url("B.png"), label: nil)]).draft.id
    let goneFolder = root(of: gone)
    try FileManager.default.removeItem(at: goneFolder.appending(path: d.boardURL.lastPathComponent))
    let malformedRefusal = DropRefusal.temporaryBoard(.notADraft(folder: malformedFolder.filePath, .recordInvalid("it is not a draft record")))
    let goneRefusal = DropRefusal.temporaryBoard(.notADraft(folder: goneFolder.filePath, .boardMissing))
    // Looked up through a link to the store, and through the data volume, as well: a board that is
    // gone is still named as in it.
    let storeLink = fixture.url("StoreLink")
    try #require(symlink(fixture.store.root.filePath, storeLink.filePath) == 0)
    for base in [fixture.store.root, storeLink, dataRoot] {
        for (id, refusal) in [(malformed, malformedRefusal), (gone, goneRefusal)] {
            let board = base.appending(path: id.rawValue).appending(path: d.boardURL.lastPathComponent)
            #expect(BoardIntake.classify([.url(board)], on: .blankBoard, drafts: fixture.drafts) == .refused(refusal), "\(board.filePath)")
            #expect(BoardIntake.resolve(board, origin: .urlEvent, drafts: fixture.drafts) == .refused(refusal), "\(board.filePath)")
        }
        let throughBase = base.appending(path: left.rawValue).appending(path: d.boardURL.lastPathComponent)
        #expect(BoardIntake.classify([.url(throughBase)], on: .blankBoard, drafts: fixture.drafts) == .reopen(left))
        #expect(BoardIntake.resolve(throughBase, origin: .urlEvent, drafts: fixture.drafts) == .reopen(left))
    }
    // A store named through a link finds its boards at their real paths.
    let linkedStore = DraftOwnership(store: DraftStore(root: storeLink), held: [d.id])
    #expect(BoardIntake.resolve(d.boardURL, origin: .urlEvent, drafts: linkedStore) == .reuse(d.id))
    #expect(BoardIntake.classify([.url(leftBoard)], on: .blankBoard, drafts: linkedStore) == .reopen(left))
    #expect(try listing(malformedFolder.filePath) == ["Untitled.tack", "draft.json"])
    #expect(try listing(goneFolder.filePath) == ["draft.json"])

    // A board whose record names no board, which tack add added a round to: whose it is is not
    // known, so it is not reopened.
    let unrecorded = try {
        let reserved = try fixture.store.reserveDraft()
        _ = try reserved.createBoard()
        return reserved.id
    }()
    let unrecordedBoard = root(of: unrecorded).appending(path: d.boardURL.lastPathComponent)
    // One reserved and never given a board has no board to open.
    let reservedOnly = try fixture.store.reserveDraft().id
    let missingBoard = root(of: reservedOnly).appending(path: d.boardURL.lastPathComponent)
    #expect(BoardIntake.classify([.url(missingBoard)], on: .blankBoard, drafts: fixture.drafts) == .refused(.board(.boardNotFound(path: missingBoard.filePath))))
    #expect(BoardIntake.resolve(missingBoard, origin: .urlEvent, drafts: fixture.drafts) == .refused(.board(.boardNotFound(path: missingBoard.filePath))))
    #expect(try tack("add", unrecordedBoard.filePath, "B.png", in: fixture.folder).status == 0)
    #expect(BoardIntake.classify([.url(unrecordedBoard)], on: .blankBoard, drafts: fixture.drafts) == .refused(.unrecordedTemporaryBoard(path: unrecordedBoard.filePath)))
    #expect(BoardIntake.resolve(unrecordedBoard, origin: .urlEvent, drafts: fixture.drafts) == .refused(.unrecordedTemporaryBoard(path: unrecordedBoard.filePath)))

    // A board in the store that is not where the store puts one, and one in a folder whose name is
    // not a temporary board's.
    let root = fixture.store.root
    #expect(try tack("new", root.appending(path: "Stray.tack").filePath, in: fixture.folder).status == 0)
    try FileManager.default.createDirectory(at: root.appending(path: "not-a-draft"), withIntermediateDirectories: false)
    #expect(try tack("new", root.appending(path: "not-a-draft/Untitled.tack").filePath, in: fixture.folder).status == 0)
    for stray in ["Stray.tack", "not-a-draft/Untitled.tack"] {
        for base in [root, dataRoot] {
            let url = base.appending(path: stray)
            #expect(BoardIntake.classify([.url(url)], on: .blankBoard, drafts: fixture.drafts) == .refused(.notATemporaryBoard(path: url.filePath)))
            #expect(BoardIntake.resolve(url, origin: .urlEvent, drafts: fixture.drafts) == .refused(.notATemporaryBoard(path: url.filePath)))
        }
    }

    #expect(try fixture.boardFiles.map(fileBytes) == before)
    // On a volume that ignores case, the store's folder or a board's id spelled in other case is
    // still a temporary board of the store, never a saved board.
    if pathconf(root.filePath, _PC_CASE_SENSITIVE) == 0 {
        let held = root.filePath + "/" + d.id.rawValue + "/" + d.boardURL.lastPathComponent
        let lowerStore = URL(filePath: root.deletingLastPathComponent().filePath + "/drafts/" + d.id.rawValue + "/" + d.boardURL.lastPathComponent)
        let upperID = URL(filePath: root.filePath + "/" + d.id.rawValue.uppercased() + "/" + d.boardURL.lastPathComponent)
        for variant in [lowerStore, upperID] {
            #expect(BoardIntake.classify([.url(variant)], on: .blankBoard, drafts: fixture.drafts) == .reuse(d.id), "\(variant.filePath)")
            #expect(BoardIntake.resolve(variant, origin: .urlEvent, drafts: fixture.drafts) == .reuse(d.id), "\(variant.filePath)")
        }
        #expect(held == d.boardURL.filePath)
    }

    #expect(try listing(root.filePath) == [left.rawValue, d.id.rawValue, empty.rawValue, uncommitted.rawValue, recordless.rawValue, malformed.rawValue, gone.rawValue, unrecorded.rawValue, reservedOnly.rawValue, "Stray.tack", "not-a-draft"].sorted())
}

@Test("An offer is refused whole: two boards, a board with anything, anything not a local file, a folder or another package, a special file, a path that cannot be looked up, and a lone board BoardFolder cannot open, each with its path; a URL event for anything not a local file is refused too; nothing is opened, made or changed")
func boardRefusals() throws {
    let fixture = try IntakeFixture()
    let folder = fixture.folder
    let a = fixture.url("A.tack")
    let png = fixture.url("B.png")

    try FileManager.default.createDirectory(atPath: folder.path("Folder"), withIntermediateDirectories: false)
    try FileManager.default.createDirectory(atPath: folder.path("Thing.app/Contents"), withIntermediateDirectories: true)
    try Data("<plist/>".utf8).write(to: fixture.url("Thing.app/Contents/Info.plist"))
    try #require(mkfifo(folder.path("pipe.png"), 0o644) == 0)
    try #require(symlink(folder.path("nowhere.png"), folder.path("gone.png")) == 0)
    try #require(symlink(folder.path("Nowhere.tack"), folder.path("Dangling.tack")) == 0)
    try FileManager.default.createDirectory(atPath: folder.path("locked"), withIntermediateDirectories: false)
    try writeImage(folder.path("locked/hidden.png"), width: 2, height: 2, shade: 3)
    try #require(chmod(folder.path("locked"), 0) == 0)

    // A board renamed without its suffix, reached through a link whose name has it.
    #expect(try tack("new", "R.tack", in: folder).status == 0)
    try #require(rename(folder.path("R.tack"), folder.path("Renamed")) == 0)
    try #require(symlink(folder.path("Renamed"), folder.path("N.tack")) == 0)
    // A board whose board.json has a round of no columns, and one with no images folder.
    #expect(try tack("new", "C.tack", in: folder).status == 0)
    try Data(#"{"format": 2, "revision": 1, "rounds": [{"id": "r-00000000-0000-4000-8000-000000000001", "columns": 0, "panels": []}], "marks": []}"#.utf8)
        .write(to: fixture.url("C.tack/board.json"))
    #expect(try tack("new", "E.tack", in: folder).status == 0)
    try #require(rmdir(folder.path("E.tack/images")) == 0)
    let before = try (fixture.boardFiles + [folder.path("C.tack/board.json")]).map(fileBytes)

    let cases: [([OfferedItem], DropRefusal)] = [
        ([.url(a), .url(fixture.url("B.tack"))], .oneBoardOnly),
        ([.url(a), .url(png)], .oneBoardOnly),
        ([.url(png), .url(a)], .oneBoardOnly),
        ([.url(a), .notAFile], .oneBoardOnly),
        ([.url(a), .url(a)], .oneBoardOnly),
        ([.notAFile], .filesOnly),
        ([.url(URL(string: "https://example.com/a.png")!)], .filesOnly),
        // A file URL naming another host, whatever is at its path here.
        ([.url(URL(string: "file://elsewhere.example\(a.path(percentEncoded: true))")!)], .filesOnly),
        ([.url(URL(string: "file://elsewhere.example\(png.path(percentEncoded: true))")!)], .filesOnly),
        ([.url(png), .notAFile], .filesOnly),
        ([.url(fixture.url("Folder")), .notAFile], .filesOnly),
        ([.url(fixture.url("Folder"))], .folder(path: folder.path("Folder"))),
        ([.url(fixture.url("Thing.app"))], .folder(path: folder.path("Thing.app"))),
        ([.url(png), .url(fixture.url("Folder"))], .folder(path: folder.path("Folder"))),
        ([.url(fixture.url("pipe.png"))], .notAnImage(path: folder.path("pipe.png"))),
        ([.url(png), .url(fixture.url("pipe.png"))], .notAnImage(path: folder.path("pipe.png"))),
        ([.url(fixture.url("gone.png"))], .lookup(path: folder.path("gone.png"), errno: ENOENT)),
        ([.url(fixture.url("Missing.tack"))], .board(.boardNotFound(path: folder.path("Missing.tack")))),
        ([.url(fixture.url("Dangling.tack"))], .board(.boardNotFound(path: folder.path("Dangling.tack")))),
        ([.url(png), .url(fixture.url("Missing.tack"))], .oneBoardOnly),
        ([.url(png), .url(fixture.url("locked/hidden.png"))], .lookup(path: folder.path("locked/hidden.png"), errno: EACCES)),
        ([.url(fixture.url("N.tack"))], .board(.boardNameWithoutExtension(path: folder.path("Renamed")))),
        ([.url(fixture.url("C.tack"))], .board(.malformedBoard(
            file: folder.path("C.tack/board.json"), at: ".rounds[0].columns", problem: "expected a whole number of at least 1, found 0"))),
        ([.url(fixture.url("E.tack"))], .board(.notABoard(path: folder.path("E.tack"), missing: "images folder"))),
    ]
    for (offer, refusal) in cases {
        for target in [DropTarget.blankBoard, .draft(fixture.draft.id)] {
            #expect(BoardIntake.classify(offer, on: target, drafts: fixture.drafts) == .refused(refusal), "\(offer) on \(target)")
        }
    }
    // A URL event for anything but a file on this machine opens nothing either.
    for url in [URL(string: "https://example.com/A.tack")!, URL(string: "file://elsewhere.example\(a.path(percentEncoded: true))")!] {
        #expect(BoardIntake.resolve(url, origin: .urlEvent, drafts: fixture.drafts) == .refused(.filesOnly), "\(url)")
    }

    #expect(try (fixture.boardFiles + [folder.path("C.tack/board.json")]).map(fileBytes) == before)
    #expect(try listing(fixture.store.root.filePath) == [fixture.draft.id.rawValue])
}
