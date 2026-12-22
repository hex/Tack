import AppKit
import TackCore
import TackViewer

/// One board's window: the canvas, and a problem card over its bottom edge while board.json cannot
/// be shown as it is, a mark cannot be drawn or an image will not load. The canvas fills the whole window: the title bar
/// draws nothing, and the window buttons sit over the canvas's top-left corner. The title is still
/// set, for the Window menu, Mission Control and accessibility. The board follows its folder live;
/// nothing here activates the app or makes the window key. The frame is saved in the app's defaults
/// under "NSWindow Frame <board path>". A temporary board's window saves none: it says the board is
/// temporary in its title, in the dot of an edited document and in a strip over the canvas. The window takes
/// drops, and what came of what was asked from it is said over the problem card. Each reading of the window's
/// watcher now goes to the coordinator once the window applied it, with the window's BoardStatus after; a
/// reading of a watcher replaced since is dropped.
@MainActor
final class BoardWindowController: NSObject, NSWindowDelegate {
    /// Problem lines shown before the rest are counted instead.
    private static let problemLinesShown = 3
    static let temporaryTitle = "Untitled · Temporary"

    let window: NSWindow
    /// Says what came of what was asked from the window, in glass above the problem card.
    var messages: MessageView { capsule }
    private let id: WindowID
    private let coordinator: AppCoordinator
    private let isTemporary: Bool
    private let content = BoardDropView()
    /// Save… in a temporary board's strip.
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
    /// Copies the command a saved board with no images shows.
    private lazy var copyCommand = ActionButton(symbol: "doc.on.doc", named: "Copy") { [boardPath] in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(addCommand(forBoardAt: boardPath), forType: .string)
    }
    /// Shown while the board has no images.
    private lazy var emptyBoard = isTemporary
        ? EmptyBoardView(side: 184, gap: 28, headline: "Drop images to add them.", line: nil, actions: [])
        : EmptyBoardView(
            side: 184, gap: 28, headline: "This board has no images yet", line: "Add some from Terminal, and they show up here.",
            actions: [commandLine(addCommand(forBoardAt: boardPath), copy: copyCommand)])
    /// The problems in bench mode, which shows no glass.
    private let problemBar = NSView()
    private let problemText = NSTextField(wrappingLabelWithString: "")
    /// The controls over the canvas; nil in bench mode.
    private(set) var controls: BoardControls?
    private let boardPath: String
    private var status = BoardStatus()
    private var watcher: BoardWatcher?
    /// The watcher now: a reading of any other is dropped.
    private var watch: WatchGeneration

