import TackCore

/// The camera of one board's view as the person moves it. Input waits for the next frame and applies
/// there in the order it came. Nothing is drawn before that frame, so waiting adds no latency, and a
/// glide that a zoom starts begins at the time that frame reaches the screen, so its first frame shows
/// where it starts. A frame reaches the screen several refreshes after it is drawn; a glide timed from
/// the input would be most of its way through by its first frame.
public struct ViewCamera: Sendable {
    /// What the person asks of the camera.
    public enum Input: Sendable {
        /// Scrolling on a trackpad, by how far the fingers moved. The board moves with the fingers, and
        /// a glide carries on.
        case pan(ViewVector)
        /// A pinch: `factor` times the scale, about `at`. It ends a glide where it is shown and zooms
        /// from there.
        case pinch(factor: Double, at: ViewPoint)
        /// An arrow key, from the cell a glide is heading to. A glide carries on, so Cmd-0 then an arrow
        /// key rests where Cmd-0, a wait and the arrow key do.
        case flip(FlipDirection)
        /// Previous Panel or Next Panel, from the panel a glide is heading to. A glide carries on, as it does
        /// for an arrow key.
        case step(PanelStep)
        /// What an arrow key selected: the board moves until `rect` of it is in `area` of the view, from where a glide is
        /// heading to. A glide carries on.
        case reveal(rect: SceneRect, area: ViewRect)
        /// A mouse wheel step: glides to `factor` times the scale, about `at`.
        case notch(factor: Double, at: ViewPoint)
        /// Actual Size: glides to one image pixel per device pixel, about the view's centre.
        case actualSize
        /// Zoom to Fit: glides to the whole board.
        case zoomToFit
    }

    private var motion: CameraMotion
    /// The input received since the last frame, oldest first.
    private var inputs: [Input] = []
    /// When the last frame drawn reaches the screen.
    private var lastPresented = MediaTime(seconds: 0)

    public init(_ camera: Camera) {
        motion = CameraMotion(camera)
    }

    /// The camera of the last frame drawn, partway through a glide or at rest.
    public var shown: Camera {
        motion.camera(at: lastPresented)
    }

    /// Where the camera comes to rest once the input applied so far plays out.
    public var target: Camera {
        motion.target
    }

    /// The target of the glide that moves the camera of the last frame drawn; nil when none does: at
    /// rest, in a pan with no glide, and once a pinch has ended the glide.
    public var glideTarget: Camera? {
        motion.isGliding(at: lastPresented) ? motion.target : nil
    }

    public mutating func receive(_ input: Input) {
        inputs.append(input)
    }

    /// Moves straight to `camera`, ending any glide. Input not yet applied applies after it.
    public mutating func jump(to camera: Camera) {
        motion.jump(to: camera)
    }

    /// Starts at `camera`, at rest, on another sheet or on one that gets its first images. Input not yet applied was for
    /// what the view showed before, and is dropped.
    public mutating func start(at camera: Camera) {
        inputs.removeAll()
        motion.jump(to: camera)
    }

    /// Applies the input received since the last frame, in order, and moves straight to where the camera comes to
    /// rest, which it returns: where the view leaves the sheet it shows. `bounds` and `cells` are that sheet's.
    public mutating func settle(in viewport: Viewport, bounds: SceneRect, cells: CellGrid) -> Camera {
        applyInputs(at: lastPresented, in: viewport, bounds: bounds, cells: cells)
        motion.jump(to: motion.target)
        return motion.target
    }

    /// Applies the input received since the last frame, in order, for a frame that reaches the screen
    /// at `time`, and returns the camera that frame draws. `bounds` and `cells` are the board's on
    /// screen. With Reduce Motion the first frame shows the end of the glide.
    public mutating func frame(
        at time: MediaTime, in viewport: Viewport, bounds: SceneRect, cells: CellGrid, reduceMotion: Bool = false
    ) -> Camera {
        applyInputs(at: time, in: viewport, bounds: bounds, cells: cells)
        if reduceMotion { motion.finishGlide() }
        lastPresented = time
        return motion.camera(at: time)
    }

    /// Applies the input received since the last frame, in order; a glide it starts starts at `time`.
    private mutating func applyInputs(at time: MediaTime, in viewport: Viewport, bounds: SceneRect, cells: CellGrid) {
        let limits = ZoomLimits(fitting: bounds, in: viewport)
        for input in inputs {
            switch input {
            case .pan(let vector):
                motion.pan(by: vector, in: viewport)
            case .pinch(let factor, let point):
                motion.jump(to: shown.zoomed(by: factor, at: point, in: viewport, limits: limits))
            case .flip(let direction):
                motion.flip(direction, cells: cells, in: viewport)
            case .step(let step):
                motion.step(step, cells: cells, in: viewport)
            case .reveal(let rect, let area):
                motion.pan(by: motion.target.pan(toReveal: rect, in: area, of: viewport), in: viewport)
            case .notch(let factor, let point):
                motion.zoom(by: factor, at: point, in: viewport, limits: limits, time: time)
            case .actualSize:
                motion.glide(to: motion.camera(at: time).actualSize(in: viewport), time: time)
            case .zoomToFit:
                motion.glide(to: .fitting(bounds, in: viewport), time: time)
            }
        }
        inputs.removeAll()
    }

    /// Whether a glide still moves the camera at `time`. Once it does not, a frame drawn for `time`
    /// shows where the camera rests, and so would every frame after it.
    public func isGliding(at time: MediaTime) -> Bool {
        motion.isGliding(at: time)
    }
}
