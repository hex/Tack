import CoreGraphics
import Darwin
import Foundation
import ImageIO
@testable import TackCore
@testable import TackViewer
import Testing
import UniformTypeIdentifiers

extension WorkStart {
    /// The operation that started, or nil when the work was refused.
    fileprivate var started: DraftOperation? {
        guard case .run(let operation) = self else { return nil }
        return operation
    }
}

extension Array where Element == SessionEffect {
    /// The operation of effects that are one write starting and nothing else, or nil.
    fileprivate var onlyRun: DraftOperation? {
        guard count == 1, case .run(let operation) = self[0] else { return nil }
        return operation
    }

    /// The question these effects end on, when they are `leading` and then one question about
    /// `draft`, or nil.
    fileprivate func question(about draft: DraftID, after leading: [SessionEffect] = []) -> CloseQuestion? {
        guard count == leading.count + 1, Array(prefix(leading.count)) == leading,
              case .prompt(let question) = last, question.draft == draft
        else { return nil }
        return question
    }

    /// The receipt of the save of `draft` among these effects, or nil.
    fileprivate func receipt(of draft: DraftID) -> DraftSaved? {
        for case .saved(draft, let saved) in self { return saved }
        return nil
    }

    /// The receipt of the copy of `draft` among these effects, or nil.
    fileprivate func copyReceipt(of draft: DraftID) -> BoardCopied? {
        for case .copied(draft, let copied) in self { return copied }
        return nil
    }
}

/// For work that is not Trash: the Trash is never asked for.
private func neverTrash(_ folder: URL) throws(TrashRefusal) {
    Issue.record("\(folder.filePath) was to go to the Trash")
}

/// A folder in place of the Trash: a move to it renames a folder into it, and each folder moved is
/// counted. A rename that fails is refused in the system's words for its error. The Finder is never
/// asked.
private final class Bin {
    let folder: TemporaryFolder
    private(set) var moved: [String] = []

    init() throws {
        folder = try TemporaryFolder()
    }

    func move(_ url: URL) throws(TrashRefusal) {
        guard rename(url.filePath, folder.path(url.lastPathComponent)) == 0 else {
            throw TrashRefusal(reason: String(cString: strerror(errno)))
        }
        moved.append(url.filePath)
    }
}

/// The device and inode of the entry at `path`, links not followed.
private func entryIdentity(_ path: String) throws -> [UInt64] {
    var info = stat()
    try #require(lstat(path, &info) == 0, "lstat \(path)")
    return [UInt64(info.st_dev), UInt64(info.st_ino)]
}

/// The round `drop` added to `draft`'s board, with the board as it is now, as an add gives it with
/// every thumbnail written; its panels hold the drop's images, in order, byte for byte.
private func addedRound(_ drop: Drop, on draft: Draft) throws -> AddedRound {
    let board = try BoardFolder.open(at: draft.boardURL).read()
    let round = try #require(board.rounds.first { $0.id == drop.round })
    try #require(round.panels.count == drop.images.count)
    for (panel, image) in zip(round.panels, drop.images) {
        #expect(try fileBytes("\(draft.boardURL.filePath)/\(panel.image.path)") == fileBytes(image.source.filePath))
    }
    return AddedRound(board: board, round: round, thumbnailWarnings: [])
}

/// Four images, a board named Taken.tack and the store temporary boards are made in, in one folder.
private struct SessionFixture {
    let folder: TemporaryFolder
    let store: DraftStore

    init() throws {
        folder = try TemporaryFolder()
        for (shade, name) in ["a.png", "b.png", "c.png", "d.png"].enumerated() {
            try writeImage(folder.path(name), width: 3, height: 2, shade: shade + 1)
        }
        #expect(try tack("new", "Taken.tack", in: folder).status == 0)
        store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
    }

    func url(_ name: String) -> URL { folder.url.appending(path: name) }

    func request(_ name: String) -> ImportRequest { ImportRequest(source: url(name), label: nil) }

    func drop(_ names: String...) -> Drop { Drop(names.map(request), on: .initial) }

    func draft() throws -> Draft { try store.createDraft([request("a.png")]).draft }
}

@Test("One write runs on a temporary board at a time, an operation does its work once, and only the operation running takes its own completion, once, never one from another operation or session; a committed round keeps its thumbnail warnings, and its drop added again is that round; failed saves are named; a copy leaves the board temporary; a save moves the board's folder and retires it")
func draftOperations() throws {
    let fixture = try SessionFixture()
    let draft = try fixture.draft()
    var session = DraftSession()
    #expect(session.register(draft) == [])

    let drop = fixture.drop("b.png")
    let add = try #require(session.begin(.add(drop), on: draft.id).started)
    #expect(add.draft === draft && add.work == .add(drop))
    for work in [DraftWork.add(fixture.drop("c.png")), .save(to: fixture.url("S.tack")), .copy(to: fixture.url("C.tack")), .trash] {
        #expect(session.begin(work, on: draft.id) == .busy(.adding))
    }
    // A thumbnail that cannot be written leaves the round committed, with a warning naming it.
    let thumbnails = "\(draft.boardURL.filePath)/thumbnails/v1"
    try #require(chmod(thumbnails, 0o555) == 0)
    let added = add.perform(movingToTrash: neverTrash)
    try #require(chmod(thumbnails, 0o755) == 0)
    let committed = try addedRound(drop, on: draft)
    #expect(committed.board.rounds.count == 2)
    let image = try #require(committed.round.panels.first).image
    #expect(session.complete(added) == [.added(draft.id, AddedRound(board: committed.board, round: committed.round, thumbnailWarnings: [
        ThumbnailWarning(image: image, error: .io(operation: "create", path: "\(thumbnails)/\(image.digest.rawValue).rgba", errno: EACCES)),
    ]))])
    #expect(session.complete(added) == [])

    // The same drop again is a second operation: the first one's completion, given while it runs,
    // changes nothing, and it takes its own, once. Its round is the one committed, the board as it was.
    let again = try #require(session.begin(.add(drop), on: draft.id).started)
    #expect(session.complete(added) == [])
    #expect(session.begin(.trash, on: draft.id) == .busy(.adding))
    let addedAgain = again.perform(movingToTrash: neverTrash)
    #expect(try BoardFolder.open(at: draft.boardURL).read() == committed.board)
    #expect(session.complete(addedAgain)
        == [.added(draft.id, AddedRound(board: committed.board, round: committed.round, wasThere: true, thumbnailWarnings: []))])
    #expect(session.complete(addedAgain) == [])

    // A failed add ends its operation with the store's error, and the board takes work again.
    let failing = try #require(session.begin(.add(fixture.drop("missing.png")), on: draft.id).started)
    #expect(session.complete(failing.perform(movingToTrash: neverTrash))
        == [.addFailed(draft.id, .tack(.imageNotFound(path: fixture.folder.path("missing.png"))), .notCommitted)])

    // A save onto a name in use, or into another board, keeps the board temporary.
    let failedSaves: [(URL, SaveFailure)] = [
        (fixture.url("Taken.tack"), .collision(path: fixture.folder.path("Taken.tack"))),
        (fixture.url("Taken.tack/Inner.tack"), .unsafePlacement(destination: fixture.folder.path("Taken.tack/Inner.tack"), container: fixture.folder.path("Taken.tack"))),
    ]
    for (destination, failure) in failedSaves {
        let save = try #require(session.begin(.save(to: destination), on: draft.id).started)
        #expect(session.complete(save.perform(movingToTrash: neverTrash)) == [.saveFailed(draft.id, failure)])
    }
    // No second volume is mounted here: the store's other-volume refusal is named as it names it.
    #expect(SaveFailure(.otherVolume(board: draft.boardURL.filePath, destination: "/Volumes/Other/S.tack"))
        == .otherVolume(destination: "/Volumes/Other/S.tack"))

    // While a copy runs, neither Save nor Trash starts; the copy leaves the board temporary and held.
    let copy = try #require(session.begin(.copy(to: fixture.url("C.tack")), on: draft.id).started)
    #expect(session.begin(.save(to: fixture.url("S.tack")), on: draft.id) == .busy(.copying))
    #expect(session.begin(.trash, on: draft.id) == .busy(.copying))
    let copied = session.complete(copy.perform(movingToTrash: neverTrash))
    let copyReceipt = try #require(copied.copyReceipt(of: draft.id))
    #expect(copied == [.copied(draft.id, copyReceipt)])
    #expect(copyReceipt.board == fixture.url("C.tack") && copyReceipt.revision == committed.board.revision)
    #expect(copyReceipt.flushFailed == nil && copyReceipt.stagingLeft == nil)
    #expect(try BoardFolder.open(at: fixture.url("C.tack")).read() == committed.board)
    let copyOnto = try #require(session.begin(.copy(to: fixture.url("Taken.tack")), on: draft.id).started)
    #expect(session.complete(copyOnto.perform(movingToTrash: neverTrash)) == [.copyFailed(draft.id, .collision(path: fixture.folder.path("Taken.tack")))])

    // A save moves the board's own folder; the board is retired, and the only thing left is to
    // reopen it where it went.
    let before = try entryIdentity(draft.boardURL.filePath)
    let save = try #require(session.begin(.save(to: fixture.url("S.tack")), on: draft.id).started)
    let saved = save.perform(movingToTrash: neverTrash)
    let savedEffects = session.complete(saved)
    let receipt = try #require(savedEffects.receipt(of: draft.id))
    #expect(savedEffects == [.saved(draft.id, receipt)])
    #expect(receipt.board == fixture.url("S.tack") && receipt.folderLeft == nil)
    #expect(try entryIdentity(fixture.folder.path("S.tack")) == before)
    for work in [DraftWork.add(fixture.drop("c.png")), .save(to: fixture.url("T.tack")), .copy(to: fixture.url("D.tack")), .trash] {
        #expect(session.begin(work, on: draft.id) == .retired(.saved(board: fixture.url("S.tack"))))
    }
    #expect(session.complete(saved) == [])

    // Another session holding the same board starts operations of its own: a completion from one is
    // never taken by the other.
    let shared = try fixture.draft()
    var first = DraftSession()
    var second = DraftSession()
    #expect(first.register(shared) == [])
    #expect(second.register(shared) == [])
    let sharedDrop = fixture.drop("b.png")
    _ = try #require(first.begin(.add(sharedDrop), on: shared.id).started)
    let secondAdd = try #require(second.begin(.add(sharedDrop), on: shared.id).started)
    #expect(first.complete(secondAdd.perform(movingToTrash: neverTrash)) == [])
    #expect(first.begin(.trash, on: shared.id) == .busy(.adding))

    // An operation does its work once, whichever copy of it runs: run again while it runs, or after
    // a refusal whose cause is gone, it touches nothing, and what it gives changes nothing.
    let kept = try fixture.draft()
    #expect(session.register(kept) == [])
    let stray = kept.folder.appending(path: ".DS_Store")
    try Data().write(to: stray)
    let bin = try Bin()
    let trash = try #require(session.begin(.trash, on: kept.id).started)
    let refused = trash.perform(movingToTrash: bin.move)
    #expect(session.complete(trash.perform(movingToTrash: bin.move)) == [])
    #expect(session.begin(.trash, on: kept.id) == .busy(.trashing))
    let holdsStray = TrashFailure.refused(.notADraft(folder: kept.folder.filePath, .holdsMore([".DS_Store"])))
    #expect(session.complete(refused) == [.trashFailed(kept.id, holdsStray)])
    // Trash asked for again is refused again while the entry is there.
    let retry = try #require(session.begin(.trash, on: kept.id).started)
    #expect(session.complete(retry.perform(movingToTrash: bin.move)) == [.trashFailed(kept.id, holdsStray)])
    try FileManager.default.removeItem(at: stray)
    let keptFolder = try entryIdentity(kept.folder.filePath)
    for operation in [trash, retry] {
        #expect(session.complete(operation.perform(movingToTrash: bin.move)) == [])
    }
    #expect(bin.moved == [])
    #expect(try entryIdentity(kept.folder.filePath) == keptFolder)
}

