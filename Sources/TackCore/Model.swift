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

    public init(id: PanelID, label: String?, image: ImageRef, size: PixelSize) {
        precondition(label != "", "a panel label is absent or non-empty")
        self.id = id
        self.label = label
        self.image = image
        self.size = size
    }
}

/// Panels added by one `add`, laid out together in a grid.
public struct Round: Hashable, Sendable {
    public let id: RoundID
    public let columns: ColumnCount
    /// Never empty.
    public let panels: [Panel]

    public init?(id: RoundID, columns: ColumnCount, panels: [Panel]) {
        guard !panels.isEmpty else { return nil }
        self.id = id
        self.columns = columns
        self.panels = panels
    }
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

/// The board as board.json holds it. Rounds stack top to bottom in order.
public struct Board: Hashable, Sendable {
    public let revision: Revision
    public let rounds: [Round]
    /// In layer order, the first drawn first. No two have one id, and each mark on a panel is on one
    /// of the rounds' panels.
    public let marks: [Mark]

    public static let empty = Board(revision: Revision(0), rounds: [], marks: [])

    init(revision: Revision, rounds: [Round], marks: [Mark]) {
        if !marks.isEmpty {
            let panels = Set(rounds.flatMap { $0.panels.map(\.id) })
            precondition(Set(marks.map(\.id)).count == marks.count, "two marks of a board have one id")
            precondition(marks.allSatisfy { $0.panel.map(panels.contains) ?? true }, "a mark is on a panel the board does not have")
        }
        self.revision = revision
        self.rounds = rounds
        self.marks = marks
    }

    /// The board after one transaction that appends `round`, its marks kept.
    public func appending(_ round: Round) -> Board {
        Board(revision: revision.next, rounds: rounds + [round], marks: marks)
    }

    /// The board after one transaction that leaves `marks` as its marks.
    func replacingMarks(_ marks: [Mark]) -> Board {
        Board(revision: revision.next, rounds: rounds, marks: marks)
    }
}
