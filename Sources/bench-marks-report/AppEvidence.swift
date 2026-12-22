import Foundation
import TackBench
import TackCore
import TackViewer

/// The policy a run's window 1 was launched to play, as the runner names it.
enum RunPolicy: String, CaseIterable, Sendable {
    case control, full, coarse

    /// What the bench log records for it.
    var logged: MarkPolicy {
        switch self {
        case .control: .controlFull
        case .full: .full
        case .coarse: .coarse
        }
    }
}

/// Where the fixture's marks lie, from `tack list` of the board with marks: a point of each mark's own
/// ink in scene coordinates, a note's anchor, a stroke's start, a pen's first point. A mark on a panel
/// is placed from the panel's image frame, scale 1.
struct FixtureInk: Sendable {
    let revision: UInt64
    let points: [SceneBox]

    private struct Listing: Decodable {
        struct Rect: Decodable {
            let x: Double
            let y: Double
        }

        struct Panel: Decodable {
            let id: String
            let imageFrame: Rect
        }

        struct Round: Decodable {
            let panels: [Panel]
        }

        struct Mark: Decodable {
            let on: String?
            let at: [Double]?
            let from: [Double]?
            let points: [[Double]]?
        }

        let revision: UInt64
        let rounds: [Round]
        let marks: [Mark]
    }

    /// nil when `data` is not a listing with marks each of which has a point and a known panel.
    init?(_ data: Data) {
        guard let listing = try? JSONDecoder().decode(Listing.self, from: data), !listing.marks.isEmpty else { return nil }
        let frames = Dictionary(
            listing.rounds.flatMap(\.panels).map { ($0.id, $0.imageFrame) }, uniquingKeysWith: { first, _ in first })
        var points: [SceneBox] = []
        for mark in listing.marks {
            guard let point = mark.at ?? mark.from ?? mark.points?.first, point.count == 2 else { return nil }
            var (x, y) = (point[0], point[1])
            if let panel = mark.on {
                guard let frame = frames[panel] else { return nil }
                x += frame.x
                y += frame.y
            }
            points.append(SceneBox(minX: x, minY: y, maxX: x, maxY: y))
        }
        revision = listing.revision
        self.points = points
    }

    /// Whether `box` holds one of the points, edges included.
    func shows(in box: SceneBox) -> Bool {
        points.contains { box.contains($0) }
    }
}

/// What the bench log proves of the run on the app's side: its deadlines, its marks and its holds,
/// judged by the production rules bench-report uses.
struct AppEvidence: Sendable {
    var late: Int?
    var lateUpdates: [Int] = []
    var holes: Int?
    var holeUpdates: [Int] = []
    var coarseUsed: Int?
    var updatesInMotion: Int?
    var inkUpdates: Int?
    var holds: [MarkHold] = []
    /// The latest known time any hold took to show full marks; nil when one never did, one's time is
    /// not known, or there are no holds.
    var worstRecoveryMicroseconds: Int?
    /// Failures the frames prove, as bench-report prints them, kept even when the run cannot count.
    var provenMisses: [String] = []
    var misses: [ThresholdMiss] = []
    var limitations: [Limitation] = []

