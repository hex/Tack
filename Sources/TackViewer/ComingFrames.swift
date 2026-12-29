import TackCore

/// The frame of a board that is on the screen, and those that were drawn after it and are not there yet. A frame is on the screen some
/// refreshes after it was drawn, and what lies over the board, which Core Animation shows, at the next one. So that both stay in step,
/// what lies over the board shows for that long where the frame on the screen has it.
public struct ComingFrames: Sendable {
    /// How what lies at a point of the last frame shows until `end`: `scale` times as far from the upper left of the view, and moved by
    /// `x` and `y` points from there.
    public struct Step: Hashable, Sendable {
        public let end: MediaTime
        public let scale: Double
        public let x: Double
        public let y: Double

        public init(end: MediaTime, scale: Double, x: Double, y: Double) {
            self.end = end
            self.scale = scale
            self.x = x
            self.y = y
        }

        var isInPlace: Bool { scale == 1 && x == 0 && y == 0 }
    }

    private var sheet: SheetID?
    /// The first is on the screen.
    private var frames: [(board: DrawnBoard, time: MediaTime)] = []

    public init() {}

    /// `board` was drawn at `now` as the frame of `sheet` that is on the screen at `time`.
    public mutating func add(_ board: DrawnBoard, of sheet: SheetID, at time: MediaTime, now: MediaTime) {
        // What was on another sheet tells nothing about this one.
        if sheet != self.sheet { frames = [] }
        self.sheet = sheet
        frames.append((board, time))
        while frames.count > 1, frames[1].time.seconds <= now.seconds { frames.removeFirst() }
    }

    /// The layouts of the sheet that the frames before the last one have it in, each with the time until which it is on the screen, the
    /// first one first. None while the pictures lie where the last frame has them.
    public var layouts: [(end: MediaTime, layout: BoardLayout)] {
        guard let last = frames.last?.board.layout else { return [] }
        var layouts = zip(frames, frames.dropFirst()).map { (end: $1.time, layout: $0.board.layout) }
        while layouts.last?.layout.sharesGeometry(with: last) == true { layouts.removeLast() }
        return layouts
    }

    /// The steps by which what lies over the board gets to where the last frame has it, the first one first. None when it is there.
    public var steps: [Step] {
        guard let last = frames.last?.board.projectionInPoints else { return [] }
        var steps = zip(frames, frames.dropFirst()).map { frame, next in
            let shown = frame.board.projectionInPoints
            let scale = shown.scale / last.scale
            return Step(end: next.time, scale: scale, x: shown.x - scale * last.x, y: shown.y - scale * last.y)
        }
        while steps.last?.isInPlace == true { steps.removeLast() }
        return steps
    }
}

extension DrawnBoard {
    /// Where the frame has the board, in points of the view: two frames can be of displays with different backing scales.
    fileprivate var projectionInPoints: (scale: Double, x: Double, y: Double) {
        let pixels = viewport.backingScale
        return (projection.scale / pixels, projection.offset.x / pixels, projection.offset.y / pixels)
    }
}
