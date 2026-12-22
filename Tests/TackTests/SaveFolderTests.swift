import Darwin
import Foundation
@testable import TackCore
import TackViewer
import Testing

/// The board folder's identity and the files a refused operation must leave alone.
private struct SourceFiles: Equatable {
    let board: [UInt64]
    let record: Data?
    let manifest: Data
    let images: [String: Data]

    init(_ url: URL, draft: Draft? = nil) throws {
        board = try identity(url.filePath)
        record = try draft.map { try fileBytes($0.folder.appending(path: "draft.json").filePath) }
        manifest = try fileBytes(url.appending(path: "board.json").filePath)
        let path = url.appending(path: "images").filePath
        let names = try listing(path)
        images = try Dictionary(uniqueKeysWithValues: names.map { ($0, try fileBytes("\(path)/\($0)")) })
    }
}

/// Two possible destinations beside a draft with one round.
private struct SaveFolders {
    let fixture: DraftFixture
    let draft: Draft
    let a: String
    let b: String
    let link: String

    init() throws {
        let fixture = try DraftFixture()
        self.fixture = fixture
        draft = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)]).draft
        a = fixture.folder.path("A")
        b = fixture.folder.path("B")
        link = fixture.folder.path("L")
        try #require(mkdir(a, 0o755) == 0)
        try #require(mkdir(b, 0o755) == 0)
    }

    func files() throws -> SourceFiles {
        try SourceFiles(draft.boardURL, draft: draft)
    }

    func redirect(to path: String) throws {
        try #require(unlink(link) == 0)
        try #require(symlink(path, link) == 0)
    }

    func checkEmpty() throws {
        #expect(try listing(a).isEmpty)
        #expect(try listing(b).isEmpty)
    }
}

@Test("A save refuses a link switched to another folder until that folder is chosen")
func saveRejectsSwitchedParentLink() throws {
    let folders = try SaveFolders()
    let before = try folders.files()
    let link = folders.link
    try #require(symlink(folders.a, link) == 0)
    let url = URL(filePath: "\(link)/S.tack")
    var session = DraftSession()
    let id = folders.draft.id
    let registered = session.register(folders.draft)
    #expect(registered == [])
    let choice = try ConfirmedDestination.confirming(url)
    let start = session.begin(.save(to: choice), on: id)
    guard case .run(let move) = start else {
        Issue.record("The save did not start")
        return
    }
    #expect(move.work == .save(to: choice))
    try folders.redirect(to: folders.b)

    let error = DraftStoreError.destinationFolderChanged(path: link)
    #expect(throws: error) { try folders.draft.move(to: choice) }
    #expect(error.message == "The save folder at \(link) changed. Nothing was saved. Choose the folder again.")
    let result = move.perform(movingToTrash: noTrash)
    let effects = session.complete(result)
    #expect(effects == [.saveFailed(id, .failed(error))])
    let replay = session.complete(result)
    #expect(replay == [])
    try folders.checkEmpty()
    #expect(try folders.files() == before)

    let fresh = try ConfirmedDestination.confirming(url)
    let retry = session.begin(.save(to: fresh), on: id)
    guard case .run(let next) = retry else {
        Issue.record("The fresh save did not start")
        return
    }
    let saved = DraftSaved(board: URL(filePath: "\(folders.b)/S.tack"), folderLeft: nil)
    let completed = session.complete(next.perform(movingToTrash: noTrash))
    #expect(completed == [.saved(id, saved)])
    #expect(try identity(saved.board.filePath) == before.board)
}

@Test("A draft copy refuses a new folder at the same path")
func draftCopyRejectsReplacedFolder() throws {
    let folders = try SaveFolders()
    let before = try folders.files()
    var session = DraftSession()
    let id = folders.draft.id
    let registered = session.register(folders.draft)
    #expect(registered == [])
    let closing = session.requestClose(id)
    guard case .prompt(let question) = closing.first else {
        Issue.record("Closing the draft did not ask about it")
        return
    }
    #expect(closing == [.prompt(question)])
    #expect(question.draft == id)
    let choice = try ConfirmedDestination.confirming(URL(filePath: "\(folders.a)/C.tack"))
    let answer = session.answer(.copy(to: choice), to: question)
    guard case .run(let copy) = answer.first else {
        Issue.record("The copy did not start")
        return
    }
    #expect(answer == [.run(copy)])
    #expect(copy.work == .copy(to: choice))
    let old = folders.fixture.folder.path("Old")
    try #require(rename(folders.a, old) == 0)
    try #require(mkdir(folders.a, 0o755) == 0)

    #expect(throws: DraftStoreError.destinationFolderChanged(path: folders.a)) {
        try folders.draft.copyBoard(to: choice)
    }
    let result = copy.perform(movingToTrash: noTrash)
    let effects = session.complete(result)
    guard case .prompt(let again) = effects.last else {
        Issue.record("The refused copy did not ask about closing again")
        return
    }
    let failure = SaveFailure.failed(.destinationFolderChanged(path: folders.a))
    #expect(effects == [.copyFailed(id, failure), .prompt(again)])
    #expect(again.draft == id && again != question)
    let replay = session.complete(result)
    #expect(replay == [])
    let cancelled = session.answer(.cancel, to: again)
    #expect(cancelled == [])
    #expect(throws: DraftStoreError.inUse(draft: folders.draft.folder.filePath)) {
        try folders.fixture.store.openDraft(id)
    }
    let later = session.requestClose(id)
    guard case .prompt(let held) = later.first else {
        Issue.record("The cancelled close did not leave the draft held")
        return
    }
    #expect(held.draft == id && held != again)
    let dismissed = session.answer(.cancel, to: held)
    #expect(dismissed == [])
    try folders.checkEmpty()
    #expect(try listing(old).isEmpty)
    #expect(try folders.files() == before)
}

