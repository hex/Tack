import TackCore
import TackViewer

/// One tile of marks as a frame gave it to the GPU: the values its encoder took.
public struct EncodedMarkDraw<TextureID: Hashable & Sendable>: Sendable {
    public var key: MarkTileKey
    /// The scene square the tile stands for in the frame.
    public var square: SceneRect
    /// The scene rectangle the tile's bitmap was drawn over, gutter included.
    public var bitmap: SceneRect
    /// The pixels of the drawable the draw was cut to.
    public var scissor: DevicePixelRect
    /// The texture bound for the draw.
    public var texture: TextureID

    public init(key: MarkTileKey, square: SceneRect, bitmap: SceneRect, scissor: DevicePixelRect, texture: TextureID) {
        self.key = key
        self.square = square
        self.bitmap = bitmap
        self.scissor = scissor
        self.texture = texture
    }
}

/// What one frame of window 1 encoded of its marks.
public struct EncodedMarks<TextureID: Hashable & Sendable> {
    /// The camera the frame drew.
    public var camera: Camera
    /// How sharp the frame asked its tiles to be.
    public var level: MarkLevel
    /// The generation the frame displayed, with its revision; nil when it displayed none.
    public var displayed: (generation: Int, revision: Revision)?
    /// The tiles drawn, in the order drawn: those cut to at least one pixel.
    public var draws: [EncodedMarkDraw<TextureID>]
    /// Whether the frame is the path's first.
    public var isFirst: Bool

    public init(
        camera: Camera, level: MarkLevel, displayed: (generation: Int, revision: Revision)?, draws: [EncodedMarkDraw<TextureID>],
        isFirst: Bool
    ) {
        self.camera = camera
        self.level = level
        self.displayed = displayed
        self.draws = draws
        self.isFirst = isFirst
    }
}

/// What the log keeps of a frame's marks, and why the frame makes its run one that cannot count: nil
/// when everything it encoded is what the certified marks call for.
public struct VerifiedMarks: Sendable {
    public let overlay: OverlayFrame
    public let fault: String?
}

extension MarkStartCertificate {
    /// Checks what a frame of the path or its tail encoded of its marks against the marks certified,
    /// and gives what the log keeps of it. Nothing expected comes from the frame's own plan: the cells
    /// it needs are worked out again from the camera it drew, its level, the certified view and
    /// `board`, the board's bounds. Each tile drawn must be of the generation certified, its bitmap
    /// where its cell and scale place it, its cell holding the square drawn, that square one a needed
    /// cell asks of it, its texture the one `ready` gives for its key, and its scissor, within the
    /// board's pixels, the pixels its square on the board in view projects to in the certified view.
    /// The displayed set must be the one certified, and the path's first frame must draw the camera
    /// certified. The fault is the first of these that fails; a region is kept for every tile cut to a
    /// pixel of the board all the same.
    public func verify<TextureID>(
        _ frame: EncodedMarks<TextureID>, board: SceneBox, ready: (MarkTileKey) -> TextureID?
    ) -> VerifiedMarks {
        var faults: [String] = []
        let projection = Projection(camera: frame.camera)
        if frame.isFirst {
            let drawnCamera = projection
            let certifiedCamera = Projection(camera: camera)
            let matches = drawnCamera == certifiedCamera
            if !matches {
                faults.append(
                    "the path's first frame drew its camera at \(describe(drawnCamera)), not \(describe(certifiedCamera)) "
                        + "as when its marks were ready")
            }
        }
        if let displayed = frame.displayed, displayed.generation != generation || displayed.revision != revision {
            faults.append(
                "window 1 displayed marks of generation \(displayed.generation) at revision \(displayed.revision), "
                    + "not generation \(generation) at revision \(revision), whose tiles were ready")
        }
        let width = Int(viewport.deviceWidth.rounded())
        let height = Int(viewport.deviceHeight.rounded())
        func pixels(of box: SceneBox) -> DevicePixelRect? {
            let rect = projection.devicePixels(
                minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY, width: width, height: height)
            return rect.isEmpty ? nil : rect
        }
        let boardInView = SceneBox(projection.visibleRect(in: viewport)).intersection(board)
        let boardPixels = boardInView.flatMap(pixels)
        let full = MarkScale(covering: frame.camera.scale)
        let scale = frame.level == .coarse ? full.halved : full
        let bounds = SceneRect(x: board.minX, y: board.minY, width: board.maxX - board.minX, height: board.maxY - board.minY)
        let cells = Set(MarkCell.needed(for: bounds, camera: frame.camera, viewport: viewport, at: scale))
        var regions: [MarkRegion] = []
        for draw in frame.draws {
            let key = draw.key
            let tile = "the tile of cell \(key.cell.column),\(key.cell.row) at \(key.scale.value)x"
            let square = SceneBox(draw.square)
            let interior = SceneBox(key.cell.square(at: key.scale))
            let placed = key.cell.bitmap(at: key.scale)
            if key.generation != generation {
                faults.append("\(tile) is of generation \(key.generation), and the path's marks are generation \(generation)")
            } else if draw.bitmap != placed {
                faults.append(
                    "\(tile) was drawn over \(SceneBox(draw.bitmap)), not \(SceneBox(placed)) where its cell and scale place its bitmap")
            } else if !interior.contains(square) {
                faults.append("\(tile) draws \(square), which its cell, \(interior), does not hold")
            } else if !Self.asks(cells, at: scale, for: draw) {
                faults.append("\(tile) draws \(square), which no cell the frame needs at \(scale.value)x is drawn from")
            }
            let boundID = draw.texture
            if let readyID = ready(key) {
                let isReady = boundID == readyID
                if !isReady {
                    faults.append("\(tile) was drawn from a texture other than the one ready for it")
                }
            } else {
                faults.append("\(tile) was drawn though no texture is ready for it")
            }
            let onBoard = boardInView.flatMap { square.intersection($0) }
            let expectedScissor = onBoard.flatMap(pixels)
            let actualScissor = boardPixels.flatMap { Self.cut(draw.scissor, to: $0) }
            let cutAsProjected = actualScissor == expectedScissor
            if !cutAsProjected {
                faults.append(
                    "\(tile) was cut to pixels \(Self.describe(actualScissor)), not \(Self.describe(expectedScissor)) "
                        + "as its square on the board in view projects")
            }
            if let onBoard, actualScissor != nil {
                regions.append(MarkRegion(rect: onBoard, sourceScale: key.scale.value))
            }
        }
        let displayed: DisplayedRevision = frame.displayed.map { .revision($0.revision.value) } ?? .none
        return VerifiedMarks(
            overlay: OverlayFrame(displayedRevision: displayed, completion: .pending, regions: regions), fault: faults.first)
    }

