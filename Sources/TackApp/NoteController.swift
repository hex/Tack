import AppKit
import TackCore
import TackViewer

/// Shows the note being typed in the window of a board: its words where they will lie, and beside them its numbers. `BoardEditing` has
/// the note, and the window writes it.
@MainActor
final class NoteController {
    private static let inspectorWidth = 290.0
    /// Between the numbers and what they lie beside.
    private static let gap = 12.0

    private let canvas: CanvasView
    private let overlay: BoardOverlay
    /// The part of the view where nothing lies over the board, which both stay in.
    private let clearArea: () -> ViewRect
    /// Holds them over all that floats over the board but what the window says.
    private let place = FloatingView()
    private var draft: NoteDraft?
    private var editor: NoteEditor?
    private var inspector: NoteInspector?
    private var inspectorSize = NSSize.zero
    /// The box of the note as its numbers could be read last, in pixels of what it is on.
    private var box = SceneRect(x: 0, y: 0, width: 1, height: 1)
    private var setting = NoteEditor.Setting(
        box: SceneSize(width: 1, height: 1), size: 1, colour: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)
    /// The board as it was drawn last; nil before the first time.
    private var drawn: DrawnBoard?
    /// What a note of the board can go onto.
    var places: () -> [MarkPlace] = { [] }
    /// The note is to go onto this picture, or onto the background with nil.
    var onRetarget: (PanelID?) -> Void = { _ in }
    /// The note is to be written, or given up.
    var onApply: () -> Void = {}
    var onCancel: () -> Void = {}

    init(over canvas: CanvasView, overlay: BoardOverlay, clearArea: @escaping () -> ViewRect) {
        self.canvas = canvas
        self.overlay = overlay
        self.clearArea = clearArea
    }

    /// Has both lie over what is in `content` by now.
    func fill(_ content: NSView) {
        place.frame = content.bounds
        place.autoresizingMask = [.width, .height]
        content.addSubview(place)
        // What they do not take goes to the canvas, as with the controls.
        place.nextResponder = canvas
    }

    var isTyping: Bool { draft != nil }

    /// Whether `press` is on the words or the numbers.
    func isInside(_ press: NSEvent) -> Bool {
        [editor, inspector].contains { $0.map { $0.bounds.contains($0.convert(press.locationInWindow, from: nil)) } ?? false }
    }

    func endComposition() { editor?.endComposition() }

    // MARK: - The note

    /// Shows `draft` as it is now. `place` is what it is on, and `isWriting` whether it is being written. A note that begins
    /// gets the keyboard, in its numbers when `isExact`.
    func show(_ draft: NoteDraft, on place: String, isWriting: Bool, isExact: Bool) {
        if self.draft !== draft { close() }
        if self.draft == nil { open(draft, on: place, isExact: isExact) }
        inspector?.show(place: place, of: draft.panel)
        editor?.isEditable = !isWriting
        inspector?.allowChanges(!isWriting)
        refresh()
    }

    private func open(_ draft: NoteDraft, on place: String, isExact: Bool) {
        self.draft = draft
        let editor = NoteEditor(draft.form.text(for: .note)) { [weak self] text in
            self?.change { $0.setText(text, for: .note) }
        } onApply: { [weak self] in
            self?.onApply()
        } onCancel: { [weak self] in
            self?.onCancel()
        }
        let inspector = NoteInspector(isOnBoard: draft.original != nil) { [weak self] in
            self?.places() ?? []
        } onRetarget: { [weak self] in
            self?.inspector?.takeBackRefusal()
            self?.onRetarget($0)
        } onType: { [weak self] text, field in
            self?.change { $0.setText(text, for: field) }
        } onMove: { [weak self] origin in
            self?.change { $0.setOrigin(origin) }
            self?.editor?.takeKeyboard()
        } onReview: { [weak self] mark in
            self?.draft?.accept(mark)
            self?.inspector?.takeBackRefusal()
            self?.refresh()
        } onApply: { [weak self] in
            self?.onApply()
        } onCancel: { [weak self] in
            self?.onCancel()
        }
        (self.editor, self.inspector) = (editor, inspector)
        editor.onLeave = { [weak inspector] in $0 ? inspector?.takeKeyboardFromBehind() : inspector?.takeKeyboard() }
        inspector.onLeave = { [weak editor] in editor?.takeKeyboard() }
        inspector.onResize = { [weak self] in self?.fitInspector() }
        self.place.addSubview(editor)
        self.place.addSubview(inspector)
        refresh()
        fitInspector()
        inspector.fade.show(true)
        if isExact { inspector.takeKeyboard() } else { editor.takeKeyboard() }
        announce("Note on \(place)")
    }

