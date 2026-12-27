import TackCore

/// The scale a tile of marks is painted at, in bitmap pixels per scene pixel: a power of two, at most
/// `Camera.maximumScale`. Tiles of one scale cover scene squares of one size; each square of a scale
/// is four of the next one up.
public struct MarkScale: Hashable, Sendable {
    /// The scale is 2 to this power.
    public let exponent: Int

    /// The least power of two at or above `deviceScale`, a frame's device pixels per scene pixel, and at
    /// most `Camera.maximumScale`: exactly 2 gives 2, just above 2 gives 4, 0.4 gives 0.5.
    public init(covering deviceScale: Double) {
        precondition(deviceScale > 0 && deviceScale.isFinite, "a camera's scale is a positive number, got \(deviceScale)")
        // A number's binade is the power of two at or below it.
        let power = deviceScale == deviceScale.binade ? deviceScale : 2 * deviceScale.binade
        exponent = min(power, Camera.maximumScale).exponent
    }

    init(exponent: Int) {
        self.exponent = exponent
    }

    /// The scale one power of two below this one: a cell twice as wide.
    public var halved: MarkScale {
        MarkScale(exponent: exponent - 1)
    }

    public var value: Double {
        Double(sign: .plus, exponent: exponent, significand: 1)
    }
}

/// How sharp a frame asks the tiles of its marks to be.
public enum MarkLevel: Hashable, Sendable {
    /// At the scale the frame's camera needs.
    case full
    /// One scale below that, over a displayed set of marks that no new set waits to replace.
    case coarse
}

/// How far the tiles the path's first camera needs have come, in bench b and c.
public enum MarkStart: Equatable, Sendable {
    /// Some are not uploaded and ready yet, a newer set waits, or none is asked for.
    case waiting
    /// Every one is ready, of the generation accepted last and displayed.
    case ready(generation: Int, revision: Revision)
    /// The painter refused one, or the GPU failed to upload one, or a tile the set needs before it can
    /// be displayed: they cannot be made.
    case failed(TackError)
}

/// How a tile of marks is laid out: a square bitmap whose middle is its cell, with a gutter around the
/// cell that filtering reads at the cell's edges. Only the cell is ever drawn.
public enum MarkTile {
    /// The cell's side, in bitmap pixels.
    public static let interior = 480
    /// The bitmap pixels around the cell on each side.
    public static let gutter = 16
    /// The bitmap's side, in pixels.
    public static let side = interior + 2 * gutter
}

/// A square of the scene that one tile covers at one scale, counted in cells from the scene's origin.
public struct MarkCell: Hashable, Sendable {
    public let column: Int
    public let row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    /// The scene square the cell covers at `scale`: `MarkTile.interior` bitmap pixels across. A cell's
    /// side is a whole number times a power of two, so each edge is exact: the same number for the
    /// cells on both sides of it, at this scale and at finer ones.
    public func square(at scale: MarkScale) -> SceneRect {
        let length = Double(MarkTile.interior) / scale.value
        return SceneRect(x: Double(column) * length, y: Double(row) * length, width: length, height: length)
    }

    /// The scene square the cell's whole bitmap covers at `scale`, gutter included.
    public func bitmap(at scale: MarkScale) -> SceneRect {
        let square = square(at: scale)
        let gutter = Double(MarkTile.gutter) / scale.value
        return SceneRect(
            x: square.minX - gutter, y: square.minY - gutter,
            width: square.size.width + 2 * gutter, height: square.size.height + 2 * gutter)
    }

