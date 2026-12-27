import TackCore

/// A frame of a board's window that reached the screen: what it shows and where.
public struct PresentedFrame: Sendable {
    /// Grows with every frame of the window.
    public let sequence: Int
    public let folder: FileID
    public let sheet: SheetID
    /// The revision of the board whose marks it shows; nil while it shows none.
    public let marks: Revision?
    /// The number of the set of marks it shows, as `MarkOverlay` counts them, and the pixels it drew squares of them in.
    public let generation: Int?
    public let clips: [DevicePixelRect]
    public let board: DrawnBoard

    public init(
        sequence: Int, folder: FileID, sheet: SheetID, marks: Revision?, generation: Int? = nil, clips: [DevicePixelRect] = [], board: DrawnBoard
    ) {
        self.sequence = sequence
        self.folder = folder
        self.sheet = sheet
        self.marks = marks
        self.generation = generation
        self.clips = clips
        self.board = board
    }
}

/// Drawing by hand in one window: the tool, the stroke under the pointer, the one typed as numbers, and the strokes that did not
/// get onto the board, kept to review. Each stroke goes by the frame on the screen, belongs to the folder, the sheet and the
/// picture it began on, and is asked to be written once. So is each change of a mark that is on the board.
public struct StrokeDrawing: Sendable {
    /// A stroke to type or to review, one to add or one of the board typed again.
    public struct Draft: Sendable {
        /// Counts the drafts of a window, so that a reader can tell one from the next.
        public let number: Int
        public fileprivate(set) var form: MarkForm
        /// Why the stroke is not on the board; nil for one typed from the start.
        public let reason: String?
        /// What it is on, as the person saw it.
        public fileprivate(set) var place: String
        /// Whether something of it was typed.
        public fileprivate(set) var isTouched = false
        fileprivate let folder: FileID
        fileprivate let sheet: SheetID
        /// The picture as the person saw it; nil on the background.
        fileprivate var picture: Panel?
        /// The pictures its numbers were worked out between when it went onto another one. Nil for one typed from the start.
        fileprivate var layout: BoardLayout?
        /// The mark of the board it changes, as the person saw it; nil for one to add.
        public fileprivate(set) var original: Mark?
        /// Whether somebody else changed that mark since: the person is to see it beside what they typed.
        fileprivate var isContested = false
        /// Whether `original` is another one by now, which the window did not show yet as the stroke was refused.
        fileprivate var isOutdated = false
        /// Where the stroke is, until another place is typed: exact also where its numbers are of no point the target has.
        fileprivate var placed: MarkReshape?
        /// The first number that is outside of another target chosen; nil once a place is typed there.
        public var misplaced: MarkField? { placed?.invalidFields.first }
    }

    /// What is left to do once a stroke is finished.
    public enum Outcome: Equatable, Sendable {
        case nothing
        case refused(MarkFormError)
        case write(MarkChange, in: FileID)
        /// A note begins there, whose words are typed.
        case note(NoteSpot)
    }

    /// A stroke to show over the board, which no tile of its marks holds yet.
    public struct Preview: Equatable, Sendable {
        public let shape: MarkShape
        /// Nil on the background.
        public let panel: PanelID?

        public var isNote: Bool { if case .note = shape { true } else { false } }

        init(shape: MarkShape, panel: PanelID?) {
            (self.shape, self.panel) = (shape, panel)
        }

        public init(_ mark: Mark) { self.init(shape: mark.shape, panel: mark.panel) }
    }

    /// What a stroke goes on: a picture, or with none the background.
    public struct Space: Equatable, Sendable {
        public let panel: PanelID?
        public let frame: SceneRect
    }

    /// What the window shows.
    private struct Shown {
        let folder: FileID
        let board: Board
        let sheet: BoardSheet
        let layout: BoardLayout

        func has(_ sheet: SheetID, in folder: FileID) -> Bool { folder == self.folder && board.sheets.contains { $0.id == sheet } }

        func mark(_ id: MarkID?) -> Mark? { sheet.marks.first { $0.id == id } }

        /// The pixels of `picture`, or the points of the sheet for the background.
        func size(of picture: PanelID?) -> SceneSize {
            layout.placements.first { $0.panel.id == picture }?.nativeSize ?? layout.bounds.size
        }
    }

