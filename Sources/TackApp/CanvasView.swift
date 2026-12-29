import AppKit
import TackBench
import TackCore
import TackViewer
import Metal
import QuartzCore

/// Draws a board with Metal into a layer it hosts, its marks over its images and labels. Frames come
/// from a display link that runs only while something changes: a gesture, a key, a glide, a resize or
/// a texture upload. At rest it is paused and nothing is drawn.
@MainActor
final class CanvasView: NSView {
    /// The GPU time a frame gives to uploads while a trackpad gesture, its momentum or a glide moves
    /// the board, and at rest, in milliseconds.
    private static let uploadTimeWhileMoving = 1.0
    private static let uploadTimeAtRest = 2.0
    /// The canvas colour in linear sRGB, which the drawable encodes back to `canvasColor` on write.
    private static let backgroundColor: MTLClearColor = {
        guard let linearSRGB = CGColorSpace(name: CGColorSpace.linearSRGB),
              let linear = canvasColor.converted(to: linearSRGB, intent: .defaultIntent, options: nil)?.components
        else { preconditionFailure("ColorSync converts sRGB to linear sRGB") }
        return MTLClearColor(red: linear[0], green: linear[1], blue: linear[2], alpha: linear[3])
    }()
    /// The canvas and label text colours, sRGB-encoded, for the label shader.
    private static let labelColors: [SIMD4<Float>] = [canvasColor, labelTextColor].map { color in
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let components = color.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components
        else { preconditionFailure("ColorSync converts sRGB to sRGB") }
        return SIMD4<Float>(components.map(Float.init))
    }
    /// What a label band is behind its words: the canvas.
    private static let bandColor = SIMD4<Float>(SIMD4(backgroundColor.red, backgroundColor.green, backgroundColor.blue, backgroundColor.alpha))
    /// Linear colours, opaque, of bench mode's placeholders: a panel whose image is loading, and one that failed.
    private static let loadingColor = SIMD4<Float>(0.033, 0.033, 0.033, 1)
    private static let failedColor = SIMD4<Float>(0.068, 0.023, 0.023, 1)
    /// Linear colours, opaque: the fill of a placeholder at its top left corner and at its bottom right one.
    private static let tileColors = [SIMD4<Float>(0.040, 0.040, 0.044, 1), SIMD4<Float>(0.023, 0.023, 0.025, 1)]
    /// The smallest placeholder that shows its symbol, and the narrowest that shows words with it, in points.
    private static let smallestTileWithSymbol = 72.0
    private static let narrowestTileWithWords = 180.0
    /// How many times larger Zoom In makes the board, and how many times smaller Zoom Out does.
    private static let zoomStep = 1.5

    private let metalLayer = CAMetalLayer()
    private var displayLink: CAMetalDisplayLink?
    private let textures: TextureStore
    private let marks: MarkTiles

