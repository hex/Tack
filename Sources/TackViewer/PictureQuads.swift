import TackCore

extension ExposedRegion {
    /// Visits visible rectangles without making an array for a whole picture.
    public func forEachRect(_ draw: (SceneRect) -> Void) -> Void {
        switch self {
        case .hidden: break
        case .whole(let rect): draw(rect)
        case .pieces(let parts):
            for rect in parts { draw(rect) }
        }
    }
}

/// The visible parts of a picture and its upright label band, in sheet pixels.
public struct PictureQuads: Sendable {
    public let image: ExposedRegion
    public let band: ExposedRegion
    private let mapping: TransformedPlace
    private let labelFrame: SceneRect

    /// All of `placement`, for a frame that draws the pictures over it after it.
    public init(whole placement: BoardLayout.Placement) {
        image = .whole(placement.imageFrame)
        band = .whole(placement.labelFrame)
        mapping = placement.mapping
        labelFrame = placement.labelFrame
    }

    public init(_ placement: BoardLayout.Placement, exposure: ExposedRegion.Picture) {
        image = exposure.image
        band = exposure.band
        mapping = placement.mapping
        labelFrame = placement.labelFrame
    }

    /// The two texture coordinates at each end of the top and bottom edges, left first.
    public struct Quad: Equatable, Sendable {
        public let rect: SceneRect
        public let top: SIMD4<Float>
        public let bottom: SIMD4<Float>
    }

    /// The actual dimensions of the texture in stored orientation.
    public enum Texture: Sendable {
        /// One level of the visible source alone, including the entire source for an uncropped picture.
        case picture(PixelSize)
        /// The entire source while a crop waits for its own pixels.
        case fullThumbnail(PixelSize)
    }

    /// The texture area shared by all exposed pieces of one image.
    public struct Image: Sendable {
        public let sampling: Sampling
        fileprivate let mapping: TransformedPlace
        fileprivate let area: SceneRect

        /// Maps a sheet corner back to the original, then into the texture area of the crop.
        private func coordinate(_ x: Double, _ y: Double) -> SIMD2<Float> {
            // A corner inside the checked image frame maps to a finite edge of its source.
            let point = mapping.nativePoint(for: ScenePoint(x: x, y: y))!
            let crop = mapping.visibleSource
            let u = (point.x - Double(crop.x)) / Double(crop.width)
            let v = (point.y - Double(crop.y)) / Double(crop.height)
            return SIMD2(Float(area.minX + u * area.size.width), Float(area.minY + v * area.size.height))
        }

        /// One exposed rectangle, with the texture corners in triangle strip order.
        public func quad(in rect: SceneRect) -> Quad {
            let transform = mapping.transform
            if rect == mapping.frame && transform.quarterTurns == 0 && !transform.flipX && !transform.flipY {
                let left = Float(area.minX), right = Float(area.maxX)
                let top = Float(area.minY), bottom = Float(area.maxY)
                return Quad(rect: rect, top: SIMD4(left, top, right, top), bottom: SIMD4(left, bottom, right, bottom))
            }
            let a = coordinate(rect.minX, rect.minY), b = coordinate(rect.maxX, rect.minY)
            let c = coordinate(rect.minX, rect.maxY), d = coordinate(rect.maxX, rect.maxY)
            return Quad(rect: rect, top: SIMD4(a.x, a.y, b.x, b.y), bottom: SIMD4(c.x, c.y, d.x, d.y))
        }
    }

    /// A shared thumbnail samples only level zero, between the centres of texels inside the crop, or just those of the crop where each of its
    /// texels is a pixel of the image and shows whole. If no whole texel fits, the picture needs a placeholder.
    public func imageTexture(_ texture: Texture, projection: Projection) -> Image? {
        let crop = mapping.visibleSource
        let size: PixelSize
        switch texture {
        case .fullThumbnail(let thumbnail) where mapping.transform.storedCrop != nil:
            let source = mapping.transform.source
            if thumbnail == source, mapping.sampling(isNative: true, in: projection) == .nearest {
                return Image(sampling: .nearest, mapping: mapping, area: mapping.cropArea)
            }
            let w = thumbnail.width, h = thumbnail.height
            // Round inward before the half-texel inset. The thumbnail can have a rounded short side.
            let left = (crop.x * w + source.width - 1) / source.width
            let top = (crop.y * h + source.height - 1) / source.height
            let right = (crop.x + crop.width) * w / source.width
            let bottom = (crop.y + crop.height) * h / source.height
            guard right > left, bottom > top else { return nil }
            let area = SceneRect(x: (Double(left) + 0.5) / Double(w), y: (Double(top) + 0.5) / Double(h),
                                 width: Double(right - left - 1) / Double(w), height: Double(bottom - top - 1) / Double(h))
            return Image(sampling: .bilinear, mapping: mapping, area: area)
        case .picture(let pixels), .fullThumbnail(let pixels):
            size = pixels
        }
        let isNative = size.width == crop.width && size.height == crop.height
        return Image(
            sampling: mapping.sampling(isNative: isNative, in: projection), mapping: mapping, area: SceneRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// The part of an exposed band rectangle that contains text. Coverage starts at the band's left edge.
    public func label(in rect: SceneRect, width: Int) -> Quad? {
        let right = min(rect.maxX, labelFrame.minX + Double(width))
        guard right > rect.minX else { return nil }
        let piece = SceneRect(x: rect.minX, y: rect.minY, width: right - rect.minX, height: rect.size.height)
        let u = Float((piece.minX - labelFrame.minX) / Double(width))
        let v = Float((piece.minY - labelFrame.minY) / labelFrame.size.height)
        let endU = Float((right - labelFrame.minX) / Double(width))
        let endV = Float((piece.maxY - labelFrame.minY) / labelFrame.size.height)
        return Quad(rect: piece, top: SIMD4(u, v, endU, v), bottom: SIMD4(u, endV, endU, endV))
    }
}

extension TransformedPlace {
    /// The part of a texture of all of the image that the crop is.
    fileprivate var cropArea: SceneRect {
        let width = Double(transform.source.width), height = Double(transform.source.height), crop = visibleSource
        return SceneRect(
            x: Double(crop.x) / width, y: Double(crop.y) / height, width: Double(crop.width) / width, height: Double(crop.height) / height)
    }

    /// How a texture of the image is sampled there. `isNative` when that has a texel for each pixel of the image.
    fileprivate func sampling(isNative: Bool, in projection: Projection) -> Sampling {
        guard isNative else { return .trilinear }
        guard transform.scale != 1 else { return projection.sampling }
        let frame = projection.deviceRect(of: self.frame), oriented = transform.oriented
        let x = frame.width / Double(oriented.width), y = frame.height / Double(oriented.height)
        guard x >= 1, y >= 1 else { return .trilinear }
        let isAligned = x == x.rounded() && y == y.rounded() && frame.x == frame.x.rounded() && frame.y == frame.y.rounded()
        return isAligned ? .nearest : .bilinear
    }
}

extension WholeSource {
    /// The area of a texture of all of the image, of `size`: its quad in `frame` has all of that.
    public func imageTexture(_ size: PixelSize, projection: Projection) -> PictureQuads.Image {
        PictureQuads.Image(
            sampling: mapping.sampling(isNative: size == mapping.transform.source, in: projection), mapping: mapping, area: mapping.cropArea)
    }
}
