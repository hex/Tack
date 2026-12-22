import Foundation
import TackBench

/// A stretch of window 1's motion on the trace's clock: from the presentation target of an update in
/// motion to that of the first update after it at rest, which it excludes, or through the path's last
/// target, which it includes.
struct MotionSpan: Hashable, Sendable {
    let start: TraceTime
    let end: TraceTime
    let throughPathEnd: Bool

    /// Whether `time` falls in it; nil when the arithmetic overflows.
    func contains(_ time: TraceTime) -> Bool? {
        guard let fromStart = start.compare(time), let toEnd = time.compare(end) else { return nil }
        return fromStart <= 0 && (toEnd < 0 || (throughPathEnd && toEnd == 0))
    }
}

/// The trace time of a media time frames.json wrote.
func mapped(_ seconds: Decimal, _ clock: TraceClock) throws(Limitation) -> TraceTime {
    guard let media = MediaSeconds(seconds), let time = clock.trace(media) else { throw .clockAnchor }
    return time
}

/// The places in `log.frames` of the measured window's frames whose presentation target lies in the path,
/// both ends included, compared at the decimals frames.json writes, in log order.
func pathFrameIndices(_ log: BenchLog, times: LoggedMediaTimes) throws(Limitation) -> [Int] {
    precondition(times.frames.count == log.frames.count, "times.frames must follow log.frames one for one")
    guard let path = times.path, log.path != nil else { throw .missingBenchEvidence(field: "path") }
    guard let start = MediaSeconds(path.start), let end = MediaSeconds(path.end) else { throw .benchLogRange(field: "path") }
    var indices: [Int] = []
    for index in log.frames.indices where log.frames[index].window == log.measuredWindow {
        guard let target = MediaSeconds(times.frames[index].presentation), let fromStart = start.compare(target),
            let toEnd = target.compare(end)
        else { throw .benchLogRange(field: "presentation of update \(log.frames[index].update)") }
        if fromStart <= 0, toEnd <= 0 {
            indices.append(index)
        }
    }
    return indices
}

/// Window 1's motion in the path, in update order, mapped onto the trace through `clock` at the decimals
/// frames.json writes.
func motionSpans(_ log: BenchLog, times: LoggedMediaTimes, clock: TraceClock) throws(Limitation) -> [MotionSpan] {
    guard let path = times.path, log.path != nil else { throw .missingBenchEvidence(field: "path") }
    var spans: [MotionSpan] = []
    var start: TraceTime?
    for index in try pathFrameIndices(log, times: times).sorted(by: { log.frames[$0].update < log.frames[$1].update }) {
        let frame = log.frames[index]
        guard let moving = frame.moving else { throw .missingBenchEvidence(field: "moving of update \(frame.update)") }
        if moving, start == nil {
            start = try mapped(times.frames[index].presentation, clock)
        } else if !moving, let begun = start {
            spans.append(MotionSpan(start: begun, end: try mapped(times.frames[index].presentation, clock), throughPathEnd: false))
            start = nil
        }
    }
    if let start {
        spans.append(MotionSpan(start: start, end: try mapped(path.end, clock), throughPathEnd: true))
    }
    return spans
}

/// The built-in display's VSync Request instants in an export of display-vsyncs-interval, sorted and
/// each once. Another display's rows are left out; a second built-in display, or a built-in row whose
/// label or event is not the request the probe saw, leaves the cadence unverified.
func builtInRequests(in data: Data) throws(Limitation) -> [Int64] {
    let table = "display-vsyncs-interval"
    var requests: Set<Int64> = []
    var cadenceUnreadable = false
    let columns = ["timestamp", "display-name", "event-label", "event"]
    try TraceExport(file: "refresh.xml", table: table, columns: columns).read(data) { row throws(Limitation) in
        let display = try row.require("display-name").content
        guard display == RefreshReading.builtInDisplay else {
            if display.hasPrefix("Built-In") {
                cadenceUnreadable = true
            }
            return
        }
        guard row.value("event-label")?.nested.first?.text == "VSync Request ", row.value("event")?.text == "VSYNC" else {
            cadenceUnreadable = true
            return
        }
        requests.insert(try row.integer("timestamp"))
    }
    guard !cadenceUnreadable else { throw .cadence }
    return requests.sorted()
}

/// What the built-in display's refreshes show of window 1's motion: the requests in motion that a
/// frame reached the screen at, and those it did not. Each distinct positive presentation goes to the
/// request nearest it on the display's whole timeline, the earlier on a tie, and counts only when that
/// request falls in motion and lies within `matchWindowNs`; a request two presentations reach counts once.
struct RefreshReading: Hashable, Sendable {
    static let builtInDisplay = "Built-In Display 1"
    /// One microsecond: over three times the largest offset seen on one traced launch, 292.37 ns, and far
    /// below half a refresh.
    static let matchWindowNs: Int64 = 1000
    /// How far a gap between requests in motion may stray from 1/120 s: six times the largest deviation
    /// seen on one traced launch.
    static let cadenceToleranceNs: Int64 = 1000

    let spans: [MotionSpan]
    /// The requests in motion.
    let eligible: [Int64]
    let hit: [Int64]
    let lost: [Int64]
    /// Presentations whose request another presentation already reached.
    let duplicates: Int
    /// Presentations with no request in motion within the match window.
    let unmatched: Int
    /// The gaps between consecutive requests that overlap motion, in order.
    let gaps: [Int64]
    /// Why the cadence or the matching cannot be trusted; nil when they can.
    let limitation: Limitation?

    /// The refreshes motion lost; nil when the cadence is not verified.
    var lostCount: Int? {
        limitation == nil ? lost.count : nil
    }