    /// The stroke of the press under way.
    private struct Held {
        /// Whether it begins a note. What the pointer draws is then the line from the press to it.
        let isNote: Bool
        var mapping: MarkMapping
        /// The sheet as it was at the press.
        let sheet: BoardSheet
        let folder: FileID
        let size: SceneSize
        var pointer: ViewPoint
        /// Whether the pictures changed under it. What was drawn until then comes back to review when the button is up.
        var isInterrupted = false
    }

    /// A stroke asked to be written.
    private struct Sent {
        enum State {
            case writing
            /// It is on the board from this revision.
            case written(Revision)
            /// Only another reading tells whether this change is on the board.
            case inDoubt(BoardChange)
        }

        let change: MarkChange
        let folder: FileID
        let size: SceneSize
        let place: String
        let picture: Panel?
        var state = State.writing
    }

    private var mode = DrawingMode()
    private var styles = MarkStyles()
    private var shown: Shown?
    private var frame: PresentedFrame?
    private var held: Held?
    private var typed: Draft?
    private var reviews: [Draft] = []
    private var sent: [Sent] = []
    private var draftCount = 0
    /// The note written last, which no frame on the screen shows yet, and the revision it is on the board from.
    private var note: (id: MarkID, preview: Preview, revision: Revision)?
    /// The size and the colours of the next note.
    public private(set) var noteStyle = NoteStyle()

    /// Goes on for the window whose place this one takes: its styles, and the strokes left to review.
    public init(after drawing: StrokeDrawing? = nil) {
        guard let drawing else { return }
        styles = drawing.styles
        noteStyle = drawing.noteStyle
        reviews = drawing.reviews
        sent = drawing.sent.filter { if case .inDoubt = $0.state { true } else { false } }
        draftCount = drawing.draftCount
    }

    // MARK: - The tool

    /// Nil for Select.
    public var tool: MarkTool? { mode.tool }
    public var choice: DrawingMode.Choice { mode.choice }
    /// What follows the pointer from a press; nil in Select.
    private var pointerTool: MarkTool? {
        switch choice {
        case .select: nil
        case .note: .line
        case .stroke(let tool): tool
        }
    }
    /// The background where the sheet has room and no picture.
    public var target: MarkTarget {
        guard choice != .select, let layout = shown?.layout, !layout.isEmpty, layout.placements.isEmpty else { return mode.target }
        return .background
    }
    /// Whether a press that belongs to the tool is under way, a cancelled one included.
    public var isPressing: Bool { mode.pressState != .free }

    public func action(for command: DrawingMode.Command, holder: BoardFocus.Holder, isRowOpen: Bool) -> DrawingMode.Action {
        mode.action(for: command, holder: holder, isRowOpen: isRowOpen)
    }

    /// Nothing during a press.
    public mutating func choose(_ target: MarkTarget) {
        mode.chooseTarget(target)
    }

    /// Nil chooses Select. Nothing during a press. A stroke typed and not applied goes.
    public mutating func choose(_ tool: MarkTool?, selection: inout BoardSelection) {
        guard !isPressing else { return }
        mode.choose(tool, selection: &selection)
        typed = nil
    }

    public mutating func choose(_ choice: DrawingMode.Choice, selection: inout BoardSelection) {
        switch choice {
        case .select: choose(nil, selection: &selection)
        case .note: chooseNote(selection: &selection)
        case .stroke(let tool): choose(tool, selection: &selection)
        }
    }

    /// Has the next press begin a note. Nothing during a press.
    public mutating func chooseNote(selection: inout BoardSelection) {
        guard !isPressing else { return }
        mode.chooseNote(selection: &selection)
        typed = nil
    }

    /// The box of the note the press under way makes, one line high, and its fill. Nil without one, and until it has a width.
    public var noteBox: (frame: SceneRect, fill: MarkColor)? {
        guard let held, held.isNote, held.mapping.isDrag, let frame else { return nil }
        let (press, end) = (held.mapping.points[0], held.mapping.points[held.mapping.points.count - 1])
        let picture = frame.board.layout.placements.first { $0.panel.id == held.mapping.panel }
        func scene(_ point: MarkPoint) -> ScenePoint { picture?.scenePoint(for: point) ?? ScenePoint(x: point.x, y: point.y) }
        // Its words stay upright on a turned picture: the width is the way across the sheet.
        let (from, to) = (scene(press), scene(end)), across = abs(to.x - from.x)
        guard let width = MarkLength(across / (picture?.scaleX ?? 1)), let letter = NoteText("A") else { return nil }
        let line = Note(at: press, text: letter, size: noteStyle.size, width: width, color: noteStyle.color, fill: noteStyle.fill)
        return (
            SceneRect(x: min(from.x, to.x), y: from.y, width: across, height: line.measuredHeight * (picture?.scaleY ?? 1)), noteStyle.fill)
    }