    /// The cells at `scale` that a frame drawn with `camera` in `viewport` needs of a board within
    /// `bounds`: those overlapping the part of it in view, nearest the view's centre first; of two as
    /// near, the one above, or left of, the other.
    public static func needed(for bounds: SceneRect, camera: Camera, viewport: Viewport, at scale: MarkScale) -> [MarkCell] {
        let visible = Projection(camera: camera).visibleRect(in: viewport)
        guard let region = intersection(visible, bounds) else { return [] }
        let centre = ScenePoint(x: visible.minX + visible.size.width / 2, y: visible.minY + visible.size.height / 2)
        return overlapping(region, at: scale).map { ($0, $0.square(at: scale).squaredDistance(to: centre)) }
            .sorted { ($0.1, $0.0.row, $0.0.column) < ($1.1, $1.0.row, $1.0.column) }
            .map(\.0)
    }

    /// The cells at `scale` that overlap `region`, a rectangle with an area. A cell that only touches
    /// its edge does not overlap it.
    static func overlapping(_ region: SceneRect, at scale: MarkScale) -> [MarkCell] {
        let length = Double(MarkTile.interior) / scale.value
        let columns = Int((region.minX / length).rounded(.down)) ..< Int((region.maxX / length).rounded(.up))
        let rows = Int((region.minY / length).rounded(.down)) ..< Int((region.maxY / length).rounded(.up))
        return rows.flatMap { row in columns.map { MarkCell(column: $0, row: row) } }
    }
}

/// One tile: a generation's marks in one cell at one scale. A generation belongs to one folder and one
/// layout, so the key names those too.
public struct MarkTileKey: Hashable, Sendable {
    public let generation: Int
    public let scale: MarkScale
    public let cell: MarkCell

    public init(generation: Int, scale: MarkScale, cell: MarkCell) {
        self.generation = generation
        self.scale = scale
        self.cell = cell
    }
}

/// What one tile is painted from: the arguments of `MarkPainter`, for the whole ordered mark list.
public struct MarkTileRequest: Sendable {
    public let key: MarkTileKey
    public let marks: [Mark]
    public let layout: BoardLayout
    /// The scene point at the bitmap's top-left corner, gutter included.
    public let origin: ScenePoint
    /// Bitmap pixels per scene pixel.
    public let scale: Double
    public let width: Int
    public let height: Int
    /// The numbers of the generations the window still paints tiles of, this tile's among them.
    public let live: Set<Int>
}

/// The marks of one accepted board, with the layout it was read with: every tile of it is painted from
/// these two together.
public struct MarkGeneration: Sendable {
    /// Counts up over a window's life: no two generations share one.
    public let number: Int
    public let revision: Revision
    public let marks: [Mark]
    public let layout: BoardLayout
}

/// What showing an accepted board asks of its canvas.
public enum ShowAction {
    /// Only the marks changed: the layout, the camera and every image and label request stay.
    case marksOnly
    /// Lay out the board as `BoardLayout` places it, fitting it in the view when `fit` is set, and load
    /// its images and labels.
    case layOut(BoardLayout, fit: Bool)
}

/// One tile a frame draws: its texture over the scene rectangle its bitmap covers, cut to `square`.
public struct MarkTileDraw<Texture> {
    public let key: MarkTileKey
    public let texture: Texture
    /// The scene rectangle the tile's whole bitmap covers, gutter included.
    public let bitmap: SceneRect
    /// The scene square of the bitmap the frame draws: the part of the view this tile stands for.
    public let square: SceneRect
}

/// What one frame draws of the marks, worked out from the camera that frame draws.
public struct MarkDrawPlan<Texture> {
    public let camera: Camera
    public let projection: Projection
    /// The scale the frame's tiles are painted at.
    public let scale: MarkScale
    /// The part of the board the frame shows; nil when it shows none.
    public let boardInView: SceneRect?
    /// The cells at `scale` the frame needs, nearest the view's centre first.
    public let cells: [MarkCell]
    /// The tiles the frame draws, none of them over another.
    public let draws: [MarkTileDraw<Texture>]
    /// The generation the tiles are of; nil when none is displayed.
    public let displayed: MarkGeneration?

