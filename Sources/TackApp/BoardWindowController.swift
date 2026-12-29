import AppKit
import TackCore
import TackViewer

/// One board's window: the canvas, and a problem card over its bottom edge while board.json cannot
/// be shown as it is, a mark cannot be drawn or an image will not load. The canvas fills the whole window: the title bar
/// draws nothing, and the title row lies over the canvas in its place. A saved board's name is in that row, and lists the
/// boards open. The board's sheets are tabs in that row, cells in
/// a sidebar or cells in a row that a button at the bottom edge opens, as the app's settings have it, and the canvas shows
/// one of them. The title is still
/// set, for the Window menu, Mission Control and accessibility. The board follows its folder live;
/// nothing here activates the app or makes the window key. The frame is saved in the app's defaults
/// under "NSWindow Frame <board path>", and the sheet shown as `SheetDefaults` says. A temporary board's
/// window saves neither: it says the board is temporary in its title, in the dot of an edited document
/// and in the title row. The window takes
/// drops, and what came of what was asked from it is said over the problem card. The labels of the board are typed in it,
/// pictures and rounds deleted, and what was edited there by hand is undone. Each reading of the window's
/// watcher now goes to the coordinator once the window applied it, with the window's BoardStatus after; a
/// reading of a watcher replaced since is dropped.
@MainActor
final class BoardWindowController: NSObject, NSWindowDelegate {
    /// Problem lines shown before the rest are counted instead.
    private static let problemLinesShown = 3
    static let temporaryTitle = "Untitled · Temporary"
    /// The narrowest window, as narrow as the blank board's, in which the tabs, their plus and what else is in the title
    /// row have room beside the window buttons.
    private static let narrowest = 360.0

    let window: NSWindow
    /// Says what came of what was asked from the window, in glass above the problem card.
    var messages: MessageView { capsule }
    private let id: WindowID
    private let coordinator: AppCoordinator
    let isTemporary: Bool
    private let content = BoardDropView()
    /// Save… in a temporary board's title row.
    private lazy var saveButton = ActionButton(title: "Save…") { [coordinator, id] in coordinator.save(id) }
    private let canvas: CanvasView
    private let textures: TextureStore
    private let marks: MarkTiles
    private lazy var capsule: MessageCapsule = MessageCapsule { [weak self] in self?.capsuleNotice.show($0) }
    // The button at the end of each brings a margin of its own, which the right inset leaves out.
    private lazy var capsuleNotice: FloatingNotice = FloatingNotice(
        holding: capsule, insets: NSEdgeInsets(top: 11, left: 18, bottom: 11, right: 10), cornerRadius: 28)
    private lazy var card = ProblemCard { [weak self] in self?.copyProblems() } close: { [weak self] in self?.closeProblems() }
    private lazy var cardNotice = FloatingNotice(
        holding: card, insets: NSEdgeInsets(top: 11, left: 18, bottom: 14, right: 10), cornerRadius: 22)
    private var problems = ProblemNotice()
    /// Copies the command an empty sheet of a saved board shows.
    private lazy var copyCommand = ActionButton(symbol: "doc.on.doc", named: "Copy") { [weak self] in
        guard let self, let empty = status.emptySheet(ofBoardAt: boardPath) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(empty.command, forType: .string)
    }
    /// The command that adds images to the sheet shown, while that one is empty.
    private let commandText = WrappingLabel("")
    /// Shown while the sheet shown has nothing on it.
    private lazy var emptyBoard = isTemporary
        ? EmptyBoardView(side: 184, gap: 28, topGap: 8, headline: "Drop images to add them.", line: nil, actions: [])
        : EmptyBoardView(
            side: 184, gap: 28, topGap: 8, headline: "", line: "Add some from Terminal, and they show up here.",
            actions: [commandLine(commandText, copy: copyCommand)])
    /// The problems in bench mode, which shows no glass.
    private let problemBar = NSView()
    private let problemText = NSTextField(wrappingLabelWithString: "")
    /// The controls over the canvas; nil in bench mode.
    private(set) var controls: BoardControls?
    /// The board's sheets as tabs, in the title row, in the sidebar or with the controls. The title row and the tabs are nil
    /// in bench mode.
    private var tabs: SheetTabs?
    private var titleRow: TitleRow?
    /// What is selected on the board, and what shows it; nil in bench mode, where nothing can be.
    private var selecting: SelectionController?
    /// The comments of the board, and what shows them; nil in bench mode, which shows none.
    private var comments: CommentsController?
    /// The list of the marks of the sheet shown; nil in bench mode.
    private var objectList: ObjectsController?
    /// Shows the note being typed; nil in bench mode.
    private var notes: NoteController?
    /// Whether the note typed begins with the keyboard in its numbers.
    private var beginsNoteExact = false
    /// The write of the note typed that was refused last.
    private var refusedNote: BoardEdit?
    /// Holds the tabs down the window's left side; nil while they are elsewhere.
    private var sidebar: SheetSidebar?
    /// Nothing else in the window hears of the settings: what follows them does in `followSettings`, in one order.
    private lazy var settings = SheetSettings(in: .standard) { [weak self] in self?.followSettings() }
    /// Keeps the notices clear of the window's left side, or of the sidebar there.
    private var noticesSide: NSLayoutConstraint?
    /// Keeps the notices over the controls and the button of the sheet shown, and right above the row of sheets while that is
    /// open, where the window is high enough.
    private var noticesEnd: NSLayoutConstraint?
    private var noticesRest: NSLayoutConstraint?
    let boardPath: String
    private var status: BoardStatus
    private var pictureTimer: Timer?
    /// Where the sheet shown is remembered, and the one a request is to show; in bench mode it has neither.
    private var memory: SheetMemory
    /// The name being typed in a tab, and the sheet the plus is making.
    private var editing = SheetEditing()
    /// Whether the tabs say the keys that go to their sheets.
    var saysSheetKeys = false {
        didSet {
            guard saysSheetKeys != oldValue else { return }
            holdRow()
            showTabs()
        }
    }
    /// Whether the row of sheets at the bottom edge was opened to say the keys, and shuts with them.
    private var isRowHeld = false
    /// The label being typed on the board, and the edits to undo and to make again.
    private var boardEditing: BoardEditing
    /// Whether the window says why the label typed was refused.
    private var saysRefusal = false
    /// Whether it says that a press missed the picture the person points at.
    private var saysMiss = false
    /// The tool chosen while something typed was being written, which waits for that; nil while none was.
    private var toolAfterTyping: DrawingMode.Choice?
    /// Whether the button is down from a press beside the numbers of a stroke or a picture being typed.
    private var isPressedBesideNumbers = false
    /// Whether the last click placed a pin. What is typed shows then, and the second half of a double-click is not a press
    /// beside that.
    private var clickPlacedPin = false
    /// What the window showed, and what was selected there, as the edit being undone or made again was asked for.
    private var stepping: (sheet: SheetID?, selected: BoardSelection.Kept)?
    /// What had the keyboard as the last move of pictures or a round was asked for.
    private weak var keyboardAtMove: NSResponder?
    /// The question about the board, while it is asked, and the sheet and the board that is about.
    private var asking: (question: BoardQuestion, sheet: SheetID?, folder: FileID?)?
    /// All the sheets at once in place of the canvas, while they show, and what had the keyboard before.
    private var allSheets: (view: AllSheetsView, before: NSResponder?)?
    private var watcher: BoardWatcher?
    private var miniature: ProjectTile?
    var project: BoardProject? {
        didSet {
            if window.isMiniaturized { showMiniature() }
        }
    }
    /// The watcher now: a reading of any other is dropped.
    private var watch: WatchGeneration
    /// Set in a window that opened a step aside from another and not at the board's own place: where, and whether it
    /// was moved or resized since.
    private var stepped: (to: NSRect, moved: Bool)?

