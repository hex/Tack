@testable import TackCore
@testable import TackViewer
import Testing

private func panel(_ width: Int, _ height: Int) -> Panel {
    Panel(
        id: PanelID.generate(), label: nil,
        image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "c", count: 64))!, fileExtension: "png")!,
        size: PixelSize(width: width, height: height)!)
}

private func round(columns: Int, _ panels: [Panel]) -> Round {
    Round(id: RoundID.generate(), columns: ColumnCount(columns)!, panels: panels)!
}

private func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> SceneRect {
    SceneRect(x: x, y: y, width: width, height: height)
}

/// Expected values worked out by hand from the rules: a cell is the round's widest panel by
/// (label band + its tallest panel); the band is clamp(cell width / 12, 48, 200), rounded; 80 px
/// separate cells and rounds.
@Test("Layout places each panel in a uniform cell under its label band, rounds stacked without overlap")
func layoutOfAKnownBoard() {
    let first = round(columns: 2, [panel(922, 2054), panel(2860, 2054), panel(732, 1278)])
    let second = round(columns: 3, [panel(1300, 709), panel(1300, 714), panel(1300, 648), panel(1300, 790)])
    let third = round(columns: 4, [panel(922, 100), panel(400, 300)])
    let fourth = round(columns: 1, [panel(400, 300)])
    let rounds = [first, second, third, fourth]

    let layout = BoardLayout(rounds: rounds)

    struct Expected: Equatable {
        let row: Int
        let column: Int
        let labelFrame: SceneRect
        let imageFrame: SceneRect
    }
    let expected: [Expected] = [
        // Cell 2860 x (200 + 2054); band clamped to 200.
        Expected(row: 0, column: 0, labelFrame: rect(0, 0, 922, 200), imageFrame: rect(0, 200, 922, 2054)),
        Expected(row: 0, column: 1, labelFrame: rect(2940, 0, 2860, 200), imageFrame: rect(2940, 200, 2860, 2054)),
        Expected(row: 1, column: 0, labelFrame: rect(0, 2334, 732, 200), imageFrame: rect(0, 2534, 732, 1278)),
        // Starts at 2 * 2254 + 80 + 80 = 4668. Cell 1300 x (108 + 790).
        Expected(row: 0, column: 0, labelFrame: rect(0, 4668, 1300, 108), imageFrame: rect(0, 4776, 1300, 709)),
        Expected(row: 0, column: 1, labelFrame: rect(1380, 4668, 1300, 108), imageFrame: rect(1380, 4776, 1300, 714)),
        Expected(row: 0, column: 2, labelFrame: rect(2760, 4668, 1300, 108), imageFrame: rect(2760, 4776, 1300, 648)),
        Expected(row: 1, column: 0, labelFrame: rect(0, 5646, 1300, 108), imageFrame: rect(0, 5754, 1300, 790)),
        // Starts at 4668 + 2 * 898 + 80 + 80 = 6624. Band 922 / 12 = 76.8, rounded to 77.
        Expected(row: 0, column: 0, labelFrame: rect(0, 6624, 922, 77), imageFrame: rect(0, 6701, 922, 100)),
        Expected(row: 0, column: 1, labelFrame: rect(1002, 6624, 400, 77), imageFrame: rect(1002, 6701, 400, 300)),
        // Starts at 6624 + 377 + 80 = 7081. Band 400 / 12 = 33.3, clamped to 48.
        Expected(row: 0, column: 0, labelFrame: rect(0, 7081, 400, 48), imageFrame: rect(0, 7129, 400, 300)),
    ]
    #expect(layout.placements.map {
        Expected(row: $0.row, column: $0.column, labelFrame: $0.labelFrame, imageFrame: $0.imageFrame)
    } == expected)
    #expect(layout.placements.map(\.panel.id) == rounds.flatMap(\.panels).map(\.id))
    #expect(layout.placements.map(\.roundID) == [first.id, first.id, first.id, second.id, second.id, second.id, second.id, third.id, third.id, fourth.id])
    #expect(layout.rounds.map(\.id) == [first.id, second.id, third.id, fourth.id])
    #expect(layout.rounds.map(\.cellPitch) == [
        SceneSize(width: 2940, height: 2334), SceneSize(width: 1380, height: 978),
        SceneSize(width: 1002, height: 457), SceneSize(width: 480, height: 428),
    ])
    #expect(layout.bounds == rect(0, 0, 5800, 7429))
}

@Test("An empty board has no placements and empty bounds at the origin")
func layoutOfAnEmptyBoard() {
    let layout = BoardLayout(rounds: [])
    #expect(layout.placements.isEmpty)
    #expect(layout.rounds.isEmpty)
    #expect(layout.bounds == rect(0, 0, 0, 0))
}

/// Expected values worked out by hand from the rules: the band is 48, so a cell of four pictures of 200 x 100 px is 200 x 148 and
/// the next one starts 280 further on, or 228 further down.
@Test("A round is given the columns that show it largest by itself in what neither the sheets nor the title row cover, less the margin of Zoom to Fit, on a screen of either density, with no gap after its last column and row; of two that show it as large, the fewer")
func columnsThatShowARoundLargest() {
    let four = (1...4).map { _ in panel(200, 100) }
    #expect((1...4).map(RoundSizes(four).size) == [
        SceneSize(width: 200, height: 832), SceneSize(width: 480, height: 376), SceneSize(width: 760, height: 376), SceneSize(width: 1040, height: 148),
    ])
    for density in [1.0, 2] {
        func columns(_ width: Double, _ height: Double) -> Int {
            ColumnCount(showing: four, largestIn: Viewport(
                size: ViewSize(width: width, height: height), backingScale: density, coveredTop: 40, coveredLeft: 132)).value
        }
        #expect(columns(652, 456) == 2)
        // One column and two both show it at 0.75 of a point for a pixel here.
        #expect(columns(532, 704) == 1)
    }
}