    /// Whether a frame that needs `cells` at `scale` draws `draw`'s square from `draw`'s tile: a cell's
    /// own tile or a coarser one holding the cell, over the cell's square, or a tile one scale finer,
    /// over its own square inside a cell.
    private static func asks<TextureID>(_ cells: Set<MarkCell>, at scale: MarkScale, for draw: EncodedMarkDraw<TextureID>) -> Bool {
        let key = draw.key
        let shift = scale.exponent - key.scale.exponent
        if shift == -1 {
            // An arithmetic shift rounds down, so a cell left of or above the origin finds its holder too.
            return draw.square == key.cell.square(at: key.scale)
                && cells.contains(MarkCell(column: key.cell.column >> 1, row: key.cell.row >> 1))
        }
        guard shift >= 0 else { return false }
        return cells.contains { cell in
            draw.square == cell.square(at: scale) && MarkCell(column: cell.column >> shift, row: cell.row >> shift) == key.cell
        }
    }

    /// The pixels of `rect` inside `limit`; nil when there are none.
    private static func cut(_ rect: DevicePixelRect, to limit: DevicePixelRect) -> DevicePixelRect? {
        let cut = DevicePixelRect(
            left: max(rect.left, limit.left), top: max(rect.top, limit.top), right: min(rect.right, limit.right),
            bottom: min(rect.bottom, limit.bottom))
        return cut.isEmpty ? nil : cut
    }

    private static func describe(_ rect: DevicePixelRect?) -> String {
        rect.map { "(\($0.left), \($0.top))-(\($0.right), \($0.bottom))" } ?? "none"
    }

    private func describe(_ camera: Projection) -> String {
        // A negated zero offset prints as 0.
        let number = { (value: Double) in String(format: "%g", value == 0 ? 0 : value) }
        return "\(number(camera.scale))x from (\(number(camera.offset.x)), \(number(camera.offset.y)))"
    }
}

/// Joins what the presented and completed handlers of frames bring to the frames logged, by window and
/// update. A handler can run before its frame is logged: what it brought waits for the frame.
public struct FrameJoin: Sendable {
    private struct Frame: Hashable {
        var window: Int
        var update: Int
    }

    private struct Completion {
        var start: Double
        var end: Double
        var succeeded: Bool
    }

    private var presented: [Frame: Double] = [:]
    private var completed: [Frame: Completion] = [:]

    public init() {}

    /// Logs `frame`, with what its handlers brought before now.
    public mutating func record(_ frame: FrameRecord, in frames: inout [FrameRecord]) {
        frames.append(frame)
        let id = Frame(window: frame.window, update: frame.update)
        if let time = presented.removeValue(forKey: id) {
            frames[frames.count - 1].presented = time
        }
        if let completion = completed.removeValue(forKey: id) {
            Self.apply(completion, to: &frames[frames.count - 1])
        }
    }

    /// Takes when `update` of `window` reached the screen; 0 when it never did.
    public mutating func presented(window: Int, update: Int, at time: Double, in frames: inout [FrameRecord]) {
        guard let index = frames.lastIndex(where: { $0.window == window && $0.update == update }) else {
            presented[Frame(window: window, update: update)] = time
            return
        }
        frames[index].presented = time
    }

    /// Takes the GPU's times on `update` of `window` and whether it finished the frame: `succeeded`. A
    /// frame that logged its marks keeps a failure.
    public mutating func completed(
        window: Int, update: Int, start: Double, end: Double, succeeded: Bool, in frames: inout [FrameRecord]
    ) {
        let completion = Completion(start: start, end: end, succeeded: succeeded)
        guard let index = frames.lastIndex(where: { $0.window == window && $0.update == update }) else {
            let id = Frame(window: window, update: update)
            // Of two results for a frame not logged yet, a failure stays.
            if completed[id]?.succeeded != false {
                completed[id] = completion
            }
            return
        }
        Self.apply(completion, to: &frames[index])
    }

    private static func apply(_ completion: Completion, to frame: inout FrameRecord) {
        frame.gpuStart = completion.start
        frame.gpuEnd = completion.end
        if frame.overlay?.completion != .failed {
            frame.overlay?.completion = completion.succeeded ? .succeeded : .failed
        }
    }
}