    // MARK: - What the window shows

    /// The window shows `sheet` of `board` now. A change of its pictures interrupts the stroke under the pointer. Another sheet or
    /// folder starts in Select. `isInDoubt` is false once a reading told what came of the last write.
    public mutating func read(_ sheet: BoardSheet?, of board: BoardSnapshot?, isInDoubt: Bool, selection: inout BoardSelection) {
        guard let board, let sheet else {
            leaveSheet(for: nil)
            return
        }
        let next = Shown(folder: board.folderID, board: board.board, sheet: sheet, layout: BoardLayout(sheet))
        if let shown, shown.folder == next.folder, shown.sheet.id == sheet.id {
            mode.read(next.layout, replacing: shown.layout, selection: &selection)
            if held != nil, mode.pressState == .cancelled { held?.isInterrupted = true }
            self.shown = next
        } else {
            leaveSheet(for: next)
        }
        // The person reviews the mark that shows now.
        for index in reviews.indices where reviews[index].isOutdated {
            guard let now = next.mark(reviews[index].original?.id), now != reviews[index].original else { continue }
            (reviews[index].original, reviews[index].isOutdated, reviews[index].isContested) = (now, false, true)
        }
        if !isInDoubt { settle() }
    }

    private mutating func leaveSheet(for next: Shown?) {
        mode.leaveSheet()
        frame = nil
        note = nil
        if held?.isNote == true { held = nil }
        // A stroke goes with the person to no other sheet, but stays to review when its own sheet is what went.
        if let held, next?.has(held.sheet.id, in: held.folder) == true { self.held = nil } else { held?.isInterrupted = true }
        if let typed, typed.isTouched, next?.has(typed.sheet, in: typed.folder) != true {
            review(
                typed.form, MarkRefusal.changed.message!, place: typed.place, folder: typed.folder, sheet: typed.sheet, picture: typed.picture,
                original: typed.original)
        }
        typed = nil
        sent.removeAll { if case .written = $0.state { true } else { false } }
        shown = next
    }

    /// Says of each write that may have landed whether it did.
    private mutating func settle() {
        guard let shown else { return }
        for item in sent {
            guard case .inDoubt(let change) = item.state else { continue }
            if shown.folder == item.folder, change.isMade(on: shown.board) {
                landed(item, at: shown.board.revision)
            } else {
                refuse(item, "Couldn’t \(item.change.from == nil ? "add" : "change") the mark. Review it again.")
            }
        }
    }

    /// `frame` reached the screen. One of another sheet or folder, or that comes after a later one, tells nothing. Gives whether
    /// `previews` can be others now.
    @discardableResult
    public mutating func present(_ frame: PresentedFrame, selection: inout BoardSelection) -> Bool {
        guard let shown, frame.folder == shown.folder, frame.sheet == shown.sheet.id, frame.sequence > self.frame?.sequence ?? .min
        else { return false }
        let moved = frame.board.projection != self.frame?.board.projection || frame.board.viewport != self.frame?.board.viewport
        let (hasStroke, waiting) = (held != nil, sent.count)
        self.frame = frame
        // Under a pointer at rest the picture moves with the zoom.
        if moved, let held { drag(to: held.pointer, selection: &selection) }
        sent.removeAll {
            guard case .written(let revision) = $0.state, let marks = frame.marks else { return false }
            return marks >= revision
        }
        let hadNote = note != nil
        if let note, let marks = frame.marks, marks >= note.revision { self.note = nil }
        return moved && hasStroke || sent.count != waiting || hadNote != (note != nil)
    }

    /// What the stroke under way goes on, or one begun at `point` would. Nil where none can begin.
    public func space(at point: ViewPoint) -> Space? {
        guard let pointerTool, let frame else { return nil }
        let layout = frame.board.layout
        func space(of panel: PanelID?) -> Space? {
            guard let panel else { return Space(panel: nil, frame: layout.bounds) }
            return layout.placements.first { $0.panel.id == panel }.map { Space(panel: panel, frame: $0.imageFrame) }
        }
        if let held { return space(of: held.mapping.panel) }
        guard !isPressing, draft?.reason == nil, let mapping = try? MarkMapping(at: point, in: frame.board, tool: pointerTool, target: target) else { return nil }
        return space(of: mapping.panel)
    }

