import Testing
import TackCore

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
    let board = Board.empty.appending(first).appending(second).appending(third).appending(fourth)

    let layout = BoardLayout(board: board)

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
    #expect(layout.placements.map(\.panel.id) == board.rounds.flatMap(\.panels).map(\.id))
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
    let layout = BoardLayout(board: .empty)
    #expect(layout.placements.isEmpty)
    #expect(layout.rounds.isEmpty)
    #expect(layout.bounds == rect(0, 0, 0, 0))
}