@Test("Closing or quitting asks about one temporary board at a time, in the order they were made, once no write runs on it; a failed Save and a copy keep the board open and ask again, a question of its own that an answer to the one before never answers; Cancel and a failed Trash keep it open and stop its close and the quit, asking nothing; while a Trash runs, a quit asks about no board only it waits on, and goes on once the board is in the Trash; a failed Trash withdraws a question only the quit asked, which no answer then answers, and leaves open one a close waits on; Trash moves only a folder holding nothing but the draft; a quit is answered once: no on Cancel, on a failed Trash or when cancelled while it waits on a write with no sheet open, yes once every board is saved or in the Trash")
func closeAndQuit() throws {
    let fixture = try SessionFixture()
    let bin = try Bin()
    let d = try fixture.draft()
    let e = try fixture.store.createDraft([fixture.request("b.png")]).draft
    let f = try fixture.store.createDraft([fixture.request("c.png")]).draft
    let g = try fixture.store.createDraft([fixture.request("d.png")]).draft
    var session = DraftSession()
    for draft in [d, e, f, g] {
        #expect(session.register(draft) == [])
    }

    var none = DraftSession()
    #expect(none.requestQuit() == [.replyToQuit(true)])

    // Closing a window asks once, one sheet at a time; Cancel, on the sheet or in the Save panel,
    // leaves the board as it was, and an answer to a question not open starts nothing.
    let closeD = try #require(session.requestClose(d.id).question(about: d.id))
    #expect(session.requestClose(d.id) == [])
    #expect(session.requestClose(f.id) == [])
    #expect(session.begin(.add(fixture.drop("c.png")), on: d.id) == .deciding)
    let closeF = try #require(session.answer(.cancel, to: closeD).question(about: f.id))
    #expect(session.answer(.save(to: fixture.url("X.tack")), to: closeD) == [])

    // A saved board's window closes; so does one whose folder went to the Trash.
    let saveF = try #require(session.answer(.save(to: fixture.url("F.tack")), to: closeF).onlyRun)
    let savedF = session.complete(saveF.perform(movingToTrash: neverTrash))
    let receiptF = try #require(savedF.receipt(of: f.id))
    #expect(savedF == [.saved(f.id, receiptF), .closeWindow(f.id)])
    #expect(receiptF.board == fixture.url("F.tack"))
    #expect(session.requestClose(f.id) == [.closeWindow(f.id)])
    let closeG = try #require(session.requestClose(g.id).question(about: g.id))
    // The folder goes to the Trash whole, under the board's lease, its board in it.
    let trashG = try #require(session.answer(.trash, to: closeG).onlyRun)
    #expect(session.complete(trashG.perform(movingToTrash: bin.move)) == [.trashed(g.id)])
    #expect(bin.moved == [g.folder.filePath])
    #expect(!FileManager.default.fileExists(atPath: g.folder.filePath))
    let trashedBoard = bin.folder.url.appending(path: g.folder.lastPathComponent).appending(path: g.boardURL.lastPathComponent)
    #expect(try BoardFolder.open(at: trashedBoard).read().rounds.count == 1)

    // A quit waiting on D's add, with no sheet, can be cancelled: one no, and the add goes on and ends
    // with no sheet. Cancelling again, with no quit waiting, gives nothing.
    let waitedDrop = fixture.drop("b.png")
    let waited = try #require(session.begin(.add(waitedDrop), on: d.id).started)
    #expect(session.requestQuit() == [])
    #expect(session.cancelQuit() == [.replyToQuit(false)])
    #expect(session.cancelQuit() == [])
    let addedWhileWaiting = waited.perform(movingToTrash: neverTrash)
    #expect(session.complete(addedWhileWaiting) == [.added(d.id, try addedRound(waitedDrop, on: d))])
    // With its sheet open, the quit is cancelled on the sheet: cancelled from anywhere else, it
    // still waits, and the sheet's Cancel gives its one no. Quit again, the board is asked a question
    // of its own, which an answer to the one before never answers, Trash included.
    var asked = DraftSession()
    let h = try fixture.store.createDraft([fixture.request("a.png")]).draft
    #expect(asked.register(h) == [])
    let quitH = try #require(asked.requestQuit().question(about: h.id))
    #expect(asked.cancelQuit() == [])
    #expect(asked.answer(.cancel, to: quitH) == [.replyToQuit(false)])
    let quitHAgain = try #require(asked.requestQuit().question(about: h.id))
    #expect(asked.answer(.trash, to: quitH) == [])
    #expect(asked.begin(.trash, on: h.id) == .deciding)
    #expect(asked.answer(.cancel, to: quitHAgain) == [.replyToQuit(false)])
    #expect(asked.cancelQuit() == [])

    // A quit while D adds waits for the add, with no sheet; asking again changes nothing.
    let drop = fixture.drop("c.png")
    let add = try #require(session.begin(.add(drop), on: d.id).started)
    #expect(session.requestQuit() == [])
    #expect(session.requestQuit() == [])
    #expect(session.requestClose(e.id) == [])
    let added = add.perform(movingToTrash: neverTrash)
    let quitD = try #require(session.complete(added).question(about: d.id, after: [.added(d.id, try addedRound(drop, on: d))]))

    // A copy leaves D temporary, and asks again.
    let copy = try #require(session.answer(.copy(to: fixture.url("C.tack")), to: quitD).onlyRun)
    let copied = session.complete(copy.perform(movingToTrash: neverTrash))
    let copyReceipt = try #require(copied.copyReceipt(of: d.id))
    let afterCopy = try #require(copied.question(about: d.id, after: [.copied(d.id, copyReceipt)]))
    #expect(copyReceipt.board == fixture.url("C.tack"))
    #expect(try BoardFolder.open(at: fixture.url("C.tack")).read() == BoardFolder.open(at: d.boardURL).read())

    // A failed save leaves D open, and asks again; Cancel then stops the quit with one no.
    let failedSave = try #require(session.answer(.save(to: fixture.url("Taken.tack")), to: afterCopy).onlyRun)
    let afterCollision = try #require(session.complete(failedSave.perform(movingToTrash: neverTrash))
        .question(about: d.id, after: [.saveFailed(d.id, .collision(path: fixture.folder.path("Taken.tack")))]))
    // E's close, asked for during the quit, still waits, and is asked about next.
    let closeE = try #require(session.answer(.cancel, to: afterCollision).question(about: e.id, after: [.replyToQuit(false)]))
    #expect(session.answer(.cancel, to: afterCollision) == [])
    #expect(session.answer(.cancel, to: closeE) == [])

    // Quit again: D is saved, then E is asked about, and nothing is asked twice.
    let quitAgainD = try #require(session.requestQuit().question(about: d.id))
    let saveD = try #require(session.answer(.save(to: fixture.url("D.tack")), to: quitAgainD).onlyRun)
    let savedD = session.complete(saveD.perform(movingToTrash: neverTrash))
    let receiptD = try #require(savedD.receipt(of: d.id))
    let quitE = try #require(savedD.question(about: e.id, after: [.saved(d.id, receiptD)]))
    #expect(receiptD.board == fixture.url("D.tack"))

    // Trash refused by the store, for a record that names another draft, keeps E as it is without
    // asking the Trash, and stops the quit with one no, as Cancel does: nothing is asked.
    let eFolder = try entryIdentity(e.folder.filePath)
    let record = e.folder.appending(path: "draft.json")
    let recordBytes = try Data(contentsOf: record)
    let other = UUID().uuidString.lowercased()
    try Data(String(decoding: recordBytes, as: UTF8.self).replacingOccurrences(of: e.id.rawValue, with: other).utf8).write(to: record)
    let trashE = try #require(session.answer(.trash, to: quitE).onlyRun)
    let refusal = TrashFailure.refused(.notADraft(folder: e.folder.filePath, .recordInvalid("it names draft \(other)")))
    #expect(session.complete(trashE.perform(movingToTrash: bin.move)) == [.trashFailed(e.id, refusal), .replyToQuit(false)])
    #expect(bin.moved == [g.folder.filePath])
    #expect(try entryIdentity(e.folder.filePath) == eFolder)
    try recordBytes.write(to: record)

    // The Trash failing to move the folder keeps E too, in its words, and stops the quit the same way.
    let blocker = bin.folder.path(e.folder.lastPathComponent)
    try FileManager.default.createDirectory(atPath: blocker, withIntermediateDirectories: false)
    try Data("keep".utf8).write(to: URL(filePath: "\(blocker)/notes.txt"))
    let quitEAgain = try #require(session.requestQuit().question(about: e.id))
    let trashAgain = try #require(session.answer(.trash, to: quitEAgain).onlyRun)
    let notMoved = TrashFailure.notMoved(path: e.folder.filePath, reason: "Directory not empty")
    #expect(session.complete(trashAgain.perform(movingToTrash: bin.move)) == [.trashFailed(e.id, notMoved), .replyToQuit(false)])
    #expect(bin.moved == [g.folder.filePath])
    #expect(try entryIdentity(e.folder.filePath) == eFolder)
    #expect(try BoardFolder.open(at: e.boardURL).read().rounds.count == 1)

    // An answer to a question before, given again, answers nothing: no Trash, Save, copy or Cancel
    // starts, the quit gets no reply, and the question asked now stays open for its own answer.
    let lastQuitE = try #require(session.requestQuit().question(about: e.id))
    for late in [CloseAnswer.trash, .save(to: fixture.url("Late.tack")), .copy(to: fixture.url("Late.tack")), .cancel] {
        for question in [quitE, quitEAgain, closeE] {
            #expect(session.answer(late, to: question) == [])
        }
    }
    #expect(session.begin(.trash, on: e.id) == .deciding)

    // E saved: every board is settled, and the quit gets its one yes.
    let saveE = try #require(session.answer(.save(to: fixture.url("E.tack")), to: lastQuitE).onlyRun)
    let savedE = saveE.perform(movingToTrash: neverTrash)
    let settled = session.complete(savedE)
    let receiptE = try #require(settled.receipt(of: e.id))
    #expect(settled == [.saved(e.id, receiptE), .replyToQuit(true)])
    #expect(receiptE.board == fixture.url("E.tack"))
    #expect(session.complete(savedE) == [])
    #expect(session.answer(.cancel, to: lastQuitE) == [])

    // A quit asked for while K's Trash runs asks about no board only it waits on: failing, the Trash
    // stops K's close and the quit with one no, and leaves nothing asked. J's own close is still
    // asked while the Trash runs; with the quit answered, its Cancel gives nothing more.
    var trashing = DraftSession()
    let j = try fixture.store.createDraft([fixture.request("a.png")]).draft
    let k = try fixture.store.createDraft([fixture.request("b.png")]).draft
    #expect(trashing.register(j) == [])
    #expect(trashing.register(k) == [])
    let trashBin = try Bin()
    let kBlocker = trashBin.folder.path(k.folder.lastPathComponent)
    try FileManager.default.createDirectory(atPath: kBlocker, withIntermediateDirectories: false)
    try Data("keep".utf8).write(to: URL(filePath: "\(kBlocker)/notes.txt"))
    let closeK = try #require(trashing.requestClose(k.id).question(about: k.id))
    #expect(trashing.requestQuit() == [])
    let refusedK = try #require(trashing.answer(.trash, to: closeK).onlyRun)
    let closeJ = try #require(trashing.requestClose(j.id).question(about: j.id))
    #expect(trashing.complete(refusedK.perform(movingToTrash: trashBin.move)) == [
        .trashFailed(k.id, .notMoved(path: k.folder.filePath, reason: "Directory not empty")),
        .replyToQuit(false),
    ])
    #expect(trashing.answer(.cancel, to: closeJ) == [])
    let quitJ = try #require(trashing.requestQuit().question(about: j.id))
    #expect(trashing.answer(.cancel, to: quitJ) == [.replyToQuit(false)])

    // Once K is in the Trash, the quit waiting goes on to J.
    try FileManager.default.removeItem(atPath: kBlocker)
    let closeKAgain = try #require(trashing.requestClose(k.id).question(about: k.id))
    #expect(trashing.requestQuit() == [])
    let trashK = try #require(trashing.answer(.trash, to: closeKAgain).onlyRun)
    let quitJAgain = try #require(trashing.complete(trashK.perform(movingToTrash: trashBin.move)).question(about: j.id, after: [.trashed(k.id)]))
    #expect(trashBin.moved == [k.folder.filePath])
    #expect(trashing.answer(.cancel, to: quitJAgain) == [.replyToQuit(false)])

    // A failed Trash answers the quit no. A question about a board whose own close waits stays open
    // for that close: T's Trash, begun from T's own window, fails while A's close asks.
    var withdrawing = DraftSession()
    let a = try fixture.store.createDraft([fixture.request("a.png")]).draft
    let b = try fixture.store.createDraft([fixture.request("b.png")]).draft
    let c = try fixture.store.createDraft([fixture.request("c.png")]).draft
    let t = try fixture.store.createDraft([fixture.request("d.png")]).draft
    for draft in [a, b, c, t] {
        #expect(withdrawing.register(draft) == [])
    }
    let tBin = try Bin()
    let tBlocker = tBin.folder.path(t.folder.lastPathComponent)
    try FileManager.default.createDirectory(atPath: tBlocker, withIntermediateDirectories: false)
    try Data("keep".utf8).write(to: URL(filePath: "\(tBlocker)/notes.txt"))
    let tNotMoved = TrashFailure.notMoved(path: t.folder.filePath, reason: "Directory not empty")
    let closeA = try #require(withdrawing.requestClose(a.id).question(about: a.id))
    #expect(withdrawing.requestQuit() == [])
    let trashT = try #require(withdrawing.begin(.trash, on: t.id).started)
    #expect(withdrawing.complete(trashT.perform(movingToTrash: tBin.move)) == [.trashFailed(t.id, tNotMoved), .replyToQuit(false)])
    #expect(withdrawing.begin(.trash, on: a.id) == .deciding)
    let saveA = try #require(withdrawing.answer(.save(to: fixture.url("A.tack")), to: closeA).onlyRun)
    let savedA = withdrawing.complete(saveA.perform(movingToTrash: neverTrash))
    let receiptA = try #require(savedA.receipt(of: a.id))
    #expect(savedA == [.saved(a.id, receiptA), .closeWindow(a.id)])
    #expect(receiptA.board == fixture.url("A.tack"))

    // A question only the quit asked is withdrawn when the Trash fails, just before the quit's no: no
    // answer to it starts anything, and the next quit asks B a question of its own.
    let quitB = try #require(withdrawing.requestQuit().question(about: b.id))
    let trashTAgain = try #require(withdrawing.begin(.trash, on: t.id).started)
    #expect(withdrawing.complete(trashTAgain.perform(movingToTrash: tBin.move)) == [.trashFailed(t.id, tNotMoved), .withdraw(quitB), .replyToQuit(false)])
    for late in [CloseAnswer.trash, .save(to: fixture.url("Late.tack")), .copy(to: fixture.url("Late.tack")), .cancel] {
        #expect(withdrawing.answer(late, to: quitB) == [])
    }
    let quitBAgain = try #require(withdrawing.requestQuit().question(about: b.id))
    #expect(quitBAgain != quitB)

    // C's close, asked for while the quit's question is open, is asked about once the failed Trash
    // withdraws that question.
    #expect(withdrawing.requestClose(c.id) == [])
    let trashTLast = try #require(withdrawing.begin(.trash, on: t.id).started)
    let withdrawn = withdrawing.complete(trashTLast.perform(movingToTrash: tBin.move))
    _ = try #require(withdrawn.question(about: c.id, after: [.trashFailed(t.id, tNotMoved), .withdraw(quitBAgain), .replyToQuit(false)]))
    #expect(withdrawing.begin(.trash, on: c.id) == .deciding)
    #expect(tBin.moved == [])
}

