import AppKit
import TackCore
import TackViewer
import UniformTypeIdentifiers

/// Does what AppRouting gives: it owns the windows, the panels and sheets, and the two queues the work off the
/// main thread runs on, and tells routing what came of each. Never activates the app: a window comes to the
/// front of the screen while the app in front keeps the keyboard, unless routing gives the window the keyboard.
/// The windows' controllers call it for what happens in them; it lives as long as the process.
@MainActor
final class AppCoordinator {
    private var routing = AppRouting(bench: BenchSession.shared != nil, store: DraftStore(root: draftsRoot()))
    private var blankBoards: [WindowID: BlankBoardWindowController] = [:]
    private var boards: [WindowID: BoardWindowController] = [:]
    private var problems: [WindowID: ProblemWindow] = [:]
    private var recoveryWindow: RecoveryWindowController?
    private var quitPanel: QuitPanel?
    /// The close question open now, and the sheet that asks it or the panel it led to.
    private var asking: (question: CloseQuestion, sheet: NSWindow)?

    /// Does, one at a time and in the order asked for, the lookups and everything else that takes the lease of
    /// a temporary board not held here: a lease taken twice in one process reads as another copy's. Windows so
    /// open in the order asked for, which bench mode numbers them by.
    private let lookups = DispatchQueue(label: "tack.lookups")
    /// Does the writes on the temporary boards held here, the copies of saved boards and the PNGs of boards, one at a
    /// time.
    private let writes = DispatchQueue(label: "tack.writes")

    private let newNames = NewNamesOnly { .notSaved(.collision(path: $0)) }
    private let newPictures = NewNamesOnly { .notExported(reason: TackError.outputExists(output: $0).message) }

    /// The folder of each share since launch. A service can hand on a link to the PNG in it, so the folder of one that
    /// was shared stays until the app ends.
    private var shareFolders: [ShareFolder] = []
    /// What offers the PNG in each folder, until its share ended.
    private var pickers: [ShareFolder: SharePicker] = [:]

    /// The effects still to do, in order.
    private var waiting: [AppEffect] = []
    private var performing = false

    /// File > Open Recent's items, picked from the key window.
    private(set) lazy var openRecent = RecentBoardsMenu(keeping: 0) { [weak self] url in
        guard let self else { return }
        pickRecent(url, from: keyWindow())
    }

    // MARK: - The app's events

    func untitled() {
        perform(routing.untitled())
    }

    func open(_ urls: [URL]) {
        for url in urls {
            perform(routing.request(url))
        }
    }

    func reopen() {
        perform(routing.reopen(minimized: Set(windows.filter { $0.value.isMiniaturized }.keys)))
    }