    /// Opens at `place`, on the sheet `replaced` says, or else the one the board's window last showed.
    init(
        id: WindowID, boardPath: String, isTemporary: Bool, watch: WatchGeneration, place: BoardWindowPlace,
        replacing replaced: HandedOver?, coordinator: AppCoordinator
    ) {
        self.id = id
        self.boardPath = boardPath
        self.isTemporary = isTemporary
        self.watch = watch
        self.coordinator = coordinator
        memory = SheetMemory(
            ofBoardAt: URL(filePath: boardPath), isTemporary: isTemporary, in: BenchSession.shared == nil ? .standard : nil)
        status = replaced?.status ?? BoardStatus(showing: memory.lastShown, followsPictures: BenchSession.shared == nil)
        boardEditing = BoardEditing(after: replaced?.history ?? EditHistory())
        window = NSWindow(
            contentRect: place.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        var refresh: () -> Void = {}
        textures = TextureStore { refresh() }
        marks = MarkTiles { refresh() }
        canvas = CanvasView(textures: textures, marks: marks)
        super.init()
        refresh = { [weak self] in
            self?.canvas.requestFrame()
            self?.showProblems()
        }

        window.title = isTemporary ? Self.temporaryTitle : URL(filePath: boardPath).lastPathComponent
        window.isDocumentEdited = isTemporary
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        if !isTemporary { window.representedURL = URL(filePath: boardPath) }
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // `OpenBoardsMenu` lists it, under its project.
        window.isExcludedFromWindowsMenu = true
        window.tabbingMode = .disallowed
        // Buttons come and go with what it says, and Tab is to reach them.
        window.autorecalculatesKeyViewLoop = true
        window.delegate = self
        installContent()
        window.makeFirstResponder(canvas)
        if BenchSession.shared != nil {
            // Bench mode measures the largest window on the built-in display, and keeps its frames out
            // of the app's defaults.
            window.setFrame(BenchSession.screen.visibleFrame, display: false)
        } else {
            if !isTemporary {
                // Reads the saved frame, if there is one, so the window first appears where it was.
                let named = window.setFrameAutosaveName(boardPath)
                precondition(named, "one window per board, so no other window uses the name \(boardPath)")
            }
            if case .exactly(let frame) = place { window.setFrame(frame, display: false) }
            content.takeDrops { [weak self] in self?.hint(for: $0) ?? .noSheetShown } onDrop: { [weak self] in self?.take($0) }
            if let drawing = replaced?.drawing { selecting?.goOn(after: drawing) }
            if replaced?.showsComments == true { comments?.open() }
            if replaced?.showsObjects == true { objectList?.open() }
            comments?.hidesPins = replaced?.hidesPins ?? false
        }
        startWatcher()
    }

    /// Opens the window, which is not on the screen yet, at `frame`. When that is not where it would have opened, the
    /// board's own place stays the one remembered until the window is moved or resized.
    func stepAside(to frame: NSRect) {
        guard frame != window.frame else { return }
        window.setFrameAutosaveName("")
        window.setFrame(frame, display: false)
        stepped = (to: window.frame, moved: false)
    }

    /// Remembers each frame of a window that stepped aside, from its first move on. AppKit does it for every other
    /// window.
    private func rememberMovedFrame() {
        guard !isTemporary, let stepped, stepped.moved || window.frame != stepped.to else { return }
        self.stepped?.moved = true
        window.saveFrame(usingName: boardPath)
    }

    /// Reads the board again under the watcher `watch` and follows the folder at its path now: each
    /// time the board is asked for again. A folder made again at the path since is a new board. Its first good reading
    /// then shows the sheet asked for, as a click on its tab does.
    func watchBoard(_ watch: WatchGeneration) {
        closeAllSheets()
        self.watch = watch
        memory.askAgain()
        boardEditing.reread()
        // The sheet asked for comes after where the window was to go before.
        if memory.waitingRequest(in: status) != nil { boardEditing.dropDestination() }
        startWatcher()
    }

    /// Starts the watcher of `watch`. The watcher before stops off the main thread: its stop waits
    /// for a reading under way, and a reading of it that still reaches the main queue is dropped.
    private func startWatcher() {
        stopWatcher()
        let watch = watch
        watcher = BoardWatcher(boardAt: URL(filePath: boardPath)) { [weak self] reading in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(reading, of: watch) }
            }
        }
    }

    private func stopWatcher() {
        guard let stopping = watcher else { return }
        watcher = nil
        DispatchQueue.global(qos: .utility).async { stopping.stop() }
    }

    /// The sheet the window shows; nil until it read its board.
    var shownSheet: SheetID? { status.shownSheet?.id }

    /// The folder of the board the window shows; nil until it read it.
    var shownFolder: FileID? { status.shown?.folderID }

    /// The sheet shown, for a PNG of it; nil when it has no images, and in bench mode, which makes none.
    var picturedSheet: PicturedSheet? { BenchSession.shared == nil ? editing.picturedSheet(of: status) : nil }

    /// The same with the pictures selected there, in reading order, or those of the round selected, for a PNG of them. Nil while none are,
    /// and while something is under way in the window: what is typed is not to be written for it.
    var picturedSelection: (sheet: PicturedSheet, pictures: [PanelID])? {
        guard isAtRest, let picturedSheet, let pictures = selecting?.picturesForExport(in: status) else { return nil }
        return (picturedSheet, pictures)
    }

    /// Has Save… in a temporary board's title row on or off, as File > Save… is for the window.
    func allowSave(_ allowed: Bool) {
        if isTemporary { saveButton.isEnabled = allowed }
    }

    /// Zooms as AppKit does, but for a window that fills the screen and never had a smaller frame to go back to: that one
    /// goes to the size and place of the blank board.
    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        guard newFrame == window.frame else { return true }
        window.setFrame(defaultContentRect(on: openingScreen(of: window)), display: true, animate: true)
        return false
    }

    /// Whether the window closes as asked: what is being typed is written first, and a temporary board is asked about.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        coordinator.shouldClose(id)
    }

    func windowWillClose(_ notification: Notification) {
        pictureTimer?.invalidate()
        status.stopWaiting()
        removeMiniature()
        // Frees the name for this board's next window, which may open before this one is freed.
        // The explicit save keeps the stored frame whatever clearing the name does to it.
        let name = window.frameAutosaveName
        if !name.isEmpty {
            window.setFrameAutosaveName("")
            window.saveFrame(usingName: name)
        }
        boardEditing.cancel()
        boardEditing.discardNote()
        selecting?.show(nil)
        notes?.close()
        tabs?.takesMouse = nil
        editing.cancel()
        showTabs()
        shutRow()
        closeAllSheets()
        comments?.stop()
        content.stopTakingDrops()
        stopWatcher()
        canvas.stop()
        textures.close()
        marks.close()
        coordinator.closed(id)
    }

    private func apply(_ reading: Result<BoardSnapshot, TackError>, of watch: WatchGeneration) {
        guard watch == self.watch, watcher != nil else { return }
        let answered = memory.answered
        // A window that has not shown its board yet has nothing under the person's hands.
        let isBusy = status.shown != nil && staysOnSheet
        let update = memory.apply(reading, to: &status, staying: isTyping, busy: isBusy, leaving: canvas.leaveSheet)
        let news = editing.read(status)
        let wasInDoubt = boardEditing.isInDoubt
        boardEditing.read(status)
        show(update)
        showTabs()
        if memory.answered > answered {
            closeAllSheets()
            showPictureAskedFor()
        }
        showTyping()
        nameRoundMade()
        if wasInDoubt, !boardEditing.isInDoubt {
            status.finishRestoring()
            coordinator.say(.edited, on: id)
        }
        if let news { coordinator.say(news, on: id) }
        // Routing hears of the reading once the window shows what it changed.
        coordinator.read(reading, by: watch, in: id, status: status)
        followPictures()
    }

    func adding(_ drop: Drop) { status.adding(drop) }
    func adding(_ write: RoundWrite) { status.adding(write) }
    func writing(_ write: EditWrite) { status.writing(write) }

    /// Whether something is typed on the board: words, or the numbers of a mark or of pictures.
    private var isTyping: Bool { boardEditing.isTyping || selecting?.isTypingNumbers == true }

    /// Whether nothing is under way in the window: nothing typed, drawn, moved, asked or being written, and All Sheets is not open.
    private var isAtRest: Bool {
        coordinator.arrangesBoard(in: id) && !boardEditing.isInDoubt && !boardEditing.isTyping
            && !boardEditing.isDrawing && !boardEditing.isAiming && editing.field == nil && !window.isTyping
            && selecting?.isBusy != true && asking == nil && window.attachedSheet == nil && allSheets == nil
    }

    private var staysOnSheet: Bool {
        guard isAtRest, !canvas.isPressed, !canvas.isPanning else { return true }
        if !window.isMiniaturized, NSEvent.pressedMouseButtons != 0, window.frame.contains(NSEvent.mouseLocation) { return true }
        guard NSApp.isActive, window.isKeyWindow, !window.isMiniaturized else { return false }
        return NSEvent.pressedMouseButtons != 0 || !coordinator.isQuiet
    }

    /// Shows a picture asked for, or else the sheet of new pictures, once the person's hands are off the window, and looks again until then.
    private func followPictures() {
        if memory.waitsForPicture(in: status) { answerRequest() }
        if status.hasNewPictures {
            let update = memory.followPictures(in: &status, staying: staysOnSheet, leaving: canvas.leaveSheet)
            if update != .unchanged {
                selecting?.keepSelection()
                show(update)
            }
        }
        if !status.hasNewPictures, !memory.waitsForPicture(in: status) {
            pictureTimer?.invalidate()
            pictureTimer = nil
        } else if pictureTimer == nil {
            pictureTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPictures() }
            }
        }
    }

    // MARK: - The sheets made and renamed by hand

    /// Does what was done in the tabs, or with all the sheets shown. Whatever takes the focus from the field in a tab commits
    /// the name typed there first, and a sheet chosen waits for what is typed on the board to be written.
    private func take(_ event: SheetTabs.Event) {
        switch event {
        case .choose(let sheet):
            guard leavesCrop() else { return }
            status.stopWaiting()
            commitName()
            editing.choose()
            go(to: .sheet(sheet))
        case .edit(let sheet):
            guard commitText(), coordinator.namesSheets(in: id) else { return }
            editing.begin(sheet, in: status)
            showTabs()
        case .makeSheet:
            guard commitName(), commitText(), let change = editing.makeSheet(in: status, answered: memory.answered)
            else { return }
            status.stopWaiting()
            coordinator.change(change, on: id)
        case .type(let text):
            editing.type(text)
        case .commit:
            commitName(leaving: false)
        case .leave:
            commitName()
        case .giveUp:
            editing.cancel()
            showTabs()
        case .openRow:
            openRow()
            tabs?.takeFocus()
        case .shutRow:
            shutRow()
        }
    }

    /// Whether another sheet can be shown, another picture selected or the comments sent: not while a crop is being chosen, which says so.
    private func leavesCrop() -> Bool {
        guard selecting?.isCropping == true else { return true }
        selecting?.askToFinishCrop()
        return false
    }

    /// Opens the row of sheets at the window's bottom edge at the sheet shown. Nothing where they are elsewhere.
    private func openRow() {
        guard let tabs, tabs.place == .bottom, !tabs.isOpen else { return }
        tabs.isOpen = true
        showSheets()
        tabs.revealInRow()
    }

    /// Opens a shut row at the bottom edge while its tabs say their keys, and leaves the keyboard where it is. The row stays when a name
    /// is typed in it by the end.
    private func holdRow() {
        if saysSheetKeys {
            guard allSheets == nil, tabs?.isOpen == false, sheetTabs.contains(where: { $0.number != nil }) else { return }
            openRow()
            isRowHeld = tabs?.place == .bottom
        } else if isRowHeld {
            if editing.field == nil { shutRow() }
            isRowHeld = false
        }
    }

    /// Shuts the row of sheets, after the name being typed in it is written. The focus goes back to its button when it is
    /// still in the row.
    private func shutRow() {
        isRowHeld = false
        commitName()
        guard let tabs, tabs.isOpen else { return }
        let hadFocus = tabs.rowHasFocus
        tabs.isOpen = false
        if hadFocus { tabs.takeFocus() }
        showSheets()
    }

    /// Commits the name being typed in a tab, when there is one, and ends that unless `leaving` is false: a name refused
    /// is typed on then. False when no sheet can have the name, which the window says; what refuses it as it is written
    /// comes to `ended`.
    @discardableResult
    private func commitName(leaving: Bool = true) -> Bool {
        let commit = editing.commit(leaving: leaving)
        showTabs()
        switch commit {
        case .nothing: return true
        case .write(let change):
            coordinator.change(change, on: id)
            return true
        case .refused(let news):
            coordinator.say(news, on: id)
            return false
        }
    }

    /// Takes what came of `change`, which the window asked for.
    func ended(_ change: SheetChange, _ outcome: Result<WrittenSheet, SheetRefusal>) {
        editing.ended(change, outcome, in: status)
        showTabs()
        goToSheetMade()
    }

    /// Shows the sheet the plus made, once it is written and read, and has its name typed when the window has the keys. Not
    /// while something is typed on the board: the window goes there after.
    private func goToSheetMade() {
        guard !boardEditing.isTyping, let sheet = editing.takeNewSheet(in: status, answered: memory.answered) else { return }
        status.stopWaiting()
        show(memory.show(sheet, in: &status, leaving: canvas.leaveSheet))
        closeAllSheets()
        guard window.isKeyWindow, coordinator.namesSheets(in: id) else { return }
        editing.begin(sheet, in: status)
        if editing.field?.sheet == sheet { openRow() }
        showTabs()
    }

    /// Whether keys go to other sheets now: not while a name is typed or a crop is chosen, nor in bench mode, which has no tabs.
    private var goesToSheets: Bool { tabs != nil && editing.field == nil && selecting?.isCropping != true }

    /// The sheet `step` tabs after the one shown. Nil past the ends, and while keys go to none.
    private func sheet(by step: Int) -> SheetID? {
        guard goesToSheets else { return nil }
        let sheets = status.tabs
        guard let shown = sheets.firstIndex(where: \.isShown), sheets.indices.contains(shown + step) else { return nil }
        return sheets[shown + step].id
    }

    func hasSheet(by step: Int) -> Bool { sheet(by: step) != nil }

    /// Shows the sheet `step` tabs after the one shown, as a click on its tab does.
    func stepSheet(by step: Int) {
        guard let sheet = sheet(by: step) else { return }
        take(.choose(sheet))
    }

    /// The sheet that Cmd with `number` goes to. Nil when there is none, and while keys go to none.
    private func sheet(numbered number: Int) -> SheetID? { goesToSheets ? SheetKeys.sheet(number, among: status.tabs) : nil }

    func hasSheet(numbered number: Int) -> Bool { sheet(numbered: number) != nil }

    /// Shows the sheet that Cmd with `number` goes to, as a click on its tab does.
    func goToSheet(numbered number: Int) {
        guard let sheet = sheet(numbered: number) else { return }
        take(.choose(sheet))
    }

    private func showTabs() {
        tabs?.show(sheetTabs, of: status.shown, naming: editing.field)
        showSheets()
        if let allSheets, let snapshot = status.shown { allSheets.view.show(sheetTabs, of: snapshot) }
    }

    /// What the tabs, and the tiles of All Sheets, say of the board's sheets.
    private var sheetTabs: [SheetTab] {
        let tabs = editing.tabs(of: status)
        return saysSheetKeys && goesToSheets ? SheetKeys.number(tabs) : tabs
    }

    /// The sidebar, or the button and the open row at the bottom edge, are there with a board that was read, and away while
    /// something lies over the canvas.
    private func showSheets() {
        let areThere = status.shown != nil && canvas.cover == nil
        sidebar?.isHidden = !areThere
        controls?.showSheets(areThere)
        clearNotices()
    }

    /// Keeps what the window says, and the card beside the board, clear of what is at its bottom edge now.
    private func clearNotices() {
        guard let controls else { return }
        noticesEnd?.constant = -controls.clearance
        noticesRest?.constant = -(controls.clearanceOfRow ?? controls.clearance)
        let room = (left: canvas.coveredLeft, bottom: controls.clearanceOfRow ?? controls.clearance)
        comments?.room = room
        objectList?.room = room
    }

    // MARK: - The settings

    /// Has the board's sheets where the settings have them, and what lies beside them make room. The board stays where it is
    /// in the window. A name being typed is written before the sheets go to another place, and one refused does not keep them
    /// from it.
    private func followSettings() {
        let place = settings.placement
        let isMoved = tabs?.place != place
        let hadFocus = tabs?.haveFocus ?? false
        selecting?.cancelPress()
        comments?.cancelPress()
        if isMoved {
            shutRow()
            sidebar?.removeFromSuperview()
            let tabs = SheetTabs(in: place, over: canvas) { [weak self] in
                self?.selecting?.escapeShutsRow ?? false
            } onEvent: { [weak self] in
                self?.take($0)
            }
            tabs.onAim = { [weak self] in self?.selecting?.followSheets() }
            self.tabs?.takesMouse = nil
            self.tabs = tabs
            followMouse()
            sidebar = place == .left ? SheetSidebar(holding: tabs, over: canvas, in: content, above: emptyBoard) : nil
            controls?.hold(place == .bottom ? tabs : nil)
        }
        let isInTitleRow = place == .titleRow
        titleRow?.show(isInTitleRow ? tabs : nil, withPictures: isInTitleRow && settings.showsThumbnails)
        tabs?.showsThumbnails = !isInTitleRow || settings.showsThumbnails
        canvas.coveredLeft = place == .left ? SheetSidebar.covered : 0
        emptyBoard.frame = NSRect(
            x: canvas.coveredLeft, y: 0, width: content.bounds.width - canvas.coveredLeft, height: content.bounds.height)
        noticesSide?.constant = canvas.coveredLeft + Self.noticesGap
        fitWidth()
        guard isMoved else { return }
        showTabs()
        if hadFocus { tabs?.takeFocus() }
    }

    /// Has what is over the board fit the window's width: the buttons of what the window says are below the words where the room
    /// beside the sidebar is too narrow for both, and the button of the sheet shown is above the controls where both have no
    /// room in one bar. What an empty sheet shows stays clear of that button.
    private func fitWidth() {
        capsule.isNarrow = content.bounds.width - canvas.coveredLeft < 560
        guard let controls else { return }
        controls.fit(to: content.bounds.width)
        notes?.fit()
        emptyBoard.bottomGap = tabs?.place == .bottom ? controls.clearance : EmptyBoardView.edgeGap
        clearNotices()
    }

    // MARK: - What is selected

    /// The least room between what an arrow key selects and what lies over the board, in points: the line around it shows.
    private static let clearMargin = 2 * BoardOverlay.lineWidth
    /// With less room than this left over what is at its bottom edge, that lies over what is selected.
    private static let leastClearHeight = 120.0
    /// With less room than this left beside the comments or the marks, those do.
    private static let leastClearWidth = 160.0

    /// The part of the canvas below the title row, between the sidebar and the comments or the marks and over the controls and what the
    /// window says.
    private var clearArea: ViewRect {
        let (viewport, margin) = (canvas.viewport, Self.clearMargin)
        let (left, top) = (viewport.coveredLeft + margin, viewport.coveredTop + margin + (comments?.barReach ?? 0))
        // From the bottom edge up, as the content has it.
        let controlsTop = controls.map { $0.clearanceOfRow ?? $0.clearance } ?? margin
        let notices = [capsuleNotice.glass, cardNotice.glass].filter { !$0.isHidden }.map { $0.convert($0.bounds, to: content).maxY + margin }
        let bottom = max(controlsTop, notices.max() ?? 0)
        let isLow = viewport.size.height - top - bottom < Self.leastClearHeight
        let width = viewport.size.width - left - margin
        let beside = width - (comments?.reach ?? objectList?.reach ?? 0)
        return ViewRect(
            x: left, y: top, width: max(1, beside < Self.leastClearWidth ? width : beside),
            height: max(1, viewport.size.height - top - (isLow ? margin : bottom)))
    }

    /// Whether `key`, a command of the Picture menu, acts on the window.
    func takes(_ key: BoardKey) -> Bool {
        switch key == .placePin ? pinned : nil {
        case .typed:
            window.attachedSheet == nil && boardEditing.comment?.isWriting == false && !boardEditing.isDrawing
                && selecting?.leaves(.placePinForComment) == true
        case .chosen(let number):
            number != nil && window.attachedSheet == nil && editsBoard && selecting?.leaves(.placePinForComment) == true
        case nil: selecting?.takes(key) ?? false
        }
    }

    func take(_ key: BoardKey) {
        switch key == .placePin ? pinned : nil {
        case .typed: take(.aim)
        case .chosen(let number): if let number { placePin(ofComment: number) }
        case nil: _ = selecting?.take(key)
        }
    }

    /// The comment Place Pin is for rather than the picture selected.
    private enum Pinned {
        case typed
        /// The one chosen on the card, which has the keyboard; nil when that is not Open.
        case chosen(Int64?)
    }

    private var pinned: Pinned? {
        if boardEditing.comment != nil { return .typed }
        return comments?.hasKeyboard == true ? .chosen(comments?.chosenOpen) : nil
    }

    /// The places `key` offers for what is selected now; nil when it does nothing.
    func choices(for key: BoardKey) -> MoveChoices? { selecting?.choices(for: key) }

    func move(_ move: BoardEditing.Move, by key: BoardKey) {
        selecting?.move(move, by: key)
    }

    // MARK: - What is typed on the board, and what is undone

    /// Commits what is being typed in the window: the name of a sheet, and the label of a picture or a round or a comment. False
    /// when one of them is refused, which the window says; what refuses them as they are written comes to `ended`. A question
    /// about the board is answered no.
    func commitTyping() -> Bool {
        asking?.question.cancel()
        let isNamed = commitName()
        return commitText() && isNamed
    }

    /// Whether nothing is left in the window that goes with it: what is being typed is committed, and a stroke that did not get onto the
    /// board is shown to review.
    func commitAll() -> Bool {
        guard commitTyping() else { return false }
        guard let selecting, selecting.hasStrokesToReview else { return true }
        closeAllSheets()
        if let sheet = selecting.sheetToReview { take(.choose(sheet)) }
        selecting.askToReviewStrokes()
        return false
    }

    /// Commits the label, the comment, the note, the stroke or the place of a picture being typed, when there is one. False when it is
    /// refused: it is typed on then.
    @discardableResult
    private func commitText() -> Bool {
        endComposition()
        guard comments?.settleDrawing() != false else { return false }
        let selected = selecting?.kept ?? .init()
        return selecting?.commitNumbers() != false && commit { editing, status throws(NoteDraft.Failure) in
            try editing.commit(in: status, before: selected)
        }
    }

    /// Goes to `destination` once what is being typed on the board is written. A press under way there is given up.
    private func go(to destination: BoardEditing.Destination) {
        endComposition()
        guard comments?.settleDrawing() != false else { return }
        selecting?.cancelPress()
        let selected = selecting?.kept ?? .init()
        // A sheet asked for from outside is not to show once the numbers are written: this takes its place.
        boardEditing.leave()
        guard selecting?.commitNumbers() != false else { return boardEditing.dropDestination() }
        commit { editing, status throws(NoteDraft.Failure) in
            try editing.go(to: destination, in: status, before: selected)
        }
    }

    /// Has what an input method composes be part of what is typed.
    private func endComposition() {
        comments?.endComposition()
        notes?.endComposition()
    }

    /// Does what `commit` gives. False when it was refused, which is said, for a note beside its numbers.
    @discardableResult
    private func commit(
        _ commit: (inout BoardEditing, BoardStatus) throws(NoteDraft.Failure) -> BoardEditing.Commit
    ) -> Bool {
        do throws(NoteDraft.Failure) {
            return self.commit(try commit(&boardEditing, status))
        } catch {
            showTyping()
            notes?.refuse(error)
            return false
        }
    }

    /// Does what committing a label or a comment, a deletion, a move, or undoing an edit, gave. False when it was refused, which
    /// the window says.
    @discardableResult
    private func commit(_ commit: BoardEditing.Commit) -> Bool {
        showTyping()
        switch commit {
        case .nothing, .waits: return true
        case .write(let edit):
            coordinator.edit(edit, on: id)
            return true
        case .refused(let news):
            saysRefusal = boardEditing.field != nil
            coordinator.say(news, on: id)
            return false
        }
    }

    /// Says `news` beside the note or the comment being typed, or the stroke to review, when it is about that. False when it is not.
    func saysInPlace(_ news: WindowNews) -> Bool {
        if let reason = news.message, selecting?.reviewsStroke(because: reason) == true { return true }
        if case .notEdited(let edit, let refusal) = news, refusal != .mayHaveLanded, edit == refusedNote, boardEditing.note != nil,
           let reason = news.message {
            notes?.refuse(reason)
            return true
        }
        guard news.isOfTypedComment, boardEditing.comment != nil, let reason = news.message else { return false }
        switch news {
        case .notAPixel(.x): comments?.refuse(reason, at: .x)
        case .notAPixel(.y): comments?.refuse(reason, at: .y)
        case .commentBlank: comments?.refuse(boardEditing.comment?.wordsPrompt ?? reason)
        default: comments?.refuse(reason)
        }
        return true
    }

    /// Shows the field of the label, the comment or the note typed as it is now. Once there is none, the window goes where it was asked
    /// to go meanwhile, and after a note back to Select. `written` is the number of the comment that was typed and is on the board now.
    private func showTyping(written: Int64? = nil) {
        selecting?.show(boardEditing.field)
        objectList?.isAway = boardEditing.comment != nil
        comments?.show(boardEditing.comment, written: written)
        if boardEditing.comment != nil, let drawn = selecting?.drawn { comments?.follow(drawn) }
        let hadNote = notes?.isTyping == true
        if let note = boardEditing.note {
            notes?.show(
                note, on: status.shownSheet?.place(of: note.panel) ?? "", isWriting: boardEditing.isWritingNote, isExact: beginsNoteExact)
        } else {
            notes?.close()
            refusedNote = nil
            if hadNote { selecting?.choose(.select) }
        }
        if hadNote || boardEditing.note != nil { selecting?.followTyping() }
        // They are away while the person points at a picture for a comment, or draws on it.
        selecting?.offerHandles()
        followMouse()
        if saysMiss, !isAiming {
            saysMiss = false
            coordinator.say(.edited, on: id)
        }
        showTools()
        guard !boardEditing.isTyping else { return }
        if saysRefusal {
            saysRefusal = false
            coordinator.say(.edited, on: id)
        }
        if let tool = toolAfterTyping {
            toolAfterTyping = nil
            choose(.tool(tool))
        }
        switch boardEditing.takeDestination() {
        case .sheet(let sheet):
            // Chosen since, it takes the place of a sheet asked for.
            choose(sheet)
            closeAllSheets()
        case .allSheets:
            answerRequest()
            showAllSheets()
        case nil: answerRequest()
        }
        goToSheetMade()
    }

    /// Shows the sheet asked for while something was typed, when there is one.
    private func answerRequest() {
        guard boardEditing.answersRequests, selecting?.isTypingNumbers != true else { return }
        let answered = memory.answered
        let update = memory.answer(in: &status, busy: staysOnSheet, leaving: canvas.leaveSheet)
        guard memory.answered > answered else { return }
        show(update)
        closeAllSheets()
        showPictureAskedFor()
    }

    /// Fills the window with the picture asked for, when the request just answered was for one.
    private func showPictureAskedFor() {
        guard let picture = memory.takePicture() else { return }
        // The canvas of a window on its way to the screen may have no size yet, and then places nothing.
        content.layoutSubtreeIfNeeded()
        selecting?.fill(with: picture)
    }

    /// What a drag of `offer` over the window shows.
    private func hint(for offer: [OfferedItem]) -> DropHint {
        guard boardEditing.comment == nil else { return .commentFirst }
        guard selecting?.isCropping != true else { return .cropFirst }
        let hint = coordinator.hint(for: offer, over: id)
        return !isTemporary && shownSheet == nil && hint.images(in: offer) > 0 ? .noSheetShown : hint
    }

    /// Takes `offer`, dropped on the window.
    private func take(_ offer: [OfferedItem]) {
        closeAllSheets()
        if refusesImages(of: .files(offer)) { return }
        coordinator.dropped(offer, on: id)
    }

    /// Whether `clipping`, dropped or pasted on the window, has images for a saved board that wait for it to be read again: while
    /// it is not known what came of the last edit. The window then says so.
    private func refusesImages(of clipping: Clipping) -> Bool {
        let addsImages = switch clipping {
        case .files(let offer): coordinator.hint(for: offer, over: id).images(in: offer) > 0
        case .image: true
        }
        guard !isTemporary, addsImages, let news = boardEditing.refusesImages else { return false }
        coordinator.say(news, on: id)
        return true
    }

    /// Images dropped on the window were put on its board as `pieces`.
    func dropped(_ pieces: SheetPieces) {
        boardEditing.dropped(pieces, in: status)
    }

    /// Takes what came of images dropped on the window, for its saved board in `folder`.
    func added(_ outcome: RoundOutcome, in folder: FileID) {
        boardEditing.added(outcome, in: folder, status: status)
    }

    /// Takes what came of `edit`, which the window asked for. An edit undone or made again is shown on its sheet, with what was
    /// selected there then, unless something else was chosen or selected since it was asked for.
    func ended(_ edit: BoardEdit, _ outcome: Result<WrittenBoard, EditRefusal>) {
        defer {
            if !boardEditing.isInDoubt, case .putting = edit.change { status.finishRestoring() }
            followPictures()
        }
        let isOfNote = boardEditing.isOfNote(edit)
        boardEditing.ended(edit, outcome, in: status)
        selecting?.ended(edit, outcome)
        switch outcome {
        case .success(let written):
            show(status.take(written))
            if let words = edit.announcement { announce(words) }
        case .failure:
            saysRefusal = boardEditing.field != nil
            toolAfterTyping = nil
            if isOfNote { refusedNote = edit }
        }
        let comment: Int64? = if case .comment(let change) = edit.change, case .success = outcome { change.comment.item.number } else { nil }
        let answered = memory.answered
        showTyping(written: edit.selects == nil ? comment : nil)
        // What was asked for while the note was typed has the window now, and the note does not take it back.
        if isOfNote, memory.answered == answered, case .success = outcome { showWritten(edit) }
        nameRoundMade()
        guard let selects = edit.selects else { return }
        let isWanted = stepping.map { $0.sheet == shownSheet && selecting?.isStill($0.selected) == true } ?? false
        stepping = nil
        guard case .success = outcome, isWanted, allSheets == nil, !boardEditing.isTyping else { return }
        let sheet = status.board.flatMap(edit.change.sheet(on:)) ?? edit.change.sheet
        show(memory.show(sheet, in: &status, leaving: canvas.leaveSheet))
        selecting?.reveal(selects)
        if case .picture = edit.change { selecting?.tellPlace() }
        if let comment { comments?.choose(comment) }
    }

    /// Selects the note `edit` wrote and has it in view, unless the person went on to another sheet or tool.
    private func showWritten(_ edit: BoardEdit) {
        guard let mark = edit.writtenMark, edit.change.sheet == shownSheet, allSheets == nil, let selecting, selecting.choice == .select
        else { return }
        selecting.reveal(mark)
    }

    /// The comments of the board are being sent.
    func sends() {
        comments?.sends()
    }

    /// Takes what came of that.
    func sent(_ outcome: Result<SentBoard, EditRefusal>) {
        boardEditing.sent(outcome, in: status)
        if case .success(let sent) = outcome { show(status.take(sent.written)) }
        comments?.sent(outcome)
        followPictures()
    }

    /// Selects the round made of the pictures selected, once it is written and read, and has its label typed when the window has the
    /// keys and the keyboard is still where it was. Not once the person went on to the comments.
    private func nameRoundMade() {
        guard let selecting, let round = boardEditing.takeRoundToName(
            in: status, selected: selecting.kept, inComments: comments?.hasKeyboard == true), allSheets == nil
        else { return }
        selecting.reveal(.init(.round(round)))
        // The canvas has the keyboard of a chip that went with its round.
        let holder = window.firstResponder
        guard window.isKeyWindow, holder === keyboardAtMove || holder === canvas, editsBoard else { return }
        edit(.round(round))
    }

    /// Has a press beside what is typed on the board commit that and reach nothing else, while there is some and until the
    /// button is up again.
    private func followMouse() {
        let isNeeded = boardEditing.isTyping || boardEditing.takesMouse || selecting?.isTypingNumbers == true || isPressedBesideNumbers
        guard isNeeded != (tabs?.takesMouse != nil) else { return }
        tabs?.takesMouse = isNeeded ? { [weak self] in self?.takesMouse($0) ?? false } : nil
    }

    /// Whether `event` of the mouse belongs to a press beside what is typed on the board.
    private func takesMouse(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            if event.clickCount == 1 { clickPlacedPin = false }
            guard event.window === window else { return false }
            let passes = !clickPlacedPin && passes(event)
            isPressedBesideNumbers = selecting?.isTypingNumbers == true && !passes
            guard boardEditing.press(passes: passes) || isPressedBesideNumbers else { return false }
            // Taken from the window, a press does not bring it forward.
            if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
            // Beside a crop it does nothing at all.
            if !clickPlacedPin, selecting?.isCropping != true { commitText() }
            return true
        case .leftMouseUp:
            defer {
                isPressedBesideNumbers = false
                followMouse()
            }
            return boardEditing.release() || isPressedBesideNumbers
        default:
            return boardEditing.takesMouse || isPressedBesideNumbers
        }
    }

    /// How near to its edges the window is resized by, in points.
    private static let edgeWidth = 4.0

    /// Whether `press` does what it does also while something is typed on the board: where that is typed, on what the window
    /// says, on its own three buttons and at its edges. While the person points at a picture every press does.
    private func passes(_ press: NSEvent) -> Bool {
        if isAiming { return true }
        let point = press.locationInWindow
        let buttons = [.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
        let isOnButton = buttons.contains { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.contains($0.convert(point, from: nil)) }
        let isAtEdge = !NSRect(origin: .zero, size: window.frame.size)
            .insetBy(dx: Self.edgeWidth, dy: Self.edgeWidth).contains(point)
        let hit = window.view(at: point)
        let isOnNotice = [capsuleNotice.glass, cardNotice.glass].contains { hit?.isDescendant(of: $0) ?? false }
        // The handles of a crop are there while its numbers are. And the first click of a double-click on another handle opened the numbers
        // of that, which stay.
        let isOnHandle = hit is CropHandle || press.clickCount > 1 && hit is BoardHandle
        return selecting?.isInField(press) == true || comments?.isInEditor(press) == true || selecting?.isInInspector(press) == true
            || notes?.isInside(press) == true || isOnButton || isAtEdge || isOnNotice || isOnHandle
    }

    /// Forgets `entry`, which `step` could not be done for.
    func skip(_ step: HistoryStep, of entry: EditHistory.Entry) {
        boardEditing.skip(step, of: entry)
    }

    // MARK: - All the sheets at once

    /// Whether View > All Sheets acts on the window: once it read its board, not while a crop is being chosen, and not in bench mode, which
    /// has no tabs.
    var hasAllSheets: Bool { tabs != nil && status.shown != nil && selecting?.isCropping != true }

    var showsAllSheets: Bool { allSheets != nil }

    /// Shows all the sheets at once, below the title row and in place of the canvas, or the canvas again. A name being typed
    /// is written first, and one that no sheet can have stays in its field and leaves it at that. What is typed on the board is
    /// written first too, and they show once it is. The row of sheets at the bottom edge is shut, and stays so.
    func toggleAllSheets() {
        guard !showsAllSheets else { return closeAllSheets() }
        guard hasAllSheets, commitName(leaving: false) else { return }
        go(to: .allSheets)
    }

    private func showAllSheets() {
        guard !showsAllSheets, let snapshot = status.shown else { return }
        shutRow()
        let view = AllSheetsView(sheetTabs, of: snapshot) { [weak self] event in
            switch event {
            case .choose(let sheet): self?.take(.choose(sheet))
            case .makeSheet: self?.take(.makeSheet)
            case .close: self?.closeAllSheets()
            }
        }
        allSheets = (view, before: window.firstResponder)
        view.translatesAutoresizingMaskIntoConstraints = false
        // Over the canvas and what an empty sheet shows, and under all the rest.
        content.addSubview(view, positioned: .above, relativeTo: emptyBoard)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            view.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        content.layoutSubtreeIfNeeded()
        window.makeFirstResponder(view)
        cover(with: view)
    }

    /// Shows the canvas again when all the sheets show: at whatever shows one of them, a drop, and when it is asked for. The
    /// keyboard, when they have it, goes back to what had it before, or else to the canvas.
    private func closeAllSheets() {
        guard let (view, before) = allSheets else { return }
        allSheets = nil
        cover(with: nil)
        if let focused = window.firstResponder as? NSView, focused.isDescendant(of: view) {
            let isThere = (before as? NSView).map { $0.window === window && !$0.isHiddenOrHasHiddenAncestor } ?? false
            window.makeFirstResponder(isThere ? before : canvas)
        }
        view.removeFromSuperview()
        holdRow()
    }

    /// Has `view` lie over the canvas, which then takes no input, and what else lies over it go; nil has all that back.
    private func cover(with view: NSView?) {
        if view != nil { asking?.question.cancel() }
        canvas.cover = view
        controls?.followCover()
        selecting?.followCover()
        comments?.followCover()
        objectList?.followCover()
        showEmptyBoard()
        showSheets()
    }

    private func showEmptyBoard() {
        emptyBoard.isHidden = canvas.cover != nil || status.emptySheet(ofBoardAt: boardPath) == nil
    }

    // MARK: - The drawing tool

    /// Whether `choice`, of the Tool menu or the controls, can be made now: on a sheet with something to draw on, not while a question or
    /// a panel is open or the person points at a picture, nor while the mouse button is down on the board. What a stroke goes on is for a
    /// tool.
    func takes(_ choice: DrawingChoice) -> Bool {
        guard hasTools, window.attachedSheet == nil, let selecting, !selecting.isPressing else { return false }
        if case .target = choice { return selecting.choice != .select }
        return true
    }

    /// Whether the controls offer the tools. They stay as they are during a press, which is over soon.
    private var hasTools: Bool { canvas.hasSheet && canvas.cover == nil && !isAiming && selecting?.isCropping != true }

    func shows(_ choice: DrawingChoice) -> Bool {
        switch choice {
        case .tool(let tool): selecting?.choice == tool
        case .target(let target): selecting.map { $0.choice != .select && $0.target == target } ?? false
        }
    }

    /// What is being typed is written before a tool is chosen, and one refused leaves it at that.
    func choose(_ choice: DrawingChoice) {
        defer { showTools() }
        guard let selecting, takes(choice), commitTyping() else { return }
        switch choice {
        case .target(let target): selecting.choose(target)
        case .tool(let tool) where boardEditing.isTyping: toolAfterTyping = tool
        case .tool(let tool): selecting.choose(tool)
        }
        // Chosen with the keyboard in the controls, that stays there.
        if (window.firstResponder as? NSView).map({ controls.map($0.isDescendant) ?? false }) != true { window.makeFirstResponder(canvas) }
    }

    private func showTools() {
        guard let selecting else { return }
        controls?.show(selecting.choice, on: selecting.target, choosing: hasTools)
    }

    // MARK: - The comments

    /// Whether View > Comments, or the button of the controls, acts on the window: once it read its board, not while something
    /// covers that or a question or a panel is open, nor while the mouse button is down on the board, the person draws for a comment
    /// or a crop is being chosen.
    var hasComments: Bool {
        comments != nil && status.shown != nil && canvas.cover == nil && window.attachedSheet == nil && selecting?.isPressing != true
            && !boardEditing.isDrawing && selecting?.isCropping != true
    }

    var showsComments: Bool { comments?.isOpen ?? false }

    /// Opens the comments, or closes them.
    func toggleComments() {
        guard hasComments else { return }
        if showsComments { comments?.close() } else if entersComments() { comments?.open() }
    }

    /// Whether View > Show Objects acts on the window: as Comments does, on a sheet and not while the person points at a picture.
    var hasObjects: Bool { objectList != nil && hasComments && !isAiming && status.shownSheet != nil }

    /// Opens the list of the marks, in the place of the comments, with the keyboard at the front one, or closes it when it has that.
    func showObjects() {
        guard hasObjects, let objectList else { return }
        if objectList.hasKeyboard { return objectList.close() }
        guard entersCard() else { return }
        comments?.close()
        objectList.read(selecting?.objects)
        objectList.open()
    }

    /// Whether View > Hide Pins acts on the window: while a comment is on a pixel or has something drawn, and while the pins are away.
    var hasPins: Bool {
        status.shown != nil && canvas.cover == nil && selecting?.leaves(.hidePins) == true
            && comments.map { $0.hidesPins || $0.hasPinsOrDrawings } ?? false
    }
    var hidesPins: Bool { comments?.hidesPins ?? false }

    func togglePins() {
        if hasPins { comments?.hidesPins.toggle() }
    }

    /// Whether the comments can be opened, in the place of the list of the marks.
    private func entersComments() -> Bool {
        guard entersCard() else { return false }
        objectList?.close()
        return true
    }

    /// Whether a card beside the board can be: what is being typed is committed first, and stays when it is refused. The row of
    /// sheets at the bottom edge is shut.
    private func entersCard() -> Bool {
        guard hasComments, commitTyping() else { return false }
        shutRow()
        return true
    }

    /// Shows the sheet `id` in place of the one shown.
    private func choose(_ id: SheetID) {
        show(memory.choose(id, in: &status, leaving: canvas.leaveSheet))
    }

    /// What the window that takes this one's place is to go on with, as the board is saved: the same sheet where it is, with
    /// the dots and the views of the others, the edits to undo and to make again, and the comments when they are open, without
    /// their pins when those are away.
    func handOver() -> HandedOver {
        HandedOver(
            status: BoardStatus(replacing: status, leaving: canvas.leaveSheet()), history: boardEditing.history,
            showsComments: showsComments, showsObjects: objectList?.isOpen ?? false, hidesPins: hidesPins, drawing: selecting?.drawing)
    }

    /// Shows what `update` says changed in `status`. What is selected follows every reading and every sheet chosen, also one
    /// that changes nothing else.
    private func show(_ update: BoardStatus.Update) {
        boardEditing.note?.read(status)
        selecting?.read(status.shownSheet, of: status.shown, isInDoubt: boardEditing.isInDoubt)
        // A question is about what was on screen as it was asked.
        if let asking, asking.sheet != shownSheet || asking.folder != status.shown?.folderID { asking.question.cancel() }
        switch update {
        case .unchanged: return
        case .problemChanged, .sheetKept: break
        case .board(let fit): showSheet(placing: fit ? .fitted : nil)
        case .back(let view): showSheet(placing: .at(view))
        }
        if BenchSession.shared == nil {
            updateMiniature()
            showTabs()
            if let shown = status.shown { comments?.read(shown, sheet: status.shownSheet) }
            let empty = status.emptySheet(ofBoardAt: boardPath)
            if let empty, !isTemporary {
                emptyBoard.say(empty.headline)
                commandText.stringValue = empty.command
            }
            showEmptyBoard()
            showTools()
            // The board at the path may be another one by now.
            copyCommand.isEnabled = status.problem == nil
        }
        showProblems()
    }

    private func showSheet(placing: CanvasView.Placing?) {
        // The status has a sheet to show only after storing the snapshot it is of.
        let sheet = status.shownSheet!, snapshot = status.shown!
        canvas.show(sheet, of: snapshot, placing: placing)
        selecting?.showHeldPictures()
    }

    /// The board's problem first, then the marks that cannot be drawn, then the images that failed,
    /// one per line.
    private func showProblems() {
        guard problems.update(board: status.problem, marks: marks.problems, images: textures.failures) else { return }
        let lines = problems.lines(shown: Self.problemLinesShown)
        if BenchSession.shared != nil {
            problemBar.isHidden = !problems.isShown
            problemText.stringValue = lines.joined(separator: "\n")
            return
        }
        if problems.isShown { card.show(problems.title, lines: lines) }
        cardNotice.show(problems.isShown)
    }

    private func copyProblems() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(problems.lines(shown: .max).joined(separator: "\n"), forType: .string)
    }

    private func closeProblems() {
        problems.close()
        cardNotice.show(false)
    }

    /// In full screen the toolbar would stay and lie over the title row, whose tabs would then get no click. It hides with
    /// the menu bar instead, and comes with it.
    func window(
        _ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions = []
    ) -> NSApplication.PresentationOptions {
        window.toolbar == nil ? proposed : proposed.union([.autoHideToolbar, .autoHideMenuBar])
    }

    func windowDidBecomeKey(_ notification: Notification) {
        coordinator.boardBecameKey(id)
        tabs?.showFocus(inKeyWindow: true)
    }

    func windowWillMiniaturize(_ notification: Notification) {
        showMiniature()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        // The project may have arrived during the animation.
        showMiniature()
        comments?.isMinimized = true
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        removeMiniature()
        comments?.isMinimized = false
    }

    private func showMiniature() {
        guard let project, miniature == nil else { return }
        miniature = ProjectTile.miniature(project, on: window.dockTile)
        updateMiniature()
    }

    private func updateMiniature() {
        guard let miniature, let sheet = shownSheet, let snapshot = status.shown else { return }
        miniature.show(sheet, of: snapshot)
    }

    private func removeMiniature() {
        miniature?.remove()
        miniature = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        coordinator.boardResignedKey(id)
        selecting?.cancelPress()
        comments?.cancelPress()
        tabs?.showFocus(inKeyWindow: false)
    }

    func windowDidMove(_ notification: Notification) {
        rememberMovedFrame()
    }

    func windowDidResize(_ notification: Notification) {
        rememberMovedFrame()
        if BenchSession.shared == nil { fitWidth() }
    }

    private func installProblemBar() {
        problemBar.wantsLayer = true
        problemBar.layer?.backgroundColor = CGColor(srgbRed: 0.42, green: 0.11, blue: 0.11, alpha: 0.92)
        problemBar.isHidden = true
        problemBar.translatesAutoresizingMaskIntoConstraints = false
        problemText.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        problemText.textColor = .white
        problemText.isSelectable = true
        problemText.translatesAutoresizingMaskIntoConstraints = false
        problemBar.addSubview(problemText)
        content.addSubview(problemBar)
        NSLayoutConstraint.activate([
            problemBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            problemBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            problemBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            problemText.leadingAnchor.constraint(equalTo: problemBar.leadingAnchor, constant: 10),
            problemText.trailingAnchor.constraint(equalTo: problemBar.trailingAnchor, constant: -10),
            problemText.topAnchor.constraint(equalTo: problemBar.topAnchor, constant: 6),
            problemText.bottomAnchor.constraint(equalTo: problemBar.bottomAnchor, constant: -6),
        ])
    }

    /// The canvas filling the window, with what lies over it as siblings: a layer-hosting view takes no
    /// subviews.
    private func installContent() {
        content.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        window.contentView = content
        content.wantsLayer = true
        canvas.frame = content.bounds
        canvas.autoresizingMask = [.width, .height]
        content.addSubview(canvas)

        if BenchSession.shared == nil {
            selecting = SelectionController(over: canvas, in: content, editor: self) { [weak self] in
                self?.tabs?.isOpen ?? false
            } shutRow: { [weak self] in
                self?.shutRow()
            } clearArea: { [weak self] in
                self?.clearArea ?? ViewRect(x: 0, y: 0, width: 0, height: 0)
            }
            content.board = canvas
            content.emptyBoard = emptyBoard
            emptyBoard.isHidden = true
            content.addSubview(emptyBoard)
            let controls = BoardControls(over: canvas, in: content) { [weak self] in
                self?.choose($0)
            } onShare: { [coordinator, id] in
                coordinator.share(id, fromControls: true)
            } onComments: { [weak self] in
                self?.toggleComments()
            }
            self.controls = controls
            if let selecting {
                comments = CommentsController(
                    over: canvas, in: content, overlay: selecting.overlay, controls: controls, window: self
                ) { [weak self] in
                    self?.clearArea ?? ViewRect(x: 0, y: 0, width: 0, height: 0)
                }
                let notes = NoteController(over: canvas, overlay: selecting.overlay) { [weak self] in
                    self?.clearArea ?? ViewRect(x: 0, y: 0, width: 0, height: 0)
                }
                comments?.presented = { [weak selecting] in selecting?.presented }
                notes.places = { [weak self] in self?.status.shownSheet?.markPlaces ?? [] }
                notes.onRetarget = { [weak self] in self?.retargetNote(to: $0) }
                notes.onApply = { [weak self] in self?.commitText() }
                notes.onCancel = { [weak self] in self?.discardNote() }
                self.notes = notes
                selecting.onDraw = { [weak self] in
                    self?.comments?.follow($0)
                    self?.notes?.follow($0)
                }
                selecting.onSelect = { [weak self, weak selecting] in
                    self?.comments?.hasPicture = selecting?.hasPicture ?? false
                    if self?.objectList?.isOpen == true { self?.objectList?.read(selecting?.objects) }
                    self?.showTools()
                }
                let objects = ObjectsController(over: canvas, in: content, controls: controls) { [weak self] in
                    self?.clearArea ?? ViewRect(x: 0, y: 0, width: 0, height: 0)
                }
                objects.onKey = { [weak selecting] in selecting?.take($0) ?? false }
                objects.onChoose = { [weak self, weak selecting] in
                    // It commits what is typed, as a press on the board does.
                    if self?.commitTyping() == true { selecting?.choose($0) }
                }
                objects.onEdit = { [weak self, weak selecting] in
                    if self?.commitTyping() == true { selecting?.edit($0) }
                }
                objectList = objects
                selecting.fillInspectors(of: content) { [weak self] in
                    self?.followMouse()
                    self?.showTools()
                    // The numbers can have gone in the middle of a reading.
                    DispatchQueue.main.async { self?.answerRequest() }
                }
                notes.fill(content)
            }
            installNotices()
        } else {
            installProblemBar()
        }
        if BenchSession.shared == nil {
            let sign: TitleRow.Sign = isTemporary
                ? .temporary(TemporaryPill(save: saveButton, id: id, coordinator: coordinator))
                : .name(BoardNameButton(ofBoardAt: boardPath) { [coordinator] in coordinator.openBoards.makeMenu() })
            titleRow = TitleRow(with: sign, over: canvas, in: content, of: window)
            window.minSize.width = Self.narrowest
            canvas.hasTitleRow = true
            followSettings()
        }
    }

    /// The least room between the notices and the window's sides, or the sidebar.
    private static let noticesGap = 16.0

    /// The message over the problem card, clear of the controls at the window's bottom edge whether those show or not.
    /// In a small window what scrolls in them gets lower. They are in the window's middle, or as near to it as the sidebar
    /// lets them be, and lie over that where the room beside it is less than they can do with.
    private func installNotices() {
        let notices = FloatingStackView(views: [capsuleNotice.glass, cardNotice.glass])
        notices.orientation = .vertical
        notices.spacing = 10
        notices.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(notices)
        // As with the controls, what these do not take goes to the canvas: the View commands act while text in them is
        // selected.
        notices.nextResponder = canvas
        // Below the title row.
        let top = notices.topAnchor.constraint(greaterThanOrEqualTo: content.safeAreaLayoutGuide.topAnchor, constant: 8)
        let side = notices.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: Self.noticesGap)
        let end = notices.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -Self.noticesGap)
        for edge in [top, side, end] { edge.priority = .dragThatCannotResizeWindow }
        noticesSide = side
        // Before the words in them wrap, which give way at 300.
        let middle = notices.centerXAnchor.constraint(equalTo: content.centerXAnchor)
        middle.priority = .init(290)
        let bottom = notices.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor)
        // After what scrolls in them gets lower, at 400: in a low window they lie over the open row.
        let rest = notices.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        rest.priority = .init(350)
        (noticesEnd, noticesRest) = (bottom, rest)
        clearNotices()
        NSLayoutConstraint.activate([top, side, end, middle, bottom, rest])
    }
}