@Test("A round ends at the pictures in its last column and its last row, however much larger its cells are: with every number of columns it is as large as it is laid out")
func roundEndsAtItsPictures() {
    // The cell is 200 x 148. B, 50 wide, starts at 280, and C, 30 high under a band of 48, at 228.
    let abc = [panel(200, 50), panel(50, 100), panel(100, 30)]
    #expect(RoundSizes(abc).size(columns: 2) == SceneSize(width: 330, height: 306))
    let mixed = abc + [panel(900, 40), panel(20, 700), panel(3000, 10), panel(60, 60), panel(400, 400), panel(5, 90), panel(120, 7)]
    for count in 1...mixed.count {
        let panels = Array(mixed[..<count])
        for columns in 1...count {
            #expect(RoundSizes(panels).size(columns: columns) == BoardLayout(rounds: [round(columns: columns, panels)]).bounds.size, "\(count) in \(columns)")
        }
    }
}

/// Expected values worked out by hand from the rules: the cells of three pictures of 200 x 100 px in a row start at 0, 280 and
/// 560 and are 200 wide, and their middles are at 100, 380 and 660. The band is 48, so the row spans 0 to 148 and what is
/// below it starts at 228. Cells 100 wide start at 0 and 180.
@Test("What is moved goes in where the pointer is: in the row nearest to it, the upper one of two as near, after the pictures whose cells have their middle at or left of it, a cell nobody is in counting for none, and before the first or after the last picture above and below them all. A round goes in below those whose middle is at or above the pointer. The pictures go in side by side in reading order, and a round that lost its last one is gone")
func gapsOfWhatIsMoved() throws {
    let (a, b, c) = (panel(200, 100), panel(200, 100), panel(200, 100))
    let (d, e) = (panel(100, 100), panel(100, 100))
    let abc = round(columns: 3, [a, b, c])
    func gap(_ x: Double, _ y: Double, _ rounds: [Round]) -> PictureGap? {
        CellGrid(layout: BoardLayout(rounds: rounds)).pictureGap(at: ScenePoint(x: x, y: y))
    }
    /// The pictures of each round once `pictures` went where the pointer is, or nil when that leaves them where they are.
    func order(_ pictures: Set<PanelID>, to x: Double, _ y: Double, _ rounds: [Round]) throws -> [[PanelID]]? {
        let sheet = BoardSheet(id: .initial, name: .initial, rounds: rounds, marks: [])
        return try LocalMove(of: pictures, into: #require(gap(x, y, rounds)), of: rounds).map {
            try #require(sheet.making($0)).rounds.map { $0.panels.map(\.id) }
        }
    }

    #expect(gap(380, 60, [abc]) == PictureGap(round: 0, index: 2, bar: rect(520, 0, 0, 148)))
    #expect(try order([a.id], to: 380, 60, [abc]) == [[b.id, a.id, c.id]])
    #expect(try order([a.id], to: 379, 60, [abc]) == nil)
    #expect(gap(660, -1, [abc]) == PictureGap(round: 0, index: 0, bar: rect(0, 0, 0, 148)))

    let de = round(columns: 3, [d, e])
    #expect(gap(240, 240, [abc, de]) == PictureGap(round: 1, index: 2, bar: rect(280, 228, 0, 148)))
    #expect(gap(240, 60, [abc, de]) == PictureGap(round: 0, index: 1, bar: rect(240, 0, 0, 148)))
    #expect(gap(0, 377, [abc, de]) == PictureGap(round: 1, index: 2, bar: rect(280, 228, 0, 148)))

    let wrapped = round(columns: 3, [a, b, c, panel(200, 100), panel(200, 100)])
    #expect(gap(660, 240, [wrapped]) == PictureGap(round: 0, index: 5, bar: rect(480, 228, 0, 148)))
    #expect(gap(0, 240, [wrapped]) == PictureGap(round: 0, index: 3, bar: rect(0, 228, 0, 148)))

    let alone = panel(200, 100)
    let below = round(columns: 1, [alone])
    #expect(gap(100, 188, [abc, below]) == PictureGap(round: 0, index: 1, bar: rect(240, 0, 0, 148)))
    #expect(try order([alone.id], to: 100, 188, [abc, below]) == [[a.id, alone.id, b.id, c.id]])
    #expect(gap(100, 189, [abc, below]) == PictureGap(round: 1, index: 1, bar: rect(200, 228, 0, 148)))
    #expect(try order([alone.id], to: 100, 189, [abc, below]) == nil)
    let abcd = round(columns: 4, [a, b, c, alone])
    #expect(try order([b.id, alone.id], to: 0, 60, [abcd]) == [[b.id, alone.id, a.id, c.id]])

    let grid = CellGrid(layout: BoardLayout(rounds: [abc, below]))
    #expect(grid.roundGap(at: 188) == RoundGap(index: 1, bar: rect(0, 188, 760, 0)))
    #expect(grid.roundGap(at: 73) == RoundGap(index: 0, bar: rect(0, 0, 760, 0)))
    #expect(grid.roundGap(at: 302) == RoundGap(index: 2, bar: rect(0, 376, 760, 0)))
}
