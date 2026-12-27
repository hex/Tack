import TackCore

extension CommentDrawing {
    /// What a person calls it.
    var kind: String {
        switch self {
        case .arrow: "Arrow"
        case .rect: "Box"
        }
    }

    /// Where it starts and ends, in pixels of its picture.
    var ends: String {
        let (start, end) = switch self {
        case .arrow(let line, _): (line.from, line.to)
        case .rect(let box, _): (box.from, box.to)
        }
        return "(\(decimal(start.x)), \(decimal(start.y))) to (\(decimal(end.x)), \(decimal(end.y)))"
    }
}

/// Arrows and boxes in paint order, in the pixels of the picture the comment belongs to.
public struct CommentDrawingDraft: Sendable {
    /// In the order of the menu.
    public enum Tool: CaseIterable, Sendable {
        case arrow, box

        public var name: String { self == .arrow ? "Arrow" : "Box" }
        var stroke: MarkTool { self == .arrow ? .arrow : .rectangle }
    }

    private static let style = Stroke(width: MarkDefaults.strokeWidth, color: MarkDefaults.strokeColor)
    let target: CommentTarget
    public let picture: PanelID
    public let title: String
    public private(set) var drawings: [CommentDrawing]
    public private(set) var mapping: MarkMapping?
    public private(set) var isCapturing = false
    public var canAdd: Bool { !isCapturing && drawings.count < CommentDrawing.limit }

    public init(_ draft: BoardEditing.CommentDraft) {
        picture = draft.picture
        target = draft.target
        drawings = draft.drawings
        title = draft.seen.map { "Drawing on #\($0.item.number)" } ?? "Drawing on new comment"
    }

    private var size: SceneSize {
        SceneSize(width: Double(target.size.width), height: Double(target.size.height))
    }

    private func refuse(_ message: String) -> MarkFormError { MarkFormError(field: nil, message: message) }

    func checkRoom() throws(MarkFormError) {
        guard drawings.count < CommentDrawing.limit else { throw refuse("A comment holds at most 32 drawings.") }
    }

    /// The press must land on the same image, including when the picture has moved.
    public mutating func press(_ tool: Tool, at point: ViewPoint, in board: DrawnBoard) throws(MarkFormError) {
        guard !isCapturing else { return }
        try checkRoom()
        guard board.place(at: point) == .image(picture),
              let place = board.layout.placements.first(where: { $0.panel.id == picture }),
              place.panel.image == target.image, place.panel.size == target.size else {
            throw refuse("Draw inside the chosen picture.")
        }
        do throws(MarkRefusal) {
            mapping = try MarkMapping(at: point, in: board, tool: tool.stroke, target: .picture)
        } catch { throw refuse("Draw inside the chosen picture.") }
        isCapturing = true
    }

    public mutating func move(to point: ViewPoint, in board: DrawnBoard) throws(MarkFormError) {
        do throws(MarkRefusal) {
            try mapping?.move(to: point, in: board)
        } catch {
            cancelPress()
            throw refuse(error.message ?? "Draw inside the chosen picture.")
        }
    }

    /// Escape gives up only this stroke. Its release still belongs to the drawing.
    public mutating func cancelPress() { mapping = nil }

    public mutating func release(at point: ViewPoint, in board: DrawnBoard) throws(MarkFormError) {
        defer {
            mapping = nil
            isCapturing = false
        }
        try move(to: point, in: board)
        guard let mapping else { return }
        let shape: MarkShape
        do throws(MarkRefusal) {
            shape = try mapping.end(with: Self.style).shape
        } catch { throw refuse(error.message ?? "Draw inside the chosen picture.") }
        drawings.append(try drawing(shape))
    }

    /// The shape under the pointer as it would be now; nil before it is one.
    var stroke: CommentDrawing? {
        guard let shape = (try? mapping?.end(with: Self.style))?.shape else { return nil }
        return try? drawing(shape)
    }

    /// One row of the ordered list, with its endpoints in picture pixels.
    public func accessibilityLabel(at index: Int) -> String? {
        guard drawings.indices.contains(index) else { return nil }
        let name = target.label?.text ?? "Picture"
        return "\(drawings[index].kind) \(index + 1) of \(drawings.count), \(name), \(drawings[index].ends)"
    }

    /// Every new drawing starts with the comment style.
    public func form(for tool: Tool) -> MarkForm {
        MarkForm(tool: tool.stroke, panel: picture, size: size, stroke: Self.style)
    }

    public func form(at index: Int) throws(MarkFormError) -> MarkForm {
        guard drawings.indices.contains(index) else { throw refuse("Choose a drawing.") }
        return try MarkForm(shape: drawings[index].mark(on: picture).shape, panel: picture, size: size)
    }

    /// A replacement keeps its place in paint order, even at the limit.
    public mutating func apply(_ form: MarkForm, replacing index: Int? = nil) throws(MarkFormError) {
        guard !isCapturing else { return }
        guard form.panel == picture, form.size == size else { throw refuse("Draw inside the chosen picture.") }
        if let index {
            guard drawings.indices.contains(index) else { throw refuse("Choose a drawing.") }
        } else {
            try checkRoom()
        }
        var values = form
        let result = try drawing(values.apply())
        if let index { drawings[index] = result } else { drawings.append(result) }
    }

    func drawing(_ shape: MarkShape) throws(MarkFormError) -> CommentDrawing {
        switch shape {
        case .arrow(let line, let stroke): return .arrow(line, stroke)
        case .rect(let box, let stroke): return .rect(box, stroke)
        default: throw refuse("Choose Arrow or Box.")
        }
    }

    public mutating func remove(at index: Int) {
        guard !isCapturing, drawings.indices.contains(index) else { return }
        drawings.remove(at: index)
    }
}