/// A solid-colour image of `width` by `height` pixels; a different `shade` gives other pixels.
private func solidImage(width: Int, height: Int, shade: Int) throws -> CGImage {
    let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: CGFloat(shade % 256) / 255, green: 0.5, blue: 0.25, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(context.makeImage())
}

@Test("Images picked from the blank board and a drop on it each make one temporary board whose first round holds the images in one row in the order given, repeats and names kept; a round added later is one more round, the first kept and the other board left as it was; an image the import refuses makes no board, and leaves a board as it was, named by its path; a TIFF gives its first frame")
func pickerAndDropRounds() throws {
    let folder = try TemporaryFolder()
    let a = folder.path("a=b.png")
    let b = folder.path("B.png")
    try writeImage(a, width: 2, height: 3, shade: 1)
    try writeImage(b, width: 4, height: 5, shade: 2)
    let originals = try [a, b].map(fileBytes)
    let store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
    let none = DraftOwnership(store: store, held: [])
    let offer: [OfferedItem] = [b, a, b].map { .url(URL(filePath: $0)) }

    // A pick from the blank board and a drop on it are each an offer on the blank board.
    var drafts: [Draft] = []
    for _ in 0..<2 {
        guard case .startDraft(let requests) = BoardIntake.classify(offer, on: .blankBoard, drafts: none) else {
            Issue.record("[B, A, B] on the blank board did not start a temporary board")
            return
        }
        #expect(requests == [b, a, b].map { ImportRequest(source: URL(filePath: $0), label: nil) })
        drafts.append(try store.createDraft(requests).draft)
    }
    #expect(drafts[0].id != drafts[1].id)
    #expect(try listing(store.root.filePath) == drafts.map(\.id.rawValue).sorted())
    for draft in drafts {
        let listed = try tack("list", draft.boardURL.filePath, in: folder)
        #expect(listed.status == 0)
        let document = try #require(try JSONSerialization.jsonObject(with: Data(listed.stdout.utf8)) as? [String: Any])
        #expect(document["board"] as? String == draft.boardURL.filePath)
        #expect(document["revision"] as? Int == 1)
        #expect((document["marks"] as? [Any])?.count == 0)
        let rounds = try #require(document["rounds"] as? [[String: Any]])
        try #require(rounds.count == 1)
        #expect(rounds[0]["columns"] as? Int == 3)
        let panels = try #require(rounds[0]["panels"] as? [[String: Any]])
        #expect(panels.map { $0["row"] as? Int } == [0, 0, 0])
        #expect(panels.map { $0["column"] as? Int } == [0, 1, 2])
        #expect(panels.map { $0["label"] is NSNull } == [true, true, true])
        #expect(Set(panels.compactMap { $0["id"] as? String }).count == 3)
        #expect(try panels.map { try fileBytes(try #require($0["image"] as? String)) } == [originals[1], originals[0], originals[1]])
    }
    #expect(try [a, b].map(fileBytes) == originals)

    // [A] dropped on the first board is one more round of one panel; the other board stays at 1.
    var session = DraftSession()
    for draft in drafts {
        #expect(session.register(draft) == [])
    }
    let held = DraftOwnership(store: store, held: Set(drafts.map(\.id)))
    guard case .addRound(to: drafts[0].id, let more) = BoardIntake.classify([.url(URL(filePath: a))], on: .draft(drafts[0].id), drafts: held) else {
        Issue.record("[A] on a temporary board did not add a round")
        return
    }
    let firstRound = try BoardFolder.open(at: drafts[0].boardURL).read().rounds
    let drop = Drop(more, on: .initial)
    let add = try #require(session.begin(.add(drop), on: drafts[0].id).started)
    let added = session.complete(add.perform(movingToTrash: neverTrash))
    #expect(added == [.added(drafts[0].id, try addedRound(drop, on: drafts[0]))])
    let grown = try BoardFolder.open(at: drafts[0].boardURL).read()
    #expect(grown.revision == Revision(2))
    #expect(Array(grown.rounds.prefix(1)) == firstRound)
    #expect(grown.rounds.count == 2 && grown.rounds[1].columns.value == 1 && grown.rounds[1].panels.count == 1)
    #expect(try BoardFolder.open(at: drafts[1].boardURL).read().revision == Revision(1))

    // Nothing offered refuses; an image the import refuses, with a good one before it, makes no
    // board on the blank board and leaves a board as it was, each named by its path.
    for target in [DropTarget.blankBoard, .draft(drafts[1].id)] {
        #expect(BoardIntake.classify([], on: target, drafts: held) == .refused(.filesOnly))
    }
    try Data("just text\n".utf8).write(to: URL(filePath: folder.path("plain.png")))
    try writeImage(folder.path("rotated.jpg"), width: 8, height: 6, type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
    try writeImage(folder.path("wide.png"), width: 16385, height: 1)
    // The first half of a whole PNG and of a whole JPEG: their headers read, their end markers missing.
    for name in ["cut.png", "cut.jpg"] {
        let whole = folder.path("whole-" + name)
        try writeImage(whole, width: 400, height: 300, shade: 11, type: name.hasSuffix("png") ? .png : .jpeg)
        let bytes = try fileBytes(whole)
        try bytes.prefix(bytes.count / 2).write(to: URL(filePath: folder.path(name)))
    }
    let refusals: [(name: String, error: TackError)] = [
        ("plain.png", .notAnImage(path: folder.path("plain.png"))),
        ("cut.png", .imageTruncated(path: folder.path("cut.png"))),
        ("cut.jpg", .imageTruncated(path: folder.path("cut.jpg"))),
        ("rotated.jpg", .imageNotUpright(path: folder.path("rotated.jpg"), orientation: 6)),
        ("wide.png", .imageTooLarge(path: folder.path("wide.png"), width: 16385, height: 1)),
    ]
    let boardFile = drafts[1].boardURL.appending(path: "board.json").filePath
    let boardBefore = try fileBytes(boardFile)
    let stored = try listing(store.root.filePath)
    for refusal in refusals {
        let images = [a, folder.path(refusal.name)].map { ImportRequest(source: URL(filePath: $0), label: nil) }
        #expect(throws: DraftStoreError.tack(refusal.error)) { try store.createDraft(images) }
        #expect(try listing(store.root.filePath) == stored, "\(refusal.name)")
        let failing = try #require(session.begin(.add(Drop(images, on: .initial)), on: drafts[1].id).started)
        #expect(session.complete(failing.perform(movingToTrash: neverTrash)) == [.addFailed(drafts[1].id, .tack(refusal.error), .notCommitted)])
        #expect(try fileBytes(boardFile) == boardBefore, "\(refusal.name)")
    }

    // With its thumbnails folder moved aside and a file in its place, a round added to the other
    // board commits, with one warning for each image the board shows, first use first.
    let thumbnails = drafts[1].boardURL.appending(path: "thumbnails").filePath
    try FileManager.default.moveItem(atPath: thumbnails, toPath: folder.path("thumbnails-aside"))
    try Data("not a folder".utf8).write(to: URL(filePath: thumbnails))
    let c = folder.path("C.png")
    try writeImage(c, width: 6, height: 7, shade: 3)
    let blocked = try #require(session.begin(.add(Drop([ImportRequest(source: URL(filePath: c), label: nil)], on: .initial)), on: drafts[1].id).started)
    let warned = session.complete(blocked.perform(movingToTrash: neverTrash))
    let blockedBoard = try BoardFolder.open(at: drafts[1].boardURL).read()
    #expect(blockedBoard.revision == Revision(2))
    try #require(blockedBoard.rounds.count == 2)
    let shown = blockedBoard.rounds[0].panels.prefix(2).map(\.image) + blockedBoard.rounds[1].panels.map(\.image)
    #expect(try shown.map { try fileBytes("\(drafts[1].boardURL.filePath)/\($0.path)") } == [originals[1], originals[0], try fileBytes(c)])
    #expect(warned == [.added(drafts[1].id, AddedRound(board: blockedBoard, round: blockedBoard.rounds[1], thumbnailWarnings: shown.map {
        ThumbnailWarning(image: $0, error: .io(operation: "open", path: thumbnails, errno: ENOTDIR))
    }))])
    #expect(try fileBytes(thumbnails) == Data("not a folder".utf8))
    let relisted = try tack("list", drafts[1].boardURL.filePath, in: folder)
    #expect(relisted.status == 0)
    let relistedDocument = try #require(try JSONSerialization.jsonObject(with: Data(relisted.stdout.utf8)) as? [String: Any])
    #expect(relistedDocument["revision"] as? Int == 2)
    #expect((relistedDocument["rounds"] as? [Any])?.count == 2)

    // A TIFF of two frames, 3 by 4 and 7 by 8, adds its first.
    let tiff = folder.path("two.tiff")
    let destination = try #require(CGImageDestinationCreateWithURL(URL(filePath: tiff) as CFURL, UTType.tiff.identifier as CFString, 2, nil))
    for (shade, size) in [(3, 4), (7, 8)].enumerated() {
        CGImageDestinationAddImage(destination, try solidImage(width: size.0, height: size.1, shade: shade + 5), nil)
    }
    try #require(CGImageDestinationFinalize(destination))
    let framed = try store.createDraft([ImportRequest(source: URL(filePath: tiff), label: nil)]).added
    #expect(framed.round.panels.map { [$0.size.width, $0.size.height] } == [[3, 4]])
}