    /// Whether every cell the frame needs draws its own tile, of the generation numbered `number`: none
    /// stands in with a coarser or finer one, and none is missing.
    public func drawsOwnTiles(of number: Int) -> Bool {
        cells.count == draws.count && zip(cells, draws).allSatisfy { cell, draw in
            draw.key == MarkTileKey(generation: number, scale: scale, cell: cell)
        }
    }
}

/// The marks one board's window shows. Each accepted board's marks become a generation, painted as
/// tiles off the main thread into `Pixels`, which a frame uploads as a `Texture`. A generation is
/// displayed once a frame holds every tile it needs of it; until then the one before it stays, unless
/// its folder or the sheet shown changed, or the board's panels moved and no frame has their ink go along,
/// which leaves no marks shown meanwhile.
///
/// As the camera moves, each cell a frame needs draws one tile: its own once ready, else the nearest
/// coarser tile of the displayed generation that holds it, else those of its four cells one scale
/// finer that are ready, else nothing. A tile is kept while a frame needs or draws it, while the view
/// the camera comes to rest at needs it, while it is painted and while a frame not yet completed
/// uploads it; past `capacity` tiles, the rest go, first those painted for a target the camera no
/// longer heads to that no frame has needed since, then the least recently needed, painted ones no
/// frame has uploaded and those of the pending generation too, and are painted again when a frame
/// needs them.
public struct MarkOverlay<Pixels, Texture> {
    private enum TileState {
        case preparing
        /// Painted, waiting for a frame to upload it.
        case staged(Pixels)
        /// In a frame not yet completed.
        case uploading(Texture)
        case ready(Texture)
        /// The painter refused the tile.
        case refused(TackError)
        /// The GPU did not finish the frame that uploaded the tile.
        case failed(TackError)
    }

    private struct Tile {
        var state: TileState
        /// The last frame that needed or drew it, counted by `frames`.
        var lastNeeded: Int
    }

    /// The sheet accepted last, its rounds, the folder they were read from, and their generation.
    private var accepted: (sheet: SheetID, rounds: [Round], folderID: FileID, generation: MarkGeneration)?
    /// The generation drawn now; nil before the first is ready, and after the panels move.
    public private(set) var displayed: MarkGeneration?
    /// The generation accepted last while its tiles are made; nil once it is displayed.
    public private(set) var pending: MarkGeneration?
    private var nextNumber = 0
    private var tiles: [MarkTileKey: Tile] = [:]
    /// Frames planned so far.
    private var frames = 0
    /// Tiles being painted, those of generations since dropped included.
    private var preparing = 0
    /// Those of them whose painting started for a target, whatever a later frame needs them for.
    private var preparingForTarget: Set<MarkTileKey> = []
    /// The tiles the last frame needs that no one has started, most wanted first.
    private var wanted: [MarkTileKey] = []
    /// The tiles the last frame needs, the pending generation's first, most wanted first.
    private var needed: [MarkTileKey] = []
    /// The tiles the start camera the last frame planned with needs, of the generation accepted last.
    private var startKeys: [MarkTileKey] = []
    /// The tiles the view needs where the last frame's camera comes to rest, of the generation accepted
    /// last, nearest that view's centre first.
    private var targetKeys: [MarkTileKey] = []
    /// Those of `targetKeys` that no one has started, most wanted first.
    private var wantedForTarget: [MarkTileKey] = []
    /// The tiles whose painting started for a target and that no frame has needed or drawn since.
    private var speculative: Set<MarkTileKey> = []

    public init() {}