extension BoardWindowController: BoardEditor {
    var editsBoard: Bool { coordinator.editsBoard(in: id) && !boardEditing.isTyping && selecting?.isTypingNumbers != true }

    func hasStep(_ step: HistoryStep) -> Bool { editsBoard && boardEditing.history.next(step) != nil }

    /// The name being typed in a tab is written first, and the row of sheets is shut.
    func edit(_ object: BoardObject) {
        shutRow()
        boardEditing.begin(object, in: status)
        showTyping()
    }

    func comment(on picture: PanelID) { comment(on: picture, aiming: false) }

    func placePin(on picture: PanelID) { comment(on: picture, aiming: true) }

    private func comment(on picture: PanelID, aiming: Bool) {
        shutRow()
        guard window.attachedSheet == nil, let board = status.board else { return }
        guard board.comments == Comments() else { return beginComment(on: picture, aiming: aiming) }
        ask("An older Tack cannot open this board once it has a comment.", for: .goOn) { [weak self] in
            self?.beginComment(on: picture, aiming: aiming)
        }
    }

    private func beginComment(on picture: PanelID, aiming: Bool) {
        if aiming { selecting?.choose(.select) }
        boardEditing.begin(commentOn: picture, in: status, aiming: aiming)
        showTyping()
        showAimed()
    }

