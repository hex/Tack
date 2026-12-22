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

    private(set) var layout = BoardLayout(board: .empty)
    /// Bench mode: this window's thumbnail reads that did not get a slot when they asked.
    var thumbnailReadsWaited: Int { textures.readsWaited }
    var thumbnailReadSlotsHeld: Int { textures.readSlotsHeld }
    private var cells = CellGrid(layout: BoardLayout(board: .empty))
    private var detailNeeds = DetailNeeds(layout: BoardLayout(board: .empty))
    private var camera = ViewCamera(Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)))
    /// Device pixels per point of the window's screen; the drawable's size and the 100% rule both use it.
    private var backingScale = 1.0
    /// A fit asked for before the view had a size and a screen.
    private var fitPending = false
    /// Set by every change that needs a frame; the display link pauses after a frame that saw none.
    private var frameRequested = false
    /// A trackpad gesture or its momentum is under way.
    private var moving = false
    /// The images fading in over their placeholders; bench mode fades none.
    private var fades = ImageFades()
    /// A key or a command moved the view since the last frame.
    private var commanded = false
    /// Called after each frame is presented, with the camera it drew and whether a key or a command moved the view
    /// since the frame before.
    var onPresent: ((_ drawn: Camera, _ commanded: Bool) -> Void)?
    /// Display-link updates so far, skipped ones included.
    private var updateCount = 0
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

    /// The canvas lies under the window's hidden title bar; a drag there moves the window.
    override var mouseDownCanMoveWindow: Bool { true }

    /// Stops the display link; the view draws no more frames, and bench mode forgets it.
    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        if let benchWindow {
            BenchSession.shared?.unregister(benchWindow)
        }
    }

    /// Shows `snapshot`'s board, fitting it when `fit` is set. A board whose images and labels are the
    /// ones on screen changes only the marks; any other lays its panels out and starts loading its
    /// images, the ones nearest the view's centre first.
    func show(_ snapshot: BoardSnapshot, fit: Bool) {
        let action = marks.accept(snapshot, fit: fit)
        if let benchWindow {
            BenchSession.shared?.accepted(snapshot, window: benchWindow)
        }
        switch action {
        case .marksOnly:
            break
        case .layOut(let layout, let fit):
            self.layout = layout
            cells = CellGrid(layout: layout)
            detailNeeds = DetailNeeds(layout: layout)
            if fit {
                fitPending = true
                fitIfReady()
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

    func requestFrame() {
        frameRequested = true
        displayLink?.isPaused = false
    }

    var viewport: Viewport {
        Viewport(size: ViewSize(width: bounds.width, height: bounds.height), backingScale: backingScale)
    }

    private func fitIfReady() {
        guard fitPending, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        fitPending = false
        camera.jump(to: .fitting(layout.bounds, in: viewport))
    }

    /// Hands `input` to the camera, which applies it at the next frame.
    private func receive(_ input: ViewCamera.Input) {
        camera.receive(input)
        requestFrame()
    }

    /// Hands over what a key or a command asks of the camera.
    private func command(_ input: ViewCamera.Input) {
        commanded = true
        receive(input)
    }

    /// The panel nearest the centre of the view as `camera` shows it; nil on an empty board.
    func place(at camera: Camera) -> PanelPlace? {
        guard let position = cells.position(nearest: camera.scenePoint(at: viewport.center, in: viewport)) else { return nil }
        return PanelPlace(
            label: layout.placements[position].panel.label, position: position, total: layout.placements.count)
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

    /// Whether Zoom In and Zoom Out change the scale the view comes to rest at: neither does on an empty board, nor at
    /// the limit that way.
    var zoomsIn: Bool { zooms(by: Self.zoomStep) }
    var zoomsOut: Bool { zooms(by: 1 / Self.zoomStep) }

    private func zooms(by factor: Double) -> Bool {
        let (scale, limits) = (camera.target.scale, ZoomLimits(fitting: layout.bounds, in: viewport))
        return !layout.placements.isEmpty && limits.scale(zooming: scale, by: factor) != scale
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

    /// The arrow keys flip to the next cell left, right, up or down.
    override func keyDown(with event: NSEvent) {
        let directions: [NSEvent.SpecialKey: FlipDirection] = [.leftArrow: .left, .rightArrow: .right, .upArrow: .up, .downArrow: .down]
        guard let key = event.specialKey, let direction = directions[key],
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        else {
            super.keyDown(with: event)
            return
        }
        command(.flip(direction))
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
        fitIfReady()
        requestFrame()
    }

    // MARK: Drawing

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

    /// Encodes the board as `camera` shows it into a command buffer, for a frame that reaches the screen at
    /// `time`, after the texture uploads `uploadBudget` admits, its marks planned at `markLevel` with the
    /// tiles `startCamera` needs and those `glideTarget`, where a glide takes the camera, needs.
    /// Returns the plan for the frame's marks and the tiles of marks it drew, each as the encoder took
    /// it: those whose square covers at least one device pixel.
    private func encode(
        to drawable: any CAMetalDrawable, camera: Camera, time: MediaTime, uploadBudget: UploadBudget, markLevel: MarkLevel,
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
        func setRect(_ rect: SceneRect) {
            let clip = projection.clipRect(of: rect, in: viewport)
            var corners = SIMD4<Float>(clip.left, clip.top, clip.right, clip.bottom)
            encoder.setVertexBytes(&corners, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
        }
        func drawTexture(_ texture: any MTLTexture, in rect: SceneRect, sampler: any MTLSamplerState, opacity: Double) {
            use(gpu.texturePipeline)
            setRect(rect)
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

        let reducedSampler = gpu.sampler(.trilinear)
        func drawImage(_ texture: any MTLTexture, level: ImageLevel, of placement: BoardLayout.Placement) {
            // A texture at the image's own size samples as the camera's scale calls for, nearest at a
            // whole-number scale; a reduced one is not at the camera's scale, so it filters.
            let size = placement.panel.size
            let wholeImage = texture.width == size.width && texture.height == size.height
            let opacity = benchWindow == nil ? fades.opacity(of: placement.panel.id, at: time, duration: Self.fadeDuration) : 1
            if opacity < 1 { drawPlaceholder(failed: false, of: placement) }
            drawTexture(texture, in: placement.imageFrame, sampler: wholeImage ? imageSampler : reducedSampler, opacity: opacity)
            content.drawn += 1
            if level >= ImageLevel.needed(for: size, scale: camera.scale) {
                content.sharp += 1
            }
        }

        for inView in projection.placementsInView(of: layout, in: viewport) {
            let placement = inView.placement
            if inView.imageInView {
                content.visible += 1
                if let detail = textures.detail(placement.panel.image) {
                    drawImage(detail.texture, level: detail.level, of: placement)
                } else {
                    switch textures.texture(.image(placement.panel.image)) {
                    case .ready(let thumbnail):
                        drawImage(thumbnail, level: .thumbnail, of: placement)
                    case .failed:
                        drawPlaceholder(failed: true, of: placement)
                    case .loading, .made, nil:
                        drawPlaceholder(failed: false, of: placement)
                    }
                }
            }
            if let key = placement.labelKey {
                content.labelsVisible += 1
                if case .ready(let coverage) = textures.texture(key) {
                    // The coverage texture is as wide as the text, from the band's left edge.
                    let band = placement.labelFrame
                    use(gpu.labelPipeline)
                    setRect(SceneRect(x: band.origin.x, y: band.origin.y, width: Double(coverage.width), height: band.size.height))
                    encoder.setFragmentTexture(coverage, index: 0)
                    encoder.setFragmentSamplerState(imageSampler, index: 0)
                    var colors = Self.labelColors
                    encoder.setFragmentBytes(&colors, length: MemoryLayout<SIMD4<Float>>.stride * colors.count, index: 0)
                    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                    content.labelsDrawn += 1
                }
            }
        }

        // Each cell draws its tiles' bitmaps cut to its square, so no cell blends two tiles.
        let markSampler = gpu.sampler(.bilinear)
        var markDraws: [EncodedMarkDraw<ObjectIdentifier>] = []
        for draw in markPlan.draws {
            // Squares that share an edge share its pixel, so neighbouring tiles neither overlap nor
            // leave a gap.
            let pixels = projection.devicePixels(of: draw.square, width: drawable.texture.width, height: drawable.texture.height)
            guard !pixels.isEmpty else { continue }
            // The encoder takes its scissor, rectangle and texture from the record bench mode checks.
            let texture = draw.texture
            let encoded = EncodedMarkDraw(
                key: draw.key, square: draw.square, bitmap: draw.bitmap, scissor: pixels, texture: ObjectIdentifier(texture))
            encoder.setScissorRect(MTLScissorRect(
                x: encoded.scissor.left, y: encoded.scissor.top, width: encoded.scissor.right - encoded.scissor.left,
                height: encoded.scissor.bottom - encoded.scissor.top))
            use(gpu.markPipeline)
            setRect(encoded.bitmap)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentSamplerState(markSampler, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            markDraws.append(encoded)
        }
        encoder.endEncoding()
        return (commandBuffer, content, markPlan, markDraws)
    }
}

extension CanvasView: NSMenuItemValidation {
    /// Actual Size and Zoom to Fit act on any board, the other View commands where there is a panel to go to or to
    /// zoom on.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(previousPanel(_:)): place(at: camera.target)?.hasPrevious ?? false
        case #selector(nextPanel(_:)): place(at: camera.target)?.hasNext ?? false
        case #selector(zoomIn(_:)): zoomsIn
        case #selector(zoomOut(_:)): zoomsOut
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
        let drawn = camera.frame(at: presented, in: viewport, bounds: layout.bounds, cells: cells)
        let gliding = camera.isGliding(at: presented)
        // A glide moves the camera without a gesture, as after a wheel notch.
        let active = moving || gliding
        // Asked for where the camera comes to rest, so a glide's decodes start with it. Bench b holds
        // every decode back until its path starts.
        if heldSnapshot == nil {
            textures.need(detailNeeds.at(camera.target, in: viewport))
        }
        let uploadTime = active ? Self.uploadTimeWhileMoving : Self.uploadTimeAtRest
        let markLevel = benchWindow.flatMap { bench?.markLevel(window: $0, active: active) } ?? .full
        let startCamera = benchWindow.flatMap { bench?.startCamera(window: $0, layout: layout, viewport: viewport) }
        let (commandBuffer, content, markPlan, markDraws) = encode(
            to: update.drawable, camera: drawn, time: presented, uploadBudget: UploadBudget(milliseconds: uploadTime),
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
        // A level waiting for released textures' bytes asks again each frame until the GPU gives them back.
        if !frameRequested && !gliding && !fades.isRunning(at: presented) && !textures.hasPendingUploads
            && !textures.waitsForRoom && !marks.hasPendingUploads {
            link.isPaused = true
            linkWasPaused = true
            signposter.emitEvent("link paused", "\(encodeEnd)")
        }
    }
}
