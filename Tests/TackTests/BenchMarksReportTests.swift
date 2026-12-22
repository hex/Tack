import Foundation
import Testing
import TackBench
import TackViewer
@testable import bench_marks_report

/// An export as `xctrace export --xpath` writes one: a node whose schema names `columns`, then `rows`.
private func export(_ table: String, _ columns: [String], _ rows: [String]) -> Data {
    let cols = columns.map { "<col><mnemonic>\($0)</mnemonic><name>\($0)</name><engineering-type>t</engineering-type></col>" }
    return Data((#"<?xml version="1.0"?>"# + "\n<trace-query-result>\n<node xpath='//trace-toc[1]/run[1]/data[1]/table[1]'>"
        + #"<schema name="\#(table)">"# + cols.joined() + "</schema>"
        + rows.map { "<row>\($0)</row>\n" }.joined() + "</node></trace-query-result>\n").utf8)
}

private let liveColumns = ["start", "process", "duration", "pid", "memory-physical-footprint"]
private let signpostColumns = ["time", "process", "event-type", "identifier", "name", "subsystem", "message"]

@Test func referencesAndSentinel() throws {
    let live = export("activity-monitor-process-live", liveColumns, [
        #"<start-time id="10">0</start-time><process id="1" fmt="Tack (42)"><pid id="2" fmt="42">42</pid></process>"#
            + #"<duration id="11">5</duration><pid ref="2"/><size-in-bytes id="3" fmt="1 KB">1024</size-in-bytes>"#,
        #"<start-time id="12">5</start-time><process ref="1"/><duration ref="11"/><pid ref="2"/><sentinel/>"#,
    ])
    var read: [(process: String?, pid: String?, bytes: String?)] = []
    try TraceExport(file: "footprint.xml", table: "activity-monitor-process-live", columns: liveColumns).read(live) { row in
        read.append((row.value("process")?.nested("pid")?.text, row.value("pid")?.text, row.value("memory-physical-footprint")?.text))
    }
    #expect(read.map(\.process) == ["42", "42"])
    #expect(read.map(\.pid) == ["42", "42"])
    #expect(read.map(\.bytes) == ["1024", nil])
    #expect(throws: Limitation.missingValue(table: "activity-monitor-process-live", column: "memory-physical-footprint", row: 2)) {
        try footprintSamples(in: live, pid: 42)
    }
    #expect(Limitation.missingValue(table: "activity-monitor-process-live", column: "memory-physical-footprint", row: 2)
        .description == "missing value activity-monitor-process-live.memory-physical-footprint row 2")

    // Ids belong to one file: a reference in the next export to an id of this one resolves to nothing.
    let signposts = export("os-signpost", signpostColumns, [
        #"<event-time id="1">100</event-time><process ref="2"/><event-type id="3">Event</event-type>"#
            + #"<os-signpost-identifier id="4">1</os-signpost-identifier><signpost-name id="5">path start</signpost-name>"#
            + #"<subsystem id="6">com.hexul.tack</subsystem><os-log-metadata id="7"><fixed-decimal id="8">1.0</fixed-decimal></os-log-metadata>"#
    ])
    #expect(throws: Limitation.unresolvedRef(id: "2", file: "signposts.xml")) {
        try TraceExport(file: "signposts.xml", table: "os-signpost", columns: signpostColumns).read(signposts) { _ in }
    }
    #expect(Limitation.unresolvedRef(id: "2", file: "signposts.xml").description == "unresolved ref 2 in signposts.xml")
}

/// An export of display-vsyncs-interval: each (time, display) a VSync Request instant.
private func vsyncs(_ instants: [(Int64, String)]) -> Data {
    export("display-vsyncs-interval", ["timestamp", "display-name", "event-label", "event"], vsyncRows(instants))
}

/// Rows of display-vsyncs-interval: each (time, display) a VSync Request instant.
private func vsyncRows(_ instants: [(Int64, String)]) -> [String] {
    var next = 100
    var displays: [String: Int] = [:]
    let rows = instants.map { time, display in
        next += 3
        let name: String
        if let id = displays[display] {
            name = #"<display-name ref="\#(id)"/>"#
        } else {
            displays[display] = next + 1
            name = #"<display-name id="\#(next + 1)">\#(display)</display-name>"#
        }
        let label = next == 103 ? #"<narrative-text id="1">VSync Request </narrative-text>"# : #"<narrative-text ref="1"/>"#
        let event = next == 103 ? #"<vsync-event id="2">VSYNC</vsync-event>"# : #"<vsync-event ref="2"/>"#
        return #"<start-time id="\#(next)">\#(time)</start-time>"# + name
            + #"<narrative id="\#(next + 2)">\#(label)<start-time ref="\#(next)"/></narrative>"# + event
    }
    return rows
}

/// time-info with one row per epoch, each at timebase 125/3.
private func timeInfo(_ epochs: [Int64]) -> Data {
    export("time-info", ["mabs-epoch", "timebase-info"], epochs.enumerated().map { index, epoch in
        let id = index * 10
        return #"<mach-absolute-time id="\#(id + 1)">\#(epoch)</mach-absolute-time>"#
            + #"<mach-timebase-info id="\#(id + 2)"><mach-timebase-info-field id="\#(id + 3)">125</mach-timebase-info-field>"#
            + #"<mach-timebase-info-field id="\#(id + 4)">3</mach-timebase-info-field></mach-timebase-info>"#
    })
}

/// os-signpost rows: (time, pid, subsystem, name, message), each an Event.
private func signposts(_ events: [(Int64, Int32, String, String, String)]) -> Data {
    export("os-signpost", signpostColumns, events.enumerated().map { index, event in
        let id = index * 10
        return #"<event-time id="\#(id + 1)">\#(event.0)</event-time>"#
            + #"<process id="\#(id + 2)"><pid id="\#(id + 3)">\#(event.1)</pid></process>"#
            + #"<event-type id="\#(id + 4)">Event</event-type><os-signpost-identifier id="\#(id + 5)">7</os-signpost-identifier>"#
            + #"<signpost-name id="\#(id + 6)">\#(event.3)</signpost-name><subsystem id="\#(id + 7)">\#(event.2)</subsystem>"#
            + #"<os-log-metadata id="\#(id + 8)"><fixed-decimal id="\#(id + 9)">\#(event.4)</fixed-decimal></os-log-metadata>"#
    })
}

/// A frame of window 1 drawn for the display link's `presentation`, shown at `presented`.
private func frame(_ update: Int, _ presentation: Double, moving: Bool, presented: Double?) -> FrameRecord {
    FrameRecord(
        window: 1, update: update, target: presentation - 0.004, presentation: presentation, callback: presentation - 0.008,
        encodeStart: presentation - 0.007, encodeEnd: presentation - 0.006, presentReturned: presentation - 0.005,
        presented: presented, gpuStart: presentation - 0.006, gpuEnd: presentation - 0.005, resumed: update == 1, scale: 1,
        offsetX: 0, offsetY: 0, placements: 1, visible: 1, drawn: 1, sharp: 1, labelsVisible: 0, labelsDrawn: 0, uploads: 0,
        uploadBytes: 0, allocated: 0, moving: moving)
}

/// Window 1 moves from media time 1 s, trace time 0 under the clock below, until 1.025 s: three frames
/// on screen, one never shown and one at rest.
private let motionLog = BenchLog(
    scenario: "c", clock: ClockReading(wall: 0, media: 0), measuredWindow: 1, path: PathSpan(start: 1.0, end: 1.025),
    allocatedAtPathStart: nil, skipped: [],
    frames: [
        frame(1, 1.0, moving: true, presented: 1.000000001), frame(2, 1.008333333, moving: true, presented: 1.000000001),
        frame(3, 1.016666667, moving: true, presented: 1.016666667), frame(4, 1.02, moving: true, presented: 0),
        frame(5, 1.025, moving: false, presented: 1.025),
    ])
private let builtIn = [Int64(0), 8_333_333, 16_666_667, 25_000_000]

/// `log`'s media times at the decimals JSONEncoder writes for it.
private func loggedTimes(_ log: BenchLog) throws -> LoggedMediaTimes {
    try JSONDecoder().decode(LoggedMediaTimes.self, from: JSONEncoder().encode(log))
}

@Test func motionIntervals() throws {
    // Epoch 24,000,000 ticks at 125/3 ns a tick: media time 1 s is trace time 0.
    let clock = timeInfo([24_000_000])
    let log = motionLog
    let display = vsyncs(builtIn.map { ($0, "Built-In Display 1") } + [(12_000_000, "Display 1")])
    func armed(at time: Int64, _ message: String = "1.000000100") throws -> TackSignposts {
        try TackSignposts.read(signposts([(time, 42, "com.hexul.tack", "bench armed", message)]), pid: 42)
    }

    let evidence = MotionEvidence(timeInfo: clock, signposts: try armed(at: 100), refresh: display, log: log, times: try loggedTimes(log))
    #expect(evidence.limitations == [])
    #expect(evidence.armedResidual == TraceTime(nanoseconds: 0))
    let reading = try #require(evidence.refresh)
    #expect(reading.spans == [MotionSpan(start: TraceTime(nanoseconds: 0), end: TraceTime(nanoseconds: 25_000_000), throughPathEnd: false)])
    #expect(reading.eligible == [0, 8_333_333, 16_666_667])
    #expect(reading.hit == [0, 16_666_667])
    #expect(reading.lost == [8_333_333])
    #expect(reading.duplicates == 0)
    #expect(evidence.lost == 1)
    #expect(reading.gaps == [8_333_333, 8_333_334, 8_333_333])

    // Two distinct mapped presentations, exact, from three positive presentedTimes and a zero.
    let mapped = try #require(evidence.clock)
    #expect(mapped.trace(try #require(MediaSeconds("1.000000001"))) == TraceTime(nanoseconds: 1))
    #expect(mapped.trace(try #require(MediaSeconds("1.016666667"))) == TraceTime(nanoseconds: 16_666_667))

    // Matching, by the request each presentation is nearest to.
    let spans = reading.spans
    func lost(_ presented: [Int64], requests: [Int64] = builtIn) -> (lost: [Int64], duplicates: Int, cadence: Limitation?) {
        let reading = RefreshReading(requests: requests, spans: spans, presented: presented.map(TraceTime.init(nanoseconds:)))
        return (reading.lost, reading.duplicates, reading.limitation)
    }
    #expect(lost([1, 8_333_332, 16_666_667]).lost == [], "1 ns before the interior request reaches it")
    #expect(lost([0, 8_332_333, 16_666_667]).lost == [])
    #expect(lost([0, 8_334_333, 16_666_667]).lost == [])
    #expect(lost([0, 8_332_332, 16_666_667]).lost == [8_333_333])
    #expect(lost([0, 8_334_334, 16_666_667]).lost == [8_333_333])
    let twice = lost([0, 8_333_000, 8_333_600, 16_666_667])
    #expect(twice.lost == [] && twice.duplicates == 1)
    #expect(lost([0, 16_666_667], requests: [0, 8_334_333, 16_666_667, 25_000_000]).cadence == nil)
    #expect(lost([0, 16_666_667], requests: [0, 8_334_334, 16_666_667, 25_000_000]).cadence == .cadence)

    // The armed signpost may trail its mapped message by 0 to 10,000 ns.
    #expect(MotionEvidence(timeInfo: clock, signposts: try armed(at: 10_100), refresh: display, log: log, times: try loggedTimes(log)).lost == 1)
    for unaligned in [try armed(at: 10_101), try armed(at: 99), try TackSignposts.read(signposts([]), pid: 42)] {
        let evidence = MotionEvidence(timeInfo: clock, signposts: unaligned, refresh: display, log: log, times: try loggedTimes(log))
        #expect(evidence.lost == nil)
        #expect(evidence.limitations.map(\.description) == [
            "clock alignment unverified: absolute presentations cannot be placed on trace-relative refreshes",
        ])
    }
    for rows in [[Int64](), [24_000_000, 24_000_000]] {
        let evidence = MotionEvidence(timeInfo: timeInfo(rows), signposts: try armed(at: 100), refresh: display, log: log, times: try loggedTimes(log))
        #expect(evidence.lost == nil)
        #expect(evidence.limitations.map(\.description) == ["clock alignment unverified: time-info has \(rows.count) rows"])
    }
}

