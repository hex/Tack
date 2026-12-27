import TackCore

/// One drag or run of arrow presses. Every preview starts from the mark at the first press.
public struct MarkGesture: Sendable {
    public enum Input: Sendable {
        case drag(ScenePoint, handle: MarkHandle.Kind?)
        case key(FlipDirection)
    }

    private let original: MarkReshape
    private let sheet: BoardSheet
    private let folder: FileID
    private let layout: BoardLayout
    private var input: Input?
    private var count = 0

    /// A cancelled press still owns its release.
    public private(set) var isCapturing = true
    public private(set) var preview: Mark?

    public init(_ mark: Mark, on sheet: BoardSheet, in folder: FileID, input: Input) throws(MarkReshape.Failure) {
        let layout = BoardLayout(sheet)
        original = try MarkReshape(mark, in: layout)
        self.layout = layout
        self.sheet = sheet
        self.folder = folder
        self.input = sheet.marks.contains(where: { $0.isExactly(mark) }) ? input : nil
    }

    /// Keep a held gesture through unrelated writes, but never through a change to its record or target.
    public mutating func read(_ shown: BoardSheet?, in folder: FileID?) {
        guard input != nil else { return }
        let mark = original.mark
        guard let shown, folder == self.folder, shown.id == sheet.id,
              shown.marks.contains(where: { $0.isExactly(mark) }) else {
            cancel()
            return
        }
        let current = BoardLayout(shown)
        if let panel = mark.panel {
            guard current.showsPicture(panel, as: layout) else {
                cancel()
                return
            }
        } else if current.bounds != layout.bounds {
            cancel()
        }
    }

    /// Include the release point. A refused position clears the previous preview.
    public mutating func drag(to point: ScenePoint) throws(MarkReshape.Failure) {
        guard case .drag(let start, let handle) = input else { return }
        preview = nil
        let shape = try original.drag(from: start, to: point, handle: handle)
        try show(shape)
    }

    /// Call once per key down, including the first.
    public mutating func nudge() throws(MarkReshape.Failure) {
        guard case .key(let direction) = input else { return }
        preview = nil
        count += 1
        let shape = try original.nudge(direction, count: count)
        try show(shape)
    }

    private mutating func show(_ shape: MarkShape?) throws(MarkReshape.Failure) {
        guard let shape else { return }
        let mark = Mark(id: original.mark.id, panel: original.mark.panel, shape: shape)
        if let field = try MarkReshape(mark, in: layout).invalidFields.first { throw .outside(field) }
        preview = mark
    }

    /// Escape, a cover, a switch or loss of focus discards the preview.
    public mutating func cancel() {
        input = nil
        preview = nil
    }

    /// Consume the release once, returning only a changed, valid record.
    public mutating func release() -> MarkChange? {
        defer {
            cancel()
            isCapturing = false
        }
        guard let preview else { return nil }
        return MarkChange(from: original.mark, to: preview, on: sheet)
    }
}
