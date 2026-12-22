import Foundation

/// Reads and writes board.json. Parsing is strict: any value out of place is refused with its JSON
/// path, and nothing is repaired.
public enum BoardFile {
    /// The only format this library reads and writes.
    public static let format = 2

    /// `file` names the source in error messages.
    public static func parse(_ data: Data, file: String) throws(TackError) -> Board {
        var reader = BoardReader(file: file)
        return try reader.board(Node.document(data, origin: .boardFile(file)))
    }

    /// Pretty-printed with sorted keys, so the same board always encodes to the same bytes.
    public static func encode(_ board: Board) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let document = BoardDocument(
            format: format,
            revision: board.revision.value,
            rounds: board.rounds.map { round in
                RoundDocument(
                    id: round.id.rawValue,
                    columns: round.columns.value,
                    panels: round.panels.map { panel in
                        PanelDocument(
                            id: panel.id.rawValue, label: panel.label, image: panel.image.path,
                            width: panel.size.width, height: panel.size.height)
                    })
            },
            marks: board.marks)
        do {
            return try encoder.encode(document) + Data("\n".utf8)
        } catch {
            preconditionFailure("a board holds only strings, integers and finite numbers, which always encode: \(error)")
        }
    }
}

private struct BoardDocument: Encodable {
    let format: Int
    let revision: UInt64
    let rounds: [RoundDocument]
    let marks: [Mark]
}

private struct RoundDocument: Encodable {
    let id: String
    let columns: Int
    let panels: [PanelDocument]
}

private struct PanelDocument: Encodable {
    let id: String
    let label: String?
    let image: String
    let width: Int
    let height: Int

    enum CodingKeys: String, CodingKey {
        case id, label, image, width, height
    }

    /// Writes an absent label as an explicit null.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encode(image, forKey: .image)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
    }
}

extension Mark: Encodable {
    private enum CodingKeys: String, CodingKey {
        case id, type, on, at, text, from, to, points, size, width, color, fill
    }

    /// Writes the record board.json stores: `on` only for a mark on a panel, and every style.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.rawValue, forKey: .id)
        try container.encode(shape.kind.rawValue, forKey: .type)
        try container.encodeIfPresent(panel?.rawValue, forKey: .on)
        let stroke: Stroke
        switch shape {
        case .note(let note):
            try container.encode([note.at.x, note.at.y], forKey: .at)
            try container.encode(note.text.rawValue, forKey: .text)
            try container.encode(note.size.value, forKey: .size)
            try container.encode(note.width.value, forKey: .width)
            try container.encode(note.color.rawValue, forKey: .color)
            try container.encode(note.fill.rawValue, forKey: .fill)
            return
        case .circle(let box, let style), .rect(let box, let style):
            try container.encode([box.from.x, box.from.y], forKey: .from)
            try container.encode([box.to.x, box.to.y], forKey: .to)
            stroke = style
        case .line(let segment, let style), .dashed(let segment, let style), .arrow(let segment, let style):
            try container.encode([segment.from.x, segment.from.y], forKey: .from)
            try container.encode([segment.to.x, segment.to.y], forKey: .to)
            stroke = style
        case .pen(let path, let style):
            try container.encode(path.points.map { [$0.x, $0.y] }, forKey: .points)
            stroke = style
        }
        try container.encode(stroke.width.value, forKey: .width)
        try container.encode(stroke.color.rawValue, forKey: .color)
    }
}

/// A mark record's type, as board.json names it.
enum MarkKind: String, CaseIterable {
    case note, circle, rect, line, dashed, arrow, pen

    /// The keys a record of this type holds besides id, type and on, in the order they are read:
    /// points, text, then styles.
    var keys: [String] {
        switch self {
        case .note: ["at", "text", "size", "width", "color", "fill"]
        case .circle, .rect, .line, .dashed, .arrow: ["from", "to", "width", "color"]
        case .pen: ["points", "width", "color"]
        }
    }

    /// Every key a record of some type holds besides id.
    static let anyRecordKeys = ["type", "on"] + Array(Set(allCases.flatMap(\.keys))).sorted()
}

extension MarkShape {
    var kind: MarkKind {
        switch self {
        case .note: .note
        case .circle: .circle
        case .rect: .rect
        case .line: .line
        case .dashed: .dashed
        case .arrow: .arrow
        case .pen: .pen
        }
    }
}

