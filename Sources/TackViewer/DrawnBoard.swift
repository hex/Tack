import TackCore

/// What of a sheet a point lies on. Marks do not count: they lie on what is under them.
public enum BoardPlace: Hashable, Sendable {
    case image(PanelID)
    /// The label band over an image, all of its width, whether there is a label in it or not.
    case band(PanelID)
    /// Where no picture is.
    case ground

    /// The picture the point is on; nil on the ground.
    public var picture: PanelID? {
        switch self {
        case .image(let picture), .band(let picture): picture
        case .ground: nil
        }
    }
}

/// A sheet as one frame drew it: its layout, and where the view was. What the person points at is found in it, and what
/// lies over the board is placed by it, so both go by what is on the screen.
public struct DrawnBoard: Sendable {
    public let layout: BoardLayout
    public let projection: Projection
    public let viewport: Viewport

    public init(layout: BoardLayout, projection: Projection, viewport: Viewport) {
        self.layout = layout
        self.projection = projection
        self.viewport = viewport
    }

    /// The point of the board the frame drew at `point` of the view.
    public func scenePoint(at point: ViewPoint) -> ScenePoint {
        let device = viewport.devicePoint(point)
        return ScenePoint(x: (device.x - projection.offset.x) / projection.scale, y: (device.y - projection.offset.y) / projection.scale)
    }

    /// Where in the view the frame drew `rect` of the board.
    public func viewRect(of rect: SceneRect) -> ViewRect {
        let device = projection.deviceRect(of: rect)
        let scale = viewport.backingScale
        return ViewRect(x: device.x / scale, y: device.y / scale, width: device.width / scale, height: device.height / scale)
    }

    /// What of the sheet the frame drew at `point` of the view.
    public func place(at point: ViewPoint) -> BoardPlace {
        let point = scenePoint(at: point)
        // A placed picture covers a grid picture even when the grid picture comes later in reading order.
        var grid = BoardPlace.ground
        let placements = layout.placements
        for number in placements.indices.reversed() {
            let isOnImage = placements.imageFrame(at: number).contains(point)
            guard isOnImage || placements.labelFrame(at: number).contains(point) else { continue }
            let picture = placements[number].panel.id
            let hit: BoardPlace = isOnImage ? .image(picture) : .band(picture)
            if placements.isPlaced(at: number) { return hit }
            grid = hit
        }
        return grid
    }
}

extension SceneRect {
    /// Whether `point` lies in the rectangle. Of two that meet at an edge, it is in one alone.
    public func contains(_ point: ScenePoint) -> Bool {
        point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }

    /// The smallest rectangle that holds both.
    func union(_ other: SceneRect) -> SceneRect {
        let (x, y) = (min(minX, other.minX), min(minY, other.minY))
        return SceneRect(x: x, y: y, width: max(maxX, other.maxX) - x, height: max(maxY, other.maxY) - y)
    }
}

extension BoardLayout.Placement {
    /// The picture with its label band.
    var frame: SceneRect { labelFrame.union(imageFrame) }
}
