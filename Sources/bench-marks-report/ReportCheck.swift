import Foundation
import TackBench

/// What bench-report's report of a log must show: the verdict lines it prints for that log by its own rules,
/// VOID and INCOMPLETE, the marks header and verdict, the recovery verdict, the tail timeout and the frame
/// timing line, then every line of the groups those verdicts close: the board, each update that failed,
/// missing evidence, the coarse tally, each hold, the worst hold, and each late update. A report.txt that
/// lacks one, or has one the log does not give, is not the log's report.
enum ReportCheck {
    /// The path of the marker a run wrote, as a verdict line names it once the folder bench-report read it
    /// from is left out.
    static let failedMarker = "frames.json.failed"

    /// The verdict lines of `log`'s report, in the order bench-report prints them; `failed`: the run wrote
    /// frames.json.failed beside it.
    static func verdictLines(of log: BenchLog, failed: Bool) -> [String] {
        guard let path = log.path else { return [] }
        let marksNotJudged = "marks not judged, the run wrote \(failedMarker)"
        let recoveryNotJudged = "recovery not judged, the run wrote \(failedMarker)"
        var lines = log.voidReasons().map { reason in
            let owner = reason.window.map { "window \($0)" } ?? "app"
            return "VOID: \(owner) \(reason.kind.rawValue) \(String(format: "%+.3f s", reason.time - path.start)) from path start"
        }
        let shortfalls = log.shortfalls()
        lines += shortfalls.map { "INCOMPLETE: \($0)" }
        if let fault = log.markedLogFault() {
            if !log.provenMarkMisses().isEmpty {
                lines.append(failed ? marksNotJudged : "marks FAIL")
            }
            if !log.provenHoldMisses(before: fault.update).isEmpty {
                lines.append(failed ? recoveryNotJudged : "recovery FAIL")
            }
        } else {
            let bar = log.markVerdictBar()
            if let evidence = log.markEvidence() {
                lines.append("marks: scenario \(log.scenario), policy \(log.markPolicy?.rawValue ?? "not logged")")
                switch evidence {
                case .notLogged:
                    lines.append("marks: mark evidence not logged")
                case .control:
                    lines.append("marks: unmarked control")
                case .incomplete:
                    lines.append(failed ? marksNotJudged : "marks not judged")
                case .marked(let judged):
                    let verdict = if !judged.misses.isEmpty {
                        "marks FAIL"
                    } else if judged.missing != nil {
                        "marks not judged"
                    } else if let bar {
                        "marks not judged: \(bar)"
                    } else if judged.updatesInMotion == judged.updatesOffBoard {
                        "marks not judged: no update in motion showed the board"
                    } else if judged.policy == .coarse && judged.coarseUpdates == 0 {
                        "marks not judged: a coarse run that never drew coarse tiles in motion"
                    } else {
                        "marks pass"
                    }
                    lines.append(failed ? marksNotJudged : verdict)
                }
            }
            if let holds = log.markHolds() {
                let missed = holds.contains {
                    switch $0.outcome {
                    case .missed, .missedUnknownTime: true
                    case .recovered, .unknown: false
                    }
                }
                let unknown = holds.contains {
                    switch $0.outcome {
                    case .unknown, .missedUnknownTime: true
                    case .recovered, .missed: false
                    }
                }
                let verdict = holds.isEmpty ? "recovery not judged"
                    : missed ? "recovery FAIL" : unknown || bar != nil ? "recovery not judged" : "recovery pass"
                lines.append(failed ? recoveryNotJudged : verdict)
            }
            if log.markRecovery == .timeout {
                lines.append("mark tail timeout")
            }
        }
        // A marker or a frame without its presentedTime stops the report before frame timing.
        guard !failed, log.unpresented().isEmpty else { return lines }
        let deadlines = Deadlines(log)
        let timing = if !log.voidReasons().isEmpty || !shortfalls.isEmpty {
            "not judged, the run does not count"
        } else if log.scenario == "selftest" {
            deadlines.passes
                ? "passes: the self-test's skip alone is late, so the check catches a miss"
                : "FAILS: the self-test's skip (\(deadlines.skips.isEmpty ? "none in the path" : deadlines.skips.map(String.init).joined(separator: ", "))) must be the only late update"
        } else {
            deadlines.passes ? "passes" : "FAILS"
        }
        lines.append("late \(deadlines.missed.count) of \(deadlines.updates) updates, against the app's own deadlines: frame timing \(timing)")
        return lines
    }

