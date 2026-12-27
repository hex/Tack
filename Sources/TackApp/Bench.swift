import AppKit
import TackBench
import TackCore
import TackViewer
import QuartzCore

/// The scenario bench mode plays, named by TACK_BENCH.
enum BenchScenario: String, CaseIterable {
    /// The board at fit: Actual Size and Zoom to Fit in turn every 0.5 s, for 8 s.
    case fitGlides = "a"
    /// From the board's top-left corner at 25% to its bottom-right corner in 4 s, at a constant
    /// speed, with no image or label made before the pan starts; then still until 1 s after every
    /// panel in view is sharp.
    case coldPan = "b"
    /// Actual Size with the top-right corner of the last panel's image at the view's centre; once
    /// sharp, 20 wheel notches in (to 32x) 100 ms apart, still, a pan of 400 device pixels a second
    /// for 2 s, still, and 20 notches out.
    case farRow = "c"
    /// The board at fit: Actual Size and Zoom to Fit in turn every 100 ms, each glide taking over
    /// the one under way, for 8 s; the harness runs `tack add` 2 s in.
    case addDuringGlides = "d"
    /// Three boards open; window 1 comes to the front and plays b's pan.
    case threeBoards = "e"
    /// The board at fit; the window's frame moves from the screen's visible area to 1200 x 800
    /// points and back, twice, 2 s a way, each frame fitting the board to the window's size.
    case resize = "f"
    /// a's path, with the display-link update due 3.25 s in skipped on purpose.
    case selfTest = "selftest"
}

/// What a window does with a display-link update.
enum BenchStep {
    case draw
    /// Presents nothing: the self-test's dropped frame.
    case skip
}

/// Bench mode, on when TACK_BENCH and TACK_BENCH_LOG are in the app's environment, which
/// `tack open` passes on. Windows number themselves from 1 in the order they open and log every
/// frame they draw. On SIGUSR1, window 1 comes to the front and plays the scenario's path on the wall
/// clock, its display link running every frame. After the path ends the log is written to
/// TACK_BENCH_LOG once its frames' handlers ran, or at the first check, made every 0.1 s, after a
/// two-second deadline: from the path's logged end in b and c with marks, which first draw window 1's
/// final hold for 250 ms, and from the update that ended the path otherwise. The app quits 10 s after
/// the end. Beside the log, `<log>.shown-N`
/// appears when window N first draws, `<log>.ready-N` when it first draws every panel and every
/// label, `<log>.overlay-ready-1` in b and c with marks when window 1's marks are ready for its
/// path's first camera, and `<log>.failed` when the path did not start, or in b and c when a path
/// that started cannot count; each holds the app's process id, `overlay-ready-1` the marks' revision
/// and `failed` why.
@MainActor
final class BenchSession {
    static let shared: BenchSession? = BenchSession(environment: ProcessInfo.processInfo.environment)

    /// How long the self-test waits before it skips an update, in seconds from the path's start.
    private static let selfTestSkip = 3.25
    private static let windowMeasured = 1
    /// How long after SIGUSR1 the path may take to start, in seconds.
    private static let startLimit = 5.0
    /// How long after the path ends the log waits for its frames' presented and completed handlers.
    private static let handlerLimit = 2.0

    let scenario: BenchScenario
    private let selector: BenchSelector
    /// b and c: the policy window 1's marks play, set by the board it shows before its path starts.
    private var markPolicy: MarkPolicy?
    /// b and c with marks: what window 1 showed once every tile of marks its path's first camera needs
    /// was ready, which the path starts on.
    private var markStart: MarkStartCertificate?
    /// The path started on certified marks, and its first frame's marks are still to be checked.
    private var firstDrawPending = false
    /// Whether the path's first frame of window 1 has yet to hand over what it encoded of its marks.
    private var firstEncodePending = false
    /// Why the run cannot count, once `<log>.failed` says so.
    private var failure: String?
    private let logPath: String
    private var log: BenchLog
    /// The canvases of the windows open now, by window number.
    private var canvases: [Int: CanvasView] = [:]
    private var windowsOpened = 0
    private var shownWindows: Set<Int> = []
    private var readyWindows: Set<Int> = []
    private var signalSource: (any DispatchSourceSignal)?
    private var runLoopObserver: CFRunLoopObserver?
    /// Whether the main run loop is awake, and since when the main thread has been busy outside a
    /// display-link callback; nil while it sleeps or runs a callback.
    private var runLoopAwake = false
    private var busySince: Double?

