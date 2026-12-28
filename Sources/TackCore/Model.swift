import Foundation

/// A panel's id: "p-" followed by a lowercase UUID.
public struct PanelID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        guard isPrefixedUUID(rawValue, prefix: "p-") else { return nil }
        self.rawValue = rawValue
    }

    public static func generate() -> PanelID {
        PanelID(unchecked: "p-" + UUID().uuidString.lowercased())
    }

    private init(unchecked rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// A round's id: "r-" followed by a lowercase UUID.
public struct RoundID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        guard isPrefixedUUID(rawValue, prefix: "r-") else { return nil }
        self.rawValue = rawValue
    }

    public static func generate() -> RoundID {
        RoundID(unchecked: "r-" + UUID().uuidString.lowercased())
    }

    private init(unchecked rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

private func isPrefixedUUID(_ text: String, prefix: String) -> Bool {
    guard text.hasPrefix(prefix) else { return false }
    let uuid = text.dropFirst(prefix.count)
    return uuid == uuid.lowercased() && UUID(uuidString: String(uuid)) != nil
}

/// The SHA-256 of an image file's stored bytes, as 64 lowercase hex characters.
public struct ImageDigest: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        guard rawValue.utf8.count == 64,
              rawValue.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) })
        else { return nil }
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// A stored image inside a board folder: "images/<digest>.<extension>".
public struct ImageRef: Hashable, Sendable, CustomStringConvertible {
    public let digest: ImageDigest
    /// Lowercase letters and digits, 1 to 8 of them, without the dot.
    public let fileExtension: String

    public init?(digest: ImageDigest, fileExtension: String) {
        guard (1...8).contains(fileExtension.utf8.count),
              fileExtension.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x7a).contains($0) })
        else { return nil }
        self.digest = digest
        self.fileExtension = fileExtension
    }

    /// Parses the form board.json stores, "images/<digest>.<extension>", and nothing else.
    public init?(path: String) {
        let prefix = "images/"
        guard path.hasPrefix(prefix) else { return nil }
        let name = path.dropFirst(prefix.count)
        guard let dot = name.firstIndex(of: "."),
              let digest = ImageDigest(rawValue: String(name[..<dot]))
        else { return nil }
        self.init(digest: digest, fileExtension: String(name[name.index(after: dot)...]))
    }

    public var path: String { "images/\(digest.rawValue).\(fileExtension)" }

    public var description: String { path }
}

/// An image's size in pixels. Each side is from 1 to 16384, the Metal texture limit.
public struct PixelSize: Hashable, Sendable {
    public static let maxSide = 16384

    public let width: Int
    public let height: Int

    public init?(width: Int, height: Int) {
        guard (1...Self.maxSide).contains(width), (1...Self.maxSide).contains(height) else { return nil }
        self.width = width
        self.height = height
    }
}

/// How many panels a round places per row: 1 or more.
public struct ColumnCount: Hashable, Sendable {
    public let value: Int

    public init?(_ value: Int) {
        guard value >= 1 else { return nil }
        self.value = value
    }
}

/// The board's revision. Every transaction raises it by exactly 1; a new board starts at 0.
public struct Revision: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let value: UInt64

    public init(_ value: UInt64) {
        self.value = value
    }

    /// The highest revision board.json holds: its reader takes a signed 64-bit whole number.
    public static let last = Revision(UInt64(Int64.max))

    public var next: Revision {
        precondition(self < Self.last, "revision \(value) is the last board.json holds: a change to it is refused first")
        return Revision(value + 1)
    }

    public var description: String { String(value) }

    public static func < (lhs: Revision, rhs: Revision) -> Bool { lhs.value < rhs.value }
}

public struct Panel: Hashable, Sendable {
    public let id: PanelID
    /// Absent when the panel has none; never empty.
    public let label: String?
    public let image: ImageRef
    public let size: PixelSize

    /// The top left of the label band in sheet pixels, absent on the grid.
    public let position: SheetPosition?

    /// The part of the original shown on the sheet, its orientation and its displayed size.
    public let transform: PictureTransform

