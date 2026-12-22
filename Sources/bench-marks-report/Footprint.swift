import Foundation

/// One Activity Monitor sample of a process: when it was taken and over how long, in trace
/// nanoseconds, and the process's physical footprint then, in bytes.
struct FootprintSample: Hashable, Sendable {
    let start: Int64
    let duration: Int64
    let bytes: Int64
}

/// Time in the window checked that no sample of the process covers, between two stretches that samples
/// do, in trace nanoseconds: from the end of the coverage before it to the start of the sample after it.
struct SampleGap: Hashable, Sendable {
    let start: Int64
    let end: Int64
}

/// The samples of `pid` in an export of activity-monitor-process-live, in row order. A row is the
/// process's by its `pid` column, the process's own ID, and the pid nested in its `process` column,
/// which must agree when both are there; never by `responsible-process`. A row whose identity is
/// missing from both could be the process's, so it is a missing value. Durations and bytes are whole
/// and not negative.
func footprintSamples(in data: Data, pid: Int32) throws(Limitation) -> [FootprintSample] {
    let table = "activity-monitor-process-live"
    var samples: [FootprintSample] = []
    let export = TraceExport(
        file: "footprint.xml", table: table, columns: ["start", "process", "duration", "pid", "memory-physical-footprint"])
    try export.read(data) { row throws(Limitation) in
        let own = row.value("pid")?.text
        let nested = row.value("process")?.nested("pid")?.text
        guard let identity = own ?? nested else {
            throw .missingValue(table: table, column: "pid", row: row.number)
        }
        guard let rowPID = Int32(identity), nested.map({ Int32($0) == rowPID }) ?? true else {
            throw .invalidValue(table: table, column: "pid", row: row.number)
        }
        guard rowPID == pid else { return }
        let duration = try row.integer("duration")
        guard duration >= 0 else { throw .invalidValue(table: table, column: "duration", row: row.number) }
        let bytes = try row.integer("memory-physical-footprint")
        guard bytes >= 0 else { throw .invalidValue(table: table, column: "memory-physical-footprint", row: row.number) }
        samples.append(FootprintSample(start: try row.integer("start"), duration: duration, bytes: bytes))
    }
    return samples
}

/// The process's lifetime peak footprint as `footprint` read it once after publication, held to the run's
/// memory budget, with Activity Monitor's samples of the process as a cross-check only. The peak and the
/// budget prove an overrun on their own: a cross-check that cannot be made, or that fails, leaves it standing.
struct PeakEvidence: Sendable {
    /// phys_footprint_peak in bytes; nil when the read failed or printed no single one.
    let peakBytes: Int64?
    let budgetBytes: Int64?
    /// The process's samples taken within the window checked; nil when they were not read or the window
    /// cannot be placed on the trace.
    private(set) var samples: [FootprintSample]?
    /// What those samples leave uncovered between them, in order; nil with them.
    private(set) var gaps: [SampleGap]?
    private(set) var limitations: [Limitation]

    var observedMaxBytes: Int64? {
        samples?.map(\.bytes).max()
    }

    /// The peak over the budget, proven: nil when it is within it or either is unknown.
    var miss: ThresholdMiss? {
        guard let peakBytes, let budgetBytes, peakBytes > budgetBytes else { return nil }
        return ThresholdMiss(metric: "peakBytes", observed: "\(peakBytes) B", limit: "\(budgetBytes) B")
    }

    /// `output` is what footprint printed, nil when it cannot be read; `status` its exit status, nil when
    /// unknown; `budget` the bench log's budget total in bytes, nil when the log has none.
    init(output: String?, status: Int32?, budget: Int64?) {
        var limitations: [Limitation] = []
        var peak: Int64?
        if let output {
            let lines = output.split(separator: "\n").map { $0.split(separator: " ") }.filter { $0.first == "phys_footprint_peak:" }
            if lines.count > 1 {
                limitations.append(.peakAmbiguous(lines: lines.count))
            } else if status == 0, let words = lines.first, words.count == 3, words[2] == "B", let bytes = Int64(words[1]),
                bytes >= 0
            {
                peak = bytes
            } else {
                limitations.append(.peakUnverified)
            }
        }
        peakBytes = peak
        budgetBytes = budget
        self.limitations = limitations
    }

    /// Adds why the samples cannot cross-check the peak, after the peak's own limitations.
    mutating func noteUnchecked(_ limitation: Limitation) {
        limitations.append(limitation)
    }

    /// Holds Activity Monitor's samples of `pid` to the peak over `window`, the trace nanoseconds from the
    /// launch through recovery.
    mutating func crossCheck(_ samples: [FootprintSample], window: ClosedRange<Int64>, pid: Int32) {
        let inWindow = samples.filter { window.contains($0.start) }
        self.samples = inWindow
        // A sample covers its start through its start plus its duration, or the end of time when that
        // overflows; samples that meet or overlap merge, and leave no gap.
        var gaps: [SampleGap] = []
        var covered: Int64?
        for sample in inWindow.sorted(by: { $0.start < $1.start }) {
            let end = sample.start.addingReportingOverflow(sample.duration)
            let reach = end.overflow ? Int64.max : end.partialValue
            if let covered, sample.start > covered {
                gaps.append(SampleGap(start: covered, end: sample.start))
            }
            covered = max(covered ?? reach, reach)
        }
        self.gaps = gaps
        if inWindow.isEmpty {
            limitations.append(.noTackRows(table: "activity-monitor-process-live", pid: pid))
        }
        if let peakBytes, let sampled = inWindow.map(\.bytes).max(), sampled > peakBytes {
            limitations.append(.peakInconsistent(sampled: sampled, peak: peakBytes))
        }
    }
}