    /// Takes `sheet` of `snapshot`'s board, the one the window shows now, which `BoardStatus` asks to fit when
    /// `fit` is set, and returns what its canvas must do: the sheet accepted last, from the same folder, with the same
    /// rounds, each label the same bytes, and as large, changes only the marks unless it is to be fitted. A sheet with no
    /// marks is displayed at once. What `hidden` has of them is not painted: something else shows in their places. With `movingInk`
    /// the marks displayed stay until the next ones are ready also when the panels of the sheet moved, for frames that draw them
    /// through `MovedInk`.
    public mutating func accept(
        _ sheet: BoardSheet, of snapshot: BoardSnapshot, fit: Bool, hiding hidden: Set<MarkID> = [], movingInk: Bool = false
    ) -> ShowAction {
        let action: ShowAction
        var layout = BoardLayout(sheet)
        let isAcceptedLast = accepted?.folderID == snapshot.folderID && accepted?.sheet == sheet.id
        if let accepted, isAcceptedLast, !fit, showTheSame(accepted.rounds, sheet.rounds),
           accepted.generation.layout.bounds == layout.bounds {
            action = .marksOnly
            layout = accepted.generation.layout
        } else {
            action = .layOut(layout, fit: fit)
        }
        let generation = MarkGeneration(
            number: nextNumber, revision: snapshot.board.revision, marks: hidden.isEmpty ? sheet.marks : sheet.marks.filter { !hidden.contains($0.id) },
            layout: layout)
        nextNumber += 1
        // Share the exposed pieces with painting and presses, including the first press before any tiles arrive.
        if layout.hasPictureEdits && !generation.marks.isEmpty { _ = layout.exposure }
        // Marks drawn for another folder or sheet are never drawn over this sheet, and those for panels since moved only with those.
        if let accepted, !isAcceptedLast || !movingInk && !placesMarksAlike(accepted.generation.layout, layout) {
            displayed = nil
            keepTiles(of: nil)
        }
        accepted = (sheet.id, sheet.rounds, snapshot.folderID, generation)
        // The start's and the target's tiles were the generation's before: the next frame asks for this one's.
        startKeys = []
        targetKeys = []
        wantedForTarget = []
        if generation.marks.isEmpty {
            display(generation)
        } else {
            pending = generation
            // The generation pending before is gone: what is still painted or uploaded for it is dropped.
            keepTiles(of: displayed?.number)
        }
        return action
    }

    /// Plans a frame drawn with `camera` in `viewport`, and wants the tiles it needs. The pending
    /// generation is displayed first when every tile the frame needs of it is uploaded. At `level`
    /// coarse the frame plans one scale below the one its camera needs, unless no generation is
    /// displayed or one is pending: a new set is made at the scale it shows at rest. Given `start`, the
    /// camera bench b and c jump to when their path starts, it also wants the tiles that camera needs
    /// at the scale it needs, of the generation accepted last, and keeps them; only the frame's own
    /// tiles decide when a pending generation is displayed and what the window reports. Given `target`,
    /// where the view's camera comes to rest, it wants the tiles that camera needs at the scale it
    /// needs, of the generation accepted last, after the others, and keeps them, under the same rule.
    public mutating func plan(
        camera: Camera, viewport: Viewport, level: MarkLevel = .full, start: Camera? = nil, target: Camera? = nil
    ) -> MarkDrawPlan<Texture> {
        frames += 1
        let projection = Projection(camera: camera)
        let full = MarkScale(covering: camera.scale)
        let scale = level == .coarse && displayed != nil && pending == nil ? full.halved : full
        let boardInView = accepted.flatMap { intersection(projection.visibleRect(in: viewport), $0.generation.layout.bounds) }
        let cells = accepted.map {
            MarkCell.needed(for: $0.generation.layout.bounds, camera: camera, viewport: viewport, at: scale)
        } ?? []
        func keys(of generation: MarkGeneration?) -> [MarkTileKey] {
            guard let generation, !generation.marks.isEmpty else { return [] }
            return cells.map { MarkTileKey(generation: generation.number, scale: scale, cell: $0) }
        }
        if let pending, keys(of: pending).allSatisfy({ texture(of: $0) != nil }) {
            display(pending)
        }
        let readyScales = displayed.map(readyExponents) ?? []
        let draws = keys(of: displayed).flatMap { sources(for: $0, readyScales: readyScales) }
        needed = keys(of: pending) + keys(of: displayed)
        if let start, let generation = accepted?.generation, !generation.marks.isEmpty {
            let startScale = MarkScale(covering: start.scale)
            startKeys = MarkCell.needed(for: generation.layout.bounds, camera: start, viewport: viewport, at: startScale)
                .map { MarkTileKey(generation: generation.number, scale: startScale, cell: $0) }
        } else {
            startKeys = []
        }
        if let target, let generation = accepted?.generation, !generation.marks.isEmpty {
            let targetScale = MarkScale(covering: target.scale)
            targetKeys = MarkCell.needed(for: generation.layout.bounds, camera: target, viewport: viewport, at: targetScale)
                .map { MarkTileKey(generation: generation.number, scale: targetScale, cell: $0) }
        } else {
            targetKeys = []
        }
        let live = Set(needed)
        wanted = (needed + startKeys.filter { !live.contains($0) }).filter { tiles[$0] == nil }
        let own = live.union(startKeys)
        wantedForTarget = targetKeys.filter { !own.contains($0) && tiles[$0] == nil }
        speculative.subtract(needed + draws.map(\.key))
        let kept = needed + draws.map(\.key) + startKeys + targetKeys
        for key in kept {
            tiles[key]?.lastNeeded = frames
        }
        evict(keeping: Set(kept), capacity: 2 * Self.mostCells(in: viewport))
        return MarkDrawPlan(
            camera: camera, projection: projection, scale: scale, boardInView: boardInView, cells: cells, draws: draws,
            displayed: displayed)
    }

