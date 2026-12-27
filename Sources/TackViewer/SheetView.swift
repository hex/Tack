import TackCore

/// Where a view looks at its sheet, whatever the size of its window and the density of its screen: what shows the
/// sheet again as it was left.
public struct SheetView: Hashable, Sendable {
    /// Points per scene pixel.
    let scale: Double
    /// The scene point at the view's centre.
    let centre: ScenePoint

    public init(of camera: Camera, in viewport: Viewport) {
        scale = camera.scale / viewport.backingScale
        centre = camera.scenePoint(at: viewport.center, in: viewport)
    }

    /// The camera that looks there in `viewport`.
    public func camera(in viewport: Viewport) -> Camera {
        Camera(scale: scale * viewport.backingScale, keeping: centre, at: viewport.devicePoint(viewport.center))
    }
}
