import TackCore

extension BoardLayout {
    /// How many pixels wide Tack.app exports the board: 2000, or as many as keep the PNG within `ExportLimits`
    /// when 2000 do not. `BoardFolder.export` refuses a board that no width keeps within them, and an empty one,
    /// whatever width this gives.
    public var exportWidth: ExportWidth {
        // An empty board is 0 pixels wide.
        let boundsWidth = max(Int(bounds.size.width), 1)
        let widest = (1...2000).last { width in
            // The height `BoardFolder.export` gives the PNG.
            let height = max(1, (2 * width * Int(bounds.size.height) + boundsWidth) / (2 * boundsWidth))
            return height <= ExportLimits.maxSide && width * height <= ExportLimits.maxPixels
        }
        guard let width = ExportWidth(widest ?? 1) else { preconditionFailure("an export can be 1 to 2000 pixels wide") }
        return width
    }
}
