import TackCore

/// The one owner of a press in Select. A wait leaves the selection and the view alone: a mark lies there that is not painted yet.
public enum MarkPress: Equatable, Sendable {
    case control, field, comment(Int64), chip(RoundID)
    case handle(MarkID, MarkHandle.Kind), mark(MarkID)
    case place(BoardPlace), wait

    /// Pass actual hits from the window and only visible pins. The generation is the one the sheet expects, and `isInkComing` says
    /// whether what of it is not on the screen comes there by itself. What lies under a mark that never does is there to press.
    public static func resolve(
        at point: ViewPoint, in board: DrawnBoard, sheet: BoardSheet, folder: FileID, generation: Int?, ink: PresentedInk,
        control: Bool = false, field: Bool = false, pins: [PinBadge] = [], chosen: Int64? = nil,
        isInkComing: Bool = true, badge: Int64? = nil, chip: RoundID? = nil, selected: MarkID? = nil, penPoint: Int? = nil
    ) -> MarkPress {
        if control { return .control }
        if field { return .field }
        if let number = PinBadge.hit(point, in: pins, chosen: chosen) ?? badge { return .comment(number) }
        if let chip { return .chip(chip) }
        guard !sheet.marks.isEmpty else { return .place(board.place(at: point)) }
        let frame = ink.frame(folder: folder, sheet: sheet.id, generation: generation)
        // The view moved since: what is under the point then is another place.
        if let frame, !frame.isDrawn(as: board) { return .wait }
        let layout = board.layout
        let presented = frame.flatMap { $0.matches(layout) ? $0 : nil }
        if let selected, let mark = sheet.marks.first(where: { $0.id == selected }),
           let reshape = try? MarkReshape(mark, in: layout),
           let handle = reshape.handle(at: point, in: board, penPoint: penPoint) {
            return .handle(selected, handle)
        }
        guard let id = MarkHit.at(board.scenePoint(at: point), marks: sheet.marks, layout: layout,
                                  scale: board.projection.scale, backingScale: board.viewport.backingScale) else {
            return .place(board.place(at: point))
        }
        if presented?.covers(point) == true { return .mark(id) }
        return isInkComing ? .wait : .place(board.place(at: point))
    }
}
