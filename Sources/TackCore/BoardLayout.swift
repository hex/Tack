/// A point on the board in scene pixels: one scene pixel is one image pixel, y grows downward.
public struct ScenePoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct SceneSize: Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct SceneRect: Hashable, Sendable {
    public var origin: ScenePoint
    public var size: SceneSize

    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = ScenePoint(x: x, y: y)
        size = SceneSize(width: width, height: height)
    }

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
}

/// Where every panel of a board sits, derived from its rounds alone.
///
/// Each round is a grid of uniform cells: as wide as its widest panel, as tall as the label band
/// plus its tallest panel. A panel sits at the top left of its cell, under its label band.
/// Cells and rounds are `gap` apart; rounds stack top to bottom in board order.
public struct BoardLayout: Sendable {
    public static let gap = 80

    public struct Placement: Sendable {
        public let panel: Panel
        public let roundID: RoundID
        public let row: Int
        public let column: Int
        public let imageFrame: SceneRect
        public let labelFrame: SceneRect
    }

    public struct RoundLayout: Sendable {
        public let id: RoundID
        /// From one cell's top left to the next one's, across and down.
        public let cellPitch: SceneSize
    }

    /// In board order: round by round, each round's panels in order.
    public let placements: [Placement]
    public let rounds: [RoundLayout]
    /// The smallest rectangle holding every label band and image; empty at the origin for an empty board.
    public let bounds: SceneRect

    /// clamp(cell width / 12, 48, 200), rounded to the nearest whole pixel.
    public static func labelBandHeight(cellWidth: Int) -> Int {
        Int(min(max(Double(cellWidth) / 12, 48), 200).rounded())
    }

    public init(board: Board) {
        var placements: [Placement] = []
        var rounds: [RoundLayout] = []
        var top = 0
        var right = 0
        var bottom = 0
        for round in board.rounds {
            // A round always holds at least one panel, so max() has a value.
            let cellWidth = round.panels.map(\.size.width).max()!
            let band = Self.labelBandHeight(cellWidth: cellWidth)
            let cellHeight = band + round.panels.map(\.size.height).max()!
            let pitchX = cellWidth + Self.gap
            let pitchY = cellHeight + Self.gap
            for (index, panel) in round.panels.enumerated() {
                let row = index / round.columns.value
                let column = index % round.columns.value
                let x = column * pitchX
                let y = top + row * pitchY
                placements.append(Placement(
                    panel: panel, roundID: round.id, row: row, column: column,
                    imageFrame: SceneRect(x: Double(x), y: Double(y + band), width: Double(panel.size.width), height: Double(panel.size.height)),
                    labelFrame: SceneRect(x: Double(x), y: Double(y), width: Double(panel.size.width), height: Double(band))))
                right = max(right, x + panel.size.width)
                bottom = max(bottom, y + band + panel.size.height)
            }
            rounds.append(RoundLayout(id: round.id, cellPitch: SceneSize(width: Double(pitchX), height: Double(pitchY))))
            // A round holds at least one panel. Written so that no columns count, however large, overflows.
            let rowCount = 1 + (round.panels.count - 1) / round.columns.value
            top += rowCount * pitchY
        }
        self.placements = placements
        self.rounds = rounds
        bounds = SceneRect(x: 0, y: 0, width: Double(right), height: Double(bottom))
    }
}