@Test("A failed add's drop is taken as committed, as not committed, or as one whose round may have been removed, only when the draft's record names the drop's own round; a record naming another round or no drop, or one that cannot be read, leaves what came of the drop unknown")
func dropCommitMatchesOnlyTheDropsOwnRound() {
    let round = RoundID.generate()
    let other = RoundID.generate()
    let unreadable = DraftStoreError.notADraft(folder: "/drafts/one", .recordMissing)
    #expect(DropCommit(of: round, given: .success(.committed(round))) == .committed)
    #expect(DropCommit(of: round, given: .success(.notCommitted(round))) == .notCommitted)
    #expect(DropCommit(of: round, given: .success(.mayHaveBeenRemoved(round))) == .mayHaveBeenRemoved)
    #expect(DropCommit(of: round, given: .success(.committed(other))) == .recordNamesOther(.committed(other)))
    #expect(DropCommit(of: round, given: .success(.notCommitted(other))) == .recordNamesOther(.notCommitted(other)))
    #expect(DropCommit(of: round, given: .success(nil)) == .recordNamesOther(nil))
    #expect(DropCommit(of: round, given: .failure(unreadable)) == .unreadable(unreadable))
}

@Test("While an add runs on a temporary board, another add and a save do not start; a failed add ends with the store's error and whether its drop committed, read from the draft's record under its lease, and the board takes work again; a completion given after another operation began changes nothing; only the same drop is added again, once, but not after tack add added a round, and a drop whose image is gone since is the round it added; a record that cannot be written leaves what came of a drop unknown; a board rolled back below the revision a drop began on refuses it")
func serializedImportAndReconciliation() throws {
    let fixture = try SessionFixture()
    let drop = fixture.drop("b.png")
    let dID: DraftID
    do {
        var session = DraftSession()
        let d = try fixture.draft()
        dID = d.id
        #expect(session.register(d) == [])
        let images = d.boardURL.appending(path: "images").filePath
        let stored = try listing(images)

        // While an add runs, a second add and a save do not start, and nothing waits to run.
        let first = try #require(session.begin(.add(drop), on: d.id).started)
        #expect(session.begin(.add(fixture.drop("c.png")), on: d.id) == .busy(.adding))
        #expect(session.begin(.save(to: fixture.url("D.tack")), on: d.id) == .busy(.adding))

        // An add the images folder refuses ends with the store's error; the drop was recorded and
        // did not commit, and nothing else is written.
        try #require(chmod(images, 0o555) == 0)
        let refused = first.perform(movingToTrash: neverTrash)
        try #require(chmod(images, 0o755) == 0)
        #expect(session.complete(refused)
            == [.addFailed(d.id, .tack(.io(operation: "copy", path: fixture.folder.path("b.png"), errno: EACCES)), .notCommitted)])
        #expect(try BoardFolder.open(at: d.boardURL).read().revision == Revision(1))
        #expect(try listing(images) == stored)
        #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("D.tack")))

        // The same drop begun again is a second operation, and the board takes it: the first one's
        // completion, given while it runs, changes nothing.
        let retry = try #require(session.begin(.add(drop), on: d.id).started)
        #expect(session.complete(refused) == [])
        #expect(session.begin(.trash, on: d.id) == .busy(.adding))
        let committed = retry.perform(movingToTrash: neverTrash)
        // Before its completion is given, the draft's record and board say the drop committed, once.
        #expect(try d.lastDrop() == .committed(drop.round))
        let added = try addedRound(drop, on: d)
        #expect(added.board.revision == Revision(2))
        #expect(added.board.rounds.count == 2)
        #expect(session.complete(committed) == [.added(d.id, added)])
        #expect(session.complete(committed) == [])
        #expect(try BoardFolder.open(at: d.boardURL).read() == added.board)

        // A round tack add adds is not the drop's: the drop is still the one committed.
        #expect(try tack("add", d.boardURL.filePath, "c.png", in: fixture.folder).status == 0)
        #expect(try d.lastDrop() == .committed(drop.round))
    }
    // With the lease let go, the scan finds the board at tack add's revision, the drop committed.
    #expect(try fixture.store.recoverableDrafts().map(\.name) == [dID.rawValue])
    #expect(try fixture.store.recoverableDrafts().map(\.state) == [.recoverable(revision: Revision(3), lastDrop: .committed(drop.round))])

    // Reopened, the drop added again with its image gone is the round it added: nothing is written.
    do {
        var session = DraftSession()
        let d = try fixture.store.openDraft(dID)
        #expect(session.register(d) == [])
        try FileManager.default.removeItem(atPath: fixture.folder.path("b.png"))
        let manifest = d.boardURL.appending(path: "board.json").filePath
        let before = try fileBytes(manifest)
        let board = try BoardFolder.open(at: d.boardURL).read()
        let round = try #require(board.rounds.first { $0.id == drop.round })
        let again = try #require(session.begin(.add(drop), on: d.id).started)
        #expect(session.complete(again.perform(movingToTrash: neverTrash)) == [.added(d.id, AddedRound(board: board, round: round, wasThere: true, thumbnailWarnings: []))])
        #expect(try fileBytes(manifest) == before)
    }

    var session = DraftSession()
    let e = try fixture.draft()
    #expect(session.register(e) == [])
    let images = e.boardURL.appending(path: "images").filePath
    let manifest = e.boardURL.appending(path: "board.json").filePath

    // A drop the images folder refuses, then added again once, adds its round once. One refused before a
    // round tack add adds is not that round, may have been removed, and is not added.
    let pending = fixture.drop("d.png")
    let failing = try #require(session.begin(.add(pending), on: e.id).started)
    try #require(chmod(images, 0o555) == 0)
    let refused = failing.perform(movingToTrash: neverTrash)
    try #require(chmod(images, 0o755) == 0)
    #expect(session.complete(refused)
        == [.addFailed(e.id, .tack(.io(operation: "copy", path: fixture.folder.path("d.png"), errno: EACCES)), .notCommitted)])
    #expect(try e.lastDrop() == .notCommitted(pending.round))
    let atOne = try fileBytes(manifest)
    #expect(try tack("add", e.boardURL.filePath, "c.png", in: fixture.folder).status == 0)
    let atTwo = try fileBytes(manifest)
    #expect(try e.lastDrop() == .mayHaveBeenRemoved(pending.round))
    let tooLate = try #require(session.begin(.addAgain(pending), on: e.id).started)
    #expect(session.complete(tooLate.perform(movingToTrash: neverTrash))
        == [.addFailed(e.id, .notAddedAgain(.mayHaveBeenRemoved(pending.round)), .mayHaveBeenRemoved)])
    #expect(try fileBytes(manifest) == atTwo)
    try atOne.write(to: URL(filePath: manifest))
    let retried = try #require(session.begin(.addAgain(pending), on: e.id).started)
    let retriedOutcome = retried.perform(movingToTrash: neverTrash)
    let pendingAdded = try addedRound(pending, on: e)
    #expect(pendingAdded.board.revision == Revision(2))
    #expect(pendingAdded.board.rounds.map(\.id).filter { $0 == pending.round }.count == 1)
    #expect(session.complete(retriedOutcome) == [.added(e.id, pendingAdded)])
    #expect(try tack("add", e.boardURL.filePath, "c.png", in: fixture.folder).status == 0)

    // A drop whose record cannot be written: the record still names the drop before, so what came
    // of this one is unknown, and the board is as it was.
    let unrecorded = fixture.drop("c.png")
    let unwritable = try #require(session.begin(.add(unrecorded), on: e.id).started)
    let atThree = try fileBytes(manifest)
    try #require(chmod(e.folder.filePath, 0o555) == 0)
    let unknown = unwritable.perform(movingToTrash: neverTrash)
    try #require(chmod(e.folder.filePath, 0o755) == 0)
    let unknownEffects = session.complete(unknown)
    try #require(unknownEffects.count == 1)
    guard case .addFailed(e.id, .tack(.io(operation: "create", path: let temporary, errno: EACCES)), .recordNamesOther(.committed(pending.round))) = unknownEffects[0] else {
        Issue.record("\(unknownEffects[0]) is not the refused record write, the drop before still named")
        return
    }
    let temporaryName = String(temporary.dropFirst(e.folder.filePath.count + 1))
    #expect(temporary.hasPrefix(e.folder.filePath + "/"))
    #expect(temporaryName.hasPrefix(".draft.json.") && temporaryName.hasSuffix(".tmp"))
    #expect(UUID(uuidString: String(temporaryName.dropFirst(".draft.json.".count).dropLast(".tmp".count))) != nil)
    #expect(try fileBytes(manifest) == atThree)
    #expect(try listing(e.folder.filePath) == ["Untitled.tack", "draft.json"])

    // A drop that commits at 4, then one begun at 4 that the images folder refuses: with board.json
    // put back as it was at 3, the board is behind the revision the last drop began on, and both
    // the lookup and the drop added again refuse.
    let fourth = fixture.drop("a.png")
    let fourthRun = try #require(session.begin(.add(fourth), on: e.id).started)
    let fourthOutcome = fourthRun.perform(movingToTrash: neverTrash)
    #expect(session.complete(fourthOutcome) == [.added(e.id, try addedRound(fourth, on: e))])
    let late = fixture.drop("d.png")
    let lateRun = try #require(session.begin(.add(late), on: e.id).started)
    try #require(chmod(images, 0o555) == 0)
    let lateOutcome = lateRun.perform(movingToTrash: neverTrash)
    try #require(chmod(images, 0o755) == 0)
    #expect(session.complete(lateOutcome)
        == [.addFailed(e.id, .tack(.io(operation: "copy", path: fixture.folder.path("d.png"), errno: EACCES)), .notCommitted)])
    try atThree.write(to: URL(filePath: manifest))
    let rolledBack = DraftStoreError.notADraft(folder: e.folder.filePath, .boardRolledBack(revision: Revision(3), base: Revision(4)))
    #expect(throws: rolledBack) { try e.lastDrop() }
    let lateAgain = try #require(session.begin(.add(late), on: e.id).started)
    #expect(session.complete(lateAgain.perform(movingToTrash: neverTrash)) == [.addFailed(e.id, rolledBack, .unreadable(rolledBack))])
    #expect(try fileBytes(manifest) == atThree)
    #expect(try listing(e.folder.filePath) == ["Untitled.tack", "draft.json"])
}

