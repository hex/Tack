import TackCore

/// The fields of a stroke. Pen points are numbered from one, in drawing order.
public enum MarkField: Hashable, Sendable {
    case startX, startY, endX, endY, originX, originY, pointX(Int), pointY(Int), width, colour

    public var name: String {
        switch self {
        case .startX: "Start X"
        case .startY: "Start Y"
        case .endX: "End X"
        case .endY: "End Y"
        case .originX: "Origin X"
        case .originY: "Origin Y"
        case .pointX(let n): "Point \(n) X"
        case .pointY(let n): "Point \(n) Y"
        case .width: "Width"
        case .colour: "Colour"
        }
    }
}

/// What to tell the person and which field to focus, if there is one.
public struct MarkFormError: Error, Equatable, Sendable {
    public let field: MarkField?
    public let message: String

    public init(field: MarkField?, message: String) {
        self.field = field
        self.message = message
    }
}

/// The last stroke made with each tool in one window.
public struct MarkStyles: Sendable {
    private var strokes: [MarkTool: Stroke] = [:]

    public init() {}

    public subscript(tool: MarkTool) -> Stroke {
        strokes[tool] ?? Stroke(width: MarkDefaults.strokeWidth, color: MarkDefaults.strokeColor)
    }

    /// Records a creation once the board has accepted it.
    public mutating func created(_ shape: MarkShape) throws(MarkFormError) {
        let (tool, stroke) = try shape.style()
        strokes[tool] = stroke
    }
}

private extension MarkShape {
    func style() throws(MarkFormError) -> (MarkTool, Stroke) {
        switch self {
        case .arrow(_, let stroke): return (.arrow, stroke)
        case .line(_, let stroke): return (.line, stroke)
        case .dashed(_, let stroke): return (.dashed, stroke)
        case .rect(_, let stroke): return (.rectangle, stroke)
        case .circle(_, let stroke): return (.circle, stroke)
        case .pen(_, let stroke): return (.pen, stroke)
        case .note: throw MarkFormError(field: nil, message: "Choose a stroke to edit.")
        }
    }
}

/// The text of one stroke in the pixels of a picture or of the sheet.
public struct MarkForm: Sendable {
    public let tool: MarkTool
    public let panel: PanelID?
    public private(set) var size: SceneSize
    /// The part of `size` a mark can be on. Nil for all of it.
    private var crop: SceneRect?
    private var text: [MarkField: String] = [:]
    private var pointCount = 0
    private var penMinimum: MarkPoint?

    public init(tool: MarkTool, panel: PanelID?, size: SceneSize, stroke: Stroke) {
        self.tool = tool
        self.panel = panel
        self.size = size
        pointCount = tool == .pen ? 2 : 0
        text[.width] = decimal(stroke.width.value)
        text[.colour] = stroke.color.rawValue
    }

    public init(shape: MarkShape, panel: PanelID?, size: SceneSize) throws(MarkFormError) {
        let (tool, stroke) = try shape.style()
        self.init(tool: tool, panel: panel, size: size, stroke: stroke)
        switch shape {
        case .arrow(let line, _), .line(let line, _), .dashed(let line, _):
            endpoints(line.from, line.to)
        case .rect(let box, _), .circle(let box, _):
            endpoints(box.from, box.to)
        case .pen(let path, _):
            pointCount = 0
            append(path.points)
        case .note: preconditionFailure("A note has no stroke style")
        }
    }

    public init(mapping: MarkMapping, size: SceneSize, stroke: Stroke) {
        self.init(tool: mapping.tool, panel: mapping.panel, size: size, stroke: stroke)
        crop = mapping.area
        pointCount = 0
        follow(mapping)
    }

    /// The numbers stay, and are judged by `size` from now on, or by the part `crop` of it that shows.
    mutating func fit(to size: SceneSize, crop: SceneRect? = nil) {
        self.crop = crop
        self.size = size
    }

    /// Follows the same drag, keeping the style and reading only the new pen samples.
    public mutating func follow(_ mapping: MarkMapping) {
        precondition(mapping.tool == tool && mapping.panel == panel)
        if tool == .pen {
            append(mapping.points)
        } else {
            endpoints(mapping.points[0], mapping.points.last!)
        }
    }

    private mutating func endpoints(_ start: MarkPoint, _ end: MarkPoint) {
        text[.startX] = decimal(start.x)
        text[.startY] = decimal(start.y)
        text[.endX] = decimal(end.x)
        text[.endY] = decimal(end.y)
    }

    private mutating func append(_ points: [MarkPoint]) {
        for point in points.dropFirst(pointCount) {
            if let minimum = penMinimum {
                penMinimum = MarkPoint(x: min(minimum.x, point.x), y: min(minimum.y, point.y))
            } else {
                penMinimum = point
            }
            pointCount += 1
            text[.pointX(pointCount)] = decimal(point.x)
            text[.pointY(pointCount)] = decimal(point.y)
        }
    }

    /// The order for reading and moving the keyboard focus.
    public var fields: [MarkField] {
        guard tool == .pen else { return [.startX, .startY, .endX, .endY, .width, .colour] }
        var result: [MarkField] = [.originX, .originY]
        for n in 1...pointCount {
            result.append(.pointX(n))
            result.append(.pointY(n))
        }
        return result + [.width, .colour]
    }