    /// What a person knows `space` by, on the sheet shown.
    public func name(of space: Space) -> String { shown?.sheet.place(of: space.panel) ?? "" }

    // MARK: - The press

    /// Takes a press on the board, also where nothing can be drawn, and gives the reason for that. A stroke to type or to review
    /// goes first.
    public mutating func press(at point: ViewPoint, clicks: Int, selection: inout BoardSelection) -> MarkRefusal? {
        guard let pointerTool, !isPressing else { return nil }
        let isFree = draft == nil
        mode.press(clicks: clicks, selection: &selection)
        guard isFree, mode.pressState == .held, let shown, let frame, frame.board.layout.places(shown.layout) else { return nil }
        do throws(MarkRefusal) {
            let mapping = try MarkMapping(at: point, in: frame.board, tool: pointerTool, target: target)
            held = Held(
                isNote: choice == .note, mapping: mapping, sheet: shown.sheet, folder: shown.folder, size: shown.size(of: mapping.panel),
                pointer: point)
            return nil
        } catch {
            return error
        }
    }

    public mutating func drag(to point: ViewPoint, selection: inout BoardSelection) {
        guard var held, let frame, !held.isInterrupted else { return }
        held.pointer = point
        do throws(MarkRefusal) {
            try held.mapping.move(to: point, in: frame.board)
        } catch {
            held.isInterrupted = held.mapping.interrupted
        }
        self.held = held
        if held.isInterrupted { mode.cancelPress(selection: &selection) }
    }

    /// The button came up. A stroke the pictures changed under is kept to review, and a note begun over them is not.
    public mutating func release(at point: ViewPoint, selection: inout BoardSelection) -> Outcome {
        drag(to: point, selection: &selection)
        _ = mode.release()
        guard let held else { return .nothing }
        self.held = nil
        guard !held.isNote else {
            guard !held.isInterrupted else { return .nothing }
            let picture = frame?.board.layout.placements.first { $0.panel.id == held.mapping.panel }
            return .note(NoteSpot(
                panel: held.mapping.panel, press: held.mapping.points[0],
                end: held.mapping.isDrag ? held.mapping.points[held.mapping.points.count - 1] : nil, space: held.size,
                mapping: picture?.panel.transform.isIdentity == false ? picture?.mapping : nil))
        }
        let stroke = styles[held.mapping.tool]
        let place = held.sheet.place(of: held.mapping.panel), picture = held.sheet.panel(held.mapping.panel)
        guard !held.isInterrupted else {
            guard held.mapping.isDrag else { return .nothing }
            review(
                MarkForm(mapping: held.mapping, size: held.size, stroke: stroke), MarkRefusal.changed.message!, place: place,
                folder: held.folder, sheet: held.sheet.id, picture: picture)
            return .nothing
        }
        do throws(MarkRefusal) {
            let (shape, panel) = try held.mapping.end(with: stroke)
            return write(shape, to: panel, on: held.sheet, in: held.folder, size: held.size)
        } catch {
            return error.message.map { .refused(MarkFormError(field: nil, message: $0)) } ?? .nothing
        }
    }

    /// Gives up the stroke under the pointer. One the pictures changed under is kept.
    public mutating func cancel(selection: inout BoardSelection) {
        guard mode.pressState == .held else { return }
        held = nil
        mode.cancelPress(selection: &selection)
    }

    private mutating func write(_ shape: MarkShape, to panel: PanelID?, on sheet: BoardSheet, in folder: FileID, size: SceneSize) -> Outcome {
        guard let change = MarkChange(adding: shape, to: panel, on: sheet) else {
            preconditionFailure("a stroke on \(panel?.rawValue ?? "the background") was drawn on sheet \(sheet.id), which has no such picture")
        }
        sent.append(Sent(change: change, folder: folder, size: size, place: sheet.place(of: panel), picture: sheet.panel(panel)))
        return .write(change, in: folder)
    }

    // MARK: - Changing marks of the board

    /// Takes `change`, which the window has written, of a mark on the sheet shown: that shows as it is to be until the marks on the screen
    /// are.
    public mutating func send(_ change: MarkChange) {
        guard let shown, let mark = change.to else { return }
        sent.append(Sent(
            change: change, folder: shown.folder, size: shown.size(of: mark.panel), place: shown.sheet.place(of: mark.panel),
            picture: shown.sheet.panel(mark.panel)))
    }