    private var armed = false
    private var pathStart: Double?
    /// Why the path waited at the measured window's latest update before it started.
    private var pathWait: String?
    /// Seconds into the path at the last update the path stepped.
    private var lastStep: Double?
    private var ended = false
    /// b and c with marks, from the path's end until the log is written.
    private var tail: MarkTail?
    /// Whether the log has been written: frames drawn after that are not the run's.
    private var logWritten = false
    /// What frames' handlers brought, joined to the frames logged.
    private var handlers = FrameJoin()
    /// What frames' handlers bring, from the threads they run on, until the main thread joins it.
    let inbox = HandlerInbox(clock: { CACurrentMediaTime() })
    private var skipPending: Bool
    /// b and e: the pan's two ends. f: the window's two frames.
    private var pan: (from: DevicePoint, to: DevicePoint)?
    private var windowFrames: (large: NSRect, small: NSRect)?
    private var pendingWindowFrame: NSRect?
    /// Seconds into the path when every panel in view was sharp: for b and e after the pan, for c
    /// after the jump to the row's end.
    private var sharpAt: Double?

    private init?(environment: [String: String]) {
        guard let name = environment["TACK_BENCH"] else { return nil }
        guard let selector = BenchSelector(name), let scenario = BenchScenario(rawValue: selector.scenario) else {
            let names = BenchScenario.allCases.flatMap { [$0.rawValue, $0.rawValue + "+coarse"] }.filter { BenchSelector($0) != nil }
            preconditionFailure("TACK_BENCH is \"\(name)\"; it takes \(names.joined(separator: ", "))")
        }
        guard let logPath = environment["TACK_BENCH_LOG"], logPath.hasPrefix("/") else {
            let given = environment["TACK_BENCH_LOG"] ?? "nothing"
            preconditionFailure("bench mode writes its log to TACK_BENCH_LOG, an absolute path; got \(given)")
        }
        self.scenario = scenario
        self.selector = selector
        self.logPath = logPath
        skipPending = scenario == .selfTest
        let clock = ClockReading(wall: Date().timeIntervalSince1970, media: CACurrentMediaTime())
        log = BenchLog(
            scenario: selector.scenario, clock: clock, measuredWindow: Self.windowMeasured, path: nil, allocatedAtPathStart: nil,
            skipped: [], frames: [])
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.arm() }
        }
        source.resume()
        signalSource = source
        watchWindowsAndApp()
        watchMainThread()
    }

    /// The built-in display, where every bench window opens: the display the pass mark is measured on.
    static var screen: NSScreen {
        let builtIn = NSScreen.screens.first { screen in
            screen.cgDirectDisplayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false
        }
        guard let builtIn else {
            preconditionFailure(
                "bench mode measures on the built-in display, and none is attached; screens: "
                    + NSScreen.screens.map(\.localizedName).joined(separator: ", "))
        }
        return builtIn
    }

    /// Logs when the main thread is busy: from the main run loop waking to its next sleep, in every
    /// common mode, the mode the display links run in. A refresh the links never offered while it was
    /// busy is the app's miss.
    private func watchMainThread() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, 0) { [weak self] _, activity in
            let now = CACurrentMediaTime()
            MainActor.assumeIsolated {
                guard let self else { return }
                if activity == .afterWaiting {
                    self.runLoopAwake = true
                    self.busySince = now
                } else {
                    self.closeBusySpan(at: now)
                    self.runLoopAwake = false
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        runLoopObserver = observer
    }

    /// A display-link callback starts: the main thread's busy span so far ends here.
    func displayLinkCallbackBegan(at time: Double) {
        closeBusySpan(at: time)
    }

    /// A display-link callback ends: the main thread is busy from here until the run loop sleeps.
    func displayLinkCallbackEnded(at time: Double) {
        if runLoopAwake {
            busySince = time
        }
    }

    private func closeBusySpan(at time: Double) {
        guard let start = busySince else { return }
        busySince = nil
        if time > start {
            log.mainThreadBusy.append(BusySpan(start: start, end: time))
        }
    }

    /// Logs each change macOS reports to a bench window's occlusion or screen, and to the app's
    /// activation: the causes of frames that never reach the screen that the app does not choose.
    private func watchWindowsAndApp() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) {
            [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                let kind: BenchEvent.Kind = window.occlusionState.contains(.visible) ? .windowVisible : .windowCovered
                self?.recordEvent(kind, of: window)
            }
        }
        center.addObserver(forName: NSWindow.didChangeScreenNotification, object: nil, queue: .main) {
            [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.recordEvent(.windowScreen, of: window) }
        }
        center.addObserver(forName: NSWindow.didResizeNotification, object: nil, queue: .main) {
            [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.recordEvent(.windowResized, of: window) }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.recordEvent(.screensChanged, of: nil) }
        }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.recordEvent(.appActive, of: nil) }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.recordEvent(.appInactive, of: nil) }
        }
    }

    /// Logs `kind` for `window`, or for the app when `window` is nil. A window that is not a board's
    /// is not a bench window, and its changes are not logged.
    private func recordEvent(_ kind: BenchEvent.Kind, of window: NSWindow?, at time: Double = CACurrentMediaTime()) {
        let number: Int?
        if let window {
            guard let found = canvases.first(where: { $0.value.window === window })?.key else { return }
            number = found
        } else {
            number = nil
        }
        let detail = switch kind {
        case .windowScreen: window.map { describeScreen($0.screen) } ?? ""
        case .windowResized: window.map { "\(Int($0.frame.width)) x \(Int($0.frame.height)) pt" } ?? ""
        case .screensChanged: NSScreen.screens.map(describeScreen).joined(separator: "; ")
        case .windowVisible, .windowCovered, .windowClosed, .appActive, .appInactive: ""
        }
        log.events.append(BenchEvent(time: time, window: number, kind: kind, detail: detail))
        signposter.emitEvent("window or app", "\(kind.rawValue, privacy: .public) \(number ?? 0) \(detail, privacy: .public)")
    }

    /// The board windows open now: each canvas's size in device pixels and the panels its board lays out.
    private func openWindows() -> [OpenWindow] {
        canvases.map { number, canvas in
            let pixels = canvas.convertToBacking(canvas.bounds).size
            return OpenWindow(
                number: number, width: Int(pixels.width.rounded()), height: Int(pixels.height.rounded()),
                panels: canvas.layout.placements.count)
        }
    }

    /// The memory budget for `windows` with `panels` across them, with the sizes Metal gives on this Mac.
    private func budget(_ windows: [OpenWindow], panels: Int) -> MemoryBudget {
        guard !windows.isEmpty else { preconditionFailure("the path starts with no window open") }
        let device = GPU.shared.device
        func bytes(_ format: MTLPixelFormat, _ width: Int, _ height: Int, mipmapped: Bool, usage: MTLTextureUsage) -> Int {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
            descriptor.storageMode = .private
            descriptor.usage = usage
            return device.heapTextureSizeAndAlign(descriptor: descriptor).size
        }
        let image = DetailCap.image
        // The thumbnail is 256 pixels on its longest side.
        let thumbnail = (width: Int((Double(image.width) * 256 / Double(image.height)).rounded()), height: 256)
        return MemoryBudget(
            windows: windows.sorted { $0.number < $1.number }.map { window in
                MemoryBudget.Window(
                    width: window.width, height: window.height,
                    drawable: bytes(GPU.drawablePixelFormat, window.width, window.height, mipmapped: false, usage: .renderTarget))
            },
            panels: panels,
            levelTexture: bytes(GPU.texturePixelFormat, image.width, image.height, mipmapped: true, usage: .shaderRead),
            levelStaging: image.width * image.height * 4,
            thumbnail: bytes(GPU.texturePixelFormat, thumbnail.width, thumbnail.height, mipmapped: true, usage: .shaderRead),
            decodeThreads: TextureStore.decodeThreads)
    }

    /// b holds every image and label back until its path starts.
    var holdsLoads: Bool { scenario == .coldPan && pathStart == nil }

    /// Called when `window` takes a sheet of a board to show. In b and c, window 1's board before its path starts
    /// sets the policy its marks play: a full run on a board without marks is the control, and a coarse
    /// run on one ends as a path that cannot start does, as does a board without marks taken after
    /// `<log>.overlay-ready-1` was written.
    func accepted(_ sheet: BoardSheet, of snapshot: BoardSnapshot, window: Int) {
        guard window == Self.windowMeasured, let choice = selector.policy(marked: !sheet.marks.isEmpty) else { return }
        guard pathStart == nil else {
            invalidate("window 1 took revision \(snapshot.board.revision) of its board during the path")
            return
        }
        switch choice {
        case .success(let policy):
            if let refusal = certifiedStartRefusal(markStart: markStart, policy: policy, revision: snapshot.board.revision) {
                fail(refusal)
                return
            }
            markPolicy = policy
            log.markPolicy = policy
        case .failure(let missing):
            fail(missing.description)
        }
    }

    /// The level `window` plans a frame's marks at; `active` is whether its camera moves in the frame.
    func markLevel(window: Int, active: Bool) -> MarkLevel {
        guard window == Self.windowMeasured, let markPolicy else { return .full }
        return markPolicy.level(active: active)
    }

    /// Whether window 1 plays a run of b or c on a board with marks.
    private var measuresMarks: Bool {
        markPolicy == .full || markPolicy == .coarse
    }

    /// The camera window 1's path jumps to first, while the path has not started, in b and c on a board
    /// with marks: window 1 makes the tiles of marks it needs ahead of the path. nil otherwise.
    func startCamera(window: Int, layout: BoardLayout, viewport: Viewport) -> Camera? {
        guard window == Self.windowMeasured, pathStart == nil, measuresMarks else { return nil }
        return firstCamera(layout: layout, viewport: viewport)
    }

    /// The camera b and c jump to at their path's first update; nil for the other scenarios.
    private func firstCamera(layout: BoardLayout, viewport: Viewport) -> Camera? {
        switch scenario {
        case .coldPan: BenchJump.coldPan(bounds: layout.bounds)
        case .farRow: layout.placements.last.map { BenchJump.farRow(lastImage: $0.imageFrame, viewport: viewport) }
        case .fitGlides, .addDuringGlides, .threeBoards, .resize, .selfTest: nil
        }
    }

    /// Takes how far the tiles of marks window 1's path's first camera needs have come, at a frame that
    /// planned them for `camera` in `viewport` before the path starts. The first time they are all
    /// ready `<log>.overlay-ready-1` names their revision; tiles that cannot be made end the run.
    func observeStart(window: Int, _ start: MarkStart, viewport: Viewport, camera: Camera) {
        guard window == Self.windowMeasured, pathStart == nil else { return }
        switch start {
        case .waiting:
            break
        case .ready(let generation, let revision):
            guard markStart == nil else { return }
            markStart = MarkStartCertificate(generation: generation, revision: revision, viewport: viewport, camera: camera)
            writeMarker(.overlayReady(pid: getpid(), revision: revision))
        case .failed(let error):
            fail("the tiles of marks for the path's first camera cannot be made: \(error)")
        }
    }

    /// Why window 1 cannot start its path, given the marks it shows now: nil for a run without marks,
    /// and when it shows the marks, view and camera that `<log>.overlay-ready-1` was written for, with
    /// every tile that camera needs still ready.
    private func markStartMismatch(_ canvas: CanvasView) -> String? {
        guard measuresMarks else { return nil }
        guard let markStart else { return "the tiles of marks for the path's first camera were never all ready" }
        let viewport = canvas.viewport
        guard case .ready(let generation, let revision) = canvas.markStart,
              let camera = firstCamera(layout: canvas.layout, viewport: viewport)
        else { return markStart.mismatch(nil) }
        return markStart.mismatch(
            MarkStartCertificate(generation: generation, revision: revision, viewport: viewport, camera: camera))
    }

    /// Takes the frame `window` just planned: on the path's first frame, `drawsOwnTiles` must hold for the
    /// generation certified, every cell drawn from its own tile, or the run cannot count.
    func drewMarks(window: Int, drawsOwnTiles: (Int) -> Bool) {
        guard window == Self.windowMeasured, firstDrawPending, let markStart else { return }
        firstDrawPending = false
        if !drawsOwnTiles(markStart.generation) {
            invalidate("the path's first frame did not draw, cell by cell, the tiles of marks made ready for it")
        }
    }

    /// What window 1's frame drew of its marks, in b and c with marks from the path's first frame on: the
    /// revision displayed, and where on the board in view each tile in `encoded`, those the frame drew
    /// through a scissor with an area, stands. nil otherwise. Until the log is written, a frame whose
    /// tiles, scissors, textures or camera are not what the certified marks call for means the run
    /// cannot count: `MarkStartCertificate.verify` says which. The frame's completion stays pending
    /// until its command buffer completes.
    func overlay(
        window: Int, camera: Camera, level: MarkLevel, displayed: MarkGeneration?, encoded: [EncodedMarkDraw<ObjectIdentifier>],
        ready: (MarkTileKey) -> ObjectIdentifier?
    ) -> OverlayFrame? {
        guard window == Self.windowMeasured, let board = log.markedBoard, let markStart else { return nil }
        let frame = EncodedMarks(
            camera: camera, level: level, displayed: displayed.map { ($0.number, $0.revision) }, draws: encoded,
            isFirst: firstEncodePending)
        firstEncodePending = false
        let verified = markStart.verify(frame, board: board.bounds, ready: ready)
        if let fault = verified.fault, !logWritten {
            invalidate(fault)
        }
        return verified.overlay
    }

    /// Numbers a new window's canvas: windows count from 1 in the order they open, and a closed
    /// window's number is not used again.
    func register(_ canvas: CanvasView) -> Int {
        windowsOpened += 1
        canvases[windowsOpened] = canvas
        return windowsOpened
    }

    /// Forgets a closed window's canvas, which draws no more frames, and logs the close.
    func unregister(_ number: Int) {
        canvases[number] = nil
        log.events.append(BenchEvent(time: CACurrentMediaTime(), window: number, kind: .windowClosed, detail: ""))
        signposter.emitEvent("window or app", "\(BenchEvent.Kind.windowClosed.rawValue, privacy: .public) \(number) ")
    }

    /// Brings the measured window to the front and starts its path at its next display-link update.
    /// A path not started 5 s later, as when the window gets no updates, ends the run: the log is
    /// written without a path, `<log>.failed` says why, and the app quits.
    private func arm() {
        guard !armed else { return }
        armed = true
        signposter.emitEvent("bench armed", "\(CACurrentMediaTime())")
        guard let canvas = canvases[Self.windowMeasured] else {
            fail("window 1 was closed before SIGUSR1")
            return
        }
        canvas.window?.orderFrontRegardless()
        canvas.requestFrame()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startLimit) { [self] in
            guard pathStart == nil else { return }
            let visible = canvas.window?.occlusionState.contains(.visible) == true
            let waiting = pathWait ?? "window 1 had no update"
            fail("the path did not start within \(Self.startLimit) s of SIGUSR1: \(waiting); window 1 is \(visible ? "visible" : "covered")")
        }
    }

    /// Ends a run whose path cannot start: writes the log without a path and `<log>.failed` with
    /// `reason`, and quits.
    private func fail(_ reason: String) {
        guard failure == nil else { return }
        failure = reason
        writeLog()
        writeMarker("failed", reason)
        NSApplication.shared.terminate(nil)
    }

    /// Marks a run whose path started as one that cannot count: `<log>.failed` with `reason`, once.
    /// The path plays on and the log is written as for any run. Before the path starts it ends the run.
    private func invalidate(_ reason: String) {
        guard pathStart != nil else {
            fail(reason)
            return
        }
        guard failure == nil else { return }
        failure = reason
        writeMarker("failed", reason)
    }

    /// Called at each display-link update of each window, before it draws: steps the path when the
    /// update is the measured window's and the path is under way.
    func willDraw(_ canvas: CanvasView, window: Int, update: Int, presentation: Double) -> BenchStep {
        guard window == Self.windowMeasured, armed else { return .draw }
        guard !ended else {
            // Until the log is written its frames are the run's: they keep the view the marks were named ready in.
            if !logWritten {
                refuseChangedView(canvas)
            }
            // The tail draws window 1's final camera until the last frame its log needs reached the screen.
            if tail?.wantsFrames == true {
                canvas.requestFrame()
            }
            return .draw
        }
        if pathStart == nil {
            let visible = canvas.window?.occlusionState.contains(.visible) == true
            let open = openWindows()
            switch log.pathStart(open: open, measuredVisible: visible) {
            case .wait(let reason):
                // The window brought forward still reads covered, or a window has not drawn or not read
                // its board: the path waits for a later update.
                pathWait = reason
                canvas.requestFrame()
                return .draw
            case .start(let panels):
                if let mismatch = markStartMismatch(canvas) {
                    fail(mismatch)
                    return .draw
                }
                firstDrawPending = markStart != nil
                firstEncodePending = markStart != nil
                pathStart = presentation
                if let markStart {
                    log.markedBoard = MarkedBoard(
                        revision: markStart.revision.value, bounds: SceneBox(canvas.layout.bounds),
                        deviceWidth: markStart.viewport.deviceWidth, deviceHeight: markStart.viewport.deviceHeight)
                }
                log.allocatedAtPathStart = GPU.shared.device.currentAllocatedSize
                log.budget = budget(open, panels: panels)
                log.windowsAtPathStart = open.map(\.number).sorted()
                signposter.emitEvent("path start", "\(presentation)")
                // A window covered from before the path sends no event during it. The state is the one
                // read now, before the path's first frame; a change after this arrives as its own event.
                recordEvent(visible ? .windowVisible : .windowCovered, of: canvas.window)
            }
        }
        refuseChangedView(canvas)
        let time = presentation - (pathStart ?? presentation)
        if skipPending && time >= Self.selfTestSkip {
            skipPending = false
            log.skipped.append(SkippedUpdate(window: window, update: update, presentation: presentation))
            signposter.emitEvent("skip", "\(presentation)")
            canvas.requestFrame()
            return .skip
        }
        let done = step(canvas, time: time, previous: lastStep)
        lastStep = time
        if done {
            end(at: presentation)
        }
        if !done || tail?.wantsFrames == true {
            canvas.requestFrame()
        }
        return .draw
    }

    /// Marks the run as one that cannot count when window 1's view is not the one its marks were named
    /// ready in.
    private func refuseChangedView(_ canvas: CanvasView) {
        guard let markStart,
              let refusal = certifiedViewRefusal(certifiedViewport: markStart.viewport, viewport: canvas.viewport, ended: ended)
        else { return }
        invalidate(refusal)
    }

    /// Called after a window presents: f's window frame changes here, so the next update's drawable
    /// has the new size.
    func didPresent(_ canvas: CanvasView) {
        guard let frame = pendingWindowFrame else { return }
        pendingWindowFrame = nil
        canvas.window?.setFrame(frame, display: false)
    }

    /// Adds a frame to the log; its presented and GPU times come later.
    func record(_ frame: FrameRecord) {
        handlers.record(frame, in: &log.frames)
        if shownWindows.insert(frame.window).inserted {
            writeMarker("shown-\(frame.window)")
            if let window = canvases[frame.window]?.window {
                recordEvent(.windowScreen, of: window)
            }
        }
        if frame.placements > 0 && frame.visible == frame.placements && frame.complete
            && readyWindows.insert(frame.window).inserted
        {
            writeMarker("ready-\(frame.window)")
        }
    }

    /// Notes when `window`'s texture for `key` had its pixels made, ready to upload, and for a thumbnail
    /// where they came from; never for one that failed.
    func recordMade(window: Int, key: TextureKey, source: ThumbnailSource?) {
        let (kind, image): (MadeTexture.Kind, String?) = switch key {
        case .image(let ref): (.image, ref.path)
        case .label: (.label, nil)
        }
        let made: MadeTexture.Source? = switch source {
        case .file: .file
        case .decoded: .decoded
        case nil: nil
        }
        log.made.append(MadeTexture(window: window, kind: kind, time: CACurrentMediaTime(), source: made, image: image))
    }

    /// Joins what frames' handlers brought since the last time to the frames logged: the presented
    /// times, and the GPU's times and whether it finished each frame. A frame that logged its marks
    /// keeps a failure. The tail takes when each handler arrived, on the media clock: it leaves out
    /// what a handler brings after its deadline.
    func joinHandlers() {
        inbox.drain(into: &log, join: &handlers, tail: &tail)
    }

    // MARK: Paths

    /// Plays the path from `previous` to `time`, seconds from its start; true at its end.
    private func step(_ canvas: CanvasView, time: Double, previous: Double?) -> Bool {
        switch scenario {
        case .fitGlides, .selfTest:
            glides(canvas, every: 0.5, count: 16, time: time, previous: previous)
            return time >= 8
        case .addDuringGlides:
            glides(canvas, every: 0.1, count: 80, time: time, previous: previous)
            return time >= 8
        case .coldPan, .threeBoards:
            return panAcross(canvas, time: time, previous: previous)
        case .farRow:
            return zoomAtTheRowsEnd(canvas, time: time, previous: previous)
        case .resize:
            return resize(canvas, time: time, previous: previous)
        }
    }

    /// Actual Size, then Zoom to Fit, in turn, `count` glides `every` seconds apart.
    private func glides(_ canvas: CanvasView, every interval: Double, count: Int, time: Double, previous: Double?) {
        for index in 0..<count where crossed(Double(index) * interval, previous: previous, time: time) {
            canvas.benchInput(index % 2 == 0 ? .actualSize : .zoomToFit, moving: false)
        }
    }

    private func panAcross(_ canvas: CanvasView, time: Double, previous: Double?) -> Bool {
        let viewport = canvas.viewport
        let scale = BenchJump.coldPanScale
        if previous == nil {
            let bounds = canvas.layout.bounds
            let first = BenchJump.coldPan(bounds: bounds)
            pan = (first.offset, DevicePoint(x: viewport.deviceWidth - bounds.maxX * scale, y: viewport.deviceHeight - bounds.maxY * scale))
            canvas.benchJump(to: first)
            canvas.releaseHeldLoads()
        }
        guard let pan else { preconditionFailure("the pan's ends are set at the path's first update") }
        let duration = 4.0
        let done = { (seconds: Double) in min(max(seconds, 0) / duration, 1) }
        let step = done(time) - done(previous ?? 0)
        if step > 0 {
            canvas.benchInput(
                .pan(ViewVector(
                    dx: (pan.to.x - pan.from.x) * step / viewport.backingScale,
                    dy: (pan.to.y - pan.from.y) * step / viewport.backingScale)),
                moving: time < duration)
        }
        // An update that sent a step has input the camera has not applied yet: judge only the next ones.
        if time >= duration && step == 0 && sharpAt == nil && shownSharp(canvas) {
            sharpAt = time
        }
        return sharpAt.map { time >= $0 + 1 } ?? (time >= 14)
    }

    private func zoomAtTheRowsEnd(_ canvas: CanvasView, time: Double, previous: Double?) -> Bool {
        let viewport = canvas.viewport
        if previous == nil {
            guard let last = canvas.layout.placements.last else { preconditionFailure("bench c needs a board with panels") }
            canvas.benchJump(to: BenchJump.farRow(lastImage: last.imageFrame, viewport: viewport))
            return false
        }
        let start: Double
        if let sharpAt {
            start = sharpAt
        } else {
            guard shownSharp(canvas) else { return time >= 10 }
            sharpAt = time
            start = time
        }
        let now = time - start
        let before = previous.map { $0 - start } ?? -1
        for index in 0..<20 where crossed(Double(index) * 0.1, previous: before, time: now) {
            canvas.benchInput(.notch(factor: 1.2, at: viewport.center), moving: false)
        }
        let panned = min(max(now, 3), 5) - min(max(before, 3), 5)
        if panned > 0 {
            canvas.benchInput(.pan(ViewVector(dx: -400 * panned / viewport.backingScale, dy: 0)), moving: now < 5)
        }
        for index in 0..<20 where crossed(6 + Double(index) * 0.1, previous: before, time: now) {
            canvas.benchInput(.notch(factor: 1 / 1.2, at: viewport.center), moving: false)
        }
        return now >= 8.5
    }

    private func resize(_ canvas: CanvasView, time: Double, previous: Double?) -> Bool {
        guard let window = canvas.window else { preconditionFailure("a canvas that draws is in a window") }
        if previous == nil {
            let large = window.frame
            windowFrames = (large, NSRect(x: large.midX - 600, y: large.midY - 400, width: 1200, height: 800))
        }
        guard let frames = windowFrames else { preconditionFailure("the window's frames are set at the path's first update") }
        // The window's last frame change came after the previous update: this one draws the board fitted
        // to the window's size now.
        canvas.benchJump(to: .fitting(canvas.layout.bounds, in: canvas.viewport))
        let leg = min(Int(time / 2), 3)
        let along = min((time - Double(leg) * 2) / 2, 1)
        let (from, to) = leg % 2 == 0 ? (frames.large, frames.small) : (frames.small, frames.large)
        pendingWindowFrame = NSRect(
            x: from.minX + (to.minX - from.minX) * along, y: from.minY + (to.minY - from.minY) * along,
            width: from.width + (to.width - from.width) * along, height: from.height + (to.height - from.height) * along)
        canvas.requestFrame()
        return time >= 8
    }

    /// Whether the measured window's latest frame on screen drew `canvas`'s camera at rest with every
    /// panel whose image is in view sharp and every label in view drawn. Input sent in this update is
    /// not in that camera yet: call it only on an update that sent none.
    private func shownSharp(_ canvas: CanvasView) -> Bool {
        log.shownSharp(window: Self.windowMeasured, at: canvas.restingCamera)
    }

    // MARK: End

    private func end(at presentation: Double) {
        ended = true
        guard let pathStart else { preconditionFailure("a path ends after it starts") }
        log.path = PathSpan(start: pathStart, end: presentation)
        signposter.emitEvent("path end", "\(presentation)")
        if measuresMarks {
            tail = MarkTail(pathEnd: presentation, callback: CACurrentMediaTime())
            pollTail()
        } else {
            if markPolicy == .controlFull {
                log.markRecovery = .unmarked
            }
            // The presented and completed handlers of the path's last frames arrive within a few frames.
            writeLogOnceHandlersRan(deadline: .now() + Self.handlerLimit)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            NSApplication.shared.terminate(nil)
        }
    }

    /// Writes the log once every frame of the path has its presented and GPU times, or at `deadline`
    /// with those still missing left empty.
    private func writeLogOnceHandlersRan(deadline: DispatchTime) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            if !log.pathHandlersRan && DispatchTime.now() < deadline {
                writeLogOnceHandlersRan(deadline: deadline)
            } else {
                writeLog()
            }
        }
    }

    /// Every 0.1 s until window 1's tail ends, then writes the log once with how it ended.
    private func pollTail() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            // Once the tail ends, the log is the run as it stood at the tail's deadline.
            guard inbox.poll(&log, join: &handlers, tail: &tail) != nil else {
                pollTail()
                return
            }
            writeLog()
        }
    }

    private func writeLog() {
        logWritten = true
        log.readsWaited = canvases.mapValues(\.thumbnailReadsWaited)
        log.readSlotsHeld = canvases.mapValues(\.thumbnailReadSlotsHeld)
        let data: Data
        do {
            data = try JSONEncoder().encode(log)
        } catch {
            preconditionFailure("a bench log always encodes: \(error)")
        }
        do {
            try data.write(to: URL(filePath: logPath), options: .atomic)
        } catch {
            preconditionFailure("could not write the bench log to \(logPath): \(error)")
        }
    }

    /// Writes `<log>.<suffix>` holding the app's process ID, and `reason` on the next line when given.
    private func writeMarker(_ suffix: String, _ reason: String? = nil) {
        writeMarker(BenchMarker(suffix: suffix, lines: [String(getpid())] + (reason.map { [$0] } ?? [])))
    }

    private func writeMarker(_ marker: BenchMarker) {
        do {
            try marker.write(besideLog: logPath)
        } catch {
            preconditionFailure("could not write the bench marker \(logPath).\(marker.suffix): \(error)")
        }
    }
}

/// Whether `moment` falls after `previous` and no later than `time`: the first step of a path,
/// with no previous, takes everything up to `time`.
private func crossed(_ moment: Double, previous: Double?, time: Double) -> Bool {
    (previous.map { $0 < moment } ?? true) && moment <= time
}

/// A screen's name, display id, maximum refresh rate, size and scale.
@MainActor
private func describeScreen(_ screen: NSScreen?) -> String {
    guard let screen else { return "no screen" }
    let id = screen.cgDirectDisplayID.map(String.init) ?? "none"
    return "\(screen.localizedName), display \(id), maximum refresh rate \(screen.maximumFramesPerSecond) Hz, "
        + "\(Int(screen.frame.width))x\(Int(screen.frame.height)) pt at \(Int(screen.backingScaleFactor))x"
}
