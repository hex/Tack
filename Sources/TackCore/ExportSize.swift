extension BoardLayout {
    /// The width of a PNG of the board that is to be `width` pixels wide: those, or as many as keep it within
    /// `ExportLimits` when they do not. `BoardFolder.export` refuses a board that no width keeps within them, and an
    /// empty one, whatever width this gives.
    public func exportWidth(upTo width: ExportWidth) -> ExportWidth {
        let widest = (1...width.value).last { pixels in
            let height = exportHeight(atWidth: pixels)
            return height <= ExportLimits.maxSide && pixels * height <= ExportLimits.maxPixels
        }
        guard let fitting = ExportWidth(widest ?? 1) else { preconditionFailure("an export can be 1 to \(width.value) pixels wide") }
        return fitting
    }

    /// The height of a PNG of the board that is `width` pixels wide: `width` x the board's height / its width to the
    /// nearest whole pixel, ties up, and at least 1. One too large for an `Int` is the largest there is.
    func exportHeight(atWidth width: Int) -> Int {
        // The layout places everything at whole scene pixels, each at most `SheetSize.maxSide`, which a product of two
        // takes past 64 bits. An empty board is 0 pixels wide.
        let (boundsWidth, boundsHeight) = (max(Int128(bounds.size.width), 1), Int128(bounds.size.height))
        return Int(clamping: max(1, (2 * Int128(width) * boundsHeight + boundsWidth) / (2 * boundsWidth)))
    }
}