@Test func sampledBudget() throws {
    let live = export("activity-monitor-process-live", liveColumns, [
        #"<start-time id="1">0</start-time><process id="2"><pid id="3">42</pid></process><duration id="4">2750000000</duration>"#
            + #"<pid ref="3"/><size-in-bytes id="5">900</size-in-bytes>"#,
        #"<start-time ref="1"/><process id="6"><pid id="7">7</pid></process><duration ref="4"/><pid ref="7"/><size-in-bytes id="8">9000</size-in-bytes>"#,
        #"<start-time id="9">2750000000</start-time><process ref="2"/><duration ref="4"/><pid ref="3"/><size-in-bytes id="10">1100</size-in-bytes>"#,
    ])
    let samples = try footprintSamples(in: live, pid: 42)
    #expect(samples == [
        FootprintSample(start: 0, duration: 2_750_000_000, bytes: 900),
        FootprintSample(start: 2_750_000_000, duration: 2_750_000_000, bytes: 1100),
    ])
    let window: ClosedRange<Int64> = 0...6_000_000_000
    func peak(_ output: String, status: Int32 = 0, samples: [FootprintSample] = samples, budget: Int64 = 1000) -> PeakEvidence {
        var evidence = PeakEvidence(output: output, status: status, budget: budget)
        evidence.crossCheck(samples, window: window, pid: 42)
        return evidence
    }
    let over = peak("Auxiliary data:\n    phys_footprint: 1100 B\n    phys_footprint_peak: 1200 B\n")
    #expect(over.samples?.count == 2)
    #expect(over.observedMaxBytes == 1100)
    #expect(over.peakBytes == 1200)
    #expect(over.limitations == [])
    #expect(over.miss?.description == "peakBytes observed 1200 B limit 1000 B")

    let equal = samples.map { FootprintSample(start: $0.start, duration: $0.duration, bytes: 1000) }
    let atBudget = peak("    phys_footprint_peak: 1000 B\n", samples: equal)
    #expect(atBudget.limitations == [] && atBudget.miss == nil && atBudget.peakBytes == 1000)

    let sampledOver = [equal[0], FootprintSample(start: equal[1].start, duration: equal[1].duration, bytes: 1001)]
    let inconsistent = peak("    phys_footprint_peak: 1000 B\n", samples: sampledOver)
    #expect(inconsistent.limitations.map(\.description) == [
        "process peak inconsistent: sampled maximum 1001 B exceeds phys_footprint_peak 1000 B",
    ])
    #expect(inconsistent.miss == nil)

    for unread in [peak("    phys_footprint: 1000 B\n", samples: equal), peak("    phys_footprint_peak: 1000 B\n", status: 1, samples: equal)] {
        #expect(unread.peakBytes == nil)
        #expect(unread.limitations.map(\.description) == ["process peak unverified: footprint printed no phys_footprint_peak"])
    }
}

@Test func signpostScope() throws {
    let tack = "com.hexul.tack"
    var events: [(Int64, Int32, String, String, String)] = [
        (90, 42, tack, "bench armed", "1.000000090"),
        (100, 42, tack, "path start", "1.1"),
        (200, 7, tack, "path end", "1.2"),
        (300, 42, "com.example.other", "path end", "1.3"),
    ]
    #expect(throws: Limitation.missingSignpost(name: "path end")) {
        try TackSignposts.read(signposts(events), pid: 42).path()
    }
    #expect(Limitation.missingSignpost(name: "path end").description == "missing signpost path end")
    events.append((400, 42, tack, "path end", "1.4"))
    let scoped = try TackSignposts.read(signposts(events), pid: 42)
    let path = try scoped.path()
    #expect(path.start == 100 && path.end == 400 && path.end - path.start == 300)

    // Every Points of Interest signpost appears in two tables of the export: an exact repeat is one.
    let doubled = try TackSignposts.read(signposts(events + events.filter { $0.1 == 42 && $0.2 == tack }), pid: 42)
    #expect(doubled.events == scoped.events)
    let doubledPath = try doubled.path()
    #expect(doubledPath.start == 100 && doubledPath.end == 400)
    let display = vsyncs(builtIn.map { ($0, "Built-In Display 1") })
    let aligned = MotionEvidence(timeInfo: timeInfo([24_000_000]), signposts: doubled, refresh: display, log: motionLog, times: try loggedTimes(motionLog))
    #expect(aligned.limitations == [] && aligned.lost == 1 && aligned.armedResidual == TraceTime(nanoseconds: 0))

    // Two armed signposts that differ in their message: which one anchors the clocks is unknown.
    let twoArmed = try TackSignposts.read(signposts(events + [(90, 42, tack, "bench armed", "1.000000091")]), pid: 42)
    let ambiguous = MotionEvidence(timeInfo: timeInfo([24_000_000]), signposts: twoArmed, refresh: display, log: motionLog, times: try loggedTimes(motionLog))
    #expect(ambiguous.lost == nil)
    #expect(ambiguous.limitations == [.clockAnchor])
}


// MARK: - Run directories

/// The Tack process the run directories below trace.
private let tackPID: Int32 = 4242

/// Epoch 2,400,000 ticks at 125/3 ns a tick: media time 0.1 s is trace time 0.
private let epochTicks: Int64 = 2_400_000

/// Trace nanoseconds of media time `seconds`, whole.
private func traceNs(_ seconds: Double) -> Int64 {
    Int64((seconds * 1e9).rounded()) - 100_000_000
}

/// The media time of the built-in display's refresh `k` after the 10 s mark, whole nanoseconds 1/120 s apart,
/// read from its decimal so that the log writes that decimal.
private func refreshTime(_ k: Int) -> Double {
    let ns = 10_000_000_000 + Int64((Double(k) * 1e9 / 120).rounded())
    return Double("\(ns / 1_000_000_000).\(String(format: "%09lld", ns % 1_000_000_000))")!
}

