/// A picture's mapping between source pixel edges and the sheet, including points beyond its crop.
public struct TransformedPlace: Hashable, Sendable {
    public let transform: PictureTransform
    public let frame: SceneRect

    /// The origin is the top left of the displayed image below its label.
    public init(_ transform: PictureTransform, at origin: ScenePoint) throws(PictureTransform.Refusal) {
        let size = transform.displayed
        guard let x = Int(exactly: origin.x), let y = Int(exactly: origin.y),
              (0...(SheetSize.maxSide - size.width)).contains(x),
              (0...(SheetSize.maxSide - size.height)).contains(y) else { throw .frame }
        self.transform = transform
        frame = SceneRect(x: origin.x, y: origin.y, width: Double(size.width), height: Double(size.height))
    }

    /// `frame` is where the image that `transform` shows is known to lie.
    init(checked transform: PictureTransform, frame: SceneRect) {
        self.transform = transform
        self.frame = frame
    }

    /// The visible rectangle in source pixels. The right and bottom edges bound the last sampled pixels.
    public var visibleSource: PictureTransform.Crop { transform.crop }

    /// Distance from a displayed edge, measured before scaling.
    private func distance(_ point: MarkPoint, from edge: PictureTransform.Edge) -> Double {
        let c = transform.crop
        switch transform.nativeEdge(for: edge) {
        case .left: return point.x - Double(c.x)
        case .right: return Double(c.x + c.width) - point.x
        case .top: return point.y - Double(c.y)
        case .bottom: return Double(c.y + c.height) - point.y
        }
    }

    /// Multiply before dividing so whole edges, including the far corner, stay exact.
    private func converted(_ value: Double, from: Int, to: Int) -> Double? {
        guard value.isFinite else { return nil }
        if from == to { return value }
        if abs(value) <= Double.greatestFiniteMagnitude / 65536 {
            return value * Double(to) / Double(from)
        }
        let ratio = Double(to) / Double(from)
        guard ratio <= 1 || abs(value) < Double.greatestFiniteMagnitude / ratio else { return nil }
        return value * ratio
    }

    public func scenePoint(for point: MarkPoint) -> ScenePoint? {
        let s = transform.oriented, d = transform.displayed
        guard let x = converted(distance(point, from: .left), from: s.width, to: d.width),
              let y = converted(distance(point, from: .top), from: s.height, to: d.height) else { return nil }
        return ScenePoint(x: frame.minX + x, y: frame.minY + y)
    }

    public func nativePoint(for point: ScenePoint) -> MarkPoint? {
        let s = transform.oriented, d = transform.displayed
        guard let a = converted(point.x - frame.minX, from: d.width, to: s.width),
              let b = converted(point.y - frame.minY, from: d.height, to: s.height) else { return nil }
        let c = transform.crop
        var x = 0.0, y = 0.0
        func set(_ edge: PictureTransform.Edge, _ distance: Double) {
            switch transform.nativeEdge(for: edge) {
            case .left: x = Double(c.x) + distance
            case .right: x = Double(c.x + c.width) - distance
            case .top: y = Double(c.y) + distance
            case .bottom: y = Double(c.y + c.height) - distance
            }
        }
        set(.left, a)
        set(.top, b)
        return MarkPoint(x: x, y: y)
    }

    public func nativeWidth(forSheetWidth width: Double) -> Double? {
        converted(abs(width), from: transform.displayed.width, to: transform.oriented.width)
    }

    /// The unscaled width and measured height of upright text in source pixels.
    public struct NoteSize: Sendable {
        public let width: Double
        public let height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    /// The centre follows the picture. The text stays upright, with its original line breaks.
    public func noteFrame(for box: NoteSize, at origin: MarkPoint) -> SceneRect? {
        let s = transform.oriented, d = transform.displayed
        guard box.width > 0, box.height > 0,
              let centre = MarkPoint(x: origin.x + box.width / 2, y: origin.y + box.height / 2),
              let point = scenePoint(for: centre),
              let width = converted(box.width, from: s.width, to: d.width),
              let height = converted(box.height, from: s.height, to: d.height) else { return nil }
        let x = point.x - width / 2, y = point.y - height / 2
        guard x.isFinite, y.isFinite else { return nil }
        return SceneRect(x: x, y: y, width: width, height: height)
    }

    public func noteOrigin(for box: NoteSize, centre: ScenePoint) -> MarkPoint? {
        guard box.width > 0, box.height > 0, let point = nativePoint(for: centre) else { return nil }
        return MarkPoint(x: point.x - box.width / 2, y: point.y - box.height / 2)
    }

    /// The nearest stored origin whose native box fits the source and whose upright box fits the crop.
    public func fittingOrigin(for box: NoteSize, at origin: MarkPoint) -> MarkPoint? {
        let c = transform.crop, source = transform.source
        let turned = !transform.quarterTurns.isMultiple(of: 2)
        func fit(_ value: Double, length: Double, upright: Double, start: Int, span: Int, full: Int) -> Double? {
            guard length > 0, length <= Double(full), upright > 0, upright <= Double(span) else { return nil }
            let low = max(0, Double(start) + (upright - length) / 2)
            let high = min(Double(full) - length, Double(start + span) - (upright + length) / 2)
            guard low <= high else { return nil }
            return min(high, max(low, value))
        }
        guard let x = fit(origin.x, length: box.width, upright: turned ? box.height : box.width,
                          start: c.x, span: c.width, full: source.width),
              let y = fit(origin.y, length: box.height, upright: turned ? box.width : box.height,
                          start: c.y, span: c.height, full: source.height) else { return nil }
        return MarkPoint(x: x, y: y)
    }
}