    var isAiming: Bool { boardEditing.isAiming || boardEditing.isDrawing }

    func takeWhileAiming(_ key: BoardKey) -> Bool {
        switch key {
        case .escape where boardEditing.isDrawing: comments?.giveUpShape()
        case .return where boardEditing.isDrawing: comments?.typeShape()
        case .escape:
            boardEditing.giveUpAim()
            showTyping()
        case .return:
            boardEditing.typePixel()
            showTyping()
            comments?.takeKeyboard(at: .x)
        default: return false
        }
        return true
    }

    /// Has the picture the person is to point at or to draw on in view, at the same zoom and with what is selected left as it is.
    /// One that is all in view, or that the middle of the view is on, stays where it is.
    private func showAimed() {
        guard isAiming, let picture = boardEditing.comment?.picture,
              let frame = canvas.layout.placements.first(where: { $0.panel.id == picture })?.imageFrame else { return }
        let area = clearArea
        if let shown = selecting?.drawn?.viewRect(of: frame) {
            let (clear, image) = (NSRect(area), NSRect(shown))
            if clear.contains(image) || image.contains(NSPoint(x: clear.midX, y: clear.midY)) { return }
        }
        canvas.reveal(frame, in: area)
    }

    /// Asks `question` about the board as it shows now, and does `action` when it is answered yes.
    private func ask(_ question: String, for yes: BoardQuestion.Yes, then action: @escaping @MainActor () -> Void) {
        let asked = BoardQuestion(question, for: yes, on: window) { [weak self] isYes in
            self?.asking = nil
            if isYes { action() }
        }
        asking = (asked, shownSheet, status.shown?.folderID)
    }

