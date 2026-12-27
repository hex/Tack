import TackCore

/// How the renderer samples images for one frame.
public enum Sampling: Hashable, Sendable {
    /// One texel per block of whole device pixels, at a whole-number ratio with a snapped pan.
    case nearest
    /// Linear within the full-size image, from 100% up.
    case bilinear
    /// Linear within and between mipmap levels, below 100%.
    case trilinear
}

/// A rectangle in clip space, the coordinates the vertex shader emits: -1 to 1 across the drawable,
/// x right and y up.
public struct ClipRect: Hashable, Sendable {
    public let left: Float
    public let top: Float
    public let right: Float
    public let bottom: Float
}

/// Whole pixels of a drawable: the columns from `left` up to `right` and the rows from `top` up to
/// `bottom`, counted from its top-left corner.
public struct DevicePixelRect: Hashable, Sendable {
    public let left: Int
    public let top: Int
    public let right: Int
    public let bottom: Int

    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var isEmpty: Bool { right <= left || bottom <= top }
}

/// The camera as one frame draws it. At a whole number of device pixels per image pixel the pan is
/// rounded to whole device pixels and images are sampled nearest, so every image pixel covers the
/// same whole block of device pixels; at any other ratio the pan is drawn as it is and sampled
/// linearly. The camera itself keeps its unrounded pan, so slow gestures still add up.
public struct Projection: Hashable, Sendable {
    public let scale: Double
    public let offset: DevicePoint
    public let sampling: Sampling

    public init(camera: Camera) {
        scale = camera.scale
        if camera.scale == camera.scale.rounded() {
            sampling = .nearest
            offset = DevicePoint(x: camera.offset.x.rounded(), y: camera.offset.y.rounded())
        } else {
            sampling = camera.scale > 1 ? .bilinear : .trilinear
            offset = camera.offset
        }
    }

    public func deviceRect(of rect: SceneRect) -> DeviceRect {
        DeviceRect(
            x: offset.x + rect.minX * scale, y: offset.y + rect.minY * scale,
            width: rect.size.width * scale, height: rect.size.height * scale)
    }

    public func clipRect(of rect: SceneRect, in viewport: Viewport) -> ClipRect {
        let device = deviceRect(of: rect)
        let width = viewport.deviceWidth
        let height = viewport.deviceHeight
        return ClipRect(
            left: Float(device.x / width * 2 - 1),
            top: Float(1 - device.y / height * 2),
            right: Float((device.x + device.width) / width * 2 - 1),
            bottom: Float(1 - (device.y + device.height) / height * 2))
    }

    /// The pixels, of a drawable `width` x `height` pixels, whose centres `rect` covers. Each edge
    /// comes from that edge's scene coordinate alone, so rectangles that meet at one scene coordinate
    /// meet at one pixel: none is in both, and none between them is in neither.
    public func devicePixels(of rect: SceneRect, width: Int, height: Int) -> DevicePixelRect {
        devicePixels(minX: rect.minX, minY: rect.minY, maxX: rect.maxX, maxY: rect.maxY, width: width, height: height)
    }

    /// The same for a rectangle given by its edges, which a rectangle cut to another keeps exact.
    public func devicePixels(
        minX: Double, minY: Double, maxX: Double, maxY: Double, width: Int, height: Int
    ) -> DevicePixelRect {
        func pixel(_ edge: Double, from offset: Double, within limit: Int) -> Int {
            Int(min(max((offset + edge * scale - 0.5).rounded(.up), 0), Double(limit)))
        }
        return DevicePixelRect(
            left: pixel(minX, from: offset.x, within: width), top: pixel(minY, from: offset.y, within: height),
            right: pixel(maxX, from: offset.x, within: width), bottom: pixel(maxY, from: offset.y, within: height))
    }

    /// The part of the scene the view shows.
    public func visibleRect(in viewport: Viewport) -> SceneRect {
        SceneRect(
            x: -offset.x / scale, y: -offset.y / scale,
            width: viewport.deviceWidth / scale, height: viewport.deviceHeight / scale)
    }

    /// The placements, in paint order, whose label band or image overlaps the view, each with whether
    /// its image does. A frame that only touches the view's edge does not overlap it.
    public func placementsInView(of layout: BoardLayout, in viewport: Viewport) -> [PlacementInView] {
        let visible = visibleRect(in: viewport)
        let placements = layout.placements
        return layout.inPaintOrder { number in
            let imageInView = overlaps(placements.imageFrame(at: number), visible)
            guard imageInView || overlaps(placements.labelFrame(at: number), visible) else { return nil }
            return PlacementInView(placement: placements[number], imageInView: imageInView)
        }
    }

    /// The placements, in paint order, whose image overlaps the view: those whose image a frame shows.
    public func visibleImages(of layout: BoardLayout, in viewport: Viewport) -> [BoardLayout.Placement] {
        let visible = visibleRect(in: viewport)
        let placements = layout.placements
        return layout.inPaintOrder { overlaps(placements.imageFrame(at: $0), visible) ? placements[$0] : nil }
    }
}

extension BoardLayout {
    /// Grid pictures paint first. Within each group the last picture in reading order is on top. `visible` gets the number of each.
    fileprivate func inPaintOrder<T>(_ visible: (Int) -> T?) -> [T] {
        var grid: [T] = [], placed: [T] = []
        for number in placements.indices {
            guard let item = visible(number) else { continue }
            if placements.isPlaced(at: number) { placed.append(item) } else { grid.append(item) }
        }
        grid.append(contentsOf: placed)
        return grid
    }
}

func overlaps(_ a: SceneRect, _ b: SceneRect) -> Bool {
    a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
}

/// A placement whose label band or image a frame shows.
public struct PlacementInView: Sendable {
    public let placement: BoardLayout.Placement
    /// Whether the frame shows its image, not only its label band.
    public let imageInView: Bool
}
