import TackCore

/// A change of how each picture selected shows. It stays where it lies.
public enum PictureAdjustment: Hashable, Sendable {
    /// These go by the axes that show, also of a picture that is turned already.
    case turnRight, mirrorHorizontally, mirrorVertically
    /// Has this side as long as that of the picture that leads.
    case match(PictureTransform.Side)
    /// Has it show as its image is stored.
    case reset

    /// How many pictures it takes.
    var least: Int { if case .match = self { 2 } else { 1 } }

    /// How `picture` shows then, with the one that leads as `lead`.
    private func applied(to picture: PictureTransform, lead: PictureTransform) throws(PictureTransform.Refusal) -> PictureTransform {
        switch self {
        case .turnRight: picture.turnedRight()
        case .mirrorHorizontally: picture.mirroredHorizontally()
        case .mirrorVertically: picture.mirroredVertically()
        case .match(let side): try picture.matching(side, of: lead)
        case .reset: picture.reset()
        }
    }

    /// The change that comes of it for the pictures `selected` of `sheet`, laid out as `layout`, and how they lie then. Nil when they
    /// show like that already.
    func change(
        on sheet: BoardSheet, laidOut layout: BoardLayout, selected: Set<PanelID>, lead: PanelID
    ) throws -> (change: PictureChange, shown: BoardLayout)? {
        guard let reference = layout.placements[picture: lead]?.panel.transform else { return nil }
        var transforms: [PanelID: PictureTransform] = [:]
        for picture in selected {
            guard let transform = layout.placements[picture: picture]?.panel.transform else { return nil }
            transforms[picture] = try applied(to: transform, lead: reference)
        }
        guard let change = PictureChange(on: sheet, lead: lead, members: selected, transforms: transforms) else { return nil }
        return (change, try layout.preview(transforms: transforms, floor: sheet.previewFloor(of: layout)))
    }

    /// Says that it was done to `pictures`.
    func done(to pictures: String) -> String {
        switch self {
        case .turnRight: "Turned \(pictures) right"
        case .mirrorHorizontally: "Mirrored \(pictures) horizontally"
        case .mirrorVertically: "Mirrored \(pictures) vertically"
        case .match(.width): "Matched \(pictures) in width"
        case .match(.height): "Matched \(pictures) in height"
        case .reset: "Reset \(pictures)"
        }
    }
}
