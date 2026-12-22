import TackCore

/// A board of two rounds whose frames are worked out by hand from the layout rules.
///
/// Round A, 3 columns, five 100 x 200 panels: cell 100 x (48 + 200), pitch 180 x 328.
///   row 0: A0 at (0, 0), A1 at (180, 0), A2 at (360, 0); row 1 (partial): A3 at (0, 328), A4 at (180, 328).
/// Round B starts at 2 x 328 = 656. 2 columns, two 300 x 100 panels: cell 300 x (48 + 100), pitch 380 x 228.
///   row 0: B0 at (0, 656), B1 at (380, 656).
/// Positions are cell origins, which are the label bands' top-left corners; each image starts 48 px lower.
struct SmallBoard {
    let board: Board
    let a: [Panel]
    let b: [Panel]

    init() {
        a = (0..<5).map { _ in smallPanel(width: 100, height: 200) }
        b = (0..<2).map { _ in smallPanel(width: 300, height: 100) }
        board = Board.empty
            .appending(Round(id: .generate(), columns: ColumnCount(3)!, panels: a)!)
            .appending(Round(id: .generate(), columns: ColumnCount(2)!, panels: b)!)
    }
}

private func smallPanel(width: Int, height: Int) -> Panel {
    Panel(
        id: .generate(), label: "L",
        image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
        size: PixelSize(width: width, height: height)!)
}