    func step(_ step: HistoryStep) {
        stepping = (sheet: shownSheet, selected: selecting?.kept ?? .init())
        commit(boardEditing.step(step, in: status))
    }

    var pastes: Bool { boardEditing.comment == nil && coordinator.pastes(on: id) }

    func paste() {
        guard let clipping = coordinator.clipping(for: id), !refusesImages(of: clipping) else { return }
        coordinator.pasted(clipping, on: id)
    }

    /// The question is about what is selected now, whatever is selected or changed on the board before it is answered.
    func delete(_ selection: BoardSelection) {
        shutRow()
        guard window.attachedSheet == nil, let deletion = boardEditing.deletion(of: selection, in: status) else { return }
        guard let question = deletion.question else {
            commit(boardEditing.make(deletion))
            return
        }
        ask(question, for: .delete) { [weak self] in
            guard let self else { return }
            commit(boardEditing.make(deletion))
        }
    }

    var arrangesBoard: Bool { coordinator.arrangesBoard(in: id) && boardEditing.arranges && window.attachedSheet == nil }

    func sheets(for selection: BoardSelection) -> MoveChoices? {
        guard let board = status.board, board.sheets.count > 1 else { return nil }
        return selection.sheets(among: editing.tabs(of: status), of: board)
    }

    func make(_ move: BoardEditing.Move) -> Bool {
        keyboardAtMove = window.firstResponder
        return arrangesBoard && commit(boardEditing.make(move))
    }

