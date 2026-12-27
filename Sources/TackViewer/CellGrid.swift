import TackCore

public enum FlipDirection: Sendable {
    case left, right, up, down
}

/// Previous Panel and Next Panel, in board order: round by round, row by row, left to right.
public enum PanelStep: Sendable {
    case previous, next
}

/// The cells of a board that hold a panel, round by round and row by row, for the arrow-key flip and the steps in
/// board order.
/// A cell's frame starts at the reserved slot's top-left corner and is one cell pitch less the gap in
/// size, all read from `BoardLayout`.
public struct CellGrid: Sendable {
    public struct Cell: Hashable, Sendable {
        public let round: Int
        public let row: Int
        public let column: Int
    }

    /// Cell frames by round, then row, then column. Every row holds at least one cell.
    let frames: [[[SceneRect]]]
    /// The label band and image of each panel, in board order.
    private let panels: [SceneRect]

    /// Only a sheet with placed pictures needs to account for cover and distance between images.
    struct PlacedPictures: Sendable {
        let ids: [PanelID]
        let positions: [PanelID: Int]
        let exposure: [PanelID: ExposedRegion.Picture]
        let steps: PictureStep

        init(_ layout: BoardLayout) {
            ids = layout.placements.map(\.panel.id)
            positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
            exposure = layout.exposure
            // The layout has checked the edges of every band and image.
            let pictures = layout.placements.map { place in
                try! PictureFrame(id: place.panel.id, x: Int(place.labelFrame.minX), y: Int(place.labelFrame.minY),
                                  width: Int(place.imageFrame.size.width), height: Int(place.imageFrame.size.height),
                                  band: Int(place.labelFrame.size.height), placed: place.panel.position != nil)
            }
            steps = PictureStep(pictures, exposure: exposure)
        }
    }

    let placed: PlacedPictures?

    public init(layout: BoardLayout) {
        placed = layout.placements.contains { $0.panel.position != nil } ? PlacedPictures(layout) : nil
        var frames = layout.rounds.map { _ in [[SceneRect]]() }
        var panels: [SceneRect] = []
        var roundIndex: [RoundID: Int] = [:]
        for (index, round) in layout.rounds.enumerated() {
            roundIndex[round.id] = index
        }
        for placement in layout.placements {
            // BoardLayout lists a RoundLayout for every round its placements name.
            let round = roundIndex[placement.roundID]!
            if placement.row == frames[round].count {
                frames[round].append([])
            }
            precondition(
                placement.row == frames[round].count - 1 && placement.column == frames[round][placement.row].count,
                "BoardLayout lists each round's panels row by row, left to right")
            frames[round][placement.row].append(placement.slot)
            panels.append(placement.frame)
        }
        self.frames = frames
        self.panels = panels
    }

    /// The cell holding `point`, or else the one nearest to it; between equally near cells, the one
    /// first in board order. Nil for an empty board.
    public func cell(nearest point: ScenePoint) -> Cell? {
        var nearest: (cell: Cell, distance: Double)?
        for (round, rows) in frames.enumerated() {
            for (row, columns) in rows.enumerated() {
                for (column, frame) in columns.enumerated() {
                    let distance = frame.squaredDistance(to: point)
                    if nearest == nil || distance < nearest!.distance {
                        nearest = (Cell(round: round, row: row, column: column), distance)
                    }
                }
            }
        }
        return nearest?.cell
    }

    public func frame(of cell: Cell) -> SceneRect {
        frames[cell.round][cell.row][cell.column]
    }

    /// The cell a flip lands on, or nil at the board's edge. Left and right stay in the row. Up and
    /// down go to the next row, crossing into the previous round's last row or the next round's first
    /// row; a target row with no cell at this column gives its last cell.
    public func neighbour(of cell: Cell, toward direction: FlipDirection) -> Cell? {
        let row = frames[cell.round][cell.row]
        switch direction {
        case .left:
            return cell.column > 0 ? Cell(round: cell.round, row: cell.row, column: cell.column - 1) : nil
        case .right:
            return cell.column + 1 < row.count ? Cell(round: cell.round, row: cell.row, column: cell.column + 1) : nil
        case .up:
            if cell.row > 0 { return landing(round: cell.round, row: cell.row - 1, column: cell.column) }
            guard cell.round > 0 else { return nil }
            return landing(round: cell.round - 1, row: frames[cell.round - 1].count - 1, column: cell.column)
        case .down:
            if cell.row + 1 < frames[cell.round].count { return landing(round: cell.round, row: cell.row + 1, column: cell.column) }
            guard cell.round + 1 < frames.count else { return nil }
            return landing(round: cell.round + 1, row: 0, column: cell.column)
        }
    }

    /// The place in board order, from 0, of the panel that holds `point`, its label band included, or else of the one
    /// nearest to it: a cell can be far wider than its panel, so that panel's cell need not be the nearest cell. Between
    /// equally near panels, the first. Nil for an empty board.
    public func position(nearest point: ScenePoint) -> Int? {
        panels.indices.min { panels[$0].squaredDistance(to: point) < panels[$1].squaredDistance(to: point) }
    }