/// A JSON value as JSONSerialization reads it. Numbers keep how the document writes them: a whole
/// number is apart from one with a fraction or an exponent, which the whole-number fields refuse
/// (format, revision, columns, a panel's width and height). A mark's points take any finite number
/// and its lengths any positive finite number, written either way.
enum JSONValue {
    case null
    case bool(Bool)
    case integer(Int64)
    /// A whole number outside Int64, as its decimal digits.
    case largeInteger(String)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(_ object: Any) {
        switch object {
        case is NSNull: self = .null
        case let number as NSNumber: self = JSONValue(number)
        case let text as String: self = .string(text)
        case let elements as [Any]: self = .array(elements.map(JSONValue.init))
        case let members as [String: Any]: self = .object(members.mapValues(JSONValue.init))
        default: preconditionFailure("JSONSerialization returned a \(type(of: object))")
        }
    }

    /// JSONSerialization boxes every number and boolean in an NSNumber, and the box shows how the
    /// document wrote it. The checks run in this order because NSNumber converts loosely: true
    /// converts to the integer 1, and 1.0 to Int64 1.
    private init(_ number: NSNumber) {
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
            self = .bool(number.boolValue)
        } else if let decimal = number as? NSDecimalNumber {
            // JSONSerialization uses NSDecimalNumber for numbers too long for a 64-bit integer.
            let digits = decimal.stringValue
            let magnitude = digits.hasPrefix("-") ? digits.dropFirst() : Substring(digits)
            let isWhole = !magnitude.isEmpty && magnitude.allSatisfy { ("0"..."9").contains($0) }
            self = isWhole ? .largeInteger(digits) : .number(decimal.doubleValue)
        } else if CFNumberIsFloatType(number as CFNumber) {
            self = .number(number.doubleValue)
        } else if let value = Int64(exactly: number) {
            self = .integer(value)
        } else {
            // A whole number above Int64.max, boxed as an unsigned 64-bit integer.
            self = .largeInteger(number.stringValue)
        }
    }

    /// The value of a number written in any form, whole or not; nil for anything else. A number too
    /// large for a Double is infinite.
    var numericValue: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .largeInteger(let digits): Double(digits)
        case .number(let value): value
        case .null, .bool, .string, .array, .object: nil
        }
    }
}

/// A value in a document and its jq-style path, for error messages.
struct Node {
    /// The document a value is in, which names the error a bad value raises.
    enum Origin {
        /// board.json at this path: malformed-board.
        case boardFile(String)
        /// A mark batch read from this file path or "stdin": invalid-marks.
        case batch(String)

        /// The document's file path, or "stdin".
        var name: String {
            switch self {
            case .boardFile(let file): file
            case .batch(let source): source
            }
        }
    }

    let value: JSONValue
    let path: String
    let origin: Origin

