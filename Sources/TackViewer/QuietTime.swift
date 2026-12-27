/// How long the person has done nothing, which a window waits for before it goes to pictures put on another sheet.
public struct QuietTime: Sendable {
    /// How long that has to be, in seconds.
    private static let least = 1.5

    /// When the app itself was given the last key, click, scroll, pinch or movement of the pointer, in seconds since the Mac started.
    private var last: Double?

    public init() {}

    /// The app was given one at `time`.
    public mutating func gotInput(at time: Double) {
        last = time
    }

    /// Whether nothing was done for long enough at `now`. `count` is how many seconds ago the Mac has the last of what was done in any
    /// app. That is up to a second behind, and does not have yet what the app was given just now.
    public func isLongEnough(at now: Double, macCount count: Double) -> Bool {
        min(count, last.map { now - $0 } ?? .infinity) >= Self.least
    }
}
