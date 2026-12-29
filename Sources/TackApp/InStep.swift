import AppKit
import TackViewer

extension CALayer {
    /// Each step is over a little before its frame is on the screen, so that the refresh that shows the frame is past it.
    private static let lead = 0.002

    /// Has `property` show `values` one after the other, each until its time in `ends`, and then what it is.
    fileprivate func step(_ property: String, through values: [Any], until ends: [MediaTime]) {
        let key = "in step with the board, \(property)", now = CACurrentMediaTime()
        guard let end = ends.last?.seconds, end - Self.lead > now else { return removeAnimation(forKey: key) }
        let duration = end - Self.lead - now
        let animation = CAKeyframeAnimation(keyPath: property)
        animation.calculationMode = .discrete
        animation.values = values
        animation.keyTimes = [0] + ends.map { NSNumber(value: max(0, $0.seconds - Self.lead - now) / duration) }
        animation.beginTime = convertTime(now, from: nil)
        animation.duration = duration
        add(animation, forKey: key)
    }
}

extension CAShapeLayer {
    /// Has the layer show each of `paths` until its time, and then its own.
    func show(_ paths: [(end: MediaTime, path: CGPath?)]) {
        step("path", through: paths.map { $0.path ?? CGMutablePath() }, until: paths.map(\.end))
    }
}

extension NSView {
    /// How far outside a view what fills it over the board has to reach, in points: the view shows where the board was some refreshes ago.
    static let reachInStep = 200.0

    /// Has the view, which lies over `canvas` where the last of its frames has the board, show where the board is on the screen until
    /// that frame is there. Its place itself stays, for the mouse and for all that is worked out from it.
    func keepInStep(with canvas: CanvasView) {
        guard let layer, let superview else { return }
        let steps = canvas.coming.steps
        // A layer is scaled and moved about its anchor.
        let anchor = canvas.convert(layer.position, from: superview)
        let transforms = steps.map { step in
            let x = (step.scale - 1) * anchor.x + step.x, y = (step.scale - 1) * anchor.y + step.y
            let move = CATransform3DMakeTranslation(x, superview.isFlipped == canvas.isFlipped ? y : -y, 0)
            return CATransform3DScale(move, step.scale, step.scale, 1)
        }
        layer.step("transform", through: transforms, until: steps.map(\.end))
    }
}