    func make(_ repack: BoardEditing.Repack) {
        if arrangesBoard { commit(boardEditing.make(repack)) }
    }

    func spot(overSheetsAt point: NSPoint) -> BoardSelection.MoveSpot? {
        guard let tabs, let source = shownSheet, tabs.aim(at: point, from: source) else { return nil }
        guard let offer = tabs.offer, let sheet = status.board?.sheets.first(where: { $0.id == offer.sheet })
        else { return .elsewhere }
        return .sheet(sheet, name: offer.name)
    }

    func leaveSheets() {
        tabs?.stopAiming()
    }

    func take(_ event: LabelField.Event) {
        switch event {
        case .type(let text): boardEditing.type(text)
        case .commit: commitText()
        case .giveUp:
            boardEditing.cancel()
            showTyping()
        }
    }

    /// What is selected stays, also when the change is undone.
    func make(_ change: PictureChange, in folder: FileID) -> String? {
        let selected = selecting?.kept ?? .init()
        return write(
            boardEditing.make(change, in: folder, before: selected, after: selected),
            orElse: "Couldn’t move the picture. Finish what you are typing first.")
    }

    func make(_ change: MarkChange, in folder: FileID) -> String? {
        // A mark changed stays selected, also when that is undone. One drawn takes nothing from what was.
        let before = change.from.map { BoardSelection.Kept(mark: $0.id, on: change.sheet, in: folder) }
        let after = change.to.flatMap { mark in before.map { _ in BoardSelection.Kept(mark: mark.id, on: change.sheet, in: folder) } }
        return write(
            boardEditing.mark(change, in: folder, before: before ?? .init(), after: after ?? .init()),
            orElse: "Couldn’t \(change.from == nil ? "add" : "change") the mark. Finish what you are typing first.")
    }