    /// The panel reached in reading order, even when it shares its frame with another picture.
    public func position(nearest centre: ScenePoint, landed: PanelID?) -> Int? {
        if let landed, let index = placed?.positions[landed], panels[index].squaredDistance(to: centre) < 1 { return index }
        return position(nearest: centre)
    }

    /// The step's destination and displacement. Grid steps need only the displacement.
    public func stepLanding(_ step: PanelStep, from centre: ScenePoint, landed: PanelID?) -> (id: PanelID?, distance: SceneVector)? {
        guard let position = position(nearest: centre, landed: landed) else { return nil }
        let landing = step == .next ? position + 1 : position - 1
        guard panels.indices.contains(landing) else { return nil }
        return (placed?.ids[landing], stepDistance(from: position, to: landing, at: centre))
    }

    /// How far `step` moves across the board in a view centred on `centre`. The panel before or after the one
    /// nearest the centre, in board order, comes to the centre with the same spot of it there. A spot past the panel,
    /// its label band included, gives the panel's nearest edge, so that the panel shows and the next step goes on
    /// from it. With the centre on no panel, the middle of the panel it lands on comes to the centre. Nil past the
    /// first and the last panel and on an empty board.
    func stepDistance(_ step: PanelStep, from centre: ScenePoint) -> SceneVector? {
        stepLanding(step, from: centre, landed: nil)?.distance
    }

    private func stepDistance(from position: Int, to landing: Int, at centre: ScenePoint) -> SceneVector {
        let (from, to) = (panels[position], panels[landing])
        // One image pixel of room: the edge an earlier step came to is not exact at every zoom.
        guard from.squaredDistance(to: centre) < 1 else {
            return SceneVector(dx: (to.minX + to.maxX) / 2 - centre.x, dy: (to.minY + to.maxY) / 2 - centre.y)
        }
        return SceneVector(
            dx: min(max(centre.x - from.minX + to.minX, to.minX), to.maxX) - centre.x,
            dy: min(max(centre.y - from.minY + to.minY, to.minY), to.maxY) - centre.y)
    }

    private func landing(round: Int, row: Int, column: Int) -> Cell {
        Cell(round: round, row: row, column: min(column, frames[round][row].count - 1))
    }

    /// Whether a rectangle reaches an exposed part of this picture or its band.
    func touches(_ place: BoardLayout.Placement, in rectangle: SceneRect) -> Bool {
        guard overlaps(place.frame, rectangle) else { return false }
        guard let visible = placed?.exposure[place.panel.id] else { return true }
        return visible.image.intersects(rectangle) || visible.band.intersects(rectangle)
    }

    /// How far a flip moves to the next exposed picture. On a grid this is the distance between
    /// the origins of the nearest cell and its neighbour. Nil at the board's edge or on an empty board.
    public func flipDistance(from point: ScenePoint, toward direction: FlipDirection) -> SceneVector? {
        flipLanding(from: point, toward: direction, landed: nil)?.distance
    }

    /// An arrow goes by exposed images on a sheet with placed pictures, and by cells on a grid.
    public func flipLanding(
        from point: ScenePoint, toward direction: FlipDirection, landed: PanelID?
    ) -> (id: PanelID?, distance: SceneVector)? {
        if let placed {
            guard let start = position(nearest: point, landed: landed),
                  let id = placed.steps.neighbour(of: placed.ids[start], toward: direction),
                  let end = placed.positions[id] else { return nil }
            return (id, stepDistance(from: start, to: end, at: point))
        }
        guard let current = cell(nearest: point), let target = neighbour(of: current, toward: direction) else { return nil }
        let from = frame(of: current).origin
        let to = frame(of: target).origin
        return (nil, SceneVector(dx: to.x - from.x, dy: to.y - from.y))
    }
}

extension SceneRect {
    /// The square of the distance from `point` to the nearest point of the rectangle; 0 inside it.
    public func squaredDistance(to point: ScenePoint) -> Double {
        let dx = max(minX - point.x, 0, point.x - maxX)
        let dy = max(minY - point.y, 0, point.y - maxY)
        return dx * dx + dy * dy
    }
}

extension Camera {
    /// The camera after an arrow-key flip to the next exposed picture, or to the neighbouring cell
    /// on a grid. The same spot lands under the centre where possible. Nil at the board's edge.
    public func flipped(_ direction: FlipDirection, cells: CellGrid, in viewport: Viewport) -> Camera? {
        cells.flipDistance(from: scenePoint(at: viewport.center, in: viewport), toward: direction).map(moved(by:))
    }

    /// The camera at the same scale that shows, at every view point, the scene point `distance` further
    /// on than this one does.
    func moved(by distance: SceneVector) -> Camera {
        Camera(scale: scale, offset: DevicePoint(x: offset.x - distance.dx * scale, y: offset.y - distance.dy * scale))
    }
}
