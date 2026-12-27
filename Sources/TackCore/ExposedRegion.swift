import struct Foundation.IndexSet

/// The part of an image or label band left uncovered by the pictures above it.
public enum ExposedRegion: Equatable, Sendable {
    case hidden
    case whole(SceneRect)
    case pieces([SceneRect])

    public var isHidden: Bool { self == .hidden }
    public var isWhole: Bool {
        if case .whole = self { return true }
        return false
    }

    /// Disjoint rectangles in sheet pixels. Left and top edges belong to the rectangle.
    public var rectangles: [SceneRect] {
        switch self {
        case .hidden: []
        case .whole(let rect): [rect]
        case .pieces(let parts): parts
        }
    }

    private func matches(_ accepts: (SceneRect) -> Bool) -> Bool {
        switch self {
        case .hidden: false
        case .whole(let rect): accepts(rect)
        case .pieces(let parts): parts.contains(where: accepts)
        }
    }

    public func contains(_ point: ScenePoint) -> Bool {
        matches { point.x >= $0.minX && point.x < $0.maxX && point.y >= $0.minY && point.y < $0.maxY }
    }

    /// As `contains`, with the right and bottom edges too: a mark can end on them.
    public func touches(_ point: ScenePoint) -> Bool {
        matches { point.x >= $0.minX && point.x <= $0.maxX && point.y >= $0.minY && point.y <= $0.maxY }
    }

    /// Touching an edge alone selects nothing.
    public func intersects(_ rect: SceneRect) -> Bool {
        matches { max(rect.minX, $0.minX) < min(rect.maxX, $0.maxX) && max(rect.minY, $0.minY) < min(rect.maxY, $0.maxY) }
    }

    public struct Picture: Equatable, Sendable {
        public let image: ExposedRegion
        public let band: ExposedRegion
    }

    /// Each ID occurs once, in paint order, back to front. Blank bands cover just as much as labelled ones.
    public static func visible(in frames: [SheetFrames.Frame]) -> [PanelID: Picture] {
        if separateRows(frames) || disjoint(frames) {
            return Dictionary(uniqueKeysWithValues: frames.lazy.map {
                ($0.id, Picture(image: .whole($0.imageFrame), band: $0.labelFrame.size.height > 0 ? .whole($0.labelFrame) : .hidden))
            })
        }

        // Between consecutive edges the same picture owns every point of an open span.
        let xs = Set(frames.flatMap { [$0.imageFrame.minX, $0.imageFrame.maxX] }).sorted()
        let ys = Set(frames.flatMap { [$0.labelFrame.minY, $0.imageFrame.minY, $0.imageFrame.maxY] }).sorted()
        let index = Dictionary(uniqueKeysWithValues: xs.enumerated().map { ($0.element, $0.offset) })
        let spans = frames.map { index[$0.imageFrame.minX]! ..< index[$0.imageFrame.maxX]! }
        var images = Array(repeating: Parts(), count: frames.count)
        var bands = Array(repeating: Parts(), count: frames.count)
        for (top, bottom) in zip(ys, ys.dropFirst()) {
            var strip = Strip(next: Array(xs.indices))
            for i in frames.indices.reversed() {
                let frame = frames[i]
                guard frame.labelFrame.minY <= top, top < frame.imageFrame.maxY else { continue }
                strip.take(spans[i]) { start, end in
                    let rect = SceneRect(x: xs[start], y: top, width: xs[end] - xs[start], height: bottom - top)
                    if top < frame.imageFrame.minY { bands[i].add(rect) }
                    else { images[i].add(rect) }
                }
                if strip.opening(0) == xs.count - 1 { break }
            }
        }
        var result: [PanelID: Picture] = [:]
        for (i, frame) in frames.enumerated() {
            result[frame.id] = Picture(image: images[i].region(of: frame.imageFrame), band: bands[i].region(of: frame.labelFrame))
        }
        return result
    }

    /// A grid in reading order needs only the right edge in this row and the lowest edge so far.
    private static func separateRows(_ frames: [SheetFrames.Frame]) -> Bool {
        var top = 0.0, right = 0.0, bottom = 0.0
        for frame in frames {
            let y = frame.labelFrame.minY
            if y >= bottom {
                top = y
            } else if y != top || frame.imageFrame.minX < right {
                return false
            }
            right = frame.imageFrame.maxX
            bottom = max(bottom, frame.imageFrame.maxY)
        }
        return true
    }

    /// Off the grid, the occupied columns at each top edge suffice until the first overlap.
    private static func disjoint(_ frames: [SheetFrames.Frame]) -> Bool {
        let bottoms = frames.sorted { $0.imageFrame.maxY < $1.imageFrame.maxY }
        var ended = 0
        var occupied = IndexSet()
        func columns(_ frame: SheetFrames.Frame) -> Range<Int> {
            Int(frame.imageFrame.minX)..<Int(frame.imageFrame.maxX)
        }
        for frame in frames.sorted(by: { $0.labelFrame.minY < $1.labelFrame.minY }) {
            while ended < bottoms.count && bottoms[ended].imageFrame.maxY <= frame.labelFrame.minY {
                occupied.remove(integersIn: columns(bottoms[ended]))
                ended += 1
            }
            let span = columns(frame)
            if occupied.intersects(integersIn: span) { return false }
            occupied.insert(integersIn: span)
        }
        return true
    }

    private struct Parts {
        var rectangles: [SceneRect] = []

        mutating func add(_ rect: SceneRect) {
            if let last = rectangles.last, last.maxY == rect.minY, last.minX == rect.minX, last.maxX == rect.maxX {
                rectangles[rectangles.count - 1].size.height = rect.maxY - last.minY
            } else {
                rectangles.append(rect)
            }
        }

        func region(of frame: SceneRect) -> ExposedRegion {
            if rectangles.isEmpty { return .hidden }
            if rectangles.count == 1, rectangles[0] == frame { return .whole(frame) }
            return .pieces(rectangles)
        }
    }

    /// Each covered span points ahead to the next possible opening. The last edge ends the search.
    private struct Strip {
        var next: [Int]

        mutating func opening(_ start: Int) -> Int {
            var i = start
            while next[i] != i {
                next[i] = next[next[i]]
                i = next[i]
            }
            return i
        }

        mutating func take(_ range: Range<Int>, draw: (Int, Int) -> Void) {
            var i = opening(range.lowerBound)
            let after = opening(range.upperBound)
            while i < range.upperBound {
                let start = i
                repeat {
                    next[i] = after
                    i += 1
                } while i < range.upperBound && next[i] == i
                draw(start, i)
                i = opening(i)
            }
        }
    }
}
