import TackCore

/// A handle on the displayed crop. Every drag uses the picture as it was at the press.
public struct CropDrag: Sendable {
    public enum Handle: CaseIterable, Sendable {
        case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

        /// The sides of the crop as it shows that it moves.
        var edges: [PictureTransform.Edge] {
            switch self {
            case .left: [.left]
            case .right: [.right]
            case .top: [.top]
            case .bottom: [.bottom]
            case .topLeft: [.left, .top]
            case .topRight: [.right, .top]
            case .bottomLeft: [.left, .bottom]
            case .bottomRight: [.right, .bottom]
            }
        }
    }

    private let picture: PictureTransform
    /// The picture as the board shows it meanwhile, which is what the pointer is over.
    private let shown: PictureTransform
    private let handle: Handle

    /// Pass `shown` when the board goes on showing another crop than that of `picture`.
    public init(_ picture: PictureTransform, handle: Handle, shownAs shown: PictureTransform? = nil) {
        self.picture = picture
        self.shown = shown ?? picture
        self.handle = handle
    }

    /// The frozen image's top left follows pan and zoom. Subtract it in the view before converting to sheet pixels.
    public func move(
        to point: ViewPoint, imageOrigin: ViewPoint, viewPointsPerPixel zoom: Double
    ) throws(PictureTransform.Refusal) -> PictureTransform {
        guard zoom.isFinite, zoom > 0 else { throw .scale }
        let offset = ScenePoint(x: (point.x - imageOrigin.x) / zoom, y: (point.y - imageOrigin.y) / zoom)
        let place = try TransformedPlace(shown, at: ScenePoint(x: 0, y: 0))
        guard let native = place.nativePoint(for: offset) else { throw .crop(picture.source) }
        var edges = Edges(picture)
        for side in handle.edges {
            let edge = picture.nativeEdge(for: side)
            edges.move(edge, to: edge == .left || edge == .right ? native.x : native.y)
        }
        return try picture.cropped(to: edges.crop)
    }

    /// One source pixel in the displayed direction. An arrow along the edge or into its limit changes nothing.
    public func nudge(_ direction: FlipDirection) throws(PictureTransform.Refusal) -> PictureTransform? {
        let arrow: PictureTransform.Edge = switch direction {
        case .left: .left
        case .right: .right
        case .up: .top
        case .down: .bottom
        }
        let toward = picture.nativeEdge(for: arrow)
        let across = toward == .left || toward == .right
        let step = toward == .left || toward == .top ? -1 : 1
        var edges = Edges(picture)
        for side in handle.edges {
            let edge = picture.nativeEdge(for: side)
            guard (edge == .left || edge == .right) == across else { continue }
            edges.move(edge, to: Double(edges.value(edge) + step))
        }
        guard edges.crop != picture.crop else { return nil }
        return try picture.cropped(to: edges.crop)
    }

    /// Native edges are whole pixels. Right and bottom are just past the last included pixel.
    public func typed(left: Int, top: Int, right: Int, bottom: Int) throws(PictureTransform.Refusal) -> PictureTransform {
        guard left >= 0, top >= 0, right > left, bottom > top,
              right <= picture.source.width, bottom <= picture.source.height else { throw .crop(picture.source) }
        return try picture.cropped(to: .init(x: left, y: top, width: right - left, height: bottom - top))
    }

    private struct Edges {
        let source: PixelSize
        var left: Int
        var top: Int
        var right: Int
        var bottom: Int

        init(_ picture: PictureTransform) {
            source = picture.source
            let c = picture.crop
            left = c.x
            top = c.y
            right = c.x + c.width
            bottom = c.y + c.height
        }

        var crop: PictureTransform.Crop {
            .init(x: left, y: top, width: right - left, height: bottom - top)
        }

        func value(_ edge: PictureTransform.Edge) -> Int {
            switch edge {
            case .left: left
            case .right: right
            case .top: top
            case .bottom: bottom
            }
        }

        mutating func move(_ edge: PictureTransform.Edge, to value: Double) {
            func pixel(_ low: Int, _ high: Int) -> Int {
                Int(min(Double(high), max(Double(low), value)).rounded(.toNearestOrAwayFromZero))
            }
            switch edge {
            case .left: left = pixel(0, right - 1)
            case .right: right = pixel(left + 1, source.width)
            case .top: top = pixel(0, bottom - 1)
            case .bottom: bottom = pixel(top + 1, source.height)
            }
        }
    }
}
