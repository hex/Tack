import TackBench
import Testing

/// A frame of window 1 presented `presented` milliseconds after the clock's 1 s mark (never, when
/// `dropped`), drawn for that moment, every panel in view drawn. A frame `late` reached the screen that
/// many milliseconds after the moment it was drawn for.
private func frame(
    _ update: Int, presentedAt presented: Double, late: Double = 0, dropped: Bool = false, resumed: Bool = false,
    scale: Double = 1, visible: Int = 4, drawn: Int = 4, sharp: Int = 4, labels: (visible: Int, drawn: Int) = (4, 4)
) -> FrameRecord {
    let time = 1 + presented / 1000
    return FrameRecord(
        window: 1, update: update, target: time - 0.004, presentation: time, callback: time - 0.012,
        encodeStart: time - 0.012, encodeEnd: time - 0.011, presentReturned: time - 0.011,
        presented: dropped ? 0 : time + late / 1000, gpuStart: time - 0.010, gpuEnd: time - 0.009, resumed: resumed, scale: scale, offsetX: 0, offsetY: 0, placements: 300,
        visible: visible, drawn: drawn, sharp: sharp, labelsVisible: labels.visible, labelsDrawn: labels.drawn,
        uploads: 0, uploadBytes: 0, allocated: 1_000_000)
}

/// A path from `start` to `end` milliseconds after the 1 s mark.
private func log(_ frames: [FrameRecord], path: (start: Double, end: Double), skipped: [Int] = []) -> BenchLog {
    BenchLog(
        scenario: "a", clock: ClockReading(wall: 1_000_000, media: 0), measuredWindow: 1,
        path: PathSpan(start: 1 + path.start / 1000, end: 1 + path.end / 1000),
        allocatedAtPathStart: 1_000_000,
        skipped: skipped.map { SkippedUpdate(window: 1, update: $0, presentation: 0) }, frames: frames)
}

@Test("A frame shown longer than 12.5 ms counts once; a drawable dropped between frames shown on time does not")
func longFramesCountOnce() {
    // Presented at (ms): 0, 8.3, 16.7, 25.0, then an update skipped, 41.7 (shown after 16.7: long),
    // a drawable dropped, 50.0 (8.3 after the last frame shown), 62.4 (12.4: not long), 75.0 (12.6:
    // long), 83.3.
    let frames = [
        frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3), frame(2, presentedAt: 16.7),
        frame(3, presentedAt: 25.0), frame(5, presentedAt: 41.7), frame(6, presentedAt: 45.8, dropped: true),
        frame(7, presentedAt: 50.0), frame(8, presentedAt: 62.4), frame(9, presentedAt: 75.0),
        frame(10, presentedAt: 83.3),
    ]
    let count = FrameCount(log(frames, path: (0, 100)))
    #expect(count.long.map(\.update) == [5, 9])
    #expect(count.long.map { ($0.interval * 10000).rounded() / 10 } == [16.7, 12.6])
    #expect(count.dropped == [6])
    #expect(count.framesShown == 9)
    // Shown for 8.3, 8.4, 8.3, 16.7, 8.3, 12.4, 12.6 and 8.3 ms: the middle two of the eight, in
    // order, are 8.3 and 8.4.
    #expect(count.medianInterval.map { ($0 * 100_000).rounded() / 100 } == 8.35)
}

@Test("Only frames the path covers count, and the time across a pause of the display link is not a frame")
func pausesAndFramesOutsideThePathDoNotCount() {
    // The path runs from 20 to 500 ms. Before it, frames at 0 and 8.3. In it: 25.0 (16.7 after the
    // frame at 8.3, which is outside), 33.3, 41.7; the link pauses; 300.0 (resumed), 308.3, 325.0
    // (16.7: long). After it, 600.0.
    let frames = [
        frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3), frame(2, presentedAt: 25.0),
        frame(3, presentedAt: 33.3), frame(4, presentedAt: 41.7), frame(5, presentedAt: 300.0, resumed: true),
        frame(6, presentedAt: 308.3), frame(7, presentedAt: 325.0), frame(8, presentedAt: 600.0),
    ]
    let count = FrameCount(log(frames, path: (20, 500)))
    #expect(count.long.map(\.update) == [7])
    #expect(count.framesShown == 6)
    #expect(count.longestInterval.map { ($0 * 10000).rounded() / 10 } == 16.7)
    // Shown for 8.3, 8.4, 8.3 and 16.7 ms; the frames before the path and across the pause do not count.
    #expect(count.medianInterval.map { ($0 * 100_000).rounded() / 100 } == 8.35)
}

