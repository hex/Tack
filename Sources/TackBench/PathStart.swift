/// A board window open at an update of the measured window before its path starts.
public struct OpenWindow: Hashable, Sendable {
    public var number: Int
    /// The canvas in device pixels.
    public var width: Int
    public var height: Int
    /// The panels its board lays out now, which its next frame draws: 0 before the board is read.
    public var panels: Int

    public init(number: Int, width: Int, height: Int, panels: Int) {
        self.number = number
        self.width = width
        self.height = height
        self.panels = panels
    }
}

/// Whether the measured window's path starts at an update.
public enum PathStart: Equatable, Sendable {
    /// The path starts at this update, and the memory budget prices `panels` across the windows open.
    case start(panels: Int)
    /// The path waits for a later update, for `reason`.
    case wait(String)
}

extension BenchLog {
    /// Whether the measured window's path starts at an update of it, with `open` the windows open then
    /// and `measuredVisible` whether the measured window shows on screen. It starts once that window
    /// shows its board and every window open has drawn a frame and laid out its board; the budget
    /// prices the panels each lays out then, which the measured window's update draws.
    public func pathStart(open: [OpenWindow], measuredVisible: Bool) -> PathStart {
        guard let measured = open.first(where: { $0.number == measuredWindow }) else {
            preconditionFailure("window \(measuredWindow) is not open at its own update")
        }
        guard measured.panels > 0 else { return .wait("window \(measuredWindow) has not read its board") }
        guard measuredVisible else { return .wait("window \(measuredWindow) is covered") }
        for window in open.sorted(by: { $0.number < $1.number }) {
            guard frames.contains(where: { $0.window == window.number }) else {
                return .wait("window \(window.number) has drawn no frame")
            }
            guard window.panels > 0 else { return .wait("window \(window.number) has not read its board") }
        }
        return .start(panels: open.reduce(0) { $0 + $1.panels })
    }
}
