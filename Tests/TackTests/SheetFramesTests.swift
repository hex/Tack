import TackCore
import Testing

@Test("Reserved cells agree with BoardLayout across incomplete rows and different bands")
func gridFrames() throws {
    func panel(_ w: Int, _ h: Int) -> Panel {
        Panel(id: .generate(), label: nil,
              image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
              size: PixelSize(width: w, height: h)!)
    }
    let rounds = [
        Round(id: .generate(), columns: ColumnCount(2)!, panels: [panel(720, 20), panel(25, 50), panel(12, 9)])!,
        Round(id: .generate(), columns: ColumnCount(Int.max)!, panels: [panel(40, 30), panel(20, 10)])!,
    ]
    let grid = BoardLayout(rounds: rounds)
    let layout = try SheetFrames(rounds: rounds.map { round in
        SheetFrames.Round(columns: round.columns, pictures: round.panels.map {
            SheetFrames.Picture(id: $0.id, image: SheetSize(width: $0.size.width, height: $0.size.height)!)
        })
    })
    #expect(layout.bounds == grid.bounds)
    #expect(layout.pitches == grid.rounds.map(\.cellPitch))
    #expect(layout.placements.map(\.frame.imageFrame) == grid.placements.map(\.imageFrame))
    #expect(layout.placements.map(\.frame.labelFrame) == grid.placements.map(\.labelFrame))
    #expect(layout.placements[2].slot == SceneRect(x: 0, y: 190, width: 720, height: 110))
}

@Test("The next round clears the placed picture and the empty slot never enlarges bounds")
func placedRounds() throws {
    let image = SheetSize(width: 200, height: 100)!
    let far = try SheetPosition(x: 0, y: 400, image: image, band: 48)
    let a = SheetFrames.Picture(id: .generate(), image: image, position: far)
    let b = SheetFrames.Picture(id: .generate(), image: image)
    let first = SheetFrames.Round(columns: ColumnCount(1)!, pictures: [a])
    let second = SheetFrames.Round(columns: ColumnCount(1)!, pictures: [b])
    let placed = try SheetFrames(rounds: [first, second])
    #expect(placed.pitches.first == SceneSize(width: 280, height: 228))
    #expect(placed.placements[0].slot.origin == ScenePoint(x: 0, y: 0))
    #expect(placed.placements.map(\.frame.imageFrame.minY) == [448, 676])
    #expect(placed.placements[1].frame.labelFrame.minY == 628)
    #expect(placed.bounds == SceneRect(x: 0, y: 0, width: 200, height: 776))
    let grid = SheetFrames.Picture(id: a.id, image: image)
    let back = try SheetFrames(rounds: [.init(columns: first.columns, pictures: [grid]), second])
    #expect(back.placements[1].frame.labelFrame.minY == 228)
    let row = SheetFrames.Round(columns: ColumnCount(2)!, pictures: [b, a])
    let floor = try SheetFrames(rounds: [row], atLeast: SheetSize(width: 250, height: 100)!)
    #expect(floor.paintOrder.map(\.id) == [b.id, a.id])
    #expect(floor.bounds == SceneRect(x: 0, y: 0, width: 250, height: 548))
}

@Test("The last legal bottom fits until another round needs room below it")
func lastRoundEdge() throws {
    let image = SheetSize(width: 200, height: 100)!
    let low = try SheetPosition(x: 0, y: SheetSize.maxSide - 148, image: image, band: 48)
    let last = SheetFrames.Picture(id: .generate(), image: image, position: low)
    let row = SheetFrames.Round(columns: ColumnCount(1)!, pictures: [last])
    let layout = try SheetFrames(rounds: [row])
    #expect(layout.bounds.maxY == Double(SheetSize.maxSide))
    let next = SheetFrames.Picture(id: .generate(), image: image)
    #expect(throws: SheetFrames.Refusal.limit) {
        try SheetFrames(rounds: [row, .init(columns: row.columns, pictures: [next])])
    }
}
