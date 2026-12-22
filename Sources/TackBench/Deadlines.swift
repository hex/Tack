/// The bar for frame timing: the measured window's updates in the path judged against the app's own
/// deadlines. An update misses when the app presented no drawable for it, when its present()
/// returned after the display link's targetTimestamp, when its GPU work ended after its
/// targetPresentationTimestamp, or when it follows a refresh the link never offered while the main
/// thread was busy for 1 ms or more over that refresh's deadline. Whether a drawable presented in time then reached
/// the screen is the Mac's doing: FrameCount reports it, and nothing here judges it. A frame with no
/// GPU end cannot be judged on its GPU deadline; shortfalls() names it.
public struct Deadlines: Hashable, Sendable {
    public enum Miss: Hashable, Sendable {
        /// The app presented no drawable for the update: the self-test's skip, or an update the log
        /// has no frame for.
        case notPresented
        /// present() returned this many seconds after the update's targetTimestamp.
        case presentAfterDeadline(Double)
        /// The command buffer's GPU work ended this many seconds after the update's
        /// targetPresentationTimestamp.
        case gpuAfterPresentation(Double)
        /// The display link offered no update for a refresh before this one while the main thread
        /// was busy for 1 ms or more over that refresh's deadline: the longest such busy span, in
        /// seconds.
        case mainThreadBusy(Double)
    }

    public struct MissedUpdate: Hashable, Sendable {
        public let update: Int
        public let misses: [Miss]
    }

    /// The path's updates that missed a deadline, in order.
    public let missed: [MissedUpdate]
    /// The updates the path covers: from its first to its last, each logged frame and skip.
    public let updates: Int
    /// The self-test's skipped updates in the path.
    public let skips: [Int]
    /// No update missed; in the self-test, exactly its skips missed, each by presenting nothing,
    /// which shows the check catches a miss.
    public let passes: Bool

    public init(_ log: BenchLog) {
        guard let path = log.path else { preconditionFailure("the \(log.scenario) log has no path: it never started") }
        let frames = Dictionary(log.pathFrames.map { ($0.update, $0) }, uniquingKeysWith: { first, _ in first })
        let skips = log.skipped.filter { $0.window == log.measuredWindow && path.contains($0.presentation) }.map(\.update)
        let logged = Array(frames.keys) + skips
        guard let first = logged.min(), let last = logged.max() else {
            missed = []
            updates = 0
            self.skips = []
            passes = false
            return
        }
        // Updates are numbered without gaps, skipped ones included: one with no frame presented nothing.
        missed = (first...last).compactMap { update in
            guard let frame = frames[update] else { return MissedUpdate(update: update, misses: [.notPresented]) }
            var misses: [Miss] = []
            if frame.presentReturned > frame.target {
                misses.append(.presentAfterDeadline(frame.presentReturned - frame.target))
            }
            if let end = frame.gpuEnd, end > 0, end > frame.presentation {
                misses.append(.gpuAfterPresentation(end - frame.presentation))
            }
            if let previous = frames[update - 1], !frame.resumed,
               let busy = Self.busyOverSkippedRefreshes(from: previous.target, to: frame.target, log.mainThreadBusy) {
                misses.append(.mainThreadBusy(busy))
            }
            return misses.isEmpty ? nil : MissedUpdate(update: update, misses: misses)
        }
        updates = last - first + 1
        self.skips = skips.sorted()
        passes = log.scenario == "selftest"
            ? !skips.isEmpty && missed == self.skips.map { MissedUpdate(update: $0, misses: [.notPresented]) }
            : missed.isEmpty
    }

    /// Between two display-link updates more than 1.5 refreshes apart, the refreshes the link never
    /// offered fall one refresh apart after the first update's target, up to half a refresh before
    /// the second's. The longest busy span over one of their deadlines, in seconds; nil for none.
    /// The shortest busy span that can have cost the display link a refresh: the main run loop
    /// also wakes for tens of microseconds at a refresh the link skips for its own reasons.
    static let shortestStall = 0.001

    private static func busyOverSkippedRefreshes(from first: Double, to second: Double, _ spans: [BusySpan]) -> Double? {
        let refresh = FrameCount.refreshPeriod
        guard second - first > 1.5 * refresh else { return nil }
        let skipped = sequence(first: first + refresh) { $0 + refresh }.prefix { $0 < second - refresh / 2 }
        let covering = spans.filter { span in
            span.end - span.start >= shortestStall && skipped.contains { span.start <= $0 && $0 <= span.end }
        }
        return covering.map { $0.end - $0.start }.max()
    }
}
