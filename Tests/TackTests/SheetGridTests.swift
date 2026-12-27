import Foundation
import TackViewer
import Testing

@Test("The tiles of all sheets are as large as the room lets them be with all of them in it, and at least 240 points wide with the rows going on below it, never wider than 560, in the middle of what is left over", arguments: [
    // Around the cells are 24 points and between them 16. A cell is 28 wider than its picture and 62 higher.
    // In 1152 x 700, two columns of three rows are 222 high and so 285 wide, three of two rows are 1120 / 3 wide, and four
    // are 276 wide.
    (5, CGSize(width: 1200, height: 748), 3, CGSize(width: 373, height: 277), CGSize(width: 345, height: 215), 748,
     CGRect(x: 24, y: 89, width: 373, height: 277), CGRect(x: 413, y: 382, width: 373, height: 277)),
    // Three rows are what fits at 240 wide. Four columns of 240 take 1008, and a fifth has no room: 1104 / 4.
    (51, CGSize(width: 1200, height: 748), 4, CGSize(width: 276, height: 217), CGSize(width: 248, height: 155), 3061,
     CGRect(x: 24, y: 24, width: 276, height: 217), CGRect(x: 608, y: 2820, width: 276, height: 217)),
    // Two beside each other are 148 wide, and one above the other 117.
    (2, CGSize(width: 360, height: 300), 1, CGSize(width: 312, height: 239), CGSize(width: 284, height: 177), 542,
     CGRect(x: 24, y: 24, width: 312, height: 239), CGRect(x: 24, y: 279, width: 312, height: 239)),
    // Two beside each other would be 1248 wide.
    (2, CGSize(width: 2560, height: 1400), 2, CGSize(width: 560, height: 394), CGSize(width: 532, height: 332), 1400,
     CGRect(x: 712, y: 503, width: 560, height: 394), CGRect(x: 1288, y: 503, width: 560, height: 394)),
] as [(Int, CGSize, Int, CGSize, CGSize, Double, CGRect, CGRect)])
func sheetGridFillsTheRoom(
    cells: Int, room: CGSize, columns: Int, cell: CGSize, picture: CGSize, height: Double, first: CGRect, last: CGRect
) {
    let grid = SheetGrid(cells: cells, in: room)
    #expect(grid.columns == columns)
    #expect(grid.cell == cell)
    #expect(grid.picture == picture)
    #expect(grid.height == height)
    #expect(grid.frame(of: 0) == first)
    #expect(grid.frame(of: cells - 1) == last)
}

@Test("An arrow key goes on by one tile in its row or its column and stops at the edges, also above a place the last row does not reach")
func sheetGridNeighbours() {
    // 0 1 2
    // 3 4
    let grid = SheetGrid(cells: 5, in: CGSize(width: 1200, height: 748))
    func around(_ index: Int) -> [Int?] {
        [FlipDirection.left, .right, .up, .down].map { grid.neighbour(of: index, toward: $0) }
    }
    #expect(around(0) == [nil, 1, nil, 3])
    #expect(around(2) == [1, nil, nil, nil])
    #expect(around(3) == [nil, 4, 0, nil])
    #expect(around(4) == [3, nil, 1, nil])
}