    /// Has the edit of `made` written, or gives why it is not: `reason` while something else is typed.
    private func write(_ made: BoardEditing.Commit, orElse reason: String) -> String? {
        switch made {
        case .write:
            commit(made)
            return nil
        case .refused(let news):
            guard let reason = news.message else { preconditionFailure("\(news) refuses an edit for no reason") }
            return reason
        case .nothing, .waits: return reason
        }
    }

    /// Has the note typed go onto `picture`, or onto the background with nil, or says why not.
    private func retargetNote(to picture: PanelID?) {
        do throws(NoteDraft.Failure) {
            try boardEditing.note?.retarget(to: picture, in: status)
            showTyping()
            if let note = boardEditing.note, let sheet = status.shownSheet { announce("Note on \(sheet.place(of: note.panel))") }
        } catch {
            showTyping()
            notes?.refuse(error)
        }
    }

    var typedNote: MarkID? { boardEditing.note?.original?.id }

    var objects: (list: ObjectList, focus: SheetObject?)? { objectList?.focused }

    func focus(on object: SheetObject) { objectList?.focus(on: object) }

    func leaveObjects() {
        guard let reach = objectList?.reach,
              canvas.viewport.size.width - canvas.coveredLeft - 2 * Self.clearMargin - reach < Self.leastClearWidth else { return }
        objectList?.close()
    }