    public func text(for field: MarkField) -> String {
        if let typed = text[field] { return typed }
        guard tool == .pen, field == .originX || field == .originY else { return "" }
        if let penMinimum { return decimal(field == .originX ? penMinimum.x : penMinimum.y) }
        let minimum = (1...pointCount).lazy.compactMap { n in
            number(self.text[field == .originX ? .pointX(n) : .pointY(n)] ?? "")
        }.min()
        return minimum.map(decimal) ?? ""
    }

    /// The colour typed, when it is one.
    public var colour: MarkColor? { typedColour(text(for: .colour)) }

    /// Keeps the text exactly as typed until Apply accepts the whole stroke.
    public mutating func setText(_ value: String, for field: MarkField) {
        text[field] = value
        switch field {
        case .pointX, .pointY: penMinimum = nil
        default: break
        }
    }

    /// Duplicates the last point so that either coordinate can be changed on its own.
    public mutating func addPoint() {
        precondition(tool == .pen)
        text[.pointX(pointCount + 1)] = text[.pointX(pointCount)]
        text[.pointY(pointCount + 1)] = text[.pointY(pointCount)]
        pointCount += 1
    }

    /// On success every field shows the value the mark holds. A refusal leaves all the text alone.
    public mutating func apply() throws(MarkFormError) -> MarkShape {
        let points: [MarkPoint]
        if tool == .pen {
            points = try penPoints()
        } else {
            points = [try point(.startX, .startY), try point(.endX, .endY)]
        }
        let shape = try makeShape(points)
        let area = crop
        self = try MarkForm(shape: shape, panel: panel, size: size)
        crop = area
        return shape
    }

    private func stroke() throws(MarkFormError) -> Stroke {
        guard let width = number(text(for: .width)).flatMap(MarkLength.init) else {
            throw MarkFormError(field: .width, message: "Width must be a positive number.")
        }
        guard let color = typedColour(text(for: .colour)) else {
            throw MarkFormError(field: .colour, message: "Colour must have six hex digits, with or without #.")
        }
        return Stroke(width: width, color: color)
    }

    private func makeShape(_ points: [MarkPoint]) throws(MarkFormError) -> MarkShape {
        switch tool {
        case .arrow, .line, .dashed:
            guard let line = MarkSegment(from: points[0], to: points[1]) else {
                throw MarkFormError(field: .endX, message: MarkRefusal.sameEnds.message!)
            }
            let stroke = try self.stroke()
            if tool == .arrow { return .arrow(line, stroke) }
            if tool == .dashed { return .dashed(line, stroke) }
            return .line(line, stroke)
        case .rectangle, .circle:
            guard let box = MarkBox(from: points[0], to: points[1]) else {
                throw MarkFormError(field: points[0].x == points[1].x ? .endX : .endY, message: MarkRefusal.flatBox.message!)
            }
            let stroke = try self.stroke()
            return tool == .rectangle ? .rect(box, stroke) : .circle(box, stroke)
        case .pen:
            guard let path = MarkPath(points) else {
                throw MarkFormError(field: .pointX(min(2, pointCount)), message: MarkRefusal.singlePoint.message!)
            }
            return .pen(path, try stroke())
        }
    }

    private func coordinate(_ field: MarkField, low: Double = 0, limit: Double) throws(MarkFormError) -> Double {
        guard let value = number(text(for: field)), value >= low, value <= limit else {
            throw MarkFormError(field: field, message: "\(field.name) must be from \(decimal(low)) to \(decimal(limit)).")
        }
        return value
    }

    private func point(_ x: MarkField, _ y: MarkField) throws(MarkFormError) -> MarkPoint {
        let horizontal = try coordinate(x, low: crop?.minX ?? 0, limit: crop?.maxX ?? size.width)
        let vertical = try coordinate(y, low: crop?.minY ?? 0, limit: crop?.maxY ?? size.height)
        return MarkPoint(x: horizontal, y: vertical)!
    }

    private func penPoints() throws(MarkFormError) -> [MarkPoint] {
        var points: [MarkPoint] = []
        var firstError: MarkFormError?
        let maxX = crop?.maxX ?? size.width, maxY = crop?.maxY ?? size.height
        var left = maxX, top = maxY, right = 0.0, bottom = 0.0
        for n in 1...pointCount {
            do throws(MarkFormError) {
                let p = try point(.pointX(n), .pointY(n))
                points.append(p)
                left = min(left, p.x)
                top = min(top, p.y)
                right = max(right, p.x)
                bottom = max(bottom, p.y)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        // Origin fields precede the points. Only a typed origin asks to move them.
        var x = left, y = top
        if text[.originX] != nil { x = try coordinate(.originX, low: crop?.minX ?? 0, limit: maxX - max(0, right - left)) }
        if text[.originY] != nil { y = try coordinate(.originY, low: crop?.minY ?? 0, limit: maxY - max(0, bottom - top)) }
        if let firstError { throw firstError }
        guard x != left || y != top else { return points }
        return points.map { p in
            // The sum can round past the far edge.
            MarkPoint(
                x: x == left ? p.x : min(maxX, x + (p.x - left)), y: y == top ? p.y : min(maxY, y + (p.y - top)))!
        }
    }
}
