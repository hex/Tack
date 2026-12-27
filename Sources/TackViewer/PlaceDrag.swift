import TackCore

/// A picture as displayed, including its round's band. All edges are whole sheet pixels.
public struct PictureFrame: Sendable {
    public let id: PanelID
    public let origin: SheetPosition
    public let image: SheetSize
    public let band: Int
    public let placed: Bool

    public init(id: PanelID, x: Int, y: Int, width: Int, height: Int, band: Int, placed: Bool) throws(SheetPosition.Refusal) {
        guard let size = SheetSize(width: width, height: height) else { throw .size }
        origin = try SheetPosition(x: x, y: y, image: size, band: band)
        self.id = id
        image = size
        self.band = band
        self.placed = placed
    }

    public enum Edge: Sendable {
        case left, right, top, bottom
    }

    public func edge(_ edge: Edge) -> Int {
        switch edge {
        case .left: origin.x
        case .right: origin.x + image.width
        case .top: origin.y + band
        case .bottom: origin.y + band + image.height
        }
    }

    func position(dx: Int, dy: Int) throws(SheetPosition.Refusal) -> SheetPosition {
        // Both the origin and the shift are bounded by the 53-bit sheet limit.
        try SheetPosition(x: origin.x + dx, y: origin.y + dy, image: image, band: band)
    }
}

/// One selection frozen at the press. Every preview starts from these same origins.
public struct PlaceDrag: Sendable {
    public struct Guide: Equatable, Sendable {
        public let moving: PanelID
        public let movingEdge: PictureFrame.Edge
        public let target: PanelID
        public let targetEdge: PictureFrame.Edge
        public let coordinate: Int
    }

    public struct Move: Sendable {
        public let positions: [PanelID: SheetPosition]
        /// The matched edges for movement along X and Y respectively.
        public let horizontal: Guide?
        public let vertical: Guide?
    }

    private let pictures: [PictureFrame]
    private let lead: PictureFrame
    private let horizontal: Axis
    private let vertical: Axis

    /// Both lists are in reading order. Only visible images outside the selection can attract a moving edge, and those `pushed` down by
    /// what moves attract the left and right ones alone.
    public init?(_ pictures: [PictureFrame], lead: PanelID, visible: [PictureFrame] = [], pushed: Set<PanelID> = []) {
        guard let first = pictures.first(where: { $0.id == lead }) else { return nil }
        let selected = Set(pictures.map(\.id))
        let targets = visible.filter { !selected.contains($0.id) }
        self.pictures = pictures
        self.lead = first
        horizontal = Axis(pictures, targets, from: .left, to: .right)
        vertical = Axis(pictures, targets.filter { !pushed.contains($0.id) }, from: .top, to: .bottom)
    }

    /// The lead's typed band origin moves the whole selection, which does not slide along the edge of the sheet as with a drag.
    public func move(x: Int, y: Int) throws(SheetPosition.Refusal) -> Move {
        guard range(on: .x).contains(x) else { throw refusal(on: .x) }
        guard range(on: .y).contains(y) else { throw refusal(on: .y) }
        return try move(dx: x - lead.origin.x, dy: y - lead.origin.y, tolerance: nil)
    }

    /// Where on `axis` the lead can lie with every picture of the selection on the sheet.
    private func range(on axis: SheetPosition.Axis) -> ClosedRange<Int> {
        let (origin, room) = axis == .x ? (lead.origin.x, horizontal) : (lead.origin.y, vertical)
        return origin + room.minimum...origin + room.maximum
    }

    /// Says where the lead can lie on `axis`.
    func refusal(on axis: SheetPosition.Axis) -> SheetPosition.Refusal {
        let range = range(on: axis)
        return .origin(axis, minimum: range.lowerBound, maximum: range.upperBound)
    }

    /// The signed displacement rounds once, halves away from zero. Pass view points per sheet pixel only with Option down.
    public func move(by delta: SceneVector, viewPointsPerPixel zoom: Double? = nil) throws(SheetPosition.Refusal) -> Move {
        let tolerance = zoom.flatMap { $0.isFinite && $0 > 0 ? 6.0 / $0 : nil }
        guard let dx = horizontal.step(delta.dx) else { throw refusal(on: .x) }
        guard let dy = vertical.step(delta.dy) else { throw refusal(on: .y) }
        return try move(dx: dx, dy: dy, tolerance: tolerance)
    }

    private func move(dx: Int, dy: Int, tolerance: Double?) throws(SheetPosition.Refusal) -> Move {
        guard dx != 0 || dy != 0 else { return Move(positions: [:], horizontal: nil, vertical: nil) }
        let x = horizontal.match(dx, tolerance: tolerance)
        let y = vertical.match(dy, tolerance: tolerance)
        guard x.step <= horizontal.maximum else { throw refusal(on: .x) }
        guard y.step <= vertical.maximum else { throw refusal(on: .y) }
        var positions: [PanelID: SheetPosition] = [:]
        if x.step != 0 || y.step != 0 {
            for picture in pictures {
                positions[picture.id] = try picture.position(dx: x.step, dy: y.step)
            }
        }
        return Move(positions: positions, horizontal: x.guide, vertical: y.guide)
    }

    private struct Axis: Sendable {
        struct Side: Sendable {
            let id: PanelID
            let edge: PictureFrame.Edge
            let coordinate: Int
            let order: Int
        }

        let minimum: Int
        let maximum: Int
        let moving: [Side]
        let fixed: [Side]

        init(_ pictures: [PictureFrame], _ targets: [PictureFrame], from start: PictureFrame.Edge, to end: PictureFrame.Edge) {
            func sides(_ frames: [PictureFrame]) -> [Side] {
                var result: [Side] = []
                for frame in frames {
                    for edge in [start, end] {
                        result.append(Side(id: frame.id, edge: edge, coordinate: frame.edge(edge), order: result.count))
                    }
                }
                return result.sorted { $0.coordinate < $1.coordinate }
            }
            minimum = -(pictures.map { start == .left ? $0.origin.x : $0.origin.y }.min() ?? 0)
            maximum = SheetSize.maxSide - (pictures.map { $0.edge(end) }.max() ?? 0)
            moving = sides(pictures)
            fixed = sides(targets)
        }

        /// Nil when `delta` goes beyond every sheet.
        func step(_ delta: Double) -> Int? {
            guard delta.isFinite,
                  let step = Int(exactly: max(Double(minimum), delta.rounded(.toNearestOrAwayFromZero))),
                  step <= SheetSize.maxSide else { return nil }
            return step
        }

        /// Walk both sorted lists once. Equal distances favour the first target, then the first mover.
        func match(_ delta: Int, tolerance: Double?) -> (step: Int, guide: Guide?) {
            let held = max(minimum, delta)
            guard let tolerance, !fixed.isEmpty else { return (held, nil) }
            var best: (distance: Int, target: Int, mover: Int)?
            var answer: (Int, Guide?) = (held, nil)
            var i = 0, j = 0
            while i < moving.count && j < fixed.count {
                let a = moving[i], b = fixed[j]
                let step = b.coordinate - a.coordinate
                let distance = abs(step - held)
                let rank = (distance, b.order, a.order)
                if Double(distance) <= tolerance && (best == nil || rank < best!) {
                    best = rank
                    let guide = Guide(moving: a.id, movingEdge: a.edge, target: b.id, targetEdge: b.edge, coordinate: b.coordinate)
                    answer = (max(minimum, step), step < minimum ? nil : guide)
                }
                if step > held { i += 1 } else { j += 1 }
            }
            return answer
        }
    }
}
