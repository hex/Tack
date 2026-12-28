/// Follows the Command key for the numbers of the sheets on their tabs: they show once it was held alone for a moment, and until it is let
/// go. A key that does something else with it, another modifier, or a press of the mouse before they show keeps them away until then.
public struct CommandHold: Sendable {
    /// How long the key is held before they show, in seconds: a shortcut typed at once shows none.
    public static let delay = 0.3

    private enum State: Equatable {
        case up
        /// Down alone since this time.
        case held(since: Double)
        case shown
        /// Down, and used for something else.
        case spent
    }

    private var state = State.up

    public init() {}

    public var showsNumbers: Bool { state == .shown }

    /// The modifiers changed at `time`, and Command is down, `alone` or with something else.
    public mutating func press(alone: Bool, at time: Double) {
        guard alone else {
            state = .spent
            return
        }
        if state == .up { state = .held(since: time) }
    }

    /// Command is up.
    public mutating func letGo() { state = .up }

    /// A key was pressed with it, one that goes to a sheet or another one.
    public mutating func key(goesToSheet: Bool) {
        if !goesToSheet, state != .up { state = .spent }
    }

    /// A button of the mouse was pressed with it.
    public mutating func click() {
        if case .held = state { state = .spent }
    }

    /// It is `time` now.
    public mutating func look(at time: Double) {
        if case .held(let since) = state, time >= since + Self.delay { state = .shown }
    }
}
