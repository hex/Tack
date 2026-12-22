import Foundation
import TackBench

// bench-report [--opened <time>[,<time>...]] <bench-log.json>
//
// Reads a log bench mode wrote and prints the bar for frame timing, the measured window's updates in
// the path that missed the app's own deadlines; beside it, as readings of the Mac that nothing judges,
// its frames on screen, the long ones with what their frame did, and the self-test's skips, none of
// them for a path in which the window resized; the time
// to sharp after each stop, memory beside the budget, and, given the wall-clock times (seconds since
// 1970) `tack open` ran for windows 1, 2 and so on, each window's cold open; and what macOS
// reported about the windows and the app: covered, visible, on which screen, active.

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("bench-report: \(message)\n".utf8))
    exit(status)
}

func milliseconds(_ seconds: Double) -> String {
    String(format: "%.2f ms", seconds * 1000)
}

func seconds(_ seconds: Double) -> String {
    String(format: "%+.3f s", seconds)
}

func megabytes(_ bytes: Int) -> String {
    String(format: "%.0f MB", Double(bytes) / 1_000_000)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var openedAt: [Double] = []
if arguments.first == "--opened" {
    guard arguments.count == 3 else { fail("usage: bench-report [--opened <time>[,<time>...]] <bench-log.json>", status: 2) }
    openedAt = arguments[1].split(separator: ",", omittingEmptySubsequences: false).map { field in
        guard let time = Double(field), time.isFinite else {
            fail("--opened takes finite wall-clock seconds, got \"\(field)\"", status: 2)
        }
        return time
    }
    arguments.removeFirst(2)
}
guard arguments.count == 1 else { fail("usage: bench-report [--opened <time>[,<time>...]] <bench-log.json>", status: 2) }

let log: BenchLog
do {
    log = try JSONDecoder().decode(BenchLog.self, from: Data(contentsOf: URL(filePath: arguments[0])))
} catch {
    fail("could not read the bench log \(arguments[0]): \(error)", status: 1)
}
guard let path = log.path else {
    for event in log.events {
        print("event at media time \(String(format: "%.3f", event.time)): \(event.window.map { "window \($0)" } ?? "app") \(event.kind.rawValue)")
    }
    fail("the \(log.scenario) log has no path: it never started", status: 1)
}

// The log of a run with marks that lacks a fact such a run always writes, or whose facts cannot all
// be true, gets no verdict on its marks: one line names the first such field, the failures its frames
// still prove print, and after the rest of what the log measured the report exits with status 1.
let fault = log.markedLogFault()
if let fault {
    FileHandle.standardError.write(Data("bench-report: invalid marked log: \(fault)\n".utf8))
}

let voidReasons = log.voidReasons()
for reason in voidReasons {
    let owner = reason.window.map { "window \($0)" } ?? "app"
    print("VOID: \(owner) \(reason.kind.rawValue) \(seconds(reason.time - path.start)) from path start")
}
let shortfalls = log.shortfalls()
for shortfall in shortfalls {
    print("INCOMPLETE: \(shortfall)")
}
// `<log>.failed` beside a log with a path: the run found after its path started that it cannot count.
let failedMarker = arguments[0] + ".failed"
let invalidation: String?
if FileManager.default.fileExists(atPath: failedMarker) {
    do {
        invalidation = try String(contentsOfFile: failedMarker, encoding: .utf8)
    } catch {
        fail("could not read \(failedMarker): \(error)", status: 1)
    }
} else {
    invalidation = nil
}
if let fault {
    for line in provenFailureLines(of: log, beside: fault, failedMarker: invalidation == nil ? nil : failedMarker) {
        print(line)
    }
} else {
    // Whether the run's marks can pass is settled before either verdict prints.
    let markBar = log.markVerdictBar()
    if let evidence = log.markEvidence() {
        for line in markLines(evidence, of: log, bar: markBar, failedMarker: invalidation == nil ? nil : failedMarker) {
            print(line)
        }
    }
    if let holds = log.markHolds() {
        for line in recoveryLines(holds, bar: markBar, failedMarker: invalidation == nil ? nil : failedMarker) {
            print(line)
        }
    }
    if log.markRecovery == .timeout {
        print("mark tail timeout")
    }
}
if let invalidation {
    // The marker holds the app's process id, then why.
    let reason = invalidation.split(separator: "\n").dropFirst().joined(separator: " ")
    fail("the run wrote \(failedMarker), so it does not count: \(reason)", status: 1)
}
let unpresented = log.unpresented()
for frame in unpresented {
    print(
        "update \(frame.update) of window \(frame.window) has no presentedTime: its presented handler had not run "
            + "when the log was written")
}
if !unpresented.isEmpty {
    fail("\(unpresented.count) frames of the path have no presentedTime, so the frames cannot be counted", status: 1)
}
let count = FrameCount(log)
let deadlines = Deadlines(log)
let inPath = log.pathFrames
print("scenario \(log.scenario), window \(log.measuredWindow), path \(String(format: "%.3f", path.end - path.start)) s")
let skipList = deadlines.skips.map(String.init).joined(separator: ", ")
let verdict = switch (log.scenario == "selftest", deadlines.passes) {
case _ where !voidReasons.isEmpty || !shortfalls.isEmpty: "not judged, the run does not count"
case (true, true): "passes: the self-test's skip alone is late, so the check catches a miss"
case (true, false): "FAILS: the self-test's skip (\(skipList.isEmpty ? "none in the path" : skipList)) must be the only late update"
case (false, true): "passes"
case (false, false): "FAILS"
}
print("late \(deadlines.missed.count) of \(deadlines.updates) updates, against the app's own deadlines: frame timing \(verdict)")
for missed in deadlines.missed {
    let skip = deadlines.skips.contains(missed.update) ? " (the self-test's skip)" : ""
    print("  late: update \(missed.update) \(missed.misses.map(describe).joined(separator: ", "))\(skip)")
}
if log.resizesWindow {
    print(
        "on screen: not counted, the window resized in the path. Metal gives a frame drawn while its window "
            + "resizes no presentation time (presentedTime 0), though the board keeps redrawing on screen, so there "
            + "are no frames shown, dropped or long, no longest frame and no median to read")
} else {
    print(
        "on screen, readings of this Mac that nothing judges: frames shown \(count.framesShown), "
            + "dropped \(count.dropped.count), long over \(milliseconds(FrameCount.longestFrame)) \(count.long.count)")
    print("longest frame \(count.longestInterval.map(milliseconds) ?? "none")")
    print("median frame on screen \(count.medianInterval.map(milliseconds) ?? "none"), the app's cadence, not the display's refresh rate")
    for long in count.long {
        guard let frame = inPath.first(where: { $0.update == long.update }) else {
            preconditionFailure("a long frame is a frame of the path")
        }
        let gpu = frame.gpuTime.map(milliseconds)
        print(
            "  long: update \(long.update) shown after \(milliseconds(long.interval)); its encode "
                + "\(milliseconds(frame.encodeEnd - frame.encodeStart)), GPU \(gpu ?? "unknown"), "
                + "\(frame.uploads) uploads (\(megabytes(frame.uploadBytes))), \(frame.visible) panels in view; "
                + "cause \(long.causes.isEmpty ? "unknown" : long.causes.map(describe).joined(separator: ", "))")
    }
    for skip in log.skipped where skip.window == log.measuredWindow {
        let shown = count.skipsShown.contains(skip.update) ? "a long frame" : "no long frame"
        print("self-test skip at update \(skip.update), \(seconds(skip.presentation - path.start)) into the path: on screen \(shown)")
    }
}
let encodes = inPath.map { $0.encodeEnd - $0.encodeStart }
let gpu = log.gpuMaximum()
print(
    "encode max \(encodes.max().map(milliseconds) ?? "none"), "
        + "GPU max \(gpu.time.map(milliseconds) ?? "none") over \(gpu.frames) of \(gpu.of) frames"
        + (gpu.neverCompleted > 0 ? "; \(gpu.neverCompleted) never completed before the log was written" : "")
        + (gpu.zeroTimestamps > 0 ? "; \(gpu.zeroTimestamps) completed with zero GPU timestamps" : ""))
if log.resizesWindow {
    print("stops not found: they are found from frames with a presentation time, and the window resized in the path")
} else {
    let stops = log.stops()
    let worst = stops.map { $0.toSharp ?? .infinity }.max()
    print("stops \(stops.count), worst time to sharp \(worst.map { $0.isFinite ? milliseconds($0) : "never" } ?? "no stop")")
}
print(
    "Metal allocated (currentAllocatedSize) at path start \(log.allocatedAtPathStart.map(megabytes) ?? "unknown"), "
        + "peak in path \(inPath.map(\.allocated).max().map(megabytes) ?? "none")")
if let budget = log.budget {
    print(
        "memory budget \(megabytes(budget.total)), the bar for the process's peak footprint: "
            + "\(budget.windows.count) windows, "
            + budget.windows.map { "\($0.width) x \($0.height) px" }.joined(separator: ", "))
    print(
        "  base \(megabytes(MemoryBudget.base)) (measured), Metal driver \(megabytes(MemoryBudget.driver)) (measured), "
            + "panel memory \(megabytes(budget.panelMemory)) (\(budget.panels) x \(MemoryBudget.perPanel) B), "
            + "thumbnails \(megabytes(budget.thumbnails)) "
            + "(\(budget.panels) x \(budget.thumbnail) B), labels \(megabytes(budget.labels)) "
            + "(\(budget.panels) x \(MemoryBudget.label) B), drawables \(megabytes(budget.drawables)) "
            + "(\(MemoryBudget.drawablesPerWindow) x each window's: \(budget.windows.map { "\($0.drawable)" }.joined(separator: ", ")) B), pool \(megabytes(budget.pool)) "
            + "(\(budget.levels) levels x \(budget.levelTexture + budget.levelStaging) B), decodes \(megabytes(budget.decodes)) "
            + "(\(budget.decodeThreads) threads x \(budget.levelStaging) B)")
} else {
    print("memory budget unknown: the log has none")
}
for event in log.events where event.kind != .windowResized {
    let owner = event.window.map { "window \($0)" } ?? "app"
    let detail = event.detail.isEmpty ? "" : ": \(event.detail)"
    print("event \(seconds(event.time - path.start)) from path start: \(owner) \(event.kind.rawValue)\(detail)")
}
// A window resized by the path changes size every frame: one line for all of a window's resizes.
let resizes = Dictionary(grouping: log.events.filter { $0.kind == .windowResized }, by: \.window)
for (window, events) in resizes.sorted(by: { ($0.key ?? 0) < ($1.key ?? 0) }) {
    guard let first = events.first, let last = events.last else { preconditionFailure("a group has an event") }
    print(
        "events \(seconds(first.time - path.start)) to \(seconds(last.time - path.start)) from path start: "
            + "\(window.map { "window \($0)" } ?? "app") windowResized \(events.count) times, "
            + "\(first.detail) to \(last.detail)")
}
for (index, opened) in openedAt.enumerated() {
    let window = index + 1
    let open = log.openBreakdown(window: window, openedAt: opened)
    let shown = { (time: Double?) in time.map(milliseconds) ?? "never" }
    print(
        "window \(window) cold open \(shown(open.allDrawn)): first frame \(shown(open.firstFrame)), "
            + "last image made \(shown(open.lastImage)), last label made \(shown(open.lastLabel))")
}
/// `count` and `noun`, plural unless `count` is 1.
func counted(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}

// Each window's thumbnails, counted by image and read from their files or decoded, its reads that
// waited for a slot and the slots it held when the log was written; also for a window that made none.
/// Where `made`, one window's thumbnails, came from, after the count of times they were made: by image,
/// an image made more than once, its pixels dropped and made again, counting once.
func sources(of made: [MadeTexture]) -> String {
    guard !made.isEmpty else { return "" }
    guard made.allSatisfy({ $0.source != nil }) else { return ": sources not logged" }
    guard made.allSatisfy({ $0.image != nil }) else {
        return ", images not logged: \(counted(made.count { $0.source == .file }, "time")) read from their files, "
            + "\(counted(made.count { $0.source == .decoded }, "time")) decoded"
    }
    let images = { (source: MadeTexture.Source?) in Set(made.filter { source == nil || $0.source == source }.compactMap(\.image)).count }
    return ", \(counted(images(nil), "image")): \(images(.file)) read from their files, \(images(.decoded)) decoded"
}

let thumbnails = Dictionary(grouping: log.made.filter { $0.kind == .image }, by: \.window)
let thumbnailWindows = Set(log.made.map(\.window)).union(log.windowsAtPathStart)
    .union(log.readsWaited.map { Array($0.keys) } ?? []).union(log.readSlotsHeld.map { Array($0.keys) } ?? [])
for window in thumbnailWindows.sorted() {
    let made = thumbnails[window] ?? []
    let waited = log.readsWaited?[window].map { "\($0) reads waited for a slot" } ?? "reads that waited for a slot not logged"
    let held = log.readSlotsHeld?[window].map { "slots held when the log was written: \($0)" } ?? "slots held not logged"
    print("window \(window) thumbnails made \(counted(made.count, "time"))\(sources(of: made)); \(waited); \(held)")
}
if fault != nil {
    exit(1)
}

/// What bench-report prints of a b or c log's marks: the scenario and policy, the board they played
/// over, each update in motion whose marks failed, the first fact the log lacks, how often a coarse
/// run drew coarse tiles in motion, and a verdict, which a log from before marks were measured and a
/// control have none of. `bar` is why the run's marks cannot pass whatever its frames drew, nil when
/// they can: with it, updates that fail still fail, and nothing passes. `failedMarker` names the
/// `<log>.failed` the run wrote; nil when it wrote none.
func markLines(_ evidence: MarkEvidence, of log: BenchLog, bar: String?, failedMarker: String?) -> [String] {
    var lines = ["marks: scenario \(log.scenario), policy \(log.markPolicy?.rawValue ?? "not logged")"]
    if let board = log.markedBoard {
        lines.append(
            "marks: board \(board.bounds) at revision \(board.revision) in a view "
                + "\(reportNumber(board.deviceWidth)) x \(reportNumber(board.deviceHeight)) device pixels")
    }
    let verdict: String
    switch evidence {
    case .notLogged:
        return lines + ["marks: mark evidence not logged"]
    case .control:
        return lines + ["marks: unmarked control"]
    case .incomplete(let missing):
        lines.append("marks: mark evidence incomplete: \(missing)")
        verdict = "marks not judged"
    case .marked(let judged):
        lines += judged.misses.map { "marks: update \($0.update) \($0.reason)" }
        if let missing = judged.missing {
            lines.append("marks: mark evidence incomplete: \(missing)")
        }
        let coarse = judged.policy == .coarse
        if coarse {
            lines.append("marks: coarse tiles drawn in \(judged.coarseUpdates) of \(judged.updatesInMotion) updates in motion")
        }
        verdict = if !judged.misses.isEmpty {
            "marks FAIL"
        } else if judged.missing != nil {
            "marks not judged"
        } else if let bar {
            "marks not judged: \(bar)"
        } else if judged.updatesInMotion == judged.updatesOffBoard {
            "marks not judged: no update in motion showed the board"
        } else if coarse && judged.coarseUpdates == 0 {
            "marks not judged: a coarse run that never drew coarse tiles in motion"
        } else {
            "marks pass"
        }
    }
    return lines + [failedMarker.map { "marks not judged, the run wrote \($0)" } ?? verdict]
}

/// What bench-report prints of the marks of a log it rejects for `fault`: each update in motion its
/// frames prove failed, then that verdict, and each hold its frames before the fault prove missed, then
/// that verdict; nothing of either they prove none of. `failedMarker` names the `<log>.failed` the run
/// wrote; nil when it wrote none.
func provenFailureLines(of log: BenchLog, beside fault: MarkedLogFault, failedMarker: String?) -> [String] {
    var lines: [String] = []
    let misses = log.provenMarkMisses()
    if !misses.isEmpty {
        lines += misses.map { "marks: update \($0.update) \($0.reason)" }
        lines.append(failedMarker.map { "marks not judged, the run wrote \($0)" } ?? "marks FAIL")
    }
    let holds = log.provenHoldMisses(before: fault.update)
    if !holds.isEmpty {
        lines += holds.map(recoveryLine)
        lines.append(failedMarker.map { "recovery not judged, the run wrote \($0)" } ?? "recovery FAIL")
    }
    return lines
}

/// The line bench-report prints of one hold: where it started, and how it came to full marks.
func recoveryLine(_ hold: MarkHold) -> String {
    let limit = String(format: "%.0f ms", BenchLog.markRecoveryLimit * 1000)
    let after = { (microseconds: Int) in String(format: "%.3f ms", Double(microseconds) / 1000) }
    let outcome = switch hold.outcome {
    case .recovered(let microseconds): "full marks after \(after(microseconds))"
    case .missed(let firstFull?): "no full marks within \(limit), first after \(after(firstFull))"
    case .missed(nil): "no full marks within \(limit), nor after"
    case .missedUnknownTime: "no full marks within \(limit), first full time unknown"
    case .unknown(let fact): "not known: \(fact)"
    }
    return "recovery: hold at update \(hold.update), \(seconds(hold.start - path.start)) from path start: \(outcome)"
}

/// What bench-report prints of the holds of a run with marks: each with how long after its first frame
/// at rest a frame drew full marks, the worst of them, and a verdict. A hold that missed fails the run;
/// one not known, or no hold at all, leaves it not judged, as does `bar`, why the run's marks cannot
/// pass whatever its frames drew, nil when they can. `failedMarker` names the `<log>.failed` the run
/// wrote; nil when it wrote none.
func recoveryLines(_ holds: [MarkHold], bar: String?, failedMarker: String?) -> [String] {
    let limit = String(format: "%.0f ms", BenchLog.markRecoveryLimit * 1000)
    let after = { (microseconds: Int) in String(format: "%.3f ms", Double(microseconds) / 1000) }
    guard !holds.isEmpty else {
        return ["recovery: no hold of \(limit)", failedMarker.map { "recovery not judged, the run wrote \($0)" } ?? "recovery not judged"]
    }
    var lines = holds.map(recoveryLine)
    // A hold that never drew full marks is the worst; one not known has no time.
    let times = holds.compactMap { hold -> Int? in
        switch hold.outcome {
        case .recovered(let microseconds): microseconds
        case .missed(let firstFull): firstFull
        case .missedUnknownTime, .unknown: nil
        }
    }
    let never = holds.contains { $0.outcome == .missed(firstFull: nil) }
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
    // A hold whose time is not known may be the worst: no known time stands in for it.
    let worst = never ? "never" : unknown ? "not known" : times.max().map(after) ?? "not known"
    lines.append("recovery: worst \(worst) over \(counted(holds.count, "hold"))")
    let verdict = missed ? "recovery FAIL" : unknown || bar != nil ? "recovery not judged" : "recovery pass"
    return lines + [failedMarker.map { "recovery not judged, the run wrote \($0)" } ?? verdict]
}

func describe(_ miss: Deadlines.Miss) -> String {
    switch miss {
    case .notPresented: "presented nothing"
    case .presentAfterDeadline(let late): "present() returned \(milliseconds(late)) after its targetTimestamp"
    case .gpuAfterPresentation(let late): "GPU ended \(milliseconds(late)) after its targetPresentationTimestamp"
    case .mainThreadBusy(let busy):
        "came after a refresh the display link never offered, the main thread busy for \(milliseconds(busy)) across its deadline"
    }
}

func describe(_ cause: FrameCount.Cause) -> String {
    switch cause {
    case .dropped: "a drawable dropped before it"
    case .late: "shown after its moment"
    case .notOffered: "refreshes the display link never offered"
    case .skipped: "the self-test's skip"
    }
}
