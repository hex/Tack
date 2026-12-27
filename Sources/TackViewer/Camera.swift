import TackCore

/// Where the board sits in its view: how large it is drawn and where its origin lands.
public struct Camera: Hashable, Sendable {
    /// The largest zoom: 32 device pixels per image pixel.
    public static let maximumScale = 32.0
    /// The margin Zoom to Fit leaves around the board, in points.
    public static let fitMargin = 20.0

    /// Device pixels per scene pixel. 1 is Actual Size: one image pixel per device pixel.
    public let scale: Double
    /// Where the scene's origin lands, in device pixels from the view's top-left corner.
    public let offset: DevicePoint

    public init(scale: Double, offset: DevicePoint) {
        precondition(scale > 0 && scale.isFinite, "a camera's scale is a positive number, got \(scale)")
        self.scale = scale
        self.offset = offset
    }

    public func scenePoint(at point: ViewPoint, in viewport: Viewport) -> ScenePoint {
        let device = viewport.devicePoint(point)
        return ScenePoint(x: (device.x - offset.x) / scale, y: (device.y - offset.y) / scale)
    }

    public func viewPoint(of point: ScenePoint, in viewport: Viewport) -> ViewPoint {
        ViewPoint(
            x: (point.x * scale + offset.x) / viewport.backingScale,
            y: (point.y * scale + offset.y) / viewport.backingScale)
    }

    /// Moves the board with a trackpad gesture.
    public func panned(by vector: ViewVector, in viewport: Viewport) -> Camera {
        Camera(scale: scale, offset: DevicePoint(
            x: offset.x + vector.dx * viewport.backingScale,
            y: offset.y + vector.dy * viewport.backingScale))
    }

    /// How far to move the board for `rect` to lie in `area` of the view, and no further: not at all when it does, and when
    /// it is larger than `area`, up to where it fills that.
    func pan(toReveal rect: SceneRect, in area: ViewRect, of viewport: Viewport) -> ViewVector {
        func distance(_ start: Double, _ end: Double, _ least: Double, _ most: Double) -> Double {
            let (toStart, toEnd) = (least - start, most - end)
            // Of the two, one brings its start to the area's and the other its end: between them it is in view as far as it can be.
            return min(max(0, min(toStart, toEnd)), max(toStart, toEnd))
        }
        let (from, to) = (viewPoint(of: rect.origin, in: viewport), viewPoint(of: ScenePoint(x: rect.maxX, y: rect.maxY), in: viewport))
        return ViewVector(dx: distance(from.x, to.x, area.x, area.maxX), dy: distance(from.y, to.y, area.y, area.maxY))
    }

    /// Scales by `factor` within `limits`, keeping the scene point under `point` under it. A camera
    /// already outside the limits (the window grew, or moved to a denser screen) widens them to its own
    /// scale, so a zoom never moves the scale against its direction.
    public func zoomed(by factor: Double, at point: ViewPoint, in viewport: Viewport, limits: ZoomLimits) -> Camera {
        let anchor = scenePoint(at: point, in: viewport)
        return Camera(scale: limits.scale(zooming: scale, by: factor), keeping: anchor, at: viewport.devicePoint(point))
    }

    /// One image pixel per device pixel, keeping the scene point at the view's centre there.
    public func actualSize(in viewport: Viewport) -> Camera {
        let center = viewport.center
        return Camera(scale: 1, keeping: scenePoint(at: center, in: viewport), at: viewport.devicePoint(center))
    }

    /// The whole of `bounds`, as large as fits inside a `fitMargin` margin but no larger than
    /// `maximumScale`, centred in the part of the view that nothing covers. An empty board puts the scene
    /// origin at that part's centre at scale 1.
    public static func fitting(_ bounds: SceneRect, in viewport: Viewport) -> Camera {
        let center = viewport.devicePoint(viewport.uncoveredCenter)
        let middle = ScenePoint(x: bounds.minX + bounds.size.width / 2, y: bounds.minY + bounds.size.height / 2)
        return Camera(scale: min(fitScale(bounds, in: viewport), maximumScale), keeping: middle, at: center)
    }

    static func fitScale(_ bounds: SceneRect, in viewport: Viewport) -> Double {
        guard bounds.size.width > 0, bounds.size.height > 0 else { return 1 }
        let margin = 2 * fitMargin * viewport.backingScale
        let width = max((viewport.size.width - viewport.coveredLeft) * viewport.backingScale - margin, 1)
        let height = max((viewport.size.height - viewport.coveredTop) * viewport.backingScale - margin, 1)
        return min(width / bounds.size.width, height / bounds.size.height)
    }

    /// The camera at `scale` that draws `scenePoint` at `devicePoint`.
    init(scale: Double, keeping scenePoint: ScenePoint, at devicePoint: DevicePoint) {
        self.init(scale: scale, offset: DevicePoint(
            x: devicePoint.x - scenePoint.x * scale,
            y: devicePoint.y - scenePoint.y * scale))
    }
}

/// How far a pinch or the mouse wheel may zoom: from half the scale that fits the board, or from 1
/// (Actual Size) when that is lower, up to `Camera.maximumScale`.
public struct ZoomLimits: Hashable, Sendable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        precondition(minimum > 0 && minimum <= maximum, "zoom limits run from a positive minimum up, got \(minimum) to \(maximum)")
        self.minimum = minimum
        self.maximum = maximum
    }

    public init(fitting bounds: SceneRect, in viewport: Viewport) {
        self.init(minimum: min(Camera.fitScale(bounds, in: viewport) / 2, 1), maximum: Camera.maximumScale)
    }

    /// `scale` times `factor`, held within the limits. A scale already outside them widens them to
    /// itself, so a zoom never moves the scale against its direction.
    public func scale(zooming scale: Double, by factor: Double) -> Double {
        min(max(scale * factor, min(minimum, scale)), max(maximum, scale))
    }
}