    /// The most cells a frame of `viewport` can need: at a scale its tiles are painted at or below
    /// twice, a cell spans at least half its bitmap pixels across the view.
    private static func mostCells(in viewport: Viewport) -> Int {
        let span = Double(MarkTile.interior) / 2
        return (Int(viewport.deviceWidth / span) + 2) * (Int(viewport.deviceHeight / span) + 2)
    }

    /// The scales `generation` has a ready tile at, as powers of two, the finest first.
    private func readyExponents(of generation: MarkGeneration) -> [Int] {
        Set(tiles.compactMap { key, tile -> Int? in
            guard key.generation == generation.number, case .ready = tile.state else { return nil }
            return key.scale.exponent
        }).sorted(by: >)
    }

    /// What `key`'s cell draws: its own tile, the nearest coarser one holding it, or the finer ones
    /// inside it, all of `key`'s generation; none when none is ready. `readyScales` are the scales the
    /// generation has a ready tile at, the finest first.
    private func sources(for key: MarkTileKey, readyScales: [Int]) -> [MarkTileDraw<Texture>] {
        func draw(_ key: MarkTileKey, in square: SceneRect) -> MarkTileDraw<Texture>? {
            texture(of: key).map { MarkTileDraw(key: key, texture: $0, bitmap: key.cell.bitmap(at: key.scale), square: square) }
        }
        let square = key.cell.square(at: key.scale)
        if let own = draw(key, in: square) {
            return [own]
        }
        for exponent in readyScales where exponent < key.scale.exponent {
            let shift = key.scale.exponent - exponent
            // An arithmetic shift rounds down, so a cell left of or above the origin finds its holder too.
            let holder = MarkCell(column: key.cell.column >> shift, row: key.cell.row >> shift)
            if let coarser = draw(MarkTileKey(generation: key.generation, scale: MarkScale(exponent: exponent), cell: holder), in: square) {
                return [coarser]
            }
        }
        let finer = MarkScale(exponent: key.scale.exponent + 1)
        return [(0, 0), (1, 0), (0, 1), (1, 1)].compactMap { column, row in
            let cell = MarkCell(column: 2 * key.cell.column + column, row: 2 * key.cell.row + row)
            return draw(MarkTileKey(generation: key.generation, scale: finer, cell: cell), in: cell.square(at: finer))
        }
    }

