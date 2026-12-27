import TackCore

extension SceneRect {
    var lowerRight: ScenePoint { ScenePoint(x: maxX, y: maxY) }
}

/// The lower right corner scales a picture along the diagonal from the upper left one.
public struct ScaleDrag: Sendable {
    private let picture: PictureTransform

    public init(_ picture: PictureTransform) {
        self.picture = picture
    }

    /// The pointer vector starts at the frozen opposite corner, in view points.
    public func move(fromOpposite pointer: ViewVector, viewPointsPerPixel zoom: Double) throws(PictureTransform.Refusal) -> PictureTransform {
        guard zoom.isFinite, zoom > 0 else { throw .scale }
        let x = pointer.dx / zoom, y = pointer.dy / zoom
        // Both diagonal components are at most 65536. Leave room for both products and the starting scale.
        let limit = Double.greatestFiniteMagnitude / 0x1p34
        guard abs(x) <= limit, abs(y) <= limit else { throw .scale }
        let width = Double(picture.displayed.width), height = Double(picture.displayed.height)
        let factor = (x * width + y * height) / (width * width + height * height)
        // It keeps the exact scale it had while the pointer is less than half a pixel from its longer side: with a side that ends in a half,
        // a factor a hair under one rounds to a pixel less, which can be none. So does one that is as large as it was, to the pixel.
        guard abs(factor - 1) * max(width, height) >= 0.5 else { return picture }
        let next = try picture.scaled(to: picture.scale * factor)
        return next.displayed == picture.displayed ? picture : next
    }

    public func typed(_ text: String) throws(PictureTransform.Refusal) -> PictureTransform {
        guard let factor = number(text) else { throw .scale }
        return try picture.scaled(to: factor)
    }
}