@Test("Save As copies a temporary board, its mark too, into a board of its own while Save and Trash wait, and the board stays temporary and held; a copy of a board missing an image names the image and leaves nothing; Save refuses a name in use, also one taken after Save was asked for, and a place inside a board, the board itself or the store, also through a link, and a board no round was ever added to, each left as it was; a save moves the board's own folder once and keeps its receipt until it is given; a folder a save leaves holding more is named, and the scan finds the board saved and no temporary copy; a saved board that cannot be read is still saved; Trash refuses a folder put in another's place; a copy a crash left is never a board")
func moveCopyAndOwnership() throws {
    let fixture = try SessionFixture()
    let folder = fixture.folder
    let nobody = DraftOwnership(store: fixture.store, held: [])
    var session = DraftSession()
    let d = try fixture.draft()
    #expect(session.register(d) == [])
    let firstPanel = try #require(try BoardFolder.open(at: d.boardURL).read().rounds.first?.panels.first).id
    try writeRectBatch("mark.json", revision: 1, id: "m-00000000-0000-4000-8000-000000000001", on: firstPanel, in: folder)
    #expect(try tack("mark", d.boardURL.filePath, "mark.json", in: folder).status == 0)
    let marked = try BoardFolder.open(at: d.boardURL).read()
    #expect(marked.revision == Revision(2) && marked.marks.count == 1)

    // Save As runs while Save and Trash wait. The copy is a board of its own, images and all, and
    // the board stays temporary, its lease held.
    let c = fixture.url("C.tack")
    let copy = try #require(session.begin(.copy(to: c), on: d.id).started)
    #expect(session.begin(.save(to: fixture.url("S.tack")), on: d.id) == .busy(.copying))
    #expect(session.begin(.trash, on: d.id) == .busy(.copying))
    let copied = session.complete(copy.perform(movingToTrash: neverTrash))
    let copyReceipt = try #require(copied.copyReceipt(of: d.id))
    #expect(copied == [.copied(d.id, copyReceipt)])
    #expect(copyReceipt.board == c && copyReceipt.revision == Revision(2))
    #expect(try BoardFolder.open(at: c).read() == marked)
    let storedImages = try listing(d.boardURL.appending(path: "images").filePath)
    #expect(try listing(c.appending(path: "images").filePath) == storedImages)
    for name in storedImages {
        #expect(try entryIdentity(c.appending(path: "images/\(name)").filePath) != entryIdentity(d.boardURL.appending(path: "images/\(name)").filePath))
    }
    #expect(throws: DraftStoreError.inUse(draft: d.folder.filePath)) { try fixture.store.openDraft(d.id) }
    #expect(try tack("add", c.filePath, "c.png", in: folder).status == 0)
    #expect(try BoardFolder.open(at: c).read().revision == Revision(3))
    #expect(try BoardFolder.open(at: d.boardURL).read() == marked)

    // A copy of a board missing an image it names refuses by the image's path, and leaves nothing.
    let damaged = try fixture.draft()
    #expect(session.register(damaged) == [])
    let damagedBoard = try BoardFolder.open(at: damaged.boardURL)
    let damagedImage = damagedBoard.path(of: try #require(try damagedBoard.read().rounds.first?.panels.first).image)
    try FileManager.default.removeItem(atPath: damagedImage)
    let beside = try listing(folder.url.filePath)
    let refusedCopy = try #require(session.begin(.copy(to: fixture.url("C2.tack")), on: damaged.id).started)
    #expect(session.complete(refusedCopy.perform(movingToTrash: neverTrash))
        == [.copyFailed(damaged.id, .failed(.copyRefused(path: damagedImage, .imageMissing)))])
    #expect(try listing(folder.url.filePath) == beside)
    #expect(try listing(damaged.folder.filePath) == ["Untitled.tack", "draft.json"])

    // Save refuses a file, a folder and a link leading nowhere at its name, and a place inside a
    // board, the board itself or the store, also through a link: all stay as they were.
    try Data("a file".utf8).write(to: fixture.url("File.tack"))
    try FileManager.default.createDirectory(atPath: folder.path("Folder.tack"), withIntermediateDirectories: false)
    try #require(symlink(folder.path("Nowhere.tack"), folder.path("Dangling.tack")) == 0)
    try #require(symlink(folder.path("Taken.tack"), folder.path("IntoTaken")) == 0)
    try #require(symlink(fixture.store.root.filePath, folder.path("IntoStore")) == 0)
    let occupied = try ["File.tack", "Folder.tack", "Dangling.tack"].map { try entryIdentity(folder.path($0)) }
    let stored = fixture.store.root.appending(path: "Stored.tack").filePath
    let refusedSaves: [(URL, SaveFailure)] = [
        (fixture.url("File.tack"), .collision(path: folder.path("File.tack"))),
        (fixture.url("Folder.tack"), .collision(path: folder.path("Folder.tack"))),
        (fixture.url("Dangling.tack"), .collision(path: folder.path("Dangling.tack"))),
        (d.boardURL.appending(path: "Inner.tack"),
         .unsafePlacement(destination: d.boardURL.appending(path: "Inner.tack").filePath, container: d.boardURL.filePath)),
        (fixture.store.root.appending(path: "Stored.tack"), .unsafePlacement(destination: stored, container: fixture.store.root.filePath)),
        // Through a link, the store names the destination as given and the container as it is.
        (fixture.url("IntoTaken/Inner.tack"),
         .unsafePlacement(destination: folder.path("IntoTaken/Inner.tack"), container: folder.path("Taken.tack"))),
        (fixture.url("IntoStore/Stored.tack"),
         .unsafePlacement(destination: folder.path("IntoStore/Stored.tack"), container: fixture.store.root.filePath)),
    ]
    let dIdentity = try entryIdentity(d.boardURL.filePath)
    for (destination, failure) in refusedSaves {
        let save = try #require(session.begin(.save(to: destination), on: d.id).started)
        #expect(session.complete(save.perform(movingToTrash: neverTrash)) == [.saveFailed(d.id, failure)], "\(destination.filePath)")
    }
    #expect(try ["File.tack", "Folder.tack", "Dangling.tack"].map { try entryIdentity(folder.path($0)) } == occupied)
    #expect(try fileBytes(folder.path("File.tack")) == Data("a file".utf8))
    #expect(try listing(folder.path("Folder.tack")) == [])
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.path("Dangling.tack")) == folder.path("Nowhere.tack"))
    #expect(try listing(folder.path("Taken.tack")) == ["board.json", "images"])
    #expect(!FileManager.default.fileExists(atPath: stored))

    // A board made at the name after Save was asked for is a name in use too.
    let late = fixture.url("Late.tack")
    let lateSave = try #require(session.begin(.save(to: late), on: d.id).started)
    #expect(try tack("new", "Late.tack", in: folder).status == 0)
    let (lateIdentity, lateBoard) = (try entryIdentity(late.filePath), try fileBytes(folder.path("Late.tack/board.json")))
    #expect(session.complete(lateSave.perform(movingToTrash: neverTrash)) == [.saveFailed(d.id, .collision(path: late.filePath))])
    #expect(try entryIdentity(late.filePath) == lateIdentity && fileBytes(folder.path("Late.tack/board.json")) == lateBoard)
    #expect(try entryIdentity(d.boardURL.filePath) == dIdentity)
    #expect(try BoardFolder.open(at: d.boardURL).read() == marked)

    // A save moves the board's own folder. Its receipt is kept until its completion is given, once;
    // the board is not moved again.
    let s = fixture.url("S.tack")
    let save = try #require(session.begin(.save(to: s), on: d.id).started)
    let saved = save.perform(movingToTrash: neverTrash)
    #expect(try entryIdentity(s.filePath) == dIdentity)
    #expect(!FileManager.default.fileExists(atPath: d.folder.filePath))
    let savedEffects = session.complete(saved)
    let receipt = try #require(savedEffects.receipt(of: d.id))
    #expect(savedEffects == [.saved(d.id, receipt)])
    #expect(receipt.board == s && receipt.folderLeft == nil)
    #expect(session.complete(saved) == [])
    #expect(session.begin(.save(to: fixture.url("T.tack")), on: d.id) == .retired(.saved(board: s)))
    #expect(try entryIdentity(s.filePath) == dIdentity)
    #expect(!FileManager.default.fileExists(atPath: folder.path("T.tack")))

    // Unreadable, the saved board is still saved, never temporary again, and is opened as a saved
    // board, whose window names what is wrong with it.
    try #require(chmod(s.filePath, 0o000) == 0)
    #expect(session.begin(.add(fixture.drop("c.png")), on: d.id) == .retired(.saved(board: s)))
    #expect(BoardIntake.resolve(s, origin: .urlEvent, drafts: nobody) == .open(ResolvedBoard(path: s.filePath, origin: .urlEvent)))
    let unreadable = BoardIntake.classify([.url(s)], on: .blankBoard, drafts: nobody)
    try #require(chmod(s.filePath, 0o755) == 0)
    guard case .refused(.board(let unreadableError)) = unreadable else {
        Issue.record("\(unreadable) is not BoardFolder's refusal of the saved board")
        return
    }
    // BoardFolder.open takes a board.json it may not look up for one that is not there.
    withKnownIssue("BoardFolder.open names a board folder it may not search as missing board.json, not by its permission error") {
        #expect(unreadableError != .notABoard(path: s.filePath, missing: "board.json"))
    }

    // A save that leaves the draft's folder holding an entry the draft did not make names it, and
    // the folder stays. With its lease let go, the scan finds that board saved, and none of D.
    let s3 = fixture.url("S3.tack")
    let leftID: DraftID
    do {
        var other = DraftSession()
        let left = try fixture.draft()
        leftID = left.id
        #expect(other.register(left) == [])
        try Data("kept".utf8).write(to: left.folder.appending(path: "notes.txt"))
        let leftSave = try #require(other.begin(.save(to: s3), on: left.id).started)
        let leftEffects = other.complete(leftSave.perform(movingToTrash: neverTrash))
        let leftReceipt = try #require(leftEffects.receipt(of: left.id))
        #expect(leftEffects == [.saved(left.id, leftReceipt)])
        #expect(leftReceipt.board == s3 && leftReceipt.folderLeft == .unknownEntries(["notes.txt"]))
        #expect(other.begin(.save(to: fixture.url("S4.tack")), on: left.id) == .retired(.saved(board: s3)))
        #expect(try listing(left.folder.filePath) == ["draft.json", "notes.txt"])
    }
    let scanned = try fixture.store.recoverableDrafts()
    let expected: [(String, FoundState)] = [
        (damaged.id.rawValue, .inUse),
        (leftID.rawValue, .saved(board: s3.filePath, folderLeft: .unknownEntries(["notes.txt"]))),
    ].sorted { $0.0 < $1.0 }
    #expect(scanned.map(\.name) == expected.map(\.0))
    #expect(scanned.map(\.state) == expected.map(\.1))

    // Trash refuses a folder put in another draft's place: nothing goes to the Trash, both stay.
    let replaced = try fixture.draft()
    #expect(session.register(replaced) == [])
    let aside = folder.path("aside")
    try FileManager.default.moveItem(atPath: replaced.folder.filePath, toPath: aside)
    try FileManager.default.createDirectory(atPath: replaced.folder.filePath, withIntermediateDirectories: false)
    try Data("another".utf8).write(to: replaced.folder.appending(path: "draft.json"))
    let (asideIdentity, substitute) = (try entryIdentity(aside), try entryIdentity(replaced.folder.filePath))
    let bin = try Bin()
    let trash = try #require(session.begin(.trash, on: replaced.id).started)
    #expect(session.complete(trash.perform(movingToTrash: bin.move))
        == [.trashFailed(replaced.id, .refused(.notADraft(folder: replaced.folder.filePath, .folderReplaced)))])
    #expect(bin.moved == [])
    #expect(try entryIdentity(aside) == asideIdentity && entryIdentity(replaced.folder.filePath) == substitute)
    #expect(try listing(aside) == ["Untitled.tack", "draft.json"])
    #expect(try fileBytes(replaced.folder.appending(path: "draft.json").filePath) == Data("another".utf8))

    // A copy a crash left beside its destination is a folder, never a board.
    let staging = folder.path(".tack-\(UUID().uuidString.lowercased()).copying")
    try FileManager.default.copyItem(atPath: c.filePath, toPath: staging)
    #expect(BoardIntake.classify([.url(URL(filePath: staging))], on: .blankBoard, drafts: nobody) == .refused(.folder(path: staging)))

    // Save refuses a temporary board no round was ever added to, as a crash in its first drop
    // leaves one, though the store would move it: nothing is made at the destination.
    try Data("not an image".utf8).write(to: fixture.url("notes.png"))
    let empty = try fixture.store.reserveDraft()
    do {
        let created = try empty.createBoard()
        #expect(throws: DraftStoreError.self) { try empty.addFirstRound([fixture.request("notes.png")], to: created) }
    }
    #expect(try BoardFolder.open(at: empty.boardURL).read().revision == Revision(0))
    #expect(session.register(empty) == [])
    let emptySave = try #require(session.begin(.save(to: fixture.url("E.tack")), on: empty.id).started)
    #expect(session.complete(emptySave.perform(movingToTrash: neverTrash)) == [.saveFailed(empty.id, .emptyBoard)])
    #expect(!FileManager.default.fileExists(atPath: folder.path("E.tack")))
    #expect(try listing(empty.folder.filePath) == ["Untitled.tack", "draft.json"])

    // A board a crash left before its record named it: the store's Trash refuses the board it did
    // not record, and Save refuses the empty board, so a quit asking about it is answered no.
    var unrecordedSession = DraftSession()
    let unrecorded = try fixture.store.reserveDraft()
    _ = try unrecorded.createBoard()
    #expect(unrecordedSession.register(unrecorded) == [])
    let unrecordedSave = try #require(unrecordedSession.begin(.save(to: fixture.url("U.tack")), on: unrecorded.id).started)
    #expect(unrecordedSession.complete(unrecordedSave.perform(movingToTrash: neverTrash)) == [.saveFailed(unrecorded.id, .emptyBoard)])
    let quit = try #require(unrecordedSession.requestQuit().question(about: unrecorded.id))
    let unrecordedTrash = try #require(unrecordedSession.answer(.trash, to: quit).onlyRun)
    let unrecordedBin = try Bin()
    #expect(unrecordedSession.complete(unrecordedTrash.perform(movingToTrash: unrecordedBin.move)) == [
        .trashFailed(unrecorded.id, .refused(.notADraft(folder: unrecorded.folder.filePath, .holdsMore(["Untitled.tack"])))),
        .replyToQuit(false),
    ])
    #expect(unrecordedBin.moved == [])
    #expect(!FileManager.default.fileExists(atPath: folder.path("U.tack")))
    #expect(try listing(unrecorded.folder.filePath) == ["Untitled.tack", "draft.json"])
}

