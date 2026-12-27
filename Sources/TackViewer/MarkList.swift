import TackCore

/// Show Objects on one sheet, from the frontmost mark to the backmost.
public struct MarkList: Sendable {
    public struct Row: Sendable {
        public let mark: Mark
        public let layer: Int
        public let target: String
        public let selected: Bool
        public var id: MarkID { mark.id }

        public var kind: String {
            switch mark.shape {
            case .arrow: "Arrow"
            case .line: "Line"
            case .dashed: "Dashed"
            case .circle: "Circle"
            case .rect: "Rectangle"
            case .pen: "Pen"
            case .note: "Note"
            }
        }

        /// The first line of a note with words on it, or where another mark starts and ends.
        public var detail: String {
            switch mark.shape {
            case .note(let note):
                // A note always holds a word, but it can begin with empty lines.
                return note.text.rawValue.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }.map(String.init) ?? ""
            case .arrow(let line, _), .line(let line, _), .dashed(let line, _):
                return endpoints(line.from, line.to)
            case .circle(let box, _), .rect(let box, _):
                return endpoints(box.from, box.to)
            case .pen(let path, _):
                // A stroke can have thousands of points.
                return "\(path.points.count) points, " + endpoints(path.points[0], path.points[path.points.count - 1])
            }
        }

        /// The same for a narrow list: where a mark starts and ends by its numbers alone.
        public var glance: String {
            func ends(_ start: MarkPoint, _ end: MarkPoint) -> String {
                "(\(decimal(start.x)), \(decimal(start.y))) to (\(decimal(end.x)), \(decimal(end.y)))"
            }
            return switch mark.shape {
            case .note: detail
            case .arrow(let line, _), .line(let line, _), .dashed(let line, _): ends(line.from, line.to)
            case .circle(let box, _), .rect(let box, _): ends(box.from, box.to)
            case .pen(let path, _): "\(path.points.count) points"
            }
        }

        private func endpoints(_ start: MarkPoint, _ end: MarkPoint) -> String {
            coordinates(start, .startX, .startY) + ", " + coordinates(end, .endX, .endY)
        }

        private func coordinates(_ point: MarkPoint, _ x: MarkField, _ y: MarkField) -> String {
            "\(x.name) \(decimal(point.x)), \(y.name) \(decimal(point.y))"
        }

        /// VoiceOver reads the whole note, including the lines the row leaves out.
        public var accessibilityLabel: String {
            let words = if case .note(let note) = mark.shape { note.text.rawValue } else { detail }
            return "\(kind), layer \(layer), \(target), \(words)" + (selected ? ", selected" : "")
        }
    }

    public enum Direction: Sendable { case up, down }

    public let sheet: SheetID
    public let rows: [Row]

    public init(_ sheet: BoardSheet, selected: MarkID? = nil) {
        self.sheet = sheet.id
        var pictures: [PanelID: String] = [:]
        for round in sheet.rounds {
            for panel in round.panels {
                pictures[panel.id] = panel.place(at: pictures.count)
            }
        }
        rows = sheet.marks.reversed().enumerated().map { index, mark in
            let target = mark.panel.map { pictures[$0] ?? "Deleted picture" } ?? MarkTarget.background.name
            return Row(mark: mark, layer: index + 1, target: target, selected: mark.id == selected)
        }
    }

    /// Up and Down move focus without changing selection or wrapping at the ends.
    public func next(from focus: MarkID?, toward direction: Direction) -> MarkID? {
        guard let index = rows.firstIndex(where: { $0.id == focus }) else {
            return direction == .up ? rows.last?.id : rows.first?.id
        }
        let next = index + (direction == .up ? -1 : 1)
        return rows.indices.contains(next) ? rows[next].id : rows[index].id
    }

    /// Keep the chosen mark, then prefer the next surviving row behind it, then one in front.
    public func selection(in updated: MarkList) -> MarkID? {
        rows.first { $0.selected }.flatMap { survivor(of: $0.id, in: updated) }
    }

    /// The row of `mark` there, or the one of these that is to take its place once it is gone.
    public func survivor(of mark: MarkID, in updated: MarkList) -> MarkID? {
        guard sheet == updated.sheet, let index = rows.firstIndex(where: { $0.id == mark }) else { return nil }
        let present = Set(updated.rows.map(\.id))
        return rows[index...].first { present.contains($0.id) }?.id
            ?? rows[..<index].last { present.contains($0.id) }?.id
    }
}
