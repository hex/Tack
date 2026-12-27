import Foundation
import TackCore

extension BoardSheet {
    /// How many images are on the sheet, in words. It is empty only with no mark on it either.
    public var contents: String {
        let images = rounds.map(\.panels.count).reduce(0, +)
        return isEmpty ? "Empty" : images == 1 ? "1 image" : "\(images) images"
    }
}

/// Where the tiles of a board's sheets lie when all of them show at once, and one more that makes a sheet: equal cells in
/// rows, as many in each as make the cells largest with all of them in the room. Where that makes them too small to see
/// anything in, there are as many in a row as the width has room for, and the rows go on below the room. A cell has a
/// picture, 10 high for 16 wide, and a line for the name below it. Everything is in whole points.
public struct SheetGrid: Equatable, Sendable {
    /// The least room between the cells and the room's edges.
    private static let margin = 24.0
    /// Between one cell and the next.
    private static let gap = 16.0
    private static let narrowest = 240.0
    private static let widest = 560.0
    /// Between the picture and the cell's top and sides.
    public static let inset = 14.0
    /// The height of the line below the picture.
    public static let footer = 48.0

    public let columns: Int
    /// The size of each cell.
    public let cell: CGSize
    /// How high the room for all of them is: as the room given, or higher.
    public let height: Double
    private let cells: Int
    /// The top left corner of the first one.
    private let origin: CGPoint

    /// The grid of `cells` cells, one at least, in `room`.
    public init(cells: Int, in room: CGSize) {
        let (width, height) = (room.width - 2 * Self.margin, room.height - 2 * Self.margin)
        /// What each of `count` cells has of `length`.
        func share(of length: Double, among count: Int) -> Double {
            (length - Double(count - 1) * Self.gap) / Double(count)
        }
        func rows(of columns: Int) -> Int { (cells + columns - 1) / columns }
        // The widest cell of each number of columns with all rows in the room. Of two as wide, the one with fewer columns.
        let inRoom = (1...cells).map { columns in
            let picture = share(of: height, among: rows(of: columns)) - Self.inset - Self.footer
            return (columns: columns, cell: min(share(of: width, among: columns), picture * 1.6 + 2 * Self.inset))
        }.max { $0.cell < $1.cell }!

        let columns: Int, cellWidth: Double
        if inRoom.cell >= Self.narrowest {
            (columns, cellWidth) = inRoom
        } else {
            let inWidth = max(1, Int((width + Self.gap) / (Self.narrowest + Self.gap)))
            (columns, cellWidth) = (min(inWidth, cells), share(of: width, among: inWidth))
        }
        let wide = min(cellWidth, Self.widest).rounded(.down)
        let high = ((wide - 2 * Self.inset) / 1.6).rounded(.down) + Self.inset + Self.footer
        /// How far `count` cells of `length` reach.
        func extent(of count: Int, _ length: Double) -> Double { Double(count) * (length + Self.gap) - Self.gap }
        let whole = extent(of: rows(of: columns), high)
        self.cells = cells
        self.columns = columns
        cell = CGSize(width: wide, height: high)
        self.height = max(room.height, whole + 2 * Self.margin)
        origin = CGPoint(
            x: ((room.width - extent(of: columns, wide)) / 2).rounded(.down), y: ((self.height - whole) / 2).rounded(.down))
    }

    /// The size of the picture in each cell.
    public var picture: CGSize {
        CGSize(width: cell.width - 2 * Self.inset, height: cell.height - Self.inset - Self.footer)
    }

    /// Where the cell `index` lies, y growing downward from the room's top.
    public func frame(of index: Int) -> CGRect {
        CGRect(
            x: origin.x + Double(index % columns) * (cell.width + Self.gap),
            y: origin.y + Double(index / columns) * (cell.height + Self.gap), width: cell.width, height: cell.height)
    }

    /// The cell beside `index` toward `direction`; nil at the edges, and below the last row that reaches its column.
    public func neighbour(of index: Int, toward direction: FlipDirection) -> Int? {
        switch direction {
        case .left: index % columns > 0 ? index - 1 : nil
        case .right: (index + 1) % columns > 0 && index + 1 < cells ? index + 1 : nil
        case .up: index >= columns ? index - columns : nil
        case .down: index + columns < cells ? index + columns : nil
        }
    }
}