/// A temporary board made of images dropped on the blank board, the window that shows it, also once it is saved, and what the
/// app does for both, at once.
private final class DroppedBoard {
    let fixture: SessionFixture
    private var routing: AppRouting
    private var window: WindowID?
    private(set) var url = URL(filePath: "/")
    private(set) var status = BoardStatus()
    private(set) var editing = BoardEditing()
    /// What the clipboard has, by its types.
    var clipboard: [UTType: Data] = [:]
    /// The files made of the images pasted.
    private(set) var pastedFiles: [PastedFile] = []
    /// What the window said last.
    private(set) var news: WindowNews?

    /// Drops the images `names` together on the blank board, or with none leaves it blank. What came of the drop is given
    /// twice, once the window has read the board.
    init(_ names: String...) throws {
        fixture = try SessionFixture()
        routing = AppRouting(bench: false, store: fixture.store)
        for case .window(.showBlankBoard(let blank, _)) in routing.newBoard(minimized: []) { window = blank }
        guard !names.isEmpty else { return }
        let picked = routing.pick(names.map { .url(fixture.url($0)) }, from: window)
        guard case .window(.lookUp(let request, let offer, let target))? = picked.first else { preconditionFailure("\(picked)") }
        let resolved = routing.resolved(request, Resolution(offer, on: target, drafts: routing.drafts), active: true)
        guard case .open(let opening)? = resolved.first else { preconditionFailure("\(resolved)") }
        let made = opening.perform()
        try take(routing.opened(made, active: true))
        try take(routing.opened(made, active: true))
    }

