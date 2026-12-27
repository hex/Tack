import TackCore

/// The press on the lower right corner of a single picture, measured from where its upper left corner was in sheet coordinates.
public struct ScaleGesture: Sendable {
    private var sheet: BoardSheet
    private var layout: BoardLayout
    private var floor: SheetSize
    private let picture: PanelID
    private let drag: ScaleDrag
    private let offset: ViewVector
    private var active = true
    public let opposite: ScenePoint
    public private(set) var proposed: PictureTransform?
    public private(set) var preview: BoardLayout?

    /// Pass the layout of the sheet when there is one.
    public init?(on sheet: BoardSheet, laidOut: BoardLayout? = nil, picture: PanelID, pointer: ViewPoint, handle: ViewPoint) {
        let layout = laidOut ?? BoardLayout(sheet)
        guard let place = layout.placements[picture: picture] else { return nil }
        self.sheet = sheet
        self.layout = layout
        floor = sheet.previewFloor(of: layout)
        self.picture = picture
        drag = ScaleDrag(place.panel.transform)
        offset = ViewVector(dx: pointer.x - handle.x, dy: pointer.y - handle.y)
        opposite = place.imageFrame.origin
    }

    /// The same press on `sheet`, wherever the picture lies there by now. Nil once it is gone or shows another way.
    func moved(to sheet: BoardSheet, laidOut layout: BoardLayout) -> ScaleGesture? {
        guard active, let was = self.layout.placements[picture: picture]?.panel, let now = layout.placements[picture: picture]?.panel,
              now.image == was.image, now.transform == was.transform else { return nil }
        var next = self
        next.sheet = sheet
        next.layout = layout
        next.floor = sheet.previewFloor(of: layout)
        next.preview = nil
        next.proposed = nil
        return next
    }

    /// Supply the current view projection of the frozen opposite corner, also on release.
    public mutating func move(to pointer: ViewPoint, opposite: ViewPoint, viewPointsPerPixel zoom: Double) throws -> Void {
        guard active else { return }
        let vector = ViewVector(dx: pointer.x - offset.dx - opposite.x, dy: pointer.y - offset.dy - opposite.y)
        try show { drag throws in try drag.move(fromOpposite: vector, viewPointsPerPixel: zoom) }
    }

    public mutating func typed(_ text: String) throws -> Void {
        guard active else { return }
        try show { drag throws in try drag.typed(text) }
    }

    private mutating func show(_ transform: (ScaleDrag) throws -> PictureTransform) throws -> Void {
        do {
            let next = try transform(drag)
            guard next != proposed else { return }
            preview = try layout.preview(transforms: [picture: next], floor: floor)
            proposed = next
        } catch {
            preview = nil
            proposed = nil
            throw error
        }
    }

    public mutating func cancel() -> Void {
        active = false
        proposed = nil
        preview = nil
    }

    public mutating func release() -> PictureChange? {
        defer { cancel() }
        guard let proposed else { return nil }
        return PictureChange(on: sheet, lead: picture, transforms: [picture: proposed])
    }
}
