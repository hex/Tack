import Foundation
import TackCore

/// A moment on the media clock, the one CACurrentMediaTime() and the display link's timestamps read,
/// in seconds.
public struct MediaTime: Hashable, Sendable {
    public let seconds: Double

    public init(seconds: Double) {
        self.seconds = seconds
    }
}

/// The camera a board's view shows over time. A wheel notch, Actual Size and Zoom to Fit glide to
/// their target over `glideDuration`. A pan or a flip moves both ends of a glide, which carries on; a
/// jump ends it. A glide depends on the time alone, so it takes the same path at any frame rate.
public struct CameraMotion: Sendable {
    /// How long a glide takes, in seconds.
    public static let glideDuration = 0.12

    /// Where the camera comes to rest.
    public private(set) var target: Camera
    /// The picture reached by the last step or flip on a sheet with placed pictures.
    public private(set) var landedPicture: PanelID?
    private var glide: Glide?

    public init(_ camera: Camera) {
        target = camera
    }

    /// The camera to draw at `time`: exactly the target once the glide is over.
    public func camera(at time: MediaTime) -> Camera {
        guard let glide, glide.isRunning(at: time) else { return target }
        return glide.camera(at: time, toward: target)
    }

    /// Whether a glide still moves the camera at `time`. Once it does not, a frame drawn for `time`
    /// shows the target and so would every frame after it.
    public func isGliding(at time: MediaTime) -> Bool {
        glide?.isRunning(at: time) ?? false
    }

    /// Ends any glide at its target. The picture a step or a flip landed on stays that.
    mutating func finishGlide() {
        glide = nil
    }

    /// Moves straight to `camera`, ending any glide.
    public mutating func jump(to camera: Camera) {
        landedPicture = nil
        target = camera
        glide = nil
    }

    /// Moves the board by `vector` with a trackpad gesture. The glide's start and its target move by the
    /// same device pixels, so the camera shown at every moment moves by exactly `vector`.
    public mutating func pan(by vector: ViewVector, in viewport: Viewport) {
        landedPicture = nil
        target = target.panned(by: vector, in: viewport)
        glide = glide.map { Glide(from: $0.from.panned(by: vector, in: viewport), start: $0.start) }
    }

    /// Flips from the landed picture or the cell under the centre at the target of a glide.
    /// The glide's start and its target each move by the distance to the neighbour, at
    /// their own scale; the glide's offset covers the same fraction of its way as its scale, so the
    /// camera shown at every moment moves by exactly that distance. Nothing moves at the board's edge.
    public mutating func flip(_ direction: FlipDirection, cells: CellGrid, in viewport: Viewport) {
        let centre = target.scenePoint(at: viewport.center, in: viewport)
        guard let landing = cells.flipLanding(from: centre, toward: direction, landed: landedPicture) else { return }
        landedPicture = landing.id
        move(by: landing.distance)
    }

    /// Steps in board order from the last landing, or from the panel nearest the target's centre.
    /// Nothing moves past the first and the last panel.
    public mutating func step(_ step: PanelStep, cells: CellGrid, in viewport: Viewport) {
        let centre = target.scenePoint(at: viewport.center, in: viewport)
        guard let landing = cells.stepLanding(step, from: centre, landed: landedPicture) else { return }
        landedPicture = landing.id
        move(by: landing.distance)
    }

    /// Moves the target, and the start of a glide, by `distance` across the board.
    private mutating func move(by distance: SceneVector) {
        target = target.moved(by: distance)
        glide = glide.map { Glide(from: $0.from.moved(by: distance), start: $0.start) }
    }

    /// Glides from the camera shown at `time` to `camera`.
    public mutating func glide(to camera: Camera, time: MediaTime) {
        landedPicture = nil
        glide = Glide(from: self.camera(at: time), start: time)
        target = camera
    }

    /// A wheel notch at `time`: glides to the target's scale times `factor`, within `limits`, keeping
    /// the scene point under `point` at `time` under it. Notches in quick succession build on each
    /// other's targets, so a glide under way loses none of them.
    public mutating func zoom(by factor: Double, at point: ViewPoint, in viewport: Viewport, limits: ZoomLimits, time: MediaTime) {
        let anchor = camera(at: time).scenePoint(at: point, in: viewport)
        let scale = limits.scale(zooming: target.scale, by: factor)
        glide(to: Camera(scale: scale, keeping: anchor, at: viewport.devicePoint(point)), time: time)
    }
}

/// A glide from `from`, started at `start`, toward the motion's target. It zooms about the device
/// point where both cameras show the same scene point, so that point stays put all the way: the
/// cursor for a wheel notch, the view's centre for Actual Size. The scale moves evenly on a log scale,
/// easing out, and the offset covers the same fraction of its way as the scale, which is what holds
/// that point still. Two cameras at one scale share no such point; the offset then moves in a
/// straight line.
private struct Glide: Sendable {
    let from: Camera
    let start: MediaTime

    func isRunning(at time: MediaTime) -> Bool {
        time.seconds - start.seconds < CameraMotion.glideDuration
    }

    func camera(at time: MediaTime, toward to: Camera) -> Camera {
        let elapsed = max(time.seconds - start.seconds, 0) / CameraMotion.glideDuration
        let eased = 1 - pow(1 - elapsed, 3)
        let logRatio = log(to.scale / from.scale)
        // (scale - from.scale) / (to.scale - from.scale), without subtracting two nearly equal scales.
        let fraction = logRatio == 0 ? eased : expm1(eased * logRatio) / expm1(logRatio)
        return Camera(
            scale: from.scale * exp(eased * logRatio),
            offset: DevicePoint(
                x: from.offset.x + (to.offset.x - from.offset.x) * fraction,
                y: from.offset.y + (to.offset.y - from.offset.y) * fraction))
    }
}