/// os-signpost rows of every kind: (time, pid, subsystem, name, message, event type, identifier), ids from
/// `idBase`; a nil message or identifier is a sentinel.
private func signpostRows(
    _ events: [(Int64, Int32, String, String, String?, String, String?)], idBase: Int = 0
) -> [String] {
    events.enumerated().map { index, event in
        let id = idBase + index * 10
        let message = event.4.map { #"<os-log-metadata id="\#(id + 8)"><fixed-decimal id="\#(id + 9)">\#($0)</fixed-decimal></os-log-metadata>"# }
            ?? "<sentinel/>"
        let identifier = event.6.map { #"<os-signpost-identifier id="\#(id + 5)">\#($0)</os-signpost-identifier>"# } ?? "<sentinel/>"
        return #"<event-time id="\#(id + 1)">\#(event.0)</event-time>"#
            + #"<process id="\#(id + 2)"><pid id="\#(id + 3)">\#(event.1)</pid></process>"#
            + #"<event-type id="\#(id + 4)">\#(event.5)</event-type>"# + identifier
            + #"<signpost-name id="\#(id + 6)">\#(event.3)</signpost-name><subsystem id="\#(id + 7)">\#(event.2)</subsystem>"#
            + message
    }
}

/// An export of `table` as xctrace writes one for the tables at `positions` of run 1 in the TOC: a node
/// for each, the first led by the schema, each with its rows.
private func export(_ table: String, _ columns: [String], positions: [Int], rows: [[String]]) -> Data {
    let cols = columns.map { "<col><mnemonic>\($0)</mnemonic><name>\($0)</name><engineering-type>t</engineering-type></col>" }
    var xml = #"<?xml version="1.0"?>"# + "\n<trace-query-result>\n"
    for (index, position) in positions.enumerated() {
        xml += "<node xpath='//trace-toc[1]/run[1]/data[1]/table[\(position)]'>"
        if index == 0 {
            xml += #"<schema name="\#(table)">"# + cols.joined() + "</schema>"
        }
        xml += rows[index].map { "<row>\($0)</row>\n" }.joined() + "</node>"
    }
    return Data((xml + "</trace-query-result>\n").utf8)
}

/// activity-monitor-process-live rows: (start, pid, duration, bytes), ids from `idBase`.
private func liveRows(_ samples: [(Int64, Int32, Int64, Int64)], idBase: Int = 0) -> [String] {
    samples.enumerated().map { index, sample in
        let id = idBase + index * 10
        return #"<start-time id="\#(id + 1)">\#(sample.0)</start-time><process id="\#(id + 2)"><pid id="\#(id + 3)">\#(sample.1)</pid></process>"#
            + #"<duration id="\#(id + 4)">\#(sample.2)</duration><pid ref="\#(id + 3)"/><size-in-bytes id="\#(id + 5)">\#(sample.3)</size-in-bytes>"#
    }
}

/// Window 1's update `update` of a b run, drawn for refresh `k` and shown at it, its camera at 2.01x with
/// the whole [0, 240) board in a 484 x 484 view.
private func benchFrame(_ update: Int, at k: Int, moving: Bool, overlay: OverlayFrame?) -> FrameRecord {
    let time = refreshTime(k)
    return FrameRecord(
        window: 1, update: update, target: time - 0.004, presentation: time, callback: time - 0.012,
        encodeStart: time - 0.012, encodeEnd: time - 0.011, presentReturned: time - 0.011, presented: time,
        gpuStart: time - 0.010, gpuEnd: time - 0.009, resumed: update == 0, scale: 2.01, offsetX: 0, offsetY: 0,
        placements: 1, visible: 1, drawn: 1, sharp: 1, labelsVisible: 1, labelsDrawn: 1, uploads: 1, uploadBytes: 4096,
        allocated: 1_000_000, moving: moving, overlay: overlay)
}

/// A launch of b as scripts/bench-marks archives it, every gate held: window 1 moves for refreshes 0 to 11,
/// on screen at each, and rests from refresh 12, the path ending at refresh 24 and the log at refresh 48.
/// With marks, its moving frames draw 4x tiles (full) or one 2x tile (coarse) over the board, and every frame
/// at rest full marks. The trace's clock, refreshes, signposts and samples agree with the log.
private struct RunDirectory {
    let policy: RunPolicy
    var log: BenchLog
    var context: [String: Any]
    var listing: [String: Any]
    var toc = #"<?xml version="1.0"?><trace-toc><run number="1"><info/><data>"#
        + #"<table schema="display-vsyncs-interval"/><table schema="time-info"/>"#
        + #"<table schema="activity-monitor-process-live"/><table schema="os-signpost"/><table schema="os-signpost"/>"#
        + "</data></run></trace-toc>\n"
    var refresh: Data
    var timeInfo: Data
    /// footprint.xml; nil leaves it out.
    var live: Data?
    var signposts: Data
    var peak = "Tack [4242]: 64-bit\n    phys_footprint: 400000000 B\n    phys_footprint_peak: 410000000 B\n"
    /// report.txt; nil writes what bench-report prints for the log.
    var report: String?
    /// The run directory's own name; nil names it after its context's run, as the runner does.
    var folder: String?
    /// frames.json's tileGeometry, each field's JSON text; "window" and "path" left out take the log's
    /// measured window and path. nil writes no tileGeometry.
    var tileGeometry: [String: String]? = ["tileWidth": "256", "tileHeight": "256", "renderScales": "[1,0.5]"]
    /// Rewrites frames.json's text as JSONEncoder wrote it, before the file is written.
    var logText: (String) -> String = { $0 }

    static let tack = "com.hexul.tack"
    /// The signposts of the launch: bench armed 1,000 ns after the media time it carries, the path's ends,
    /// two encode intervals, and another process's signpost.
    static let signpostEvents: [(Int64, Int32, String, String, String?, String, String?)] = [
        (traceNs(9.9) + 1000, tackPID, tack, "bench armed", "9.9", "Event", "1"),
        (traceNs(10) - 12_000_000, tackPID, tack, "encode", nil, "Begin", "11"),
        (traceNs(10) - 11_000_000, tackPID, tack, "encode", nil, "End", "11"),
        (traceNs(10), tackPID, tack, "path start", "10", "Event", "1"),
        (traceNs(10.1) - 12_000_000, tackPID, tack, "encode", nil, "Begin", "12"),
        (traceNs(10.1) - 10_000_000, tackPID, tack, "encode", nil, "End", "12"),
        (traceNs(10.2), tackPID, tack, "path end", "10.2", "Event", "1"),
        (traceNs(10.2), 7, tack, "path end", "10.2", "Event", "1"),
    ]

    init(_ policy: RunPolicy) {
        self.policy = policy
        let whole = MarkRegion(rect: SceneBox(minX: 0, minY: 0, maxX: 240, maxY: 240), sourceScale: 2)
        let quarters = [(0.0, 0.0), (120, 0), (0, 120), (120, 120)].map { x, y in
            MarkRegion(rect: SceneBox(minX: x, minY: y, maxX: x + 120, maxY: y + 120), sourceScale: 4)
        }
        let frames = (0...48).map { k in
            let moving = k < 12
            let overlay = policy == .control
                ? nil
                : OverlayFrame(
                    displayedRevision: .revision(2), completion: .succeeded,
                    regions: moving && policy == .coarse ? [whole] : quarters)
            return benchFrame(k, at: k, moving: moving, overlay: overlay)
        }
        log = BenchLog(
            scenario: "b", clock: ClockReading(wall: 1_000_000, media: 9.5), measuredWindow: 1,
            path: PathSpan(start: refreshTime(0), end: refreshTime(24)), allocatedAtPathStart: 1_000_000, skipped: [], frames: frames)
        log.windowsAtPathStart = [1]
        log.budget = MemoryBudget(
            windows: [MemoryBudget.Window(width: 484, height: 484, drawable: 1_000_000)], panels: 1, levelTexture: 1_000_000,
            levelStaging: 1_000_000, thumbnail: 100_000, decodeThreads: 2)
        log.markPolicy = policy.logged
        if policy == .control {
            log.markRecovery = .unmarked
        } else {
            log.markedBoard = MarkedBoard(
                revision: 2, bounds: SceneBox(minX: 0, minY: 0, maxX: 240, maxY: 240), deviceWidth: 484, deviceHeight: 484)
            log.markRecovery = .complete(lastUpdate: 48)
        }
        let selector = policy == .coarse ? "b+coarse" : "b"
        context = [
            "run": "corner-b-\(policy.rawValue)-1", "workload": "corner", "scenario": selector,
            "fixture": ["board": "/fixtures/corner.tack", "boardSha256": String(repeating: "0", count: 64)],
            "footprint": ["status": 0, "startUtc": "1970-01-12T13:46:41.000Z", "endUtc": "1970-01-12T13:46:41.100Z"],
            "launch": [
                "helperDispatchedUtc": "1970-01-12T13:46:39.400Z", "markersUtc": "1970-01-12T13:46:39.800Z",
                "usr1Utc": "1970-01-12T13:46:39.900Z",
            ],
            "publicationUtc": "1970-01-12T13:46:40.900Z",
        ]
        let panels: [[String: Any]] = [["id": "p1", "imageFrame": ["x": 0, "y": 0, "width": 240, "height": 240]]]
        listing = [
            "revision": policy == .control ? 1 : 2, "rounds": [["id": "r1", "columns": 1, "panels": panels]],
            "marks": policy == .control ? [] : [["id": "m1", "at": [10, 10]]],
        ]
        refresh = export(
            "display-vsyncs-interval", ["timestamp", "display-name", "event-label", "event"], positions: [1],
            rows: [vsyncRows((-6...54).map { (traceNs(refreshTime($0)), "Built-In Display 1") })])
        timeInfo = export("time-info", ["mabs-epoch", "timebase-info"], positions: [2], rows: [[
            #"<mach-absolute-time id="1">\#(epochTicks)</mach-absolute-time>"#
                + #"<mach-timebase-info id="2"><mach-timebase-info-field id="3">125</mach-timebase-info-field>"#
                + #"<mach-timebase-info-field id="4">3</mach-timebase-info-field></mach-timebase-info>"#,
        ]])
        live = export("activity-monitor-process-live", liveColumns, positions: [3], rows: [liveRows([
            (traceNs(9.6), tackPID, 300_000_000, 390_000_000), (traceNs(9.6), 7, 300_000_000, 9_000_000_000),
            (traceNs(9.9), tackPID, 300_000_000, 400_000_000), (traceNs(10.2), tackPID, 300_000_000, 405_000_000),
        ])])
        signposts = export("os-signpost", signpostColumns, positions: [4, 5], rows: [
            signpostRows(Self.signpostEvents), signpostRows(Self.signpostEvents, idBase: 1000),
        ])
    }

    /// Writes the directory in `name` in `folder`, named `self.folder` or by its context's run as the runner
    /// names it, the fixture's list beside it, and runs bench-marks-report on it.
    func analyze(in folder: TemporaryFolder, name: String = "run") throws -> Analyzed {
        let run = try self.folder ?? #require(context["run"] as? String)
        let directory = folder.url.appending(path: name).appending(path: run)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let listPath = folder.path(policy == .control ? "before.json" : "corner-list.json")
        try JSONSerialization.data(withJSONObject: listing).write(to: URL(filePath: listPath))
        var context = self.context
        if context["list"] == nil {
            context["list"] = listPath
        }
        let files: [String: Data] = [
            "context.json": try JSONSerialization.data(withJSONObject: context), "toc.xml": Data(toc.utf8),
            "refresh.xml": refresh, "time-info.xml": timeInfo, "signposts.xml": signposts,
            "frames.json": Data(logText(try loggedText()).utf8),
            "footprint-peak.txt": Data(peak.utf8),
        ].merging(live.map { ["footprint.xml": $0] } ?? [:]) { first, _ in first }
        for (file, data) in files {
            try data.write(to: directory.appending(path: file))
        }
        let report = try self.report ?? runProduct("bench-report", ["\(name)/\(run)/frames.json"], in: folder).stdout
        try Data(report.utf8).write(to: directory.appending(path: "report.txt"))
        let result = try runProduct(
            "bench-marks-report", [directory.path(percentEncoded: false), "\(tackPID)", "b", policy.rawValue], in: folder)
        let json = try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any]
        return Analyzed(status: result.status, json: try #require(json), stderr: result.stderr.split(separator: "\n").map(String.init))
    }
}

extension RunDirectory {
    /// The log as JSONEncoder writes it, with tileGeometry first when there is one.
    func loggedText() throws -> String {
        let text = String(decoding: try JSONEncoder().encode(log), as: UTF8.self)
        guard var fields = tileGeometry else { return text }
        if fields["window"] == nil {
            fields["window"] = "\(log.measuredWindow)"
        }
        if fields["path"] == nil, let path = log.path {
            fields["path"] = String(decoding: try JSONEncoder().encode(path), as: UTF8.self)
        }
        let geometry = fields.keys.sorted().map { "\"\($0)\":\(fields[$0]!)" }.joined(separator: ",")
        return "{\"tileGeometry\":{\(geometry)}," + text.dropFirst()
    }
}

/// What bench-marks-report did with a run directory: its exit status, the object it printed and its stderr lines.
private struct Analyzed {
    let status: Int32
    let json: [String: Any]
    let stderr: [String]

    var verdict: String? { json["status"] as? String }
    var cause: String? { json["cause"] as? String }
    var limitations: [String] { json["limitations"] as? [String] ?? [] }
    var misses: [String] { json["misses"] as? [String] ?? [] }
}

@Test func aRunThatHoldsEveryGatePasses() throws {
    let folder = try TemporaryFolder()
    for policy in RunPolicy.allCases {
        let run = try RunDirectory(policy).analyze(in: folder, name: policy.rawValue)
        #expect(run.status == 0, "\(policy)")
        #expect(run.verdict == "PASS", "\(policy)")
        #expect(run.json["cause"] is NSNull, "\(policy)")
        #expect(run.limitations == [], "\(policy)")
        #expect(run.stderr == [], "\(policy)")
        #expect(run.json["late"] as? Int == 0 && run.json["lost"] as? Int == 0, "\(policy)")
        #expect(run.json["peakBytes"] as? Int == 410_000_000 && run.json["sampleCount"] as? Int == 3, "\(policy)")
        #expect(run.json["holes"] as? Int == (policy == .control ? nil : 0), "\(policy)")
        #expect(run.json["coarseUsed"] as? Int == (policy == .coarse ? 12 : nil), "\(policy)")
        #expect(run.json["worstRecoveryMs"] as? Double == (policy == .control ? nil : 0), "\(policy)")
    }
}


@Test func theReportMustShowTheLogsVerdicts() throws {
    let folder = try TemporaryFolder()
    let printed = try RunDirectory(.coarse).analyze(in: folder, name: "printed")
    #expect(printed.verdict == "PASS")
    let lines = try String(contentsOfFile: folder.path("printed/corner-b-coarse-1/report.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
    let timing = "late 0 of 25 updates, against the app's own deadlines: frame timing passes"
    let recovery = try #require(lines.firstIndex(of: "recovery pass"))
    #expect(lines.contains(timing))
    func analyzed(_ policy: RunPolicy, report: String, _ name: String) throws -> Analyzed {
        var run = RunDirectory(policy)
        run.report = report
        return try run.analyze(in: folder, name: name)
    }
    let lacks = { (line: String) in "report.txt lacks \"\(line)\"" }

    let empty = try analyzed(.coarse, report: "", "empty")
    #expect(empty.status == 1 && empty.verdict == "INVALID")
    #expect(empty.limitations == [
        lacks("marks: scenario b, policy coarse"), lacks("marks pass"), lacks("recovery pass"), lacks(timing),
    ])
    #expect(empty.misses == [])
    let cut = try analyzed(.coarse, report: lines[..<recovery].joined(separator: "\n") + "\n", "cut")
    #expect(cut.limitations == [lacks("recovery pass"), lacks(timing)])
    let void = "VOID: window 1 windowCovered +0.100 s from path start"
    let substituted = try analyzed(.coarse, report: void + "\n", "void")
    #expect(substituted.limitations == [
        lacks("marks: scenario b, policy coarse"), lacks("marks pass"), lacks("recovery pass"), lacks(timing),
        "report.txt has \"\(void)\", which the log does not give",
    ])
    let control = try analyzed(.control, report: "", "control")
    #expect(control.verdict == "INVALID")
    #expect(control.limitations == [lacks("marks: scenario b, policy controlFull"), lacks("marks: unmarked control"), lacks(timing)])
}

/// The run's Activity Monitor samples as RunDirectory traces them: Tack at 9.6, 9.9 and 10.2 s and another
/// process at 9.6 s, then `extra` rows, each (start, pid, duration, bytes).
private func liveExport(_ extra: [(Int64, Int32, Int64, Int64)] = [], only: [(Int64, Int32, Int64, Int64)]? = nil) -> Data {
    let samples = only ?? [
        (traceNs(9.6), tackPID, 300_000_000, 390_000_000), (traceNs(9.6), 7, 300_000_000, 9_000_000_000),
        (traceNs(9.9), tackPID, 300_000_000, 400_000_000), (traceNs(10.2), tackPID, 300_000_000, 405_000_000),
    ] + extra
    return export("activity-monitor-process-live", liveColumns, positions: [3], rows: [liveRows(samples)])
}