    public init(
        id: PanelID, label: String?, image: ImageRef, size: PixelSize, position: SheetPosition? = nil,
        transform: PictureTransform? = nil
    ) {
        precondition(transform == nil || transform?.source == size, "a transform belongs to its original image")
        precondition(label != "", "a panel label is absent or non-empty")
        self.id = id
        self.label = label
        self.image = image
        self.size = size
        self.position = position
        // Every original fits at unit scale.
        self.transform = transform ?? (try! PictureTransform(source: size))
    }

    func transformed(by transform: PictureTransform) -> Panel {
        Panel(id: id, label: label, image: image, size: size, position: position, transform: transform)
    }

    func placed(at position: SheetPosition?) -> Panel {
        Panel(id: id, label: label, image: image, size: size, position: position, transform: transform)
    }
}

/// A picture or a round of a sheet.
public enum BoardObject: Hashable, Sendable {
    case picture(PanelID)
    case round(RoundID)

    /// Its id as board.json has it.
    public var id: String {
        switch self {
        case .picture(let id): id.rawValue
        case .round(let id): id.rawValue
        }
    }
}

/// The label of a picture or a round, never empty. Two are the same only byte for byte: strings that compare equal can
/// spell a letter with other code points, which a font may draw otherwise.
public struct BoardLabel: Hashable, Sendable, CustomStringConvertible {
    public let text: String

    public init?(_ text: String) {
        guard !text.isEmpty else { return nil }
        self.text = text
    }

    /// Whether it has no line break and no control character in it.
    public var isOneLine: Bool { hasNoLineBreakOrControl(text) }

    public var description: String { text }

    public static func == (left: BoardLabel, right: BoardLabel) -> Bool { left.text.utf8.elementsEqual(right.text.utf8) }

    public func hash(into hasher: inout Hasher) {
        for byte in text.utf8 { hasher.combine(byte) }
    }
}

/// Whether `text` holds no line break and no control character.
private func hasNoLineBreakOrControl(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { ![.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
}

/// Panels added by one `add`, laid out together in a grid.
public struct Round: Hashable, Sendable {
    public let id: RoundID
    /// What the round is called, on one line; absent when it has no label. No picture of the board shows it.
    public let label: BoardLabel?
    public let columns: ColumnCount
    /// Never empty.
    public let panels: [Panel]

    public init?(id: RoundID, label: BoardLabel? = nil, columns: ColumnCount, panels: [Panel]) {
        precondition(label?.isOneLine ?? true, "a round's label is one line")
        guard !panels.isEmpty else { return nil }
        self.id = id
        self.label = label
        self.columns = columns
        self.panels = panels
    }

    /// The round with `label` as the label of `object`, when that is this round or a picture in it.
    func labelling(_ object: BoardObject, _ label: BoardLabel?) -> Round {
        let panels = panels.map { panel in
            guard object == .picture(panel.id) else { return panel }
            return Panel(id: panel.id, label: label?.text, image: panel.image, size: panel.size, position: panel.position, transform: panel.transform)
        }
        // It has as many panels as before.
        return Round(id: id, label: object == .round(id) ? label : self.label, columns: columns, panels: panels)!
    }
}

/// A label given to a picture or a round by hand, and the one it takes the place of. Nil is no label.
public struct LabelChange: Hashable, Sendable {
    public let object: BoardObject
    public let sheet: SheetID
    public let from: BoardLabel?
    public let to: BoardLabel?

    public init(_ object: BoardObject, on sheet: SheetID, from: BoardLabel?, to: BoardLabel?) {
        self.object = object
        self.sheet = sheet
        self.from = from
        self.to = to
    }

    /// The change that takes this one back.
    public var reversed: LabelChange { LabelChange(object, on: sheet, from: to, to: from) }
}

/// A mark's id: "m-" followed by a lowercase UUID. Tack supplies it when a create omits it.
public struct MarkID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        guard isPrefixedUUID(rawValue, prefix: "m-") else { return nil }
        self.rawValue = rawValue
    }

    static func generate() -> MarkID {
        MarkID(uuid: UUID())
    }

    private init(uuid: UUID) {
        rawValue = "m-" + uuid.uuidString.lowercased()
    }

    public var description: String { rawValue }
}