    /// The value `data` holds, at the root. Text that is not JSON fails there with the parser's reason.
    static func document(_ data: Data, origin: Origin) throws(TackError) -> Node {
        do {
            let root = JSONValue(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
            return Node(value: root, path: "", origin: origin)
        } catch {
            let reason = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? "\(error)"
            throw Node(value: .null, path: "", origin: origin).failure("not valid JSON: \(reason)", fix: "Send one valid UTF-8 JSON object with revision and ops.")
        }
    }

    /// The jq path of the value: "." for the root.
    var location: String { path.isEmpty ? "." : path }

    func failure(_ problem: String, fix: String? = nil) -> TackError {
        switch origin {
        case .boardFile(let file): .malformedBoard(file: file, at: location, problem: problem)
        case .batch(let source):
            .invalidMarks(source: source, at: location, problem: problem + (fix.map { ". " + $0 } ?? ""))
        }
    }

    /// Maximum literal length in UTF-8 bytes for keys and values in diagnostics.
    var displayLimit: Int {
        switch origin {
        case .batch: 40
        case .boardFile: .max
        }
    }

    func child(_ key: String, _ value: JSONValue) -> Node {
        Node(value: value, path: path + pathStep(key), origin: origin)
    }

    /// The step a jq path takes into the member `key`: `.key` for a key of ASCII letters, digits and
    /// underscores that does not start with a digit, and `.["key"]`, the key written as a JSON string,
    /// for any other. A batch key over 40 UTF-8 bytes appears as `.[a long string]`.
    private func pathStep(_ key: String) -> String {
        guard key.utf8.count <= displayLimit else { return ".[a long string]" }
        func startsWord(_ scalar: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
        }
        let scalars = key.unicodeScalars
        if let first = scalars.first, startsWord(first), scalars.allSatisfy({ startsWord($0) || ("0"..."9").contains($0) }) {
            return "." + key
        }
        return ".[" + Self.quotedKey(key) + "]"
    }

    /// The key as a JSON string for field paths and repeated-key errors.
    static func quotedKey(_ key: String) -> String {
        var quoted = "\""
        for scalar in key.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            case _ where scalar.value < 0x20:
                let digits = String(scalar.value, radix: 16)
                quoted += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
            default: quoted.unicodeScalars.append(scalar)
            }
        }
        return quoted + "\""
    }

    /// How an error message shows a value found where it does not belong.
    var shown: String {
        // Keep short literals (including ids) readable without echoing a stringified batch.
        return switch value {
        case .null: "null"
        case .bool(let value): String(value)
        case .integer(let value): String(value)
        case .largeInteger(let digits): digits.utf8.count <= displayLimit ? digits : "a long integer"
        case .number(let value): String(value)
        case .string(let value): value.utf8.count <= displayLimit ? "\"\(value)\"" : "a long string"
        case .array: "an array"
        case .object: "an object"
        }
    }

    /// A string in place of a batch, its ops array or an operation can contain the entire batch.
    var shownForContainer: String {
        if case .batch = origin, case .string = value { return "a string" }
        return shown
    }

    func members() throws(TackError) -> [String: JSONValue] {
        guard case .object(let members) = value else { throw failure("expected an object, found \(shownForContainer)", fix: path.isEmpty ? "Use a JSON object with revision and ops." : "Use an operation object with an op key.") }
        return members
    }

    /// Refuses an object holding any key not in `allowed`.
    func refuseUnknownKeys(allowed: [String]) throws(TackError) {
        if let unknown = try members().keys.filter({ !allowed.contains($0) }).sorted().first {
            throw child(unknown, .null).failure("unknown key", fix: "Remove this key.")
        }
    }

    func field(_ key: String, missingFix: String? = nil) throws(TackError) -> Node {
        guard let value = try members()[key] else {
            let fix = switch key {
            case "ops": "Supply a nonempty array of operations."
            case "at": "Supply a point such as [0,0]."
            case "text": "Supply a nonblank string."
            default: missingFix ?? "Supply the required field."
            }
            throw child(key, .null).failure("missing", fix: fix)
        }
        return child(key, value)
    }

    func optionalField(_ key: String) throws(TackError) -> Node? {
        try members()[key].map { child(key, $0) }
    }

    func elements(fix: String? = nil) throws(TackError) -> [Node] {
        guard case .array(let elements) = value else { throw failure("expected an array, found \(shown)", fix: fix) }
        return elements.enumerated().map { index, element in
            Node(value: element, path: "\(path)[\(index)]", origin: origin)
        }
    }

    func string(fix: String = "Supply a JSON string in double quotes.") throws(TackError) -> String {
        guard case .string(let text) = value else { throw failure("expected a string, found \(shown)", fix: fix) }
        return text
    }

    func integer(atLeast minimum: Int64, fix: String? = nil) throws(TackError) -> Int64 {
        guard case .integer(let number) = value, number >= minimum else {
            throw failure("expected a whole number of at least \(minimum), found \(shown)", fix: fix)
        }
        return number
    }

    func integer(in range: ClosedRange<Int64>) throws(TackError) -> Int64 {
        guard case .integer(let number) = value, range.contains(number) else {
            throw failure("expected a whole number from \(range.lowerBound) to \(range.upperBound), found \(shown)")
        }
        return number
    }
}

private struct BoardReader {
    let file: String
    var roundIDs: Set<RoundID> = []
    var panelIDs: Set<PanelID> = []
    var markIDs: Set<MarkID> = []

    init(file: String) {
        self.file = file
    }

    /// Checks the format before anything else, so a file of another format is named as such whatever
    /// its shape.
    mutating func board(_ node: Node) throws(TackError) -> Board {
        let formatNode = try node.field("format")
        if case .largeInteger(let digits) = formatNode.value, !digits.hasPrefix("-") {
            throw .unsupportedFormat(file: file, found: digits, supported: BoardFile.format)
        }
        let format = try formatNode.integer(atLeast: 1)
        guard format == BoardFile.format else {
            throw .unsupportedFormat(file: file, found: String(format), supported: BoardFile.format)
        }
        try node.refuseUnknownKeys(allowed: ["format", "revision", "rounds", "marks"])
        let revision = try node.field("revision").integer(atLeast: 0)
        var rounds: [Round] = []
        for roundNode in try node.field("rounds").elements() {
            rounds.append(try round(roundNode))
        }
        // After the rounds, so that a mark's panel is looked up among all of theirs.
        var marks: [Mark] = []
        for markNode in try node.field("marks").elements() {
            marks.append(try mark(markNode))
        }
        return Board(revision: Revision(UInt64(revision)), rounds: rounds, marks: marks)
    }