@Test func theMemoryCrossCheckSpansTheLaunchThroughRecovery() throws {
    let folder = try TemporaryFolder()
    // The last frame reaches the screen 50 ms after its target, at 10.45 s: the run lasts until then.
    var late = RunDirectory(.full)
    late.log.frames[48].presented = 10.45
    late.live = liveExport([(traceNs(10.43), tackPID, 300_000_000, 420_000_000)])
    let afterTarget = try late.analyze(in: folder, name: "late")
    #expect(afterTarget.verdict == "INVALID")
    #expect(afterTarget.limitations == ["process peak inconsistent: sampled maximum 420000000 B exceeds phys_footprint_peak 410000000 B"])
    #expect(afterTarget.json["sampleCount"] as? Int == 4)
    // Tack launched at 9.5 s: a sample of its PID before then is another process's.
    var early = RunDirectory(.full)
    early.live = liveExport([(traceNs(9.45), tackPID, 300_000_000, 420_000_000)])
    let beforeLaunch = try early.analyze(in: folder, name: "early")
    #expect(beforeLaunch.verdict == "PASS")
    #expect(beforeLaunch.limitations == [])
    #expect(beforeLaunch.json["sampleCount"] as? Int == 3)
}

@Test func aFootprintRowNamesOneProcess() throws {
    let folder = try TemporaryFolder()
    let columns = liveColumns + ["pid"]
    var twice = RunDirectory(.full)
    twice.live = export("activity-monitor-process-live", columns, positions: [3], rows: [[
        #"<start-time id="1">\#(traceNs(10))</start-time><process id="2"><pid id="3">\#(tackPID)</pid></process>"#
            + #"<duration id="4">300000000</duration><pid ref="3"/><size-in-bytes id="5">420000000</size-in-bytes><pid id="6">7</pid>"#,
    ]])
    let duplicated = try twice.analyze(in: folder, name: "twice")
    #expect(duplicated.status == 1 && duplicated.verdict == "ERROR")
    #expect(duplicated.limitations == ["duplicate column activity-monitor-process-live.pid"])
    var conflicting = RunDirectory(.full)
    conflicting.live = export("activity-monitor-process-live", liveColumns, positions: [3], rows: [liveRows([
        (traceNs(9.6), tackPID, 300_000_000, 390_000_000), (traceNs(9.9), tackPID, 300_000_000, 400_000_000),
    ]) + [
        #"<start-time id="901">\#(traceNs(10))</start-time><process id="902"><pid id="903">\#(tackPID)</pid></process>"#
            + #"<duration id="904">300000000</duration><pid id="905">7</pid><size-in-bytes id="906">420000000</size-in-bytes>"#,
    ]])
    let conflict = try conflicting.analyze(in: folder, name: "conflict")
    #expect(conflict.status == 1 && conflict.verdict == "ERROR")
    #expect(conflict.limitations == ["invalid value activity-monitor-process-live.pid row 3"])
}

@Test func thePeakIsOneReadingOfWholeBytes() throws {
    let folder = try TemporaryFolder()
    var twoPeaks = RunDirectory(.full)
    twoPeaks.peak += "    phys_footprint_peak: 420000000 B\n"
    let ambiguous = try twoPeaks.analyze(in: folder, name: "two")
    #expect(ambiguous.status == 1 && ambiguous.verdict == "INVALID")
    #expect(ambiguous.limitations == ["process peak ambiguous: footprint printed 2 phys_footprint_peak lines"])
    #expect(ambiguous.json["peakBytes"] is NSNull)
    var negative = RunDirectory(.full)
    negative.live = liveExport([(traceNs(10), tackPID, 300_000_000, -1)])
    let impossible = try negative.analyze(in: folder, name: "negative")
    #expect(impossible.status == 1 && impossible.verdict == "ERROR")
    #expect(impossible.limitations == ["invalid value activity-monitor-process-live.memory-physical-footprint row 5"])
    var backwards = RunDirectory(.full)
    backwards.live = liveExport([(traceNs(10), tackPID, -1, 400_000_000)])
    let reversed = try backwards.analyze(in: folder, name: "backwards")
    #expect(reversed.limitations == ["invalid value activity-monitor-process-live.duration row 5"])
}

@Test func aProvenPeakOverrunStandsWithoutTheCrossCheck() throws {
    let folder = try TemporaryFolder()
    let budget = try #require(RunDirectory(.full).log.budget).total
    let overrun = "peakBytes observed 9000000000 B limit \(budget) B"
    var unsampled = RunDirectory(.full)
    unsampled.peak = "Tack [4242]: 64-bit\n    phys_footprint: 400000000 B\n    phys_footprint_peak: 9000000000 B\n"
    unsampled.live = liveExport(only: [(traceNs(9.9), 7, 300_000_000, 400_000_000)])
    let noRows = try unsampled.analyze(in: folder, name: "unsampled")
    #expect(noRows.verdict == "INVALID")
    #expect(noRows.limitations == ["no Tack rows activity-monitor-process-live pid 4242"])
    #expect(noRows.misses == [overrun])
    #expect(noRows.json["peakBytes"] as? Int == 9_000_000_000)
    var unexported = unsampled
    unexported.live = nil
    let noExport = try unexported.analyze(in: folder, name: "unexported")
    #expect(noExport.verdict == "ERROR")
    #expect(noExport.limitations == ["cannot read footprint.xml"])
    #expect(noExport.misses == [overrun])
    #expect(noExport.json["peakBytes"] as? Int == 9_000_000_000)
    #expect(noExport.json["sampleCount"] is NSNull)
}

/// An os-signpost export of `events` as RunDirectory writes its signposts: in two tables, each holding them all.
private func signpostExport(_ events: [(Int64, Int32, String, String, String?, String, String?)]) -> Data {
    export("os-signpost", signpostColumns, positions: [4, 5], rows: [signpostRows(events), signpostRows(events, idBase: 1000)])
}

@Test func anArmedTimeWithAHugeExponentLeavesTheClockUnverified() throws {
    let folder = try TemporaryFolder()
    var run = RunDirectory(.full)
    var events = RunDirectory.signpostEvents
    events[0].4 = "1e-9223372036854775808"
    run.signposts = signpostExport(events)
    let result = try run.analyze(in: folder)
    #expect(result.status == 1 && result.verdict == "INVALID")
    #expect(result.limitations == ["clock alignment unverified: absolute presentations cannot be placed on trace-relative refreshes"])
    #expect(result.json["lost"] is NSNull)
}

@Test func refreshesTooFarApartLeaveTheCadenceUnverified() throws {
    let folder = try TemporaryFolder()
    var run = RunDirectory(.full)
    run.refresh = export(
        "display-vsyncs-interval", ["timestamp", "display-name", "event-label", "event"], positions: [1],
        rows: [vsyncRows([(0, "Built-In Display 1"), (100_000_000_000_000_000, "Built-In Display 1")])])
    let result = try run.analyze(in: folder)
    #expect(result.status == 1 && result.verdict == "INVALID")
    #expect(result.limitations == ["display cadence unverified: built-in 120 Hz motion intervals unavailable"])
    #expect(result.json["lost"] is NSNull)
}

@Test func intervalsTooLongToAddUpHaveNoTotal() throws {
    let folder = try TemporaryFolder()
    var run = RunDirectory(.full)
    let tack = RunDirectory.tack
    run.signposts = signpostExport(RunDirectory.signpostEvents + [
        (0, tackPID, tack, "decode", nil, "Begin", "21"), (1, tackPID, tack, "decode", nil, "Begin", "22"),
        (5_000_000_000_000_000_000, tackPID, tack, "decode", nil, "End", "21"),
        (5_000_000_000_000_000_001, tackPID, tack, "decode", nil, "End", "22"),
    ])
    let result = try run.analyze(in: folder)
    #expect(result.status == 0 && result.verdict == "PASS")
    let costs = try #require((result.json["signposts"] as? [String: Any])?["costs"] as? [String: Any])
    let decode = try #require(costs["decode"] as? [String: Any])
    #expect(decode["begun"] as? Int == 2 && decode["ended"] as? Int == 2)
    #expect(decode["totalNs"] is NSNull)
    #expect(decode["longestNs"] as? Int == 5_000_000_000_000_000_000)
}

@Test func benchLogCountsAndSizesOutOfRangeAreRejected() throws {
    let folder = try TemporaryFolder()
    var uploads = RunDirectory(.full)
    uploads.log.frames[3].uploads = Int.max
    uploads.log.frames[4].uploads = 1
    let summed = try uploads.analyze(in: folder, name: "uploads")
    #expect(summed.status == 1 && summed.verdict == "INVALID")
    #expect(summed.limitations == ["bench log value out of range: frames[3].uploads"])
    var panels = RunDirectory(.full)
    panels.log.budget?.panels = Int.max
    let budgeted = try panels.analyze(in: folder, name: "panels")
    #expect(budgeted.status == 1 && budgeted.verdict == "INVALID")
    #expect(budgeted.limitations == ["bench log value out of range: budget.panels"])
    #expect(budgeted.json["budgetBytes"] is NSNull)
}

@Test func anUpdateNumberOutOfRangeIsRejectedWhateverThePolicy() throws {
    let folder = try TemporaryFolder()
    var accepted = RunDirectory(.control)
    accepted.log.frames[0].update = Int.min
    accepted.report = ""
    var mismatched = accepted
    mismatched.log.markPolicy = .full
    for (name, run) in [("accepted", accepted), ("mismatched", mismatched)] {
        let result = try run.analyze(in: folder, name: name)
        #expect(result.status == 1 && result.verdict == "INVALID")
        #expect(result.limitations == ["bench log value out of range: frames[0].update"])
        #expect(result.json["late"] is NSNull)
    }
}

@Test func benchLogTimesOutOfRangeAreRejected() throws {
    let folder = try TemporaryFolder()
    var run = RunDirectory(.full)
    run.log.frames[0].encodeStart = -1e308
    run.log.frames[0].encodeEnd = 1e308
    let result = try run.analyze(in: folder)
    #expect(result.status == 1 && result.verdict == "INVALID")
    #expect(result.limitations == ["bench log value out of range: frames[0].encodeStart"])
    #expect((result.json["frameCosts"] as? [String: Any])?.isEmpty == true)
}

@Test func pathSignpostsFollowTheArmedOneStrictly() throws {
    let folder = try TemporaryFolder()
    var collapsedPath = RunDirectory.signpostEvents
    collapsedPath[6].0 = collapsedPath[3].0
    var armedAtStart = RunDirectory.signpostEvents
    armedAtStart[3].0 = armedAtStart[0].0
    for (name, events) in [("collapsed", collapsedPath), ("armed", armedAtStart)] {
        var run = RunDirectory(.full)
        run.signposts = signpostExport(events)
        let result = try run.analyze(in: folder, name: name)
        #expect(result.status == 1 && result.verdict == "INVALID")
        #expect(result.limitations == ["signposts out of order: bench armed, path start, path end"])
    }
}

