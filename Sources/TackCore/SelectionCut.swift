/// A selection's extent on the sheet and its unscaled frames relative to that extent.
public struct SelectionCut: Sendable {
    public enum Refusal: Error, Equatable, Sendable {
        case empty
        case missing(PanelID)
        case tooLarge(height: Int)

        public var message: String {
            switch self {
            case .empty: "Select a picture or a round to export."
            case .missing(let id): "Picture \(id) is no longer on this sheet. Select the pictures again."
            case .tooLarge(let height):
                "Even at one pixel wide the selection is \(height) pixels high. Select a shorter area within \(ExportLimits.maxSide) pixels."
            }
        }
    }

    public let bounds: SceneRect
    public let frames: [SheetFrames.Frame]
    public let width: Int
    public let height: Int
    public var scale: Double { Double(width) / bounds.size.width }

    /// The sheet supplies one frame per picture in paint order. The first missing ID follows the request order.
    public init(_ ids: [PanelID], in sheet: [SheetFrames.Frame], upTo cap: ExportWidth) throws(Refusal) {
        guard !ids.isEmpty else { throw .empty }
        var missing = Set(ids)
        let selected = sheet.filter { missing.remove($0.id) != nil }
        if let id = ids.first(where: { missing.contains($0) }) { throw .missing(id) }

        var left = SheetSize.maxSide, top = SheetSize.maxSide
        var right = 0, bottom = 0
        for frame in selected {
            left = min(left, Int(frame.labelFrame.minX))
            top = min(top, Int(frame.labelFrame.minY))
            right = max(right, Int(frame.imageFrame.maxX))
            bottom = max(bottom, Int(frame.imageFrame.maxY))
        }
        // Every selected frame has a positive image and exact edges inside the sheet.
        let size = SheetSize(width: right - left, height: bottom - top)!
        let origin = ScenePoint(x: Double(left), y: Double(top))
        bounds = SceneRect(x: origin.x, y: origin.y, width: Double(size.width), height: Double(size.height))
        frames = selected.map { $0.relative(to: origin) }

        // An empty layout has exactly its minimum size. ExportSize offers width one even when it cannot fit.
        let area = BoardLayout(rounds: [], atLeast: size)
        let pixels = area.exportWidth(upTo: cap).value
        let rows = area.exportHeight(atWidth: pixels)
        guard rows <= ExportLimits.maxSide, rows <= ExportLimits.maxPixels / pixels else { throw .tooLarge(height: rows) }
        width = pixels
        height = rows
    }
}
