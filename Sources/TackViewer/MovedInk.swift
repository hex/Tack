import TackCore

/// Where a set of marks shows on a sheet laid out otherwise than it was painted for: what is on a picture goes with that, cut as it was
/// painted, and what is on the sheet stays. So the ink goes along with a picture that is moved, until it is painted where that lies.
/// Ink of the sheet that crosses a picture with ink of its own goes with that one.
public struct MovedInk: Sendable {
    /// A rectangle of the marks as they were painted, and where it shows.
    public struct Piece: Equatable, Sendable {
        public let painted: SceneRect
        public let shown: SceneRect

        /// Where `rect` of the marks as they were painted goes with this piece.
        public func place(of rect: SceneRect) -> SceneRect {
            let x = shown.size.width / painted.size.width, y = shown.size.height / painted.size.height
            return SceneRect(
                x: shown.minX + (rect.minX - painted.minX) * x, y: shown.minY + (rect.minY - painted.minY) * y,
                width: rect.size.width * x, height: rect.size.height * y)
        }

        /// The part of it that was painted in `square`; nil for none.
        public func cut(to square: SceneRect) -> Piece? {
            overlap(of: painted, square).map { Piece(painted: $0, shown: place(of: $0)) }
        }
    }

    /// The pictures with ink as they were painted, which every layout that this ink shows on goes by.
    private final class Painted: Sendable {
        let generation: Int
        let pictures: [PanelID: (before: BoardLayout.Placement, parts: [SceneRect])]
        /// The parts of the sheet with the ink of a picture. None overlaps another.
        let ofPictures: [SceneRect]

        init(_ painted: MarkGeneration) {
            generation = painted.number
            let inked = Set(painted.marks.compactMap(\.panel)), exposure = inked.isEmpty ? [:] : painted.layout.exposure
            var pictures: [PanelID: (before: BoardLayout.Placement, parts: [SceneRect])] = [:], ofPictures: [SceneRect] = []
            let placements = painted.layout.placements
            for before in inked.compactMap(placements.number).sorted().map({ placements[$0] }) {
                guard let parts = exposure[before.panel.id]?.image.rectangles else { continue }
                pictures[before.panel.id] = (before, parts)
                ofPictures += parts
            }
            (self.pictures, self.ofPictures) = (pictures, ofPictures)
        }
    }

    private let painted: Painted
    private let layout: BoardLayout

    /// Nil when `painted` shows on `layout` as it was painted. `last` is the same ink on another layout, or that of a set before.
    public init?(of painted: MarkGeneration, on layout: BoardLayout, after last: MovedInk? = nil) {
        guard !placesMarksAlike(painted.layout, layout) else { return nil }
        self.painted = if let last, last.painted.generation == painted.number { last.painted } else { Painted(painted) }
        self.layout = layout
    }

    /// Where what is on `picture` shows, for a frame to draw right over that.
    public func pieces(of picture: PanelID) -> [Piece] {
        guard let (before, parts) = painted.pictures[picture], let now = layout.placements[picture: picture],
              now.panel.transform.shows(before.panel.transform) else { return [] }
        let whole = Piece(painted: before.imageFrame, shown: now.imageFrame)
        return parts.map { Piece(painted: $0, shown: whole.place(of: $0)) }
    }

    /// The parts of `square` with ink of the sheet alone, which shows where it was painted.
    public func ground(in square: SceneRect) -> [SceneRect] {
        var left = [square]
        for part in painted.ofPictures where overlaps(part, square) { left = left.flatMap { $0.without(part) } }
        return left
    }
}

extension PictureTransform {
    /// Whether it shows the same part of the image the same way round as `other`, however large.
    fileprivate func shows(_ other: PictureTransform) -> Bool {
        crop == other.crop && flipX == other.flipX && flipY == other.flipY && quarterTurns == other.quarterTurns
    }
}

extension SceneRect {
    /// What is left of it with `other` taken out: what is above and below that, and to its left and right.
    fileprivate func without(_ other: SceneRect) -> [SceneRect] {
        guard let hole = overlap(of: self, other) else { return [self] }
        return [
            SceneRect(x: minX, y: minY, width: size.width, height: hole.minY - minY),
            SceneRect(x: minX, y: hole.maxY, width: size.width, height: maxY - hole.maxY),
            SceneRect(x: minX, y: hole.minY, width: hole.minX - minX, height: hole.size.height),
            SceneRect(x: hole.maxX, y: hole.minY, width: maxX - hole.maxX, height: hole.size.height),
        ].filter { $0.size.width > 0 && $0.size.height > 0 }
    }
}

/// What `a` and `b` share; nil when that is no area.
private func overlap(of a: SceneRect, _ b: SceneRect) -> SceneRect? {
    let left = max(a.minX, b.minX), top = max(a.minY, b.minY)
    let right = min(a.maxX, b.maxX), bottom = min(a.maxY, b.maxY)
    guard left < right, top < bottom else { return nil }
    return SceneRect(x: left, y: top, width: right - left, height: bottom - top)
}