    /// Drops tiles outside `kept` that wait for an upload or are ready, while more than `capacity`
    /// tiles hold pixels or a texture: first those painted for a target that no frame has needed or
    /// drawn since, then the rest, each group the least recently needed first. A tile being painted, or
    /// uploaded in a frame not yet completed, stays.
    private mutating func evict(keeping kept: Set<MarkTileKey>, capacity: Int) {
        let holding = tiles.filter { _, tile in
            switch tile.state {
            case .preparing, .staged, .uploading, .ready: true
            case .refused, .failed: false
            }
        }
        guard holding.count > capacity else { return }
        let spare = holding.filter { key, tile in
            switch tile.state {
            case .staged, .ready: !kept.contains(key)
            case .preparing, .uploading, .refused, .failed: false
            }
        }.sorted {
            let ahead = (speculative.contains($0.key), speculative.contains($1.key))
            return ahead.0 == ahead.1 ? $0.value.lastNeeded < $1.value.lastNeeded : ahead.0
        }
        for (key, _) in spare.prefix(holding.count - capacity) {
            tiles[key] = nil
            speculative.remove(key)
        }
    }

    /// The lanes the frame's own tiles and the start's hold at most while a target's tiles wait.
    private static var lanesInMotion: Int { 2 }

    /// Starts the tiles wanted most, while fewer than `limit` are being painted: the lanes a window
    /// has. While a target's tiles wait to start, the frame's own and the start's are painted on at most
    /// `lanesInMotion` of them and the target's on at most the rest, each counted by what its painting
    /// started for, so neither takes a lane of the other's. With none waiting, or once the last of them
    /// has started, the frame's own and the start's take every lane.
    public mutating func takeRequests(limit: Int) -> [MarkTileRequest] {
        var requests: [MarkTileRequest] = []
        func start(_ key: MarkTileKey) {
            tiles[key] = Tile(state: .preparing, lastNeeded: frames)
            preparing += 1
            requests.append(request(for: key))
        }
        func startOwn(onAtMost lanes: Int) {
            while preparing < limit, preparing - preparingForTarget.count < lanes, !wanted.isEmpty {
                start(wanted.removeFirst())
            }
        }
        let inMotion = min(Self.lanesInMotion, limit)
        startOwn(onAtMost: wantedForTarget.isEmpty ? limit : inMotion)
        while preparing < limit, preparingForTarget.count < limit - inMotion, !wantedForTarget.isEmpty {
            let key = wantedForTarget.removeFirst()
            preparingForTarget.insert(key)
            speculative.insert(key)
            start(key)
        }
        if wantedForTarget.isEmpty {
            startOwn(onAtMost: limit)
        }
        return requests
    }

    /// Takes what painting `key`'s tile gave. Returns whether the overlay keeps it.
    public mutating func prepared(_ key: MarkTileKey, _ result: Result<Pixels, TackError>) -> Bool {
        preparing -= 1
        preparingForTarget.remove(key)
        guard case .preparing? = tiles[key]?.state else { return false }
        switch result {
        case .success(let pixels): tiles[key]?.state = .staged(pixels)
        case .failure(let error): tiles[key]?.state = .refused(error)
        }
        return true
    }

    /// Why the window cannot draw marks the last frame needs, each reason once: the tiles the painter
    /// refused, then those the GPU failed to upload, each group with the pending generation's tiles
    /// ahead of the displayed one's. A refusal names a mark, so it comes ahead of any upload.
    public var problems: [TackError] {
        var refusals: [TackError] = []
        var failures: [TackError] = []
        for key in needed {
            switch tiles[key]?.state {
            case .refused(let error)?:
                if !refusals.contains(error) {
                    refusals.append(error)
                }
            case .failed(let error)?:
                if !failures.contains(error) {
                    failures.append(error)
                }
            case .preparing?, .staged?, .uploading?, .ready?, nil:
                break
            }
        }
        return refusals + failures
    }