    /// The sheet shown as the change being written leaves it, for the next one to go on from. Nil while two wait.
    public var sheetToChange: BoardSheet? {
        guard let shown else { return nil }
        let writing = sent.filter { if case .writing = $0.state { true } else { false } }
        guard let change = writing.first?.change else { return shown.sheet }
        guard writing.count == 1 else { return nil }
        return change.isMade(on: shown.board) ? shown.sheet : change.made(on: shown.board)
    }

    /// Whether a change of a mark on the sheet shown is being written.
    public var isWriting: Bool {
        sent.contains { if case .writing = $0.state { $0.folder == shown?.folder } else { false } }
    }

    /// The marks of the sheet shown that `previews` has in place of their records.
    public var replaced: Set<MarkID> {
        guard let shown else { return [] }
        var marks = Set(sent.lazy.filter { sent in
            if case .written = sent.state { return false }
            return sent.folder == shown.folder && sent.change.sheet == shown.sheet.id
        }.compactMap(\.change.from?.id))
        if let draft, let original = draft.original, draftShape != nil, !draft.isContested, shown.mark(original.id)?.isExactly(original) == true {
            marks.insert(original.id)
        }
        return marks
    }

    /// Those marks, and the ones `previews` has that are written and not on the screen yet.
    public var previewed: Set<MarkID> {
        guard let shown else { return [] }
        let written = sent.lazy.filter { $0.folder == shown.folder && $0.change.sheet == shown.sheet.id }.compactMap(\.change.to?.id)
        return replaced.union(written).union([note?.id].compactMap { $0 })
    }

    /// Has the numbers of the stroke `id` of the sheet shown typed. False for a note, and while another stroke is typed or left to review.
    public mutating func edit(_ id: MarkID) -> Bool {
        guard let shown, draft == nil, !isPressing, let mark = shown.mark(id),
              let form = try? MarkForm(shape: mark.shape, panel: mark.panel, size: shown.size(of: mark.panel)) else { return false }
        draftCount += 1
        typed = Draft(
            number: draftCount, form: form, reason: nil, place: shown.sheet.place(of: mark.panel), folder: shown.folder, sheet: shown.sheet.id,
            picture: shown.sheet.panel(mark.panel), layout: shown.layout, original: mark, placed: try? MarkReshape(mark, in: shown.layout))
        return true
    }

    /// Has the stroke of the board that is typed go onto `picture`, or onto the background with nil, at the place it has on the sheet.
    /// Where that is outside of it, its numbers are to be corrected.
    public mutating func retarget(to picture: PanelID?) throws(MarkFormError) {
        guard let draft, let original = draft.original, let shown, picture != draft.form.panel, shown.sheet.has(picture) else { return }
        guard isAsConverted(draft, in: shown.layout) else {
            throw MarkFormError(field: nil, message: MarkRefusal.changed.message!)
        }
        let next: MarkReshape
        var place = draft.placed
        if let previous = place {
            place = try? MarkReshape(previous.mark, in: shown.layout)
        } else {
            var form = draft.form
            let shape = try form.apply()
            place = try? MarkReshape(Mark(id: original.id, panel: form.panel, shape: shape), in: shown.layout)
        }
        do throws(MarkReshape.Failure) {
            guard let moved = try place?.retarget(to: picture) else { throw .invalid(.changed) }
            next = moved
        } catch {
            throw MarkFormError(field: nil, message: error.message)
        }
        var form = try MarkForm(shape: next.mark.shape, panel: picture, size: next.size)
        for field in [MarkField.width, .colour] { form.setText(draft.form.text(for: field), for: field) }
        changeDraft {
            $0.form = form
            $0.placed = next
            $0.layout = shown.layout
            $0.place = shown.sheet.place(of: picture)
            $0.picture = shown.sheet.panel(picture)
            $0.isTouched = true
        }
    }

    // MARK: - The stroke typed or reviewed

    /// The stroke whose numbers show: the one typed, or else the first to review of this sheet, or of one the board no longer has.
    /// Nil during a press.
    public var draft: Draft? { isPressing ? nil : typed ?? reviewIndex.map { reviews[$0] } }

    private var reviewIndex: Int? {
        guard let shown else { return nil }
        return reviews.firstIndex { $0.sheet == shown.sheet.id && $0.folder == shown.folder }
            ?? reviews.firstIndex { !shown.has($0.sheet, in: $0.folder) }
    }

    /// Whether a stroke is typed from the start.
    public var isTyping: Bool { typed != nil }

