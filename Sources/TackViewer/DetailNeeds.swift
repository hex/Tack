import TackCore

/// The levels beyond the shared full-image thumbnails that the panels need, nearest the view's
/// centre first, one per source crop. It keeps those of the last camera and viewport asked about: every
/// frame of a glide asks about the same target.
public struct DetailNeeds {
    public let layout: BoardLayout
    private var last: (camera: Camera, viewport: Viewport, needs: [DetailNeed])?

    public init(layout: BoardLayout) {
        self.layout = layout
    }

    public mutating func at(_ camera: Camera, in viewport: Viewport) -> [DetailNeed] {
        if let last, last.camera == camera, last.viewport == viewport {
            return last.needs
        }
        let needs = worked(at: camera, in: viewport)
        last = (camera, viewport, needs)
        return needs
    }

    private func worked(at camera: Camera, in viewport: Viewport) -> [DetailNeed] {
        let center = camera.scenePoint(at: viewport.center, in: viewport)
        let visible = Projection(camera: camera).visibleImages(of: layout, in: viewport)
        let distances = visible.map { $0.imageFrame.squaredDistance(to: center) }
        var images: [PictureSource] = []
        var needs: [PictureSource: DetailNeed] = [:]
        for index in visible.indices.sorted(by: { distances[$0] < distances[$1] }) {
            let panel = visible[index].panel
            let key = PictureSource(panel)
            let level = ImageLevel.needed(for: panel.transform, scale: camera.scale)
            guard level > .thumbnail || key.crop != nil else { continue }
            if let need = needs[key], need.level >= level { continue }
            if needs[key] == nil {
                images.append(key)
            }
            needs[key] = DetailNeed(image: panel.image, size: panel.size, level: level, crop: key.crop)
        }
        return images.map { needs[$0]! }
    }
}