    private func read() throws {
        _ = status.apply(.success(try readSnapshot(url.filePath)))
        editing.read(status)
    }

    private func take(_ effects: [AppEffect]) throws {
        for effect in effects {
            switch effect {
            case .window(.openDraft(let opened, _, let path, _, _, _)):
                (window, url) = (opened, URL(filePath: path))
                try read()
            case .window(.replace(_, with: let next, let path, _, _)):
                (window, url) = (next, URL(filePath: path))
                (editing, status) = (BoardEditing(after: editing.history), BoardStatus(replacing: status, leaving: nil))
                try read()
            case .write(let operation): try take(routing.completed(operation.perform(movingToTrash: neverTrash), key: nil))
            case .copy(let copy): _ = routing.copied(copy.perform(), key: nil)
            case .edit(let write): try take(routing.edited(write.perform()))
            case .edited(let edit, let outcome, _): editing.ended(edit, outcome, in: status)
            case .dropped(let pieces, _): editing.dropped(pieces, in: status)
            case .open(let opening): try take(routing.opened(opening.perform(), active: true))
            case .convert(let paste):
                let completed = paste.perform()
                if case .success(let file) = completed.outcome { pastedFiles.append(file) }
                try take(routing.converted(completed, active: true))
            case .discard(let file): file.remove()
            case .window(.say(let said, _)): news = said
            default: break
            }
        }
    }