    /// Opens where `frame` says, or else where the board's window last was.
    init(
        id: WindowID, boardPath: String, isTemporary: Bool, watch: WatchGeneration, frame: BoardWindowFrame?,
        coordinator: AppCoordinator
    ) {
        self.id = id
        self.boardPath = boardPath
        self.isTemporary = isTemporary
        self.watch = watch
        self.coordinator = coordinator
        window = NSWindow(
            contentRect: defaultContentRect(),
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
                if !window.setFrameUsingName(boardPath), case .unlessSaved(let frame) = frame {
                    window.setFrame(frame, display: false)
                }
                // Reads the saved frame, if there is one, so the window first appears where it was.
                let named = window.setFrameAutosaveName(boardPath)
                precondition(named, "one window per board, so no other window uses the name \(boardPath)")
            }
            if case .always(let frame) = frame { window.setFrame(frame, display: false) }
            content.takeDrops { coordinator.hint(for: $0, over: id) } onDrop: { coordinator.dropped($0, on: id) }
        }
        startWatcher()
    }

    /// Reads the board again under the watcher `watch` and follows the folder at its path now: each
    /// time the board is asked for again. A folder made again at the path since is a new board.
    func watchBoard(_ watch: WatchGeneration) {
        self.watch = watch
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

    /// Has Save… in a temporary board's strip on or off, as File > Save… is for the window.
    func allowSave(_ allowed: Bool) {
        if isTemporary { saveButton.isEnabled = allowed }
    }

    /// Whether the window closes as asked: a temporary board is asked about first.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        coordinator.shouldClose(id)
    }

    func windowWillClose(_ notification: Notification) {
        // Frees the name for this board's next window, which may open before this one is freed.
        // The explicit save keeps the stored frame whatever clearing the name does to it.
        let name = window.frameAutosaveName
        if !name.isEmpty {
            window.setFrameAutosaveName("")
            window.saveFrame(usingName: name)
        }
        content.stopTakingDrops()
        stopWatcher()
        canvas.stop()
        textures.close()
        marks.close()
        coordinator.closed(id)
    }

    private func apply(_ reading: Result<BoardSnapshot, TackError>, of watch: WatchGeneration) {
        guard watch == self.watch, watcher != nil else { return }
        let update = status.apply(reading)
        // Routing hears of the reading once the window shows what it changed.
        defer { coordinator.read(reading, by: watch, in: id, status: status) }
        switch update {
        case .unchanged:
            return
        case .problemChanged:
            break
        case .board(let fit):
            // `apply` returns .board only after storing the snapshot it shows.
            canvas.show(status.shown!, fit: fit)
        }
        if BenchSession.shared == nil {
            emptyBoard.isHidden = status.board?.rounds.isEmpty != true
            // The board at the path may be another one by now.
            copyCommand.isEnabled = status.problem == nil
        }
        showProblems()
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

    func windowDidResize(_ notification: Notification) {
        if BenchSession.shared == nil { capsule.isNarrow = content.bounds.width < 560 }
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

    /// The canvas filling the window, with what floats over it as siblings: a layer-hosting view takes no
    /// subviews. Over a temporary board, the strip that says so is another.
    private func installContent() {
        content.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        window.contentView = content
        content.wantsLayer = true
        canvas.frame = content.bounds
        canvas.autoresizingMask = [.width, .height]
        content.addSubview(canvas)

        if BenchSession.shared == nil {
            emptyBoard.frame = content.bounds
            emptyBoard.isHidden = true
            content.addSubview(emptyBoard)
            installNotices()
        } else {
            installProblemBar()
        }
        if isTemporary { installTemporaryStrip() }
        if BenchSession.shared == nil {
            controls = BoardControls(over: canvas, in: content) { [coordinator, id] in coordinator.share(id, fromControls: true) }
        }
    }

    /// The message over the problem card, clear of the controls at the window's bottom edge whether those show or not.
    /// In a small window what scrolls in them gets lower.
    private func installNotices() {
        let notices = FloatingStackView(views: [capsuleNotice.glass, cardNotice.glass])
        notices.orientation = .vertical
        notices.spacing = 10
        notices.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(notices)
        // As with the controls, what these do not take goes to the canvas: the View commands act while text in them is
        // selected.
        notices.nextResponder = canvas
        // Below the strip that says a board is temporary.
        let top = notices.topAnchor.constraint(
            greaterThanOrEqualTo: content.safeAreaLayoutGuide.topAnchor, constant: isTemporary ? 48 : 8)
        let side = notices.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 16)
        for edge in [top, side] { edge.priority = .dragThatCannotResizeWindow }
        NSLayoutConstraint.activate([
            top, side,
            notices.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            notices.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -78),
        ])
    }

    /// The glass strip in the window's top right corner, below the title bar, that says the board is temporary.
    private func installTemporaryStrip() {
        // The menu's button brings a margin of its own, which the right inset leaves out.
        let pill = glassSurface(
            holding: TemporaryPill(save: saveButton, id: id, coordinator: coordinator),
            insets: NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 7), cornerRadius: 20)
        content.addSubview(pill)
        // For the View commands, as with the messages.
        pill.nextResponder = canvas
        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            pill.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            pill.heightAnchor.constraint(equalToConstant: 40),
        ])
    }
}

/// Where a board's window opens, when that is not where the board's window last was.
enum BoardWindowFrame {
    /// At this frame, when the board has none saved.
    case unlessSaved(NSRect)
    /// At this frame, whatever the board has saved.
    case always(NSRect)
}

/// 1200 x 800 points, centred on the main screen and no larger than its visible area.
func defaultContentRect() -> NSRect {
    guard let screen = NSScreen.main else { preconditionFailure("the app opens windows only while a screen is attached") }
    let visible = screen.visibleFrame
    let width = min(1200, visible.width)
    let height = min(800, visible.height)
    return NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
}
