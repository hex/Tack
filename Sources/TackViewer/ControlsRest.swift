/// How long the controls over a board stay: until nothing has used the view for `delay`, and for as long as
/// something holds them.
public struct ControlsRest: Sendable {
    /// In seconds.
    public static let delay = 2.5
    /// When the pointer last moved over the view, or a key or a command last changed it.
    private var lastUse: MediaTime

    public init(usedAt time: MediaTime) {
        lastUse = time
    }

    public mutating func use(at time: MediaTime) {
        lastUse = time
    }

    /// How many seconds after `time` to ask again, or nil when the controls hide at `time`. They never hide with
    /// the pointer over them, the focus inside them or VoiceOver on.
    public func wait(at time: MediaTime, hovered: Bool, focused: Bool, voiceOver: Bool) -> Double? {
        let left = Self.delay - (time.seconds - lastUse.seconds)
        if left > 0 { return left }
        return hovered || focused || voiceOver ? Self.delay : nil
    }
}
