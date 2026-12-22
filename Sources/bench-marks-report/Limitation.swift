/// A threshold the run's evidence proves it failed: `metric` observed at `observed` against `limit`, each
/// with its unit. Not an error to retry: the run measured it.
struct ThresholdMiss: Hashable, Sendable, CustomStringConvertible {
    let metric: String
    let observed: String
    let limit: String

    var description: String {
        "\(metric) observed \(observed) limit \(limit)"
    }
}

/// `count` and its noun, `plural` unless `count` is 1: a ThresholdMiss's value with its unit.
func counted(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(count) \(count == 1 ? singular : plural ?? singular + "s")"
}

/// Why a run's evidence cannot settle its gate. One the analyzer cannot read past, a file, an export's
/// structure or a value it cannot parse, makes the run's status ERROR; evidence it reads that does not
/// prove what the gate needs makes it INVALID. `description` is the cause the runner archives.
enum Limitation: Error, Hashable, Sendable, CustomStringConvertible {
    case cannotRead(file: String)
    case invalidXML(file: String)
    case missingRun(file: String)
    case missingTable(table: String)
    case nodeOutsideRun(table: String, file: String)
    case outsideNode(file: String)
    case missingColumn(table: String, column: String)
    case duplicateColumn(table: String, column: String)
    case invalidRow(table: String, row: Int)
    case duplicateID(id: String, file: String)
    case unresolvedRef(id: String, file: String)
    case incompatibleRef(id: String, file: String)
    case invalidValue(table: String, column: String, row: Int)
    case missingValue(table: String, column: String, row: Int)
    case noTackRows(table: String, pid: Int32)
    case missingSignpost(name: String)
    case ambiguousSignpost(name: String)
    case signpostOrder
    case invalidBenchLog(file: String)
    case benchLogRange(field: String)
    case contextMismatch(field: String, value: String)
    case missingBenchEvidence(field: String)
    case policyMismatch(expected: String, actual: String)
    case measuredWindow(actual: Int)
    case missingWorkload(workload: String)
    case inkUnseen(workload: String)
    case clockRows(count: Int)
    case clockAnchor
    case cadence
    case peakUnverified
    case peakAmbiguous(lines: Int)
    case peakInconsistent(sampled: Int64, peak: Int64)
    case sampleWindowUnplaced
    case tileGeometryMismatch(field: String)
    case samplesEndEarly(pid: Int32, end: Int64, through: Int64)
    case markedLog(fault: String)
    case benchFailed(reason: String)
    case void
    case incomplete
    case notJudged(verdict: String)
    case reportLacks(line: String)
    case reportHas(line: String)

    /// Whether the analyzer could not read the evidence at all, rather than read evidence that falls short.
    var isError: Bool {
        switch self {
        case .cannotRead, .invalidXML, .missingRun, .missingTable, .nodeOutsideRun, .outsideNode, .missingColumn, .duplicateColumn, .invalidRow, .duplicateID,
            .unresolvedRef, .incompatibleRef, .invalidValue:
            true
        case .missingValue, .noTackRows, .missingSignpost, .ambiguousSignpost, .signpostOrder, .invalidBenchLog, .benchLogRange, .contextMismatch, .missingBenchEvidence,
            .policyMismatch, .measuredWindow, .missingWorkload, .inkUnseen, .clockRows, .clockAnchor, .cadence, .peakUnverified,
            .peakAmbiguous, .peakInconsistent, .sampleWindowUnplaced, .samplesEndEarly, .tileGeometryMismatch, .markedLog, .benchFailed, .void, .incomplete, .notJudged, .reportLacks, .reportHas:
            false
        }
    }

    var description: String {
        switch self {
        case .cannotRead(let file): "cannot read \(file)"
        case .invalidXML(let file): "invalid XML \(file)"
        case .missingRun(let file): "missing run 1 in \(file)"
        case .missingTable(let table): "missing table \(table)"
        case .nodeOutsideRun(let table, let file): "\(file) holds a node outside run 1's \(table) tables"
        case .outsideNode(let file): "\(file) holds a schema or row outside an exported node"
        case .missingColumn(let table, let column): "missing column \(table).\(column)"
        case .duplicateColumn(let table, let column): "duplicate column \(table).\(column)"
        case .invalidRow(let table, let row): "invalid row \(table) row \(row)"
        case .duplicateID(let id, let file): "duplicate id \(id) in \(file)"
        case .unresolvedRef(let id, let file): "unresolved ref \(id) in \(file)"
        case .incompatibleRef(let id, let file): "incompatible ref \(id) in \(file)"
        case .invalidValue(let table, let column, let row): "invalid value \(table).\(column) row \(row)"
        case .missingValue(let table, let column, let row): "missing value \(table).\(column) row \(row)"
        case .noTackRows(let table, let pid): "no Tack rows \(table) pid \(pid)"
        case .missingSignpost(let name): "missing signpost \(name)"
        case .ambiguousSignpost(let name): "ambiguous signpost \(name)"
        case .signpostOrder: "signposts out of order: bench armed, path start, path end"
        case .invalidBenchLog(let file): "invalid bench log \(file)"
        case .benchLogRange(let field): "bench log value out of range: \(field)"
        case .contextMismatch(let field, let value): "context.json \(field) \(value) does not match this run"
        case .missingBenchEvidence(let field): "missing bench evidence \(field)"
        case .policyMismatch(let expected, let actual): "policy mismatch expected \(expected) got \(actual)"
        case .measuredWindow(let actual): "measured window expected 1 got \(actual)"
        case .missingWorkload(let workload): "missing workload \(workload)"
        case .inkUnseen(let workload): "motion shows no mark of workload \(workload)"
        case .clockRows(let count): "clock alignment unverified: time-info has \(count) rows"
        case .clockAnchor: "clock alignment unverified: absolute presentations cannot be placed on trace-relative refreshes"
        case .cadence: "display cadence unverified: built-in 120 Hz motion intervals unavailable"
        case .peakUnverified: "process peak unverified: footprint printed no phys_footprint_peak"
        case .peakAmbiguous(let lines): "process peak ambiguous: footprint printed \(lines) phys_footprint_peak lines"
        case .peakInconsistent(let sampled, let peak):
            "process peak inconsistent: sampled maximum \(sampled) B exceeds phys_footprint_peak \(peak) B"
        case .tileGeometryMismatch(let field): "tileGeometry \(field) does not match this launch's measurement"
        case .sampleWindowUnplaced:
            "memory cross-check unplaced: the trace's clock cannot order the launch before window 1's last frame"
        case .samplesEndEarly(let pid, let end, let through):
            "memory cross-check incomplete: samples of pid \(pid) end at \(end) ns, before \(through) ns"
        case .markedLog(let fault): "bench-report: invalid marked log: \(fault)"
        case .benchFailed(let reason): "bench failed: \(reason)"
        case .void: "bench-report: VOID"
        case .incomplete: "bench-report: INCOMPLETE"
        case .notJudged(let verdict): verdict
        case .reportLacks(let line): "report.txt lacks \"\(line)\""
        case .reportHas(let line): "report.txt has \"\(line)\", which the log does not give"
        }
    }
}