    /// How far the tiles the start camera of the last frame planned needs have come: ready once each is
    /// uploaded and its generation, the one accepted last, is displayed. They cannot be made when the
    /// painter refused or the GPU failed one of them, or one of the tiles the last frame needs of that
    /// generation while it waits to be displayed: without those it never is. A failed tile of any other
    /// generation, or one no frame needs now, does not count.
    public var start: MarkStart {
        guard let generation = accepted?.generation, !startKeys.isEmpty else { return .waiting }
        let installationKeys = pending?.number == generation.number ? needed.filter { $0.generation == generation.number } : []
        for key in startKeys + installationKeys {
            switch tiles[key]?.state {
            case .refused(let error)?, .failed(let error)?: return .failed(error)
            case .preparing?, .staged?, .uploading?, .ready?, nil: break
            }
        }
        let ready = displayed?.number == generation.number && startKeys.allSatisfy { texture(of: $0) != nil }
        return ready ? .ready(generation: generation.number, revision: generation.revision) : .waiting
    }

    /// The number of the generation accepted last, which the marks of the sheet are drawn as; nil before the first.
    public var expected: Int? { accepted?.generation.number }

    /// Whether marks the last frame needs of that generation are still painted or uploaded. False once they all were, for a frame to
    /// draw them, and once they never are: before a generation is displayed, one tile that cannot be made keeps back all of it.
    public var isInkComing: Bool {
        guard let accepted else { return false }
        let own = needed.filter { $0.generation == accepted.generation.number }
        // No frame asked for its tiles yet.
        if own.isEmpty { return pending != nil }
        var isComing = false
        for key in own {
            switch tiles[key]?.state {
            case .refused?, .failed?: if pending != nil { return false }
            case .ready?: break
            case .preparing?, .staged?, .uploading?, nil: isComing = true
            }
        }
        return isComing
    }

    public var hasPendingUploads: Bool {
        tiles.values.contains { if case .staged = $0.state { true } else { false } }
    }

    /// Uploads the painted tiles while `admits` takes each: those the last frame needs first, then the
    /// start's, then those of the view its camera comes to rest at, then the rest. `texture` makes each
    /// one's texture in a frame. Returns the tiles that frame uploads.
    public mutating func upload(while admits: (Pixels) -> Bool, _ texture: (Pixels) -> Texture) -> [MarkTileKey] {
        let first = needed + startKeys + targetKeys
        let ahead = Set(first)
        let others = tiles.keys.filter { !ahead.contains($0) }.sorted {
            ($0.generation, $0.scale.exponent, $0.cell.row, $0.cell.column)
                < ($1.generation, $1.scale.exponent, $1.cell.row, $1.cell.column)
        }
        var uploaded: [MarkTileKey] = []
        for key in first + others {
            guard case .staged(let pixels)? = tiles[key]?.state else { continue }
            guard admits(pixels) else { break }
            tiles[key]?.state = .uploading(texture(pixels))
            uploaded.append(key)
        }
        return uploaded
    }

    /// Takes the end of the frame that uploaded `keys`: each is ready to draw, or, when the GPU did not
    /// finish it for `failure`, failed.
    public mutating func uploadsCompleted(_ keys: [MarkTileKey], failure: String?) {
        for key in keys {
            guard case .uploading(let texture)? = tiles[key]?.state else { continue }
            if let failure {
                let error = TackError.uploadFailed(texture: description(of: key), reason: failure)
                tiles[key]?.state = .failed(error)
            } else {
                tiles[key]?.state = .ready(texture)
            }
        }
    }

    /// Draws `generation` from now on, and drops every tile of the generations before it.
    private mutating func display(_ generation: MarkGeneration) {
        displayed = generation
        pending = nil
        keepTiles(of: generation.number)
    }