    func quit() -> NSApplication.TerminateReply {
        switch routing.requestQuit() {
        case .now:
            return .terminateNow
        case .later(let effects):
            // AppKit takes the answer only once it was told to wait for one.
            waiting += effects
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.perform([]) }
            }
            return .terminateLater
        }
    }

    // MARK: - Commands on the key window

    /// Which commands act on the key window.
    var menu: MenuEligibility { routing.menu(key: keyWindow()) }

    /// Whether the key window shows a board, whose path can be copied and folder revealed.
    var showsBoard: Bool { routing.board(in: keyWindow()) != nil }

    /// Whether New Board, Open Board…, the recent boards and Recover Temporary Boards… act: not in bench mode,
    /// where only a URL opens a window.
    let takesRequests = BenchSession.shared == nil

    func newBoard() {
        perform(routing.newBoard(minimized: Set(windows.filter { $0.value.isMiniaturized }.keys)))
    }

    func openBoard() {
        openBoard(from: keyWindow())
    }

    func save() {
        guard menu.save, let id = keyWindow() else { return }
        showSavePanel(on: id)
    }

    func saveAs() {
        guard menu.saveAs, let id = keyWindow() else { return }
        showCopyPanel(on: id)
    }

    func copyBoardPath() {
        copyBoardPath(of: keyWindow())
    }

    func revealBoard() {
        revealBoard(of: keyWindow())
    }

    func recoverBoards() {
        perform(routing.recover(asked: true))
    }

    /// Whether Export as PNG… acts on the key window: not on an empty board, nor in bench mode.
    var exportsBoard: Bool { keyWindow().map { showsPanels($0) && routing.startsExport(of: $0) } ?? false }

    /// Whether Share… acts on the key window, as `exportsBoard` says for Export as PNG….
    var sharesBoard: Bool { keyWindow().map { showsPanels($0) && routing.startsShare(of: $0) } ?? false }

    private func showsPanels(_ id: WindowID) -> Bool { boards[id]?.controls?.hasPanels ?? false }

    func shareBoard() {
        guard sharesBoard, let id = keyWindow() else { return }
        share(id, fromControls: false)
    }

    func exportBoard() {
        guard exportsBoard, let id = keyWindow(), let board = routing.board(in: id) else { return }
        let panel = destinationPanel(
            for: .png, named: BoardPicture.name(of: board), message: "The PNG shows the whole board with its marks.")
        panel.delegate = newPictures
        begin(panel, on: id, answering: nil) { [weak self] destination in
            guard let self else { return }
            perform(routing.picture(of: id, for: .export(to: destination.url)))
        }
    }

    // MARK: - What happens in a window

    /// Open Board…, from the window `id`, or on its own with none, in the folder `folder` when given.
    func openBoard(from id: WindowID?, at folder: URL? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.tackBoard]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = folder
        panel.prompt = "Open"
        showPicker(panel, from: id)
    }

    func pickRecent(_ url: URL, from id: WindowID?) {
        perform(routing.pickRecent(url, from: id))
    }

    func hint(for offer: [OfferedItem], over id: WindowID) -> DropHint {
        routing.hint(for: offer, over: id)
    }

    func dropped(_ offer: [OfferedItem], on id: WindowID) {
        perform(routing.drop(offer, on: id))
    }

    /// Save…, on the window of a temporary board.
    func save(_ id: WindowID) {
        showSavePanel(on: id)
    }

    func copyBoardPath(of id: WindowID?) {
        guard let board = routing.board(in: id) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(board.filePath, forType: .string)
    }

    func revealBoard(of id: WindowID?) {
        guard let board = routing.board(in: id) else { return }
        reveal(board)
    }

    /// Share…, on the window `id`: writes the board's PNG, then offers it to the services that can share it, above
    /// the share button of the window's controls when it was pressed and still shows, or else above the middle of the
    /// window's bottom edge. One PNG at a time for a window.
    func share(_ id: WindowID, fromControls: Bool) {
        guard routing.startsShare(of: id) else { return }
        let folder = ShareFolder()
        shareFolders.append(folder)
        perform(routing.picture(of: id, for: .share(folder, fromControls: fromControls)))
    }

    private func offer(_ picture: URL, in folder: ShareFolder, on id: WindowID, fromControls: Bool) {
        // A window closed or put in the Dock meanwhile has nowhere to show the services.
        guard let board = boards[id], board.window.isVisible, let content = board.window.contentView else {
            return writes.async { folder.remove() }
        }
        let picker = SharePicker(picture) { [weak self] end in
            guard let self else { return }
            pickers[folder] = nil
            if case .shared = end { return }
            writes.async { folder.remove() }
            if case .failed(let reason) = end { perform(routing.notShared(reason, on: id)) }
        }
        pickers[folder] = picker
        let bottom = NSRect(x: content.bounds.midX, y: content.bounds.minY, width: 1, height: 1)
        picker.show(above: (fromControls ? board.controls?.shareAnchor : nil) ?? bottom, of: content)
    }

    /// The app is about to end, and no PNG is being written: a quit waits for one. The folders of the shares go.
    func willQuit() {
        for folder in shareFolders { folder.remove() }
    }

    /// Does what the window `id` offered beside what it says.
    func take(_ offer: NewsOffer, on id: WindowID) {
        switch offer {
        case .addAgain: perform(routing.addAgain(on: id))
        case .saveAs: showCopyPanel(on: id)
        case .reveal(let url): reveal(url)
        case .retry: perform(routing.readAgain(id))
        }
    }

    func read(_ reading: Result<BoardSnapshot, TackError>, by watch: WatchGeneration, in id: WindowID, status: BoardStatus) {
        perform(routing.read(reading, by: watch, in: id, status: status))
    }

    /// Whether the window `id`, asked to close, closes now; a temporary board's closes once its question is
    /// answered.
    func shouldClose(_ id: WindowID) -> Bool {
        switch routing.close(id) {
        case .now:
            return true
        case .later(let effects):
            perform(effects)
            return false
        }
    }

    func closed(_ id: WindowID) {
        blankBoards[id] = nil
        boards[id] = nil
        problems[id] = nil
        perform(routing.closed(id))
    }

    func choose(_ choice: RecoveryChoice, for entry: RecoveryEntry) {
        perform(routing.choose(choice, for: entry, active: NSApp.isActive))
    }

    func recoveryClosed() {
        recoveryWindow = nil
    }

    // MARK: - Effects

    /// Does `effects`, in order, after those given before them: what a window that closes or a sheet that
    /// ends meanwhile leads to waits its turn.
    private func perform(_ effects: [AppEffect]) {
        waiting += effects
        guard !performing else { return }
        performing = true
        while !waiting.isEmpty {
            perform(waiting.removeFirst())
        }
        performing = false
        for (id, board) in boards {
            board.allowSave(routing.menu(key: id).save)
            board.controls?.allowShare(routing.startsShare(of: id))
        }
        recoveryWindow?.show(routing.recovery)
        if !routing.offersCancelQuit {
            quitPanel?.window.close()
            quitPanel = nil
        } else if quitPanel == nil {
            // Most work ends sooner than this, and its quit then needs no panel.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { self.showQuitPanel() }
            }
        }
    }

    private func perform(_ effect: AppEffect) {
        switch effect {
        case .window(let effect):
            perform(effect)
        case .open(let opening):
            run(on: lookups) { opening.perform() } then: { $0.perform($0.routing.opened($1, active: NSApp.isActive)) }
        case .write(let operation):
            run(on: writes) { operation.perform(movingToTrash: moveToTrash) } then: {
                $0.perform($0.routing.completed($1, key: $0.activeWindow()))
            }
        case .copy(let copy):
            run(on: writes) { copy.perform() } then: { $0.perform($0.routing.copied($1, key: $0.activeWindow())) }
        case .picture(let picture):
            run(on: writes) { picture.perform() } then: { $0.perform($0.routing.pictured($1)) }
        case .offer(let picture, let folder, let id, let fromControls):
            offer(picture, in: folder, on: id, fromControls: fromControls)
        case .scan(let scan):
            run(on: lookups) { scan.perform() } then: { $0.perform($0.routing.recovered($1, active: NSApp.isActive)) }
        case .trash(let trash):
            run(on: lookups) { trash.perform(movingToTrash: moveToTrash) } then: { $0.perform($0.routing.trashed($1)) }
        case .ask(let question, let id, let failure):
            ask(question, on: id, after: failure)
        case .withdraw(let question):
            guard let asking, asking.question == question else { return }
            self.asking = nil
            end(asking.sheet)
        case .replyToQuit(let quits):
            NSApp.reply(toApplicationShouldTerminate: quits)
            routing.quitReplied()
        case .showRecovery(let key):
            let shown = recoveryWindow ?? RecoveryWindowController(coordinator: self)
            recoveryWindow = shown
            shown.show(routing.recovery)
            bringForward(shown.window, key: key)
        case .reveal(let url):
            reveal(url)
        case .confirmTrash(let entry):
            confirmTrash(entry)
        }
    }

    private func perform(_ effect: WindowEffect) {
        switch effect {
        case .resolve(let request, let url):
            let drafts = routing.drafts
            run(on: lookups) { Resolution(url, drafts: drafts) } then: {
                $0.perform($0.routing.resolved(request, $1, active: NSApp.isActive))
            }
        case .lookUp(let request, let offer, let target):
            let drafts = routing.drafts
            run(on: lookups) { Resolution(offer, on: target, drafts: drafts) } then: {
                $0.perform($0.routing.resolved(request, $1, active: NSApp.isActive))
            }
        case .showBlankBoard(let id, let key):
            let blankBoard = BlankBoardWindowController(id: id, coordinator: self)
            blankBoards[id] = blankBoard
            bringForward(blankBoard.window, key: key)
        case .restore(let id):
            window(of: id).deminiaturize(nil)
        case .openBoard(let id, let path, let watch, let frameOf, let key):
            let frame = frameOf.map { BoardWindowFrame.unlessSaved(window(of: $0).frame) }
            showBoard(id, at: path, isTemporary: false, watch: watch, frame: frame, key: key)
        case .openDraft(let id, _, let path, let watch, let frameOf, let key):
            let frame = frameOf.map { BoardWindowFrame.always(window(of: $0).frame) }
            showBoard(id, at: path, isTemporary: true, watch: watch, frame: frame, key: key)
        case .replace(let draft, let id, let path, let watch, let key):
            let replaced = window(of: draft)
            showBoard(id, at: path, isTemporary: false, watch: watch, frame: .always(replaced.frame), key: key)
            close(replaced)
        case .watchAgain(let id, let watch):
            guard let controller = boards[id] else { preconditionFailure("board window \(id) is not open") }
            controller.watchBoard(watch)
        case .orderFront(let id, let key):
            bringForward(window(of: id), key: key)
        case .close(let id):
            close(window(of: id))
        case .noteRecent(let url):
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        case .refuse(let refusal, let id):
            messages(of: id).show(refusal.message, details: refusal.details, offers: [], kind: .failure) { _ in }
        case .say(let news, let id):
            let messages = messages(of: id)
            guard let message = news.message else { return messages.clear() }
            messages.show(message, details: news.details, offers: news.offers, kind: news.kind) { [weak self] in self?.take($0, on: id) }
        case .locate(let url, let message, let from):
            offerLocate(url, message, from: from)
        case .showProblem(let id, let message):
            let problem = ProblemWindow(message: message) { [weak self] in self?.closed(id) }
            problems[id] = problem
            bringForward(problem.window, key: false)
        case .offerRecovery, .draft:
            preconditionFailure("AppRouting takes \(effect) itself")
        }
    }

    /// Does `work` on `queue`, then gives what came of it to `then` on the main thread.
    private func run<Outcome: Sendable>(
        on queue: DispatchQueue, _ work: @escaping @Sendable () -> Outcome,
        then: @escaping @MainActor @Sendable (AppCoordinator, Outcome) -> Void
    ) {
        runOnWorker(on: queue, work) { then(self, $0) }
    }

    private func showBoard(
        _ id: WindowID, at path: String, isTemporary: Bool, watch: WatchGeneration, frame: BoardWindowFrame?, key: Bool
    ) {
        let board = BoardWindowController(
            id: id, boardPath: path, isTemporary: isTemporary, watch: watch, frame: frame, coordinator: self)
        boards[id] = board
        bringForward(board.window, key: key)
    }

    /// Closes `window`, and first the sheet on it, which nothing is to come of.
    private func close(_ window: NSWindow) {
        if let sheet = window.attachedSheet { end(sheet) }
        window.close()
    }

    /// Every window open, by routing's id.
    private var windows: [WindowID: NSWindow] {
        var windows = blankBoards.mapValues(\.window)
        for (id, board) in boards { windows[id] = board.window }
        for (id, problem) in problems { windows[id] = problem.window }
        return windows
    }

    /// The window of routing's `id`, which is open.
    private func window(of id: WindowID) -> NSWindow {
        guard let window = windows[id] else {
            preconditionFailure("window \(id) is not open")
        }
        return window
    }

    /// Where the window `id`, the blank board or a board's, says what came of what was asked from it.
    private func messages(of id: WindowID) -> MessageView {
        guard let messages = blankBoards[id]?.messages ?? boards[id]?.messages else {
            preconditionFailure("window \(id) is not open, or says nothing")
        }
        return messages
    }

    /// Routing's id of the key window, or nil when none of its windows is key, as while a sheet on one is.
    private func keyWindow() -> WindowID? {
        guard let key = NSApp.keyWindow else { return nil }
        return windows.first { $0.value === key }?.key
    }

    /// The key window while Tack is active, or nil.
    private func activeWindow() -> WindowID? {
        NSApp.isActive ? keyWindow() : nil
    }

    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Panels

    /// Shows `panel` as a sheet on the window `id`, or on its own with none. What it picks is picked from
    /// that window, and nothing is once it is cancelled. Here and below a panel or a sheet, still on the screen
    /// when it ends, goes before what came of it is done: its window is key again then, and can take another sheet.
    private func showPicker(_ panel: NSOpenPanel, from id: WindowID?) {
        let ended: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            panel.orderOut(nil)
            guard let self else { return }
            perform(routing.pick(response == .OK ? panel.urls.map(OfferedItem.url) : [], from: id))
        }
        if let id {
            panel.beginSheetModal(for: window(of: id), completionHandler: ended)
        } else {
            panel.begin(completionHandler: ended)
        }
    }

    /// Asks where to move the temporary board of the window `id`, for File > Save… or for Save… in the answer
    /// to `question`.
    private func showSavePanel(on id: WindowID, answering question: CloseQuestion? = nil) {
        let panel = destinationPanel(for: .tackBoard, named: "Untitled", message: saveMovesBoard)
        begin(panel, on: id, answering: question) { [weak self] destination in
            guard let self else { return }
            if let question {
                perform(routing.answer(.save(to: destination), to: question))
            } else {
                perform(routing.save(id, to: destination))
            }
        }
    }

    /// Asks where to copy the board of the window `id`, for File > Save As… or for Save As… in the answer to
    /// `question`.
    private func showCopyPanel(on id: WindowID, answering question: CloseQuestion? = nil) {
        guard let board = routing.board(in: id) else { return }
        let name = "\(board.deletingPathExtension().lastPathComponent) copy"
        let panel = destinationPanel(
            for: .tackBoard, named: name, message: "The original stays open. Later changes won’t be shared.")
        begin(panel, on: id, answering: question) { [weak self] destination in
            guard let self else { return }
            if let question {
                perform(routing.answer(.copy(to: destination), to: question))
            } else {
                perform(routing.copy(id, to: destination))
            }
        }
    }

    /// The type goes in before the name: a panel adds the ending of its type to a name that has another one.
    private func destinationPanel(for type: UTType, named name: String, message: String) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name
        panel.message = message
        panel.delegate = newNames
        return panel
    }

    /// Shows `panel` as a sheet on the window `id` and gives the place chosen to `chosen`, with the folder that is
    /// at its path as the panel ends: the store refuses another one put there since, for a save or a copy; a PNG goes
    /// to the folder at the path chosen. Cancelled, or with a folder that cannot be checked, which the window says, it
    /// answers `question`, when it was shown for one, with Cancel. It does none of this once the question was withdrawn.
    private func begin(
        _ panel: NSSavePanel, on id: WindowID, answering question: CloseQuestion?,
        chosen: @escaping (ConfirmedDestination) -> Void
    ) {
        if let question { asking = (question, panel) }
        panel.beginSheetModal(for: window(of: id)) { [weak self] response in
            panel.orderOut(nil)
            guard let self else { return }
            if let question {
                guard asking?.question == question else { return }
                asking = nil
            }
            var news: [AppEffect] = []
            if response == .OK, let url = panel.url {
                do throws(DraftStoreError) {
                    return chosen(try .confirming(url))
                } catch {
                    // A save that ended meanwhile can have closed the window, and nothing is to be said then.
                    if windows[id] != nil { news = [.window(.say(.folderNotChecked(destination: url, error), on: id))] }
                }
            }
            perform(news + (question.map { routing.answer(.cancel, to: $0) } ?? []))
        }
    }

    /// Asks `question` in a sheet on the window `id`, which comes forward, in place of a panel open on it.
    private func ask(_ question: CloseQuestion, on id: WindowID, after failure: WindowNews?) {
        let window = window(of: id)
        if let sheet = window.attachedSheet { end(sheet) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        bringForward(window, key: NSApp.isActive)

        let sheet = CloseSheet(after: failure)
        let alert = NSAlert()
        alert.messageText = CloseSheet.question
        alert.informativeText = sheet.reason
        for choice in sheet.choices {
            alert.addButton(withTitle: choice.title).hasDestructiveAction = choice == .moveToTrash
        }
        asking = (question, alert.window)
        alert.beginSheetModal(for: window) { [weak self] response in
            alert.window.orderOut(nil)
            guard let self, asking?.question == question else { return }
            asking = nil
            let button = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            // A sheet that ended by no button of its own is cancelled.
            switch sheet.choices.indices.contains(button) ? sheet.choices[button] : .cancel {
            case .save: showSavePanel(on: id, answering: question)
            case .saveAs: showCopyPanel(on: id, answering: question)
            case .cancel: perform(routing.answer(.cancel, to: question))
            case .moveToTrash: perform(routing.answer(.trash, to: question))
            }
        }
    }

    /// Ends `sheet` as its Cancel does.
    private func end(_ sheet: NSWindow) {
        if let installer = sheet.delegate as? InstallCommandController {
            installer.detach()
        } else if let panel = sheet as? NSSavePanel {
            panel.cancel(nil)
        } else {
            sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
        }
    }

    /// Says that the recent board at `url` is no longer there, with Locate…, which shows the Open
    /// panel in its folder, Retry and Cancel, as a sheet on the window `from` or on its own with none.
    private func offerLocate(_ url: URL, _ message: String, from id: WindowID?) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Retry")
        alert.addButton(withTitle: "Cancel")
        let answered: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            alert.window.orderOut(nil)
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn: openBoard(from: id, at: url.deletingLastPathComponent())
            case .alertSecondButtonReturn: pickRecent(url, from: id)
            default: break
            }
        }
        if let id {
            alert.beginSheetModal(for: window(of: id), completionHandler: answered)
        } else {
            // The alert runs a loop of its own, which the effects after this one do not wait for. Started by the
            // run loop and not by the main queue, it lets that queue go on with what the work off the main thread gave.
            RunLoop.main.perform {
                MainActor.assumeIsolated { answered(alert.runModal()) }
            }
        }
    }

    private func confirmTrash(_ entry: RecoveryEntry) {
        guard let recoveryWindow else { return }
        let alert = NSAlert()
        alert.messageText = "Move this temporary board to the Trash?"
        alert.informativeText = entry.folder.filePath
        let trash = alert.addButton(withTitle: "Move to Trash")
        trash.hasDestructiveAction = true
        // Return, pressed without looking, moves nothing.
        trash.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: recoveryWindow.window) { [weak self] response in
            alert.window.orderOut(nil)
            guard let self, response == .alertFirstButtonReturn else { return }
            perform(routing.trash(entry))
        }
    }

    /// Shows Cancel Quit while a quit waits on work with no question open, whose own Cancel cancels it.
    private func showQuitPanel() {
        guard routing.offersCancelQuit, quitPanel == nil else { return }
        let panel = QuitPanel { [weak self] in
            guard let self else { return }
            perform(routing.cancelQuit())
        }
        quitPanel = panel
        bringForward(panel.window, key: NSApp.isActive)
    }
}

