import TackCore
import TackViewer
import Testing

/// The export width of a board of one 100-pixel-wide panel whose bounds are `height` pixels high: its label band
/// takes 48 of them.
private func exportWidth(ofBoundsHeight height: Int) -> Int {
    let panel = Panel(
        id: .generate(), label: nil,
        image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "d", count: 64))!, fileExtension: "png")!,
        size: PixelSize(width: 100, height: height - 48)!)
    let layout = BoardLayout(board: Board.empty.appending(Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel])!))
    return layout.exportWidth.value
}

@Test("A board is exported 2000 pixels wide, or as wide as the limit of 67,108,864 pixels lets it be")
func exportWidthWithinLimits() {
    // 2000 x 33,540 is 67,080,000 pixels.
    #expect(exportWidth(ofBoundsHeight: 1677) == 2000)
    // 2000 x 33,560 is 67,120,000, too many. At 1999 the height is 33,543.22, so 33,543: 67,052,457 pixels.
    #expect(exportWidth(ofBoundsHeight: 1678) == 1999)
}
