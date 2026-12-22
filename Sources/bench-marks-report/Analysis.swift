import Foundation
import TackBench

/// A run's verdict as the runner's table gives it.
enum RunStatus: String, Sendable {
    /// Every gate holds on complete evidence.
    case pass = "PASS"
    /// Complete evidence proves a gate failed.
    case miss = "MISS"
    /// The evidence cannot settle the gate; proven failures stand beside it.
    case invalid = "INVALID"
    /// The analyzer could not read the evidence.
    case error = "ERROR"
}

/// What the runner writes into a run's context.json that the analysis reads: the rest it keeps.
struct RunContext: Decodable, Sendable {
    struct FootprintRead: Decodable, Sendable {
        /// footprint's exit status; nil when it never ran.
        let status: Int32?
    }

    struct Launch: Decodable, Sendable {
        /// When the runner dispatched the launch, as its events log the time, YYYY-MM-DDTHH:MM:SS.mmmZ in UTC;
        /// nil when it never did.
        let helperDispatchedUtc: String?
    }

    let run: String
    let workload: String
    /// `tack list` of the board with marks, absolute.
    let list: String
    let footprint: FootprintRead
    /// nil in a context that names no launch.
    let launch: Launch?
}

/// The bench log's clock reading at the decimals frames.json writes: wall-clock seconds since 1970 and the
/// media time read with it.
private struct LoggedWallClock: Decodable {
    struct Clock: Decodable {
        let wall: Decimal
        let media: Decimal
    }
    let clock: Clock
}

/// Run 1's tables in toc.xml by schema, each as the xpath an export's node names it by:
/// `//trace-toc[1]/run[R]/data[1]/table[K]`, R the run's place among the runs and K the table's among
/// the tables of the run's first data element. Nothing else the TOC holds is kept.
func tocSchemas(_ data: Data) throws(Limitation) -> [String: Set<String>] {
    final class Reader: NSObject, XMLParserDelegate {
        /// Elements open inside run 1, outermost first.
        var openInRunOne: [String]?
        var runs = 0
        var sawRunOne = false
        var dataElements = 0
        var tables = 0
        var schemas: [String: Set<String>] = [:]

        func parser(
            _ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if var open = openInRunOne {
                if open == ["data"], element == "table", dataElements == 1 {
                    tables += 1
                    if let schema = attributes["schema"] {
                        schemas[schema, default: []].insert("//trace-toc[1]/run[\(runs)]/data[1]/table[\(tables)]")
                    }
                } else if open.isEmpty, element == "data" {
                    dataElements += 1
                }
                open.append(element)
                openInRunOne = open
            } else if element == "run" {
                runs += 1
                if attributes["number"] == "1" {
                    openInRunOne = []
                    sawRunOne = true
                }
            }
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            guard var open = openInRunOne else { return }
            if open.isEmpty {
                openInRunOne = nil
            } else {
                open.removeLast()
                openInRunOne = open
            }
        }
    }
    let reader = Reader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    parser.delegate = reader
    guard parser.parse() else { throw .invalidXML(file: "toc.xml") }
    guard reader.sawRunOne else { throw .missingRun(file: "toc.xml") }
    return reader.schemas
}

/// The xpath of each node an export holds, in order; nil for a node that names none.
func exportNodePaths(_ data: Data) -> [String?]? {
    final class Reader: NSObject, XMLParserDelegate {
        var paths: [String?] = []

        func parser(
            _ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if element == "node" {
                paths.append(attributes["xpath"])
            }
        }
    }
    let reader = Reader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    parser.delegate = reader
    return parser.parse() ? reader.paths : nil
}

/// The four tables a run's analysis exports, by schema, with the file each goes to.
let exportedTables = [
    ("display-vsyncs-interval", "refresh.xml"), ("time-info", "time-info.xml"),
    ("activity-monitor-process-live", "footprint.xml"), ("os-signpost", "signposts.xml"),
]