    /// Nothing is typed any more. The keyboard goes back to the board when one of them had it.
    func close() {
        guard draft != nil else { return }
        draft = nil
        let hadKeyboard = editor?.hasKeyboard == true || inspector?.hasKeyboard == true
        if hadKeyboard { canvas.window?.makeFirstResponder(canvas) }
        editor?.removeFromSuperview()
        if let inspector { inspector.fade.show(false) { inspector.removeFromSuperview() } }
        (editor, inspector) = (nil, nil)
        overlay.show(note: nil)
    }

    /// Does `change` to the note.
    private func change(_ change: (inout NoteForm) -> Void) {
        guard let draft else { return }
        change(&draft.form)
        inspector?.takeBackRefusal()
        refresh()
    }

    /// Shows the note as it is typed now. What cannot be read stays as it was.
    private func refresh() {
        guard let draft else { return }
        overlay.show(note: draft.preview)
        let form = draft.form
        inspector?.show(form, current: draft.needsReview ? draft.current : nil)
        if let colour = form.textColour { setting.colour = colour }
        if let fill = form.fill { setting.fill = fill }
        if let note = form.outline {
            setting.size = note.note.size.value
            setting.box = note.box
            box = SceneRect(x: note.note.at.x, y: note.note.at.y, width: note.box.width, height: note.box.height)
        }
        lie()
    }

    /// Says why the note is not applied, and has the field that is about typed again.
    func refuse(_ failure: NoteDraft.Failure) {
        guard case .field(let error) = failure else {
            inspector?.refuse(failure.message)
            return
        }
        inspector?.refuse(error.message, for: error)
        if error.field == .note { editor?.takeKeyboard() } else { inspector?.takeKeyboard(at: error.field) }
    }

    /// Says why the note was not written.
    func refuse(_ reason: String) { inspector?.refuse(reason) }

    // MARK: - Where they lie

    /// A frame of the board was drawn, and both go with it.
    func follow(_ frame: DrawnBoard) {
        drawn = frame
        guard draft != nil else { return }
        lie()
        editor?.keepInStep(with: canvas)
    }

    /// The window has more or less room for them.
    func fit() {
        guard draft != nil else { return }
        fitInspector()
    }

    private func fitInspector() {
        guard let inspector else { return }
        let width = min(Self.inspectorWidth, clearArea().width)
        inspectorSize = NSSize(width: width, height: inspector.fit(width: width))
        lie()
    }

    /// Puts the words over the note as its picture is now, and the numbers beside that picture, or where it leaves no room for them
    /// beside, below or above the words. Without the picture both stay where they are.
    private func lie() {
        guard let draft, let editor, let inspector, let drawn else { return }
        let area = clearArea()
        let placement = drawn.layout.placements.first { $0.panel.id == draft.panel }
        if draft.panel == nil || placement != nil {
            // On a picture as the board draws it there: upright and as large as that shows, with its middle on the same pixel.
            let frame = placement.flatMap { placement in
                MarkPoint(x: box.minX, y: box.minY).flatMap {
                    placement.mapping.noteFrame(for: .init(width: box.size.width, height: box.size.height), at: $0)
                }
            } ?? box
            let zoom = drawn.projection.scale / drawn.viewport.backingScale * frame.size.width / box.size.width
            editor.lie(at: drawn.viewPoint(of: frame.origin), zoom: zoom, in: area, of: canvas, as: setting)
        }
        let size = ViewSize(width: inspectorSize.width, height: inspectorSize.height)
        let picture = placement.map { drawn.viewRect(of: $0.imageFrame) }
        let hasSide = picture.map {
            $0.maxX + Self.gap + size.width <= area.maxX || $0.x - Self.gap - size.width >= area.x
        } ?? false
        let frame: ViewRect
        if hasSide, let picture {
            frame = area.place(size, beside: picture, gap: Self.gap)
        } else {
            let words = canvas.convert(editor.frame, from: place)
            frame = area.place(
                size, clearOf: ViewRect(x: words.minX, y: words.minY, width: words.width, height: words.height), gap: Self.gap)
        }
        let next = place.backingAlignedRect(place.convert(NSRect(frame), from: canvas), options: .alignAllEdgesNearest)
        if inspector.frame != next { inspector.frame = next }
    }
}