@Test func everyExportedNodeIsOneOfRunOnesTablesOfItsSchema() throws {
    let folder = try TemporaryFolder()
    var otherTable = RunDirectory(.full)
    otherTable.signposts = export("os-signpost", signpostColumns, positions: [4, 3], rows: [
        signpostRows(RunDirectory.signpostEvents), signpostRows(RunDirectory.signpostEvents, idBase: 1000),
    ])
    let table = try otherTable.analyze(in: folder, name: "table")
    #expect(table.status == 1 && table.verdict == "ERROR")
    #expect(table.limitations == ["signposts.xml holds a node outside run 1's os-signpost tables"])
    var otherRun = RunDirectory(.full)
    let live = String(decoding: try #require(otherRun.live), as: UTF8.self)
    otherRun.live = Data(live.replacingOccurrences(of: "/run[1]/", with: "/run[2]/").utf8)
    let run = try otherRun.analyze(in: folder, name: "run")
    #expect(run.status == 1 && run.verdict == "ERROR")
    #expect(run.limitations == ["footprint.xml holds a node outside run 1's activity-monitor-process-live tables"])
}

@Test func presentationsAreMatchedAtTheDecimalsTheLogWrites() throws {
    let folder = try TemporaryFolder()
    // Update 5 moves and reaches the screen at 10.041666667 s, on its refresh. Written 1000.00000001 ns later, the
    // decimal misses the 1000 ns window, though the nearest Double to it is exactly 1000 ns later.
    var run = RunDirectory(.full)
    let shown = #""presented":10.041666667"#
    run.logText = { text in
        #expect(text.components(separatedBy: shown).count == 2)
        return text.replacingOccurrences(of: shown, with: #""presented":10.04166766700000001"#)
    }
    let result = try run.analyze(in: folder)
    #expect(result.status == 0 && result.verdict == "MISS")
    #expect(result.limitations == [])
    #expect(result.misses == ["lost observed 1 refresh limit 0 refreshes"])
    #expect(result.json["lost"] as? Int == 1)
}

/// A control launch of b whose window 1 draws a frame for each of `targets`, in update order, moving or at
/// rest, each shown at its target; frames.json writes each target, and the time it reached the screen, as
/// the token given. With `secondWindow`, window 2 draws a moving frame for each target too. The path runs
/// from `path.start` to `path.end`, tokens for 10 s and 11 s. The trace's clock has epoch 0 and one
/// nanosecond a tick, so media time S s is trace time S × 10⁹ ns; the built-in display requests a refresh
/// every 1/120 s from 9.9 s through 11.1 s, bench armed is logged 1,000 ns after the 9.9 s it carries, and
/// samples cover the launch at 9.5 s through 11.2 s.
private func edgeRun(
    _ targets: [(token: String, moving: Bool)], path: (start: String, end: String) = ("10", "11"), secondWindow: Bool = false
) -> RunDirectory {
    var run = RunDirectory(.control)
    // Each frame and the path are encoded at placeholder times, then rewritten to their tokens.
    var tokens: [(placeholder: String, token: String)] = []
    run.log.frames = (secondWindow ? [1, 2] : [1]).flatMap { window in
        targets.enumerated().map { index, target in
            let slot = Double(10 * (window - 1) + index)
            var drawn = frame(index, 50.25 + slot, moving: window == 1 ? target.moving : true, presented: 80.25 + slot)
            drawn.window = window
            tokens += [(#""presentation":\#(50.25 + slot)"#, #""presentation":\#(target.token)"#)]
            tokens += [(#""presented":\#(80.25 + slot)"#, #""presented":\#(target.token)"#)]
            return drawn
        }
    }
    run.log.clock = ClockReading(wall: 1_000_000, media: 9.5)
    run.log.path = PathSpan(start: 40.25, end: 41.25)
    run.logText = { text in
        var text = text
        for (placeholder, token) in tokens {
            #expect(text.components(separatedBy: placeholder).count == 2, "\(placeholder)")
            text = text.replacingOccurrences(of: placeholder, with: token)
        }
        // frames.json writes the path twice, in tileGeometry and in the log, each end at its placeholder.
        for (placeholder, token) in [(#""start":40.25"#, #""start":\#(path.start)"#), (#""end":41.25"#, #""end":\#(path.end)"#)] {
            #expect(text.components(separatedBy: placeholder).count == 3, "\(placeholder)")
            text = text.replacingOccurrences(of: placeholder, with: token)
        }
        return text
    }
    run.timeInfo = export("time-info", ["mabs-epoch", "timebase-info"], positions: [2], rows: [[
        #"<mach-absolute-time id="1">0</mach-absolute-time>"#
            + #"<mach-timebase-info id="2"><mach-timebase-info-field id="3">1</mach-timebase-info-field>"#
            + #"<mach-timebase-info-field id="4">1</mach-timebase-info-field></mach-timebase-info>"#,
    ]])
    run.refresh = export(
        "display-vsyncs-interval", ["timestamp", "display-name", "event-label", "event"], positions: [1],
        rows: [vsyncRows((-12...132).map { (edgeRefreshNs($0), "Built-In Display 1") })])
    let events: [(Int64, Int32, String, String, String?, String, String?)] = [
        (9_900_001_000, tackPID, RunDirectory.tack, "bench armed", "9.9", "Event", "1"),
        (10_000_000_000, tackPID, RunDirectory.tack, "path start", "10", "Event", "1"),
        (11_000_000_000, tackPID, RunDirectory.tack, "path end", "11", "Event", "1"),
    ]
    run.signposts = export("os-signpost", signpostColumns, positions: [4, 5], rows: [
        signpostRows(events), signpostRows(events, idBase: 1000),
    ])
    run.live = export("activity-monitor-process-live", liveColumns, positions: [3], rows: [liveRows([
        (9_600_000_000, tackPID, 600_000_000, 390_000_000), (10_200_000_000, tackPID, 600_000_000, 400_000_000),
        (10_800_000_000, tackPID, 400_000_000, 405_000_000),
    ])])
    return run
}

/// The trace time of the built-in display's refresh `k` after the 10 s mark under edgeRun's clock, whole
/// nanoseconds 1/120 s apart.
private func edgeRefreshNs(_ k: Int) -> Int64 {
    10_000_000_000 + Int64((Double(k) * 1e9 / 120).rounded())
}

/// What bench-marks-report found of window 1's motion: each span as [start, end] or [start, end), the
/// requests in motion a presentation reached and those none did, and the presentations that reached a
/// request already reached or none in motion.
private struct MotionReading: Equatable {
    let spans: [String]
    let hit: Int
    let lost: [Int64]
    let duplicates: Int
    let unmatched: Int

    init(_ run: Analyzed) throws {
        let refresh = try #require(run.json["refresh"] as? [String: Any])
        spans = try #require(refresh["spans"] as? [[String: Any]]).map { span in
            "[\(span["startNs"] as? String ?? "?"), \(span["endNs"] as? String ?? "?")\(span["includesEnd"] as? Bool == true ? "]" : ")")"
        }
        hit = try #require(refresh["hit"] as? Int)
        lost = try #require(refresh["lostRequestsNs"] as? [Int]).map(Int64.init)
        duplicates = try #require(refresh["duplicates"] as? Int)
        unmatched = try #require(refresh["unmatched"] as? Int)
    }

    /// Motion over `spans`, edgeRun's refreshes `inMotion` in it, each reached but those `lost`.
    init(spans: [String], inMotion: [Int], lost: [Int]) {
        self.spans = spans
        hit = inMotion.count - lost.count
        self.lost = lost.map(edgeRefreshNs)
        duplicates = 0
        unmatched = 0
    }
}

@Test func decimalPathEdge() throws {
    let folder = try TemporaryFolder()
    // The outer targets read as the path's ends in binary, and only their decimals lie outside it.
    #expect(Double("9.99999999999999999") == 10 && Double("11.00000000000000001") == 11)
    let decoded = try JSONDecoder().decode([Decimal].self, from: Data("[9.99999999999999999,10,11,11.00000000000000001]".utf8))
    #expect(decoded[0] != decoded[1] && decoded[2] != decoded[3])
    // Each frame is shown at its own target. A frame outside the path, were it selected, would reach the
    // request of its neighbour on the edge, a duplicate, or one outside motion, unmatched.
    let throughEnd = MotionReading(
        spans: ["[10000000000, 11000000000]"], inMotion: Array(0...120), lost: (0...120).filter { ![0, 60, 120].contains($0) })

    // The upper edge alone, then the lower.
    let upper = try edgeRun([("10", true), ("10.5", true), ("11", true), ("11.00000000000000001", true)])
        .analyze(in: folder, name: "upper")
    #expect(upper.limitations == [])
    let upperReading = try MotionReading(upper)
    #expect(upperReading == throughEnd)
    let lower = try edgeRun([("9.99999999999999999", true), ("10", true), ("10.5", true), ("11", true)])
        .analyze(in: folder, name: "lower")
    #expect(lower.limitations == [])
    let lowerReading = try MotionReading(lower)
    #expect(lowerReading == throughEnd)

    // Both: of the five frames, the path selects those at 10, 10.5 and 11 s, indices 1, 2 and 3: they reach
    // the three requests credited, and no other frame reaches a request.
    let targets: [(token: String, moving: Bool)] = [
        ("9.99999999999999999", true), ("10", true), ("10.5", true), ("11", true), ("11.00000000000000001", true),
    ]
    let both = try edgeRun(targets).analyze(in: folder, name: "both")
    #expect(both.limitations == [])
    let bothReading = try MotionReading(both)
    #expect(bothReading == throughEnd)
    #expect(both.json["lost"] as? Int == 118)
    // The app's own judgment reads the path in binary, so it counts all five frames, each late for a
    // deadline the fixture leaves 0.5 s behind.
    #expect(both.misses == ["late observed 5 updates limit 0 updates", "lost observed 118 refreshes limit 0 refreshes"])

    // At rest from 10.5 s: motion ends there, before it, and resumes at 11 s through the path's end.
    var resting = targets
    resting[2].moving = false
    let rest = try edgeRun(resting).analyze(in: folder, name: "rest")
    #expect(rest.limitations == [])
    let restReading = try MotionReading(rest)
    #expect(restReading == MotionReading(
        spans: ["[10000000000, 10500000000)", "[11000000000, 11000000000]"], inMotion: Array(0..<60) + [120], lost: Array(1..<60)))

    // A lone moving target outside the path: no span, and nothing credited.
    let outside = try edgeRun([("10", false), ("10.5", false), ("11", false), ("11.00000000000000001", true)])
        .analyze(in: folder, name: "outside")
    let outsideReading = try MotionReading(outside)
    #expect(outsideReading == MotionReading(spans: [], inMotion: [], lost: []))
    #expect(outside.json["lost"] is NSNull)

    // The same ends written with exponents, and a second window drawing at every target.
    let exponents = try edgeRun(targets, path: ("1e1", "1.1e1")).analyze(in: folder, name: "exponents")
    #expect(exponents.limitations == [])
    let exponentsReading = try MotionReading(exponents)
    #expect(exponentsReading == throughEnd)
    let windows = try edgeRun(targets, secondWindow: true).analyze(in: folder, name: "windows")
    #expect(windows.limitations == [])
    let windowsReading = try MotionReading(windows)
    #expect(windowsReading == throughEnd)

    // On the edges exactly: every target is in the path.
    let onEdge = try edgeRun([("10", true), ("10.5", true), ("11", true)]).analyze(in: folder, name: "onEdge")
    #expect(onEdge.limitations == [])
    let onEdgeReading = try MotionReading(onEdge)
    #expect(onEdgeReading == throughEnd)
}

/// A control launch of b whose clocks put the launch at trace time 0 and window 1's last frame at 6 s: epoch 0
/// at one nanosecond a tick, the log reading media time 0 at wall time 1,000,000 s, and the runner's dispatch
/// at 1,000,003 s. Window 1 draws a frame at 4 s with its panel undrawn and one at 4.5 s that never reached
/// the screen, then moves through the path from 5 s to 6 s, a complete frame every 0.5 s shown at its target.
/// The display requests a refresh every 1/120 s from 4.9 s through 6.1 s, bench armed is logged 1,000 ns
/// after the 4.9 s it carries, and Activity Monitor samples the app over each of `samples`, (start,
/// duration) in trace nanoseconds, at 100 bytes and 100 more for each later one, and another process from
/// 1 s to 5 s.
private func windowRun(samples: [(Int64, Int64)]) -> RunDirectory {
    var run = RunDirectory(.control)
    var undrawn = frame(0, 4, moving: false, presented: 4)
    undrawn.drawn = 0
    run.log.frames = [
        undrawn, frame(1, 4.5, moving: false, presented: 0), frame(2, 5, moving: true, presented: 5),
        frame(3, 5.5, moving: true, presented: 5.5), frame(4, 6, moving: true, presented: 6),
    ]
    run.log.clock = ClockReading(wall: 1_000_000, media: 0)
    run.log.path = PathSpan(start: 5, end: 6)
    run.context["launch"] = ["helperDispatchedUtc": "1970-01-12T13:46:43.000Z"]
    run.timeInfo = export("time-info", ["mabs-epoch", "timebase-info"], positions: [2], rows: [[
        #"<mach-absolute-time id="1">0</mach-absolute-time>"#
            + #"<mach-timebase-info id="2"><mach-timebase-info-field id="3">1</mach-timebase-info-field>"#
            + #"<mach-timebase-info-field id="4">1</mach-timebase-info-field></mach-timebase-info>"#,
    ]])
    run.refresh = export(
        "display-vsyncs-interval", ["timestamp", "display-name", "event-label", "event"], positions: [1],
        rows: [vsyncRows((-12...132).map { (5_000_000_000 + Int64((Double($0) * 1e9 / 120).rounded()), "Built-In Display 1") })])
    let events: [(Int64, Int32, String, String, String?, String, String?)] = [
        (4_900_001_000, tackPID, RunDirectory.tack, "bench armed", "4.9", "Event", "1"),
        (5_000_000_000, tackPID, RunDirectory.tack, "path start", "5", "Event", "1"),
        (6_000_000_000, tackPID, RunDirectory.tack, "path end", "6", "Event", "1"),
    ]
    run.signposts = export("os-signpost", signpostColumns, positions: [4, 5], rows: [
        signpostRows(events), signpostRows(events, idBase: 1000),
    ])
    let sampled = samples.enumerated().map { index, sample in (sample.0, tackPID, sample.1, Int64(100 * (index + 1))) }
    run.live = export("activity-monitor-process-live", liveColumns, positions: [3], rows: [liveRows(
        sampled + [(1_000_000_000, 7, 4_000_000_000, 9_000_000_000)])])
    return run
}

/// `run`'s readings that can each be unknown, as "name value", null as <null>.
private func readings(_ run: Analyzed, _ names: [String]) throws -> [String] {
    let refresh = try #require(run.json["refresh"] as? [String: Any])
    return names.map { name in
        let value = name.hasPrefix("refresh.") ? refresh[String(name.dropFirst(8))] : run.json[name]
        return "\(name) \(value.map { "\($0)" } ?? "absent")"
    }
}

/// The objects of `run`'s array `name`, each the integers at `keys`; nil when it is not an array.
private func intervals(_ run: Analyzed, _ name: String, _ keys: [String]) -> [[Int]]? {
    (run.json[name] as? [[String: Any]])?.map { object in keys.map { object[$0] as? Int ?? -1 } }
}

@Test func independentReadings() throws {
    let folder = try TemporaryFolder()
    let clockFault = "clock alignment unverified: absolute presentations cannot be placed on trace-relative refreshes"
    let xmlFault = "invalid XML refresh.xml"
    let refreshNames = ["lost", "refresh.gaps", "refresh.gapMinNs", "refresh.gapMedianNs", "refresh.gapMaxNs"]
    let unknown = refreshNames.map { "\($0) <null>" }
    let unarmed = RunDirectory.signpostEvents.filter { $0.3 != "bench armed" }
    #expect(unarmed.count == RunDirectory.signpostEvents.count - 1)
    let unarmedExport = export("os-signpost", signpostColumns, positions: [4, 5], rows: [
        signpostRows(unarmed), signpostRows(unarmed, idBase: 1000),
    ])
    let malformed = Data(#"<?xml version="1.0"?><trace-query-result><node xpath='//trace-toc[1]/run[1]/data[1]/table[1]'>"#.utf8)

    // No bench armed and a refresh.xml that does not parse: each is reported, and neither reading is known.
    var bothFaults = RunDirectory(.full)
    bothFaults.signposts = unarmedExport
    bothFaults.refresh = malformed
    let both = try bothFaults.analyze(in: folder, name: "both")
    #expect(both.status == 1 && both.verdict == "ERROR")
    #expect(both.limitations == [clockFault, xmlFault])
    let bothReadings = try readings(both, refreshNames)
    #expect(bothReadings == unknown)
    // Each fault alone.
    var clockOnly = RunDirectory(.full)
    clockOnly.signposts = unarmedExport
    let clock = try clockOnly.analyze(in: folder, name: "clock")
    #expect(clock.status == 1 && clock.verdict == "INVALID")
    #expect(clock.limitations == [clockFault])
    let clockReadings = try readings(clock, refreshNames)
    #expect(clockReadings == unknown)
    var xmlOnly = RunDirectory(.full)
    xmlOnly.refresh = malformed
    let xml = try xmlOnly.analyze(in: folder, name: "xml")
    #expect(xml.status == 1 && xml.verdict == "ERROR")
    #expect(xml.limitations == [xmlFault])
    let xmlReadings = try readings(xml, refreshNames)
    #expect(xmlReadings == unknown)
    // Neither: every reading is measured.
    let good = try RunDirectory(.full).analyze(in: folder, name: "good")
    #expect(good.status == 0 && good.verdict == "PASS" && good.limitations == [])
    let goodReadings = try readings(good, refreshNames)
    #expect(goodReadings == [
        "lost 0", "refresh.gaps 12", "refresh.gapMinNs 8333333", "refresh.gapMedianNs 8333333", "refresh.gapMaxNs 8333334",
    ])

    // Samples over [0, 1] s and [5, 6] s of a launch at 0 s whose last frame is at 6 s leave 1 s to 5 s
    // unsampled. The frame at 5 s is the first on screen with every panel drawn, 2 s after the dispatch.
    let memoryNames = ["sampleCount", "samplesRead", "peakBytes", "coldOpenNs"]
    let apart = try windowRun(samples: [(0, 1_000_000_000), (5_000_000_000, 1_000_000_000)]).analyze(in: folder, name: "apart")
    #expect(apart.limitations == [])
    let apartReadings = try readings(apart, memoryNames)
    #expect(apartReadings == ["sampleCount 2", "samplesRead 2", "peakBytes 410000000", "coldOpenNs 2000000000"])
    #expect(intervals(apart, "samples", ["startNs", "durationNs", "bytes"]) == [[0, 1_000_000_000, 100], [5_000_000_000, 1_000_000_000, 200]])
    #expect(intervals(apart, "sampleGaps", ["startNs", "endNs", "durationNs"]) == [[1_000_000_000, 5_000_000_000, 4_000_000_000]])
    // Coverage that meets or overlaps leaves no gap.
    for (name, samples) in [
        ("adjacent", [(Int64(0), Int64(1_000_000_000)), (1_000_000_000, 5_000_000_000)]),
        ("overlapping", [(0, 3_000_000_000), (2_000_000_000, 4_000_000_000)]),
    ] {
        let run = try windowRun(samples: samples).analyze(in: folder, name: name)
        #expect(run.limitations == [], "\(name)")
        #expect(intervals(run, "sampleGaps", ["startNs", "endNs", "durationNs"]) == [], "\(name)")
    }

    // No peak: the samples and their gap stand, and no peak stands in for it.
    var peakless = windowRun(samples: [(0, 1_000_000_000), (5_000_000_000, 1_000_000_000)])
    peakless.peak = "Tack [4242]: 64-bit\n"
    let noPeak = try peakless.analyze(in: folder, name: "noPeak")
    #expect(noPeak.limitations == ["process peak unverified: footprint printed no phys_footprint_peak"])
    let noPeakReadings = try readings(noPeak, memoryNames)
    #expect(noPeakReadings == ["sampleCount 2", "samplesRead 2", "peakBytes <null>", "coldOpenNs 2000000000"])
    #expect(intervals(noPeak, "sampleGaps", ["startNs", "endNs", "durationNs"]) == [[1_000_000_000, 5_000_000_000, 4_000_000_000]])

    // With the trace's clock unverified the samples read stay counted, and none is placed in the window.
    var unplaced = windowRun(samples: [(0, 1_000_000_000), (5_000_000_000, 1_000_000_000)])
    unplaced.signposts = export("os-signpost", signpostColumns, positions: [4, 5], rows: [
        signpostRows([(5_000_000_000, tackPID, RunDirectory.tack, "path start", "5", "Event", "1"),
            (6_000_000_000, tackPID, RunDirectory.tack, "path end", "6", "Event", "1")]),
        signpostRows([(5_000_000_000, tackPID, RunDirectory.tack, "path start", "5", "Event", "1"),
            (6_000_000_000, tackPID, RunDirectory.tack, "path end", "6", "Event", "1")], idBase: 1000),
    ])
    let noClock = try unplaced.analyze(in: folder, name: "noClock")
    #expect(noClock.limitations == [clockFault])
    let noClockReadings = try readings(noClock, memoryNames)
    #expect(noClockReadings == ["sampleCount <null>", "samplesRead 2", "peakBytes 410000000", "coldOpenNs 2000000000"])
    #expect(noClock.json["sampleGaps"] is NSNull)

    // Without the dispatch time, or a complete frame on screen, the cold open is unknown.
    var undispatched = windowRun(samples: [(0, 6_000_000_000)])
    undispatched.context["launch"] = ["markersUtc": "1970-01-12T13:46:44.000Z"]
    let noOrigin = try undispatched.analyze(in: folder, name: "noOrigin")
    let noOriginReadings = try readings(noOrigin, ["coldOpenNs"])
    #expect(noOriginReadings == ["coldOpenNs <null>"])
    var neverComplete = windowRun(samples: [(0, 6_000_000_000)])
    for index in neverComplete.log.frames.indices {
        neverComplete.log.frames[index].drawn = 0
    }
    let incomplete = try neverComplete.analyze(in: folder, name: "incomplete")
    let incompleteReadings = try readings(incomplete, ["coldOpenNs"])
    #expect(incompleteReadings == ["coldOpenNs <null>"])
}

private func hold(_ update: Int, _ outcome: MarkHold.Outcome) -> MarkHold {
    MarkHold(update: update, start: Double(update), outcome: outcome)
}

@Test func aHoldOfUnknownOutcomeLeavesRecoveryNotJudgedBesideAMiss() {
    let verdict = RecoveryVerdict(holds: [
        hold(10, .missed(firstFull: 300_000)), hold(20, .unknown("window 1 shows revision 3")),
    ], bar: nil)
    #expect(verdict.miss?.description == "recovery observed 300.000 ms limit 250 ms")
    #expect(verdict.provenMisses == ["recovery: hold at update 10: no full marks within 250 ms, first after 300.000 ms"])
    #expect(verdict.limitations.map(\.description) == ["recovery not judged: window 1 shows revision 3"])
    #expect(verdict.worstMicroseconds == nil)
}

@Test func theRecoveryMissObservesTheWorstHold() {
    let known = RecoveryVerdict(holds: [
        hold(10, .missed(firstFull: 300_000)), hold(20, .missed(firstFull: 450_000)), hold(30, .recovered(microseconds: 100_000)),
    ], bar: nil)
    #expect(known.miss?.description == "recovery observed 450.000 ms limit 250 ms")
    #expect(known.worstMicroseconds == 450_000)
    let notKnown = RecoveryVerdict(holds: [hold(10, .missed(firstFull: 450_000)), hold(20, .missedUnknownTime)], bar: nil)
    #expect(notKnown.miss?.description == "recovery observed unknown limit 250 ms")
    #expect(notKnown.worstMicroseconds == nil)
    let never = RecoveryVerdict(holds: [hold(10, .missedUnknownTime), hold(20, .missed(firstFull: nil))], bar: nil)
    #expect(never.miss?.description == "recovery observed never limit 250 ms")
}

@Test func theContextMustNameThisRunAndAnAbsoluteListOfItsWorkload() throws {
    let folder = try TemporaryFolder()
    // The runner names the folder after the run; this one is a full run's, judged as b coarse.
    var otherRun = RunDirectory(.coarse)
    otherRun.context["run"] = "corner-b-full-1"
    let run = try otherRun.analyze(in: folder, name: "run")
    #expect(run.status == 1 && run.verdict == "INVALID")
    #expect(run.limitations == ["context.json run corner-b-full-1 does not match this run"])
    var relative = RunDirectory(.coarse)
    relative.context["list"] = "corner-list.json"
    let list = try relative.analyze(in: folder, name: "list")
    #expect(list.status == 1 && list.verdict == "INVALID")
    #expect(list.limitations == ["context.json list corner-list.json does not match this run", "missing workload corner"])
    var otherWorkload = RunDirectory(.coarse)
    otherWorkload.context["list"] = folder.path("dense-list.json")
    try JSONSerialization.data(withJSONObject: otherWorkload.listing).write(to: URL(filePath: folder.path("dense-list.json")))
    let workload = try otherWorkload.analyze(in: folder, name: "workload")
    #expect(workload.status == 1 && workload.verdict == "INVALID")
    #expect(workload.limitations == ["context.json list \(folder.path("dense-list.json")) does not match this run", "missing workload corner"])
}

@Test func theMarkedLogsOwnFaultComesBeforeTheWindowAndPolicyChecks() throws {
    let folder = try TemporaryFolder()
    var moved = RunDirectory(.coarse)
    moved.log.measuredWindow = 2
    for index in moved.log.frames.indices {
        moved.log.frames[index].window = 2
    }
    let window = try moved.analyze(in: folder, name: "window")
    #expect(window.status == 1 && window.verdict == "INVALID")
    #expect(window.cause == "bench-report: invalid marked log: window 2 update 0 measuredWindow: expected 1, got 2")
    #expect(window.limitations == [
        "bench-report: invalid marked log: window 2 update 0 measuredWindow: expected 1, got 2", "measured window expected 1 got 2",
    ])
    var unnamed = RunDirectory(.coarse)
    unnamed.log.markPolicy = nil
    let policy = try unnamed.analyze(in: folder, name: "policy")
    #expect(policy.status == 1 && policy.verdict == "INVALID")
    #expect(policy.cause == "bench-report: invalid marked log: window 1 update 0 markPolicy: mark evidence incomplete")
    #expect(policy.limitations == [
        "bench-report: invalid marked log: window 1 update 0 markPolicy: mark evidence incomplete", "policy mismatch expected b coarse got b none",
    ])
}

