import TackCore

/// The person draws on the picture of the comment they type, one shape after the other with the mouse or by numbers, or corrects one that
/// is there. The words and the pin stay as they are.
public struct CommentDrawingSession: Sendable {
    /// The numbers of a shape being typed.
    public struct Typed: Sendable {
        public fileprivate(set) var form: MarkForm
        /// What the shape is called.
        public let name: String
        /// Its place in paint order; nil for one to add.
        fileprivate let index: Int?
        fileprivate var isTouched = false
    }

    public private(set) var ink: CommentDrawingDraft
    /// Nil while the mouse draws.
    public private(set) var typed: Typed?
    /// What the next shape is; nil when the person came to correct one, which is all there is to do then.
    public let tool: CommentDrawingDraft.Tool?

    /// Nil while the person does not draw on the picture of `draft`.
    public init?(_ draft: BoardEditing.CommentDraft) {
        guard let drawing = draft.drawing else { return nil }
        ink = CommentDrawingDraft(draft)
        switch drawing {
        case .adding(let tool): self.tool = tool
        case .changing(let index):
            tool = nil
            do throws(MarkFormError) {
                typed = Typed(form: try ink.form(at: index), name: ink.drawings[index].kind, index: index)
            } catch {
                preconditionFailure("comment \(draft.number) has no shape \(index) to correct: \(error.message)")
            }
        }
    }

    // MARK: - The mouse

    /// The button went down. What is typed of the numbers of a shape is applied first, and stays when it is refused.
    public mutating func press(at point: ViewPoint, in board: DrawnBoard) throws(MarkFormError) {
        guard let tool else { return }
        try settle()
        try ink.press(tool, at: point, in: board)
    }

    public mutating func move(to point: ViewPoint, in board: DrawnBoard) throws(MarkFormError) { try ink.move(to: point, in: board) }

    public mutating func release(at point: ViewPoint, in board: DrawnBoard) throws(MarkFormError) { try ink.release(at: point, in: board) }

    /// Gives up the shape under the pointer.
    public mutating func cancelPress() { ink.cancelPress() }

    // MARK: - The numbers

    /// Has the numbers of the next shape typed, but while one is drawn or typed.
    public mutating func type() throws(MarkFormError) {
        guard let tool, typed == nil, !ink.isCapturing else { return }
        try ink.checkRoom()
        typed = Typed(form: ink.form(for: tool), name: tool.name, index: nil)
    }

    public mutating func setText(_ text: String, for field: MarkField) {
        typed?.form.setText(text, for: field)
        typed?.isTouched = true
    }

    /// Takes the shape as its numbers have it. True when the person is done with that. One refused is typed on.
    public mutating func apply() throws(MarkFormError) -> Bool {
        if let typed {
            try ink.apply(typed.form, replacing: typed.index)
            self.typed = nil
        }
        return tool == nil
    }

    /// Before the person goes on to something else: applies the numbers, or drops them when none was typed.
    public mutating func settle() throws(MarkFormError) {
        if typed?.isTouched == true { _ = try apply() } else { typed = nil }
    }

    // MARK: - The end

    /// Escape gives up the shape under the pointer, or else the numbers typed. True when the person is done with drawing: there was
    /// neither, or it was all they came for.
    public mutating func giveUp() -> Bool {
        if ink.isCapturing {
            cancelPress()
            return false
        }
        defer { typed = nil }
        return typed == nil || tool == nil
    }

    /// What shows on the picture: the shapes in paint order, and the one drawn or typed as it would be now.
    public var shapes: [CommentDrawing] {
        var shapes = ink.drawings
        if let typed {
            var form = typed.form
            guard let shape = try? form.apply(), let drawing = try? ink.drawing(shape) else { return shapes }
            if let index = typed.index { shapes[index] = drawing } else { shapes.append(drawing) }
        } else if let stroke = ink.stroke {
            shapes.append(stroke)
        }
        return shapes
    }
}
