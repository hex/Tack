import TackCore

/// The person's note and the exact record they agreed to change. Its coordinates stay in the target's pixels.
@MainActor
public final class NoteDraft {
    public enum Failure: Error, Equatable, Sendable {
        case review
        case field(NoteFormError)

        public var message: String {
            switch self {
            case .review: "The picture or note changed. Review it before applying."
            case .field(let error): error.message
            }
        }
    }

    public var form: NoteForm
    public let folder: FileID
    public let sheet: SheetID
    public private(set) var panel: PanelID?
    public private(set) var original: Mark?
    /// The note on disk, available for comparison even when its words differ.
    public private(set) var current: Mark?
    private var image: ImageRef?
    private var size: PixelSize?
    private var frame: SceneRect?
    /// The picture its origin was worked out from when it went onto another one, nil for the background, and the pictures as they were.
    private var conversion: (source: PanelID?, layout: BoardLayout)?

    init?(_ form: NoteForm, editing mark: Mark?, in status: BoardStatus) {
        guard let shown = status.shown, let sheet = status.shownSheet, status.problem == nil else { return nil }
        let placement = BoardLayout(sheet).placements.first { $0.panel.id == form.panel }
        if form.panel != nil && placement == nil { return nil }
        self.form = form
        folder = shown.folderID
        self.sheet = sheet.id
        panel = form.panel
        original = mark
        image = placement?.panel.image
        size = placement?.panel.size
        read(status)
        if needsReview { return nil }
    }

    public var needsReview: Bool {
        guard frame != nil else { return true }
        guard let original else { return false }
        return current?.isExactly(original) != true
    }

    /// Follow reflow on the original sheet. Keep every field, including incomplete numbers.
    public func read(_ status: BoardStatus) {
        frame = nil
        current = nil
        guard status.problem == nil, status.shown?.folderID == folder,
              let shown = status.shownSheet, shown.id == sheet, form.panel == panel else { return }
        let layout = BoardLayout(shown)
        if let panel {
            guard let place = layout.placements.first(where: { $0.panel.id == panel }),
                  place.panel.image == image, place.panel.size == size else { return }
            frame = place.imageFrame
            form.follow(place.mapping, space: place.nativeSize)
        } else {
            guard !layout.isEmpty else { return }
            frame = layout.bounds
            form.follow(nil, space: layout.bounds.size)
        }
        if let original, let mark = shown.marks.first(where: { $0.id == original.id }),
           mark.panel == original.panel, case .note = mark.shape { current = mark }
    }

    /// Accept only the version the person actually reviewed, retaining their own words.
    @discardableResult
    public func accept(_ reviewed: Mark) -> Bool {
        guard let current, current.isExactly(reviewed) else { return false }
        original = current
        return true
    }

    /// Has the note on `picture` of its sheet, or on the background with nil, at the place it has there, as `status` shows that. What is
    /// typed stays, but for its origin.
    public func retarget(to picture: PanelID?, in status: BoardStatus) throws(Failure) {
        read(status)
        guard let frame, let shown = status.shownSheet else { throw .review }
        let layout = BoardLayout(shown), placement = layout.placements.first { $0.panel.id == picture }
        guard picture == nil || placement != nil, picture != panel else { return }
        let at: ScenePoint
        do throws(NoteFormError) { at = try form.origin() } catch { throw .field(error) }
        let next = placement?.imageFrame ?? layout.bounds
        let origin: ScenePoint
        if form.mapping != nil || placement?.panel.transform.isIdentity == false {
            // The middle stays where it is on the sheet.
            let outline: NotePreview
            do throws(NoteFormError) { outline = try form.outlined() } catch { throw .field(error) }
            let (x, y) = (outline.box.width / 2, outline.box.height / 2)
            let source = layout.placements.first { $0.panel.id == panel }
            guard let middle = MarkPoint(x: outline.note.at.x + x, y: outline.note.at.y + y) else { throw .review }
            let shown = source?.scenePoint(for: middle) ?? ScenePoint(x: middle.x, y: middle.y)
            guard let there = placement.map({ $0.mapping.nativePoint(for: shown) }) ?? MarkPoint(x: shown.x, y: shown.y) else { throw .review }
            origin = ScenePoint(x: there.x - x, y: there.y - y)
        } else {
            origin = ScenePoint(x: frame.minX + at.x - next.minX, y: frame.minY + at.y - next.minY)
        }
        let source = original == nil ? panel : original?.panel
        conversion = source == picture ? nil : (source, layout)
        form.move(to: picture, of: placement?.nativeSize ?? next.size, at: origin)
        (panel, image, size) = (picture, placement?.panel.image, placement?.panel.size)
        read(status)
    }

    /// The note as far as its fields can be read, for the board to show it where its picture lies by now. Nil without words.
    public var preview: StrokeDrawing.Preview? {
        guard frame != nil, let preview = try? form.preview() else { return nil }
        return StrokeDrawing.Preview(shape: .note(preview.note), panel: panel)
    }

    public func sceneOrigin() throws(NoteFormError) -> ScenePoint? {
        guard let frame, let preview = try form.preview() else { return nil }
        let at = preview.note.at
        if let mapping = form.mapping {
            return mapping.noteFrame(for: .init(width: preview.box.width, height: preview.box.height), at: at)?.origin
        }
        return ScenePoint(x: frame.minX + at.x, y: frame.minY + at.y)
    }

    /// The change to write, nil when there is none. An origin worked out between two pictures is refused once when one of them shows
    /// another part or another way round since. One that is gone no longer says anything against it.
    func apply(in status: BoardStatus) throws(Failure) -> MarkChange? {
        read(status)
        guard !needsReview, let shown = status.shownSheet else { throw .review }
        if let (source, before) = conversion {
            let now = BoardLayout(shown)
            func transform(of id: PanelID?, in layout: BoardLayout) -> PictureTransform? {
                layout.placements.first { $0.panel.id == id }?.panel.transform
            }
            guard [source, panel].allSatisfy({ id in
                transform(of: id, in: now).map { $0 == transform(of: id, in: before) } ?? true
            }) else {
                conversion = (source, now)
                throw .review
            }
        }
        let note: Note
        do throws(NoteFormError) {
            guard let value = try form.apply() else { return nil }
            note = value
        } catch { throw .field(error) }
        let change: MarkChange?
        if let original {
            let mark = Mark(id: original.id, panel: panel, shape: .note(note))
            guard !original.isExactly(mark) else { return nil }
            change = panel == original.panel
                ? MarkChange(from: original, to: mark, on: shown) : MarkChange(retargeting: original, to: mark, on: shown)
        } else {
            change = MarkChange(adding: .note(note), to: panel, on: shown)
        }
        guard let change else { throw .review }
        return change
    }
}
