import Foundation
import TackCore

/// One place to grab a mark, in sheet pixels. Pen points are numbered from one.
public struct MarkHandle: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case start, end, topLeft, topRight, bottomRight, bottomLeft, point(Int), width

        public var name: String {
            switch self {
            case .start: "Start"
            case .end: "End"
            case .topLeft: "Top left corner"
            case .topRight: "Top right corner"
            case .bottomRight: "Bottom right corner"
            case .bottomLeft: "Bottom left corner"
            case .point(let n): "Point \(n)"
            case .width: "Note width"
            }
        }
    }

    public let kind: Kind
    public let point: ScenePoint
}

/// A saved mark and the layout in which it was grabbed. Each change starts from this same record.
public struct MarkReshape: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case invalid(MarkRefusal), tooLarge, noteDoesNotFit, outside(MarkField), wrongHandle

        public var message: String {
            switch self {
            case .invalid(let reason): reason.message ?? "Choose a point inside the target."
            case .tooLarge: "The mark is larger than its target. Resize it or choose another target."
            case .noteDoesNotFit: "The note no longer fits. Change its width, size or words."
            case .outside(let field): "\(field.name) is outside the target. Correct it before applying."
            case .wrongHandle: "Choose a handle on this mark."
            }
        }
    }

    public let mark: Mark
    public let size: SceneSize
    private let layout: BoardLayout
    private let placement: BoardLayout.Placement?
    private let points: [MarkPoint]
    private let noteBox: SceneSize?

    public init(_ mark: Mark, in layout: BoardLayout) throws(Failure) {
        self.mark = mark
        self.layout = layout
        placement = try Self.place(mark.panel, in: layout)
        size = placement?.nativeSize ?? layout.bounds.size
        switch mark.shape {
        case .note(let note):
            points = [note.at]
            noteBox = SceneSize(width: note.width.value, height: note.measuredHeight)
        case .arrow(let line, _), .line(let line, _), .dashed(let line, _):
            points = [line.from, line.to]
            noteBox = nil
        case .circle(let box, _), .rect(let box, _):
            points = [box.from, box.to]
            noteBox = nil
        case .pen(let path, _):
            points = path.points
            noteBox = nil
        }
    }

    private static func place(_ panel: PanelID?, in layout: BoardLayout) throws(Failure) -> BoardLayout.Placement? {
        guard let panel else {
            guard !layout.isEmpty else { throw .invalid(.emptySheet) }
            return nil
        }
        guard let place = layout.placements.first(where: { $0.panel.id == panel }) else { throw .invalid(.changed) }
        return place
    }

    private func scene(_ point: MarkPoint) -> ScenePoint {
        placement?.scenePoint(for: point) ?? ScenePoint(x: point.x, y: point.y)
    }

    private var area: SceneRect { placement?.nativeCrop ?? layout.bounds }

    private var noteFrame: SceneRect? {
        guard let box = noteBox else { return nil }
        if let placement {
            return placement.mapping.noteFrame(for: .init(width: box.width, height: box.height), at: points[0])
        }
        return SceneRect(x: points[0].x, y: points[0].y, width: box.width, height: box.height)
    }

    /// The box around its ink on the sheet, cut where the picture or the sheet it is on ends. Nil when none of it shows.
    public var frame: SceneRect? {
        let margin: Double = switch mark.shape {
        case .note: 0
        // Its head is twice as wide as its line on each side.
        case .arrow(_, let stroke): stroke.width.value
        case .line(_, let stroke), .dashed(_, let stroke), .circle(_, let stroke), .rect(_, let stroke), .pen(_, let stroke): stroke.width.value / 2
        }
        let space = placement?.imageFrame ?? layout.bounds
        let ink: [ScenePoint]
        if let noteFrame {
            ink = [noteFrame.origin, ScenePoint(x: noteFrame.maxX, y: noteFrame.maxY)]
        } else {
            ink = points.map(scene)
        }
        let mx = margin * (placement?.scaleX ?? 1), my = margin * (placement?.scaleY ?? 1)
        let (xs, ys) = (ink.map(\.x), ink.map(\.y))
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return nil }
        let (x, y) = (max(left - mx, space.minX), max(top - my, space.minY))
        let (maxX, maxY) = (
            min(right + mx, space.maxX), min(bottom + my, space.maxY))
        return x < maxX && y < maxY ? SceneRect(x: x, y: y, width: maxX - x, height: maxY - y) : nil
    }

    private func native(_ point: ScenePoint, on target: BoardLayout.Placement?) throws(Failure) -> MarkPoint {
        if let target {
            do throws(MarkRefusal) { return try target.nativePoint(for: point) }
            catch { throw .invalid(error) }
        }
        guard let value = MarkPoint(x: point.x, y: point.y) else { throw .invalid(.outside) }
        return value
    }

    /// The chosen pen point takes precedence over the nearest one.
    public func handles(near pointer: ScenePoint? = nil, penPoint: Int? = nil) -> [MarkHandle] {
        let start = scene(points[0])
        switch mark.shape {
        case .arrow, .line, .dashed:
            return [MarkHandle(kind: .start, point: start), MarkHandle(kind: .end, point: scene(points[1]))]
        case .circle, .rect:
            let end = scene(points[1])
            let left = min(start.x, end.x), right = max(start.x, end.x)
            let top = min(start.y, end.y), bottom = max(start.y, end.y)
            return [MarkHandle(kind: .topLeft, point: ScenePoint(x: left, y: top)),
                    MarkHandle(kind: .topRight, point: ScenePoint(x: right, y: top)),
                    MarkHandle(kind: .bottomRight, point: ScenePoint(x: right, y: bottom)),
                    MarkHandle(kind: .bottomLeft, point: ScenePoint(x: left, y: bottom))]
        case .note:
            guard let box = noteFrame else { return [] }
            return [MarkHandle(kind: .width, point: ScenePoint(x: box.maxX, y: box.minY + box.size.height / 2))]
        case .pen:
            if let penPoint {
                guard (1...points.count).contains(penPoint) else { return [] }
                return [MarkHandle(kind: .point(penPoint), point: scene(points[penPoint - 1]))]
            }
            guard let pointer else { return [] }
            var nearest = 0, distance = Double.infinity
            for i in points.indices {
                let p = scene(points[i])
                let d = hypot(p.x - pointer.x, p.y - pointer.y)
                if d <= distance {
                    nearest = i
                    distance = d
                }
            }
            return [MarkHandle(kind: .point(nearest + 1), point: scene(points[nearest]))]
        }
    }

    /// Whether `point` of its picture shows: neither cropped away nor under a picture in front.
    private func shows(_ point: ScenePoint) -> Bool {
        guard layout.hasPictureEdits, let placement else { return true }
        return layout.exposure[placement.panel.id]!.image.touches(point)
    }

    /// At equal distances the last handle wins, including at the six-point limit. One that does not show takes no press.
    public func handle(at point: ViewPoint, in board: DrawnBoard, penPoint: Int? = nil) -> MarkHandle.Kind? {
        var nearest: MarkHandle.Kind?
        var distance = 6.0
        for handle in handles(near: board.scenePoint(at: point), penPoint: penPoint) where shows(handle.point) {
            let p = board.viewPoint(of: handle.point)
            let d = hypot(p.x - point.x, p.y - point.y)
            if d <= distance {
                nearest = handle.kind
                distance = d
            }
        }
        return nearest
    }

    /// Both pointer positions are on the sheet, each from its own drawn frame.
    public func drag(
        from press: ScenePoint, to pointer: ScenePoint, handle: MarkHandle.Kind? = nil
    ) throws(Failure) -> MarkShape? {
        guard press != pointer else { return nil }
        guard let handle else { return try moved(dx: pointer.x - press.x, dy: pointer.y - press.y) }
        let chosen: Int? = if case .point(let n) = handle { n } else { nil }
        guard let held = handles(penPoint: chosen).first(where: { $0.kind == handle }) else { throw .wrongHandle }
        // The handle keeps its distance from the pointer, which can take it from a few points beside.
        let local = try native(
            ScenePoint(x: pointer.x + (held.point.x - press.x), y: pointer.y + (held.point.y - press.y)), on: placement)
        let x = min(area.maxX, max(area.minX, local.x)), y = min(area.maxY, max(area.minY, local.y))
        let tip = MarkPoint(x: x, y: y)!
        var edited = points
        switch (mark.shape, handle) {
        case (.line, .start), (.arrow, .start), (.dashed, .start): edited[0] = tip
        case (.line, .end), (.arrow, .end), (.dashed, .end): edited[1] = tip
        case (.pen, .point(let n)) where (1...points.count).contains(n): edited[n - 1] = tip
        case (.rect, .topLeft), (.rect, .topRight), (.rect, .bottomLeft), (.rect, .bottomRight),
             (.circle, .topLeft), (.circle, .topRight), (.circle, .bottomLeft), (.circle, .bottomRight):
            // Each axis can belong to a different stored corner. Keep that assignment across a crossing.
            let corner = try native(held.point, on: placement)
            let firstX = abs(corner.x - points[0].x) < abs(corner.x - points[1].x)
            let firstY = abs(corner.y - points[0].y) < abs(corner.y - points[1].y)
            edited[0] = MarkPoint(x: firstX ? x : points[0].x, y: firstY ? y : points[0].y)!
            edited[1] = MarkPoint(x: firstX ? points[1].x : x, y: firstY ? points[1].y : y)!
        case (.note(let note), .width):
            if let placement, !placement.panel.transform.isIdentity {
                return try resized(note, on: placement, by: pointer.x - press.x)
            }
            guard let width = MarkLength(local.x - note.at.x) else { throw .noteDoesNotFit }
            guard width != note.width else { return nil }
            let changed = Note(at: note.at, text: note.text, size: note.size, width: width, color: note.color, fill: note.fill)
            let box = SceneSize(width: width.value, height: changed.measuredHeight)
            guard size.fittingOrigin(for: box, at: note.at) == ScenePoint(x: note.at.x, y: note.at.y) else {
                throw .noteDoesNotFit
            }
            return .note(changed)
        default: throw .wrongHandle
        }
        guard edited != points else { return nil }
        if let field = outside(edited).first { throw .outside(field) }
        return try shape(with: edited)
    }

    /// The upright note keeps its displayed top left when the right edge moves.
    private func resized(_ note: Note, on picture: BoardLayout.Placement, by dx: Double) throws(Failure) -> MarkShape? {
        guard let frame = noteFrame, frame.size.width + dx > 0,
              let value = picture.mapping.nativeWidth(forSheetWidth: frame.size.width + dx),
              let width = MarkLength(value) else { throw .noteDoesNotFit }
        guard width != note.width else { return nil }
        let changed = Note(at: note.at, text: note.text, size: note.size, width: width, color: note.color, fill: note.fill)
        let box = TransformedPlace.NoteSize(width: value, height: changed.measuredHeight)
        let centre = ScenePoint(x: frame.minX + value * picture.scaleX / 2, y: frame.minY + box.height * picture.scaleY / 2)
        // The way to the sheet and back can round past the edge the note lies at.
        guard let wanted = picture.mapping.noteOrigin(for: box, centre: centre), let at = picture.mapping.fittingOrigin(for: box, at: wanted),
              abs(at.x - wanted.x) < 1e-6, abs(at.y - wanted.y) < 1e-6 else { throw .noteDoesNotFit }
        return .note(Note(at: at, text: note.text, size: note.size, width: width, color: note.color, fill: note.fill))
    }

    /// Count all key downs since the first press, including repeats, until key up.
    public func nudge(_ direction: FlipDirection, count: Int = 1) throws(Failure) -> MarkShape? {
        guard count > 0 else { return nil }
        let step = Double(count)
        switch direction {
        case .left: return try moved(dx: -step, dy: 0)
        case .right: return try moved(dx: step, dy: 0)
        case .up: return try moved(dx: 0, dy: -step)
        case .down: return try moved(dx: 0, dy: step)
        }
    }

    private func moved(dx: Double, dy: Double) throws(Failure) -> MarkShape? {
        var dx = dx, dy = dy
        if let placement, !placement.panel.transform.isIdentity {
            let origin = placement.imageFrame.origin
            let a = try native(origin, on: placement)
            let b = try native(ScenePoint(x: origin.x + dx, y: origin.y + dy), on: placement)
            dx = b.x - a.x
            dy = b.y - a.y
        }
        let edited: [MarkPoint]
        if let box = noteBox, let placement, !placement.panel.transform.isIdentity {
            guard let wanted = MarkPoint(x: points[0].x + dx, y: points[0].y + dy),
                  let origin = placement.mapping.fittingOrigin(for: .init(width: box.width, height: box.height), at: wanted)
            else { throw .tooLarge }
            edited = [origin]
        } else if let box = noteBox {
            guard let wanted = MarkPoint(x: points[0].x + dx, y: points[0].y + dy),
                  let origin = size.fittingOrigin(for: box, at: wanted) else { throw .tooLarge }
            edited = [MarkPoint(x: origin.x, y: origin.y)!]
        } else {
            var lowX = points[0].x, highX = lowX, lowY = points[0].y, highY = lowY
            for point in points.dropFirst() {
                lowX = min(lowX, point.x)
                highX = max(highX, point.x)
                lowY = min(lowY, point.y)
                highY = max(highY, point.y)
            }
            guard highX - lowX <= area.size.width, highY - lowY <= area.size.height else { throw .tooLarge }
            let x = min(area.maxX - highX, max(area.minX - lowX, dx))
            let y = min(area.maxY - highY, max(area.minY - lowY, dy))
            // The final sum can round past the edge. Leave an unmoved coordinate untouched.
            edited = points.map { point in
                MarkPoint(x: x == 0 ? point.x : min(area.maxX, max(area.minX, point.x + x)),
                          y: y == 0 ? point.y : min(area.maxY, max(area.minY, point.y + y)))!
            }
        }
        guard edited != points else { return nil }
        return try shape(with: edited)
    }

    /// The new record stays at the same place on the sheet, including points outside the new target.
    public func retarget(to panel: PanelID?) throws(Failure) -> MarkReshape {
        guard panel != mark.panel else { return self }
        let target = try Self.place(panel, in: layout)
        var converted: [MarkPoint] = []
        if let box = noteBox, let frame = noteFrame,
           placement?.panel.transform.isIdentity == false || target?.panel.transform.isIdentity == false {
            let centre = ScenePoint(x: frame.minX + frame.size.width / 2, y: frame.minY + frame.size.height / 2)
            let point = try native(centre, on: target)
            guard let at = MarkPoint(x: point.x - box.width / 2, y: point.y - box.height / 2) else { throw .invalid(.outside) }
            converted = [at]
        } else {
            for point in points {
                converted.append(try native(scene(point), on: target))
            }
        }
        let record = Mark(id: mark.id, panel: panel, shape: try shape(with: converted))
        return try MarkReshape(record, in: layout)
    }

    /// Coordinates to correct in the inspector. A note must fit with its full width and height.
    public var invalidFields: [MarkField] {
        guard let box = noteBox else { return outside(points) }
        let at = points[0]
        var fields: [MarkField] = []
        if let placement, !placement.panel.transform.isIdentity {
            guard let fit = placement.mapping.fittingOrigin(for: .init(width: box.width, height: box.height), at: at)
            else { return [.originX, .originY] }
            if fit.x != at.x { fields.append(.originX) }
            if fit.y != at.y { fields.append(.originY) }
            return fields
        }
        if at.x < 0 || at.x >= size.width || at.x + box.width > size.width { fields.append(.originX) }
        if at.y < 0 || at.y >= size.height || at.y + box.height > size.height { fields.append(.originY) }
        return fields
    }

    private func outside(_ coordinates: [MarkPoint]) -> [MarkField] {
        var fields: [MarkField] = []
        for (i, p) in coordinates.enumerated() {
            if p.x < area.minX || p.x > area.maxX {
                if case .pen = mark.shape { fields.append(.pointX(i + 1)) }
                else { fields.append(i == 0 ? .startX : .endX) }
            }
            if p.y < area.minY || p.y > area.maxY {
                if case .pen = mark.shape { fields.append(.pointY(i + 1)) }
                else { fields.append(i == 0 ? .startY : .endY) }
            }
        }
        return fields
    }

    private func shape(with edited: [MarkPoint]) throws(Failure) -> MarkShape {
        switch mark.shape {
        case .arrow(_, let stroke), .line(_, let stroke), .dashed(_, let stroke):
            guard let line = MarkSegment(from: edited[0], to: edited[1]) else { throw .invalid(.sameEnds) }
            if case .arrow = mark.shape { return .arrow(line, stroke) }
            if case .dashed = mark.shape { return .dashed(line, stroke) }
            return .line(line, stroke)
        case .rect(_, let stroke), .circle(_, let stroke):
            guard let box = MarkBox(from: edited[0], to: edited[1]) else { throw .invalid(.flatBox) }
            if case .rect = mark.shape { return .rect(box, stroke) }
            return .circle(box, stroke)
        case .pen(_, let stroke):
            guard let path = MarkPath(edited) else { throw .invalid(.singlePoint) }
            return .pen(path, stroke)
        case .note(let note):
            return .note(Note(at: edited[0], text: note.text, size: note.size, width: note.width,
                              color: note.color, fill: note.fill))
        }
    }
}
