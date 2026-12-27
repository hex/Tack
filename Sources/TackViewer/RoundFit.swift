import TackCore

/// How large a round is with each number of columns, as `BoardLayout` has it, without laying it out for each.
struct RoundSizes {
    /// The width of each picture, and the height of the tallest one from each on.
    private let widths: [Int]
    private var tallest: [Int]
    private let cellWidth: Int
    private let band: Int

    /// `panels` are the round's pictures: at least one.
    init(_ panels: [Panel]) {
        widths = panels.map(\.transform.displayed.width)
        tallest = panels.map(\.transform.displayed.height)
        for index in tallest.indices.dropLast().reversed() { tallest[index] = max(tallest[index], tallest[index + 1]) }
        cellWidth = widths.max()!
        band = BoardLayout.labelBandHeight(cellWidth: cellWidth)
    }

    /// How large the round is with `columns` columns, at most as many as it has pictures. Its right edge is that of the widest
    /// picture in the last column, and its bottom edge that of the tallest in the last row: no other cell reaches as far.
    func size(columns: Int) -> SceneSize {
        let lastColumn = stride(from: columns - 1, to: widths.count, by: columns).map { widths[$0] }.max()!
        let rowsAbove = (widths.count - 1) / columns
        return SceneSize(
            width: Double((columns - 1) * (cellWidth + BoardLayout.gap) + lastColumn),
            height: Double(rowsAbove * (band + tallest[0] + BoardLayout.gap) + band + tallest[rowsAbove * columns]))
    }
}

extension ColumnCount {
    /// The number of columns with which `panels`, the pictures of a round, are shown largest in what nothing covers of
    /// `viewport`, as Zoom to Fit has it with that round alone and no largest zoom. Of several, the fewest.
    init(showing panels: [Panel], largestIn viewport: Viewport) {
        let sizes = RoundSizes(panels)
        var best = (columns: 1, scale: 0.0)
        for columns in 1...panels.count {
            let size = sizes.size(columns: columns)
            // Equal scales are equal numbers: each is one division, rounded once.
            let scale = Camera.fitScale(SceneRect(x: 0, y: 0, width: size.width, height: size.height), in: viewport)
            if scale > best.scale { best = (columns, scale) }
        }
        self.init(best.columns)!
    }
}