/// A point of a mark in pixels, x growing to the right and y growing down. Both are finite.
public struct MarkPoint: Hashable, Sendable {
    public let x: Double
    public let y: Double

    public init?(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return nil }
        self.x = x
        self.y = y
    }
}

/// A positive finite length in pixels: a stroke's width, a note's width or its text size.
public struct MarkLength: Hashable, Sendable {
    public let value: Double

    public init?(_ value: Double) {
        guard value.isFinite, value > 0 else { return nil }
        self.value = value
    }
}

/// A colour: "#" and six lowercase hex digits.
public struct MarkColor: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    /// Takes "#" and six hex digits in either case, and keeps them lowercase.
    public init?(_ text: String) {
        let digits = text.utf8.dropFirst()
        guard text.utf8.first == UInt8(ascii: "#"), digits.count == 6,
              digits.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x46).contains($0) || (0x61...0x66).contains($0) })
        else { return nil }
        rawValue = text.lowercased()
    }

    public var description: String { rawValue }
}

/// A note's text, exactly as given, whitespace and newlines included. Never only whitespace and newlines.
public struct NoteText: Hashable, Sendable {
    public let rawValue: String

    public init?(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        rawValue = text
    }
}

public struct Stroke: Hashable, Sendable {
    public let width: MarkLength
    public let color: MarkColor

    public init(width: MarkLength, color: MarkColor) {
        self.width = width
        self.color = color
    }
}

/// Text in a filled box whose top left corner is `at`.
public struct Note: Hashable, Sendable {
    public let at: MarkPoint
    public let text: NoteText
    /// The text's size.
    public let size: MarkLength
    /// The box's width.
    public let width: MarkLength
    /// The text's colour.
    public let color: MarkColor
    /// The box's colour.
    public let fill: MarkColor

    public init(at: MarkPoint, text: NoteText, size: MarkLength, width: MarkLength, color: MarkColor, fill: MarkColor) {
        self.at = at
        self.text = text
        self.size = size
        self.width = width
        self.color = color
        self.fill = fill
    }
}

/// Opposite corners of a box, which differ on both axes.
public struct MarkBox: Hashable, Sendable {
    public let from: MarkPoint
    public let to: MarkPoint

    public init?(from: MarkPoint, to: MarkPoint) {
        guard from.x != to.x, from.y != to.y else { return nil }
        self.from = from
        self.to = to
    }
}

/// The two endpoints of a segment, which differ.
public struct MarkSegment: Hashable, Sendable {
    public let from: MarkPoint
    public let to: MarkPoint

    public init?(from: MarkPoint, to: MarkPoint) {
        guard from != to else { return nil }
        self.from = from
        self.to = to
    }
}

/// A pen stroke's points in order: at least two, and at least one pair in a row that differ.
public struct MarkPath: Hashable, Sendable {
    public let points: [MarkPoint]

    public init?(_ points: [MarkPoint]) {
        guard points.count >= 2, zip(points, points.dropFirst()).contains(where: { $0 != $1 }) else { return nil }
        self.points = points
    }
}

public enum MarkShape: Hashable, Sendable {
    case note(Note)
    /// The ellipse that fills the box.
    case circle(MarkBox, Stroke)
    case rect(MarkBox, Stroke)
    case line(MarkSegment, Stroke)
    case dashed(MarkSegment, Stroke)
    /// An arrow from the segment's `from` to its tip, `to`.
    case arrow(MarkSegment, Stroke)
    case pen(MarkPath, Stroke)
}

/// A mark over the board. On a panel, its points are pixels of that panel's image at its original
/// size, from the image's top left corner; otherwise they are board pixels, as the layout's.
public struct Mark: Hashable, Sendable {
    public let id: MarkID
    /// The panel the mark is on; nil for a mark on the board.
    public let panel: PanelID?
    public let shape: MarkShape

    public init(id: MarkID, panel: PanelID?, shape: MarkShape) {
        self.id = id
        self.panel = panel
        self.shape = shape
    }
}

