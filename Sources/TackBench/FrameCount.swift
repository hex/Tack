/// The measured window's frames within the path as they reached the screen: readings of the Mac,
/// which nothing judges; Deadlines is the bar for frame timing. A frame is
/// long when it stays on screen more than 12.5 ms, 1.5 refreshes at 120 Hz: the time from its
/// presentedTime to the next frame's. Only frames shown count. A drawable dropped between two frames
/// shown on time hides nothing, and a dropped one that does shows as the long frame before the next
/// one shown, as it does in a trace. The display link pauses when nothing moves; the first frame after
/// a pause starts a new run, and the time across the pause is not a frame.
public struct FrameCount: Hashable, Sendable {
    /// The longest a frame may stay on screen, in seconds.
    public static let longestFrame = 0.0125
    /// The built-in display's refresh period at 120 Hz, in seconds.
    public static let refreshPeriod = 1.0 / 120

    public struct LongFrame: Hashable, Sendable {
        /// The update of the frame shown after the long one.
        public let update: Int
        /// How long the frame before it stayed on screen, in seconds.
        public let interval: Double
        public let causes: [Cause]
    }

    /// Why a frame stayed on screen too long, read from the frames on either side of it.
    public enum Cause: Hashable, Sendable {
        /// A drawable between the two frames shown never reached the screen.
        case dropped
        /// The frame shown after it reached the screen half a refresh or more after the moment it was
        /// drawn for.
        case late
        /// The display link offered no update for more than 1.5 refreshes between the two: the app
        /// was never asked for a frame in between.
        case notOffered
        /// The self-test skipped an update between the two.
        case skipped
    }

    public let long: [LongFrame]
    /// Updates whose drawable never reached the screen.
    public let dropped: [Int]
    public let framesShown: Int
    /// The longest any frame stayed on screen, in seconds; nil with fewer than two frames in a run.
    public let longestInterval: Double?
    /// The median time a frame stayed on screen, in seconds: how often the app's frames changed, not
    /// the display's refresh rate, since a display at 120 Hz that shows the app every other refresh
    /// gives the median a 60 Hz one does; the trace's display intervals give the rate. The mean of
    /// the middle two of an even count; nil with fewer than two frames in a run.
    public let medianInterval: Double?
    /// The self-test's skipped updates whose next frame shown is long, and those whose next frame is not.
    public let skipsShown: [Int]
    public let skipsHidden: [Int]

    public init(_ log: BenchLog) {
        guard log.path != nil else { preconditionFailure("the \(log.scenario) log has no path: it never started") }
        var long: [LongFrame] = []
        var dropped: [Int] = []
        var shown = 0
        var intervals: [Double] = []
        let skips = log.skipped.filter { $0.window == log.measuredWindow }
        var lastShown: (frame: FrameRecord, presented: Double)?
        var droppedSince: [FrameRecord] = []
        for frame in log.pathFrames {
            guard let presented = frame.presented else {
                preconditionFailure(
                    "update \(frame.update) of window \(frame.window) has no presentedTime: check unpresented() before counting")
            }
            if frame.resumed {
                lastShown = nil
                droppedSince = []
            }
            guard presented > 0 else {
                dropped.append(frame.update)
                droppedSince.append(frame)
                continue
            }
            shown += 1
            if let lastShown {
                let interval = presented - lastShown.presented
                intervals.append(interval)
                if interval > Self.longestFrame {
                    let causes = Self.causes(of: frame, after: lastShown.frame, dropped: droppedSince, skips: skips)
                    long.append(LongFrame(update: frame.update, interval: interval, causes: causes))
                }
            }
            lastShown = (frame, presented)
            droppedSince = []
        }
        self.long = long
        self.dropped = dropped
        framesShown = shown
        longestInterval = intervals.max()
        let sorted = intervals.sorted()
        medianInterval = sorted.isEmpty ? nil : (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        let windowShown = log.frames.filter { $0.window == log.measuredWindow && ($0.presented ?? 0) > 0 }
        let longUpdates = Set(long.map(\.update))
        var skipsShown: [Int] = []
        var skipsHidden: [Int] = []
        for skip in log.skipped where skip.window == log.measuredWindow {
            if let next = windowShown.first(where: { $0.update > skip.update }), longUpdates.contains(next.update) {
                skipsShown.append(skip.update)
            } else {
                skipsHidden.append(skip.update)
            }
        }
        self.skipsShown = skipsShown
        self.skipsHidden = skipsHidden
    }

    /// Why `frame`, shown after `previous` with the drawables `dropped` and the self-test's `skips`
    /// between them, came too late.
    private static func causes(
        of frame: FrameRecord, after previous: FrameRecord, dropped: [FrameRecord], skips: [SkippedUpdate]
    ) -> [Cause] {
        let skipped = skips.filter { previous.update < $0.update && $0.update < frame.update }
        let offered = ([previous.presentation] + dropped.map(\.presentation) + skipped.map(\.presentation)
            + [frame.presentation]).sorted()
        var causes: [Cause] = []
        if !dropped.isEmpty {
            causes.append(.dropped)
        }
        if let presented = frame.presented, presented - frame.presentation >= refreshPeriod / 2 {
            causes.append(.late)
        }
        if zip(offered, offered.dropFirst()).contains(where: { $1 - $0 > longestFrame }) {
            causes.append(.notOffered)
        }
        if !skipped.isEmpty {
            causes.append(.skipped)
        }
        return causes
    }
}