@Test("The self-test's skipped update shows when the frame shown after it is long, and only then")
func skippedUpdateShowsAsALongFrame() {
    // Update 3 skipped: update 4, shown at 33.3, stayed after 16.7 (long). Update 7 skipped, but
    // update 8 shown at 66.7 came 8.4 after update 6 at 58.3: the skip hid nothing.
    let frames = [
        frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3), frame(2, presentedAt: 16.6),
        frame(4, presentedAt: 33.3), frame(5, presentedAt: 41.6), frame(6, presentedAt: 58.3),
        frame(8, presentedAt: 66.7),
    ]
    let count = FrameCount(log(frames, path: (0, 100), skipped: [3, 7]))
    #expect(count.skipsShown == [3])
    #expect(count.skipsHidden == [7])
}

@Test("Each long frame names why: a drawable dropped, a frame shown after its moment, refreshes the display link never offered, or the self-test's skip")
func longFramesNameTheirCause() {
    // Refreshes every 8.33 ms. Update 1 dropped: update 2 (16.7) long, dropped. Update 3 drawn for
    // 25.0 but shown at 33.3: long, late. Update 4 drawn for 50.0, two refreshes after update 3's
    // moment with no update between: shown 16.7 after 33.3, long, not offered. Update 5 skipped at
    // 58.3: update 6 (66.7) long, skipped. Update 7 at 75.0: not long.
    let frames = [
        frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3, dropped: true),
        frame(2, presentedAt: 16.7), frame(3, presentedAt: 25.0, late: 8.3), frame(4, presentedAt: 50.0),
        frame(6, presentedAt: 66.7), frame(7, presentedAt: 75.0),
    ]
    var log = log(frames, path: (0, 100))
    log.skipped = [SkippedUpdate(window: 1, update: 5, presentation: 1.0583)]
    let count = FrameCount(log)
    #expect(count.long.map(\.update) == [2, 3, 4, 6])
    #expect(count.long.map(\.causes) == [[.dropped], [.late], [.notOffered], [.skipped]])
}

/// A miss as the tests write it: what the update missed, and by how many milliseconds to 0.1.
private func described(_ miss: Deadlines.Miss) -> String {
    switch miss {
    case .notPresented: "nothing presented"
    case .presentAfterDeadline(let seconds): "present +\((seconds * 10000).rounded() / 10)"
    case .gpuAfterPresentation(let seconds): "GPU +\((seconds * 10000).rounded() / 10)"
    case .mainThreadBusy(let seconds): "main thread busy \((seconds * 10000).rounded() / 10)"
    }
}

@Test("An update misses when the app presented nothing for it, its present() returned after its targetTimestamp, or its GPU ended after its targetPresentationTimestamp; a drawable dropped or shown late on screen does not miss")
func updatesMissTheAppsDeadlines() {
    // Each frame's present() returns 7 ms before its targetTimestamp and its GPU ends 9 ms before its
    // targetPresentationTimestamp, unless changed. Update 1 presents and ends its GPU work exactly at
    // its deadlines. Update 2's present() returns 0.5 ms after its targetTimestamp; update 3's GPU
    // ends 1 ms after its targetPresentationTimestamp; the log has no frame for update 4. Update 5's
    // GPU ends 2 ms after its targetTimestamp, before its presentation. Update 6 is dropped and
    // update 7 shown 8.3 ms late on screen, both within their deadlines. Update 8 misses both.
    var frames = [
        frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3), frame(2, presentedAt: 16.7),
        frame(3, presentedAt: 25.0), frame(5, presentedAt: 41.7), frame(6, presentedAt: 50.0, dropped: true),
        frame(7, presentedAt: 58.3, late: 8.3), frame(8, presentedAt: 66.7),
    ]
    frames[1].presentReturned = frames[1].target
    frames[1].gpuEnd = frames[1].presentation
    frames[2].presentReturned = frames[2].target + 0.0005
    frames[3].gpuEnd = frames[3].presentation + 0.001
    frames[4].gpuEnd = frames[4].target + 0.002
    frames[7].presentReturned = frames[7].target + 0.001
    frames[7].gpuEnd = frames[7].presentation + 0.0005
    let deadlines = Deadlines(log(frames, path: (0, 100)))
    #expect(deadlines.missed.map(\.update) == [2, 3, 4, 8])
    #expect(deadlines.missed.map { $0.misses.map(described) }
        == [["present +0.5"], ["GPU +1.0"], ["nothing presented"], ["present +1.0", "GPU +0.5"]])
    #expect(deadlines.updates == 9)
    #expect(!deadlines.passes)
}