/// A sheet's id: "s-" followed by a lowercase UUID.
public struct SheetID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        guard isPrefixedUUID(rawValue, prefix: "s-") else { return nil }
        self.rawValue = rawValue
    }

    /// The id of the first sheet of every board Tack makes, and of the one sheet of a format 2 board.
    public static let initial = SheetID(rawValue: "s-00000000-0000-4000-8000-000000000000")!

    static func generate() -> SheetID {
        SheetID(unchecked: "s-" + UUID().uuidString.lowercased())
    }

    private init(unchecked rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// A sheet's name: not blank, with no whitespace at either end and no line break or control character
/// in it. Canonically equivalent names are one name, and case matters.
public struct SheetName: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count == text.unicodeScalars.count, hasNoLineBreakOrControl(text)
        else { return nil }
        rawValue = text
    }

    /// The name of a board's first sheet when its maker gives none, and of the one sheet of a format 2 board.
    public static let initial = SheetName("Sheet 1")!

    public var description: String { rawValue }
}

/// Which sheet of a board is meant.
public enum SheetTarget: Hashable, Sendable {
    /// The board's one sheet. On a board with several it means none of them.
    case only
    case named(SheetName)
    case id(SheetID)
}

/// Where an add puts its round.
public enum AddTarget: Hashable, Sendable {
    case sheet(SheetTarget)
    /// A sheet of this name, made for the round in the same transaction and placed after the others.
    case newSheet(SheetName)
}

/// The two sides of a sheet in whole scene pixels, each from 0 to `maxSide`.
public struct SheetSize: Hashable, Sendable {
    /// The largest side: a `Double`, which the layout's places are, holds every whole number up to it exactly.
    public static let maxSide = (1 << 53) - 1
    public static let zero = SheetSize(unchecked: 0, 0)

    public let width: Int
    public let height: Int

    public init?(width: Int, height: Int) {
        guard (0...Self.maxSide).contains(width), (0...Self.maxSide).contains(height) else { return nil }
        self.init(unchecked: width, height)
    }

    private init(unchecked width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }
}

/// One sheet of a board. Its rounds stack top to bottom in order.
public struct BoardSheet: Hashable, Sendable {
    public let id: SheetID
    public let name: SheetName
    public let rounds: [Round]
    /// In layer order, the first drawn first.
    public let marks: [Mark]
    /// The size the sheet has at least, however little of it its rounds take: it keeps under the marks on the board
    /// itself the room they had when pictures leave. Zero on a sheet with no such mark.
    public let minimumSize: SheetSize

    /// `minimumSize` counts only on a sheet with a mark on the board itself.
    init(id: SheetID, name: SheetName, rounds: [Round], marks: [Mark], minimumSize: SheetSize = .zero) {
        self.id = id
        self.name = name
        self.rounds = rounds
        self.marks = marks
        self.minimumSize = marks.contains { $0.panel == nil } ? minimumSize : .zero
    }

    /// Whether nothing is on it: no picture and no mark.
    public var isEmpty: Bool { rounds.isEmpty && marks.isEmpty }

    /// The sheet with each of these that is given in the place of its own.
    func with(
        name: SheetName? = nil, rounds: [Round]? = nil, marks: [Mark]? = nil, minimumSize: SheetSize? = nil
    ) -> BoardSheet {
        BoardSheet(
            id: id, name: name ?? self.name, rounds: rounds ?? self.rounds, marks: marks ?? self.marks,
            minimumSize: minimumSize ?? self.minimumSize)
    }

    /// The sheet as one transaction leaves it that found `before` in its place: on each side that the rounds take less
    /// of than they did, it stays at least as long as it was.
    fileprivate func keepingRoom(of before: BoardSheet) -> BoardSheet {
        guard marks.contains(where: { $0.panel == nil }), rounds != before.rounds else { return self }
        let (was, now) = (BoardLayout(rounds: before.rounds).bounds.size, BoardLayout(rounds: rounds).bounds.size)
        // The layout places everything at whole scene pixels.
        let size = SheetSize(
            width: now.width < was.width ? max(minimumSize.width, Int(was.width)) : minimumSize.width,
            height: now.height < was.height ? max(minimumSize.height, Int(was.height)) : minimumSize.height)
        guard let size else { preconditionFailure("the rounds of sheet \(id) took \(was.width) x \(was.height) px") }
        return with(minimumSize: size)
    }