    private mutating func round(_ node: Node) throws(TackError) -> Round {
        try node.refuseUnknownKeys(allowed: ["id", "columns", "panels"])
        let idNode = try node.field("id")
        guard let id = RoundID(rawValue: try idNode.string()) else {
            throw idNode.failure("expected \"r-\" and a lowercase UUID, found \(idNode.shown)")
        }
        guard roundIDs.insert(id).inserted else { throw idNode.failure("duplicate round id \(id)") }
        // integer(atLeast: 1) enforces the same bound ColumnCount does.
        let columns = ColumnCount(Int(try node.field("columns").integer(atLeast: 1)))!
        let panelsNode = try node.field("panels")
        var panels: [Panel] = []
        for panelNode in try panelsNode.elements() {
            panels.append(try panel(panelNode))
        }
        guard let round = Round(id: id, columns: columns, panels: panels) else {
            throw panelsNode.failure("expected at least one panel")
        }
        return round
    }

    private mutating func panel(_ node: Node) throws(TackError) -> Panel {
        try node.refuseUnknownKeys(allowed: ["id", "label", "image", "width", "height"])
        let idNode = try node.field("id")
        guard let id = PanelID(rawValue: try idNode.string()) else {
            throw idNode.failure("expected \"p-\" and a lowercase UUID, found \(idNode.shown)")
        }
        guard panelIDs.insert(id).inserted else { throw idNode.failure("duplicate panel id \(id)") }
        var label: String?
        if let labelNode = try node.optionalField("label") {
            switch labelNode.value {
            case .null: label = nil
            case .string(let text) where !text.isEmpty: label = text
            default: throw labelNode.failure("expected a non-empty string or null, found \(labelNode.shown)")
            }
        }
        let imageNode = try node.field("image")
        guard let image = ImageRef(path: try imageNode.string()) else {
            throw imageNode.failure("expected \"images/<sha256>.<extension>\", found \(imageNode.shown)")
        }
        let side = 1...Int64(PixelSize.maxSide)
        let width = try node.field("width").integer(in: side)
        let height = try node.field("height").integer(in: side)
        // Both sides were range-checked against the same limit PixelSize enforces.
        let size = PixelSize(width: Int(width), height: Int(height))!
        return Panel(id: id, label: label, image: image, size: size)
    }

    /// A stored mark: every style written, and the panel it is on one of the board's. Its points are
    /// not checked against any bounds, so a change to the layout leaves the board readable.
    private mutating func mark(_ node: Node) throws(TackError) -> Mark {
        try node.refuseUnknownKeys(allowed: ["id"] + MarkKind.anyRecordKeys)
        let idNode = try node.field("id")
        guard let id = MarkID(rawValue: try idNode.string()) else {
            throw idNode.failure("expected \"m-\" and a lowercase UUID, found \(idNode.shown)")
        }
        guard markIDs.insert(id).inserted else { throw idNode.failure("duplicate mark id \(id)") }
        let panels = panelIDs
        return try node.markBody(id: id, otherKeys: ["id"], styles: .required) { onNode throws(TackError) in
            guard let onNode else { return (nil, nil) }
            let panel = try onNode.panelID()
            guard panels.contains(panel) else { throw onNode.failure("unknown panel \(panel)") }
            return (panel, nil)
        }
    }
}

/// The rectangle a mark's points must lie in, and how refusals name it: the panel's id, or "board".
struct MarkSpace {
    let name: String
    let area: SceneRect