@Test("The self-test passes when its skip alone missed, and fails with another miss, with no skip in its path, or outside the self-test")
func selfTestPassesOnItsSkipAlone() {
    // Updates 0 to 5 at 8.3 ms apart; the self-test skipped update 3, at 25.0.
    var frames = [
        frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3), frame(2, presentedAt: 16.7),
        frame(4, presentedAt: 33.3), frame(5, presentedAt: 41.7),
    ]
    var selfTest = log(frames, path: (0, 100))
    selfTest.scenario = "selftest"
    selfTest.skipped = [SkippedUpdate(window: 1, update: 3, presentation: 1.025)]
    var deadlines = Deadlines(selfTest)
    #expect(deadlines.missed.map(\.update) == [3])
    #expect(deadlines.missed.map { $0.misses.map(described) } == [["nothing presented"]])
    #expect(deadlines.skips == [3])
    #expect(deadlines.updates == 6)
    #expect(deadlines.passes)
    // Update 4's GPU also ends 1 ms after its presentation.
    var twoMisses = selfTest
    twoMisses.frames[3].gpuEnd = twoMisses.frames[3].presentation + 0.001
    #expect(!Deadlines(twoMisses).passes)
    // A self-test whose path holds no skip shows nothing about the check.
    frames.insert(frame(3, presentedAt: 25.0), at: 3)
    var noSkip = log(frames, path: (0, 100))
    noSkip.scenario = "selftest"
    noSkip.skipped = [SkippedUpdate(window: 1, update: 9, presentation: 1.2)]
    deadlines = Deadlines(noSkip)
    #expect(deadlines.missed.isEmpty)
    #expect(!deadlines.passes)
    // Outside the self-test, a skipped update is a miss like any other.
    var other = selfTest
    other.scenario = "a"
    #expect(!Deadlines(other).passes)
}

@Test("An update after a refresh the display link never offered misses when a main-thread busy span of at least 1 ms covers that refresh's deadline; with no busy span over it, one that ends before it, a shorter one, or across a pause of the link, the gap is a reading")
func refreshesNeverOfferedMissWhenTheMainThreadWasBusy() {
    // Targets 4 ms before each presentation: update 0 at 0.9960 s, 1 at 1.0043, 2 at 1.0210. The
    // 16.7 ms between updates 1 and 2 is over 1.5 refreshes at 120 Hz (12.5 ms); the refresh the link
    // skipped had its deadline one refresh after update 1's, at 1.0043 + 0.0083 = 1.0126 s.
    var run = log([frame(0, presentedAt: 0, resumed: true), frame(1, presentedAt: 8.3), frame(2, presentedAt: 25.0)], path: (0, 100))
    #expect(Deadlines(run).missed.isEmpty)
    // Busy from 1.0060 to 1.0200 s, over the skipped deadline: 14.0 ms.
    run.mainThreadBusy = [BusySpan(start: 1.0060, end: 1.0200)]
    #expect(Deadlines(run).missed.map(\.update) == [2])
    #expect(Deadlines(run).missed.map { $0.misses.map(described) } == [["main thread busy 14.0"]])
    #expect(!Deadlines(run).passes)
    // Busy until 1.0120 s, before the skipped deadline at 1.0126.
    run.mainThreadBusy = [BusySpan(start: 1.0060, end: 1.0120)]
    #expect(Deadlines(run).missed.isEmpty)
    // Wakes under a millisecond on the skipped deadline, as logged 8.321 to 8.356 ms and 8.322 to
    // 8.337 ms after the last target in two real runs: too short to have stalled the link.
    run.mainThreadBusy = [BusySpan(start: 1.012621, end: 1.012656)]
    #expect(Deadlines(run).missed.isEmpty)
    run.mainThreadBusy = [BusySpan(start: 1.012622, end: 1.012637)]
    #expect(Deadlines(run).missed.isEmpty)
    // Busy 0.55 to 8.37 ms after the last target, as in a real run: 7.82 ms over the deadline.
    run.mainThreadBusy = [BusySpan(start: 1.00485, end: 1.01267)]
    #expect(Deadlines(run).missed.map { $0.misses.map(described) } == [["main thread busy 7.8"]])
    // Update 2 resumed the link after the app paused it: no refresh was skipped.
    run.mainThreadBusy = [BusySpan(start: 1.0060, end: 1.0200)]
    run.frames[2].resumed = true
    #expect(Deadlines(run).missed.isEmpty)
}