@Test func everyRowOfAnExportLiesInOneOfItsNodes() throws {
    let folder = try TemporaryFolder()
    // A schema and rows of the right table, but in no node: nothing places them in run 1.
    var unwrapped = RunDirectory(.full)
    unwrapped.refresh = Data(String(decoding: unwrapped.refresh, as: UTF8.self)
        .replacingOccurrences(of: "<node xpath='//trace-toc[1]/run[1]/data[1]/table[1]'>", with: "")
        .replacingOccurrences(of: "</node>", with: "").utf8)
    let bare = try unwrapped.analyze(in: folder, name: "bare")
    #expect(bare.status == 1 && bare.verdict == "ERROR")
    #expect(bare.limitations == ["refresh.xml holds a schema or row outside an exported node"])
    // A row after the last node closed, another process's: no node holds it.
    var trailing = RunDirectory(.full)
    let after = try #require(liveRows([(traceNs(9.7), 7, 300_000_000, 9_000_000)], idBase: 900).first)
    trailing.live = Data(String(decoding: try #require(trailing.live), as: UTF8.self)
        .replacingOccurrences(of: "</node></trace-query-result>", with: "</node><row>\(after)</row></trace-query-result>").utf8)
    let outside = try trailing.analyze(in: folder, name: "trailing")
    #expect(outside.status == 1 && outside.verdict == "ERROR")
    #expect(outside.limitations == ["footprint.xml holds a schema or row outside an exported node"])
    // The same schema in single quotes, its attributes on lines of their own, reads as the same table.
    var spelled = RunDirectory(.full)
    spelled.refresh = Data(String(decoding: spelled.refresh, as: UTF8.self)
        .replacingOccurrences(
            of: #"<schema name="display-vsyncs-interval">"#, with: "<schema name='display-vsyncs-interval'\n  documentation='VSync intervals'>"
        ).utf8)
    let quoted = try spelled.analyze(in: folder, name: "spelled")
    #expect(quoted.status == 0 && quoted.verdict == "PASS")
    #expect(quoted.limitations == [])
    // A column named only in a comment, a short row and a reference to no id each leave the export unread.
    let pidColumn = "<col><mnemonic>pid</mnemonic><name>pid</name><engineering-type>t</engineering-type></col>"
    var commented = RunDirectory(.full)
    commented.live = Data(String(decoding: try #require(commented.live), as: UTF8.self)
        .replacingOccurrences(of: pidColumn, with: "<!-- \(pidColumn) -->").utf8)
    let comment = try commented.analyze(in: folder, name: "comment")
    #expect(comment.status == 1 && comment.verdict == "ERROR")
    #expect(comment.limitations == ["missing column activity-monitor-process-live.pid"])
    var short = RunDirectory(.full)
    short.signposts = Data(String(decoding: short.signposts, as: UTF8.self)
        .replacingOccurrences(of: #"<event-type id="4">Event</event-type>"#, with: "").utf8)
    let cut = try short.analyze(in: folder, name: "short")
    #expect(cut.status == 1 && cut.verdict == "ERROR")
    #expect(cut.limitations == ["invalid row os-signpost row 1"])
    var dangling = RunDirectory(.full)
    dangling.live = Data(String(decoding: try #require(dangling.live), as: UTF8.self)
        .replacingOccurrences(of: #"<pid ref="3"/>"#, with: #"<pid ref="99999"/>"#).utf8)
    let ref = try dangling.analyze(in: folder, name: "dangling")
    #expect(ref.status == 1 && ref.verdict == "ERROR")
    #expect(ref.limitations == ["unresolved ref 99999 in footprint.xml"])
}


@Test func theReportMustShowEveryGroupOfTheLogsJudgment() throws {
    let folder = try TemporaryFolder()
    let printed = try RunDirectory(.coarse).analyze(in: folder, name: "printed")
    #expect(printed.status == 0 && printed.verdict == "PASS")
    let lines = try String(contentsOfFile: folder.path("printed/corner-b-coarse-1/report.txt"), encoding: .utf8)
        .split(separator: "\n").map(String.init)
    let groups = lines.filter { line in
        ["VOID: ", "INCOMPLETE: ", "marks", "recovery", "mark tail timeout", "late ", "  late: update "].contains { line.hasPrefix($0) }
    }
    #expect(groups == [
        "marks: scenario b, policy coarse",
        "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels",
        "marks: coarse tiles drawn in 12 of 12 updates in motion",
        "marks pass",
        "recovery: hold at update 12, +0.100 s from path start: full marks after 0.000 ms",
        "recovery: worst 0.000 ms over 1 hold",
        "recovery pass",
        "late 0 of 25 updates, against the app's own deadlines: frame timing passes",
    ])
    func analyzed(_ report: [String], _ name: String) throws -> Analyzed {
        var run = RunDirectory(.coarse)
        run.report = report.map { $0 + "\n" }.joined()
        return try run.analyze(in: folder, name: name)
    }
    let lacks = { (line: String) in "report.txt lacks \"\(line)\"" }
    let verdicts = ["marks: scenario b, policy coarse", "marks pass", "recovery pass", groups[7]]
    // Only the verdict lines: the board, the tally, the hold and the worst of the holds are missing.
    let bare = try analyzed(verdicts, "verdicts")
    #expect(bare.status == 1 && bare.verdict == "INVALID")
    #expect(bare.limitations == [lacks(groups[1]), lacks(groups[2]), lacks(groups[4]), lacks(groups[5])])
    #expect(bare.misses == [])
    // A hold that contradicts the log's.
    let contradicted = groups.map { $0 == groups[4] ? "recovery: hold at update 12, +0.100 s from path start: full marks after 240.000 ms" : $0 }
    let hold = try analyzed(contradicted, "hold")
    #expect(hold.status == 1 && hold.verdict == "INVALID")
    #expect(hold.limitations == [
        lacks(groups[4]),
        "report.txt has \"recovery: hold at update 12, +0.100 s from path start: full marks after 240.000 ms\", which the log does not give",
    ])
    // The tally left out.
    let untallied = try analyzed(groups.filter { $0 != groups[2] }, "tally")
    #expect(untallied.status == 1 && untallied.verdict == "INVALID")
    #expect(untallied.limitations == [lacks(groups[2])])
    // A late update the log does not give.
    let late = try analyzed(groups + ["  late: update 3 presented nothing"], "late")
    #expect(late.limitations == ["report.txt has \"  late: update 3 presented nothing\", which the log does not give"])
    // Controls: every group as bench-report prints it, and the lines outside the groups left out, pass.
    let grouped = try analyzed(groups, "grouped")
    #expect(grouped.status == 0 && grouped.verdict == "PASS")
    #expect(grouped.limitations == [])
    let control = try RunDirectory(.control).analyze(in: folder, name: "control")
    #expect(control.status == 0 && control.verdict == "PASS")
    #expect(control.limitations == [])
}


@Test func theMemoryCrossCheckNeedsItsWindowAndSamplesThroughIt() throws {
    let folder = try TemporaryFolder()
    // The log reads its clocks at media time 11 s, after window 1's last frame: no window holds the samples.
    var afterFrames = RunDirectory(.full)
    afterFrames.log.clock = ClockReading(wall: 1_000_000, media: 11)
    let unplaced = try afterFrames.analyze(in: folder, name: "unplaced")
    #expect(unplaced.status == 1 && unplaced.verdict == "INVALID")
    #expect(unplaced.limitations == ["memory cross-check unplaced: the trace's clock cannot order the launch before window 1's last frame"])
    #expect(unplaced.json["sampleCount"] is NSNull)
    // The same with a peak over the budget: the overrun the peak proves stands.
    let budget = try #require(RunDirectory(.full).log.budget).total
    var overrun = afterFrames
    overrun.peak = "Tack [4242]: 64-bit\n    phys_footprint: 400000000 B\n    phys_footprint_peak: 9000000000 B\n"
    let proven = try overrun.analyze(in: folder, name: "overrun")
    #expect(proven.verdict == "INVALID")
    #expect(proven.misses == ["peakBytes observed 9000000000 B limit \(budget) B"])
    // The last frame reaches the screen at 10.45 s; Tack's samples end at 10.2 s, before it.
    var short = RunDirectory(.full)
    short.log.frames[48].presented = 10.45
    short.live = liveExport(only: [(traceNs(9.6), tackPID, 300_000_000, 390_000_000), (traceNs(9.9), tackPID, 300_000_000, 400_000_000)])
    let early = try short.analyze(in: folder, name: "short")
    #expect(early.status == 1 && early.verdict == "INVALID")
    #expect(early.limitations == ["memory cross-check incomplete: samples of pid 4242 end at \(traceNs(10.2)) ns, before \(traceNs(10.45)) ns"])
    // Control: a sample that ends exactly at the last frame covers the run.
    var exact = short
    exact.live = liveExport(only: [
        (traceNs(9.6), tackPID, 300_000_000, 390_000_000), (traceNs(10.15), tackPID, traceNs(10.45) - traceNs(10.15), 400_000_000),
    ])
    let covered = try exact.analyze(in: folder, name: "exact")
    #expect(covered.status == 0 && covered.verdict == "PASS")
    #expect(covered.limitations == [])
    // A log that names no mark policy and an unplaced window: the log's own fault is the cause.
    var unnamed = afterFrames
    unnamed.log.markPolicy = nil
    let both = try unnamed.analyze(in: folder, name: "unnamed")
    #expect(both.cause == "bench-report: invalid marked log: window 1 update 0 markPolicy: mark evidence incomplete")
    #expect(both.limitations.contains("memory cross-check unplaced: the trace's clock cannot order the launch before window 1's last frame"))
}


@Test func theContextNamesOneScheduledRunInItsOwnFolder() throws {
    let folder = try TemporaryFolder()
    // Trial 99 is no trial of the schedule, though the folder and the context agree on it.
    var unscheduled = RunDirectory(.coarse)
    unscheduled.context["run"] = "corner-b-coarse-99"
    let trial = try unscheduled.analyze(in: folder, name: "trial")
    #expect(trial.status == 1 && trial.verdict == "INVALID")
    #expect(trial.limitations == ["context.json run corner-b-coarse-99 does not match this run"])
    var zero = RunDirectory(.coarse)
    zero.context["run"] = "corner-b-coarse-0"
    #expect(try zero.analyze(in: folder, name: "zero").limitations == ["context.json run corner-b-coarse-0 does not match this run"])
    // A workload the schedule does not name, with its own list beside it.
    var unknown = RunDirectory(.coarse)
    unknown.context["run"] = "sparse-b-coarse-1"
    unknown.context["workload"] = "sparse"
    unknown.context["list"] = folder.path("sparse-list.json")
    try JSONSerialization.data(withJSONObject: unknown.listing).write(to: URL(filePath: folder.path("sparse-list.json")))
    let workload = try unknown.analyze(in: folder, name: "workload")
    #expect(workload.status == 1 && workload.verdict == "INVALID")
    #expect(workload.limitations == ["context.json run sparse-b-coarse-1 does not match this run"])
    // Each alone: the folder, the policy and the list's name; the context of each is otherwise valid.
    var moved = RunDirectory(.coarse)
    moved.folder = "corner-b-coarse-2"
    let folderOnly = try moved.analyze(in: folder, name: "folder")
    #expect(folderOnly.status == 1 && folderOnly.verdict == "INVALID")
    #expect(folderOnly.limitations == ["context.json run corner-b-coarse-1 does not match this run"])
    var policy = RunDirectory(.coarse)
    policy.context["run"] = "corner-b-full-1"
    policy.folder = "corner-b-coarse-1"
    let policyOnly = try policy.analyze(in: folder, name: "policy")
    #expect(policyOnly.status == 1 && policyOnly.verdict == "INVALID")
    #expect(policyOnly.limitations == ["context.json run corner-b-full-1 does not match this run"])
    var renamed = RunDirectory(.coarse)
    renamed.context["list"] = folder.path("dense-list.json")
    try JSONSerialization.data(withJSONObject: renamed.listing).write(to: URL(filePath: folder.path("dense-list.json")))
    let listOnly = try renamed.analyze(in: folder, name: "list")
    #expect(listOnly.status == 1 && listOnly.verdict == "INVALID")
    #expect(listOnly.limitations == ["context.json list \(folder.path("dense-list.json")) does not match this run", "missing workload corner"])
    // Control: every trial of the schedule, in its own folder, passes.
    for number in 1...3 {
        var scheduled = RunDirectory(.coarse)
        scheduled.context["run"] = "corner-b-coarse-\(number)"
        let passed = try scheduled.analyze(in: folder, name: "scheduled\(number)")
        #expect(passed.status == 0 && passed.verdict == "PASS")
    }
}


@Test func everyLaunchLogsTheTilesAndScalesItMeasured() throws {
    let folder = try TemporaryFolder()
    // Complete: each policy passes, and the analysis carries the geometry with its source.
    for policy in [RunPolicy.control, .full, .coarse] {
        // None logged: no exemption for a control, and nothing stands in for it.
        var unlogged = RunDirectory(policy)
        unlogged.tileGeometry = nil
        let missing = try unlogged.analyze(in: folder, name: "none-\(policy.rawValue)")
        #expect(missing.status == 1 && missing.verdict == "INVALID")
        #expect(missing.limitations == ["missing bench evidence tileGeometry"])
        #expect(missing.json["tileGeometry"] is NSNull)
        let complete = try RunDirectory(policy).analyze(in: folder, name: "complete-\(policy.rawValue)")
        #expect(complete.status == 0 && complete.verdict == "PASS")
        let geometry = try #require(complete.json["tileGeometry"] as? [String: Any])
        #expect(geometry["source"] as? String == "frames.json tileGeometry")
        #expect(geometry["tileWidth"] as? Int == 256 && geometry["tileHeight"] as? Int == 256)
        #expect(geometry["renderScales"] as? [Double] == [1, 0.5])
    }
    func analyzed(_ name: String, _ change: (inout [String: String]) -> Void) throws -> Analyzed {
        var run = RunDirectory(.coarse)
        var fields = try #require(run.tileGeometry)
        change(&fields)
        run.tileGeometry = fields
        return try run.analyze(in: folder, name: name)
    }
    // Each field left out alone.
    for field in ["tileWidth", "tileHeight", "renderScales", "window", "path"] {
        let dropped = try analyzed("drop-\(field)") { fields in
            fields[field] = nil
            if field == "window" || field == "path" {
                fields[field] = "null"
            }
        }
        #expect(dropped.status == 1 && dropped.verdict == "INVALID")
        #expect(dropped.limitations == ["missing bench evidence tileGeometry.\(field)"])
    }
    // Zero, negative and unreadable values.
    #expect(try analyzed("zero") { $0["tileWidth"] = "0" }.limitations == ["bench log value out of range: tileGeometry.tileWidth"])
    #expect(try analyzed("negative") { $0["tileHeight"] = "-256" }.limitations == ["bench log value out of range: tileGeometry.tileHeight"])
    #expect(try analyzed("noScale") { $0["renderScales"] = "[]" }.limitations == ["bench log value out of range: tileGeometry.renderScales"])
    #expect(try analyzed("zeroScale") { $0["renderScales"] = "[1,0]" }.limitations == ["bench log value out of range: tileGeometry.renderScales"])
    let unreadable = try analyzed("text") { $0["tileWidth"] = "\"256\"" }
    #expect(unreadable.status == 1 && unreadable.verdict == "INVALID")
    #expect(unreadable.limitations == ["bench log value out of range: tileGeometry"])
    // Stale: another path's geometry; inconsistent: another window's.
    let stale = try analyzed("stale") { $0["path"] = #"{"start":1,"end":2}"# }
    #expect(stale.status == 1 && stale.verdict == "INVALID")
    #expect(stale.limitations == ["tileGeometry path does not match this launch's measurement"])
    let otherWindow = try analyzed("window") { $0["window"] = "2" }
    #expect(otherWindow.limitations == ["tileGeometry window does not match this launch's measurement"])
    // A run that already failed keeps its first cause.
    var failed = RunDirectory(.coarse)
    failed.report = ""
    failed.tileGeometry = nil
    let first = try failed.analyze(in: folder, name: "failed")
    #expect(first.cause == "report.txt lacks \"marks: scenario b, policy coarse\"")
    #expect(first.limitations.last == "missing bench evidence tileGeometry")
}


@Test func intervalsThatCannotBePairedHaveNoCost() throws {
    let folder = try TemporaryFolder()
    var run = RunDirectory(.full)
    let tack = RunDirectory.tack
    run.signposts = signpostExport(RunDirectory.signpostEvents + [
        // Two begins that share an identifier, then one end: which begin it closes is unknown.
        (traceNs(10) + 10, tackPID, tack, "thumbnail", nil, "Begin", "7"), (traceNs(10) + 20, tackPID, tack, "thumbnail", nil, "Begin", "7"),
        (traceNs(10) + 30, tackPID, tack, "thumbnail", nil, "End", "7"),
        // An end with no begin, and a kind that is neither.
        (traceNs(10) + 40, tackPID, tack, "decode", nil, "End", "8"),
        (traceNs(10) + 50, tackPID, tack, "upload", nil, "Event", "9"),
        // A pair that is unambiguous: its cost stands.
        (traceNs(10) + 100, tackPID, tack, "label", nil, "Begin", "10"), (traceNs(10) + 150, tackPID, tack, "label", nil, "End", "10"),
    ])
    let result = try run.analyze(in: folder)
    #expect(result.status == 0 && result.verdict == "PASS")
    let costs = try #require((result.json["signposts"] as? [String: Any])?["costs"] as? [String: Any])
    for name in ["thumbnail", "decode", "upload"] {
        let cost = try #require(costs[name] as? [String: Any])
        #expect(cost["totalNs"] is NSNull && cost["longestNs"] is NSNull, "\(name)")
    }
    let label = try #require(costs["label"] as? [String: Any])
    #expect(label["begun"] as? Int == 1 && label["ended"] as? Int == 1)
    #expect(label["totalNs"] as? Int == 50 && label["longestNs"] as? Int == 50)
    let encode = try #require(costs["encode"] as? [String: Any])
    #expect(encode["totalNs"] as? Int == 3_000_000 && encode["longestNs"] as? Int == 2_000_000)
    let unavailable = try #require(result.json["unavailable"] as? [String])
    #expect(Array(unavailable.dropFirst(2)) == [
        "decode costs: a signpost end, begin or kind that pairs with no one interval",
        "thumbnail costs: a signpost end, begin or kind that pairs with no one interval",
        "upload costs: a signpost end, begin or kind that pairs with no one interval",
    ])
}


@Test func theGroupLinesMatchBenchReportOnAMissedHold() throws {
    let folder = try TemporaryFolder()
    // Every frame at rest shows revision 1: the hold never draws full marks, and bench-report writes the report.
    var held = RunDirectory(.coarse)
    for index in held.log.frames.indices where index >= 12 {
        let overlay = try #require(held.log.frames[index].overlay)
        held.log.frames[index].overlay = OverlayFrame(displayedRevision: .revision(1), completion: .succeeded, regions: overlay.regions)
    }
    let missed = try held.analyze(in: folder, name: "missed")
    let lines = try String(contentsOfFile: folder.path("missed/corner-b-coarse-1/report.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(lines.contains("recovery FAIL"))
    #expect(lines.contains("recovery: worst never over 1 hold"))
    #expect(missed.status == 0 && missed.verdict == "MISS")
    #expect(missed.limitations == [])
    // Update 5's present() returns 2 ms after its deadline and update 6's GPU work ends after its presentation.
    var late = RunDirectory(.coarse)
    late.log.frames[5].presentReturned = late.log.frames[5].target + 0.002
    late.log.frames[6].gpuEnd = late.log.frames[6].presentation + 0.001
    let timing = try late.analyze(in: folder, name: "late")
    let lateLines = try String(contentsOfFile: folder.path("late/corner-b-coarse-1/report.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(lateLines.filter { $0.hasPrefix("  late: update ") }.count == 2)
    #expect(timing.verdict == "MISS")
    #expect(timing.limitations == [])
}
