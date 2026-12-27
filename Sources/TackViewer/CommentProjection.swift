import TackCore

/// Temporary marks for the selected comment. The painter maps their picture pixels through this layout.
public struct CommentProjection: Equatable, Sendable {
    public let marks: [Mark]
    /// The box around `clips`.
    public let clip: SceneRect
    /// The parts of the picture that show, on the sheet. None overlaps another.
    public let clips: [SceneRect]

    /// What the person draws shows also while the pins are away.
    public init?(_ session: CommentDrawingSession, in layout: BoardLayout) {
        self.init(session.shapes, on: session.ink.picture, target: session.ink.target, in: layout, hidden: false)
    }

    public init?(_ draft: BoardEditing.CommentDraft, in layout: BoardLayout, hidesPins: Bool, allSheets: Bool) {
        self.init(draft.drawings, on: draft.picture, target: draft.target, in: layout, hidden: hidesPins || allSheets)
    }

    public init?(_ review: CommentReview, in layout: BoardLayout, hidesPins: Bool, allSheets: Bool) {
        self.init(review.item.drawings, on: review.item.panel, target: review.target, in: layout, hidden: hidesPins || allSheets)
    }

    public init?(_ row: CommentList.Row, in layout: BoardLayout, hidesPins: Bool, allSheets: Bool) {
        self.init(row.item.drawings, on: row.item.panel, target: row.target, in: layout, hidden: hidesPins || allSheets)
    }

    private init?(_ drawings: [CommentDrawing], on panel: PanelID, target: CommentTarget, in layout: BoardLayout, hidden: Bool) {
        guard !hidden, !drawings.isEmpty, let place = layout.placements.first(where: { $0.panel.id == panel }),
              place.panel.image == target.image, place.panel.size == target.size else { return nil }
        let visible = layout.hasPictureEdits ? layout.exposure[panel]?.image.rectangles ?? [] : [place.imageFrame]
        guard let first = visible.first else { return nil }
        clips = visible
        clip = visible.dropFirst().reduce(first) { $0.union($1) }
        marks = drawings.map { $0.mark(on: panel) }
    }
}