    func paste() throws {
        let copied = clipboard
        let reader = ClipboardReader(
            changeCount: { 1 }, types: { copied.keys.map(\.identifier) }, files: { [] }, bytes: { UTType($0).flatMap { copied[$0] } })
        guard let clipping = try reader.read() else { return }
        try take(routing.paste(clipping, on: try #require(window), showing: status.shownSheet?.id, in: status.shown?.folderID))
        if status.shown != nil { try read() }
    }

    func addAgain() throws { try take(routing.addAgain(on: try #require(window))) }

    /// How many of the files made of the images pasted are there still.
    var pastedFilesLeft: Int { pastedFiles.filter { FileManager.default.fileExists(atPath: $0.url.filePath) }.count }

    func save(to board: URL) throws { try take(routing.save(try #require(window), to: board)) }

    func copy(to board: URL) throws { try take(routing.copy(try #require(window), to: board)) }

    /// Has the edit of `commit` made and reads the board. False when there is none.
    func make(_ commit: BoardEditing.Commit) throws -> Bool {
        guard case .write(let edit) = commit else { return false }
        try take(routing.edit(edit, on: try #require(window)))
        try read()
        return true
    }

    func step(_ step: HistoryStep) throws -> Bool { try make(editing.step(step, in: status)) }

    /// The bytes of the image of each picture on the board, in order.
    func pictures() throws -> [Data] {
        try BoardFolder.open(at: url).read().rounds.flatMap(\.panels).map { try fileBytes(url.appending(path: $0.image.path).filePath) }
    }
}

@Test("Images dropped together are one edit to undo, once, however often the drop is delivered and whoever reads the board first, also once it is saved: undone, the sheet is empty and the board keeps its images, and made again the same round is there with the same ids and images")
func dropIsUndoneAfterTheSave() throws {
    let w = try DroppedBoard("a.png", "b.png")
    try w.save(to: w.fixture.url("S.tack"))
    let board = try BoardFolder.open(at: w.fixture.url("S.tack"))
    let dropped = try board.read(), pictures = try w.pictures()
    let images = try listing(w.fixture.folder.path("S.tack/images"))
    #expect(dropped.revision == Revision(1) && dropped.rounds.map(\.panels.count) == [2] && images.count == 2)

    #expect(try w.step(.undo))
    let undone = try board.read()
    #expect(undone.revision == Revision(2) && undone.rounds == [])
    #expect(try listing(w.fixture.folder.path("S.tack/images")) == images)
    #expect(try !w.step(.undo))
    #expect(try w.step(.redo))
    let again = try board.read()
    #expect(again.revision == Revision(3) && again.rounds == dropped.rounds)
    #expect(try w.pictures() == pictures)
    #expect(try !w.step(.redo))
}

@Test("An image pasted on the blank board, with the address it came from beside it, makes a temporary board of its very pixels, transparent ones too, with no label, and leaves no file of it outside the board")
func pastedImagesAreAddedAsTheyWere() throws {
    let red: [UInt8] = [200, 40, 20, 255], clear: [UInt8] = [0, 0, 0, 0]
    let w = try DroppedBoard()
    w.clipboard = [.tiff: try encoded([image([red, clear], width: 2)], as: .tiff), .url: Data("https://example.com/a.png".utf8)]
    try w.paste()
    #expect(w.pastedFiles.count == 1 && w.pastedFilesLeft == 0)
    let made = try BoardFolder.open(at: w.url).read()
    #expect(made.revision == Revision(1) && made.rounds.map { $0.panels.map(\.label) } == [[nil]])
    #expect(try w.pictures().map { try decoded($0).pixels } == [[red, clear]])
}

@Test("An image pasted on a temporary board that cannot be written then is added again as it was pasted, whatever was copied since, once. The file of it stays for as long as that is offered, and goes once it is added, or the board is saved without it")
func pastedImageIsAddedAgain() throws {
    let red: [UInt8] = [200, 40, 20, 255], blue: [UInt8] = [30, 50, 220, 255]
    let w = try DroppedBoard("a.png")
    let images = w.url.appending(path: "images").filePath
    /// Pastes an image of this one pixel while the board takes none.
    func fail(_ pixel: [UInt8]) throws {
        w.clipboard = [.png: try encoded([image([pixel], width: 1)], as: .png)]
        try #require(chmod(images, 0o555) == 0)
        try w.paste()
        try #require(chmod(images, 0o755) == 0)
    }
    try fail(red)
    #expect(w.news?.offers == [.addAgain])
    #expect(w.pastedFiles.count == 1 && w.pastedFilesLeft == 1)
    #expect(try BoardFolder.open(at: w.url).read().revision == Revision(1))
    w.clipboard = [.png: try encoded([image([blue], width: 1)], as: .png)]
    try w.addAgain()
    #expect(w.pastedFilesLeft == 0)
    try w.addAgain()
    #expect(try BoardFolder.open(at: w.url).read().rounds.map(\.panels.count) == [1, 1])
    #expect(try decoded(try #require(w.pictures().last)).pixels == [red])

    try fail(blue)
    #expect(w.pastedFiles.count == 2 && w.pastedFilesLeft == 1)
    try w.save(to: w.fixture.url("S.tack"))
    #expect(w.pastedFilesLeft == 0)
}

@Test("Deleting every picture of an image leaves its file on the board, also once that is saved, for undo to put them all back; a copy gets the images still named alone, and undo leaves it as it is")
func deletedImagesStayForUndo() throws {
    let w = try DroppedBoard("a.png", "b.png", "b.png")
    let whole = try BoardFolder.open(at: w.url).read(), pictures = try w.pictures()
    let panels = whole.rounds[0].panels
    #expect(panels[1].image == panels[2].image)
    var selection = BoardSelection()
    selection.read(w.status.shownSheet, in: w.status.shown?.folderID)
    selection.select(.picture(panels[1].id))
    selection.move(.right, extending: true)
    let deletion = try #require(w.editing.deletion(of: selection, in: w.status))
    #expect(deletion.question == "Delete 2 pictures?")
    #expect(try w.make(w.editing.make(deletion)))
    let (saved, copy) = (w.fixture.url("S.tack"), w.fixture.url("C.tack"))
    try w.save(to: saved)
    try w.copy(to: copy)
    func images(_ board: URL) throws -> Int { try listing(board.appending(path: "images").filePath).count }
    let files = [try images(saved), try images(copy)]
    #expect(files == [2, 1])

    #expect(try w.step(.undo))
    #expect(try BoardFolder.open(at: saved).read().rounds == whole.rounds)
    #expect(try w.pictures() == pictures)
    #expect(try BoardFolder.open(at: copy).read().rounds.map { $0.panels.map(\.id) } == [[panels[0].id]])
}