    init(requests: [Int64], spans: [MotionSpan], presented: [TraceTime]) {
        self.spans = spans
        var limitation: Limitation?
        var gaps: [Int64] = []
        for (earlier, later) in zip(requests, requests.dropFirst()) {
            let overlaps = spans.contains { span in
                TraceTime(nanoseconds: earlier).compare(span.end) == -1 && TraceTime(nanoseconds: later).compare(span.start) == 1
            }
            guard overlaps else { continue }
            // Wide enough that no gap between two Int64 times, nor 120 of it, overflows.
            let gap = Int128(later) - Int128(earlier)
            guard let narrow = Int64(exactly: gap), (120 * gap - 1_000_000_000).magnitude <= 120 * UInt128(Self.cadenceToleranceNs) else {
                limitation = .cadence
                continue
            }
            gaps.append(narrow)
        }
        // Every span needs a request at or before its start and one at or after its end.
        let bracketed = spans.allSatisfy { span in
            requests.contains { TraceTime(nanoseconds: $0).compare(span.start).map { $0 <= 0 } ?? false }
                && requests.contains { TraceTime(nanoseconds: $0).compare(span.end).map { $0 >= 0 } ?? false }
        }
        if spans.isEmpty || !bracketed {
            limitation = .cadence
        }
        let eligible = requests.filter { request in spans.contains { $0.contains(TraceTime(nanoseconds: request)) == true } }
        var hit: Set<Int64> = []
        var duplicates = 0
        var unmatched = 0
        for time in Set(presented) {
            // The first request at or after the presentation, and the one before it: the nearest is one of them.
            let after = requests.firstIndex { TraceTime(nanoseconds: $0).compare(time).map { $0 >= 0 } ?? false }
            let candidates = [after.map { $0 - 1 } ?? requests.count - 1, after].compactMap { $0 }.filter { requests.indices.contains($0) }
            // Distances to the candidates, exact; an overflow leaves the clocks unverified.
            let distances = candidates.map { time.distance(to: TraceTime(nanoseconds: requests[$0])) }
            guard distances.allSatisfy({ $0 != nil }) else {
                limitation = .clockAnchor
                continue
            }
            let measured = zip(candidates, distances.compactMap { $0 })
            let nearest = measured.min { left, right in
                // Full-width products, so the comparison is exact whatever the magnitudes.
                let a = left.1.numerator.magnitude.multipliedFullWidth(by: right.1.denominator.magnitude)
                let b = right.1.numerator.magnitude.multipliedFullWidth(by: left.1.denominator.magnitude)
                return (a.high, a.low) < (b.high, b.low) || ((a.high, a.low) == (b.high, b.low) && left.0 < right.0)
            }?.0
            guard let nearest, case let request = requests[nearest], eligible.contains(request),
                TraceTime(nanoseconds: request).isWithin(Self.matchWindowNs, of: time) == true
            else {
                unmatched += 1
                continue
            }
            if !hit.insert(request).inserted {
                duplicates += 1
            }
        }
        self.eligible = eligible
        self.hit = eligible.filter(hit.contains)
        self.lost = eligible.filter { !hit.contains($0) }
        self.duplicates = duplicates
        self.unmatched = unmatched
        self.gaps = gaps
        self.limitation = limitation
    }
}

/// What the trace shows of window 1's motion on the built-in display: whether the bench log's media
/// times land on the trace's clock, and the refreshes motion lost. The clock, the motion and the
/// display's requests are each read on their own, so every one that falls short is a limitation, and
/// with any of them the lost count is unknown.
struct MotionEvidence: Sendable {
    var clock: TraceClock?
    var armedResidual: TraceTime?
    var refresh: RefreshReading?
    var limitations: [Limitation] = []

    var lost: Int? {
        limitations.isEmpty ? refresh?.lostCount : nil
    }

    init(timeInfo: Data, signposts: TackSignposts, refresh: Data, log: BenchLog, times: LoggedMediaTimes) {
        let clock = evidence { () throws(Limitation) in try TraceClock.read(timeInfo) }
        self.clock = clock
        var motion: (spans: [MotionSpan], presented: [TraceTime])?
        if let clock {
            armedResidual = evidence { () throws(Limitation) in try signposts.armedResidual(clock) }
            // Motion lands on the trace only through a verified clock.
            if armedResidual != nil {
                motion = evidence { () throws(Limitation) in try Self.motion(log, times: times, clock: clock) }
            }
        }
        let requests = evidence { () throws(Limitation) in try builtInRequests(in: refresh) }
        if let motion, let requests {
            let reading = RefreshReading(requests: requests, spans: motion.spans, presented: motion.presented)
            self.refresh = reading
            if let limitation = reading.limitation {
                limitations.append(limitation)
            }
        }
    }

    /// `read`'s value; nil, with its limitation noted, when it throws.
    private mutating func evidence<Value>(_ read: () throws(Limitation) -> Value) -> Value? {
        do {
            return try read()
        } catch {
            limitations.append(error)
            return nil
        }
    }

    /// Window 1's motion in the path on the trace's clock, and the times its moving frames reached the screen.
    private static func motion(
        _ log: BenchLog, times: LoggedMediaTimes, clock: TraceClock
    ) throws(Limitation) -> (spans: [MotionSpan], presented: [TraceTime]) {
        let spans = try motionSpans(log, times: times, clock: clock)
        var presented: [TraceTime] = []
        for index in try pathFrameIndices(log, times: times) where log.frames[index].moving == true {
            guard let shown = times.frames[index].presented else {
                throw .missingBenchEvidence(field: "presentedTime of update \(log.frames[index].update)")
            }
            // 0: the frame never reached the screen, and earns no refresh.
            guard shown > 0 else { continue }
            presented.append(try mapped(shown, clock))
        }
        return (spans, presented)
    }
}