    /// Return the point itself if the box fits there, the nearest fitting origin otherwise,
    /// or nil if the box cannot fit anywhere. Subtraction can round the last origin past
    /// the edge, so check the correction with the same addition used for drawing.
    func fittingOrigin(for box: SceneSize, at point: MarkPoint) -> ScenePoint? {
        func fit(_ origin: Double, length: Double, low: Double, high: Double) -> Double? {
            func fits(_ start: Double) -> Bool {
                start >= low && start < high && start + length <= high
            }
            guard fits(low) else { return nil }
            if origin < low { return low }
            if fits(origin) { return origin }
            var last = high - length
            while last > low && !fits(last) { last = last.nextDown }
            return max(low, last)
        }

        guard let x = fit(point.x, length: box.width, low: area.minX, high: area.maxX),
              let y = fit(point.y, length: box.height, low: area.minY, high: area.maxY) else { return nil }
        return ScenePoint(x: x, y: y)
    }

    /// Whether `point` lies in the closed area.
    func holds(_ point: MarkPoint) -> Bool {
        point.x >= area.minX && point.y >= area.minY && point.x <= area.maxX && point.y <= area.maxY
    }
}

/// How a mark record's styles are read: board.json writes every one, and a batch op may leave any
/// out for its default.
enum MarkStyles {
    case required
    case defaulted
}

extension Node {
    /// The mark a record holds, after its id: its type, then the type's exact keys besides
    /// `otherKeys`, then `on`, nil when absent, which `place` checks and turns into the panel the
    /// mark is on and the space its points must lie in, then its shape.
    func markBody(
        id: MarkID, otherKeys: [String], styles: MarkStyles,
        place: (_ on: Node?) throws(TackError) -> (panel: PanelID?, space: MarkSpace?)
    ) throws(TackError) -> Mark {
        let kind = try markKind()
        try refuseUnknownKeys(allowed: otherKeys + ["type", "on"] + kind.keys)
        let (panel, space) = try place(try optionalField("on"))
        return Mark(id: id, panel: panel, shape: try markShape(kind, styles: styles, space: space))
    }

    private func markKind() throws(TackError) -> MarkKind {
        let fix = "Use note, circle, rect, line, dashed, arrow or pen."
        let typeNode = try field("type", missingFix: fix)
        guard let kind = MarkKind(rawValue: try typeNode.string(fix: fix)) else {
            throw typeNode.failure("expected note, circle, rect, line, dashed, arrow or pen, found \(typeNode.shown)", fix: "Use one of the listed mark types.")
        }
        return kind
    }

    func panelID() throws(TackError) -> PanelID {
        guard let id = PanelID(rawValue: try string()) else {
            throw failure("expected \"p-\" and a lowercase UUID, found \(shown)")
        }
        return id
    }

    /// The shape of a mark of `kind` this record holds. A note decodes `at` as a point, then its
    /// text and styles, and when `space` is given checks the laid-out box against it. Other shapes
    /// decode their points in `kind.keys` order, checking each against `space` when given, before
    /// the shape's own rule and styles.
    private func markShape(_ kind: MarkKind, styles: MarkStyles, space: MarkSpace?) throws(TackError) -> MarkShape {
        switch kind {
        case .note:
            let at = try field("at").markPoint()
            let text = try field("text").noteText()
            let size = try length("size", styles, default: MarkDefaults.noteSize)
            let note = Note(
                at: at, text: text, size: size,
                width: try length("width", styles, default: MarkDefaults.noteWidth(text, size: size)),
                color: try color("color", styles, default: MarkDefaults.noteColor),
                fill: try color("fill", styles, default: MarkDefaults.noteFill))
            // Only batch writes supply a space. Stored notes keep their original placement.
            if let space {
                let box = SceneSize(width: note.width.value, height: NoteLines(note).height)
                let suggestion = space.fittingOrigin(for: box, at: at)
                if suggestion?.x != at.x || suggestion?.y != at.y {
                    throw .noteOutOfBounds(
                        source: origin.name, at: location + ".at", point: at, box: box,
                        space: space.name, size: space.area.size, suggestion: suggestion)
                }
            }
            return .note(note)
        case .circle: return .circle(try box(in: space), try stroke(styles))
        case .rect: return .rect(try box(in: space), try stroke(styles))
        case .line: return .line(try segment(in: space), try stroke(styles))
        case .dashed: return .dashed(try segment(in: space), try stroke(styles))
        case .arrow: return .arrow(try segment(in: space), try stroke(styles))
        case .pen:
            let fix = "Supply an array of in-bounds [x,y] points with finite coordinates where at least two consecutive points differ."
            let pointsNode = try field("points", missingFix: fix)
            let elements = try pointsNode.elements(fix: fix)
            guard elements.count >= 2 else {
                throw pointsNode.failure("expected at least two points, found \(pointsNode.shown)", fix: fix)
            }
            var points: [MarkPoint] = []
            for element in elements {
                points.append(try element.markPoint(in: space, fix: fix))
            }
            guard let path = MarkPath(points) else { throw pointsNode.failure("expected a nonzero segment", fix: "Make two consecutive points different.") }
            return .pen(path, try stroke(styles))
        }
    }