    init(log: BenchLog, base: String, policy: RunPolicy, failed: String?, ink: FixtureInk?, workload: String) {
        // bench-report's own fault names the log's first structural fault, the window included, so it comes first.
        let fault = log.markedLogFault()
        if let fault {
            limitations.append(.markedLog(fault: fault.description))
        }
        guard log.scenario == base, log.markPolicy == policy.logged else {
            limitations.append(.policyMismatch(
                expected: "\(base) \(policy.logged.rawValue)",
                actual: "\(log.scenario) \(log.markPolicy?.rawValue ?? "none")"))
            return
        }
        guard log.measuredWindow == 1 else {
            limitations.append(.measuredWindow(actual: log.measuredWindow))
            return
        }
        guard log.path != nil else {
            limitations.append(.missingBenchEvidence(field: "path"))
            return
        }
        if let failed {
            // The marker holds the app's process ID, then why.
            limitations.append(.benchFailed(reason: failed.split(separator: "\n").dropFirst().joined(separator: " ")))
        }
        if !log.voidReasons().isEmpty {
            limitations.append(.void)
        }
        if !log.shortfalls().isEmpty {
            limitations.append(.incomplete)
        }
        if let unpresented = log.unpresented().first {
            limitations.append(.missingBenchEvidence(field: "presentedTime of update \(unpresented.update)"))
        }
        let deadlines = Deadlines(log)
        late = deadlines.missed.count
        lateUpdates = deadlines.missed.map(\.update)
        if deadlines.missed.count > 0 {
            misses.append(ThresholdMiss(metric: "late", observed: counted(deadlines.missed.count, "update"), limit: "0 updates"))
        }
        if let fault {
            judgeRejected(log, fault: fault)
        } else if policy == .control {
            judgeControl(log)
        } else {
            judgeMarks(log, coarse: policy == .coarse, ink: ink, workload: workload)
        }
    }

    /// A log the report rejects: only the failures its frames prove stand.
    private mutating func judgeRejected(_ log: BenchLog, fault: MarkedLogFault) {
        let marks = log.provenMarkMisses()
        provenMisses += marks.map { "marks: update \($0.update) \($0.reason)" }
        let holds = log.provenHoldMisses(before: fault.update)
        provenMisses += holds.map { "recovery: hold at update \($0.update): \(Self.describe($0.outcome))" }
        if !marks.isEmpty {
            misses.append(ThresholdMiss(metric: "holes", observed: counted(marks.count, "update"), limit: "0 updates"))
        }
        if let worst = RecoveryVerdict.worstObserved(holds) {
            misses.append(ThresholdMiss(metric: "recovery", observed: worst, limit: Self.limit))
        }
    }

    /// A control: a full run on a board without marks, which measures none.
    private mutating func judgeControl(_ log: BenchLog) {
        guard log.markEvidence() == .control else {
            limitations.append(.missingBenchEvidence(field: "marks: unmarked control"))
            return
        }
        guard log.markRecovery == .unmarked else {
            limitations.append(.missingBenchEvidence(field: "markRecovery unmarked"))
            return
        }
    }

    /// A run with marks: bench-report's marks and recovery verdicts, from the same evidence and bar.
    private mutating func judgeMarks(_ log: BenchLog, coarse: Bool, ink: FixtureInk?, workload: String) {
        let bar = log.markVerdictBar()
        guard case .marked(let judged)? = log.markEvidence() else {
            limitations.append(.missingBenchEvidence(field: "marks of a run with marks"))
            return
        }
        holes = judged.misses.count
        holeUpdates = judged.misses.map(\.update)
        provenMisses += judged.misses.map { "marks: update \($0.update) \($0.reason)" }
        updatesInMotion = judged.updatesInMotion
        if coarse {
            coarseUsed = judged.coarseUpdates
        }
        if !judged.misses.isEmpty {
            misses.append(ThresholdMiss(metric: "holes", observed: counted(judged.misses.count, "update"), limit: "0 updates"))
        }
        if let missing = judged.missing {
            limitations.append(.missingBenchEvidence(field: missing))
        } else if let bar {
            limitations.append(.notJudged(verdict: "marks not judged: \(bar)"))
        } else if judged.updatesInMotion == judged.updatesOffBoard {
            limitations.append(.notJudged(verdict: "marks not judged: no update in motion showed the board"))
        } else if coarse && judged.coarseUpdates == 0 {
            limitations.append(.notJudged(verdict: "marks not judged: a coarse run that never drew coarse tiles in motion"))
        }
        if let ink, let board = log.markedBoard {
            let updates = log.pathFrames.filter { $0.moving == true && board.inView(of: $0).map(ink.shows) == true }
            inkUpdates = updates.count
            if ink.revision != board.revision || updates.isEmpty {
                limitations.append(.inkUnseen(workload: workload))
            }
        } else {
            limitations.append(.missingWorkload(workload: workload))
        }
        judgeHolds(log.markHolds() ?? [], bar: bar)
    }

