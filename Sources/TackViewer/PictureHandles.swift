import TackCore

extension DrawnBoard {
    /// What of the image of `picture` no other picture covers, where the frame drew it. Nil when all of it shows, for the background
    /// and for a picture that is not there.
    public func exposed(_ picture: PanelID?) -> [ViewRect]? {
        guard layout.hasPictureEdits, let picture, let image = layout.exposure[picture]?.image, !image.isWhole else { return nil }
        return image.rectangles.map(viewRect)
    }

    /// How large a handle on a label band is, in points.
    public static let handleSide = 24.0
    /// Between it and the end of the band, and the numbers of the comments there.
    private static let handleInset = 6.0
    private static let handleGap = 4.0
    /// How much of the picture is left below it, to be pressed itself.
    private static let leastBelowHandle = 8.0

    /// How large a picture shows at least for its corner to have a handle, in points a side: that leaves room to press it itself.
    private static let leastScaled = 20.0
    /// How large the handle on the corner is to be pressed, in points.
    public static let scaleHandleSide = 18.0
    /// How much of a side of a crop shows at least between its corners for that to have a handle, in points.
    private static let leastCropSide = 20.0

    /// Where the handle that scales `picture` has its middle in the view: on the lower right corner of its image. Nil where that does not
    /// show, unless the mouse holds the handle.
    public func scaleHandle(of picture: PanelID, isHeld: Bool = false) -> ViewPoint? {
        guard let image = layout.placements[picture: picture]?.imageFrame else { return nil }
        let point = viewPoint(of: image.lowerRight), shown = viewRect(of: image)
        guard !isHeld else { return point }
        guard min(shown.width, shown.height) >= Self.leastScaled, point.x >= viewport.coveredLeft, point.y >= viewport.coveredTop,
              point.x <= viewport.size.width, point.y <= viewport.size.height,
              !layout.hasPictureEdits || layout.exposure[picture]!.image.touches(image.lowerRight) else { return nil }
        return point
    }

    /// Where the handles of a crop that keeps `kept` of the sheet lie in the view: one on each corner of that, and one along what shows of
    /// each side that is long enough. None where its middle does not show. Those of a crop that shows tiny lie around it, side by side.
    public func cropHandles(on kept: SceneRect) -> [CropDrag.Handle: ViewRect] {
        let side = Self.scaleHandleSide, shown = viewRect(of: kept)
        let across = max(0, (side - shown.width) / 2), down = max(0, (side - shown.height) / 2)
        let (left, right) = (shown.x - across, shown.maxX + across), (top, bottom) = (shown.y - down, shown.maxY + down)
        let columns = viewport.coveredLeft...max(viewport.coveredLeft, viewport.size.width)
        let rows = viewport.coveredTop...max(viewport.coveredTop, viewport.size.height)
        /// The part of a side from `start` to `end` that shows between its corners, along `view`.
        func part(from start: Double, to end: Double, in view: ClosedRange<Double>) -> (start: Double, length: Double)? {
            let first = max(start + side / 2, view.lowerBound), last = min(end - side / 2, view.upperBound)
            return last - first >= Self.leastCropSide ? (first, last - first) : nil
        }
        var handles: [CropDrag.Handle: ViewRect] = [:]
        for handle in CropDrag.Handle.allCases {
            let edges = handle.edges
            let x: Double? = edges.contains(.left) ? left : edges.contains(.right) ? right : nil
            let y: Double? = edges.contains(.top) ? top : edges.contains(.bottom) ? bottom : nil
            if let x, !columns.contains(x) { continue }
            if let y, !rows.contains(y) { continue }
            if let x, let y {
                handles[handle] = ViewRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
            } else if let x, let part = part(from: top, to: bottom, in: rows) {
                handles[handle] = ViewRect(x: x - side / 2, y: part.start, width: side, height: part.length)
            } else if let y, let part = part(from: left, to: right, in: columns) {
                handles[handle] = ViewRect(x: part.start, y: y - side / 2, width: part.length, height: side)
            }
        }
        return handles
    }

    /// Where the handle that moves `picture` lies in the view: at the end of what shows of its label band, before `numbers`, those of
    /// the comments there. Nil where the middle of it would not lie on the band, and on a picture that shows too small.
    public func moveHandle(of picture: PanelID, clearOf numbers: ViewRect? = nil) -> ViewRect? {
        guard let placement = layout.placements[picture: picture] else { return nil }
        let band = viewRect(of: placement.labelFrame), side = Self.handleSide
        let y = band.y + (band.height - side) / 2
        guard viewRect(of: placement.imageFrame).maxY - (y + side) >= Self.leastBelowHandle, y + side / 2 >= viewport.coveredTop,
              y + side / 2 < viewport.size.height else { return nil }
        let shown = layout.hasPictureEdits ? layout.exposure[picture]!.band.rectangles.map(viewRect) : [band]
        for part in shown.sorted(by: { $0.maxX > $1.maxX }) where part.y <= y + side / 2 && y + side / 2 < part.maxY {
            let left = max(part.x, viewport.coveredLeft)
            var right = min(part.maxX, viewport.size.width)
            var end = right - Self.handleInset
            if let numbers, numbers.x < right, numbers.maxX > left {
                right = numbers.x
                end = right - Self.handleGap
            }
            guard right > left else { continue }
            // On a narrow band it reaches over both ends alike.
            let x = right - left < side + Self.handleInset ? (left + right - side) / 2 : end - side
            if x + side / 2 >= left { return ViewRect(x: x, y: y, width: side, height: side) }
        }
        return nil
    }
}