/// Does `work` on `queue`, then gives what came of it to `then` on the main thread.
func runOnWorker<Outcome: Sendable>(
    on queue: DispatchQueue, _ work: @escaping @Sendable () -> Outcome,
    then: @escaping @MainActor @Sendable (Outcome) -> Void
) {
    queue.async {
        let outcome = work()
        DispatchQueue.main.async { then(outcome) }
    }
}

extension UTType {
    /// A Tack board, as Info.plist exports it.
    static let tackBoard = UTType(exportedAs: "com.hexul.tack.board")
}

/// Brings `window` to the front of the screen; makes it key only when `key`, which routing asks for
/// only for a request made in Tack while Tack is active. Never activates the app.
@MainActor
func bringForward(_ window: NSWindow, key: Bool) {
    if key {
        window.makeKeyAndOrderFront(nil)
    } else {
        window.orderFrontRegardless()
    }
}

/// Keeps a Save panel open when something is at the place chosen, saying so: a save replaces nothing. The store
/// checks again as it saves.
@MainActor
private final class NewNamesOnly: NSObject, NSOpenSavePanelDelegate {
    /// What to say when something is at a path.
    private let refusal: (String) -> WindowNews

    init(refusal: @escaping (String) -> WindowNews) {
        self.refusal = refusal
    }

    func panel(_ sender: Any, validate url: URL) throws {
        var info = stat()
        guard lstat(url.filePath, &info) == 0,
              let message = refusal(url.filePath).message
        else { return }
        throw CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

/// Moves `folder` to the Trash as the Finder does, before it returns.
private func moveToTrash(_ folder: URL) throws(TrashRefusal) {
    do {
        try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
    } catch {
        throw TrashRefusal(reason: error.localizedDescription)
    }
}

/// The store of temporary boards: Tack/Drafts in the user's Application Support folder.
private func draftsRoot() -> URL {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
        preconditionFailure("the user domain has an Application Support folder")
    }
    return support.appending(path: "Tack/Drafts", directoryHint: .isDirectory)
}
