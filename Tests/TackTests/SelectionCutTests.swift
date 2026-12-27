import TackCore
import Testing

@Test("Selecting C then A keeps the gap, the bands and the paint order")
func selectionBounds() throws {
    let frames = try [100, 380, 660].map {
        try SheetFrames.Frame(id: .generate(), x: $0, y: 200, image: SheetSize(width: 200, height: 100)!, band: 48)
    }
    let ids = [frames[2].id, frames[0].id]
    let cut = try SelectionCut(ids, in: frames, upTo: ExportWidth(760)!)
    #expect(cut.bounds == SceneRect(x: 100, y: 200, width: 760, height: 148))
    #expect(cut.width == 760 && cut.height == 148)
    #expect(cut.frames.map(\.id) == [frames[0].id, frames[2].id])
    #expect(cut.frames.map(\.imageFrame.origin) == [ScenePoint(x: 0, y: 48), ScenePoint(x: 560, y: 48)])
    #expect(cut.frames[1].labelFrame == SceneRect(x: 560, y: 0, width: 200, height: 48))
    let wide = try SelectionCut(ids, in: frames, upTo: ExportWidth(2000)!)
    #expect(wide.width == 2000 && wide.height == 389)
    #expect(throws: SelectionCut.Refusal.missing(ids[0])) {
        try SelectionCut(ids, in: Array(frames.prefix(2)), upTo: ExportWidth(760)!)
    }
}

@Test("A turned 2×4 crop displayed at twice its size keeps its 48-pixel band")
func cutTurnedCrop() throws {
    let transform = try turnedCrop()
    let frame = try SheetFrames.Frame(id: .generate(), x: 10, y: 20, image: transform.displayed, band: 48)
    let cut = try SelectionCut([frame.id], in: [frame], upTo: ExportWidth(4)!)
    #expect(cut.width == 4 && cut.height == 56)
    #expect(transform.oriented == PixelSize(width: 2, height: 4))
}

@Test("A narrow cut reduces the width and refuses a height over the limit at width one")
func cutLimits() throws {
    let cap = ExportWidth(2000)!
    #expect(throws: SelectionCut.Refusal.empty) { try SelectionCut([], in: [], upTo: cap) }
    let narrow = try SheetFrames.Frame(id: .generate(), x: 0, y: 0, image: SheetSize(width: 1, height: 952)!, band: 48)
    let cut = try SelectionCut([narrow.id], in: [narrow], upTo: cap)
    #expect(cut.width == 65 && cut.height == 65000)
    let tall = try SheetFrames.Frame(id: .generate(), x: 0, y: 0, image: SheetSize(width: 1, height: 65489)!, band: 48)
    #expect(throws: SelectionCut.Refusal.tooLarge(height: 65537)) {
        try SelectionCut([tall.id], in: [tall], upTo: cap)
    }
}
