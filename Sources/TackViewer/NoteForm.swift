import TackCore

/// The note's text area and the fields beside it.
public enum NoteField: Hashable, Sendable {
    case note, originX, originY, width, size, textColour, fill

    public var name: String {
        switch self {
        case .note: "Note"
        case .originX: MarkField.originX.name
        case .originY: MarkField.originY.name
        case .width: MarkField.width.name
        case .size: "Size"
        case .textColour: "Text Colour"
        case .fill: "Fill"
        }
    }

    /// The corresponding stroke field, if any.
    public var markField: MarkField? {
        switch self {
        case .originX: .originX
        case .originY: .originY
        case .width: .width
        case .textColour: .colour
        case .note, .size, .fill: nil
        }
    }
}

/// A correction and the field to focus. The person may accept a suggested origin or keep editing.
public struct NoteFormError: Error, Equatable, Sendable {
    public let field: NoteField
    public let error: MarkFormError
    public var message: String { error.message }
    public let suggestion: ScenePoint?
    /// Says what taking the suggestion does.
    public var offer: String? { suggestion.map { "Move to (\(decimal($0.x)), \(decimal($0.y)))" } }

    fileprivate init(_ field: NoteField, _ message: String, suggestion: ScenePoint? = nil) {
        self.field = field
        error = MarkFormError(field: field.markField, message: message)
        self.suggestion = suggestion
    }
}

/// The type size and colours for new notes in one window.
public struct NoteStyle: Sendable {
    public private(set) var size = MarkDefaults.noteSize
    public private(set) var color = MarkDefaults.noteColor
    public private(set) var fill = MarkDefaults.noteFill

    public init() {}

    /// Records a new note once the board has accepted it.
    public mutating func created(_ note: Note) {
        size = note.size
        color = note.color
        fill = note.fill
    }
}

/// A note and its measured box, even when it extends beyond the picture or sheet.
public struct NotePreview: Sendable {
    public let note: Note
    public let box: SceneSize
}

/// Where the person begins a note: at its top left corner, in pixels of the picture or of the sheet for the background.
public struct NoteSpot: Equatable, Sendable {
    public let panel: PanelID?
    public let press: MarkPoint
    /// Where the pointer was dragged to, which gives the width; nil for a click, whose note is as wide as its words.
    public let end: MarkPoint?
    public let space: SceneSize
    /// How the picture showed at the press. Nil for the background.
    public internal(set) var mapping: TransformedPlace? = nil
}

/// A note in picture or sheet pixels. Only a new note made with a click follows the width of its text.
@MainActor
public struct NoteForm {
    public private(set) var panel: PanelID?
    public internal(set) var space: SceneSize
    public let fields: [NoteField] = [.originX, .originY, .width, .size, .textColour, .fill]
    private let existing: Bool
    private var automatic: Bool
    private var values: [NoteField: String]
    private var measured: NotePreview?
    /// How the picture it is on shows; nil for one that shows as it is, and for the background.
    private(set) var mapping: TransformedPlace?
    /// Where the top left of the note stays as it grows, from that of the picture on the sheet. The stored origin is of a box that
    /// turns with the picture, so it is another one with each new line. Nil until something of the note changes, and once an origin is
    /// typed.
    private var anchor: ScenePoint?

    /// Both points are in the target's pixels. Only the moving end of a drag stops at the edge.
    public init(press: MarkPoint, to end: MarkPoint? = nil, panel: PanelID?, space: SceneSize, style: NoteStyle = NoteStyle()) {
        self.panel = panel
        self.space = space
        existing = false
        let x = min(space.width, max(0, end?.x ?? press.x))
        automatic = x == press.x
        values = [
            .note: "", .originX: decimal(min(press.x, x)), .originY: decimal(press.y),
            .width: automatic ? "" : decimal(abs(x - press.x)), .size: decimal(style.size.value),
            .textColour: style.color.rawValue, .fill: style.fill.rawValue,
        ]
    }

