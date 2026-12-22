import TackCore

/// The problems a window has now, and whether its card lists them: from each change of the list until the card is closed.
public struct ProblemNotice: Sendable {
    private var problems: [TackError] = []
    private var isClosed = false

    public init() {}

    public var isShown: Bool { !problems.isEmpty && !isClosed }

    public var title: String {
        problems.count == 1 ? "1 thing can’t be shown" : "\(problems.count) things can’t be shown"
    }

    /// The problems as `problemLines` gives them, in its order.
    public func lines(shown: Int) -> [String] {
        problemLines(board: nil, marks: problems, images: [], shown: shown)
    }

    /// Takes the window's problems, all of them. False when they are the ones it has.
    public mutating func update(board: TackError?, marks: [TackError], images: [TackError]) -> Bool {
        let found = (board.map { [$0] } ?? []) + marks + images
        guard found != problems else { return false }
        problems = found
        isClosed = false
        return true
    }

    public mutating func close() {
        isClosed = true
    }
}