    /// Whether a stroke of any sheet is left to review.
    public var hasReviews: Bool { !reviews.isEmpty }

    /// The sheet of the board shown that the next stroke to review is on; nil when that shows, and with none.
    public var sheetToReview: SheetID? {
        guard let shown, reviewIndex == nil else { return nil }
        return reviews.first { shown.has($0.sheet, in: $0.folder) }?.sheet
    }

    /// Starts typing a stroke of the tool on `picture`, or on the background with nil.
    public mutating func type(on picture: PanelID?, selection: inout BoardSelection) {
        guard let tool, let shown, draft == nil, !isPressing, picture == nil || shown.sheet.panel(picture) != nil else { return }
        mode.beginAttempt(selection: &selection)
        draftCount += 1
        typed = Draft(
            number: draftCount, form: MarkForm(tool: tool, panel: picture, size: shown.size(of: picture), stroke: styles[tool]), reason: nil,
            place: shown.sheet.place(of: picture), folder: shown.folder, sheet: shown.sheet.id, picture: shown.sheet.panel(picture))
    }

    /// Where a note typed from the start begins, at the top left corner of `picture`, or of the background with nil. Nil when none can.
    public mutating func beginNote(on picture: PanelID?, selection: inout BoardSelection) -> NoteSpot? {
        guard choice == .note, let shown, draft == nil, !isPressing, !shown.layout.isEmpty, picture == nil || shown.sheet.panel(picture) != nil
        else { return nil }
        let place = shown.layout.placements.first { $0.panel.id == picture }
        guard let corner = place.map({ $0.mapping.nativePoint(for: $0.imageFrame.origin) }) ?? MarkPoint(x: 0, y: 0) else { return nil }
        mode.beginAttempt(selection: &selection)
        return NoteSpot(panel: picture, press: corner, end: nil, space: shown.size(of: picture),
                        mapping: place?.panel.transform.isIdentity == false ? place?.mapping : nil)
    }

    private mutating func changeDraft(_ change: (inout Draft) -> Void) {
        if var draft = typed {
            change(&draft)
            typed = draft
        } else if let reviewIndex {
            change(&reviews[reviewIndex])
        }
    }

    public mutating func setText(_ text: String, for field: MarkField) {
        changeDraft {
            $0.form.setText(text, for: field)
            $0.isTouched = true
            if field != .width, field != .colour { $0.placed = nil }
        }
    }

    /// Adds a point to the path of a pen, where its last one is.
    public mutating func addPoint() {
        changeDraft {
            $0.form.addPoint()
            $0.placed = nil
        }
    }

    /// Whether the pictures the numbers of `draft` were worked out between still show the same part the same way round. Numbers typed
    /// for the picture the stroke is on are its own pixels, and stay right.
    private func isAsConverted(_ draft: Draft, in layout: BoardLayout) -> Bool {
        guard let before = draft.layout, let original = draft.original, original.panel != draft.form.panel else { return true }
        return [original.panel, draft.form.panel].allSatisfy { id in
            func transform(in layout: BoardLayout) -> PictureTransform? { layout.placements.first { $0.panel.id == id }?.panel.transform }
            return transform(in: before) == transform(in: layout)
        }
    }

    /// The numbers of the draft for the sheet as it is now, whose background can be of another size than the person saw. Nil once
    /// the picture they are on is another, or it, their sheet or the mark they change is gone.
    private var formToApply: MarkForm? {
        guard let draft, let shown, draft.folder == shown.folder, draft.sheet == shown.sheet.id,
              draft.original == nil || shown.mark(draft.original?.id) != nil else { return nil }
        var form = draft.form
        if let picture = draft.picture {
            guard let now = shown.layout.placements.first(where: { $0.panel.id == picture.id }),
                  now.panel.image == picture.image, now.panel.size == picture.size else { return nil }
            form.fit(to: now.nativeSize, crop: now.nativeCrop)
        } else {
            guard !shown.layout.isEmpty else { return nil }
            form.fit(to: shown.size(of: nil))
        }
        return form
    }

    public var canApply: Bool { formToApply != nil }