    public init(_ spot: NoteSpot, style: NoteStyle = NoteStyle()) {
        self.init(press: spot.press, to: spot.end, panel: spot.panel, space: spot.space, style: style)
        guard let mapping = spot.mapping, !mapping.transform.isIdentity,
              let start = mapping.scenePoint(for: spot.press),
              let end = mapping.scenePoint(for: spot.end ?? spot.press),
              let width = mapping.nativeWidth(forSheetWidth: end.x - start.x) else { return }
        self.mapping = mapping
        anchor = ScenePoint(x: min(start.x, end.x) - mapping.frame.minX, y: start.y - mapping.frame.minY)
        automatic = width == 0
        values[.width] = automatic ? "" : decimal(width)
        values[.originX] = decimal(spot.press.x)
    }

    public init(note: Note, panel: PanelID?, space: SceneSize) {
        self.panel = panel
        self.space = space
        existing = true
        automatic = false
        values = [
            .note: note.text.rawValue, .originX: decimal(note.at.x), .originY: decimal(note.at.y),
            .width: decimal(note.width.value), .size: decimal(note.size.value),
            .textColour: note.color.rawValue, .fill: note.fill.rawValue,
        ]
    }

    /// Takes how and where its picture shows now. Its numbers stay.
    mutating func follow(_ place: TransformedPlace?, space: SceneSize) {
        let next = place.flatMap { $0.transform.isIdentity ? nil : $0 }
        if mapping?.transform != next?.transform { anchor = nil }
        (mapping, self.space) = (next, space)
    }

    /// Where the top left of the note shows, from that of its picture. Nil without words, and where the origin itself says it.
    private var corner: ScenePoint? {
        var form = self
        guard let mapping, let shown = try? form.preview(),
              let frame = mapping.noteFrame(for: .init(width: shown.box.width, height: shown.box.height), at: shown.note.at) else { return nil }
        return ScenePoint(x: frame.minX - mapping.frame.minX, y: frame.minY - mapping.frame.minY)
    }

    public func text(for field: NoteField) -> String { values[field]! }

    /// The colours typed; nil for what is none.
    public var textColour: MarkColor? { typedColour(text(for: .textColour)) }
    public var fill: MarkColor? { typedColour(text(for: .fill)) }

    /// Keeps invalid text for correction. Typing a width or dragging the width handle fixes it.
    public mutating func setText(_ value: String, for field: NoteField) {
        switch field {
        case .originX, .originY: anchor = nil
        case .note, .width, .size: anchor = anchor ?? corner
        case .textColour, .fill: break
        }
        values[field] = value
        defer {
            if anchor != nil, let placed = try? preview() {
                values[.originX] = decimal(placed.note.at.x)
                values[.originY] = decimal(placed.note.at.y)
            }
        }
        if field == .width { automatic = false }
        guard automatic, field == .note || field == .size else { return }
        guard let words = NoteText(text(for: .note)), let size = number(text(for: .size)).flatMap(MarkLength.init) else {
            values[.width] = ""
            return
        }
        values[.width] = decimal(MarkDefaults.noteWidth(words, size: size).value)
    }

    /// Moves the note to the origin the person chose.
    public mutating func setOrigin(_ point: ScenePoint) {
        anchor = nil
        values[.originX] = decimal(point.x)
        values[.originY] = decimal(point.y)
    }

    /// Has the note on `panel` from now on, which has `space`, with everything typed but its origin.
    mutating func move(to panel: PanelID?, of space: SceneSize, at origin: ScenePoint) {
        (self.panel, self.space) = (panel, space)
        setOrigin(origin)
    }

    /// Where the numbers place it, also outside of what it is on.
    func origin() throws(NoteFormError) -> ScenePoint {
        ScenePoint(x: try coordinate(.originX), y: try coordinate(.originY))
    }