/// One run's analysis: everything the run directory proves, the limits on it, and its status.
struct Analysis {
    /// The workloads and trials scripts/bench-marks schedules: a run named for any other was not one of its.
    static let scheduledWorkloads: Set = ["corner", "dense"]
    static let scheduledTrials: Set = ["1", "2", "3"]

    let runDirectory: String
    let pid: Int32
    let base: String
    let policy: RunPolicy
    var run: String?
    var app: AppEvidence?
    var motion: MotionEvidence?
    var peak: PeakEvidence?
    var signposts: TackSignposts?
    var reportLines: [String] = []
    var frameCosts: [String: JSONValue] = [:]
    /// In the order found: files and exports first, then the app's evidence, the clocks, the peak.
    var limitations: [Limitation] = []
    /// Where report.txt and the log disagree: after every limitation but the geometry's.
    var reportLimitations: [Limitation] = []
    /// The tiles and render scales window 1 drew while it was measured; nil when the log has none that holds.
    var tileGeometry: TileGeometry?
    /// Why the log's tile geometry does not hold: last, so a launch that failed otherwise keeps its cause.
    var geometryLimitations: [Limitation] = []
    /// The samples of the process footprint.xml holds, wherever the trace's clock places them; nil when it
    /// was not read.
    var samplesRead: Int?
    /// Nanoseconds on the wall clock, exact, from the runner's dispatch of the launch to window 1's first
    /// frame on screen with every panel and label drawn; nil without the dispatch time or such a frame.
    var coldOpen: TraceTime?

    var misses: [ThresholdMiss] {
        var misses = app?.misses ?? []
        if let lost = motion?.lost, lost > 0 {
            misses.append(ThresholdMiss(metric: "lost", observed: counted(lost, "refresh", "refreshes"), limit: "0 refreshes"))
        }
        if let miss = peak?.miss {
            misses.append(miss)
        }
        return misses
    }

    var allLimitations: [Limitation] {
        limitations + (app?.limitations ?? []) + (motion?.limitations ?? []) + (peak?.limitations ?? []) + reportLimitations
            + geometryLimitations
    }

    var status: RunStatus {
        let limitations = allLimitations
        if limitations.contains(where: \.isError) { return .error }
        if !limitations.isEmpty { return .invalid }
        return misses.isEmpty ? .pass : .miss
    }

    var cause: String? {
        allLimitations.first?.description ?? misses.first?.description
    }