    /// Has the draft written on the sheet as it is now. One refused stays with everything typed. So does one of a mark that somebody else
    /// changed since the person saw it, once: they see that one by then.
    public mutating func apply() -> Outcome {
        guard let draft, let shown else { return .nothing }
        guard var form = formToApply else { return .refused(MarkFormError(field: nil, message: MarkRefusal.changed.message!)) }
        guard isAsConverted(draft, in: shown.layout) else {
            changeDraft {
                $0.layout = shown.layout
                $0.placed = nil
                $0.isContested = true
            }
            return .refused(MarkFormError(field: nil, message: MarkRefusal.changed.message!))
        }
        if let original = draft.original, let now = shown.mark(original.id), !now.isExactly(original) {
            changeDraft {
                $0.original = now
                $0.isContested = true
            }
            return .refused(MarkFormError(field: nil, message: "The picture or mark changed. Review it again."))
        }
        do throws(MarkFormError) {
            let shape = try form.apply()
            discard()
            guard let original = draft.original else { return write(shape, to: form.panel, on: shown.sheet, in: shown.folder, size: form.size) }
            let mark = Mark(id: original.id, panel: form.panel, shape: shape)
            guard !mark.isExactly(original) else { return .nothing }
            let change = form.panel == original.panel
                ? MarkChange(from: original, to: mark, on: shown.sheet) : MarkChange(retargeting: original, to: mark, on: shown.sheet)
            guard let change else { preconditionFailure("mark \(mark.id) and its pictures are on sheet \(shown.sheet.id), but no change is made of it") }
            send(change)
            return .write(change, in: shown.folder)
        } catch {
            return .refused(error)
        }
    }

    /// The draft goes, with everything typed.
    public mutating func discard() {
        if typed != nil { typed = nil } else if let reviewIndex { reviews.remove(at: reviewIndex) }
    }

    private mutating func review(
        _ form: MarkForm, _ reason: String, place: String, folder: FileID, sheet: SheetID, picture: Panel?, original: Mark? = nil
    ) {
        draftCount += 1
        let now = original.flatMap { shown?.mark($0.id) }
        let isSame = original.map { now?.isExactly($0) ?? true } ?? true
        reviews.append(Draft(
            number: draftCount, form: form, reason: reason, place: place, folder: folder, sheet: sheet, picture: picture,
            layout: shown?.sheet.id == sheet && shown?.folder == folder ? shown?.layout : nil, original: now ?? original,
            isContested: !isSame, isOutdated: original != nil && isSame))
    }

    // MARK: - What came of a write

    /// What came of `edit`. A stroke refused comes back to review, and a note is as it was. One added leaves its style for the next.
    public mutating func ended(_ edit: BoardEdit, _ outcome: Result<WrittenBoard, EditRefusal>) {
        guard case .mark(let change, _, _) = edit.kind else { return }
        guard let index = sent.firstIndex(where: { $0.change == change }) else {
            if case .success(let written) = outcome { noteLanded(edit, at: written.snapshot.board.revision) }
            return
        }
        switch outcome {
        case .success(let written): landed(sent[index], at: written.snapshot.board.revision)
        case .failure(.mayHaveLanded): sent[index].state = .inDoubt(edit.change)
        case .failure(let refusal): refuse(sent[index], edit.news(of: refusal).message!)
        }
    }

    /// `change` was not asked to be written, for `reason`.
    public mutating func refused(_ change: MarkChange, because reason: String) {
        if let item = sent.first(where: { $0.change == change }) { refuse(item, reason) }
    }

    private mutating func refuse(_ item: Sent, _ reason: String) {
        sent.removeAll { $0.change == item.change }
        guard let mark = item.change.to else { preconditionFailure("the change of a stroke adds no mark") }
        if case .note = mark.shape { return }
        do throws(MarkFormError) {
            review(
                try MarkForm(shape: mark.shape, panel: mark.panel, size: item.size), reason, place: item.place, folder: item.folder,
                sheet: item.change.sheet, picture: item.picture, original: item.change.from)
        } catch {
            preconditionFailure("a stroke was a note: \(error.message)")
        }
    }

    private mutating func noteLanded(_ edit: BoardEdit, at revision: Revision) {
        guard case .mark(let asked, _, _) = edit.kind else { return }
        let change = edit.madeMark ?? asked
        guard let mark = change.to, case .note(let words) = mark.shape else { return }
        if change.from == nil { noteStyle.created(words) }
        guard shown?.folder == edit.folder, shown?.sheet.id == change.sheet else { return }
        note = (mark.id, Preview(shape: mark.shape, panel: mark.panel), revision)
    }