    private func box(in space: MarkSpace?) throws(TackError) -> MarkBox {
        let fromFix = "Supply an in-bounds point that differs from `to` in both coordinates."
        let toFix = "Supply an in-bounds point that differs from `from` in both coordinates."
        let from = try field("from", missingFix: fromFix).markPoint(in: space, fix: fromFix)
        let toNode = try field("to", missingFix: toFix)
        guard let box = MarkBox(from: from, to: try toNode.markPoint(in: space, fix: toFix)) else {
            throw toNode.failure("expected nonzero width and height", fix: "Change both coordinates of to relative to from.")
        }
        return box
    }

    private func segment(in space: MarkSpace?) throws(TackError) -> MarkSegment {
        let fromFix = "Supply an in-bounds point different from `to`."
        let toFix = "Supply an in-bounds point different from `from`."
        let from = try field("from", missingFix: fromFix).markPoint(in: space, fix: fromFix)
        let toNode = try field("to", missingFix: toFix)
        guard let segment = MarkSegment(from: from, to: try toNode.markPoint(in: space, fix: toFix)) else {
            throw toNode.failure("expected distinct endpoints", fix: "Change at least one coordinate of to.")
        }
        return segment
    }

    private func stroke(_ styles: MarkStyles) throws(TackError) -> Stroke {
        Stroke(
            width: try length("width", styles, default: MarkDefaults.strokeWidth),
            color: try color("color", styles, default: MarkDefaults.strokeColor))
    }

    /// The length at `key`, or `fallback` when `styles` lets the record leave it out and it does.
    private func length(
        _ key: String, _ styles: MarkStyles, default fallback: @autoclosure () -> MarkLength
    ) throws(TackError) -> MarkLength {
        if styles == .defaulted, try optionalField(key) == nil { return fallback() }
        return try field(key).markLength()
    }

    /// The colour at `key`, or `fallback` when `styles` lets the record leave it out and it does.
    private func color(_ key: String, _ styles: MarkStyles, default fallback: MarkColor) throws(TackError) -> MarkColor {
        if styles == .defaulted, try optionalField(key) == nil { return fallback }
        return try field(key).markColor()
    }

    /// The point this value holds, refused with mark-out-of-bounds when `space` is given and does not
    /// hold it.
    private func markPoint(in space: MarkSpace?, fix: String? = nil) throws(TackError) -> MarkPoint {
        let point = try markPoint(fix: fix)
        if let space, !space.holds(point) {
            throw .markOutOfBounds(
                source: origin.name, at: location, point: point, space: space.name, area: space.area)
        }
        return point
    }

    /// A point written [x,y], two finite numbers.
    private func markPoint(fix: String? = nil) throws(TackError) -> MarkPoint {
        guard case .array(let coordinates) = value, coordinates.count == 2 else {
            throw failure("expected [x,y], found \(shown)", fix: fix ?? "Use two finite numbers such as [0,0].")
        }
        let elements = try elements()
        // Two finite numbers always make a point.
        return MarkPoint(x: try elements[0].finiteNumber(fix: fix), y: try elements[1].finiteNumber(fix: fix))!
    }

    private func finiteNumber(fix: String?) throws(TackError) -> Double {
        guard let number = value.numericValue, number.isFinite else {
            throw failure("expected a finite number, found \(shown)", fix: fix ?? "Use a finite number such as 0.")
        }
        return number
    }

    private func markLength() throws(TackError) -> MarkLength {
        guard let number = value.numericValue, let length = MarkLength(number) else {
            throw failure("expected a positive finite number, found \(shown)", fix: "Use a positive number such as 10.")
        }
        return length
    }

    private func markColor() throws(TackError) -> MarkColor {
        guard let color = MarkColor(try string(fix: "Use a color such as \"#ff3b30\".")) else {
            throw failure("expected # followed by six hex digits, found \(shown)", fix: "Use a color such as #ff3b30.")
        }
        return color
    }

    private func noteText() throws(TackError) -> NoteText {
        guard let text = NoteText(try string()) else { throw failure("expected nonblank text, found \(shown)", fix: "Include at least one non-whitespace character.") }
        return text
    }
}