    private(set) var layout = BoardLayout(rounds: [])
    /// Where its pictures lie while the person holds some of them; nil while they lie as the board has them.
    private var held: BoardLayout?
    /// All of the picture whose crop is being chosen, which is drawn over the rest; nil while none is.
    private var whole: WholeSource?
    /// How the marks of a set that was painted for another layout show on this one; nil where they show as painted.
    private var movedInk: (generation: Int, layout: BoardLayout, ink: MovedInk?)?
    /// Bench mode: this window's thumbnail reads that did not get a slot when they asked.
    var thumbnailReadsWaited: Int { textures.readsWaited }
    var thumbnailReadSlotsHeld: Int { textures.readSlotsHeld }
    private var cells = CellGrid(layout: BoardLayout(rounds: []))
    private var detailNeeds = DetailNeeds(layout: BoardLayout(rounds: []))
    private var camera = ViewCamera(Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)))
    /// Device pixels per point of the window's screen; the drawable's size and the 100% rule both use it.
    private var backingScale = 1.0
    /// Where the sheet shown goes, asked for before the view had a size and a screen.
    private var pendingPlacing: Placing?
    /// Whether a title row lies over the canvas, down to the top of its safe area: Zoom to Fit keeps the board clear of
    /// it. With none the canvas fits a board to all of itself.
    var hasTitleRow = false
    /// How much of its left side the sidebar with the sheets takes, in points: Zoom to Fit keeps the board clear of it too.
    var coveredLeft = 0.0
    /// The view that lies over the whole of it, or nil. Until that goes the canvas keeps its sheet and its view of it and
    /// follows its board, but takes no input and no View command, and hands the keyboard and the keys to that view. It
    /// draws its colour alone: so nothing of the sheet it had shows for a frame when another one is chosen meanwhile.
    var cover: NSView? {
        didSet { requestFrame() }
    }
    /// Set by every change that needs a frame; the display link pauses after a frame that saw none.
    private var frameRequested = false
    /// A drag, a trackpad gesture or its momentum is under way.
    private var moving = false
    /// The images fading in over their placeholders; bench mode fades none.
    private var fades = ImageFades()
    /// The left button went down on the board, and is not up yet.
    private(set) var isPressed = false
    /// Whether the board took the last press the canvas was given.
    private var tookPress = false
    /// Where the pointer was last while the middle button is down on the board.
    private var panPoint: ViewPoint?
    /// Whether the middle button went down on the board, and is not up yet.
    var isPanning: Bool { panPoint != nil && NSEvent.pressedMouseButtons & 1 << 2 != 0 }
    /// A key or a command moved the view since the last frame.
    private var commanded = false
    /// Called after each frame is presented, with the camera it drew and whether a key or a command moved the view
    /// since the frame before.
    var onPresent: ((_ drawn: Camera, _ commanded: Bool) -> Void)?
    /// Called after each frame is presented, with the sheet as it drew it. Not while the canvas is covered: the frame then
    /// draws none.
    var onDraw: ((DrawnBoard) -> Void)?
    /// Has the mouse and the keys select and draw on the board; nil in bench mode, where they do not.
    weak var selecting: SelectionController?
    /// What lies over the board keeps in step with it by these.
    private(set) var coming = ComingFrames()
    /// The sheet it shows, and the board that is of; nil before the first.
    private var shown: (sheet: BoardSheet, board: BoardSnapshot)?
    /// The marks of it that are not painted.
    private var unpainted: Set<MarkID> = []
    /// Display-link updates so far, skipped ones included.
    private var updateCount = 0
    /// The last frame of a sheet that was drawn, and the last one on the screen, as those count them.
    private var drawnFrame = -1
    private var presentedFrame = -1
    /// The display link was paused after the last update; the next one resumes it.
    private var linkWasPaused = true
    /// The window's number in bench mode.
    private var benchWindow: Int?
    /// A board whose images and labels bench b holds back until its path starts.
    private var heldSnapshot: BoardSnapshot?

    init(textures: TextureStore, marks: MarkTiles) {
        self.textures = textures
        self.marks = marks
        super.init(frame: .zero)
        metalLayer.device = GPU.shared.device
        metalLayer.pixelFormat = GPU.drawablePixelFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.backgroundColor = canvasColor
        // A layer-hosting view: the layer is set before wantsLayer.
        layer = metalLayer
        wantsLayer = true
        let link = CAMetalDisplayLink(metalLayer: metalLayer)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        // Two periods for the GPU to finish a frame, the link's default, set here so it is a choice:
        // 1.0 would show input one period (8.3 ms at 120 Hz) sooner, but drop any frame whose GPU work
        // ends past its own period.
        link.preferredFrameLatency = 2.0
        link.isPaused = true
        link.delegate = self
        link.add(to: .main, forMode: .common)
        displayLink = link
        if let bench = BenchSession.shared {
            let number = bench.register(self)
            benchWindow = number
            textures.onMade = { key, source in bench.recordMade(window: number, key: key, source: source) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CanvasView is made in code only")
    }

    override var isFlipped: Bool { true }

    /// A drag on the board is the board's. In bench mode, which has no title row, the canvas lies under the window's hidden
    /// title bar, and a drag there moves the window.
    override var mouseDownCanMoveWindow: Bool { benchWindow != nil }

    /// Stops the display link; the view draws no more frames, and bench mode forgets it.
    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        if let benchWindow {
            BenchSession.shared?.unregister(benchWindow)
        }
    }

    /// Where a sheet goes in the view.
    enum Placing {
        /// The whole of it in view.
        case fitted
        /// Where it was left.
        case at(SheetView)
    }

    /// Shows `sheet` of `snapshot`'s board where `placing` says, or with the view as it is. A sheet whose images and
    /// labels are the ones on screen changes only the marks; any other lays its panels out and starts loading its
    /// images, the ones nearest the view's centre first.
    func show(_ sheet: BoardSheet, of snapshot: BoardSnapshot, placing: Placing?) {
        if sheet.id != shown?.sheet.id { movedInk = nil }
        shown = (sheet, snapshot)
        let fit = if case .fitted = placing { true } else { false }
        let action = marks.accept(sheet, of: snapshot, fit: fit, hiding: unpainted, movingInk: benchWindow == nil)
        if let benchWindow {
            BenchSession.shared?.accepted(sheet, of: snapshot, window: benchWindow)
        }
        switch action {
        case .marksOnly:
            break
        case .layOut(let layout, _):
            self.layout = layout
            held = nil
            cells = CellGrid(layout: layout)
            detailNeeds = DetailNeeds(layout: layout)
            if let placing {
                pendingPlacing = placing
                placeIfReady()
            }
            if BenchSession.shared?.holdsLoads == true {
                heldSnapshot = snapshot
            } else {
                load(snapshot)
            }
        }
        requestFrame()
    }

    /// Starts loading `snapshot`'s images and labels, the ones nearest the view's centre first.
    private func load(_ snapshot: BoardSnapshot) {
        let center = camera.shown.scenePoint(at: viewport.center, in: viewport)
        let nearestFirst = layout.placements.sorted {
            $0.imageFrame.squaredDistance(to: center) < $1.imageFrame.squaredDistance(to: center)
        }
        textures.load(nearestFirst, from: snapshot)
    }

    /// Has the sheet painted without `marks`, in whose places the window shows something else.
    func hide(_ marks: Set<MarkID>) {
        guard marks != unpainted else { return }
        unpainted = marks
        guard let shown else { return }
        _ = self.marks.accept(shown.sheet, of: shown.board, fit: false, hiding: unpainted, movingInk: benchWindow == nil)
        requestFrame()
    }

    /// How the pictures are drawn, which is not how the board has them while they are held elsewhere.
    var drawnLayout: BoardLayout { held ?? layout }

    /// Draws the pictures of the sheet shown as `layout` has them, or with nil as the board does. The view stays, and nothing is
    /// loaded: also a picture made larger is drawn with the pixels it has. It ends once the canvas lays out what it shows. False when it
    /// draws them so already.
    func hold(_ layout: BoardLayout?) -> Bool {
        if let layout, let held, layout.sharesGeometry(with: held) { return false }
        guard layout != nil || held != nil else { return false }
        held = layout
        requestFrame()
        return true
    }

    /// Draws all of a picture around the part its crop shows, over what is there, or no longer with nil.
    func show(whole: WholeSource?) {
        guard whole != self.whole else { return }
        self.whole = whole
        requestFrame()
    }

    /// How what `painted` holds shows on `layout`, worked out once for the two.
    private func ink(of painted: MarkGeneration?, on layout: BoardLayout) -> MovedInk? {
        guard let painted, !painted.layout.sharesGeometry(with: layout) else { return nil }
        if let movedInk, movedInk.generation == painted.number, movedInk.layout.sharesGeometry(with: layout) { return movedInk.ink }
        let ink = MovedInk(of: painted, on: layout, after: movedInk?.ink)
        movedInk = (painted.number, layout, ink)
        return ink
    }

    /// The number of the set of marks that the sheet shown is drawn with, once it is painted.
    var expectedMarks: Int? { marks.expected }

    /// Whether marks of it that are not on the screen come there by themselves.
    var isInkComing: Bool { marks.isInkComing || frameRequested || presentedFrame < drawnFrame }

    func requestFrame() {
        frameRequested = true
        displayLink?.isPaused = false
    }

    /// Where the view leaves the sheet it shows: where it comes to rest with the input received so far, which it moves
    /// to at once. Nil when the sheet was not placed yet.
    func leaveSheet() -> SheetView? {
        guard pendingPlacing == nil else { return nil }
        return SheetView(of: camera.settle(in: viewport, bounds: layout.bounds, cells: cells), in: viewport)
    }

    var viewport: Viewport {
        Viewport(
            size: ViewSize(width: bounds.width, height: bounds.height), backingScale: backingScale,
            coveredTop: hasTitleRow ? safeAreaInsets.top : 0, coveredLeft: coveredLeft)
    }

    private func placeIfReady() {
        guard let placing = pendingPlacing, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        pendingPlacing = nil
        switch placing {
        case .fitted: camera.start(at: .fitting(layout.bounds, in: viewport))
        case .at(let view): camera.start(at: view.camera(in: viewport))
        }
    }

    /// Hands `input` to the camera, which applies it at the next frame. None while the canvas is covered.
    private func receive(_ input: ViewCamera.Input) {
        guard cover == nil else { return }
        camera.receive(input)
        selecting?.viewMoved()
        requestFrame()
    }

    /// Hands over what a key or a command asks of the camera.
    private func command(_ input: ViewCamera.Input) {
        commanded = cover == nil
        receive(input)
    }

    /// Moves the view to the cell `direction` of the one at its centre.
    func flip(_ direction: FlipDirection) {
        command(.flip(direction))
    }

    /// Moves the board until `rect` of it is in `area` of the view.
    func reveal(_ rect: SceneRect, in area: ViewRect) {
        command(.reveal(rect: rect, area: area))
    }

    /// Moves the view straight to where `place` says, given where it comes to rest with the input received so far. Nil leaves
    /// it there.
    func jump(_ place: (_ rest: Camera, _ viewport: Viewport) -> Camera?) {
        guard cover == nil, pendingPlacing == nil else { return }
        let rest = camera.settle(in: viewport, bounds: layout.bounds, cells: cells)
        if let next = place(rest, viewport) { camera.jump(to: next) }
        commanded = true
        requestFrame()
    }

    /// The panel nearest the centre of the view as `camera` shows it; nil on an empty board.
    func place(at camera: Camera) -> PanelPlace? {
        guard let position = cells.position(nearest: camera.scenePoint(at: viewport.center, in: viewport)) else { return nil }
        return PanelPlace(
            label: layout.placements[position].panel.label, position: position, total: layout.placements.count)
    }

    /// The picture that `place` gives where the view comes to rest.
    var middlePicture: PanelID? {
        cells.position(nearest: camera.target.scenePoint(at: viewport.center, in: viewport)).map { layout.placements[$0].panel.id }
    }

    // MARK: Bench mode

    /// Hands `input` to the camera as a gesture does; `moving` is whether a trackpad gesture is under
    /// way, which caps uploads per frame.
    func benchInput(_ input: ViewCamera.Input, moving: Bool) {
        self.moving = moving
        receive(input)
    }

    /// Where the camera rests once the input applied so far plays out; input received since the last
    /// frame is not in it.
    var restingCamera: Camera {
        camera.target
    }

    /// Moves straight to `camera`, ending any glide.
    func benchJump(to camera: Camera) {
        self.camera.jump(to: camera)
        requestFrame()
    }

    /// How far the tiles of marks the last frame's start camera needs have come.
    var markStart: MarkStart {
        marks.start
    }

    /// Starts loading the board bench b held back, nearest the view's centre first.
    func releaseHeldLoads() {
        guard let snapshot = heldSnapshot else { return }
        heldSnapshot = nil
        load(snapshot)
    }

    // MARK: Input

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { cover == nil && super.canBecomeKeyView }

    /// Covered, it gives the keyboard on.
    override func becomeFirstResponder() -> Bool {
        guard let cover else { return super.becomeFirstResponder() }
        return window?.makeFirstResponder(cover) ?? false
    }

    /// View > Previous Panel: the panel before the one at the view's centre, in board order.
    @objc func previousPanel(_ sender: Any?) {
        command(.step(.previous))
    }

    /// View > Next Panel: the panel after the one at the view's centre, in board order.
    @objc func nextPanel(_ sender: Any?) {
        command(.step(.next))
    }

    /// View > Zoom In: `zoomStep` times the scale, about the view's centre.
    @objc func zoomIn(_ sender: Any?) {
        command(.notch(factor: Self.zoomStep, at: viewport.center))
    }

    /// View > Zoom Out: the scale over `zoomStep`, about the view's centre.
    @objc func zoomOut(_ sender: Any?) {
        command(.notch(factor: 1 / Self.zoomStep, at: viewport.center))
    }

    /// Whether the sheet has a picture on it, or the room one had under its marks: something to look at.
    var hasSheet: Bool { !layout.isEmpty }

    /// Whether Zoom In and Zoom Out change the scale the view comes to rest at: neither does on an empty board, nor at
    /// the limit that way.
    var zoomsIn: Bool { zooms(by: Self.zoomStep) }
    var zoomsOut: Bool { zooms(by: 1 / Self.zoomStep) }

    private func zooms(by factor: Double) -> Bool {
        let (scale, limits) = (camera.target.scale, ZoomLimits(fitting: layout.bounds, in: viewport))
        return hasSheet && limits.scale(zooming: scale, by: factor) != scale
    }

    /// View > Actual Size: one image pixel per display pixel, about the view's centre.
    @objc func actualSize(_ sender: Any?) {
        command(.actualSize)
    }

    /// View > Zoom to Fit: the whole board in view.
    @objc func zoomToFit(_ sender: Any?) {
        command(.zoomToFit)
    }

    /// A trackpad or Magic Mouse pans; a mouse wheel glides 1.2x per wheel event at the cursor,
    /// rolled away from the person to zoom in whatever their scroll direction setting.
    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            trackGesture(phase: event.phase, momentum: event.momentumPhase)
            receive(.pan(ViewVector(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)))
        } else if event.scrollingDeltaY != 0 {
            let away = (event.scrollingDeltaY > 0) != event.isDirectionInvertedFromDevice
            receive(.notch(factor: away ? 1.2 : 1 / 1.2, at: cursor(of: event)))
        }
    }

    /// A pinch zooms at the cursor as the fingers move.
    override func magnify(with event: NSEvent) {
        trackGesture(phase: event.phase, momentum: [])
        receive(.pinch(factor: 1 + event.magnification, at: cursor(of: event)))
    }

    /// The arrow keys go from what is selected to what is beside it, or with nothing selected flip to the next cell left,
    /// right, up or down. The other keys of the board are as `BoardFocus` has them.
    override func keyDown(with event: NSEvent) {
        if let cover { return cover.keyDown(with: event) }
        if let selecting, selecting.isDrawing {
            // Nothing but Escape does anything until the button is up, Tab neither.
            if let key = BoardKey(event) { _ = selecting.take(key) }
            return
        }
        switch (BoardKey(event), selecting) {
        case (let key?, let selecting?) where selecting.take(key): break
        case (.arrow(let direction, _), nil): flip(direction)
        default: super.keyDown(with: event)
        }
    }

    /// An arrow key let go ends what it moved.
    override func keyUp(with event: NSEvent) {
        if case .arrow(let direction, _) = BoardKey(event), selecting?.release(direction) == true { return }
        super.keyUp(with: event)
    }

    /// AppKit gives no view the end of a key that comes up while Command is down, so that ends what an arrow key moved.
    override func flagsChanged(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { selecting?.endNudge() }
        selecting?.snap(event.modifierFlags.contains(.option))
        super.flagsChanged(with: event)
    }

    /// An arrow key held comes up elsewhere then: what it moved is where it was.
    override func resignFirstResponder() -> Bool {
        selecting?.cancelNudge()
        return super.resignFirstResponder()
    }

    /// Edit > Undo and Redo: of the edits made by hand in the board's window.
    @objc func undo(_ sender: Any?) {
        step(.undo, by: #selector(undo(_:)), sender)
    }

    @objc func redo(_ sender: Any?) {
        step(.redo, by: #selector(redo(_:)), sender)
    }

    /// The window undoes what is typed: text being edited hands on these two commands, and they come by here.
    private func step(_ key: BoardKey, by command: Selector, _ sender: Any?) {
        guard window?.isTyping != true else {
            window?.tryToPerform(command, with: sender)
            return
        }
        _ = selecting?.take(key)
    }

    /// Edit > Select All: every picture of the sheet.
    override func selectAll(_ sender: Any?) {
        _ = selecting?.take(.selectAll)
    }

    /// Edit > Paste: the files or the image on the clipboard, as a round of the sheet.
    @objc func paste(_ sender: Any?) {
        _ = selecting?.take(.paste)
    }

    /// Edit > Delete: what is selected on the board.
    @objc func delete(_ sender: Any?) {
        _ = selecting?.take(.delete)
    }

    /// Whether `event` is on the board and on nothing that lies over it: a control there hands on a press it does not take. A handle or a
    /// chip can come up under the pointer once a press selected something. The next one of a double-click is still given to the canvas.
    private func isOnBoard(_ event: NSEvent) -> Bool {
        let hit = window?.view(at: event.locationInWindow)
        return hit === self || tookPress && event.clickCount > 1 && selecting?.overlay.isOnBoard(hit) == true
    }

    override func mouseDown(with event: NSEvent) {
        let takes = selecting != nil && cover == nil && !isPanning && isOnBoard(event)
        tookPress = takes
        guard let selecting, takes else { return super.mouseDown(with: event) }
        isPressed = true
        window?.makeFirstResponder(self)
        selecting.press(at: cursor(of: event), holding: PressKey(event.modifierFlags), clicks: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let selecting, isPressed else { return super.mouseDragged(with: event) }
        guard let distance = selecting.drag(to: cursor(of: event)) else { return }
        moving = true
        receive(.pan(distance))
    }

    override func mouseUp(with event: NSEvent) {
        guard let selecting, isPressed else { return super.mouseUp(with: event) }
        isPressed = false
        moving = false
        selecting.release(at: cursor(of: event))
        requestFrame()
    }

    /// A drag with the middle button pans over whatever is on the board, with every tool and while something is typed.
    override func otherMouseDown(with event: NSEvent) {
        let hit = window?.view(at: event.locationInWindow)
        guard event.buttonNumber == 2, cover == nil, NSEvent.pressedMouseButtons & 1 == 0, hit === self || hit is AimView
        else { return super.otherMouseDown(with: event) }
        panPoint = cursor(of: event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2, let last = panPoint else { return super.otherMouseDragged(with: event) }
        let point = cursor(of: event)
        panPoint = point
        // All Sheets can come while the button is down.
        guard cover == nil else { return }
        moving = true
        receive(.pan(ViewVector(dx: point.x - last.x, dy: point.y - last.y)))
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, panPoint != nil else { return super.otherMouseUp(with: event) }
        panPoint = nil
        moving = false
        requestFrame()
    }

    private func cursor(of event: NSEvent) -> ViewPoint {
        let point = convert(event.locationInWindow, from: nil)
        return ViewPoint(x: point.x, y: point.y)
    }

    /// Notes whether a gesture or its momentum is under way, which caps uploads per frame.
    private func trackGesture(phase: NSEvent.Phase, momentum: NSEvent.Phase) {
        let running: NSEvent.Phase = [.began, .changed, .stationary]
        moving = !phase.intersection(running).isEmpty || !momentum.intersection(running).isEmpty
    }

    // MARK: Size and screen

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    private func updateBackingScale() {
        guard let window else { return }
        let scale = window.backingScaleFactor
        if scale != backingScale {
            // Same size in points on the new screen.
            let ratio = scale / backingScale
            let shown = camera.shown
            camera.jump(to: Camera(scale: shown.scale * ratio, offset: DevicePoint(x: shown.offset.x * ratio, y: shown.offset.y * ratio)))
            backingScale = scale
        }
        metalLayer.contentsScale = scale
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        metalLayer.drawableSize = CGSize(width: bounds.width * backingScale, height: bounds.height * backingScale)
        textures.setDrawableSize(
            width: Int(metalLayer.drawableSize.width.rounded()), height: Int(metalLayer.drawableSize.height.rounded()))
        placeIfReady()
        requestFrame()
    }

    // MARK: Drawing

    /// `frame` reached the screen.
    private func present(_ frame: PresentedFrame) {
        presentedFrame = max(presentedFrame, frame.sequence)
        selecting?.present(frame)
    }

    /// How long an image takes to fade in, in seconds.
    private static var fadeDuration: Double {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.15 : 0.2
    }

    /// What one frame drew, for the bench log.
    private struct FrameContent {
        var visible = 0
        /// Panels drawn from an image texture.
        var drawn = 0
        /// Panels drawn at the resolution their size on screen needs.
        var sharp = 0
        var labelsVisible = 0
        var labelsDrawn = 0
        var uploads = 0
        var uploadBytes = 0
    }

    /// Encodes `layout` as `camera` shows it into a command buffer, for a frame that reaches the screen at
    /// `time`, after the texture uploads `uploadBudget` admits, its marks planned at `markLevel` with the
    /// tiles `startCamera` needs and those `glideTarget`, where a glide takes the camera, needs.
    /// Returns the plan for the frame's marks and the tiles of marks it drew, each as the encoder took
    /// it: those whose square covers at least one device pixel.
    private func encode(
        _ layout: BoardLayout, to drawable: any CAMetalDrawable, camera: Camera, time: MediaTime, uploadBudget: UploadBudget, markLevel: MarkLevel,
        startCamera: Camera?, glideTarget: Camera?
    ) -> (any MTLCommandBuffer, FrameContent, MarkDrawPlan<any MTLTexture>, [EncodedMarkDraw<ObjectIdentifier>]) {
        let gpu = GPU.shared
        guard let commandBuffer = gpu.queue.makeCommandBuffer() else { preconditionFailure("Metal made no command buffer") }
        let frame = textures.beginFrame()
        var content = FrameContent()
        var budget = uploadBudget
        let uploads = textures.encodeUploads(into: commandBuffer, budget: &budget, frame: frame)
        (content.uploads, content.uploadBytes) = (uploads.count, uploads.bytes)
        let viewport = self.viewport
        let markPlan = marks.plan(
            camera: camera, viewport: viewport, level: markLevel, start: startCamera, target: glideTarget)
        // Mark tiles take what the images left of the frame's upload time.
        let markUploads = marks.encodeUploads(into: commandBuffer, budget: &budget)
        if !markUploads.isEmpty {
            commandBuffer.addCompletedHandler { [weak marks] buffer in
                let failure = buffer.status == .error ? buffer.error?.localizedDescription ?? "no reason given" : nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { marks?.uploadsCompleted(markUploads, failure: failure) }
                }
            }
        }
        commandBuffer.addCompletedHandler { [weak textures] buffer in
            let failure = buffer.status == .error ? buffer.error?.localizedDescription ?? "no reason given" : nil
            if let failure {
                signposter.emitEvent("GPU error", "\(uploads.count) uploads: \(failure, privacy: .public)")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // A frame that uploaded nothing failed no texture; it may also come before the store
                    // knows the board's folder, which names the textures that failed.
                    if let failure, uploads.count > 0 {
                        textures?.uploadsFailed(uploads.thumbnails, in: frame, reason: failure)
                    }
                    // The read slots are the store's, and go with it.
                    textures?.uploadsCompleted(readSlots: uploads.readSlots)
                    TextureStore.completed(frame)
                }
            }
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = Self.backgroundColor
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            preconditionFailure("Metal made no render encoder")
        }
        let projection = markPlan.projection
        let imageSampler = gpu.sampler(projection.sampling)
        var pipeline: (any MTLRenderPipelineState)?
        func use(_ state: any MTLRenderPipelineState) {
            if pipeline !== state {
                encoder.setRenderPipelineState(state)
                pipeline = state
            }
        }
        func setScissor(_ pixels: DevicePixelRect) {
            encoder.setScissorRect(MTLScissorRect(
                x: pixels.left, y: pixels.top, width: pixels.right - pixels.left, height: pixels.bottom - pixels.top))
        }
        func setRect(_ rect: SceneRect) {
            let clip = projection.clipRect(of: rect, in: viewport)
            var corners = SIMD4<Float>(clip.left, clip.top, clip.right, clip.bottom)
            encoder.setVertexBytes(&corners, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
        }
        func drawTexture(_ texture: any MTLTexture, in quad: PictureQuads.Quad, sampler: any MTLSamplerState, opacity: Double) {
            use(gpu.texturePipeline)
            setRect(quad.rect)
            var ends = [quad.top, quad.bottom]
            encoder.setVertexBytes(&ends, length: MemoryLayout<SIMD4<Float>>.stride * ends.count, index: 1)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            var opacity = Float(opacity)
            encoder.setFragmentBytes(&opacity, length: MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        func drawColor(_ color: SIMD4<Float>, in rect: SceneRect) {
            use(gpu.colorPipeline)
            setRect(rect)
            var color = color
            encoder.setFragmentBytes(&color, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        // A tile holds its symbol, and the words of a failed one, at one size on screen, at its middle.
        func drawPlaceholder(failed: Bool, of placement: BoardLayout.Placement) {
            guard benchWindow == nil else {
                return drawColor(failed ? Self.failedColor : Self.loadingColor, in: placement.imageFrame)
            }
            fades.drewPlaceholder(of: placement.panel.id)
            use(gpu.tilePipeline)
            setRect(placement.imageFrame)
            var colors = Self.tileColors
            encoder.setFragmentBytes(&colors, length: MemoryLayout<SIMD4<Float>>.stride * colors.count, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            let tile = projection.deviceRect(of: placement.imageFrame)
            let width = tile.width / viewport.backingScale
            guard min(width, tile.height / viewport.backingScale) >= Self.smallestTileWithSymbol else { return }
            let art = !failed ? gpu.tileArt.loading : width < Self.narrowestTileWithWords ? gpu.tileArt.failed : gpu.tileArt.failedInWords
            // On whole device pixels, where the art's own pixels stay sharp.
            let (artWidth, artHeight) = (art.size.width * viewport.backingScale, art.size.height * viewport.backingScale)
            let left = (tile.x + (tile.width - artWidth) / 2).rounded()
            let top = (tile.y + (tile.height - artHeight) / 2).rounded()
            use(gpu.markPipeline)
            setRect(SceneRect(
                x: (left - projection.offset.x) / projection.scale, y: (top - projection.offset.y) / projection.scale,
                width: artWidth / projection.scale, height: artHeight / projection.scale))
            encoder.setFragmentTexture(art.texture, index: 0)
            encoder.setFragmentSamplerState(gpu.sampler(.bilinear), index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        // The pictures come back to front, each whole, so what lies over another one covers it, with its label band too.
        func drawImage(
            _ texture: any MTLTexture, _ image: PictureQuads.Image, level: ImageLevel, of placement: BoardLayout.Placement
        ) {
            let opacity = benchWindow == nil ? fades.opacity(of: placement.panel.id, at: time, duration: Self.fadeDuration) : 1
            if opacity < 1 { drawPlaceholder(failed: false, of: placement) }
            drawTexture(texture, in: image.quad(in: placement.imageFrame), sampler: gpu.sampler(image.sampling), opacity: opacity)
            content.drawn += 1
            if level >= ImageLevel.needed(for: placement.panel.transform, scale: camera.scale) {
                content.sharp += 1
            }
        }
        /// How large `texture` is, which is at most as large as its image.
        func size(of texture: any MTLTexture) -> PixelSize { PixelSize(width: texture.width, height: texture.height)! }

        let markSampler = gpu.sampler(.bilinear)
        /// Draws `bitmap`, the scene rectangle that a tile of marks covers, as far as `pixels` go.
        func drawMarks(_ texture: any MTLTexture, over bitmap: SceneRect, in pixels: DevicePixelRect) {
            setScissor(pixels)
            use(gpu.markPipeline)
            setRect(bitmap)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentSamplerState(markSampler, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        let (width, height) = (drawable.texture.width, drawable.texture.height)
        let movedInk = cover == nil ? ink(of: markPlan.displayed, on: layout) : nil
        /// Draws the ink of `picture`, which lies elsewhere than that was painted, right over it: what lies over the picture covers it too.
        func drawInk(of picture: PanelID) {
            guard let pieces = movedInk?.pieces(of: picture), !pieces.isEmpty else { return }
            for piece in pieces {
                for draw in markPlan.draws {
                    guard let part = piece.cut(to: draw.square) else { continue }
                    let pixels = projection.devicePixels(of: part.shown, width: width, height: height)
                    if !pixels.isEmpty { drawMarks(draw.texture, over: part.place(of: draw.bitmap), in: pixels) }
                }
            }
            setScissor(DevicePixelRect(left: 0, top: 0, right: width, bottom: height))
        }

        /// Draws `whole` over all the rest, and over what the board shows of it the marks again.
        func draw(_ whole: WholeSource) {
            func drawAll(_ texture: any MTLTexture) {
                let image = whole.imageTexture(size(of: texture), projection: projection)
                drawTexture(texture, in: image.quad(in: whole.frame), sampler: gpu.sampler(image.sampling), opacity: 1)
            }
            let all = textures.detail(PictureSource(image: whole.panel.image, crop: nil))
            if let all {
                drawAll(all.texture)
            } else {
                switch textures.texture(.image(whole.panel.image)) {
                case .ready(let thumbnail): drawAll(thumbnail)
                case .failed: drawColor(Self.failedColor, in: whole.frame)
                case .loading, .made, nil: drawColor(Self.loadingColor, in: whole.frame)
                }
            }
            guard let placement = layout.placements[picture: whole.panel.id] else { return }
            // Until all of it is there as sharp, the part that was shown stays as it was.
            let needed = whole.need(scale: camera.scale)?.level ?? .thumbnail
            if all?.level ?? .thumbnail < needed, let detail = textures.detail(PictureSource(placement.panel)),
               let image = PictureQuads(whole: placement).imageTexture(.picture(size(of: detail.texture)), projection: projection) {
                drawTexture(detail.texture, in: image.quad(in: placement.imageFrame), sampler: gpu.sampler(image.sampling), opacity: 1)
            }
            guard movedInk == nil else { return drawInk(of: placement.panel.id) }
            let shown = layout.hasPictureEdits ? layout.exposure[placement.panel.id]!.image : .whole(placement.imageFrame)
            shown.forEachRect { part in
                let clip = projection.devicePixels(of: part, width: width, height: height)
                for draw in markPlan.draws {
                    let square = projection.devicePixels(of: draw.square, width: width, height: height)
                    let pixels = DevicePixelRect(
                        left: max(clip.left, square.left), top: max(clip.top, square.top), right: min(clip.right, square.right),
                        bottom: min(clip.bottom, square.bottom))
                    if !pixels.isEmpty { drawMarks(draw.texture, over: draw.bitmap, in: pixels) }
                }
            }
        }

        for inView in cover == nil ? projection.placementsInView(of: layout, in: viewport) : [] {
            let placement = inView.placement
            // A picture of the grid lies over nothing.
            if placement.panel.position != nil { drawColor(Self.bandColor, in: placement.labelFrame) }
            if inView.imageInView {
                content.visible += 1
                let quads = PictureQuads(whole: placement)
                if let detail = textures.detail(PictureSource(placement.panel)),
                   let image = quads.imageTexture(.picture(size(of: detail.texture)), projection: projection) {
                    drawImage(detail.texture, image, level: detail.level, of: placement)
                } else if let whole = textures.detail(PictureSource(image: placement.panel.image, crop: nil)),
                          let image = quads.imageTexture(.fullThumbnail(size(of: whole.texture)), projection: projection) {
                    // Right after a crop is applied: cut from the larger level of all of the image, as from its thumbnail.
                    drawImage(whole.texture, image, level: whole.level, of: placement)
                } else {
                    switch textures.texture(.image(placement.panel.image)) {
                    case .ready(let thumbnail):
                        if let image = quads.imageTexture(.fullThumbnail(size(of: thumbnail)), projection: projection) {
                            drawImage(thumbnail, image, level: .thumbnail, of: placement)
                        } else {
                            // No pixel of it lies in the crop alone: that waits for its own.
                            drawPlaceholder(failed: false, of: placement)
                        }
                    case .failed:
                        drawPlaceholder(failed: true, of: placement)
                    case .loading, .made, nil:
                        drawPlaceholder(failed: false, of: placement)
                    }
                }
            }
            // All of an image that a crop is chosen of can reach over the label, which would show cut in two.
            if placement.panel.label != nil, whole?.panel.id != placement.panel.id || whole?.coversLabel != true {
                content.labelsVisible += 1
                if let label = textures.label(of: placement) {
                    // The coverage texture is as wide as the text, from the band's left edge. One made for another band can be wider
                    // than this one, and ends with it.
                    let band = placement.labelFrame, textWidth = Double(label.texture.width) * label.scale
                    let cut = textWidth > band.size.width ? projection.devicePixels(of: band, width: width, height: height) : nil
                    if cut?.isEmpty != true {
                        if let cut { setScissor(cut) }
                        use(gpu.labelPipeline)
                        setRect(SceneRect(x: band.origin.x, y: band.origin.y, width: textWidth, height: band.size.height))
                        encoder.setFragmentTexture(label.texture, index: 0)
                        encoder.setFragmentSamplerState(label.isItsOwn ? imageSampler : gpu.sampler(.bilinear), index: 0)
                        var colors = Self.labelColors
                        encoder.setFragmentBytes(&colors, length: MemoryLayout<SIMD4<Float>>.stride * colors.count, index: 0)
                        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                        if cut != nil { setScissor(DevicePixelRect(left: 0, top: 0, right: width, bottom: height)) }
                    }
                    if label.isItsOwn { content.labelsDrawn += 1 }
                }
            }
            drawInk(of: placement.panel.id)
        }

        // Each cell draws its tiles' bitmaps cut to its square, so no cell blends two tiles.
        var markDraws: [EncodedMarkDraw<ObjectIdentifier>] = []
        for draw in cover == nil ? markPlan.draws : [] {
            if let movedInk {
                for part in movedInk.ground(in: draw.square) {
                    let pixels = projection.devicePixels(of: part, width: width, height: height)
                    if !pixels.isEmpty { drawMarks(draw.texture, over: draw.bitmap, in: pixels) }
                }
                continue
            }
            // Squares that share an edge share its pixel, so neighbouring tiles neither overlap nor
            // leave a gap.
            let pixels = projection.devicePixels(of: draw.square, width: width, height: height)
            guard !pixels.isEmpty else { continue }
            // The encoder takes its scissor, rectangle and texture from the record bench mode checks.
            let texture = draw.texture
            let encoded = EncodedMarkDraw(
                key: draw.key, square: draw.square, bitmap: draw.bitmap, scissor: pixels, texture: ObjectIdentifier(texture))
            drawMarks(texture, over: encoded.bitmap, in: encoded.scissor)
            markDraws.append(encoded)
        }
        if cover == nil, let whole {
            setScissor(DevicePixelRect(left: 0, top: 0, right: width, bottom: height))
            draw(whole)
        }
        encoder.endEncoding()
        return (commandBuffer, content, markPlan, markDraws)
    }
}

extension CanvasView: NSMenuItemValidation {
    /// Actual Size and Zoom to Fit act on any board, the other View commands where there is a panel to go to or to
    /// zoom on. None acts while the canvas is covered.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let steps: [Selector?: (BoardKey, title: String)] = [
            #selector(undo(_:)): (.undo, title: "Undo"), #selector(redo(_:)): (.redo, title: "Redo"),
        ]
        if let (key, title) = steps[item.action] {
            // The window says in the title what of the text it undoes.
            if let window, window.isTyping { return window.validateMenuItem(item) }
            item.title = title
            return selecting?.takes(key) ?? false
        }
        guard cover == nil else { return false }
        return switch item.action {
        case #selector(previousPanel(_:)): place(at: camera.target)?.hasPrevious ?? false
        case #selector(nextPanel(_:)): place(at: camera.target)?.hasNext ?? false
        case #selector(zoomIn(_:)): zoomsIn
        case #selector(zoomOut(_:)): zoomsOut
        case #selector(selectAll(_:)): !layout.placements.isEmpty && selecting?.takes(.selectAll) == true
        case #selector(paste(_:)): selecting?.takes(.paste) ?? false
        case #selector(delete(_:)): selecting?.takes(.delete) ?? false
        default: true
        }
    }
}

extension CanvasView: @preconcurrency CAMetalDisplayLinkDelegate {
    /// Draws the camera as it will be when this frame reaches the screen, so a glide moves by the
    /// time between frames at any display rate. The link keeps running until a glide's last frame,
    /// which shows its target exactly. In bench mode the path steps first, and the frame is logged.
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let callback = CACurrentMediaTime()
        // Bench mode leaves the callback's own time out of the main thread's busy spans: the present
        // deadline judges it.
        BenchSession.shared?.displayLinkCallbackBegan(at: callback)
        defer { BenchSession.shared?.displayLinkCallbackEnded(at: CACurrentMediaTime()) }
        let number = updateCount
        updateCount += 1
        let resumed = linkWasPaused
        linkWasPaused = false
        if resumed {
            signposter.emitEvent("link resumed", "\(callback)")
        }
        frameRequested = false
        let bench = BenchSession.shared
        if let bench, let benchWindow,
           bench.willDraw(self, window: benchWindow, update: number, presentation: update.targetPresentationTimestamp) == .skip
        {
            return
        }

        let interval = signposter.beginInterval("encode", id: signposter.makeSignpostID(), "update \(number)")
        let encodeStart = CACurrentMediaTime()
        let presented = MediaTime(seconds: update.targetPresentationTimestamp)
        let drawn = camera.frame(
            at: presented, in: viewport, bounds: layout.bounds, cells: cells,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let gliding = camera.isGliding(at: presented)
        // A glide moves the camera without a gesture, as after a wheel notch.
        let active = moving || gliding
        // Asked for where the camera comes to rest, so a glide's decodes start with it. Bench b holds
        // every decode back until its path starts.
        if heldSnapshot == nil {
            let needs = detailNeeds.at(camera.target, in: viewport)
            textures.need(whole?.need(scale: camera.target.scale).map { [$0] + needs } ?? needs)
        }
        let uploadTime = active ? Self.uploadTimeWhileMoving : Self.uploadTimeAtRest
        let markLevel = benchWindow.flatMap { bench?.markLevel(window: $0, active: active) } ?? .full
        let startCamera = benchWindow.flatMap { bench?.startCamera(window: $0, layout: layout, viewport: viewport) }
        let layout = held ?? layout
        let (commandBuffer, content, markPlan, markDraws) = encode(
            layout, to: update.drawable, camera: drawn, time: presented, uploadBudget: UploadBudget(milliseconds: uploadTime),
            markLevel: markLevel, startCamera: startCamera, glideTarget: camera.glideTarget)
        if let bench, let benchWindow {
            if let startCamera {
                bench.observeStart(window: benchWindow, marks.start, viewport: viewport, camera: startCamera)
            }
            bench.drewMarks(window: benchWindow) { markPlan.drawsOwnTiles(of: $0) }
        }
        let overlay = benchWindow.flatMap { window in
            bench?.overlay(window: window, camera: drawn, level: markLevel, displayed: markPlan.displayed, encoded: markDraws) {
                marks.readyTexture(of: $0).map { ObjectIdentifier($0) }
            }
        }
        if let bench, let benchWindow {
            // Each handler leaves what it brings in the inbox, which notes when, before the hop to the
            // main thread; that hop only asks the main thread to join what the inbox holds.
            let inbox = bench.inbox
            update.drawable.addPresentedHandler { drawable in
                inbox.presented(window: benchWindow, update: number, at: drawable.presentedTime)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { BenchSession.shared?.joinHandlers() }
                }
            }
            commandBuffer.addCompletedHandler { buffer in
                inbox.completed(
                    window: benchWindow, update: number, start: buffer.gpuStartTime, end: buffer.gpuEndTime,
                    succeeded: buffer.status == .completed)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { BenchSession.shared?.joinHandlers() }
                }
            }
        }
        let board = DrawnBoard(layout: layout, projection: markPlan.projection, viewport: viewport)
        if benchWindow == nil, cover == nil, let shown {
            // Without asking for the time: a frame drawn while the window resizes has none, though it reaches the screen.
            let frame = PresentedFrame(
                sequence: number, folder: shown.board.folderID, sheet: shown.sheet.id, marks: markPlan.displayed?.revision,
                generation: markPlan.displayed?.number, clips: markDraws.map(\.scissor), board: board)
            drawnFrame = number
            coming.add(board, of: shown.sheet.id, at: presented, now: MediaTime(seconds: callback))
            update.drawable.addPresentedHandler { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.present(frame) }
                }
            }
        }
        commandBuffer.commit()
        update.drawable.present()
        let presentReturned = CACurrentMediaTime()
        let encodeEnd = CACurrentMediaTime()
        signposter.endInterval("encode", interval)

        if let bench, let benchWindow {
            bench.didPresent(self)
            bench.record(FrameRecord(
                window: benchWindow, update: number, target: update.targetTimestamp,
                presentation: update.targetPresentationTimestamp, callback: callback, encodeStart: encodeStart,
                encodeEnd: encodeEnd, presentReturned: presentReturned, presented: nil, gpuStart: nil, gpuEnd: nil,
                resumed: resumed, scale: drawn.scale, offsetX: drawn.offset.x, offsetY: drawn.offset.y,
                placements: layout.placements.count,
                visible: content.visible, drawn: content.drawn, sharp: content.sharp,
                labelsVisible: content.labelsVisible, labelsDrawn: content.labelsDrawn, uploads: content.uploads,
                uploadBytes: content.uploadBytes, allocated: GPU.shared.device.currentAllocatedSize, moving: active,
                overlay: overlay))
        }
        onPresent?(drawn, commanded)
        commanded = false
        if cover == nil {
            // All that goes with the board does so at one refresh: where it lies and how long it waits there for this frame.
            CATransaction.begin()
            onDraw?(board)
            CATransaction.commit()
        }
        // A level waiting for released textures' bytes asks again each frame until the GPU gives them back.
        if !frameRequested && !gliding && !fades.isRunning(at: presented) && !textures.hasPendingUploads
            && !textures.waitsForRoom && !marks.hasPendingUploads {
            link.isPaused = true
            linkWasPaused = true
            signposter.emitEvent("link paused", "\(encodeEnd)")
        }
    }
}
