import Foundation

/// One signpost of Tack's: when it was emitted, in trace nanoseconds, its name, its message's text,
/// whether it is an event or begins or ends an interval, and the identifier that pairs an interval's ends.
struct SignpostEvent: Hashable, Sendable {
    let time: Int64
    let name: String
    let message: String
    let kind: String
    let identifier: String
}

/// How many intervals of one name the app logged, and their lengths in trace nanoseconds: those whose
/// begin and end both appear. A length or total too large for Int64 is unknown, nil.
struct IntervalCost: Hashable, Sendable {
    var begun = 0
    var ended = 0
    var totalNanoseconds: Int64? = 0
    var longestNanoseconds: Int64? = 0
    /// A begin while one with its identifier was open, an end with none open, or a kind that is neither:
    /// which interval a signpost belongs to is unknown, so the name has no total or longest.
    var unpaired = false
}

/// The signposts of the Tack process under test, from an export of os-signpost.
struct TackSignposts: Sendable {
    /// The subsystem Tack's signposter logs under.
    static let subsystem = "com.hexul.tack"
    /// The intervals the app logs work under, whose costs the analysis reports.
    static let intervals = ["encode", "decode", "upload", "thumbnail", "label"]

    /// In export order, each logical signpost once.
    let events: [SignpostEvent]

    /// Reads the rows of `pid` in Tack's subsystem. The export holds every Points of Interest table, two
    /// of which hold the same signposts, so an exact repeat of (time, name, message) is one signpost.
    /// A row whose process or subsystem is missing could be Tack's: a missing value.
    static func read(_ data: Data, pid: Int32) throws(Limitation) -> TackSignposts {
        let table = "os-signpost"
        var events: [SignpostEvent] = []
        struct Key: Hashable {
            let time: Int64
            let name: String
            let message: String
        }
        var seen: Set<Key> = []
        let columns = ["time", "process", "event-type", "identifier", "name", "subsystem", "message"]
        try TraceExport(file: "signposts.xml", table: table, columns: columns).read(data) { row throws(Limitation) in
            guard let identity = row.value("process")?.nested("pid")?.text else {
                throw .missingValue(table: table, column: "process", row: row.number)
            }
            guard let rowPID = Int32(identity) else { throw .invalidValue(table: table, column: "process", row: row.number) }
            guard rowPID == pid else { return }
            guard try row.require("subsystem").content == subsystem else { return }
            let event = SignpostEvent(
                time: try row.integer("time"), name: try row.require("name").content,
                message: row.value("message")?.content ?? "", kind: try row.require("event-type").content,
                identifier: row.value("identifier")?.content ?? "")
            guard seen.insert(Key(time: event.time, name: event.name, message: event.message)).inserted else { return }
            events.append(event)
        }
        return TackSignposts(events: events)
    }

    /// The one signpost named `name`.
    func unique(_ name: String) throws(Limitation) -> SignpostEvent {
        let named = events.filter { $0.name == name }
        guard let first = named.first else { throw .missingSignpost(name: name) }
        guard named.count == 1 else { throw .ambiguousSignpost(name: name) }
        return first
    }

    /// The path's first and last presentation as Tack signposted them, in trace nanoseconds, strictly after
    /// the one `bench armed` and strictly in that order. The messages are presentation targets, not clock readings: these bound the
    /// path in the trace and prove nothing of clock alignment.
    func path() throws(Limitation) -> (start: Int64, end: Int64) {
        let start = try unique("path start")
        let end = try unique("path end")
        guard start.time < end.time else { throw .signpostOrder }
        if let armed = try? unique("bench armed"), armed.time >= start.time {
            throw .signpostOrder
        }
        return (start.time, end.time)
    }

    /// The one `bench armed` signpost's trace time minus the media time its message holds, mapped through
    /// `clock`: the check that a media time lands where the trace put it. A missing, repeated, unreadable
    /// or out-of-range anchor leaves alignment unverified.
    func armedResidual(_ clock: TraceClock) throws(Limitation) -> TraceTime {
        let named = events.filter { $0.name == "bench armed" }
        guard named.count == 1, let armed = named.first,
            let media = MediaSeconds(armed.message.trimmingCharacters(in: .whitespaces)), let mapped = clock.trace(media),
            let residual = mapped.distance(to: TraceTime(nanoseconds: armed.time)),
            let bound = residual.denominator.times(Int128(Self.armedResidualMaxNs)),
            residual.numerator >= 0, residual.numerator <= bound
        else { throw .clockAnchor }
        return residual
    }

    /// The most the armed signpost may trail the media time it carries: about 7 times the 1,417⅓ ns
    /// observed on one traced launch, inclusive.
    static let armedResidualMaxNs: Int64 = 10_000

    /// Each interval name's count and lengths.
    var costs: [String: IntervalCost] {
        var costs = Dictionary(uniqueKeysWithValues: Self.intervals.map { ($0, IntervalCost()) })
        var open: [String: Int64] = [:]
        for event in events where costs[event.name] != nil {
            let key = event.name + " " + event.identifier
            switch event.kind {
            case "Begin":
                costs[event.name]!.begun += 1
                if open[key] != nil {
                    costs[event.name]!.unpaired = true
                }
                open[key] = event.time
            case "End":
                guard let begun = open.removeValue(forKey: key) else {
                    costs[event.name]!.unpaired = true
                    continue
                }
                costs[event.name]!.ended += 1
                let (length, lengthOverflow) = event.time.subtractingReportingOverflow(begun)
                guard !lengthOverflow else {
                    costs[event.name]!.totalNanoseconds = nil
                    costs[event.name]!.longestNanoseconds = nil
                    continue
                }
                costs[event.name]!.totalNanoseconds = costs[event.name]!.totalNanoseconds.flatMap { total in
                    let (sum, overflow) = total.addingReportingOverflow(length)
                    return overflow ? nil : sum
                }
                costs[event.name]!.longestNanoseconds = costs[event.name]!.longestNanoseconds.map { max($0, length) }
            default:
                costs[event.name]!.unpaired = true
            }
        }
        for name in costs.keys where costs[name]!.unpaired {
            costs[name]!.totalNanoseconds = nil
            costs[name]!.longestNanoseconds = nil
        }
        return costs
    }
}
