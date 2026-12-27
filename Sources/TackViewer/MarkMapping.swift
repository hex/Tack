import Foundation
import TackCore

extension BoardLayout.Placement {
    /// A point of the sheet in pixels from the top left of this picture.
    public func nativePoint(for point: ScenePoint) throws(MarkRefusal) -> MarkPoint {
        guard let native = mapping.nativePoint(for: point) else { throw .outside }
        return native
    }

    /// Where a pixel of this picture lies on the sheet. Not a number for one further out than numbers go.
    public func scenePoint(for point: MarkPoint) -> ScenePoint {
        mapping.scenePoint(for: point) ?? ScenePoint(x: .nan, y: .nan)
    }
}

extension DrawnBoard {
    /// Where the frame drew a point of the sheet in the view.
    public func viewPoint(of point: ScenePoint) -> ViewPoint {
        ViewPoint(
            x: (point.x * projection.scale + projection.offset.x) / viewport.backingScale,
            y: (point.y * projection.scale + projection.offset.y) / viewport.backingScale)
    }
}

/// In the order of the menus.
public enum MarkTool: CaseIterable, Sendable {
    case arrow, line, dashed, rectangle, circle, pen

    public var name: String {
        switch self {
        case .arrow: "Arrow"
        case .line: "Line"
        case .dashed: "Dashed"
        case .rectangle: "Rectangle"
        case .circle: "Circle"
        case .pen: "Pen"
        }
    }
}

/// In the order of the menus.
public enum MarkTarget: CaseIterable, Sendable {
    case picture, background

    public var name: String {
        switch self {
        case .picture: "Picture"
        case .background: "Background"
        }
    }
}

/// Why a stroke could not start, continue or make a mark.
public enum MarkRefusal: Error, Equatable, Sendable {
    case outside, emptySheet, chooseBackground, changed, notDragged, sameEnds, flatBox, singlePoint

    /// A press outside the sheet or under the controls needs no explanation.
    public var message: String? {
        switch self {
        case .outside: nil
        case .emptySheet: "Add a picture first."
        case .chooseBackground: "Choose Background to draw here."
        case .changed: "The picture or sheet changed. Review the stroke."
        case .notDragged: "Drag to draw a mark."
        case .sameEnds: "End the line somewhere other than where it starts."
        case .flatBox: "Give the shape both width and height."
        case .singlePoint: "Draw through at least two different points."
        }
    }
}

/// One stroke on the picture or background under the press.
public struct MarkMapping: Sendable {
    public let tool: MarkTool
    /// Nil for a stroke on the sheet itself.
    public var panel: PanelID? { picture?.panel.id }
    /// Pixels of the picture, or points of the sheet for Background.
    public private(set) var points: [MarkPoint]
    public private(set) var isDrag = false
    public private(set) var interrupted = false

    private let start: ViewPoint
    private let picture: BoardLayout.Placement?
    private let layout: BoardLayout
    /// What of the picture shows, in its pixels, or the whole sheet for Background.
    let area: SceneRect
    private var penEnded = false

    public init(at point: ViewPoint, in board: DrawnBoard, tool: MarkTool, target: MarkTarget) throws(MarkRefusal) {
        let view = board.viewport
        guard point.x >= view.coveredLeft, point.y >= view.coveredTop,
              point.x < view.size.width, point.y < view.size.height else { throw .outside }
        guard !board.layout.isEmpty else { throw .emptySheet }
        let scene = board.scenePoint(at: point)
        guard board.layout.bounds.contains(scene) else { throw .outside }
        layout = board.layout
        start = point
        self.tool = tool
        switch target {
        case .picture:
            guard case .image(let id) = board.place(at: point),
                  let placement = board.layout.placements.first(where: { $0.panel.id == id }) else { throw .chooseBackground }
            picture = placement
            area = placement.nativeCrop
            points = [try placement.nativePoint(for: scene)]
        case .background:
            picture = nil
            area = board.layout.bounds
            guard let first = MarkPoint(x: scene.x, y: scene.y) else { throw .outside }
            points = [first]
        }
    }