    private mutating func landed(_ item: Sent, at revision: Revision) {
        guard let mark = item.change.to else { preconditionFailure("the change of a stroke adds no mark") }
        let isAdded = item.change.from == nil
        do throws(MarkFormError) {
            if isAdded { try styles.created(mark.shape) }
        } catch {
            preconditionFailure("a stroke was a note: \(error.message)")
        }
        guard let index = sent.firstIndex(where: { $0.change == item.change }) else { return }
        if shown?.folder == item.folder, shown?.sheet.id == item.change.sheet {
            if isAdded { mode.written() }
            sent[index].state = .written(revision)
        } else {
            sent.remove(at: index)
        }
    }

    // MARK: - The preview

    /// The strokes of this sheet to draw over it, in the order they were made: those the marks on the screen do not hold yet,
    /// then the draft as far as it can be read, or the one under the pointer.
    public var previews: [Preview] {
        guard let shown else { return [] }
        var previews = sent.filter { $0.folder == shown.folder && $0.change.sheet == shown.sheet.id }.compactMap(\.change.to).map {
            Preview(shape: $0.shape, panel: $0.panel)
        }
        if let note { previews.append(note.preview) }
        if let held {
            if !held.isNote, let (shape, panel) = try? held.mapping.end(with: styles[held.mapping.tool]) {
                previews.append(Preview(shape: shape, panel: panel))
            }
        } else if let shape = draftShape, let draft {
            previews.append(Preview(shape: shape, panel: draft.form.panel))
        }
        return previews
    }

    /// The draft as far as it can be read; nil while it is a mark of the board that nothing was typed of.
    private var draftShape: MarkShape? {
        guard let draft, draft.original == nil || draft.isTouched || draft.reason != nil, var form = formToApply else { return nil }
        return try? form.apply()
    }
}

extension DrawnBoard {
    /// The ink of `preview` where the frame drew what that is on. Nil when none of it is in view.
    public func ink(of preview: StrokeDrawing.Preview) -> StrokeInk? {
        let picture = preview.panel.flatMap { id in layout.placements.first { $0.panel.id == id } }
        guard picture?.panel.id == preview.panel else { return nil }
        return StrokeInk(
            preview.shape, on: picture, bounds: layout.bounds, origin: scenePoint(at: ViewPoint(x: 0, y: 0)),
            scale: projection.scale / viewport.backingScale, width: viewport.size.width, height: viewport.size.height)
    }
}

extension DrawnBoard {
    /// The ink of `note` on the picture `panel`, or on the background with nil, where the frame drew that. Nil when none of it is in view.
    public func ink(of note: SetNote, on panel: PanelID?) -> NoteInk? {
        let picture = panel.flatMap { id in layout.placements.first { $0.panel.id == id } }
        guard picture?.panel.id == panel else { return nil }
        return NoteInk(
            note, on: picture, bounds: layout.bounds, origin: scenePoint(at: ViewPoint(x: 0, y: 0)),
            scale: projection.scale / viewport.backingScale, width: viewport.size.width, height: viewport.size.height)
    }
}

extension BoardSheet {
    fileprivate func panel(_ id: PanelID?) -> Panel? {
        rounds.lazy.flatMap(\.panels).first { $0.id == id }
    }

    /// Whether a mark can go onto `picture`, or onto the background with nil.
    fileprivate func has(_ picture: PanelID?) -> Bool { picture == nil || panel(picture) != nil }

    /// What a person knows the space of a mark by: the place of the picture on the sheet and its label.
    public func place(of picture: PanelID?) -> String {
        let panels = rounds.flatMap(\.panels)
        guard let index = panels.firstIndex(where: { $0.id == picture }) else { return MarkTarget.background.name }
        return panels[index].place(at: index)
    }
}

/// One of the things a mark on a sheet can be on: a picture, or the background with nil.
public struct MarkPlace: Hashable, Sendable {
    public let name: String
    public let picture: PanelID?

    public init(name: String, picture: PanelID?) {
        (self.name, self.picture) = (name, picture)
    }
}

extension BoardSheet {
    /// All a mark on it can be on, the background first and the pictures in reading order.
    public var markPlaces: [MarkPlace] {
        [MarkPlace(name: MarkTarget.background.name, picture: nil)]
            + rounds.flatMap(\.panels).enumerated().map { MarkPlace(name: $1.place(at: $0), picture: $1.id) }
    }
}

extension Panel {
    /// What a person knows the picture by that `index` others come before on its sheet.
    func place(at index: Int) -> String { "Picture \(index + 1)" + (label.map { " · \($0)" } ?? "") }
}
