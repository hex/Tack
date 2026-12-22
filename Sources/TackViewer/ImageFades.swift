import TackCore

/// Fades each panel's image in over its placeholder, once: the first time the image is drawn, when the placeholder
/// was on screen before it. An image ready before its panel was first drawn shows at once, and so does whatever
/// texture a panel's image is drawn from later.
public struct ImageFades: Sendable {
    private enum Entrance {
        /// Only the panel's placeholder was drawn so far.
        case waiting
        case fading(from: MediaTime, duration: Double)
        case done
    }

    /// The panels drawn so far, in view or not.
    private var entrances: [PanelID: Entrance] = [:]
    /// When the last fade started so far ends.
    private var end = MediaTime(seconds: 0)

    public init() {}

    /// Notes that a frame drew `panel`'s placeholder.
    public mutating func drewPlaceholder(of panel: PanelID) {
        if entrances[panel] == nil { entrances[panel] = .waiting }
    }

    /// How opaque to draw `panel`'s image over its placeholder, 0 to 1, in a frame that reaches the screen at
    /// `time`. The first such frame starts a fade of `duration` seconds, when there is one to do.
    public mutating func opacity(of panel: PanelID, at time: MediaTime, duration: @autoclosure () -> Double) -> Double {
        switch entrances[panel] {
        case .done:
            return 1
        case nil:
            entrances[panel] = .done
            return 1
        case .waiting:
            let duration = duration()
            entrances[panel] = .fading(from: time, duration: duration)
            end = MediaTime(seconds: max(end.seconds, time.seconds + duration))
            return 0
        case .fading(let start, let duration):
            let opacity = (time.seconds - start.seconds) / duration
            guard opacity < 1 else {
                entrances[panel] = .done
                return 1
            }
            return opacity
        }
    }

    /// Whether a frame after the one at `time` shows an image further into its fade. It goes by the time alone, so
    /// a panel moved out of view holds up nothing.
    public func isRunning(at time: MediaTime) -> Bool {
        time.seconds < end.seconds
    }
}
