import TackCore

extension TransformedPlace {
    /// Where `area` of the image lies on the sheet. Beyond the crop that can be left of the sheet or above it.
    func frame(of area: PictureTransform.Crop) -> SceneRect {
        func corner(_ x: Int, _ y: Int) -> ScenePoint {
            guard let native = MarkPoint(x: Double(x), y: Double(y)), let point = scenePoint(for: native) else {
                preconditionFailure("the corner \(x), \(y) of an image is nowhere on the sheet")
            }
            return point
        }
        let a = corner(area.x, area.y), b = corner(area.x + area.width, area.y + area.height)
        return SceneRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}

/// All of the image of a picture, around the part that its crop shows, where that lies on the sheet: for another crop to be chosen on.
public struct WholeSource: Equatable, Sendable {
    public let panel: Panel
    let mapping: TransformedPlace
    public let frame: SceneRect

    init(_ placement: BoardLayout.Placement) {
        panel = placement.panel
        mapping = placement.mapping
        let source = mapping.transform.source
        frame = mapping.frame(of: PictureTransform.Crop(x: 0, y: 0, width: source.width, height: source.height))
    }

    /// Whether it reaches over the label band of the picture, as when the crop leaves out what shows at its top.
    public var coversLabel: Bool { frame.minY < mapping.frame.minY }

    /// The level of the image that this needs at `scale` device pixels to a pixel of the sheet; nil where the thumbnail will do, which is
    /// there for every picture.
    public func need(scale: Double) -> DetailNeed? {
        let level = ImageLevel.needed(
            imageLongestSide: max(panel.size.width, panel.size.height), onScreen: max(frame.size.width, frame.size.height) * scale)
        return level > .thumbnail ? DetailNeed(image: panel.image, size: panel.size, level: level) : nil
    }
}