    func type(_ spot: NoteSpot, in style: NoteStyle, isExact: Bool) {
        type(isExact: isExact) { $0.beginNote(NoteForm(spot, style: style), in: $1) }
    }

    func edit(note: MarkID) {
        type(isExact: false) { $0.editNote(note, in: $1) }
    }

    /// Has the note typed that `begin` begins, or says why there is none. The name being typed in a tab is written first, and the row of
    /// sheets is shut.
    private func type(isExact: Bool, _ begin: (inout BoardEditing, BoardStatus) -> NoteDraft?) {
        shutRow()
        guard window.attachedSheet == nil else { return }
        guard begin(&boardEditing, status) != nil else {
            let reason = status.problem == nil
                ? "The picture or mark changed. Review it again." : "Couldn’t write on the board. It can’t be read now."
            coordinator.say(boardEditing.refusesImages ?? .notDrawn(reason), on: id)
            return
        }
        beginsNoteExact = isExact
        showTyping()
    }

    var isTypingNote: Bool { boardEditing.note != nil }

    func discardNote() {
        boardEditing.discardNote()
        showTyping()
    }

    func say(_ advice: String?) {
        coordinator.say(advice.map(WindowNews.notDrawn) ?? .edited, on: id)
    }
}

extension BoardWindowController: CommentsWindow {
    func reveal(_ picture: PanelID, on sheet: SheetID) {
        guard leavesCrop() else { return }
        if sheet != shownSheet { take(.choose(sheet)) }
        guard sheet == shownSheet, !boardEditing.isTyping else { return }
        selecting?.reveal(.init(.picture(picture)))
    }

    func openComment(_ number: Int64) {
        if !isAiming, entersComments() { comments?.open(at: number) }
    }

    func commentOnPicture() {
        _ = selecting?.take(.commentOnPicture, onBoard: true)
    }

    func editComment(_ number: Int64) {
        guard editsBoard, window.attachedSheet == nil, let seen = status.board?.openComment(number) else { return }
        reveal(seen.item.panel, on: seen.target.sheet)
        boardEditing.begin(commentNumbered: number, in: status)
        showTyping()
    }

    func placePin(ofComment number: Int64) {
        guard editsBoard, window.attachedSheet == nil, let seen = status.board?.openComment(number) else { return }
        if seen.target.sheet != shownSheet { take(.choose(seen.target.sheet)) }
        guard seen.target.sheet == shownSheet, !boardEditing.isTyping else { return }
        shutRow()
        selecting?.choose(.select)
        boardEditing.begin(commentNumbered: number, in: status, aiming: true)
        showTyping()
        showAimed()
    }

    func sendComments() {
        guard window.attachedSheet == nil, leavesCrop() else { return }
        if boardEditing.isTyping {
            commitText()
        } else if isTemporary {
            coordinator.save(id)
        } else if let news = boardEditing.refusesImages {
            coordinator.say(news, on: id)
        } else if let shown = status.shown, !shown.board.openComments.isEmpty {
            coordinator.send(shown.board.openComments, in: shown.folderID, on: id)
        }
    }

    func copyBatch(_ number: Int64) -> Bool {
        if let message = status.shown?.message(ofBatch: number), copy(message) { return true }
        coordinator.say(.batchNotCopied(number), on: id)
        return false
    }

    func copy(_ text: String) -> Bool { coordinator.copy(text) }

    func removeComment(_ number: Int64) {
        guard editsBoard, window.attachedSheet == nil else { return }
        commit(boardEditing.remove(commentNumbered: number, in: status))
    }

    func take(_ event: CommentsController.TypingEvent) {
        switch event {
        case .type(let text): boardEditing.type(text)
        case .place(let pin):
            boardEditing.place(pin)
            showTyping()
        case .aim:
            // Pointing already, the board gets the keyboard back.
            if isAiming { window.makeFirstResponder(canvas) }
            comments?.endComposition()
            selecting?.choose(.select)
            boardEditing.aim()
            showTyping()
            showAimed()
        case .pick(let pixel):
            clickPlacedPin = true
            boardEditing.pick(pixel)
            showTyping()
            comments?.takeKeyboard(at: .words)
        case .miss(let advice):
            saysMiss = true
            coordinator.say(.pinMissed(advice), on: id)
        case .draw(let drawing):
            if let drawing {
                comments?.endComposition()
                // Once the comment is done the board is as before any tool was chosen.
                selecting?.choose(.select)
                selecting?.choose(MarkTarget.picture)
                boardEditing.draw(drawing)
            } else {
                boardEditing.endDrawing()
            }
            showTyping()
            showAimed()
        case .drawn(let drawings):
            guard boardEditing.setDrawings(drawings) else { preconditionFailure("a comment takes none of its \(drawings.count) shapes") }
            showTyping()
        case .notDrawn(let reason): say(reason)
        case .apply: commitText()
        case .giveUp:
            boardEditing.cancel()
            showTyping()
        }
    }
}

/// What the window of a temporary board gives to the one that takes its place once the board is saved.
struct HandedOver {
    let status: BoardStatus
    let history: EditHistory
    let showsComments: Bool
    let showsObjects: Bool
    let hidesPins: Bool
    /// What the person drew with last, and the strokes left to review.
    let drawing: StrokeDrawing?
}

/// Where a board's window opens.
enum BoardWindowPlace {
    /// Where the board's window last was. A board with no frame saved, as every temporary one, fills this screen's
    /// visible area.
    case last(orFilling: NSScreen)
    /// At this frame, whatever the board has saved.
    case exactly(NSRect)

    /// Where the window opens when the board has no frame saved.
    fileprivate var frame: NSRect {
        switch self {
        case .last(let screen): screen.visibleFrame
        case .exactly(let frame): frame
        }
    }
}

/// The screen `window` is on, or else the main one.
@MainActor
func openingScreen(of window: NSWindow? = nil) -> NSScreen {
    guard let screen = window?.screen ?? NSScreen.main else {
        preconditionFailure("the app opens windows only while a screen is attached")
    }
    return screen
}

/// 1200 x 800 points, centred on `screen` and no larger than its visible area.
func defaultContentRect(on screen: NSScreen) -> NSRect {
    let visible = screen.visibleFrame
    let width = min(1200, visible.width)
    let height = min(800, visible.height)
    return NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
}