    /// Drops every tile of a generation other than the one numbered `number`, or every tile when it is
    /// nil: those made and those a frame wants, so none of them is painted or drawn later.
    private mutating func keepTiles(of number: Int?) {
        tiles = tiles.filter { $0.key.generation == number }
        wanted = wanted.filter { $0.generation == number }
        targetKeys = targetKeys.filter { $0.generation == number }
        wantedForTarget = wantedForTarget.filter { $0.generation == number }
        speculative = speculative.filter { $0.generation == number }
        needed = needed.filter { $0.generation == number }
    }

    private func texture(of key: MarkTileKey) -> Texture? {
        if case .ready(let texture)? = tiles[key]?.state { texture } else { nil }
    }

    /// The texture a frame may draw `key`'s tile from: the one uploaded for it in a frame the GPU
    /// finished. Nil for a tile not made, one being painted, one that waits for its upload and one
    /// whose upload has not completed.
    public func readyTexture(of key: MarkTileKey) -> Texture? {
        texture(of: key)
    }

    /// The numbers of the generations tiles are painted of: the pending one and the displayed one.
    public var liveGenerations: Set<Int> {
        Set([pending, displayed].compactMap { $0?.number })
    }

    private func generation(numbered number: Int) -> MarkGeneration {
        // Only the pending and displayed generations have tiles.
        [pending, displayed].compactMap { $0 }.first { $0.number == number }!
    }

    private func request(for key: MarkTileKey) -> MarkTileRequest {
        let generation = generation(numbered: key.generation)
        return MarkTileRequest(
            key: key, marks: generation.marks, layout: generation.layout, origin: key.cell.bitmap(at: key.scale).origin,
            scale: key.scale.value, width: MarkTile.side, height: MarkTile.side, live: liveGenerations)
    }

    /// The tile, for an error line.
    private func description(of key: MarkTileKey) -> String {
        "marks of revision \(generation(numbered: key.generation).revision), cell \(key.cell.column),\(key.cell.row) at \(key.scale.value)x"
    }
}

/// Whether `a` and `b` show the same panels, images and labels. A label counts as the same only byte for
/// byte: strings that compare equal can spell a letter with other code points, which a font may draw
/// otherwise.
func showTheSame(_ a: [Round], _ b: [Round]) -> Bool {
    a.elementsEqual(b) { $0.isExactly($1) }
}

/// Whether `a` and `b` look the same, their names aside: as large, with the same panels, images and labels under the same
/// marks. A note's text counts as the same only byte for byte, as a label does.
func showTheSame(_ a: BoardSheet, _ b: BoardSheet) -> Bool {
    showTheSame(a.rounds, b.rounds) && a.marks.elementsEqual(b.marks) { $0.isExactly($1) }
        && (a.minimumSize == b.minimumSize || BoardLayout(a).bounds == BoardLayout(b).bounds)
}

/// Whether the same native ink lands on the same visible pixels, including under blank bands.
func placesMarksAlike(_ a: BoardLayout, _ b: BoardLayout) -> Bool {
    if a.sharesGeometry(with: b) { return true }
    guard a.hasFrames(of: b), a.placements.elementsEqual(b.placements, by: { $0.liesAs($1) })
    else { return false }
    // With no free placements, reading order is paint order and each rectangle is whole.
    guard a.hasPictureEdits || b.hasPictureEdits else { return true }
    return a.paintOrder == b.paintOrder && a.exposure == b.exposure
}

/// Where `a` and `b` overlap; nil when they share no area.
private func intersection(_ a: SceneRect, _ b: SceneRect) -> SceneRect? {
    let minX = max(a.minX, b.minX)
    let minY = max(a.minY, b.minY)
    let maxX = min(a.maxX, b.maxX)
    let maxY = min(a.maxY, b.maxY)
    guard minX < maxX, minY < maxY else { return nil }
    return SceneRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}