    init(runDirectory: String, pid: Int32, base: String, policy: RunPolicy) {
        self.runDirectory = runDirectory
        self.pid = pid
        self.base = base
        self.policy = policy
        let context: RunContext? = read("context.json").flatMap { data in
            guard let context = try? JSONDecoder().decode(RunContext.self, from: data) else {
                limitations.append(.missingBenchEvidence(field: "context.json run, workload, list and footprint.status"))
                return nil
            }
            return context
        }
        run = context?.run
        // The runner names the folder after the run, WORKLOAD-BASE-POLICY-TRIAL, of a workload and trial its
        // schedule plays, and lists the fixture it played by absolute path: before.json for a control,
        // WORKLOAD-list.json for a board with marks.
        var listMatches = false
        if let context {
            let parts = context.run.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            if context.run != (runDirectory as NSString).lastPathComponent || parts.count != 4 || parts[0] != context.workload
                || !Self.scheduledWorkloads.contains(parts[0]) || parts[1] != base || parts[2] != policy.rawValue
                || !Self.scheduledTrials.contains(parts[3]) {
                limitations.append(.contextMismatch(field: "run", value: context.run))
            }
            let listName = policy == .control ? "before.json" : "\(context.workload)-list.json"
            listMatches = context.list.hasPrefix("/") && (context.list as NSString).lastPathComponent == listName
            if !listMatches {
                limitations.append(.contextMismatch(field: "list", value: context.list))
            }
        }
        var schemas: [String: Set<String>]?
        if let toc = read("toc.xml") {
            do {
                schemas = try tocSchemas(toc)
                for (table, _) in exportedTables where schemas?[table] == nil {
                    limitations.append(.missingTable(table: table))
                }
            } catch {
                limitations.append(error)
            }
        }
        let files = Dictionary(uniqueKeysWithValues: exportedTables.map { ($0.1, read($0.1)) })
        // Every node of an export must be one of run 1's tables of its schema; an export that does not
        // parse is the reader's to report.
        for (table, file) in exportedTables {
            guard let tables = schemas?[table], let data = files[file] ?? nil, let paths = exportNodePaths(data) else { continue }
            if paths.contains(where: { path in path.map { !tables.contains($0) } ?? true }) {
                limitations.append(.nodeOutsideRun(table: table, file: file))
            }
        }
        if let data = files["signposts.xml"] ?? nil {
            do {
                signposts = try TackSignposts.read(data, pid: pid)
                _ = try signposts?.path()
            } catch {
                limitations.append(error)
            }
        }
        var log: BenchLog?
        var times: LoggedMediaTimes?
        var wallClock: LoggedWallClock.Clock?
        if let data = read("frames.json") {
            log = try? JSONDecoder().decode(BenchLog.self, from: data)
            times = try? JSONDecoder().decode(LoggedMediaTimes.self, from: data)
            wallClock = try? JSONDecoder().decode(LoggedWallClock.self, from: data).clock
            if log == nil || times?.frames.count != log?.frames.count {
                limitations.append(.invalidBenchLog(file: "frames.json"))
                log = nil
            } else if let field = log.flatMap(BenchLogRange.firstOutOfRange) {
                // Nothing reads a log with a value out of range: its arithmetic could trap or mislead.
                limitations.append(.benchLogRange(field: field))
                log = nil
            }
            // A log with no path measured nothing, so no tiles of a measurement are asked of it.
            if let log, let path = log.path {
                switch TileGeometry.read(data, of: log, path: path) {
                case .success(let geometry): tileGeometry = geometry
                case .failure(let limitation): geometryLimitations.append(limitation)
                }
            }
        }
        var failed: String?
        if FileManager.default.fileExists(atPath: runDirectory + "/frames.json.failed") {
            failed = read("frames.json.failed").map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        if let log {
            let ink = context.flatMap { context in
                listMatches ? FileManager.default.contents(atPath: context.list).flatMap(FixtureInk.init) : nil
            }
            app = AppEvidence(log: log, base: base, policy: policy, failed: failed, ink: ink, workload: context?.workload ?? "unknown")
            frameCosts = Self.costs(of: log)
            if let times, let signposts, let timeInfo = files["time-info.xml"] ?? nil, let refresh = files["refresh.xml"] ?? nil {
                motion = MotionEvidence(timeInfo: timeInfo, signposts: signposts, refresh: refresh, log: log, times: times)
            }
            if let times, let wallClock, let dispatched = context?.launch?.helperDispatchedUtc.flatMap(Self.milliseconds) {
                coldOpen = Self.coldOpen(of: log, times: times, clock: wallClock, dispatchedMs: dispatched)
            }
        }
        var peak = PeakEvidence(
            output: read("footprint-peak.txt").map { String(decoding: $0, as: UTF8.self) }, status: context?.footprint.status,
            budget: (log?.budget?.total).map(Int64.init))
        if log != nil, peak.budgetBytes == nil {
            limitations.append(.missingBenchEvidence(field: "budget"))
        }
        if let live = files["footprint.xml"] ?? nil {
            do {
                let window = log.flatMap { log in times.flatMap { sampleWindow(of: log, times: $0) } }
                let samples = try footprintSamples(in: live, pid: pid)
                samplesRead = samples.count
                if let window {
                    peak.crossCheck(samples, window: window, pid: pid)
                    // A sample covers its start through its start plus its duration; together they must reach
                    // the window's end, or the run's last frames went unsampled.
                    let reach = (peak.samples ?? []).map { sample in
                        let end = sample.start.addingReportingOverflow(sample.duration)
                        return end.overflow ? Int64.max : end.partialValue
                    }.max()
                    if let reach, reach < window.upperBound {
                        peak.noteUnchecked(.samplesEndEarly(pid: pid, end: reach, through: window.upperBound))
                    }
                } else if motion?.clock != nil, motion?.armedResidual != nil {
                    // The clock is verified, so the launch and the frames, not the clock, leave no window.
                    peak.noteUnchecked(.sampleWindowUnplaced)
                }
            } catch {
                limitations.append(error)
            }
        }
        self.peak = peak
        if let report = read("report.txt") {
            let text = String(decoding: report, as: UTF8.self)
            let judged = ["marks", "recovery", "mark tail timeout", "late ", "VOID:", "INCOMPLETE:"]
            reportLines = text.split(separator: "\n").map(String.init).filter { line in judged.contains { line.hasPrefix($0) } }
            if let log {
                reportLimitations = ReportCheck.mismatches(report: text, log: log, failed: failed != nil)
            }
        }
    }

    /// The bytes of `name` in the run directory; nil, with the limitation noted, when they cannot be read.
    private mutating func read(_ name: String) -> Data? {
        guard let data = FileManager.default.contents(atPath: runDirectory + "/" + name) else {
            limitations.append(.cannotRead(file: name))
            return nil
        }
        return data
    }

    /// The trace nanoseconds Activity Monitor's samples are checked over: from the launch, when the app read
    /// its clocks, through the latest time window 1's frames name, a presentation target or the time one
    /// reached the screen, which ends its final hold and recovery; nil when the clocks cannot place it, or
    /// place the launch at or after that time, or no whole nanosecond lies between the two.
    private func sampleWindow(of log: BenchLog, times: LoggedMediaTimes) -> ClosedRange<Int64>? {
        let indices = log.frames.indices.filter { log.frames[$0].window == log.measuredWindow }
        let named = indices.flatMap { index in
            [times.frames[index].presentation] + [times.frames[index].presented].compactMap { $0 }.filter { $0 > 0 }
        }
        guard let clock = motion?.clock, motion?.armedResidual != nil,
            let launch = try? mapped(times.clock.media, clock), let traced = try? named.map({ try mapped($0, clock) }),
            let end = latest(traced), launch.compare(end) == -1, end.numerator >= 0
        else { return nil }
        // Whole nanoseconds from the first at or after the launch through the last at or before the end.
        let first = Int64(clamping: launch.numerator <= 0 ? 0 : (launch.numerator + launch.denominator - 1) / launch.denominator)
        let last = Int64(clamping: end.numerator / end.denominator)
        guard first <= last else { return nil }
        return first...last
    }

    /// Milliseconds since 1970 of `utc`, a time the runner's events log; nil for text in no such form.
    private static func milliseconds(_ utc: String) -> Int64? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: utc).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
    }

    /// Nanoseconds from `dispatchedMs`, milliseconds since 1970, to window 1's first frame on screen with
    /// every panel in view drawn from its image and every label drawn, as bench-report's cold open counts
    /// it, on the wall clock the log's `clock` reading places it at, exactly; nil when no frame was, or
    /// the arithmetic overflows.
    private static func coldOpen(
        of log: BenchLog, times: LoggedMediaTimes, clock: LoggedWallClock.Clock, dispatchedMs: Int64
    ) -> TraceTime? {
        let first = log.frames.indices.first { index in
            let frame = log.frames[index]
            return frame.window == log.measuredWindow && frame.placements > 0 && frame.visible == frame.placements
                && frame.complete && (times.frames[index].presented ?? 0) > 0
        }
        guard let first, let presented = times.frames[first].presented.flatMap(MediaSeconds.init),
            let wall = MediaSeconds(clock.wall), let media = MediaSeconds(clock.media)
        else { return nil }
        // (wall + presented − media) × 10⁹ − dispatched × 10⁶, over the finest of the three scales, each a
        // power of ten.
        let scale = max(wall.scale, presented.scale, media.scale)
        guard let w = wall.mantissa.times(scale / wall.scale), let p = presented.mantissa.times(scale / presented.scale),
            let m = media.mantissa.times(scale / media.scale), let seconds = w.plus(p)?.minus(m),
            let nanoseconds = seconds.times(1_000_000_000), let origin = Int128(dispatchedMs).times(1_000_000)?.times(scale),
            let numerator = nanoseconds.minus(origin)
        else { return nil }
        return TraceTime(numerator: numerator, denominator: scale)
    }

    /// The latest of `times`; nil when there are none or two cannot be compared exactly.
    private func latest(_ times: [TraceTime]) -> TraceTime? {
        var latest: TraceTime?
        for time in times {
            guard let current = latest else {
                latest = time
                continue
            }
            guard let order = current.compare(time) else { return nil }
            if order == -1 {
                latest = time
            }
        }
        return latest
    }

    /// What window 1's frames in the path cost, as readings beside the gate.
    private static func costs(of log: BenchLog) -> [String: JSONValue] {
        let frames = log.pathFrames
        let gpu = log.gpuMaximum()
        return [
            "frames": .int(frames.count),
            "encodeMaxSeconds": frames.map { $0.encodeEnd - $0.encodeStart }.max().map(JSONValue.double) ?? .null,
            "gpuMaxSeconds": gpu.time.map(JSONValue.double) ?? .null,
            "gpuNeverCompleted": .int(gpu.neverCompleted),
            "uploads": .int(frames.map(\.uploads).reduce(0, +)),
            "uploadBytes": .int(frames.map(\.uploadBytes).reduce(0, +)),
            "allocatedPeakBytes": frames.map(\.allocated).max().map(JSONValue.int) ?? .null,
            "allocatedAtPathStartBytes": log.allocatedAtPathStart.map(JSONValue.int) ?? .null,
        ]
    }

    /// The one JSON object the analyzer prints.
    var json: JSONValue {
        func optional<T>(_ value: T?, _ wrap: (T) -> JSONValue) -> JSONValue { value.map(wrap) ?? .null }
        let app = self.app
        let refresh = motion?.refresh
        let gaps = refresh?.gaps.sorted() ?? []
        let costs = signposts?.costs ?? [:]
        let path = try? signposts?.path()
        return .object([
            "run": optional(run, JSONValue.string),
            "pid": .int(Int(pid)),
            "base": .string(base),
            "policy": .string(policy.rawValue),
            "status": .string(status.rawValue),
            "cause": optional(cause, JSONValue.string),
            "limitations": .array(allLimitations.map { .string($0.description) }),
            "unavailable": .array([
                .string("mark rebuild duration: the app logs no signpost for it"),
                .string("mark upload counts: the bench log counts the uploads of every texture together"),
            ] + costs.keys.sorted().filter { costs[$0]!.unpaired }.map { name in
                .string("\(name) costs: a signpost end, begin or kind that pairs with no one interval")
            }),
            "misses": .array(misses.map { .string($0.description) }),
            "provenMisses": .array((app?.provenMisses ?? []).map(JSONValue.string)),
            "late": optional(app?.late, JSONValue.int),
            "lost": optional(motion?.lost, JSONValue.int),
            "holes": optional(app?.holes, JSONValue.int),
            "peakBytes": optional(peak?.peakBytes, { .int(Int($0)) }),
            "budgetBytes": optional(peak?.budgetBytes, { .int(Int($0)) }),
            "worstRecoveryMs": optional(app?.worstRecoveryMicroseconds, { .double(Double($0) / 1000) }),
            "coarseUsed": optional(app?.coarseUsed, JSONValue.int),
            "observedMaxBytes": optional(peak?.observedMaxBytes, { .int(Int($0)) }),
            "sampleCount": optional(peak?.samples?.count, JSONValue.int),
            "samplesRead": optional(samplesRead, JSONValue.int),
            "sampleGaps": optional(peak?.gaps) { gaps in
                .array(gaps.map { gap in
                    .object(["startNs": .int(Int(gap.start)), "endNs": .int(Int(gap.end)), "durationNs": .int(Int(gap.end - gap.start))])
                })
            },
            "coldOpenNs": optional(coldOpen) { .string($0.description) },
            "samples": .array((peak?.samples ?? []).map { sample in
                .object(["startNs": .int(Int(sample.start)), "durationNs": .int(Int(sample.duration)), "bytes": .int(Int(sample.bytes))])
            }),
            "alignment": .object([
                "verified": .bool(motion?.armedResidual != nil),
                "epochTicks": optional(motion?.clock, { .string("\($0.epoch)") }),
                "timebase": optional(motion?.clock, { .string("\($0.numer)/\($0.denom)") }),
                "armedResidualNs": optional(motion?.armedResidual, { .string($0.description) }),
                "armedResidualMaxNs": .int(Int(TackSignposts.armedResidualMaxNs)),
            ]),
            "refresh": .object([
                "spans": .array((refresh?.spans ?? []).map { span in
                    .object([
                        "startNs": .string(span.start.description), "endNs": .string(span.end.description),
                        "includesEnd": .bool(span.throughPathEnd),
                    ])
                }),
                "eligible": optional(refresh?.eligible.count, JSONValue.int),
                "hit": optional(refresh?.hit.count, JSONValue.int),
                "lostRequestsNs": .array((refresh?.lost ?? []).map { .int(Int($0)) }),
                "duplicates": optional(refresh?.duplicates, JSONValue.int),
                "unmatched": optional(refresh?.unmatched, JSONValue.int),
                "gaps": optional(refresh?.gaps.count, JSONValue.int),
                "gapMinNs": optional(gaps.first, { .int(Int($0)) }),
                "gapMedianNs": gaps.isEmpty ? .null : .int(Int(gaps[gaps.count / 2])),
                "gapMaxNs": optional(gaps.last, { .int(Int($0)) }),
                "matchWindowNs": .int(Int(RefreshReading.matchWindowNs)),
                "cadenceToleranceNs": .int(Int(RefreshReading.cadenceToleranceNs)),
            ]),
            "signposts": .object([
                "pathStartNs": optional(path?.start, { .int(Int($0)) }),
                "pathEndNs": optional(path?.end, { .int(Int($0)) }),
                "costs": .object(costs.mapValues { cost in
                    .object([
                        "begun": .int(cost.begun), "ended": .int(cost.ended),
                        "totalNs": optional(cost.totalNanoseconds, { .int(Int($0)) }),
                        "longestNs": optional(cost.longestNanoseconds, { .int(Int($0)) }),
                    ])
                }),
            ]),
            "offendingUpdates": .object([
                "late": .array((app?.lateUpdates ?? []).map(JSONValue.int)),
                "holes": .array((app?.holeUpdates ?? []).map(JSONValue.int)),
            ]),
            "stops": .array((app?.holds ?? []).map { hold in
                .object([
                    "update": .int(hold.update), "startMediaSeconds": .double(hold.start),
                    "outcome": .string(AppEvidence.describe(hold.outcome)),
                ])
            }),
            "updatesInMotion": optional(app?.updatesInMotion, JSONValue.int),
            "updatesOverFixtureInk": optional(app?.inkUpdates, JSONValue.int),
            "frameCosts": .object(frameCosts),
            "tileGeometry": optional(tileGeometry) { geometry in
                .object([
                    "source": .string("frames.json tileGeometry"), "window": .int(1), "tileWidth": .int(geometry.tileWidth),
                    "tileHeight": .int(geometry.tileHeight), "renderScales": .array(geometry.renderScales.map(JSONValue.double)),
                ])
            },
            "report": .array(reportLines.map(JSONValue.string)),
        ])
    }
}

/// A JSON value whose nulls are written, unlike an optional a Codable type leaves out.
indirect enum JSONValue: Encodable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    func encode(to encoder: any Encoder) throws {
        switch self {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .int(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .double(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .string(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .array(let values):
            var container = encoder.unkeyedContainer()
            for value in values {
                try container.encode(value)
            }
        case .object(let fields):
            var container = encoder.container(keyedBy: Key.self)
            for (key, value) in fields {
                try container.encode(value, forKey: Key(stringValue: key))
            }
        }
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
