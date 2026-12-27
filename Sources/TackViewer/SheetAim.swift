import TackCore

/// Which sheet pictures being moved with the mouse would go to, over the row of tabs or cells of a board's sheets, and how that
/// row scrolls under the pointer near the ends of what shows of it.
public struct SheetAim: Sendable {
    /// How near to an end of what shows the pointer scrolls the row, in points, and how fast, in points a second.
    private static let edge = 16.0
    private static let speed = 120.0

    /// Which way the row goes on.
    public enum Axis: Sendable {
        case across, down
    }

    /// The row as it lies now. All of it is in the row's own points, from its start.
    public struct Row: Sendable {
        public struct Cell: Sendable {
            public let sheet: SheetID
            public let name: SheetName
            public let frame: ViewRect

            public init(sheet: SheetID, name: SheetName, frame: ViewRect) {
                (self.sheet, self.name, self.frame) = (sheet, name, frame)
            }
        }

        public let axis: Axis
        public let cells: [Cell]
        /// What of the row shows.
        public let visible: ViewRect
        public let length: Double

        public init(axis: Axis, cells: [Cell], visible: ViewRect, length: Double) {
            (self.axis, self.cells, self.visible, self.length) = (axis, cells, visible, length)
        }
    }

    /// The sheet the pictures go to when they are let go, by the name it had as the pointer came to it.
    public struct Offer: Hashable, Sendable {
        public let sheet: SheetID
        public let name: SheetName
    }

    public private(set) var offer: Offer?
    /// The sheet the pictures are on, which is no target.
    private let source: SheetID

    public init(from source: SheetID) {
        self.source = source
    }

    /// The pointer is at `point` of `row`, or on nothing of it. The name of the sheet under it stays the one it was offered by
    /// while the pointer is on that sheet.
    public mutating func aim(at point: ViewPoint?, in row: Row) {
        let cell = point.flatMap { point in row.cells.first { $0.frame.contains(point) && row.visible.contains(point) } }
        guard let cell, cell.sheet != source else {
            offer = nil
            return
        }
        if offer?.sheet != cell.sheet { offer = Offer(sheet: cell.sheet, name: cell.name) }
    }

    /// How far on `row` scrolls in `seconds` with the pointer held at `point` of it: back near the start of what shows, and
    /// not past its own ends.
    public func distance(over seconds: Double, at point: ViewPoint, in row: Row) -> Double {
        guard row.visible.contains(point) else { return 0 }
        let (at, start, end) = switch row.axis {
        case .across: (point.x, row.visible.x, row.visible.maxX)
        case .down: (point.y, row.visible.y, row.visible.maxY)
        }
        if end - at < min(Self.edge, at - start) { return min(Self.speed * seconds, max(0, row.length - end)) }
        return at - start < Self.edge ? -min(Self.speed * seconds, max(0, start)) : 0
    }
}