    /// Every line of `log`'s report in the groups `verdictLines` closes, in the order bench-report prints
    /// them; `failed`: the run wrote frames.json.failed beside it.
    static func groupLines(of log: BenchLog, failed: Bool) -> [String] {
        guard let path = log.path else { return [] }
        let marksNotJudged = "marks not judged, the run wrote \(failedMarker)"
        let recoveryNotJudged = "recovery not judged, the run wrote \(failedMarker)"
        let limit = String(format: "%.0f ms", BenchLog.markRecoveryLimit * 1000)
        let after = { (microseconds: Int) in String(format: "%.3f ms", Double(microseconds) / 1000) }
        func holdLine(_ hold: MarkHold) -> String {
            let outcome = switch hold.outcome {
            case .recovered(let microseconds): "full marks after \(after(microseconds))"
            case .missed(let firstFull?): "no full marks within \(limit), first after \(after(firstFull))"
            case .missed(nil): "no full marks within \(limit), nor after"
            case .missedUnknownTime: "no full marks within \(limit), first full time unknown"
            case .unknown(let fact): "not known: \(fact)"
            }
            return "recovery: hold at update \(hold.update), \(String(format: "%+.3f s", hold.start - path.start)) from path start: \(outcome)"
        }
        var lines = verdictLines(of: log, failed: failed).filter { $0.hasPrefix("VOID: ") || $0.hasPrefix("INCOMPLETE: ") }
        if let fault = log.markedLogFault() {
            let misses = log.provenMarkMisses()
            if !misses.isEmpty {
                lines += misses.map { "marks: update \($0.update) \($0.reason)" }
                lines.append(failed ? marksNotJudged : "marks FAIL")
            }
            let holds = log.provenHoldMisses(before: fault.update)
            if !holds.isEmpty {
                lines += holds.map(holdLine)
                lines.append(failed ? recoveryNotJudged : "recovery FAIL")
            }
        } else {
            let marks = verdictLines(of: log, failed: failed).filter { $0.hasPrefix("marks") }
            if let evidence = log.markEvidence() {
                lines.append(marks[0])
                if let board = log.markedBoard {
                    lines.append(
                        "marks: board \(board.bounds) at revision \(board.revision) in a view "
                            + "\(reportNumber(board.deviceWidth)) x \(reportNumber(board.deviceHeight)) device pixels")
                }
                switch evidence {
                case .notLogged, .control:
                    break
                case .incomplete(let missing):
                    lines.append("marks: mark evidence incomplete: \(missing)")
                case .marked(let judged):
                    lines += judged.misses.map { "marks: update \($0.update) \($0.reason)" }
                    if let missing = judged.missing {
                        lines.append("marks: mark evidence incomplete: \(missing)")
                    }
                    if judged.policy == .coarse {
                        lines.append("marks: coarse tiles drawn in \(judged.coarseUpdates) of \(judged.updatesInMotion) updates in motion")
                    }
                }
                lines.append(marks[1])
            }
            if let holds = log.markHolds() {
                let recovery = verdictLines(of: log, failed: failed).filter { $0.hasPrefix("recovery") }
                if holds.isEmpty {
                    lines.append("recovery: no hold of \(limit)")
                } else {
                    lines += holds.map(holdLine)
                    let times = holds.compactMap { hold -> Int? in
                        switch hold.outcome {
                        case .recovered(let microseconds): microseconds
                        case .missed(let firstFull): firstFull
                        case .missedUnknownTime, .unknown: nil
                        }
                    }
                    let never = holds.contains { $0.outcome == .missed(firstFull: nil) }
                    let unknown = holds.contains {
                        switch $0.outcome {
                        case .unknown, .missedUnknownTime: true
                        case .recovered, .missed: false
                        }
                    }
                    // A hold whose time is not known may be the worst: no known time stands in for it.
                    let worst = never ? "never" : unknown ? "not known" : times.max().map(after) ?? "not known"
                    lines.append("recovery: worst \(worst) over \(holds.count) hold\(holds.count == 1 ? "" : "s")")
                }
                lines.append(recovery[0])
            }
            if log.markRecovery == .timeout {
                lines.append("mark tail timeout")
            }
        }
        guard !failed, log.unpresented().isEmpty, let timing = verdictLines(of: log, failed: failed).last else { return lines }
        lines.append(timing)
        let deadlines = Deadlines(log)
        for missed in deadlines.missed {
            let skip = deadlines.skips.contains(missed.update) ? " (the self-test's skip)" : ""
            lines.append("  late: update \(missed.update) \(missed.misses.map(describe).joined(separator: ", "))\(skip)")
        }
        return lines
    }

