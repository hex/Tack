import TackCore

/// A crop proposal can span several drags. Only Apply produces a board change. Until then the board shows the picture as it was, so
/// each drag is measured on that.
public struct CropSession: Sendable {
    private var sheet: BoardSheet
    private var layout: BoardLayout
    private var floor: SheetSize
    private let picture: PanelID
    public let original: PictureTransform
    public private(set) var proposed: PictureTransform
    public private(set) var preview: BoardLayout
    public private(set) var active = true

    private struct Press: Sendable {
        let transform: PictureTransform
        var layout: BoardLayout
        let drag: CropDrag
        let offset: ViewVector
    }

    private var press: Press?
    /// Where the board shows the picture.
    private var place: BoardLayout.Placement { layout.placements[picture: picture]! }
    /// Project this frozen origin again after a pan or zoom.
    public var imageOrigin: ScenePoint { place.imageFrame.origin }
    /// All of the picture, where it lies around the part that the board shows.
    public var source: WholeSource { WholeSource(place) }
    /// Where the part that the proposal keeps lies on the sheet.
    public var kept: SceneRect { place.mapping.frame(of: proposed.crop) }

    /// Pass the layout of the sheet when there is one.
    public init?(on sheet: BoardSheet, laidOut: BoardLayout? = nil, picture: PanelID) {
        let layout = laidOut ?? BoardLayout(sheet)
        guard let place = layout.placements[picture: picture] else { return nil }
        self.sheet = sheet
        self.layout = layout
        floor = sheet.previewFloor(of: layout)
        self.picture = picture
        original = place.panel.transform
        proposed = place.panel.transform
        preview = layout
    }

    /// The same proposal on `sheet`, wherever the picture lies there by now, also in the middle of a drag. Nil once the picture is gone
    /// or shows another way, or cannot show like that there.
    func moved(to sheet: BoardSheet, laidOut layout: BoardLayout) -> CropSession? {
        guard active, let now = layout.placements[picture: picture]?.panel, now.image == place.panel.image, now.transform == original
        else { return nil }
        var next = self
        next.sheet = sheet
        next.layout = layout
        next.floor = sheet.previewFloor(of: layout)
        do {
            next.preview = try next.laidOut(with: proposed)
            if let press {
                let before = try next.laidOut(with: press.transform)
                next.press?.layout = before
            }
        } catch {
            return nil
        }
        return next
    }

    public mutating func begin(_ handle: CropDrag.Handle, pointer: ViewPoint, handle centre: ViewPoint) -> Void {
        guard active, press == nil else { return }
        press = Press(transform: proposed, layout: preview, drag: CropDrag(proposed, handle: handle, shownAs: original),
                      offset: ViewVector(dx: pointer.x - centre.x, dy: pointer.y - centre.y))
    }

    public mutating func move(to point: ViewPoint, imageOrigin: ViewPoint, viewPointsPerPixel zoom: Double) throws -> Void {
        guard let press else { return }
        let handle = ViewPoint(x: point.x - press.offset.dx, y: point.y - press.offset.dy)
        try show(press.drag.move(to: handle, imageOrigin: imageOrigin, viewPointsPerPixel: zoom))
    }

    public mutating func release() -> Void { press = nil }

    public mutating func keyLost() -> Void {
        guard let press else { return }
        proposed = press.transform
        preview = press.layout
        self.press = nil
    }

    public mutating func typed(left: Int, top: Int, right: Int, bottom: Int) throws -> Void {
        guard active, press == nil else { return }
        try show(CropDrag(proposed, handle: .left).typed(left: left, top: top, right: right, bottom: bottom))
    }

    /// False means the arrow was tangential or the edge was at its limit.
    public mutating func nudge(_ direction: FlipDirection, handle: CropDrag.Handle) throws -> Bool {
        guard active, press == nil, let next = try CropDrag(proposed, handle: handle).nudge(direction) else { return false }
        try show(next)
        return true
    }

    private mutating func show(_ next: PictureTransform) throws(SheetFrames.Refusal) -> Void {
        guard next != proposed else { return }
        preview = try laidOut(with: next)
        proposed = next
    }

    private func laidOut(with transform: PictureTransform) throws(SheetFrames.Refusal) -> BoardLayout {
        guard transform != original else { return layout }
        var positions: [PanelID: SheetPosition] = [:]
        if let position = place.panel.position {
            let roundID = place.roundID
            let round = sheet.rounds.first { $0.id == roundID }!
            let width = round.panels.reduce(transform.displayed.width) { widest, panel in
                panel.id == picture ? widest : max(widest, panel.transform.displayed.width)
            }
            let band = BoardLayout.labelBandHeight(cellWidth: width)
            let x = position.x + shift(of: .left, to: transform.crop)
            let y = Int(place.imageFrame.minY) + shift(of: .top, to: transform.crop) - band
            do throws(SheetPosition.Refusal) {
                positions[picture] = try SheetPosition(x: x, y: y, image: transform.displayed, band: band)
            } catch { throw .picture(picture, error) }
        }
        return try layout.preview(positions: positions, transforms: [picture: transform], floor: floor)
    }

    /// Round each distance from the whole image so that widening the crop takes back exactly what narrowing it added.
    private func shift(of edge: PictureTransform.Edge, to crop: PictureTransform.Crop) -> Int {
        func inset(_ area: PictureTransform.Crop) -> Int {
            let pixels = switch original.nativeEdge(for: edge) {
            case .left: area.x
            case .top: area.y
            case .right: original.source.width - area.x - area.width
            case .bottom: original.source.height - area.y - area.height
            }
            return Int((Double(pixels) * original.scale).rounded())
        }
        return inset(crop) - inset(original.crop)
    }

    public mutating func cancel() -> Void {
        press = nil
        active = false
        proposed = original
        preview = layout
    }

    public mutating func apply() -> PictureChange? {
        guard active, press == nil else { return nil }
        active = false
        guard proposed != original else { return nil }
        let position = preview.placements[picture: picture]!.panel.position
        return PictureChange(on: sheet, lead: picture, positions: position.map { [picture: $0] } ?? [:], transforms: [picture: proposed])
    }
}