    /// Blank text has no preview. A move or a colour change leaves the line breaks alone.
    public mutating func preview() throws(NoteFormError) -> NotePreview? {
        guard let words = NoteText(text(for: .note)) else { return nil }
        let x = try coordinate(.originX)
        let y = try coordinate(.originY)
        let width: MarkLength
        let size: MarkLength
        if automatic {
            size = try length(.size)
            width = try length(.width)
        } else {
            width = try length(.width)
            size = try length(.size)
        }
        var note = Note(
            at: MarkPoint(x: x, y: y)!, text: words, size: size, width: width,
            color: try colour(.textColour), fill: try colour(.fill))
        let box: SceneSize
        if let measured, measured.note.width == note.width, measured.note.size == size,
           measured.note.text.rawValue.utf8.elementsEqual(words.rawValue.utf8) {
            box = measured.box
        } else {
            box = SceneSize(width: note.width.value, height: note.measuredHeight)
        }
        if let anchor, let mapping {
            let frame = mapping.frame, oriented = mapping.transform.oriented
            let centre = ScenePoint(x: frame.minX + anchor.x + box.width * frame.size.width / Double(oriented.width) / 2,
                                    y: frame.minY + anchor.y + box.height * frame.size.height / Double(oriented.height) / 2)
            guard let at = mapping.noteOrigin(for: .init(width: box.width, height: box.height), centre: centre),
                  let origin = MarkPoint(x: (at.x * 1e6).rounded() / 1e6, y: (at.y * 1e6).rounded() / 1e6) else {
                throw NoteFormError(.originX, "Choose a point inside the picture.")
            }
            note = Note(at: origin, text: words, size: size, width: width, color: note.color, fill: note.fill)
        }
        let result = NotePreview(note: note, box: box)
        measured = result
        return result
    }

    /// The box of the note with as many words as there are, or of one with a single letter while there are none. Nil while its numbers
    /// cannot be read.
    public var outline: NotePreview? { try? outlined() }

    func outlined() throws(NoteFormError) -> NotePreview {
        var form = self
        if NoteText(text(for: .note)) == nil { form.setText("A", for: .note) }
        guard let outline = try form.preview() else { preconditionFailure("a letter is no text of a note") }
        return outline
    }

    /// Gives nil when a new note is blank. No refusal changes the text or the origin.
    public mutating func apply() throws(NoteFormError) -> Note? {
        guard let preview = try preview() else {
            if existing { throw NoteFormError(.note, "Type a note or use Delete in Select.") }
            return nil
        }
        let note = preview.note, box = preview.box
        let available = mapping.map {
            SceneSize(width: min(space.width, Double($0.transform.oriented.width)), height: min(space.height, Double($0.transform.oriented.height)))
        } ?? space
        let room = "The note is \(decimal(box.width)) × \(decimal(box.height)) pixels. The available space is \(decimal(available.width)) × \(decimal(available.height)) pixels."
        let fit: ScenePoint?
        if let mapping {
            let at = mapping.fittingOrigin(for: .init(width: box.width, height: box.height), at: note.at)
            // The way to the sheet and back can round past the edge the note lies at.
            if let at, abs(at.x - note.at.x) <= 1e-6, abs(at.y - note.at.y) <= 1e-6 {
                return Note(at: at, text: note.text, size: note.size, width: note.width, color: note.color, fill: note.fill)
            }
            fit = at.map { ScenePoint(x: $0.x, y: $0.y) }
        } else {
            fit = space.fittingOrigin(for: box, at: note.at)
        }
        guard let origin = fit else {
            throw NoteFormError(box.width > available.width ? .width : .size, room + " Change the width, size or words.")
        }
        guard origin.x == note.at.x, origin.y == note.at.y else {
            throw NoteFormError(
                origin.x != note.at.x ? .originX : .originY,
                room + " Use origin (\(decimal(origin.x)), \(decimal(origin.y))).", suggestion: origin)
        }
        return note
    }

    private func coordinate(_ field: NoteField) throws(NoteFormError) -> Double {
        guard let value = number(text(for: field)) else {
            throw NoteFormError(field, "\(field.name) must be a finite number.")
        }
        return value
    }

    private func length(_ field: NoteField) throws(NoteFormError) -> MarkLength {
        guard let length = number(text(for: field)).flatMap(MarkLength.init) else {
            throw NoteFormError(field, "\(field.name) must be a positive number.")
        }
        return length
    }

    private func colour(_ field: NoteField) throws(NoteFormError) -> MarkColor {
        guard let colour = typedColour(text(for: field)) else {
            throw NoteFormError(field, "\(field.name) must have six hex digits, with or without #.")
        }
        return colour
    }
}
