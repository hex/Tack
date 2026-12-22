import Synchronization

/// What the presented and completed handlers of a bench session's frames bring, from the threads they
/// run on until the main thread joins it to the frames logged. A handler has arrived once it is in
/// the inbox: the inbox reads the media clock for it while it takes it, and a drain reads the clock
/// while it empties the inbox, so a drain holds every handler that arrived by the time it read.
public final class HandlerInbox: Sendable {
    private enum Brought {
        case presented(Double)
        case completed(start: Double, end: Double, succeeded: Bool)
    }

    private struct Arrival {
        var window: Int
        var update: Int
        /// When the handler arrived, on the media clock.
        var time: Double
        var brought: Brought
    }

    private let clock: @Sendable () -> Double
    private let arrivals = Mutex<[Arrival]>([])

    /// `clock` reads the media clock.
    public init(clock: @escaping @Sendable () -> Double) {
        self.clock = clock
    }

    /// Takes when `update` of `window` reached the screen; 0 when it never did.
    public func presented(window: Int, update: Int, at time: Double) {
        take(window: window, update: update, .presented(time))
    }

    /// Takes the GPU's times on `update` of `window` and whether it finished the frame: `succeeded`.
    public func completed(window: Int, update: Int, start: Double, end: Double, succeeded: Bool) {
        take(window: window, update: update, .completed(start: start, end: end, succeeded: succeeded))
    }

    private func take(window: Int, update: Int, _ brought: Brought) {
        arrivals.withLock { $0.append(Arrival(window: window, update: update, time: clock(), brought: brought)) }
    }

    /// Joins what handlers brought since the last drain to `log`'s frames, in the order they arrived,
    /// and notes for `tail`, when there is one, when each handler of the measured window arrived.
    /// Returns how many handlers it joined, and the media clock as it emptied the inbox.
    @discardableResult
    public func drain(into log: inout BenchLog, join: inout FrameJoin, tail: inout MarkTail?) -> (joined: Int, time: Double) {
        let (taken, time) = arrivals.withLock { arrivals in
            defer { arrivals = [] }
            return (arrivals, clock())
        }
        for arrival in taken {
            let measured = arrival.window == log.measuredWindow
            switch arrival.brought {
            case .presented(let presented):
                join.presented(window: arrival.window, update: arrival.update, at: presented, in: &log.frames)
                if measured {
                    tail?.presented(update: arrival.update, at: arrival.time)
                }
            case .completed(let start, let end, let succeeded):
                join.completed(
                    window: arrival.window, update: arrival.update, start: start, end: end, succeeded: succeeded, in: &log.frames)
                if measured {
                    tail?.completed(update: arrival.update, at: arrival.time)
                }
            }
        }
        return (taken.count, time)
    }

    /// Drains, then polls `tail` at the time the drain read, so on every handler that arrived by then.
    /// Returns how the tail ended at the one poll that ends it, with `log` then the run as it stood at
    /// the tail's deadline, naming that end, and nil at every other.
    public func poll(_ log: inout BenchLog, join: inout FrameJoin, tail: inout MarkTail?) -> MarkRecovery? {
        let now = drain(into: &log, join: &join, tail: &tail).time
        guard let recovery = tail?.poll(log, at: now) else { return nil }
        if let tail {
            log = tail.asOfDeadline(log)
        }
        log.markRecovery = recovery
        return recovery
    }
}