    /// The sheet with `round` below its other rounds, its marks kept.
    func appending(_ round: Round) -> BoardSheet { with(rounds: rounds + [round]) }

    /// The sheet with `name` as its name.
    func renamed(_ name: SheetName) -> BoardSheet { with(name: name) }

    /// Whether `object` is on the sheet.
    public func has(_ object: BoardObject) -> Bool {
        switch object {
        case .picture(let id): rounds.contains { $0.panels.contains { $0.id == id } }
        case .round(let id): rounds.contains { $0.id == id }
        }
    }

    /// The label of `object`, one on the sheet; nil when it has none.
    public func label(of object: BoardObject) -> BoardLabel? {
        switch object {
        case .picture(let id): rounds.lazy.flatMap(\.panels).first { $0.id == id }?.label.flatMap(BoardLabel.init)
        case .round(let id): rounds.first { $0.id == id }?.label
        }
    }

    /// The sheet with `label` as the label of `object`.
    func labelling(_ object: BoardObject, _ label: BoardLabel?) -> BoardSheet {
        with(rounds: rounds.map { $0.labelling(object, label) })
    }

    /// The sheet with `marks` as its marks.
    func replacingMarks(_ marks: [Mark]) -> BoardSheet { with(marks: marks) }
}

/// The board as board.json holds it: its sheets in order, under one revision.
public struct Board: Hashable, Sendable {
    public let revision: Revision
    /// Never empty. No two sheets have one id or one name. No two rounds, panels or marks have one id,
    /// also on different sheets. Each mark on a panel is on a panel of its own sheet.
    public let sheets: [BoardSheet]
    /// What people wrote about its pictures. Reading and writing board.json check that each Open comment is on a picture of the
    /// board; a board on its way to be written can have one whose picture it lacks.
    public let comments: Comments

    public static let empty = Board.empty(naming: .initial)

    /// A board as `tack new` makes it: one empty sheet, `SheetID.initial`, of the name `name`.
    static func empty(naming name: SheetName) -> Board {
        Board(revision: Revision(0), sheets: [BoardSheet(id: .initial, name: name, rounds: [], marks: [])], comments: Comments())
    }

    init(revision: Revision, sheets: [BoardSheet], comments: Comments) {
        func areDistinct(_ values: [some Hashable]) -> Bool { Set(values).count == values.count }
        let rounds = sheets.flatMap(\.rounds)
        precondition(!sheets.isEmpty, "a board has no sheet")
        precondition(areDistinct(sheets.map(\.id)), "two sheets of a board have one id")
        precondition(areDistinct(sheets.map(\.name)), "two sheets of a board have one name")
        precondition(areDistinct(rounds.map(\.id)), "two rounds of a board have one id")
        precondition(areDistinct(rounds.flatMap(\.panels).map(\.id)), "two panels of a board have one id")
        precondition(areDistinct(sheets.flatMap(\.marks).map(\.id)), "two marks of a board have one id")
        for sheet in sheets where !sheet.marks.isEmpty {
            let panels = Set(sheet.rounds.flatMap(\.panels).map(\.id))
            precondition(sheet.marks.allSatisfy { $0.panel.map(panels.contains) ?? true }, "a mark is on a panel its sheet does not have")
        }
        self.revision = revision
        self.sheets = sheets
        self.comments = comments
    }

    /// The panels of every sheet, sheet by sheet, each sheet's round by round.
    public var panels: [Panel] { sheets.flatMap(\.rounds).flatMap(\.panels) }

    /// The round of id `id` and the sheet it is on.
    func round(_ id: RoundID) -> (sheet: BoardSheet, round: Round)? {
        for sheet in sheets {
            if let round = sheet.rounds.first(where: { $0.id == id }) { return (sheet, round) }
        }
        return nil
    }

