import AppKit
import TackCore
import TackViewer
import UniformTypeIdentifiers

/// Does what AppRouting gives: it owns the windows, the panels and sheets, and the two queues the work off the
/// main thread runs on, and tells routing what came of each. Activates the app only for a board picked in the Dock's
/// menu: a window comes to the front of the screen while the app in front keeps the keyboard, unless routing gives the
/// window the keyboard.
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
    /// Does the writes on the temporary boards held here, the changes made by hand to any board, the copies of saved boards
    /// and the PNGs of boards, one at a time.
    private let writes = DispatchQueue(label: "tack.writes")

    private let newNames = NewNamesOnly { .notSaved(.collision(path: $0)) }

    /// The folder of each share since launch. A service can hand on a link to the PNG in it, so the folder of one that
    /// was shared stays until the app ends.
    private var shareFolders: [ShareFolder] = []
    /// What offers the PNG in each folder, until its share ended.
    private var pickers: [ShareFolder: SharePicker] = [:]

    /// The effects still to do, in order.
    private var waiting: [AppEffect] = []
    private var performing = false

    /// The boards the badge of the Dock icon counts; nil in bench mode, which shows nothing in the Dock.
    private var unseen = BenchSession.shared == nil ? UnseenBoards() : nil {
        didSet {
            let badge = unseen?.badge
            if badge != oldValue?.badge { NSApp.dockTile.badgeLabel = badge }
        }
    }
    /// The boards open, by project, for the menu of the Dock icon and the Window menu.
    private(set) lazy var openBoards = OpenBoardsMenu(
        of: { [unowned self] in
            routing.windows.compactMap { id in
                boards[id].map { ProjectBoard(window: id, title: $0.window.title, project: $0.project) }
            }
        },
        in: { [unowned self] in boards[$0]?.window })
    /// The boards' windows, the one last in front at the end. The Dock icon names its project.
    private var frontBoards: [WindowID] = [] {
        didSet { if frontBoards.last != oldValue.last { nameProject() } }
    }

    /// File > Open Recent's items, picked from the key window.
    private(set) lazy var openRecent = RecentBoardsMenu(keeping: 0) { [weak self] url in
        guard let self else { return }
        pickRecent(url, from: keyWindow())
    }

    /// Fill the menus of Picture > Move Before… and Move to Sheet….
    private(set) lazy var moveBefore = moveMenu(for: .moveBefore)
    private(set) lazy var moveToSheet = moveMenu(for: .moveToSheet)

    private func moveMenu(for key: BoardKey) -> MoveMenu {
        MoveMenu { [weak self] in
            self?.keyWindow().flatMap { self?.boards[$0] }?.choices(for: key)
        } pick: { [weak self] move in
            self?.keyWindow().flatMap { self?.boards[$0] }?.move(move, by: key)
        }
    }

    // MARK: - The Dock

    /// Has the Dock icon name the project of the board last in front.
    private func nameProject() {
        ProjectTile.nameOnIcon(frontBoards.last.flatMap { boards[$0]?.project })
    }

    private func cameToFront(_ id: WindowID) {
        guard takesRequests else { return }
        frontBoards = frontBoards.filter { $0 != id } + [id]
    }

    /// Looks up the project of the board in the window `id` off the main thread. A temporary board has none.
    private func findProject(of id: WindowID) {
        guard takesRequests, let board = boards[id], !board.isTemporary else { return }
        let path = board.boardPath
        run(on: lookups) {
            BoardProject(board: URL(filePath: path, directoryHint: .isDirectory), home: .homeDirectory, keptIn: .standard)
        } then: { app, project in
            app.boards[id]?.project = project
            if app.frontBoards.last == id { app.nameProject() }
        }
    }

    /// The board's window `id` became the key window, or the app came to the front with it key.
    func boardBecameKey(_ id: WindowID) {
        cameToFront(id)
        if NSApp.isActive { unseen?.looked(at: id) }
    }

    func becameActive() {
        if let id = activeWindow(), boards[id] != nil { boardBecameKey(id) }
    }

    private var quietTime = QuietTime()

    /// The person did something in the app.
    func gotInput() { quietTime.gotInput(at: ProcessInfo.processInfo.systemUptime) }

    /// Whether the person has done nothing for a moment, in this app or another one.
    var isQuiet: Bool {
        let anyInput = CGEventType(rawValue: UInt32.max)!
        return quietTime.isLongEnough(
            at: ProcessInfo.processInfo.systemUptime,
            macCount: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput))
    }

    private var commandHold = CommandHold()

    /// Has the tabs in the key window say the keys of their sheets while Cmd is held, as `event` leaves it.
    func followCommand(_ event: NSEvent) {
        changeHold { hold in
            switch event.type {
            // Any event says that it is up, also one after a menu that kept its release to itself.
            case _ where !event.modifierFlags.contains(.command): hold.letGo()
            case .flagsChanged:
                let isAlone = event.modifierFlags.isDisjoint(with: [.shift, .option, .control]) && NSEvent.pressedMouseButtons == 0
                hold.press(alone: isAlone, at: event.timestamp)
                DispatchQueue.main.asyncAfter(deadline: .now() + CommandHold.delay) { [weak self] in
                    self?.changeHold { $0.look(at: ProcessInfo.processInfo.systemUptime) }
                }
            case .keyDown:
                hold.key(goesToSheet: event.charactersIgnoringModifiers.flatMap(Int.init).map(SheetKeys.numbers.contains) ?? false)
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: hold.click()
            default: break
            }
        }
    }

    /// The board's window `id` is not the key window any more, and does not hear Cmd let go.
    func boardResignedKey(_ id: WindowID) {
        changeHold { $0.letGo() }
    }

    private func changeHold(_ change: (inout CommandHold) -> Void) {
        let before = commandHold.showsNumbers
        change(&commandHold)
        guard commandHold.showsNumbers != before else { return }
        let key = commandHold.showsNumbers ? keyWindow() : nil
        for (id, board) in boards { board.saysSheetKeys = id == key }
    }

    /// The person clicked or scrolled in `window`.
    func touched(_ window: NSWindow?) {
        guard unseen?.badge != nil, let id = boards.first(where: { $0.value.window === window })?.key else { return }
        unseen?.looked(at: id)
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

    /// Whether the app quits as asked. What is being typed in its windows is committed first, and what is refused stops it, as does a
    /// stroke left to review.
    func quit() -> NSApplication.TerminateReply {
        let refused = boards.values.filter { !$0.commitAll() }
        guard refused.isEmpty else { return .terminateCancel }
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
        save(id)
    }

    func saveAs() {
        guard menu.saveAs, let id = keyWindow() else { return }
        saveAs(id)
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

    /// Whether Export… acts on the key window: not on an empty sheet, nor in bench mode.
    var exportsBoard: Bool { keyWindow().map { boards[$0]?.picturedSheet != nil && routing.startsExport(of: $0) } ?? false }

    /// Whether Export Selection… does too: with pictures or a round selected, and nothing under way there.
    var exportsSelection: Bool { exportsBoard && keyWindow().flatMap { boards[$0] }?.picturedSelection != nil }

    /// Whether Share… acts on the key window, as `exportsBoard` says for Export….
    var sharesBoard: Bool { keyWindow().map { boards[$0]?.picturedSheet != nil && routing.startsShare(of: $0) } ?? false }

    /// Whether the board in the key window has a sheet `step` tabs after the one shown, to go to from the View menu.
    func hasSheet(by step: Int) -> Bool { keyWindow().flatMap { boards[$0] }?.hasSheet(by: step) ?? false }

    func stepSheet(by step: Int) {
        keyWindow().flatMap { boards[$0] }?.stepSheet(by: step)
    }

    /// Whether the board in the key window has a sheet that Cmd with `number` goes to.
    func hasSheet(numbered number: Int) -> Bool { keyWindow().flatMap { boards[$0] }?.hasSheet(numbered: number) ?? false }

    func goToSheet(numbered number: Int) {
        keyWindow().flatMap { boards[$0] }?.goToSheet(numbered: number)
    }

    /// Whether View > All Sheets acts on the key window, and whether that one shows them now.
    var hasAllSheets: Bool { keyWindow().flatMap { boards[$0] }?.hasAllSheets ?? false }
    var showsAllSheets: Bool { keyWindow().flatMap { boards[$0] }?.showsAllSheets ?? false }

    func toggleAllSheets() {
        keyWindow().flatMap { boards[$0] }?.toggleAllSheets()
    }

    /// Whether View > Comments acts on the key window, and whether that one shows them now.
    var hasComments: Bool { keyWindow().flatMap { boards[$0] }?.hasComments ?? false }
    var showsComments: Bool { keyWindow().flatMap { boards[$0] }?.showsComments ?? false }

    func toggleComments() {
        keyWindow().flatMap { boards[$0] }?.toggleComments()
    }

    /// Whether View > Show Objects acts on the key window.
    var hasObjects: Bool { keyWindow().flatMap { boards[$0] }?.hasObjects ?? false }

    func showObjects() {
        keyWindow().flatMap { boards[$0] }?.showObjects()
    }

    /// Whether View > Hide Pins acts on the key window, and whether that one has its pins away now.
    var hasPins: Bool { keyWindow().flatMap { boards[$0] }?.hasPins ?? false }
    var hidesPins: Bool { keyWindow().flatMap { boards[$0] }?.hidesPins ?? false }

    func togglePins() {
        keyWindow().flatMap { boards[$0] }?.togglePins()
    }

    /// Whether `choice` of the Tool menu can be made in the key window, and whether it is what that one has.
    func takes(_ choice: DrawingChoice) -> Bool { keyWindow().flatMap { boards[$0] }?.takes(choice) ?? false }
    func shows(_ choice: DrawingChoice) -> Bool { keyWindow().flatMap { boards[$0] }?.shows(choice) ?? false }

    func choose(_ choice: DrawingChoice) {
        keyWindow().flatMap { boards[$0] }?.choose(choice)
    }

    /// Whether `key`, a command of the Picture menu, acts on the key window.
    func takes(_ key: BoardKey) -> Bool { keyWindow().flatMap { boards[$0] }?.takes(key) ?? false }

    /// Has `key` do what it does in the key window. Those that offer places open a menu of them on the board there.
    func take(_ key: BoardKey) {
        keyWindow().flatMap { boards[$0] }?.take(key)
    }

    func shareBoard() {
        guard sharesBoard, let id = keyWindow() else { return }
        share(id, fromControls: false)
    }

    func exportBoard() {
        guard exportsBoard, let id = keyWindow(), let sheet = boards[id]?.picturedSheet else { return }
        export(sheet, of: id, message: "The PNG shows the whole \(sheet.name == nil ? "board" : "sheet") with its marks.") {
            .export(to: $0, replacing: $1)
        }
    }

    func exportSelection() {
        guard exportsSelection, let id = keyWindow(), let (sheet, pictures) = boards[id]?.picturedSelection else { return }
        export(
            sheet, of: id,
            message: "The PNG includes selected pictures, their labels and marks, and background marks inside the rectangle."
        ) { .selection(pictures, to: $0, replacing: $1) }
    }

    /// Asks where to save a PNG of `sheet`, which the window `id` shows now, and writes it there for `use` of that place. Another sheet or
    /// selection by the time the panel ends changes nothing about it.
    private func export(_ sheet: PicturedSheet, of id: WindowID, message: String, for use: @escaping (URL, PNGReplacement?) -> BoardPicture.Use) {
        guard let board = routing.board(in: id) else { return }
        let panel = destinationPanel(for: .png, named: BoardPicture.name(of: sheet, on: board), message: message)
        let choice = PNGChoice()
        panel.delegate = choice
        begin(panel, on: id, answering: nil) { [weak self] destination in
            guard let self else { return }
            perform(routing.picture(of: id, showing: sheet, for: use(destination.url, choice.replacement)))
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
        perform(routing.drop(offer, on: id, showing: boards[id]?.shownSheet, in: boards[id]?.shownFolder))
    }

    /// Whether something on the clipboard is pasted on the window `id` now: not while a question or a panel is open on it.
    func pastes(on id: WindowID) -> Bool {
        window(of: id).attachedSheet == nil && routing.startsPaste(on: id) && ClipboardReader.general.hasOffer
    }

    /// What is on the clipboard, for a paste on the window `id`; nil when nothing is pasted there. The window says why when it
    /// cannot be read.
    func clipping(for id: WindowID) -> Clipping? {
        guard pastes(on: id) else { return nil }
        do throws(PasteRefusal) {
            return try ClipboardReader.general.read()
        } catch {
            say(.notPasted(error), on: id)
            return nil
        }
    }

    func pasted(_ clipping: Clipping, on id: WindowID) {
        perform(routing.paste(clipping, on: id, showing: boards[id]?.shownSheet, in: boards[id]?.shownFolder))
    }

    /// Save…, on the window of a temporary board. What is being typed in it is committed first, and the panel comes once
    /// it is written; a name or a label refused leaves it at that.
    func save(_ id: WindowID) {
        guard boards[id]?.commitTyping() ?? true, !routing.waits(.save, on: id) else { return }
        showSavePanel(on: id)
    }

    /// Save As…, on the window of a board, as `save`: what is being typed is on the copy.
    private func saveAs(_ id: WindowID) {
        guard boards[id]?.commitTyping() ?? true, !routing.waits(.saveAs, on: id) else { return }
        showCopyPanel(on: id)
    }

    /// Makes `change` to the sheets of the board of the window `id`, which asks for it.
    func change(_ change: SheetChange, on id: WindowID) {
        perform(routing.change(change, on: id))
    }

    /// Makes `edit` of what is on the sheets of the board of the window `id`, which asks for it.
    func edit(_ edit: BoardEdit, on id: WindowID) {
        perform(routing.edit(edit, on: id))
    }

    /// Sends `reviewed`, the Open comments of the board in `folder` that the window `id` shows, which asks for it.
    func send(_ reviewed: [CommentReview], in folder: FileID, on id: WindowID) {
        perform(routing.send(reviewed, in: folder, on: id))
    }

    /// Whether an edit of what is on its board's sheets starts in the window `id` now.
    func editsBoard(in id: WindowID) -> Bool {
        routing.editsBoard(in: id)
    }

    /// Whether pictures and rounds are put elsewhere on the board of the window `id` now.
    func arrangesBoard(in id: WindowID) -> Bool {
        routing.arrangesBoard(in: id)
    }

    /// Whether typing a name for a sheet starts in the window `id` now.
    func namesSheets(in id: WindowID) -> Bool {
        routing.namesSheets(in: id)
    }

    func say(_ news: WindowNews, on id: WindowID) {
        perform([.window(.say(news, on: id))])
    }

    func copyBoardPath(of id: WindowID?) {
        if let board = routing.board(in: id) { _ = copy(board.filePath) }
    }

    /// Puts `text` on the clipboard in place of what is there. False when the clipboard did not take it.
    func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    func revealBoard(of id: WindowID?) {
        guard let board = routing.board(in: id) else { return }
        reveal(board)
    }

    /// Share…, on the window `id`: writes the board's PNG, then offers it to the services that can share it, above
    /// the share button of the window's controls when it was pressed and still shows, or else above the middle of the
    /// window's bottom edge. One PNG at a time for a window.
    func share(_ id: WindowID, fromControls: Bool) {
        guard routing.startsShare(of: id), let sheet = boards[id]?.picturedSheet else { return }
        let folder = ShareFolder()
        shareFolders.append(folder)
        perform(routing.picture(of: id, showing: sheet, for: .share(folder, fromControls: fromControls)))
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
        frontBoards = []
        unseen = nil
    }

    /// Does what the window `id` offered beside what it says.
    func take(_ offer: NewsOffer, on id: WindowID) {
        switch offer {
        case .addAgain: perform(routing.addAgain(on: id))
        case .saveAs: saveAs(id)
        case .reveal(let url): reveal(url)
        case .retry, .reload: perform(routing.readAgain(id))
        case .cancel: say(.edited, on: id)
        case .skip(let step, let entry):
            boards[id]?.skip(step, of: entry)
            say(.edited, on: id)
        }
    }

    func read(_ reading: Result<BoardSnapshot, TackError>, by watch: WatchGeneration, in id: WindowID, status: BoardStatus) {
        if case .success(let snapshot) = reading, status.problem == nil {
            unseen?.read(
                snapshot.board.revision, in: snapshot.folderID, on: id,
                claims: snapshot.board.comments.batches.compactMap(\.claimedRevision), looking: activeWindow() == id)
        }
        perform(routing.read(reading, by: watch, in: id, status: status))
    }

    /// Whether the window `id`, asked to close, closes now: once what is being typed in it is written, and not when that
    /// is refused or a stroke is left to review; a temporary board's closes once its question is answered.
    func shouldClose(_ id: WindowID) -> Bool {
        guard boards[id]?.commitAll() ?? true else { return false }
        switch routing.close(id) {
        case .now:
            return true
        case .later(let effects):
            perform(effects)
            return false
        }
    }

    func closed(_ id: WindowID) {
        unseen?.closed(id)
        frontBoards.removeAll { $0 == id }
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
            switch operation.work {
            case .add(let drop), .addAgain(let drop):
                let window = boards.keys.first { routing.board(in: $0) == operation.draft.boardURL }
                if let window { boards[window]?.adding(drop) }
            case .save, .copy, .trash: break
            }
            run(on: writes) { operation.perform(movingToTrash: moveToTrash) } then: {
                $0.perform($0.routing.completed($1, key: $0.activeWindow()))
            }
        case .copy(let copy):
            run(on: writes) { copy.perform() } then: { $0.perform($0.routing.copied($1, key: $0.activeWindow())) }
        case .picture(let picture):
            run(on: writes) { picture.perform() } then: { $0.perform($0.routing.pictured($1)) }
        case .change(let write):
            unseen?.writes(on: write.window)
            run(on: writes) { write.perform() } then: { $0.perform($0.routing.changed($1)) }
        case .changed(let change, let outcome, let id):
            if case .failure = outcome { unseen?.wroteNothing(on: id) }
            boards[id]?.ended(change, outcome)
        case .edit(let write):
            boards[write.window]?.writing(write)
            unseen?.writes(on: write.window)
            run(on: writes) { write.perform() } then: { $0.perform($0.routing.edited($1)) }
        case .edited(let edit, let outcome, let id):
            if case .failure = outcome { unseen?.wroteNothing(on: id) }
            boards[id]?.ended(edit, outcome)
        case .send(let write):
            unseen?.writes(on: write.window)
            boards[write.window]?.sends()
            run(on: writes) { write.perform() } then: { $0.perform($0.routing.sent($1)) }
        case .sent(let outcome, let id):
            if case .failure = outcome { unseen?.wroteNothing(on: id) }
            boards[id]?.sent(outcome)
        case .dropped(let pieces, let id):
            boards[id]?.dropped(pieces)
        case .add(let write):
            boards[write.window]?.adding(write)
            unseen?.writes(on: write.window)
            run(on: writes) { write.perform() } then: { $0.perform($0.routing.added($1)) }
        case .added(let outcome, let folder, let id):
            if case .refused = outcome { unseen?.wroteNothing(on: id) }
            boards[id]?.added(outcome, in: folder)
        case .convert(let paste):
            run(on: lookups) { paste.perform() } then: { $0.perform($0.routing.converted($1, active: NSApp.isActive)) }
        case .discard(let file):
            writes.async { file.remove() }
        case .saveAgain(let id):
            save(id)
        case .saveAsAgain(let id):
            saveAs(id)
        case .closeAgain(let id):
            if shouldClose(id) { close(window(of: id)) }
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
            blankBoard.window.setFrame(steppedFrame(blankBoard.window.frame), display: false)
            blankBoards[id] = blankBoard
            bringForward(blankBoard.window, key: key)
        case .restore(let id):
            window(of: id).deminiaturize(nil)
        case .openBoard(let id, let path, let watch, let screenOf, let key):
            unseen?.opened(id, inBackground: !key)
            showBoard(id, at: path, isTemporary: false, watch: watch, place: .last(orFilling: openingScreen(of: screenOf.map(window(of:)))), key: key)
        case .openDraft(let id, _, let path, let watch, let screenOf, let key):
            showBoard(id, at: path, isTemporary: true, watch: watch, place: .last(orFilling: openingScreen(of: screenOf.map(window(of:)))), key: key)
        case .replace(let draft, let id, let path, let watch, let key):
            unseen?.opened(id, inBackground: false)
            let replaced = window(of: draft)
            showBoard(
                id, at: path, isTemporary: false, watch: watch, place: .exactly(replaced.frame),
                replacing: boards[draft]?.handOver(), key: key)
            close(replaced)
        case .watchAgain(let id, let watch):
            guard let controller = boards[id] else { preconditionFailure("board window \(id) is not open") }
            controller.watchBoard(watch)
            // `tack open` can have given it one.
            findProject(of: id)
        case .orderFront(let id, let key):
            if boards[id] != nil { cameToFront(id) }
            unseen?.broughtForward(id, inBackground: !key && activeWindow() != id)
            bringForward(window(of: id), key: key)
        case .close(let id):
            close(window(of: id))
        case .noteRecent(let url):
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        case .refuse(let refusal, let id):
            messages(of: id).show(refusal.message, details: refusal.details, offers: [], kind: .failure) { _ in }
        case .say(let news, let id):
            if boards[id]?.saysInPlace(news) == true { return }
            let messages = messages(of: id)
            guard let message = news.message else { return messages.clear() }
            messages.show(message, details: news.details, offers: news.offers, kind: news.kind) { [weak self] in self?.take($0, on: id) }
        case .locate(let url, let message, let from):
            offerLocate(url, message, from: from)
        case .showProblem(let id, let message):
            let problem = ProblemWindow(message: message) { [weak self] in self?.closed(id) }
            problems[id] = problem
            bringForward(problem.window, key: false)
        case .offerRecovery, .draft, .add:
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

    /// Shows the board at `path` in the window `id`, beside the boards' windows open. A window that opens at a frame
    /// whatever its board has saved takes another's place, and opens exactly there; `replaced` is what that one
    /// hands over, when it showed the same board.
    private func showBoard(
        _ id: WindowID, at path: String, isTemporary: Bool, watch: WatchGeneration, place: BoardWindowPlace,
        replacing replaced: HandedOver? = nil, key: Bool
    ) {
        let board = BoardWindowController(
            id: id, boardPath: path, isTemporary: isTemporary, watch: watch, place: place, replacing: replaced, coordinator: self)
        switch place {
        case .exactly:
            break
        case .last:
            // Bench mode's windows lie on top of each other, each as large as the screen.
            if BenchSession.shared == nil { board.stepAside(to: steppedFrame(board.window.frame)) }
        }
        boards[id] = board
        cameToFront(id)
        findProject(of: id)
        bringForward(board.window, key: key)
    }

    /// Where a window that would open at `frame` opens beside the boards' windows open. The blank board is none of
    /// them: it closes once a board shows.
    private func steppedFrame(_ frame: NSRect) -> NSRect {
        openingFrame(frame, besides: boards.values.map(\.window.frame), on: NSScreen.screens.map(\.visibleFrame))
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

/// The panel asks about replacement after this call and may still append the extension.
/// Only an OK from this panel passes its choice on to the writer.
@MainActor
private final class PNGChoice: NSObject, NSOpenSavePanelDelegate {
    private(set) var replacement: PNGReplacement?

    func panel(_ sender: Any, userEnteredFilename filename: String, confirmed okFlag: Bool) -> String? {
        replacement = nil
        guard okFlag, let folder = (sender as? NSSavePanel)?.directoryURL else { return filename }
        var url = folder.appending(component: filename, directoryHint: .notDirectory)
        if url.pathExtension.lowercased() != "png" { url.appendPathExtension("png") }
        replacement = PNGReplacement(at: url)
        return filename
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