@Test("A saved board copies through a changed link only when it reaches the same folder")
func savedCopyChecksConfirmedFolder() throws {
    let folders = try SaveFolders()
    let folder = folders.fixture.folder
    let store = folders.fixture.store
    let source = folder.url.appending(path: "Taken.tack")
    _ = try BoardFolder.create(at: source)
    let taken = try SourceFiles(source)
    let before = try folders.files()
    var routing = AppRouting(bench: false, store: store)
    let request = routing.request(source)
    guard case .window(.resolve(let token, let url)) = request.first else {
        Issue.record("The saved board was not requested")
        return
    }
    let resolution = Resolution(url, drafts: routing.drafts)
    let opened = routing.resolved(token, resolution, active: true)
    guard case .window(.openBoard(let window, _, _, _, _)) = opened.first else {
        Issue.record("The saved board did not open")
        return
    }
    var session = DraftSession()
    let registered = session.register(folders.draft)
    #expect(registered == [])
    try #require(symlink(folders.a, folders.link) == 0)
    let choice = try ConfirmedDestination.confirming(URL(filePath: "\(folders.link)/P.tack"))
    let start = routing.copy(window, to: choice)
    guard case .copy(let copy) = start.first else {
        Issue.record("Save As did not start")
        return
    }
    #expect(start == [.copy(copy)])
    try folders.redirect(to: folders.b)

    #expect(throws: DraftStoreError.destinationFolderChanged(path: folders.link)) {
        try store.copyBoard(at: source, to: choice)
    }
    let result = copy.perform()
    let effects = routing.copied(result, key: window)
    let failure = SaveFailure.failed(.destinationFolderChanged(path: folders.link))
    #expect(effects == [.window(.say(.notCopied(failure), on: window))])
    let replay = routing.copied(result, key: window)
    #expect(replay == [])
    #expect(routing.windows == [window])
    try folders.checkEmpty()
    #expect(try SourceFiles(source) == taken)
    #expect(try folders.files() == before)

    let alias = folder.path("Alias")
    try #require(symlink(folders.a, alias) == 0)
    try folders.redirect(to: alias)
    let copied = try store.copyBoard(at: source, to: choice)
    let destination = URL(filePath: "\(folders.a)/P.tack")
    #expect(copied == BoardCopied(board: destination, revision: Revision(0), flushFailed: nil, stagingLeft: nil))
    #expect(try identity(destination.filePath) != taken.board)
    #expect(try SourceFiles(source) == taken)
    let closing = session.requestClose(folders.draft.id)
    guard case .prompt(let question) = closing.first else {
        Issue.record("The original draft is no longer held")
        return
    }
    #expect(question.draft == folders.draft.id)
}

@Test("Confirmation names the missing parent or the file in place of a folder")
func unreadableParentStopsConfirmation() throws {
    let fixture = try HeldDraftsFixture()
    let folder = fixture.folder
    var routing = DraftRouting(store: fixture.store)
    let id = try fixture.hold("a.png", &routing)
    let before = try fixture.files(id)
    let watch = routing.watch(of: id)
    #expect(watch != nil)
    let missing = folder.path("Missing")
    let file = folder.path("File")
    try Data([1]).write(to: URL(filePath: file))
    let url = URL(filePath: "\(missing)/S.tack")
    let choices = [(url, missing, ENOENT), (URL(filePath: "\(file)/C.tack"), file, ENOTDIR)]
    var questions = Set<CloseQuestion>()
    for quitting in [false, true] {
        for (destination, parent, code) in choices {
            let closing = routing.close(id)
            guard case .prompt(let question) = closing.first else {
                Issue.record("Closing the draft did not ask about it")
                return
            }
            #expect(closing == [.prompt(question)])
            #expect(question.draft == id)
            let inserted = questions.insert(question).inserted
            #expect(inserted)
            if quitting {
                let quit = routing.requestQuit()
                #expect(quit == .later([]))
            }
            do throws(DraftStoreError) {
                _ = try ConfirmedDestination.confirming(destination)
                Issue.record("Confirmed a destination without a folder")
                return
            } catch {
                #expect(error == .tack(.io(operation: "stat", path: parent, errno: code)))
                let news = WindowNews.folderNotChecked(destination: destination, error)
                #expect(news.message == "Tack couldn’t check the save folder at \(parent). Choose a folder again.")
                #expect(news.details == "stat \(parent): \(code == ENOENT ? "No such file or directory" : "Not a directory").")
                #expect(news.offers == [])
                #expect(routing.question == question)
                let cancelled = routing.answer(.cancel, to: question)
                #expect(cancelled == (quitting ? [.replyToQuit(false)] : []))
                let replay = routing.answer(.cancel, to: question)
                #expect(replay == [])
                if quitting { routing.quitReplied() }
            }
            #expect(routing.question == nil)
            #expect(routing.drafts.held == [id])
            #expect(routing.watch(of: id) == watch)
            #expect(try fixture.files(id) == before)
        }
    }
    try #require(mkdir(missing, 0o755) == 0)
    let choice = try ConfirmedDestination.confirming(url)
    #expect(choice.url == url)
    #expect(try listing(missing).isEmpty)
    let retry = routing.begin(.save(to: choice), on: id)
    guard case .run(let save) = retry else {
        Issue.record("The save did not start after the folder was made")
        return
    }
    #expect(save.work == .save(to: choice))
}