    /// The sheet `target` means. Fails with sheet-required for `only` on a board with several sheets,
    /// and with sheet-not-found for a name or an id no sheet has. `path` is the board's path, for errors.
    public func sheet(_ target: SheetTarget, at path: String) throws(TackError) -> BoardSheet {
        switch target {
        case .only:
            guard sheets.count == 1 else { throw .sheetRequired(board: path, count: sheets.count) }
            return sheets[0]
        case .named(let name):
            guard let sheet = sheets.first(where: { $0.name == name }) else { throw .sheetNameNotFound(name, board: path) }
            return sheet
        case .id(let id):
            guard let sheet = sheets.first(where: { $0.id == id }) else { throw .sheetIDNotFound(id, board: path) }
            return sheet
        }
    }

    /// The sheet of those `target` means that has the picture `picture`: any of the board's for `only`. Fails as `sheet(_:at:)` does
    /// for the others, and with panel-not-found when none has it.
    func sheet(of picture: PanelID, on target: SheetTarget, at path: String) throws(TackError) -> BoardSheet {
        let chosen = target == .only ? nil : try sheet(target, at: path)
        guard let found = sheet(of: picture), chosen == nil || chosen?.id == found.id else {
            throw .panelNotFound(id: picture, place: chosen.map { place(of: $0, at: path) } ?? SheetPlace(board: path, sheet: nil))
        }
        return found
    }

    /// The sheet that has the picture `picture`; nil when none has.
    func sheet(of picture: PanelID) -> BoardSheet? {
        sheets.first { $0.rounds.contains { $0.panels.contains { $0.id == picture } } }
    }

    /// The sheet an add to `target` puts its round on: one of the board's, as `sheet(_:at:)` finds it, or
    /// an empty one the board does not have yet. Fails with duplicate-sheet when a sheet of the board
    /// has the new one's name.
    func sheet(for target: AddTarget, at path: String) throws(TackError) -> BoardSheet {
        switch target {
        case .sheet(let target):
            return try sheet(target, at: path)
        case .newSheet(let name):
            guard !sheets.contains(where: { $0.name == name }) else { throw .duplicateSheet(name, board: path) }
            return BoardSheet(id: .generate(), name: name, rounds: [], marks: [])
        }
    }

    /// The lowest "Sheet N", N from 1 up, that no sheet of the board has.
    var nextFreeSheetName: SheetName {
        // Of one name more than the board has sheets, one is free.
        (1...sheets.count + 1).lazy.map { SheetName("Sheet \($0)")! }.first { name in !sheets.contains { $0.name == name } }!
    }

    /// How errors name `sheet`, one of the board's. `path` is the board's path.
    func place(of sheet: BoardSheet, at path: String) -> SheetPlace {
        SheetPlace(board: path, sheet: sheets.count == 1 ? nil : sheet)
    }

    /// The board after one transaction that leaves `sheet` in the place of its sheet of that id, or
    /// after its other sheets when it has none. The marks on the sheet itself keep the room they had, as
    /// `BoardSheet.minimumSize` says.
    func putting(_ sheet: BoardSheet) -> Board { putting([sheet]) }

    /// The board after one transaction that leaves each of `changed`, all of different ids, as `putting(_:)` has it for one.
    func putting(_ changed: [BoardSheet]) -> Board { putting(changed, with: comments) }

    /// The same with `comments` in place of its own.
    func putting(_ changed: [BoardSheet], with comments: Comments) -> Board {
        var sheets = sheets
        for sheet in changed {
            if let place = sheets.firstIndex(where: { $0.id == sheet.id }) {
                sheets[place] = sheet.keepingRoom(of: sheets[place])
            } else {
                sheets.append(sheet)
            }
        }
        return Board(revision: revision.next, sheets: sheets, comments: comments)
    }

    /// This board with `comments` in place of its own, at the next revision. The revision must be below `Revision.last`.
    func putting(_ comments: Comments) -> Board {
        Board(revision: revision.next, sheets: sheets, comments: comments)
    }

    /// Every image the board needs, once: those of its pictures in reading order, then those that were sent with a comment, whose
    /// picture may be gone.
    var images: [ImageRef] {
        var seen: Set<ImageRef> = []
        return (panels.map(\.image) + comments.frozenImages.sorted { $0.path < $1.path }).filter { seen.insert($0).inserted }
    }
}