    func matches(_ layout: BoardLayout) -> Bool {
        guard let panel else { return layout.bounds == area }
        return layout.showsPicture(panel, as: self.layout)
    }

    /// Samples the pointer in the frame on screen, also when only the zoom moved.
    public mutating func move(to point: ViewPoint, in board: DrawnBoard) throws(MarkRefusal) {
        guard !interrupted, matches(board.layout) else {
            interrupted = true
            throw .changed
        }
        if hypot(point.x - start.x, point.y - start.y) >= BoardSelection.dragDistance { isDrag = true }
        guard !penEnded else { return }
        let scene = board.scenePoint(at: point)
        let sample: MarkPoint
        if let picture {
            sample = try picture.nativePoint(for: scene)
        } else {
            guard let background = MarkPoint(x: scene.x, y: scene.y) else { throw .outside }
            sample = background
        }
        let tip = clamped(sample)
        if tool == .pen {
            let next = tip == sample ? sample : crossing(from: points[points.count - 1], to: sample)
            if next != points.last { points.append(next) }
            penEnded = tip != sample
        } else if points.count == 1 {
            points.append(tip)
        } else {
            points[1] = tip
        }
    }

    private func clamped(_ point: MarkPoint) -> MarkPoint {
        MarkPoint(x: min(area.maxX, max(area.minX, point.x)), y: min(area.maxY, max(area.minY, point.y)))!
    }

    /// From inside to outside, the first edge reached has the smaller fraction of the segment.
    private func crossing(from a: MarkPoint, to b: MarkPoint) -> MarkPoint {
        func fraction(_ start: Double, _ end: Double, _ low: Double, _ limit: Double) -> Double {
            if end < low { return (low - start) / (end - start) }
            if end > limit { return (limit - start) / (end - start) }
            return .infinity
        }
        let x = fraction(a.x, b.x, area.minX, area.maxX)
        let y = fraction(a.y, b.y, area.minY, area.maxY)
        let edge = clamped(b)
        return clamped(MarkPoint(
            x: x <= y ? edge.x : a.x + y * (b.x - a.x),
            y: y <= x ? edge.y : a.y + x * (b.y - a.y))!)
    }

    /// The mark and the picture it belongs to, or nil for the background.
    public func end(with stroke: Stroke) throws(MarkRefusal) -> (shape: MarkShape, panel: PanelID?) {
        guard !interrupted else { throw .changed }
        guard isDrag else { throw .notDragged }
        let from = points[0], to = points[points.count - 1]
        switch tool {
        case .arrow, .line, .dashed:
            guard let segment = MarkSegment(from: from, to: to) else { throw .sameEnds }
            if tool == .arrow { return (.arrow(segment, stroke), panel) }
            if tool == .dashed { return (.dashed(segment, stroke), panel) }
            return (.line(segment, stroke), panel)
        case .rectangle, .circle:
            guard let box = MarkBox(from: from, to: to) else { throw .flatBox }
            return (tool == .rectangle ? .rect(box, stroke) : .circle(box, stroke), panel)
        case .pen:
            guard let path = MarkPath(points) else { throw .singlePoint }
            return (.pen(path, stroke), panel)
        }
    }
}

extension BoardLayout {
    /// The same file, mapping and exposed pixels under a mark. Its label band does not count: no mark lies on that.
    func showsPicture(_ id: PanelID, as other: BoardLayout) -> Bool {
        if sharesGeometry(with: other) { return true }
        guard let before = other.placements.first(where: { $0.panel.id == id }),
              let now = placements.first(where: { $0.panel.id == id }),
              now.mapping == before.mapping, now.panel.image == before.panel.image else { return false }
        return (!hasPictureEdits && !other.hasPictureEdits) || covers(of: now) == other.covers(of: before)
    }
}