    /// How bench-report names one way an update missed its deadline.
    static func describe(_ miss: Deadlines.Miss) -> String {
        let milliseconds = { (seconds: Double) in String(format: "%.2f ms", seconds * 1000) }
        return switch miss {
        case .notPresented: "presented nothing"
        case .presentAfterDeadline(let late): "present() returned \(milliseconds(late)) after its targetTimestamp"
        case .gpuAfterPresentation(let late): "GPU ended \(milliseconds(late)) after its targetPresentationTimestamp"
        case .mainThreadBusy(let busy):
            "came after a refresh the display link never offered, the main thread busy for \(milliseconds(busy)) across its deadline"
        }
    }

    /// Whether bench-report prints `line` in one of the groups `groupLines` gives.
    static func isGroupLine(_ line: String) -> Bool {
        ["VOID: ", "INCOMPLETE: ", "marks", "recovery", "mark tail timeout", "  late: update "].contains { line.hasPrefix($0) }
            || (line.hasPrefix("late ") && line.contains(" updates, against the app's own deadlines: frame timing "))
    }

    /// Whether bench-report prints `line` as one of the verdict lines `verdictLines` gives.
    static func isVerdict(_ line: String) -> Bool {
        let exact: Set = [
            "marks: unmarked control", "marks: mark evidence not logged", "marks pass", "marks FAIL", "recovery pass",
            "recovery FAIL", "mark tail timeout",
        ]
        return exact.contains(line) || line.hasPrefix("VOID: ") || line.hasPrefix("INCOMPLETE: ")
            || line.hasPrefix("marks: scenario ") || line.hasPrefix("marks not judged") || line.hasPrefix("recovery not judged")
            || (line.hasPrefix("late ") && line.contains(" updates, against the app's own deadlines: frame timing "))
    }

    /// `line` with the folder of a marker it names left out.
    static func normalized(_ line: String) -> String {
        for prefix in ["marks not judged, the run wrote ", "recovery not judged, the run wrote "]
        where line.hasPrefix(prefix) && line.hasSuffix("/" + failedMarker) {
            return prefix + failedMarker
        }
        return line
    }

    /// Each verdict line of the log that `report` lacks, in order, then each verdict line it has that the log
    /// does not give; when the verdict lines all match, the same of every line of their groups.
    static func mismatches(report: String, log: BenchLog, failed: Bool) -> [Limitation] {
        let lines = report.split(separator: "\n").map { normalized(String($0)) }
        let verdicts = difference(expected: verdictLines(of: log, failed: failed), printed: lines.filter(isVerdict))
        guard verdicts.isEmpty else { return verdicts }
        return difference(expected: groupLines(of: log, failed: failed), printed: lines.filter(isGroupLine))
    }

    /// Each of `expected` that `printed` lacks, in order, then each line `printed` has beyond them.
    private static func difference(expected: [String], printed: [String]) -> [Limitation] {
        var printed = printed
        var lacking: [Limitation] = []
        for line in expected {
            if let index = printed.firstIndex(of: line) {
                printed.remove(at: index)
            } else {
                lacking.append(.reportLacks(line: line))
            }
        }
        return lacking + printed.map { .reportHas(line: $0) }
    }
}