    private mutating func judgeHolds(_ holds: [MarkHold], bar: String?) {
        self.holds = holds
        let verdict = RecoveryVerdict(holds: holds, bar: bar)
        provenMisses += verdict.provenMisses
        if let miss = verdict.miss {
            misses.append(miss)
        }
        limitations += verdict.limitations
        worstRecoveryMicroseconds = verdict.worstMicroseconds
    }

    static let limit = String(format: "%.0f ms", BenchLog.markRecoveryLimit * 1000)

    static func describe(_ outcome: MarkHold.Outcome) -> String {
        let after = { (microseconds: Int) in String(format: "%.3f ms", Double(microseconds) / 1000) }
        return switch outcome {
        case .recovered(let microseconds): "full marks after \(after(microseconds))"
        case .missed(let firstFull?): "no full marks within \(limit), first after \(after(firstFull))"
        case .missed(nil): "no full marks within \(limit), nor after"
        case .missedUnknownTime: "no full marks within \(limit), first full time unknown"
        case .unknown(let fact): "not known: \(fact)"
        }
    }
}

/// What a run's holds prove of its recovery, by bench-report's rules: the misses they prove, the
/// threshold miss those make, why recovery is not judged, and the latest known time a hold took.
struct RecoveryVerdict {
    var provenMisses: [String] = []
    var miss: ThresholdMiss?
    var limitations: [Limitation] = []
    /// nil when a hold never showed full marks, one's time is not known, or there are no holds.
    var worstMicroseconds: Int?

    init(holds: [MarkHold], bar: String?) {
        guard !holds.isEmpty else {
            limitations.append(.notJudged(verdict: "recovery not judged: no hold of \(AppEvidence.limit)"))
            return
        }
        let missed = holds.filter {
            switch $0.outcome {
            case .missed, .missedUnknownTime: true
            case .recovered, .unknown: false
            }
        }
        provenMisses = missed.map { "recovery: hold at update \($0.update): \(AppEvidence.describe($0.outcome))" }
        let never = holds.contains { $0.outcome == .missed(firstFull: nil) }
        let unknown = holds.contains {
            switch $0.outcome {
            case .unknown, .missedUnknownTime: true
            case .recovered, .missed: false
            }
        }
        if let observed = Self.worstObserved(missed) {
            miss = ThresholdMiss(metric: "recovery", observed: observed, limit: AppEvidence.limit)
        }
        // A hold whose outcome is not known leaves recovery not judged, whatever the other holds prove.
        if case .unknown(let fact)? = holds.lazy.map(\.outcome).first(where: { if case .unknown = $0 { true } else { false } }) {
            limitations.append(.notJudged(verdict: "recovery not judged: \(fact)"))
        } else if missed.isEmpty, let bar {
            limitations.append(.notJudged(verdict: "recovery not judged: \(bar)"))
        }
        if !never && !unknown {
            worstMicroseconds = holds.compactMap { hold -> Int? in
                switch hold.outcome {
                case .recovered(let microseconds): microseconds
                case .missed(let firstFull): firstFull
                case .missedUnknownTime, .unknown: nil
                }
            }.max()
        }
    }

    /// How the worst of the missed holds observes the limit: never, before a miss whose first full time is
    /// not known, before the longest known time; nil without a missed hold.
    static func worstObserved(_ missed: [MarkHold]) -> String? {
        guard !missed.isEmpty else { return nil }
        if missed.contains(where: { $0.outcome == .missed(firstFull: nil) }) { return "never" }
        if missed.contains(where: { $0.outcome == .missedUnknownTime }) { return "unknown" }
        let longest = missed.compactMap { hold -> Int? in
            if case .missed(let firstFull?) = hold.outcome { firstFull } else { nil }
        }.max()
        return longest.map { String(format: "%.3f ms", Double($0) / 1000) }
    }
}
