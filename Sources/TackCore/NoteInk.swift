import CoreGraphics

/// A note with its text set in lines, which takes the time: made once, it is drawn at any scale and wherever the note lies.
public struct SetNote {
    public let note: Note
    let lines: NoteLines
    private let key: NoteLinesKey

    /// Takes the lines `previous` has when `note` wraps as that one does.
    public init(_ note: Note, after previous: SetNote? = nil) {
        self.note = note
        key = NoteLinesKey(note)
        lines = if let previous, previous.key == key { previous.lines } else { NoteLines(note) }
    }

    /// Whether `other` looks the same, wherever it lies.
    public func looks(like other: SetNote) -> Bool { key == other.key && note.fill == other.note.fill }
}

/// The box and the words of one note, for a view to draw over a board as `MarkPainter` paints a note that is on it.
public struct NoteInk {
    private static let mark = MarkID.generate()

    /// The whole box.
    public let box: CGRect
    /// The part of it that shows: nothing is painted outside the picture the note is on, or outside the view.
    public let clip: CGRect
    private let layout: NoteLayout

    /// `set` on `picture`, or with none on a sheet of these `bounds`, in a view of this size that shows `origin` at its corner and
    /// `scale` points for each pixel of the sheet. Nil where it misses the view or reaches too far to draw.
    public init?(
        _ set: SetNote, on picture: BoardLayout.Placement?, bounds: SceneRect, origin: ScenePoint, scale: Double, width: Double,
        height: Double
    ) {
        let context = MarkSpaceInContext(
            mark: Self.mark, placement: picture, region: nil, origin: origin, scale: scale, background: bounds)
        guard let space = context.clip, context.refusal(of: .note(set.note)) == nil else { return nil }
        layout = NoteLayout(set.note, lines: set.lines, in: context)
        box = layout.box
        clip = box.intersection(space).intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clip.isEmpty else { return nil }
    }

    /// Draws it into `context`, in points of the view, whose y grows down.
    public func draw(into context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: clip)
        layout.draw(into: context)
    }
}
