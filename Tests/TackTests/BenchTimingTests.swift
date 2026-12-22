import class Foundation.JSONDecoder
import class Foundation.JSONEncoder
import class Foundation.JSONSerialization
import struct Foundation.Data
import Synchronization
import TackBench
import TackCore
import TackViewer
import Testing

/// A frame of `window` presented `presented` ms after the media clock's 10 s mark, the camera at
/// `scale`, `drawn` of 300 panels drawn and `labels` of 300 labels.
private func frame(
    _ update: Int, window: Int = 1, presentedAt presented: Double, scale: Double = 0.04, visible: Int = 300,
    drawn: Int = 300, sharp: Int? = nil, labels: Int = 300, placements: Int = 300
) -> FrameRecord {
    let time = 10 + presented / 1000
    return FrameRecord(
        window: window, update: update, target: time - 0.004, presentation: time, callback: time - 0.012,
        encodeStart: time - 0.012, encodeEnd: time - 0.011, presentReturned: time - 0.011, presented: time,
        gpuStart: time - 0.010, gpuEnd: time - 0.009, resumed: update == 0, scale: scale, offsetX: 0, offsetY: 0, placements: placements,
        visible: visible, drawn: drawn, sharp: sharp ?? drawn, labelsVisible: visible, labelsDrawn: labels,
        uploads: 0, uploadBytes: 0, allocated: 1_000_000)
}

/// The media clock's 10 s mark is wall-clock second 1,000,010.
private func log(_ frames: [FrameRecord], path: (start: Double, end: Double)? = nil) -> BenchLog {
    BenchLog(
        scenario: "a", clock: ClockReading(wall: 1_000_000, media: 0), measuredWindow: 1,
        path: path.map { PathSpan(start: 10 + $0.start / 1000, end: 10 + $0.end / 1000) },
        allocatedAtPathStart: nil, skipped: [], frames: frames)
}

@Test("Cold open ends at the first frame that draws every panel and every label of the board")
func coldOpenEndsWhenEverythingIsDrawn() {
    // tack open ran at wall second 1,000,009.2, 0.8 s before the media clock's 10 s mark.
    // Window 1: half drawn at 0, every image but no label at 100, everything at 150. Window 2 (another
    // board) draws everything at 50, which says nothing of window 1.
    let frames = [
        frame(0, presentedAt: 0, drawn: 150, labels: 150), frame(0, window: 2, presentedAt: 50),
        frame(1, presentedAt: 100, labels: 299), frame(2, presentedAt: 150), frame(3, presentedAt: 158.3),
    ]
    let opened = log(frames).coldOpen(window: 1, openedAt: 1_000_009.2)
    #expect(opened.map { ($0 * 1000).rounded() } == 950)
    #expect(log(Array(frames.prefix(3))).coldOpen(window: 1, openedAt: 1_000_009.2) == nil)
}

@Test("After each stop of the camera in the path, the time to the first frame with every panel in view sharp")
func timeToSharpAfterEachStop() {
    // Path from 0 to 100 ms. Still at 0.1 from the path's start (not a stop), moving at 16.7 and 25.0,
    // stopped at 0.3 from 33.3: sharp at 50.0, 16.7 later. Moving at 58.3, stopped at 0.5 from 66.7 to
    // 91.7 and never sharp. 100.0 moves again, alone: a frame between two others is not a stop.
    let frames = [
        frame(0, presentedAt: 0, scale: 0.1), frame(1, presentedAt: 8.3, scale: 0.1),
        frame(2, presentedAt: 16.7, scale: 0.2), frame(3, presentedAt: 25.0, scale: 0.25),
        frame(4, presentedAt: 33.3, scale: 0.3, sharp: 200), frame(5, presentedAt: 41.7, scale: 0.3, sharp: 299),
        frame(6, presentedAt: 50.0, scale: 0.3), frame(7, presentedAt: 58.3, scale: 0.4),
        frame(8, presentedAt: 66.7, scale: 0.5, sharp: 100), frame(9, presentedAt: 75.0, scale: 0.5, sharp: 100),
        frame(10, presentedAt: 91.7, scale: 0.5, sharp: 299), frame(11, presentedAt: 100.0, scale: 0.6),
    ]
    let stops = log(frames, path: (0, 100)).stops()
    #expect(stops.map { ($0.start - 10) * 1000 }.map { ($0 * 10).rounded() / 10 } == [33.3, 66.7])
    #expect(stops.map { $0.toSharp.map { ($0 * 10000).rounded() / 10 } } == [16.7, nil])
    #expect(stops.map { ($0.length * 10000).rounded() / 10 } == [16.7, 25.0])
}

@Test("Cold open splits into the first frame, the last image and the last label made, and the frame that draws them all")
func coldOpenBreakdown() {
    // tack open at wall second 1,000,009.2 is media 9.2. Window 1's first frame at 10.0 (0.8 s),
    // its last image made at 10.4 (1.2 s), its last label at 10.3 (1.1 s), every panel and label
    // drawn at 10.45 (1.25 s). An image made at 10.9, after that frame, and window 2's textures say
    // nothing of window 1's cold open.
    var frames = [frame(0, presentedAt: 0, drawn: 0, labels: 0), frame(1, presentedAt: 450)]
    frames.append(frame(0, window: 2, presentedAt: 500))
    let made = [
        MadeTexture(window: 1, kind: .image, time: 10.2), MadeTexture(window: 1, kind: .label, time: 10.3),
        MadeTexture(window: 1, kind: .image, time: 10.4), MadeTexture(window: 2, kind: .image, time: 10.6),
        MadeTexture(window: 1, kind: .image, time: 10.9),
    ]
    var log = log(frames)
    log.made = made
    let breakdown = log.openBreakdown(window: 1, openedAt: 1_000_009.2)
    #expect([breakdown.firstFrame, breakdown.lastImage, breakdown.lastLabel, breakdown.allDrawn].map { $0.map { ($0 * 1000).rounded() } }
        == [800, 1200, 1100, 1250])
}

@Test("A run is void when the measured window is covered when the path starts or during it, or the screens change during it, and only then")
func runVoidWhenTheWindowIsCoveredOrTheScreensChange() {
    // The path runs from 100 to 900 ms. Window 1 is visible at the path's start, covered at 400 and
    // visible again at 600. Window 2 is covered at 300, and the screens change at 50, before the path.
    func event(_ kind: BenchEvent.Kind, at time: Double, window: Int? = nil) -> BenchEvent {
        BenchEvent(time: 10 + time / 1000, window: window, kind: kind, detail: "")
    }
    var run = log([frame(0, presentedAt: 100), frame(1, presentedAt: 900)], path: (100, 900))
    run.events = [
        event(.screensChanged, at: 50), event(.windowVisible, at: 100, window: 1),
        event(.windowCovered, at: 300, window: 2), event(.windowCovered, at: 400, window: 1),
        event(.windowVisible, at: 600, window: 1),
    ]
    #expect(run.voidReasons().map { ($0.time - 10) * 1000 }.map { $0.rounded() } == [400])
    #expect(run.voidReasons().map(\.kind) == [.windowCovered])
    run.events = [event(.windowCovered, at: 100, window: 1), event(.screensChanged, at: 850)]
    #expect(run.voidReasons().map(\.kind) == [.windowCovered, .screensChanged])
    run.events = [event(.screensChanged, at: 50), event(.windowCovered, at: 300, window: 2)]
    #expect(run.voidReasons().isEmpty)
    // Window 1 read visible at 85, when the path's first update arrived, then covered at 95, before
    // that update's frame at 100: covered when the path starts.
    run.events = [
        event(.windowVisible, at: 85, window: 1), event(.windowCovered, at: 95, window: 1),
        event(.windowVisible, at: 600, window: 1),
    ]
    #expect(run.voidReasons().map { ($0.time - 10) * 1000 }.map { $0.rounded() } == [95])
    // Covered at 50 and visible again at 90: visible when the path starts.
    run.events = [event(.windowCovered, at: 50, window: 1), event(.windowVisible, at: 90, window: 1)]
    #expect(run.voidReasons().isEmpty)
}

@Test("The report names what a scenario did not do: c that never showed 32x, d that added fewer than 50 panels, e without three windows open from its path's start to its end")
func shortfallsNameWhatAScenarioDidNotDo() {
    // c: Actual Size at 0, the row's end sharp and 20 notches to 32x by 2,100 ms.
    var c = log(
        [frame(0, presentedAt: 0, scale: 1), frame(1, presentedAt: 1000, scale: 1),
         frame(2, presentedAt: 1500, scale: 4.3), frame(3, presentedAt: 2100, scale: 32)],
        path: (0, 2100))
    c.scenario = "c"
    #expect(c.shortfalls() == [])
    // The row's end never sharp: the path ends at 10 s still at Actual Size.
    c.frames = [frame(0, presentedAt: 0, scale: 1), frame(1, presentedAt: 10000, scale: 1)]
    c.path = PathSpan(start: 10, end: 20)
    #expect(c.shortfalls() == ["c never zoomed to 32x: the largest scale in the path is 1x"])
    // The only 32x frame was dropped: the screen never showed 32x.
    c.frames = [
        frame(0, presentedAt: 0, scale: 1), frame(1, presentedAt: 1000, scale: 1),
        frame(2, presentedAt: 1500, scale: 31.9), frame(3, presentedAt: 2100, scale: 32),
    ]
    c.frames[3].presented = 0
    #expect(c.shortfalls() == ["c never showed 32x: its 32x frames in the path never reached the screen, the largest scale shown is 31.9x"])

    // d: 300 panels, then 350 once the add lands.
    var d = log([frame(0, presentedAt: 0), frame(1, presentedAt: 2500, placements: 350)], path: (0, 8000))
    d.scenario = "d"
    #expect(d.shortfalls() == [])
    d.frames = [frame(0, presentedAt: 0), frame(1, presentedAt: 2500)]
    #expect(d.shortfalls() == ["d added no panels: 300 throughout the path"])
    // The add is 50 images: one that lands only in part leaves the run short.
    d.frames = [frame(0, presentedAt: 0), frame(1, presentedAt: 2500, placements: 301)]
    #expect(d.shortfalls() == ["d added 1 panel, not 50: 300 to 301 in the path"])
    d.frames = [frame(0, presentedAt: 0), frame(1, presentedAt: 2500, placements: 349)]
    #expect(d.shortfalls() == ["d added 49 panels, not 50: 300 to 349 in the path"])

    // e: windows 2 and 3 drew before the path, and all three are open when it starts, at 10 s.
    var e = log(
        [frame(0, window: 2, presentedAt: -900), frame(0, window: 3, presentedAt: -500), frame(0, presentedAt: 0),
         frame(1, presentedAt: 100)],
        path: (0, 6000))
    e.scenario = "e"
    e.windowsAtPathStart = [1, 2, 3]
    #expect(e.shortfalls() == [])
    // Three windows drew, but two closed before the path started.
    e.windowsAtPathStart = [1]
    #expect(e.shortfalls() == ["e had 1 window open when its path started, not 3"])
    // Window 2 closed 3 s into the path; window 3 closed at 16.5 s, after it ended.
    e.windowsAtPathStart = [1, 2, 3]
    e.events = [
        BenchEvent(time: 13, window: 2, kind: .windowClosed, detail: ""),
        BenchEvent(time: 16.5, window: 3, kind: .windowClosed, detail: ""),
    ]
    #expect(e.shortfalls() == ["e closed window 2 before its path ended"])
    // Window 3 closed at 9.995 s: open when the path started, at the update before its first
    // presentation at 10 s, and closed before that presentation.
    e.events[1] = BenchEvent(time: 9.995, window: 3, kind: .windowClosed, detail: "")
    #expect(e.shortfalls() == ["e closed window 2 before its path ended", "e closed window 3 before its path ended"])
}

@Test("The report names a path that started before its window showed the board")
func shortfallWhenThePathStartsBeforeTheBoard() {
    var early = log([frame(0, presentedAt: 0, placements: 0), frame(1, presentedAt: 100)], path: (0, 8000))
    #expect(early.shortfalls() == ["the path started before the board loaded: its first frame shows no panels"])
    early.frames[0].placements = 300
    #expect(early.shortfalls() == [])
}

@Test("The report names a path in which fewer than two frames reached the screen: there is no frame time to count; unless macOS resized the measured window during the path, when Metal gives no presentedTime to frames that do reach the screen")
func shortfallWhenNoFrameTimeCanBeCounted() {
    var run = log([frame(0, presentedAt: 0), frame(1, presentedAt: 100), frame(2, presentedAt: 200)], path: (0, 8000))
    #expect(run.shortfalls() == [])
    run.frames[0].presented = 0
    run.frames[1].presented = 0
    #expect(run.shortfalls() == ["1 of 3 frames in the path reached the screen: no frame time to count"])
    run.frames[2].presented = 0
    #expect(run.shortfalls() == ["0 of 3 frames in the path reached the screen: no frame time to count"])
    // Window 1 resized 50 ms into the path.
    run.events = [BenchEvent(time: 10.05, window: 1, kind: .windowResized, detail: "1200 x 800 pt")]
    #expect(run.resizesWindow)
    #expect(run.shortfalls() == [])
    // Window 2 resized in the path, and window 1 only 500 ms before it: the count stands.
    run.events = [
        BenchEvent(time: 10.05, window: 2, kind: .windowResized, detail: "1200 x 800 pt"),
        BenchEvent(time: 9.5, window: 1, kind: .windowResized, detail: "1200 x 800 pt"),
    ]
    #expect(!run.resizesWindow)
    #expect(run.shortfalls() == ["0 of 3 frames in the path reached the screen: no frame time to count"])
}

@Test("The report names the path's frames whose GPU deadline cannot be checked: those that never completed apart from those that completed with zero GPU timestamps")
func shortfallWhenAGPUDeadlineCannotBeChecked() {
    // Window 1's frames at 0, 100 and 200 ms; window 2's at 150, outside the measured window.
    var run = log(
        [frame(0, presentedAt: 0), frame(1, presentedAt: 100), frame(2, presentedAt: 200),
         frame(0, window: 2, presentedAt: 150)],
        path: (0, 8000))
    run.frames[3].gpuEnd = nil
    #expect(run.shortfalls() == [])
    run.frames[1].gpuStart = nil
    run.frames[1].gpuEnd = nil
    #expect(run.shortfalls() == [
        "1 of 3 frames in the path never completed on the GPU before the log was written: their GPU deadline cannot be checked"
    ])
    run.frames[2].gpuStart = 0
    run.frames[2].gpuEnd = 0
    #expect(run.shortfalls() == [
        "1 of 3 frames in the path never completed on the GPU before the log was written: their GPU deadline cannot be checked",
        "1 of 3 frames in the path completed with zero GPU timestamps: their GPU deadline cannot be checked",
    ])
}

@Test("The report names each frame of an f run that left the fit: every frame in the path with fewer panels in view than its board has")
func shortfallWhenResizeLeavesTheFit() {
    var f = log(
        [frame(0, presentedAt: 0), frame(1, presentedAt: 1000, visible: 180), frame(2, presentedAt: 2000)],
        path: (0, 8000))
    f.scenario = "f"
    #expect(f.shortfalls() == ["f left the fit in 1 of 3 frames in the path: update 1 shows 180 of 300 panels"])
    f.frames[1].visible = 300
    #expect(f.shortfalls() == [])
    // 50 images were added before update 2, and its frame shows 310 of the 350: more panels than any
    // earlier frame, and still short of the fit.
    f.frames[2].placements = 350
    f.frames[2].visible = 310
    #expect(f.shortfalls() == ["f left the fit in 1 of 3 frames in the path: update 2 shows 310 of 350 panels"])
    f.frames[1].visible = 180
    #expect(f.shortfalls() == [
        "f left the fit in 2 of 3 frames in the path: update 1 shows 180 of 300 panels, update 2 shows 310 of 350 panels"
    ])
}

@Test("The pan's end judges sharpness on the window's latest frame that reached the screen, and only if it drew the camera at rest")
func shownSharpNeedsAPresentedFrameAtTheCamera() {
    let start = Camera(scale: 0.25, offset: DevicePoint(x: 0, y: 0))
    let rest = Camera(scale: 0.25, offset: DevicePoint(x: -5000, y: -300))
    var frames = [frame(0, presentedAt: 0, scale: 0.25), frame(1, presentedAt: 100, scale: 0.25, sharp: 299)]
    frames[1].offsetX = -5000
    frames[1].offsetY = -300
    frames[1].presented = nil
    var run = log(frames)
    // Frame 1, at rest but not yet on screen: frame 0, at the pan's start, is the latest shown.
    #expect(!run.shownSharp(window: 1, at: rest))
    #expect(run.shownSharp(window: 1, at: start))
    // Frame 1 on screen, one panel short of sharp.
    run.frames[1].presented = 10.1
    #expect(!run.shownSharp(window: 1, at: rest))
    run.frames[1].sharp = 300
    #expect(run.shownSharp(window: 1, at: rest))
    #expect(!run.shownSharp(window: 1, at: start))
    // Frame 2, at rest and sharp, dropped before the screen: frame 1 is still the latest shown.
    run.frames.append(frame(2, presentedAt: 200, scale: 0.25, sharp: 0))
    run.frames[2].presented = 0
    #expect(run.shownSharp(window: 1, at: rest))
    // Window 2 has no frame on screen.
    #expect(!run.shownSharp(window: 2, at: rest))
}

@Test("The report names each path frame of the measured window that has no presentedTime, and counts the frames its GPU maximum covers, those that never completed and those with zero GPU timestamps")
func pathFramesMissingTheirHandlers() {
    // Frames at 0, 100 and 200 ms in the path; window 2's at 150 and window 1's at 900 are outside it.
    var run = log(
        [frame(0, presentedAt: 0), frame(1, presentedAt: 100), frame(2, presentedAt: 200),
         frame(0, window: 2, presentedAt: 150), frame(3, presentedAt: 900)],
        path: (0, 200))
    #expect(run.unpresented().isEmpty)
    // Each frame took 1 ms on the GPU.
    var gpu = run.gpuMaximum()
    #expect(gpu.time.map { ($0 * 1_000_000).rounded() } == 1000)
    #expect([gpu.frames, gpu.of] == [3, 3])
    run.frames[1].presented = nil
    run.frames[2].gpuEnd = nil
    run.frames[3].presented = nil
    run.frames[4].presented = nil
    #expect(run.unpresented().map(\.update) == [1])
    // Frame 2's command buffer never completed; frame 1's completed with zero timestamps; frame 0
    // took 2 ms on the GPU.
    run.frames[2].gpuStart = nil
    run.frames[1].gpuStart = 0
    run.frames[1].gpuEnd = 0
    run.frames[0].gpuEnd = 9.992
    gpu = run.gpuMaximum()
    #expect(gpu.time.map { ($0 * 1_000_000).rounded() } == 2000)
    #expect([gpu.frames, gpu.neverCompleted, gpu.zeroTimestamps, gpu.of] == [1, 1, 1, 3])
}

@Test("The path waits until every open window has drawn a frame, so the budget it takes prices each")
func pathWaitsForEveryWindowToDraw() {
    // Window 1 drew its board; window 2 opened and has not drawn.
    var run = log([frame(0, presentedAt: 0)])
    let open = [
        OpenWindow(number: 1, width: 3600, height: 2200, panels: 300),
        OpenWindow(number: 2, width: 3600, height: 2200, panels: 300),
    ]
    #expect(run.pathStart(open: open, measuredVisible: true) == .wait("window 2 has drawn no frame"))
    run.frames.append(frame(0, window: 2, presentedAt: 10))
    #expect(run.pathStart(open: open, measuredVisible: true) == .start(panels: 600))
    #expect(run.pathStart(open: open, measuredVisible: false) == .wait("window 1 is covered"))
}

@Test("The budget prices the panels each window lays out when the path starts, not those of an earlier frame")
func budgetPricesThePanelsLaidOutAtThePathsStart() {
    // Window 1 drew one frame before its board was read; the frame the path starts on draws its 300 panels.
    var run = log([frame(0, presentedAt: 0, visible: 0, drawn: 0, labels: 0, placements: 0)])
    var open = [OpenWindow(number: 1, width: 3600, height: 2200, panels: 300)]
    #expect(run.pathStart(open: open, measuredVisible: true) == .start(panels: 300))
    // Window 2 drew before its board was read: the path waits until it lays out its panels.
    run.frames.append(frame(0, window: 2, presentedAt: 10, visible: 0, drawn: 0, labels: 0, placements: 0))
    open.append(OpenWindow(number: 2, width: 3600, height: 2200, panels: 0))
    #expect(run.pathStart(open: open, measuredVisible: true) == .wait("window 2 has not read its board"))
    open[1].panels = 300
    #expect(run.pathStart(open: open, measuredVisible: true) == .start(panels: 600))
}

@Test("bench-report counts each window's thumbnails by image, read from their files and decoded, its reads that waited for a slot and the slots it held at the end, also for a window that made none; a log from before they were logged says so")
func benchReportCountsThumbnailSources() throws {
    var run = log([frame(0, presentedAt: 0), frame(1, presentedAt: 100)], path: (0, 100))
    run.made = [
        MadeTexture(window: 1, kind: .image, time: 10.1, source: .file, image: "images/a.png"),
        MadeTexture(window: 1, kind: .label, time: 10.2),
        MadeTexture(window: 3, kind: .image, time: 10.2, source: .decoded, image: "images/a.png"),
        MadeTexture(window: 1, kind: .image, time: 10.3, source: .decoded, image: "images/b.png"),
        // a's pixels were dropped and made again: one image, made twice. Window 1's c was never made.
        MadeTexture(window: 1, kind: .image, time: 10.4, source: .file, image: "images/a.png"),
        MadeTexture(window: 2, kind: .label, time: 10.5),
        MadeTexture(window: 4, kind: .label, time: 10.6),
    ]
    // Windows 2, 4 and 5 opened after the path started; 4 closed before the log was written. 5 made
    // nothing yet, its reads all held or waiting. 6 was open at path start, made nothing and closed.
    run.windowsAtPathStart = [1, 3, 6]
    run.readsWaited = [1: 2, 2: 2, 3: 0, 5: 3]
    run.readSlotsHeld = [1: 0, 2: 1, 3: 0, 5: 64]
    let folder = try TemporaryFolder()
    func thumbnailLines() throws -> [String] {
        try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
        let result = try runProduct("bench-report", ["run.json"], in: folder)
        #expect(result.status == 0)
        return result.stdout.split(separator: "\n").map(String.init).filter { $0.contains(" thumbnails made ") }
    }
    #expect(try thumbnailLines() == [
        "window 1 thumbnails made 3 times, 2 images: 1 read from their files, 1 decoded; 2 reads waited for a slot; slots held when the log was written: 0",
        "window 2 thumbnails made 0 times; 2 reads waited for a slot; slots held when the log was written: 1",
        "window 3 thumbnails made 1 time, 1 image: 0 read from their files, 1 decoded; 0 reads waited for a slot; slots held when the log was written: 0",
        "window 4 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
        "window 5 thumbnails made 0 times; 3 reads waited for a slot; slots held when the log was written: 64",
        "window 6 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
    ])
    // A log from before images were logged counts each time a thumbnail was made.
    run.made = run.made.map { MadeTexture(window: $0.window, kind: $0.kind, time: $0.time, source: $0.source) }
    run.readSlotsHeld = nil
    #expect(try thumbnailLines() == [
        "window 1 thumbnails made 3 times, images not logged: 2 times read from their files, 1 time decoded; 2 reads waited for a slot; slots held not logged",
        "window 2 thumbnails made 0 times; 2 reads waited for a slot; slots held not logged",
        "window 3 thumbnails made 1 time, images not logged: 0 times read from their files, 1 time decoded; 0 reads waited for a slot; slots held not logged",
        "window 4 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
        "window 5 thumbnails made 0 times; 3 reads waited for a slot; slots held not logged",
        "window 6 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
    ])
    run.made = run.made.map { MadeTexture(window: $0.window, kind: $0.kind, time: $0.time) }
    run.readsWaited = nil
    #expect(try thumbnailLines() == [
        "window 1 thumbnails made 3 times: sources not logged; reads that waited for a slot not logged; slots held not logged",
        "window 2 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
        "window 3 thumbnails made 1 time: sources not logged; reads that waited for a slot not logged; slots held not logged",
        "window 4 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
        "window 6 thumbnails made 0 times; reads that waited for a slot not logged; slots held not logged",
    ])
}

@Test("bench-report judges frame timing only in a run that counts: a VOID or INCOMPLETE run gets no verdict")
func frameTimingVerdictNeedsARunThatCounts() throws {
    // Updates 0 to 2, 100 ms apart, each presented 7 ms and with its GPU ending 9 ms before its deadlines.
    var run = log([frame(0, presentedAt: 0), frame(1, presentedAt: 100), frame(2, presentedAt: 200)], path: (0, 200))
    let folder = try TemporaryFolder()
    func lateLine() throws -> [String] {
        try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
        let result = try runProduct("bench-report", ["run.json"], in: folder)
        #expect(result.status == 0)
        return result.stdout.split(separator: "\n").map(String.init)
            .filter { $0.hasPrefix("late ") || $0.hasPrefix("INCOMPLETE") }
    }
    #expect(try lateLine() == ["late 0 of 3 updates, against the app's own deadlines: frame timing passes"])
    run.frames[1].gpuStart = 0
    run.frames[1].gpuEnd = 0
    #expect(try lateLine() == [
        "INCOMPLETE: 1 of 3 frames in the path completed with zero GPU timestamps: their GPU deadline cannot be checked",
        "late 0 of 3 updates, against the app's own deadlines: frame timing not judged, the run does not count",
    ])
}


// MARK: Marks in bench b and c

/// A 300 x 200 view whose board, one 100 x 60 panel, has one line mark on the board: `overlay` takes
/// it and shows its marks at scale 1.
func markedBoard(_ name: String, in folder: TemporaryFolder, overlay: inout TestOverlay) throws {
    #expect(try tack("new", name, in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    #expect(try tack("add", name, "a.png=A", in: folder).status == 0)
    try mark(name, revision: 1, [line(markM, on: "board", from: [10, 10], to: [40, 30])], in: folder)
    _ = overlay.accept(try readSnapshot(folder.path(name)), fit: true)
}

@Test("TACK_BENCH takes b and c alone for full marks or with +coarse for coarse ones; a full run on a board without marks is the control, a coarse one has nothing to measure, and no other scenario takes a suffix")
func policyAndCoverageSelectors() {
    let names = ["b", "c", "b+coarse", "c+coarse"]
    let selectors = names.map(BenchSelector.init)
    #expect(selectors.map { $0?.scenario } == ["b", "c", "b", "c"])
    #expect(selectors.map { $0?.marks } == [.full, .full, .coarse, .coarse])
    #expect(selectors.map { $0?.name } == names)
    #expect(BenchSelector("a+coarse") == nil)
    #expect(BenchSelector("b+fine") == nil)
    #expect(BenchSelector("b+coarse+coarse") == nil)
    #expect(BenchSelector("a").map { [$0.scenario, $0.name] } == ["a", "a"])
    #expect(BenchSelector("a")?.marks == nil)

    #expect(BenchSelector("b")?.policy(marked: true) == .success(.full))
    #expect(BenchSelector("b")?.policy(marked: false) == .success(.controlFull))
    #expect(BenchSelector("c+coarse")?.policy(marked: true) == .success(.coarse))
    #expect(BenchSelector("c+coarse")?.policy(marked: false) == .failure(MissingWorkload(selector: "c+coarse")))
    #expect(BenchSelector("a")?.policy(marked: true) == nil)
}

@Test("A coarse run plans a frame in motion, a glide alone included, one scale below the one its camera needs, over a displayed set no new set waits to replace; at rest, while a new set waits, before any set shows, and in a full or control run it plans the scale its camera needs")
func policyAndCoverageLevels() throws {
    let folder = try TemporaryFolder()
    var overlay = TestOverlay()
    try markedBoard("p.tack", in: folder, overlay: &overlay)
    let glide = MarkPolicy.coarse.level(active: true)
    let rest = MarkPolicy.coarse.level(active: false)
    #expect([glide, rest] == [.coarse, .full])
    #expect([MarkPolicy.full, .controlFull].map { $0.level(active: true) } == [.full, .full])
    func scale(_ drawn: Double, _ level: MarkLevel) -> Double {
        overlay.plan(camera: Camera(scale: drawn, offset: DevicePoint(x: 0, y: 0)), viewport: smallView, level: level).scale.value
    }
    // No set shows yet: the first one waits for its tiles.
    #expect(scale(2.01, glide) == 4)
    settle(&overlay, camera: restingCamera, viewport: smallView)
    try #require(overlay.displayed != nil)
    let drawn = [0.4, 2, 2.01, 32]
    #expect(drawn.map { scale($0, .full) } == [0.5, 2, 4, 32])
    #expect(drawn.map { scale($0, .coarse) } == [0.25, 1, 2, 16])
    #expect([scale(2.01, glide), scale(2.01, rest)] == [2, 4])
    // A new set of marks waits for its tiles: both sets plan at the scale the camera needs.
    try mark("p.tack", revision: 2, [line(markN, on: "board", from: [50, 10], to: [80, 30])], in: folder)
    _ = overlay.accept(try readSnapshot(folder.path("p.tack")), fit: false)
    try #require(overlay.pending != nil)
    #expect(scale(2.01, glide) == 4)
}


@Test("b jumps to 25% with the board's top-left corner at the view's and c to Actual Size with the last image's top-right corner at its centre; the tiles that first camera needs are the cells at the scale it needs that overlap the board in view")
func firstCameraMarkerJump() {
    let bounds = SceneRect(x: 0, y: 0, width: 280, height: 108)
    let lastImage = SceneRect(x: 180, y: 48, width: 100, height: 60)
    let view = Viewport(size: ViewSize(width: 600, height: 300), backingScale: 1)
    let b = BenchJump.coldPan(bounds: bounds)
    let c = BenchJump.farRow(lastImage: lastImage, viewport: view)
    #expect([b.scale, b.offset.x, b.offset.y] == [0.25, 0, 0])
    #expect([c.scale, c.offset.x, c.offset.y] == [1, 20, 102])
    for (camera, side) in [(b, 1920.0), (c, 480.0)] {
        let scale = MarkScale(covering: camera.scale)
        #expect(MarkCell.needed(for: bounds, camera: camera, viewport: view, at: scale) == [MarkCell(column: 0, row: 0)])
        #expect(MarkCell(column: 0, row: 0).square(at: scale).size.width == side)
    }
}

@Test("The marks for the path's first camera are ready once every tile it needs of the set accepted last is uploaded and that set is displayed, not while one is in a frame the GPU has not finished; the marker holds the app's process ID and the set's revision, and the path starts only on the set, view and camera they were ready for")
func firstCameraMarkerReady() throws {
    let folder = try TemporaryFolder()
    var overlay = TestOverlay()
    try markedBoard("s.tack", in: folder, overlay: &overlay)
    let accepted = try #require(overlay.pending)
    let start = BenchJump.coldPan(bounds: accepted.layout.bounds)
    let startKey = MarkTileKey(generation: accepted.number, scale: MarkScale(covering: 0.25), cell: MarkCell(column: 0, row: 0))
    let liveKey = MarkTileKey(generation: accepted.number, scale: MarkScale(covering: 1), cell: MarkCell(column: 0, row: 0))
    // The window shows the board at 100% and asks for the start's tile beside the one it needs.
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    let requests = overlay.takeRequests(limit: .max)
    #expect(requests.map(\.key) == [liveKey, startKey])
    for request in requests {
        let kept = overlay.prepared(request.key, paint(request))
        #expect(kept)
    }
    #expect(overlay.upload(while: { _ in true }) { $0 } == [liveKey, startKey])
    // The live tile's frame ends and the set is displayed; the start's tile is still in its frame.
    overlay.uploadsCompleted([liveKey], failure: nil)
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    #expect(overlay.displayed?.number == accepted.number)
    #expect(overlay.start == .waiting)
    overlay.uploadsCompleted([startKey], failure: nil)
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    #expect(overlay.start == .ready(generation: accepted.number, revision: Revision(2)))

    let log = folder.path("frames.json")
    try BenchMarker.overlayReady(pid: 4321, revision: Revision(2)).write(besideLog: log)
    #expect(try String(contentsOfFile: log + ".overlay-ready-1", encoding: .utf8) == "4321\n2\n")

    let certified = MarkStartCertificate(generation: accepted.number, revision: Revision(2), viewport: smallView, camera: start)
    #expect(certified.mismatch(certified) == nil)
    // A new set of marks arrives before SIGUSR1: its tiles are not ready, and once they are, they are another set's.
    try mark("s.tack", revision: 2, [line(markN, on: "board", from: [50, 10], to: [80, 30])], in: folder)
    _ = overlay.accept(try readSnapshot(folder.path("s.tack")), fit: false)
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    #expect(overlay.start == .waiting)
    #expect(certified.mismatch(nil) == "the tiles of marks for the path's first camera are no longer all ready")
    let replaced = try #require(overlay.pending)
    var settled = overlay
    while settled.start == .waiting {
        _ = settled.plan(camera: restingCamera, viewport: smallView, start: start)
        for request in settled.takeRequests(limit: .max) {
            let kept = settled.prepared(request.key, paint(request))
            #expect(kept)
        }
        settled.uploadsCompleted(settled.upload(while: { _ in true }) { $0 }, failure: nil)
    }
    let now = MarkStartCertificate(generation: replaced.number, revision: Revision(3), viewport: smallView, camera: start)
    #expect(settled.start == .ready(generation: replaced.number, revision: Revision(3)))
    #expect(certified.mismatch(now) == "window 1 shows marks of generation \(replaced.number) at revision 3, not generation \(accepted.number) at revision 2, whose tiles were ready")
    var moved = certified
    moved.viewport = Viewport(size: ViewSize(width: 300, height: 201), backingScale: 1)
    #expect(certified.mismatch(moved) == "window 1 is 300 x 201 points at 1x, not 300 x 200 points at 1x as when its marks were ready")
    moved = certified
    moved.camera = Camera(scale: 0.25, offset: DevicePoint(x: 0, y: -1))
    #expect(certified.mismatch(moved) == "the path's first camera is at 0.25x from (0, -1), not 0.25x from (0, 0) as when its marks were ready")
}


@Test("The marks for the path's first camera cannot be made once the GPU fails to upload a tile the set accepted last needs before it can be displayed, though the start's own tiles are ready; while that upload is unfinished they wait")
func firstCameraMarkerBlockedInstallation() throws {
    let folder = try TemporaryFolder()
    var overlay = TestOverlay()
    try markedBoard("i.tack", in: folder, overlay: &overlay)
    let accepted = try #require(overlay.pending)
    let start = BenchJump.coldPan(bounds: accepted.layout.bounds)
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    for request in overlay.takeRequests(limit: .max) {
        let kept = overlay.prepared(request.key, paint(request))
        #expect(kept)
    }
    let keys = overlay.upload(while: { _ in true }) { $0 }
    try #require(keys.map(\.scale.value) == [1, 0.25])
    // The start's 0.25x tile is ready; the 1x tile the window needs to display the set is still in its frame.
    overlay.uploadsCompleted([keys[1]], failure: nil)
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    #expect(overlay.start == .waiting)
    overlay.uploadsCompleted([keys[0]], failure: "GPU lost")
    _ = overlay.plan(camera: restingCamera, viewport: smallView, start: start)
    #expect(overlay.start == .failed(.uploadFailed(texture: "marks of revision 2, cell 0,0 at 1.0x", reason: "GPU lost")))
    #expect(overlay.displayed == nil)
}


@Test("A set of marks that replaces the certified one before the path starts is refused by its generation alone: the same revision, view and camera under generation 10, not 9")
func firstCameraMarkerGenerationOnly() {
    let start = Camera(scale: 0.25, offset: DevicePoint(x: 0, y: 0))
    let certified = MarkStartCertificate(generation: 9, revision: Revision(2), viewport: smallView, camera: start)
    var replaced = certified
    replaced.generation = 10
    #expect(certified.mismatch(certified) == nil)
    #expect(certified.mismatch(replaced)
        == "window 1 shows marks of generation 10 at revision 2, not generation 9 at revision 2, whose tiles were ready")
}

@Test("Once the marks for the path's first camera were named ready, a board without marks ends the run: it cannot start the path as a control; a board without marks from the start is the control, and a newer set of marks is left to the path's start")
func certifiedStartCannotBecomeControl() {
    let certified = MarkStartCertificate(generation: 9, revision: Revision(2), viewport: smallView, camera: restingCamera)
    #expect(certifiedStartRefusal(markStart: certified, policy: .controlFull, revision: Revision(3))
        == "window 1 took revision 3 of its board, which has no marks, after the marks of revision 2 were named ready for the path's first camera")
    #expect(certifiedStartRefusal(markStart: nil, policy: .controlFull, revision: Revision(1)) == nil)
    #expect(certifiedStartRefusal(markStart: certified, policy: .full, revision: Revision(3)) == nil)
    #expect(certifiedStartRefusal(markStart: certified, policy: .coarse, revision: Revision(3)) == nil)
}


/// Window 1's update `update` of a marked b run, presented `presented` ms after the media clock's 10 s
/// mark, the camera at `scale` from the origin and moving unless `moving` is false: its marks drawn
/// from `revision` over `regions`, its frame ended by the GPU as `completion` says.
private func markedFrame(
    _ update: Int, presentedAt presented: Double, regions: [MarkRegion], revision: DisplayedRevision = .revision(2),
    completion: FrameCompletion = .succeeded, moving: Bool = true, scale: Double = 2.01
) -> FrameRecord {
    var record = frame(update, presentedAt: presented, scale: scale)
    record.moving = moving
    record.overlay = OverlayFrame(displayedRevision: revision, completion: completion, regions: regions)
    return record
}

/// A b run on revision 2 of a board whose bounds are [0, 240) square, in a view 484 device pixels
/// square, its path from 0 to 1,000 ms, its tail complete through its last frame.
private func markedLog(_ frames: [FrameRecord], policy: MarkPolicy = .coarse) -> BenchLog {
    var run = log(frames, path: (0, 1000))
    run.scenario = "b"
    run.markPolicy = policy
    run.markedBoard = MarkedBoard(
        revision: 2, bounds: SceneBox(minX: 0, minY: 0, maxX: 240, maxY: 240), deviceWidth: 484, deviceHeight: 484)
    run.markRecovery = .complete(lastUpdate: frames.map(\.update).max() ?? 0)
    return run
}

/// The square `side` scene pixels wide from (`x`, `y`), drawn from a tile painted at `scale`.
private func region(_ x: Double, _ y: Double, _ side: Double, scale: Double) -> MarkRegion {
    MarkRegion(rect: SceneBox(minX: x, minY: y, maxX: x + side, maxY: y + side), sourceScale: scale)
}

/// The lines bench-report prints about `run`'s marks, and its exit status.
private func markLines(_ run: BenchLog, in folder: TemporaryFolder) throws -> (status: Int32, lines: [String]) {
    try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
    let result = try runProduct("bench-report", ["run.json"], in: folder)
    return (result.status, result.stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix("marks") })
}

@Test("The regions a frame drew marks over cover the board in view exactly once, or leave part of it uncovered, or are invalid: outside it, not finite, without area, or over one another, whatever their total area")
func policyAndCoverageRegions() {
    let eight = SceneBox(minX: 0, minY: 0, maxX: 8, maxY: 8)
    let quarters = [region(0, 0, 4, scale: 1), region(4, 0, 4, scale: 1), region(0, 4, 4, scale: 1)]
    #expect(markCoverage(of: quarters + [region(4, 4, 4, scale: 1)], over: eight) == .exact)
    #expect(markCoverage(of: quarters, over: eight) == .holes(missing: 16, area: 64))
    #expect(markCoverage(of: [], over: eight) == .holes(missing: 64, area: 64))
    // Four quarters, 64 in all, the upper-left one twice: the bottom-right is uncovered.
    #expect(markCoverage(of: quarters + [region(0, 0, 4, scale: 1)], over: eight) == .invalid("regions overlap"))
    // The whole square and its upper-left quarter again: no hole, and 16 covered twice.
    #expect(markCoverage(of: [region(0, 0, 8, scale: 1), region(0, 0, 4, scale: 1)], over: eight) == .invalid("regions overlap"))
    #expect(markCoverage(of: [region(0, 0, 8, scale: 1), region(8, 0, 1, scale: 1)], over: eight)
        == .invalid("region (8, 0)-(9, 1) reaches outside the board in view, (0, 0)-(8, 8)"))
    let notFinite = MarkRegion(rect: SceneBox(minX: 0, minY: 0, maxX: .nan, maxY: 8), sourceScale: 1)
    #expect(markCoverage(of: [notFinite], over: eight) == .invalid("region (0, 0)-(nan, 8) is not a finite rectangle with an area"))
    #expect(markCoverage(of: [region(4, 4, 0, scale: 1)], over: eight)
        == .invalid("region (4, 4)-(4, 4) is not a finite rectangle with an area"))
    // A frame that shows none of the board covers it with no region.
    #expect(markCoverage(of: [], over: nil) == .exact)
    #expect(markCoverage(of: [region(0, 0, 4, scale: 1)], over: nil) == .invalid("1 region over a frame that shows none of the board"))
}

@Test("Two regions over one point are invalid though the same strip also leaves part of the board uncovered")
func policyAndCoverageOverlapBesideAHole() {
    let eight = SceneBox(minX: 0, minY: 0, maxX: 8, maxY: 8)
    let quarter = region(0, 0, 4, scale: 1)
    #expect(markCoverage(of: [quarter], over: eight) == .holes(missing: 48, area: 64))
    #expect(markCoverage(of: [quarter, quarter], over: eight) == .invalid("regions overlap"))
    // The lower of two regions that overlap in part starts inside the upper one.
    let tall = MarkRegion(rect: SceneBox(minX: 0, minY: 0, maxX: 4, maxY: 6), sourceScale: 1)
    let low = MarkRegion(rect: SceneBox(minX: 0, minY: 4, maxX: 4, maxY: 7), sourceScale: 1)
    #expect(markCoverage(of: [tall, low], over: eight) == .invalid("regions overlap"))
}

@Test("In a run with marks each update in motion draws the revision measured, from a frame the GPU finished, over the board in view exactly once; only a tile one scale below the one the camera needs proves coarse, not a coarser one standing in; a missing fact is named by its update and the misses before it stand")
func policyAndCoverageUpdates() throws {
    // At 2.01x a 484 x 484 view shows the whole board, [0, 240) square. The camera needs 4x tiles; a
    // coarse frame draws 2x ones, a cell of which is the whole board, or four 4x ones.
    let quarter = { (x: Double, y: Double) in region(x, y, 120, scale: 4) }
    let whole = region(0, 0, 240, scale: 2)
    let frames = [
        markedFrame(0, presentedAt: 0, regions: [whole]),
        markedFrame(1, presentedAt: 8, regions: [region(0, 0, 240, scale: 1)]),
        markedFrame(2, presentedAt: 17, regions: [quarter(0, 0), quarter(120, 0), quarter(0, 120)]),
        markedFrame(3, presentedAt: 25, regions: []),
        markedFrame(4, presentedAt: 33, regions: [quarter(0, 0), quarter(120, 0), quarter(0, 120), quarter(0, 0)]),
        markedFrame(5, presentedAt: 42, regions: [whole], revision: .revision(1)),
        markedFrame(6, presentedAt: 50, regions: [whole], completion: .failed),
        markedFrame(7, presentedAt: 58, regions: [], revision: .none),
        // At rest the camera's stops judge the marks, not this.
        markedFrame(8, presentedAt: 67, regions: [], moving: false),
    ]
    let misses = [
        MarkMiss(update: 2, reason: "left 58081 of 232324 device pixels of the board in view without marks"),
        MarkMiss(update: 3, reason: "left 232324 of 232324 device pixels of the board in view without marks"),
        MarkMiss(update: 4, reason: "regions overlap"),
        MarkMiss(update: 5, reason: "drew revision 1, not 2"),
        MarkMiss(update: 6, reason: "its frame failed on the GPU"),
        MarkMiss(update: 7, reason: "drew no marks, not revision 2"),
    ]
    #expect(markedLog(frames).markEvidence()
        == .marked(MarkJudgement(policy: .coarse, missing: nil, misses: misses, updatesInMotion: 8, coarseUpdates: 1)))
    // Only the 1x tile stands in for the 4x cells: covered, and not coarse.
    #expect(markedLog([frames[1]]).markEvidence()
        == .marked(MarkJudgement(policy: .coarse, missing: nil, misses: [], updatesInMotion: 1, coarseUpdates: 0)))

    func missing(_ change: (inout FrameRecord) -> Void) -> String? {
        var changed = frames
        // Update 7 with every fact, its marks passing: only the fact taken away is at issue.
        changed[7] = markedFrame(7, presentedAt: 58, regions: [whole])
        change(&changed[7])
        guard case .marked(let judged)? = markedLog(changed).markEvidence() else { return "not marked" }
        #expect(judged.misses == Array(misses.prefix(5)))
        return judged.missing
    }
    #expect(missing { $0.overlay = nil } == "update 7 has no record of its marks")
    #expect(missing { $0.moving = nil } == "update 7 does not say whether its camera moved")
    #expect(missing { $0.overlay?.displayedRevision = nil } == "update 7 does not name the revision of the marks it drew")
    #expect(missing { $0.overlay?.regions = nil } == "update 7 does not list the regions it drew marks over")
    #expect(missing { $0.overlay?.completion = nil } == "update 7 does not say whether the GPU finished its frame")
    #expect(missing { $0.overlay?.completion = .pending } == "update 7's frame had not completed on the GPU when the log was written")
    var unbounded = markedLog(frames)
    unbounded.markedBoard = nil
    #expect(unbounded.markEvidence() == .incomplete("the log does not give the board and view its marks played over"))
}

@Test("Marks are judged on the device pixels the screen shows: a cell whose strip in view covers no pixel centre is drawn by no tile and leaves no hole, and one pixel of the board in view under no tile is a hole")
func pixelSliver() {
    // At 2.01x from (-240, 0) a view 484 pixels square shows x 119.403..<360.199 of a board
    // [0, 480) x [0, 240). Its 4x cells are 120 wide: cell 3,0 starts at x 360, pixel 483.6, and
    // covers no pixel centre, so the frame draws three columns of tiles, cut at the view's left edge.
    let left = 240 / 2.01
    func tile(_ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) -> MarkRegion {
        MarkRegion(rect: SceneBox(minX: minX, minY: minY, maxX: maxX, maxY: maxY), sourceScale: 4)
    }
    let upper = [tile(left, 0, 120, 120), tile(120, 0, 240, 120), tile(240, 0, 360, 120)]
    let lower = [tile(left, 120, 120, 240), tile(120, 120, 240, 240)]
    func judged(_ regions: [MarkRegion]) -> MarkEvidence? {
        var frame = markedFrame(0, presentedAt: 0, regions: regions)
        frame.offsetX = -240
        var run = markedLog([frame], policy: .full)
        run.markedBoard = MarkedBoard(
            revision: 2, bounds: SceneBox(minX: 0, minY: 0, maxX: 480, maxY: 240), deviceWidth: 484, deviceHeight: 484)
        return run.markEvidence()
    }
    #expect(judged(upper + lower + [tile(240, 120, 360, 240)])
        == .marked(MarkJudgement(policy: .full, missing: nil, misses: [], updatesInMotion: 1, coarseUpdates: 0)))
    // The last tile in two parts that leave out the pixel at column 483, row 481: y 239.5 is pixel
    // 480.895, row 481, and x 359.5 is pixel 482.095, column 483.
    let holed = [tile(240, 120, 360, 239.5), tile(240, 239.5, 359.5, 240)]
    let miss = MarkMiss(update: 0, reason: "left 1 of 233288 device pixels of the board in view without marks")
    #expect(judged(upper + lower + holed)
        == .marked(MarkJudgement(policy: .full, missing: nil, misses: [miss], updatesInMotion: 1, coarseUpdates: 0)))
}

@Test("Each region a frame drew comes from one tile: its scale is one tiles are painted at, it lies within one cell of that scale, cells left of and above the origin included, and it covers at least one device pixel")
func policyAndCoverageSources() {
    // At 2.01x the view shows the whole board, [0, 240) square, on pixels [0, 482) square; 4x cells are 120 wide.
    let quarter = { (x: Double, y: Double) in region(x, y, 120, scale: 4) }
    func box(_ minX: Double, _ maxX: Double, scale: Double = 4) -> MarkRegion {
        MarkRegion(rect: SceneBox(minX: minX, minY: 0, maxX: maxX, maxY: 120), sourceScale: scale)
    }
    func misses(_ regions: [MarkRegion]) -> [String] {
        guard case .marked(let judged)? = markedLog([markedFrame(0, presentedAt: 0, regions: regions)], policy: .full).markEvidence()
        else { return ["not marked"] }
        return judged.misses.map(\.reason)
    }
    let lower = [quarter(0, 120), quarter(120, 120)]
    #expect(misses([quarter(0, 0), quarter(120, 0)] + lower) == [])
    // The three upper regions cover pixels [0, 239), [239, 243) and [243, 482) once; the middle one crosses x 120.
    #expect(misses([box(0, 119), box(119, 121), box(121, 240)] + lower)
        == ["region (119, 0)-(121, 120) reaches outside one tile at 4x, a square 120 scene pixels wide"])
    #expect(misses([region(0, 0, 240, scale: 4)])
        == ["region (0, 0)-(240, 240) reaches outside one tile at 4x, a square 120 scene pixels wide"])
    for scale in [3, 64, 0, -4, Double.nan] {
        #expect(misses([box(0, 120, scale: scale), quarter(120, 0)] + lower)
            == ["region (0, 0)-(120, 120) comes from a tile at \(reportNumber(scale))x, which is no scale tiles are painted at"])
    }
    // x 0.1 is pixel 0.201: the strip left of it covers no pixel centre.
    #expect(misses([box(0, 0.1), box(0.1, 120), quarter(120, 0)] + lower) == ["region (0, 0)-(0.1, 120) covers no device pixel"])

    // A board from (-240, -240) at 1x, the view's corner 240 pixels in: its 1x cells are 480 wide, four meeting at the origin.
    func around(_ regions: [MarkRegion]) -> [String] {
        var frame = markedFrame(0, presentedAt: 0, regions: regions, scale: 1)
        (frame.offsetX, frame.offsetY) = (240, 240)
        var run = markedLog([frame], policy: .full)
        run.markedBoard = MarkedBoard(
            revision: 2, bounds: SceneBox(minX: -240, minY: -240, maxX: 240, maxY: 240), deviceWidth: 484, deviceHeight: 484)
        guard case .marked(let judged)? = run.markEvidence() else { return ["not marked"] }
        return judged.misses.map(\.reason)
    }
    let below = [region(-240, 0, 240, scale: 1), region(0, 0, 240, scale: 1)]
    #expect(around([region(-240, -240, 240, scale: 1), region(0, -240, 240, scale: 1)] + below) == [])
    let across = MarkRegion(rect: SceneBox(minX: -240, minY: -240, maxX: 240, maxY: 0), sourceScale: 1)
    #expect(around([across] + below) == ["region (-240, -240)-(240, 0) reaches outside one tile at 1x, a square 480 scene pixels wide"])
}

@Test("A run whose updates in motion never show the board draws no tile in them: it proves no workload, and its marks are not judged; one such update beside others that show the board changes nothing")
func policyAndCoverageOffBoard() throws {
    let folder = try TemporaryFolder()
    let whole = region(0, 0, 240, scale: 2)
    // From (1000, 0) at 2.01x the view shows x -497.5..<-256.7: none of the board, [0, 240) square.
    var away = markedFrame(0, presentedAt: 0, regions: [])
    away.offsetX = 1000
    var next = away
    next.update = 1
    let board = "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels"
    #expect(try markLines(markedLog([away, next], policy: .full), in: folder) == (0, [
        "marks: scenario b, policy full", board, "marks not judged: no update in motion showed the board",
    ]))
    #expect(try markLines(markedLog([away, markedFrame(1, presentedAt: 8, regions: [whole])], policy: .full), in: folder) == (0, [
        "marks: scenario b, policy full", board, "marks pass",
    ]))
    // A region over a frame that shows none of the board is a tile drawn where there is nothing to draw.
    away.overlay?.regions = [whole]
    #expect(try markLines(markedLog([away, next], policy: .full), in: folder) == (0, [
        "marks: scenario b, policy full", board, "marks: update 0 1 region over a frame that shows none of the board", "marks FAIL",
    ]))
}

@Test("What a log lacks never hides what it shows: an update the GPU failed stays a failure when the same update, a later one or the log itself lacks a fact, a tile's scale and how the tail ended included, and the fact is named beside it")
func policyAndCoverageFailureBesideMissing() throws {
    let folder = try TemporaryFolder()
    let whole = region(0, 0, 240, scale: 2)
    let board = "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels"
    let frames = [
        markedFrame(0, presentedAt: 0, regions: [whole]), markedFrame(1, presentedAt: 8, regions: [whole]),
        markedFrame(2, presentedAt: 17, regions: [whole], moving: false),
    ]
    // Update 1 failed on the GPU and has no list of regions.
    var same = markedLog(frames)
    same.frames[1].overlay?.completion = .failed
    same.frames[1].overlay?.regions = nil
    #expect(try markedReport(same, in: folder) == rejection(
        "window 1 update 1 overlay.regions: mark evidence incomplete",
        lines: ["marks: update 1 its frame failed on the GPU", "marks FAIL"]))
    // Update 0 failed; update 1's one region has no sourceScale in the JSON.
    var earlier = markedLog(frames)
    earlier.frames[0].overlay?.completion = .failed
    let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(earlier)) as? [String: Any])
    var logged = try #require(json["frames"] as? [[String: Any]])
    var overlay = try #require(logged[1]["overlay"] as? [String: Any])
    var regions = try #require(overlay["regions"] as? [[String: Any]])
    #expect(regions[0].removeValue(forKey: "sourceScale") as? Double == 2)
    overlay["regions"] = regions
    logged[1]["overlay"] = overlay
    var unscaled = json
    unscaled["frames"] = logged
    try JSONSerialization.data(withJSONObject: unscaled).write(to: folder.url.appending(path: "run.json"))
    let result = try runProduct("bench-report", ["run.json"], in: folder)
    #expect(result.stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix("marks") } == [
        "marks: update 0 its frame failed on the GPU", "marks FAIL",
    ])
    #expect(result.stderr == "bench-report: invalid marked log: window 1 update 1 overlay.regions[0].sourceScale: mark evidence incomplete\n")
    #expect(result.status == 1)
    // Update 0 failed, and the log does not say how its tail ended.
    var open = earlier
    open.markRecovery = nil
    #expect(try markedReport(open, in: folder) == rejection(
        "window 1 update 0 markRecovery: mark evidence incomplete",
        lines: ["marks: update 0 its frame failed on the GPU", "marks FAIL"]))
}

@Test("bench-report names a b or c log's marks: the policy, each update in motion that fails, how often a coarse run drew coarse, and a verdict; a control measures none, a log from before marks were measured says so, a run that wrote <log>.failed is not judged, and a log with them round-trips")
func policyAndCoverageLogs() throws {
    let folder = try TemporaryFolder()
    // A b log written before marks were measured: none of their fields.
    let frameJSON = { (update: Int, time: Double) in
        """
        {"window":1,"update":\(update),"target":\(time - 0.004),"presentation":\(time),"callback":\(time - 0.012),\
        "encodeStart":\(time - 0.012),"encodeEnd":\(time - 0.011),"presentReturned":\(time - 0.011),"presented":\(time),\
        "gpuStart":\(time - 0.01),"gpuEnd":\(time - 0.009),"resumed":\(update == 0),"scale":0.25,"offsetX":0,"offsetY":0,\
        "placements":300,"visible":300,"drawn":300,"sharp":300,"labelsVisible":300,"labelsDrawn":300,"uploads":0,\
        "uploadBytes":0,"allocated":1000000}
        """
    }
    let old = """
        {"scenario":"b","clock":{"wall":1000000,"media":0},"measuredWindow":1,"path":{"start":10,"end":10.1},\
        "windowsAtPathStart":[1],"mainThreadBusy":[],"skipped":[],"made":[],"events":[],\
        "frames":[\(frameJSON(0, 10)),\(frameJSON(1, 10.1))]}
        """
    let legacy = try JSONDecoder().decode(BenchLog.self, from: Data(old.utf8))
    #expect(legacy.markEvidence() == .notLogged)
    #expect(try markLines(legacy, in: folder) == (0, ["marks: scenario b, policy not logged", "marks: mark evidence not logged"]))
    var other = legacy
    other.scenario = "a"
    #expect(other.markEvidence() == nil)
    #expect(try markLines(other, in: folder) == (0, []))

    var control = legacy
    control.markPolicy = .controlFull
    control.markRecovery = .unmarked
    control.frames = control.frames.map { var frame = $0; frame.moving = false; return frame }
    #expect(control.markEvidence() == .control)
    #expect(try markLines(control, in: folder) == (0, ["marks: scenario b, policy controlFull", "marks: unmarked control"]))
    control.frames[1].moving = nil
    #expect(control.markEvidence() == .incomplete("update 1 does not say whether its camera moved"))
    // Only a wholly old log is not logged: any new field asks for the rest.
    var partial = legacy
    partial.frames[0].moving = true
    #expect(partial.markEvidence() == .incomplete("the log does not name the policy window 1's marks played"))

    let whole = region(0, 0, 240, scale: 2)
    var marked = markedLog([
        markedFrame(0, presentedAt: 0, regions: [whole]), markedFrame(1, presentedAt: 8, regions: [], revision: .none),
        markedFrame(2, presentedAt: 17, regions: [whole], moving: false),
    ])
    let encoded = try JSONEncoder().encode(marked)
    #expect(try JSONDecoder().decode(BenchLog.self, from: encoded) == marked)
    #expect(String(decoding: encoded, as: UTF8.self).contains("\"displayedRevision\":\"none\""))
    #expect(try markLines(marked, in: folder) == (0, [
        "marks: scenario b, policy coarse", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels",
        "marks: update 1 drew no marks, not revision 2",
        "marks: coarse tiles drawn in 1 of 2 updates in motion", "marks FAIL",
    ]))
    marked.frames[1] = markedFrame(1, presentedAt: 8, regions: [whole])
    #expect(try markLines(marked, in: folder) == (0, [
        "marks: scenario b, policy coarse", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels",
        "marks: coarse tiles drawn in 2 of 2 updates in motion", "marks pass",
    ]))
    marked.frames[1].overlay = nil
    #expect(try markedReport(marked, in: folder) == rejection("window 1 update 1 overlay: mark evidence incomplete"))
    // A proven miss stands beside what the log lacks.
    var missed = marked
    missed.frames[0].overlay?.displayedRevision = DisplayedRevision.none
    #expect(try markedReport(missed, in: folder) == rejection(
        "window 1 update 1 overlay: mark evidence incomplete", lines: ["marks: update 0 drew no marks, not revision 2", "marks FAIL"]))
    let quarters = [region(0, 0, 120, scale: 4), region(120, 0, 120, scale: 4), region(0, 120, 120, scale: 4), region(120, 120, 120, scale: 4)]
    marked.frames[1] = markedFrame(1, presentedAt: 8, regions: quarters)
    #expect(try markLines(marked, in: folder) == (0, [
        "marks: scenario b, policy coarse", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels",
        "marks: coarse tiles drawn in 1 of 2 updates in motion", "marks pass",
    ]))
    // Every tile drawn at 4x, the scale the camera needs.
    for index in marked.frames.indices {
        let regions = marked.frames[index].overlay?.regions ?? []
        marked.frames[index].overlay?.regions = regions.flatMap { $0.sourceScale == 4 ? [$0] : quarters }
    }
    #expect(try markLines(marked, in: folder) == (0, [
        "marks: scenario b, policy coarse", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels",
        "marks: coarse tiles drawn in 0 of 2 updates in motion",
        "marks not judged: a coarse run that never drew coarse tiles in motion",
    ]))
    marked.markPolicy = .full
    #expect(try markLines(marked, in: folder) == (0, ["marks: scenario b, policy full", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels", "marks pass"]))
    // The run wrote <log>.failed after its path started: nothing it measured counts.
    try Data("4321\nwindow 1 took revision 3 of its board during the path\n".utf8).write(to: folder.url.appending(path: "run.json.failed"))
    let failed = try markLines(marked, in: folder)
    #expect(failed == (1, [
        "marks: scenario b, policy full", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels",
        "marks not judged, the run wrote run.json.failed",
    ]))
}


/// Window 1's update `update` of a b run on revision 2 of the [0, 240) board, `ms` after the 10 s mark,
/// its camera at 2x, where it needs 2x tiles: at rest from the origin, or moving at (1, 0). Its marks
/// cover the whole board from a tile painted at `tile`x; `dropped` it never reached the screen.
private func heldFrame(
    _ update: Int, at ms: Double, tile: Double, moving: Bool = false, completion: FrameCompletion = .succeeded,
    dropped: Bool = false
) -> FrameRecord {
    var record = markedFrame(
        update, presentedAt: ms, regions: [region(0, 0, 240, scale: tile)], completion: completion, moving: moving, scale: 2)
    record.offsetX = moving ? 1 : 0
    if dropped {
        record.presented = 0
    }
    return record
}

/// A full b run of `frames` on that board, its path from the 10 s mark to 200 ms after it.
private func heldLog(_ frames: [FrameRecord]) -> BenchLog {
    var run = markedLog(frames, policy: .full)
    run.path = PathSpan(start: 10, end: 10 + 200.0 / 1000)
    return run
}

/// Moving at 0; at rest from 100, confirmed at 110; 1x tiles, coarser than the 2x the camera needs,
/// until `full`; 2x tiles at 150 in a frame dropped.
private func recoveringFrames(fullAt full: Double) -> [FrameRecord] {
    [
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: full <= 100 ? 2 : 1),
        heldFrame(2, at: 110, tile: full <= 110 ? 2 : 1), heldFrame(3, at: 150, tile: 2, dropped: true),
        heldFrame(4, at: 200, tile: full <= 200 ? 2 : 1), heldFrame(5, at: max(full, 210), tile: 2), heldFrame(6, at: 400, tile: 2),
    ]
}

@Test("The frames of a recovering hold reach the screen in the order of their updates, whenever its full marks come: at 100, 350 or 351 ms")
func presentedRecoveryFixtureOrder() {
    for full in [100.0, 350, 351] {
        let shown = recoveringFrames(fullAt: full).sorted { $0.update < $1.update }.compactMap(\.presented).filter { $0 > 0 }
        #expect(shown == shown.sorted(), "full marks at \(full) ms")
    }
    #expect(recoveringFrames(fullAt: 100).map(\.presented) == [10, 10.1, 10.11, 0, 10.2, 10.21, 10.4])
}

@Test("A hold recovers at the first frame on screen that draws full marks: within 250 ms of its first frame at rest it passes, 250 ms included, later it misses, and a frame drawn full that never reached the screen does not count")
func presentedRecoveryHolds() {
    func holds(fullAt full: Double) -> [MarkHold]? {
        heldLog(recoveringFrames(fullAt: full)).markHolds()
    }
    let start = 10 + 100.0 / 1000
    #expect(holds(fullAt: 350) == [MarkHold(update: 1, start: start, outcome: .recovered(microseconds: 250_000))])
    #expect(holds(fullAt: 351) == [MarkHold(update: 1, start: start, outcome: .missed(firstFull: 251_000))])
    #expect(holds(fullAt: 100) == [MarkHold(update: 1, start: start, outcome: .recovered(microseconds: 0))])
}

@Test("A hold with no frame drawing full marks within 250 ms misses; one whose frames from 250 ms on lack their GPU completion, with no miss proven, is not known; a hold shorter than 250 ms is no hold; frames presented at the path's end belong to it, later ones do not")
func presentedRecoveryUnknown() {
    let moving = heldFrame(0, at: 0, tile: 1, moving: true)
    let rest = [heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1), heldFrame(4, at: 200, tile: 1)]
    let start = 10 + 100.0 / 1000
    #expect(heldLog([moving] + rest + [heldFrame(5, at: 350, tile: 1), heldFrame(6, at: 400, tile: 1)]).markHolds()
        == [MarkHold(update: 1, start: start, outcome: .missed(firstFull: nil))])
    let unknown = heldLog([moving] + rest + [
        heldFrame(5, at: 350, tile: 2, completion: .pending), heldFrame(6, at: 400, tile: 2, completion: .pending),
    ])
    #expect(unknown.markHolds() == [MarkHold(
        update: 1, start: start, outcome: .unknown("update 5's frame had not completed on the GPU when the log was written"))])
    #expect(heldLog([moving] + rest + [heldFrame(5, at: 300, tile: 1, moving: true)]).markHolds() == [])
    // The path ends at 200 ms.
    #expect(unknown.pathFrames.map(\.update) == [0, 1, 2, 4])
}

@Test("A hold is judged on its times as logged, against its start plus 250 ms: full marks 400 ns late miss though they print as 250.000 ms, a rest 400 ns short of 250 ms is no hold, and frames at rest from the path's start, with no motion before them, are none either")
func presentedRecoveryStops() {
    let start = [
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 200, tile: 1),
    ]
    let hold = { (outcome: MarkHold.Outcome) in [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: outcome)] }
    #expect(heldLog(start + [heldFrame(4, at: 350, tile: 2)]).markHolds() == hold(.recovered(microseconds: 250_000)))
    #expect(heldLog(start + [heldFrame(4, at: 350.0004, tile: 2)]).markHolds() == hold(.missed(firstFull: 250_000)))
    // The first rest lasts 249.9996 ms; the camera moves at 350 ms and rests from 400 to 650 ms, already full.
    let short = heldLog(start + [
        heldFrame(4, at: 349.9996, tile: 2), heldFrame(5, at: 350, tile: 2, moving: true), heldFrame(6, at: 400, tile: 2),
        heldFrame(7, at: 410, tile: 2), heldFrame(8, at: 650, tile: 2),
    ])
    #expect(short.markHolds() == [MarkHold(update: 6, start: 10 + 400.0 / 1000, outcome: .recovered(microseconds: 0))])
    let still = heldLog([heldFrame(0, at: 0, tile: 2), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 200, tile: 2), heldFrame(3, at: 300, tile: 2)])
    #expect(still.markHolds() == [])
}

@Test("A hold's time is not known when a frame that may have drawn full marks first has no presentation time or GPU completion yet, when the marks it shows change revision, or when it shows none of the board; a frame known to be dropped hides nothing")
func presentedRecoveryDoubt() {
    let hold = { (outcome: MarkHold.Outcome) in [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: outcome)] }
    // Update 3 drew full marks for 150 ms; the next full frame came at 351 ms.
    var frames = [
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 150, tile: 2, dropped: true), heldFrame(4, at: 200, tile: 1), heldFrame(5, at: 351, tile: 2),
    ]
    #expect(heldLog(frames).markHolds() == hold(.missed(firstFull: 251_000)))
    frames[3].presented = nil
    #expect(heldLog(frames).markHolds()
        == hold(.unknown("update 3 has no presentedTime: its presented handler had not run when the log was written")))
    // The same frame drew 1x tiles, short of full: whenever it reached the screen, the miss stands.
    frames[3] = heldFrame(3, at: 150, tile: 1)
    frames[3].presented = nil
    #expect(heldLog(frames).markHolds() == hold(.missed(firstFull: 251_000)))

    // The first frame at rest drew full marks and the GPU had not finished it; the next one did, 10 ms on.
    let pending = heldLog([
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 2, completion: .pending),
        heldFrame(2, at: 110, tile: 2), heldFrame(3, at: 200, tile: 2), heldFrame(4, at: 400, tile: 2),
    ])
    #expect(pending.markHolds() == hold(.unknown("update 1's frame had not completed on the GPU when the log was written")))

    // Full at once, then revision 1 at the frame that confirms the rest.
    var changed = [
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 200, tile: 2), heldFrame(4, at: 400, tile: 2),
    ]
    changed[2].overlay?.displayedRevision = .revision(1)
    #expect(heldLog(changed).markHolds() == hold(.unknown("update 2 drew revision 1, not 2: the marks changed during the hold")))

    // At rest from (1000, 0) the view shows none of the board, and no tile is drawn.
    let away = [1: 100.0, 2: 110, 3: 400].sorted { $0.key < $1.key }.map { update, ms in
        var frame = heldFrame(update, at: ms, tile: 2)
        frame.offsetX = 1000
        frame.overlay?.regions = []
        return frame
    }
    #expect(heldLog([heldFrame(0, at: 0, tile: 1, moving: true)] + away).markHolds()
        == hold(.unknown("update 1 shows none of the board, so it draws no marks to judge")))
}

@Test("bench-report gives each hold of a run with marks, how long it took to draw full marks, the worst, and a verdict: a miss fails, a hold not known or no hold at all gives none, and a run that wrote <log>.failed is not judged; a log from before marks were measured has no recovery lines")
func presentedRecoveryReport() throws {
    let folder = try TemporaryFolder()
    func lines(_ run: BenchLog) throws -> (status: Int32, lines: [String]) {
        try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
        let result = try runProduct("bench-report", ["run.json"], in: folder)
        return (result.status, result.stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix("recovery") })
    }
    let moving = heldFrame(0, at: 0, tile: 1, moving: true)
    let rest = [heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1), heldFrame(4, at: 200, tile: 1)]
    let hold = "recovery: hold at update 1, +0.100 s from path start:"
    #expect(try lines(heldLog([moving] + rest + [heldFrame(5, at: 350, tile: 2), heldFrame(6, at: 400, tile: 2)])) == (0, [
        "\(hold) full marks after 250.000 ms", "recovery: worst 250.000 ms over 1 hold", "recovery pass",
    ]))
    #expect(try lines(heldLog([moving] + rest + [heldFrame(5, at: 351, tile: 2), heldFrame(6, at: 400, tile: 2)])) == (0, [
        "\(hold) no full marks within 250 ms, first after 251.000 ms", "recovery: worst 251.000 ms over 1 hold", "recovery FAIL",
    ]))
    #expect(try lines(heldLog([moving] + rest + [heldFrame(5, at: 350, tile: 1), heldFrame(6, at: 400, tile: 1)])) == (0, [
        "\(hold) no full marks within 250 ms, nor after", "recovery: worst never over 1 hold", "recovery FAIL",
    ]))
    // The tail timed out with updates 5 and 6 still on the GPU: a pending frame has no GPU times.
    var unknown = heldLog([moving] + rest + [
        heldFrame(5, at: 350, tile: 2, completion: .pending), heldFrame(6, at: 400, tile: 2, completion: .pending),
    ])
    unknown.markRecovery = .timeout
    for index in [4, 5] {
        (unknown.frames[index].gpuStart, unknown.frames[index].gpuEnd) = (nil, nil)
    }
    #expect(try lines(unknown) == (0, [
        "\(hold) not known: update 5's frame had not completed on the GPU when the log was written",
        "recovery: worst not known over 1 hold", "recovery not judged",
    ]))
    #expect(try lines(heldLog([moving] + rest)) == (0, ["recovery: no hold of 250 ms", "recovery not judged"]))
    var before = log([frame(0, presentedAt: 0), frame(1, presentedAt: 100)], path: (0, 100))
    before.scenario = "b"
    #expect(before.markHolds() == nil)
    #expect(try lines(before) == (0, []))
    try Data("4321\nwindow 1's view changed during the path\n".utf8).write(to: folder.url.appending(path: "run.json.failed"))
    #expect(try lines(unknown) == (1, [
        "\(hold) not known: update 5's frame had not completed on the GPU when the log was written",
        "recovery: worst not known over 1 hold", "recovery not judged, the run wrote run.json.failed",
    ]))
}


@Test("bench-report gives no worst time when a hold's time is not known: a known time of another hold does not stand in for it; a hold that never drew full marks stays the worst")
func presentedRecoveryWorst() throws {
    let folder = try TemporaryFolder()
    func lines(_ run: BenchLog) throws -> [String] {
        try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
        let result = try runProduct("bench-report", ["run.json"], in: folder)
        return result.stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix("recovery") }
    }
    // A hold from 100 ms full after 10 ms; motion at 360 ms; a hold from 400 ms whose only full frames, at 650 and 700 ms, the GPU had not finished.
    let first = [
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2), heldFrame(4, at: 360, tile: 2, moving: true),
    ]
    let second = [heldFrame(5, at: 400, tile: 1), heldFrame(6, at: 410, tile: 1), heldFrame(7, at: 500, tile: 1)]
    // The tail timed out with updates 8 and 9 still on the GPU: a pending frame has no GPU times.
    var unknown = heldLog(first + second + [
        heldFrame(8, at: 650, tile: 2, completion: .pending), heldFrame(9, at: 700, tile: 2, completion: .pending),
    ])
    unknown.markRecovery = .timeout
    for index in [8, 9] {
        (unknown.frames[index].gpuStart, unknown.frames[index].gpuEnd) = (nil, nil)
    }
    #expect(try lines(unknown) == [
        "recovery: hold at update 1, +0.100 s from path start: full marks after 10.000 ms",
        "recovery: hold at update 5, +0.400 s from path start: not known: update 8's frame had not completed on the GPU when the log was written",
        "recovery: worst not known over 2 holds", "recovery not judged",
    ])
    let never = heldLog(first + second + [heldFrame(8, at: 650, tile: 1), heldFrame(9, at: 700, tile: 1)])
    #expect(try lines(never) == [
        "recovery: hold at update 1, +0.100 s from path start: full marks after 10.000 ms",
        "recovery: hold at update 5, +0.400 s from path start: no full marks within 250 ms, nor after",
        "recovery: worst never over 2 holds", "recovery FAIL",
    ])
}

@Test("Neither verdict on a run's marks is a pass when the run is void or incomplete, its tail timed out or is not named, a frame it needs has no presentation time, or its board is not the fixture's revision 2; a failure the log proves stays a failure, and a timeout gets a line of its own")
func presentedRecoveryRunValidity() throws {
    let folder = try TemporaryFolder()
    func report(_ run: BenchLog) throws -> (status: Int32, lines: [String]) {
        try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
        let result = try runProduct("bench-report", ["run.json"], in: folder)
        return (result.status, result.stdout.split(separator: "\n").map(String.init).filter {
            $0.hasPrefix("marks") || $0.hasPrefix("recovery") || $0.hasPrefix("mark tail")
        })
    }
    // In motion at 0 ms, at rest and full from 100 ms to 350 ms: marks pass and the hold recovers at once.
    let valid = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2),
    ])
    let head = ["marks: scenario b, policy full", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels"]
    let hold = [
        "recovery: hold at update 1, +0.100 s from path start: full marks after 0.000 ms", "recovery: worst 0.000 ms over 1 hold",
    ]
    #expect(try report(valid) == (0, head + ["marks pass"] + hold + ["recovery pass"]))

    var void = valid
    void.events = [BenchEvent(time: 10.05, window: nil, kind: .screensChanged, detail: "")]
    #expect(try report(void) == (0, head + ["marks not judged: the run is void"] + hold + ["recovery not judged"]))
    var incomplete = valid
    (incomplete.frames[1].gpuStart, incomplete.frames[1].gpuEnd) = (0, 0)
    #expect(try report(incomplete) == (0, head + ["marks not judged: the run is incomplete"] + hold + ["recovery not judged"]))
    var timedOut = valid
    timedOut.markRecovery = .timeout
    #expect(try report(timedOut) == (0, head + ["marks not judged: the log was written before window 1's tail settled"]
        + hold + ["recovery not judged", "mark tail timeout"]))
    var unresolved = timedOut
    unresolved.frames[3].presented = nil
    #expect(try report(unresolved) == (0, head + ["marks not judged: the log was written before window 1's tail settled"] + [
        "recovery: no hold of 250 ms", "recovery not judged", "mark tail timeout",
    ]))
    // The same in the path, where a frame without a presentation time ends the report after these lines.
    unresolved.path = PathSpan(start: 10, end: 10.35)
    #expect(try report(unresolved).status == 1)
    #expect(try report(unresolved).lines.prefix(3) == head + ["marks not judged: the log was written before window 1's tail settled"])
    var unnamed = valid
    unnamed.markRecovery = nil
    #expect(try markedReport(unnamed, in: folder) == rejection("window 1 update 0 markRecovery: mark evidence incomplete"))
    var control = valid
    control.markedBoard?.revision = 1
    for index in control.frames.indices {
        control.frames[index].overlay?.displayedRevision = .revision(1)
    }
    #expect(try report(control) == (0, [
        head[0], "marks: board (0, 0)-(240, 240) at revision 1 in a view 484 x 484 device pixels",
        "marks not judged: the board's marks are revision 1, and the fixture's are revision 2",
    ] + hold + ["recovery not judged"]))

    // A void run whose update 0 drew no marks, and whose hold never drew full ones.
    var failed = void
    failed.frames[0].overlay?.displayedRevision = DisplayedRevision.none
    for index in 1...3 {
        failed.frames[index].overlay?.regions = [region(0, 0, 240, scale: 1)]
    }
    #expect(try report(failed) == (0, head + [
        "marks: update 0 drew no marks, not revision 2", "marks FAIL",
        "recovery: hold at update 1, +0.100 s from path start: no full marks within 250 ms, nor after",
        "recovery: worst never over 1 hold", "recovery FAIL",
    ]))
}

@Test("A miss proven by a frame on screen after the hold's 250 ms stays a miss when a later frame has no presentation time: updates reach the screen in order, so that frame came too late to recover in time")
func presentedRecoveryProvenMiss() {
    // 1x tiles on screen at 100, 110 and 351 ms; 2x at update 4, which has no presentation time, and at 400 ms.
    var frames = [
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 351, tile: 1), heldFrame(4, at: 360, tile: 2), heldFrame(5, at: 400, tile: 2),
    ]
    frames[4].presented = nil
    #expect(heldLog(frames).markHolds() == [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: .missedUnknownTime)])
}

@Test("A hold that drew full marks in time is not known to have recovered when a frame without a presentation time may have ended it or started it, or when a frame of it does not name the revision it drew")
func presentedRecoveryUncertainHold() {
    let hold = { (update: Int, ms: Double, reason: String) in
        [MarkHold(update: update, start: 10 + ms / 1000, outcome: .unknown(reason))]
    }
    let full = [
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2),
    ]
    var split = full
    split[2] = heldFrame(2, at: 200, tile: 2, moving: true)
    split[2].presented = nil
    #expect(heldLog(split).markHolds() == hold(1, 100, "update 2 has no presentedTime: it drew in motion or another camera, and may have ended the hold"))
    var start = full
    start[1].presented = nil
    start[3] = heldFrame(3, at: 360, tile: 2)
    #expect(heldLog(start).markHolds() == hold(2, 110, "update 1 has no presentedTime: the hold may have started with it"))
    var unnamed = full
    unnamed[2].overlay?.displayedRevision = nil
    #expect(heldLog(unnamed).markHolds() == hold(1, 100, "update 2 does not name the revision of the marks it drew"))
}

@Test("A hold follows a frame logged in motion: a camera that differs from the frame before with no motion logged, or a frame that does not say whether it moved, starts none")
func presentedRecoveryNeedsMotion() {
    var frames = [
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2),
    ]
    #expect(heldLog(frames).markHolds() == [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: .recovered(microseconds: 0))])
    // Update 0 keeps its camera, 1 device pixel from the rest's, and says it did not move.
    frames[0].moving = false
    #expect(heldLog(frames).markHolds() == [])
    frames[0].offsetX = 0
    frames[0].moving = nil
    #expect(heldLog(frames).markHolds() == [])
}

@Test("A hole the regions prove stays a miss when a region lacks its tile's scale, and marks of no revision stay a miss when the list of regions is missing: each beside the fact the log lacks")
func policyAndCoverageMissBesideMissingFact() {
    // At 2.01x the board covers 482 x 482 device pixels; the one region, its upper-left quarter, covers 241 x 241.
    let quarter = MarkRegion(rect: SceneBox(minX: 0, minY: 0, maxX: 120, maxY: 120), sourceScale: nil)
    var run = markedLog([
        markedFrame(0, presentedAt: 0, regions: [quarter]), markedFrame(1, presentedAt: 8, regions: [region(0, 0, 240, scale: 2)]),
    ])
    func judged() -> MarkJudgement? {
        if case .marked(let judged)? = run.markEvidence() { judged } else { nil }
    }
    #expect(judged()?.misses == [MarkMiss(update: 0, reason: "left 174243 of 232324 device pixels of the board in view without marks")])
    #expect(judged()?.missing == "update 0 does not give the scale of a tile it drew marks from")
    run.frames[0].overlay?.displayedRevision = DisplayedRevision.none
    run.frames[0].overlay?.regions = nil
    #expect(judged()?.misses == [MarkMiss(update: 0, reason: "drew no marks, not revision 2")])
    #expect(judged()?.missing == "update 0 does not list the regions it drew marks over")
}

@Test("bench-report rejects a log whose view is wider than any drawable before it places a mark: one line names the width, no verdict on its marks prints, and it exits with status 1")
func policyAndCoverageUnrepresentableView() throws {
    let folder = try TemporaryFolder()
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2),
    ])
    run.markedBoard?.deviceWidth = 1e20
    try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
    let result = try runProduct("bench-report", ["run.json"], in: folder)
    #expect(result.status == 1)
    #expect(result.stderr == "bench-report: invalid marked log: window 1 update 0 markedBoard.deviceWidth: outside (0, 16384]\n")
    #expect(result.stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix("marks") || $0.hasPrefix("recovery") } == [])
}

@Test("Neither verdict passes while a frame the log needs lacks a fact: a frame at the path's end past the tail's last update with no presentation time, a frame of the tail the GPU had not finished, a frame in motion that does not name its revision, and a frame of a complete tail with no presentation time")
func presentedRecoveryRequiredFrames() {
    let valid = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2),
    ])
    #expect(valid.markVerdictBar() == nil)
    // The path ends at 400 ms, at update 4, which the tail's last update, 3, leaves out.
    var past = valid
    past.path = PathSpan(start: 10, end: 10.4)
    past.frames.append(heldFrame(4, at: 400, tile: 2))
    past.frames[4].presented = nil
    #expect(past.markVerdictBar() == "update 4 has no presentedTime")
    var pending = valid
    pending.frames[3].overlay?.completion = .pending
    #expect(pending.markVerdictBar() == "update 3's frame had not completed on the GPU when the log was written")
    var unnamed = valid
    unnamed.frames[0].overlay?.displayedRevision = nil
    #expect(unnamed.markVerdictBar() == "update 0 does not name the revision of the marks it drew")
    var unresolved = valid
    unresolved.frames[3].presented = nil
    #expect(unresolved.markVerdictBar() == "update 3 has no presentedTime")
    var unflagged = valid
    unflagged.frames[2].moving = nil
    #expect(unflagged.markVerdictBar() == "update 2 does not say whether its camera moved")
}

@Test("A run with marks writes its log when the path's frames and the tail's frames have run their handlers, not when one of them has, or at the deadline with what is known; both ready at the deadline is complete")
func publishOnceDecision() {
    // The path ended at 12 s; the deadline is 14 s.
    #expect(publication(at: 12.1, deadline: 14, pathDone: true, recoveryDone: false) == .wait)
    #expect(publication(at: 12.1, deadline: 14, pathDone: false, recoveryDone: true) == .wait)
    #expect(publication(at: 12.4, deadline: 14, pathDone: true, recoveryDone: true) == .complete)
    #expect(publication(at: 13.9, deadline: 14, pathDone: false, recoveryDone: false) == .wait)
    #expect(publication(at: 14, deadline: 14, pathDone: true, recoveryDone: false) == .timeout)
    #expect(publication(at: 14, deadline: 14, pathDone: true, recoveryDone: true) == .complete)
}

@Test("The tail freezes the last update it needs only once every frame up to the final hold's 250 ms is known on screen or dropped: a frame that reaches the screen late with another camera splits the hold, and the run draws on until a hold of 250 ms follows it")
func publishOnceSplitHold() {
    // At rest with camera A at 2,000 ms and 2,250 ms; update 41, between them, drew another camera and has no presentation time yet.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 2000, tile: 2), heldFrame(41, at: 2100, tile: 2),
        heldFrame(42, at: 2250, tile: 2),
    ])
    run.path = PathSpan(start: 10, end: 12)
    run.markRecovery = nil
    run.frames[2].offsetX = 1
    run.frames[2].presented = nil
    var tail = MarkTail(deadline: 14)
    #expect(tail.poll(run, at: 12.3) == nil)
    #expect(tail.wantsFrames)
    run.frames[2].presented = 12.1
    #expect(run.lastRequiredUpdate() == nil)
    #expect(tail.poll(run, at: 12.4) == nil)
    #expect(tail.wantsFrames)
    run.frames.append(heldFrame(43, at: 2500, tile: 2))
    #expect(tail.poll(run, at: 12.6) == .complete(lastUpdate: 43))
    #expect(!tail.wantsFrames)
}

@Test("The last update the tail needs is never before the path's last: a hold that reaches 250 ms inside the path keeps every frame through the path's end, so a late recovery and a later frame without marks both show")
func publishOncePathPrefix() {
    // At rest from 1,000 ms with 1x tiles; 250 ms on at update 42; full marks first at 1,251 ms; the path ends at update 100.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 1000, tile: 1), heldFrame(42, at: 1250, tile: 1),
        heldFrame(43, at: 1251, tile: 2), heldFrame(100, at: 2000, tile: 2),
    ])
    run.path = PathSpan(start: 10, end: 12)
    run.markRecovery = nil
    #expect(run.lastRequiredUpdate() == 100)
    var tail = MarkTail(deadline: 14)
    run.markRecovery = tail.poll(run, at: 12.1)
    #expect(run.markRecovery == .complete(lastUpdate: 100))
    #expect(run.markHolds() == [MarkHold(update: 1, start: 11, outcome: .missed(firstFull: 251_000))])
    run.frames[4].overlay = nil
    guard case .marked(let judged)? = run.markEvidence() else {
        Issue.record("a run with marks is judged")
        return
    }
    #expect(judged.missing == "update 100 has no record of its marks")
}

@Test("The tail waits for the GPU's verdict on each frame it needs, as the frame's record of its marks gives it: a GPU end time without one settles nothing, and a failure settles")
func publishOnceExplicitCompletion() {
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 2000, tile: 2), heldFrame(41, at: 2100, tile: 2),
        heldFrame(42, at: 2250, tile: 2),
    ])
    run.path = PathSpan(start: 10, end: 12)
    run.markRecovery = nil
    run.frames[3].overlay?.completion = nil
    var tail = MarkTail(deadline: 14)
    #expect(tail.poll(run, at: 12.4) == nil)
    #expect(!tail.wantsFrames)
    #expect(tail.poll(run, at: 14) == .timeout)
    run.frames[3].overlay?.completion = .failed
    tail = MarkTail(deadline: 14)
    #expect(tail.poll(run, at: 12.4) == .complete(lastUpdate: 42))
}

@Test("A view that changes while the tail still waits for a frame's handlers makes the run one that cannot count, as it does during the path: 484 x 484 to 600 x 484 with the camera unchanged is refused, and the certified view is not")
func tailRejectsResize() {
    let certified = Viewport(size: ViewSize(width: 484, height: 484), backingScale: 1)
    let wider = Viewport(size: ViewSize(width: 600, height: 484), backingScale: 1)
    #expect(certifiedViewRefusal(certifiedViewport: certified, viewport: wider, ended: false) == "window 1's view changed during the path")
    #expect(certifiedViewRefusal(certifiedViewport: certified, viewport: wider, ended: true)
        == "window 1's view changed after the path, before its log was written")
    #expect(certifiedViewRefusal(certifiedViewport: certified, viewport: certified, ended: false) == nil)
    #expect(certifiedViewRefusal(certifiedViewport: certified, viewport: certified, ended: true) == nil)
}

/// A run at rest from 2,000 ms, its path ended there, 250 ms on at update 42, whose GPU verdict is `completion`.
private func tailRun(last completion: FrameCompletion) -> BenchLog {
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 2000, tile: 2), heldFrame(41, at: 2100, tile: 2),
        heldFrame(42, at: 2250, tile: 2, completion: completion),
    ])
    run.path = PathSpan(start: 10, end: 12)
    run.markRecovery = nil
    return run
}

/// A media clock that reads what a test sets.
private final class SetClock: Sendable {
    private let time = Mutex(0.0)

    var now: Double {
        get { time.withLock { $0 } }
        set { time.withLock { $0 = newValue } }
    }
}

/// The main thread's side of a run whose path ended at 12 s in a callback at 11.990 s: its log, the
/// handlers its frames wait for and its tail, with the inbox its frames' handlers arrive in, on a clock
/// the test sets.
private struct TailSession {
    let clock = SetClock()
    let inbox: HandlerInbox
    var log: BenchLog
    var join = FrameJoin()
    var tail: MarkTail? = MarkTail(pathEnd: 12, callback: 11.99)

    init(_ log: BenchLog) {
        self.log = log
        inbox = HandlerInbox(clock: { [clock] in clock.now })
    }

    /// The tail's poll at `now`.
    mutating func poll(at now: Double) -> MarkRecovery? {
        clock.now = now
        return inbox.poll(&log, join: &join, tail: &tail)
    }

    /// The main thread told of a handler: how many it joined.
    mutating func told() -> Int {
        inbox.drain(into: &log, join: &join, tail: &tail).joined
    }
}

@Test("A handler that arrived by the tail's deadline counts at the poll after it, though the main thread is told of it only later: a GPU result or a presented time that arrived at 13.990 s or at 14.000 s completes the tail at the poll of 14.050 s, once, and window 2's result for the same update is not window 1's; a GPU failure that arrived at 14.020 s leaves its frame pending in a log that timed out; a handler the main thread joined is joined once, one that arrives before its frame is logged waits for it, and a failure stays")
func timelyArrivalSurvivesDelayedDelivery() {
    #expect(MarkTail(pathEnd: 12, callback: 11.99).deadline == 14)
    // Update 42 reached the screen at 12.250 s; its completed handler has not run.
    var unfinished = tailRun(last: .pending)
    (unfinished.frames[3].gpuStart, unfinished.frames[3].gpuEnd) = (nil, nil)
    // The GPU finished update 42; its presented handler has not run.
    var unshown = tailRun(last: .succeeded)
    unshown.frames[3].presented = nil

    for arrival in [13.99, 14] {
        var session = TailSession(unfinished)
        session.clock.now = arrival
        session.inbox.completed(window: 1, update: 42, start: 12.20, end: 12.24, succeeded: true)
        // Window 2's update 42 fails after the deadline.
        session.clock.now = 14.02
        session.inbox.completed(window: 2, update: 42, start: 13, end: 13.5, succeeded: false)
        #expect(session.poll(at: 14.05) == .complete(lastUpdate: 42), "arrived at \(arrival)")
        let written = session.log
        #expect(written.markRecovery == .complete(lastUpdate: 42))
        #expect(written.frames[3].gpuStart == 12.20)
        #expect(written.frames[3].gpuEnd == 12.24)
        #expect(written.frames[3].overlay?.completion == .succeeded)
        #expect(written.frames[3].presented == 12.25)
        // The main thread is told of both handlers after the log is written.
        #expect(session.told() == 0)
        #expect(session.told() == 0)
        #expect(session.poll(at: 14.15) == nil)
        #expect(session.log == written)

        session = TailSession(unshown)
        session.clock.now = arrival
        session.inbox.presented(window: 1, update: 42, at: 12.25)
        #expect(session.poll(at: 14.05) == .complete(lastUpdate: 42), "arrived at \(arrival)")
        #expect(session.log.frames[3].presented == 12.25)
    }

    var late = TailSession(unfinished)
    late.clock.now = 14.02
    late.inbox.completed(window: 1, update: 42, start: 12.20, end: 12.24, succeeded: false)
    #expect(late.poll(at: 14.05) == .timeout)
    #expect(late.log.markRecovery == .timeout)
    #expect(late.log.frames[3].gpuStart == nil)
    #expect(late.log.frames[3].gpuEnd == nil)
    #expect(late.log.frames[3].overlay?.completion == .pending)
    #expect(late.log.frames[3].presented == 12.25)

    // The main thread is told of the handler before the poll.
    var told = TailSession(unfinished)
    told.clock.now = 13.5
    told.inbox.completed(window: 1, update: 42, start: 12.20, end: 12.24, succeeded: true)
    #expect(told.told() == 1)
    #expect(told.log.frames[3].gpuEnd == 12.24)
    #expect(told.told() == 0)
    #expect(told.poll(at: 13.6) == .complete(lastUpdate: 42))
    #expect(told.told() == 0)

    // Update 42's handlers run before its frame is logged: the GPU fails it, then finishes it.
    var early = unfinished
    let frame = early.frames.removeLast()
    var waiting = TailSession(early)
    waiting.clock.now = 12.3
    waiting.inbox.completed(window: 1, update: 42, start: 12.20, end: 12.24, succeeded: false)
    waiting.inbox.completed(window: 1, update: 42, start: 12.21, end: 12.25, succeeded: true)
    #expect(waiting.told() == 2)
    waiting.join.record(frame, in: &waiting.log.frames)
    #expect(waiting.log.frames[3].gpuStart == 12.20)
    #expect(waiting.log.frames[3].gpuEnd == 12.24)
    #expect(waiting.log.frames[3].overlay?.completion == .failed)
    #expect(waiting.poll(at: 12.4) == .complete(lastUpdate: 42))
}

@Test("The tail's deadline is 2 s after the path's logged end, 12.000 s giving 14.000 s, not 2 s after the callback that ended the path at 11.990 s")
func tailDeadlineAnchor() {
    var tail = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(tail.deadline == 14)
    let waiting = tailRun(last: .pending)
    #expect(tail.poll(waiting, at: 13.995) == nil)
    #expect(tail.poll(waiting, at: 14) == .timeout)
}

@Test("The tail is judged as of its deadline: a GPU verdict that arrives at 14.020 s is ignored though the next poll, at 14.050 s, sees it, and the tail times out, once; one that arrives at 14.000 s, the deadline, completes it at that same poll")
func tailLateReadiness() {
    var late = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(late.poll(tailRun(last: .pending), at: 13.95) == nil)
    late.arrived(update: 42, at: 14.02)
    #expect(late.poll(tailRun(last: .succeeded), at: 14.05) == .timeout)
    #expect(late.poll(tailRun(last: .succeeded), at: 14.15) == nil)

    var onTime = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(onTime.poll(tailRun(last: .pending), at: 13.95) == nil)
    onTime.arrived(update: 42, at: 14)
    #expect(onTime.poll(tailRun(last: .succeeded), at: 14.05) == .complete(lastUpdate: 42))
    // A handler of a later update, which the log does not need, changes nothing.
    var later = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(later.poll(tailRun(last: .pending), at: 13.95) == nil)
    later.arrived(update: 42, at: 13.98)
    later.arrived(update: 43, at: 14.03)
    #expect(later.poll(tailRun(last: .succeeded), at: 14.05) == .complete(lastUpdate: 42))
}

@Test("The tail waits for the GPU's end time on each frame it needs as well as its verdict: a frame named succeeded with no GPU end time settles nothing")
func publishOnceGPUEnd() {
    var run = tailRun(last: .succeeded)
    run.frames[3].gpuEnd = nil
    var tail = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(tail.poll(run, at: 12.4) == nil)
    #expect(tail.poll(run, at: 14) == .timeout)
}

@Test("A frame with no presentation time after the update that completes the final hold's 250 ms does not hold the tail back: every frame the log needs is resolved")
func publishOnceGapPastPrefix() {
    // Update 43 has no presentation time; update 44 shows the hold's camera at 2,350 ms.
    var run = tailRun(last: .succeeded)
    run.frames.append(heldFrame(43, at: 2300, tile: 2))
    run.frames[4].presented = nil
    run.frames.append(heldFrame(44, at: 2350, tile: 2))
    #expect(run.lastRequiredUpdate() == 42)
    var tail = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(tail.poll(run, at: 12.4) == .complete(lastUpdate: 42))
}

@Test("The tail keeps drawing while the path's last frame has no presentation time, though an earlier rest already lasted 250 ms: on screen with another camera at 400 ms it starts the final hold anew, which a frame at 660 ms completes; on screen with the rest's camera it ends the tail at the path's last update")
func tailWaitsForChangedEndpoint() {
    // In motion at 0 ms, at rest at 100, 110 and 350 ms; the path ends at update 4, due at 400 ms.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2), heldFrame(4, at: 400, tile: 2),
    ])
    run.path = PathSpan(start: 10, end: 10.4)
    run.markRecovery = nil
    var same = run
    // Update 4 rests at another camera, and its presented handler has not run.
    run.frames[4].offsetX = 1
    run.frames[4].presented = nil
    var tail = MarkTail(deadline: 12.4)
    #expect(tail.poll(run, at: 10.5) == nil)
    #expect(tail.lastRequired == nil)
    #expect(tail.wantsFrames)
    var dropped = run
    run.frames[4].presented = 10.4
    #expect(tail.poll(run, at: 10.6) == nil)
    #expect(tail.wantsFrames)
    var next = heldFrame(5, at: 660, tile: 2)
    next.offsetX = 1
    run.frames.append(next)
    #expect(tail.poll(run, at: 10.7) == .complete(lastUpdate: 5))
    #expect(tail.poll(run, at: 10.8) == nil)

    // Update 4 on screen with the rest's camera: the hold reached 250 ms at update 3, before the path's last.
    tail = MarkTail(deadline: 12.4)
    same.frames[4].presented = nil
    #expect(tail.poll(same, at: 10.5) == nil)
    #expect(tail.wantsFrames)
    same.frames[4].presented = 10.4
    #expect(tail.poll(same, at: 10.6) == .complete(lastUpdate: 4))
    // Dropped, update 4 showed no camera: the rest stands, and the log still needs the path's last update.
    tail = MarkTail(deadline: 12.4)
    dropped.frames[4].presented = 0
    #expect(tail.poll(dropped, at: 10.6) == .complete(lastUpdate: 4))
}

@Test("What a handler brings after the deadline is not in the run, in the tail's verdict or in the log written: a frame with another camera presented at 14.020 s does not undo a hold complete at 14.000 s, and a GPU failure at 14.020 s leaves its frame pending in a log that timed out")
func tailLogAsOfDeadline() {
    // Updates 42 and 43 have no presentation time at 13.950 s; 42's arrives at 14.000 s, 43's, with another camera, at 14.020 s.
    var run = tailRun(last: .succeeded)
    run.frames.append(heldFrame(43, at: 2300, tile: 2))
    run.frames[4].offsetX = 1
    var early = run
    early.frames[3].presented = nil
    early.frames[4].presented = nil
    var tail = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(tail.poll(early, at: 13.95) == nil)
    tail.presented(update: 42, at: 14)
    tail.presented(update: 43, at: 14.02)
    #expect(tail.poll(run, at: 14.05) == .complete(lastUpdate: 42))
    #expect(tail.asOfDeadline(run).frames.map(\.presented) == [10, 12, 12.1, 12.25, nil])

    // Update 42 reached the screen in time; the GPU fails it at 14.020 s.
    var failed = MarkTail(pathEnd: 12, callback: 11.99)
    #expect(failed.poll(tailRun(last: .pending), at: 13.95) == nil)
    failed.completed(update: 42, at: 14.02)
    var late = tailRun(last: .failed)
    #expect(failed.poll(late, at: 14.05) == .timeout)
    late = failed.asOfDeadline(late)
    #expect(late.frames[3].presented == 12.25)
    #expect(late.frames[3].gpuStart == nil)
    #expect(late.frames[3].gpuEnd == nil)
    #expect(late.frames[3].overlay?.completion == .pending)
    #expect(late.frames[2] == tailRun(last: .failed).frames[2])
}

@Test("The tail ends once: complete when every frame through the first one 250 ms into the final hold ran its handlers, at the deadline otherwise; a late completion writes nothing more, and the log judges no frame after the last one it needs")
func publishOnceTail() {
    // The path runs from 10 s to 12 s. Window 1 moves at 0 ms, holds still from 2,000 ms, its path's
    // last frame, and 2,250 ms, update 42, is 250 ms into the hold; 1x tiles until 42 draws 2x ones.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 2000, tile: 1), heldFrame(41, at: 2100, tile: 1),
        heldFrame(42, at: 2250, tile: 2),
    ])
    run.path = PathSpan(start: 10, end: 12)
    run.markRecovery = nil
    let shown = run.frames[3]
    run.frames[3].presented = nil
    run.frames[3].overlay?.completion = .pending
    var tail = MarkTail(deadline: 14)
    var ended: [MarkRecovery] = []
    func poll(_ log: BenchLog, at now: Double) {
        if let end = tail.poll(log, at: now) {
            ended.append(end)
        }
    }
    poll(run, at: 12.1)
    #expect(ended == [])
    #expect(tail.wantsFrames)
    run.frames[3] = shown
    run.frames.append(heldFrame(43, at: 2300, tile: 2))
    run.frames[4].overlay = nil
    poll(run, at: 12.4)
    #expect(ended == [.complete(lastUpdate: 42)])
    #expect(!tail.wantsFrames)
    poll(run, at: 14)
    #expect(ended == [.complete(lastUpdate: 42)])
    #expect(run.markEvidence() == .incomplete("the log does not say how window 1's tail ended"))
    // Update 43 came after the last frame the log needs: it is not judged.
    run.markRecovery = .complete(lastUpdate: 42)
    #expect(run.markHolds() == [MarkHold(update: 1, start: 12, outcome: .recovered(microseconds: 250_000))])
    guard case .marked(let judged)? = run.markEvidence() else {
        Issue.record("a run with marks is judged")
        return
    }
    #expect(judged.missing == nil)

    // Update 42 reached the screen, but its GPU completion has not come by the deadline.
    var late = run
    late.markRecovery = nil
    late.frames[3].overlay?.completion = .pending
    tail = MarkTail(deadline: 14)
    ended = []
    poll(late, at: 13.9)
    #expect(ended == [])
    poll(late, at: 14)
    #expect(ended == [.timeout])
    late.markRecovery = .timeout
    #expect(late.markHolds() == [MarkHold(
        update: 1, start: 12, outcome: .unknown("update 42's frame had not completed on the GPU when the log was written"))])
    late.frames[3].overlay?.completion = .succeeded
    poll(late, at: 14.1)
    #expect(ended == [.timeout])

    // The tail is done, but the path's first frame has no GPU end.
    var path = run
    path.markRecovery = nil
    path.frames[0].gpuEnd = nil
    tail = MarkTail(deadline: 14)
    ended = []
    poll(path, at: 12.4)
    #expect(ended == [])
    poll(path, at: 14)
    #expect(ended == [.timeout])
}


/// A full b run on revision 2 of the [0, 240) board, its path from the 10 s mark to 200 ms after it: in
/// motion at 0 ms, at rest with full marks at 100, 110 and 350 ms, its tail complete through update 3.
private func loadedRun() -> BenchLog {
    heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2),
    ])
}

/// What bench-report makes of a log: its exit status, the lines it prints about marks, holds and the
/// tail, and every line it writes to stderr.
private struct MarkedReport: Equatable {
    var status: Int32
    var lines: [String]
    var errors: [String]
}

private func markedReport(_ run: BenchLog, in folder: TemporaryFolder) throws -> MarkedReport {
    try JSONEncoder().encode(run).write(to: folder.url.appending(path: "run.json"))
    let result = try runProduct("bench-report", ["run.json"], in: folder)
    let lines = result.stdout.split(separator: "\n").map(String.init).filter {
        $0.hasPrefix("marks") || $0.hasPrefix("recovery") || $0.hasPrefix("mark tail")
    }
    return MarkedReport(status: result.status, lines: lines, errors: result.stderr.split(separator: "\n").map(String.init))
}

/// The report of a log bench-report rejects for `fault`, with `lines` the failures it still proves.
private func rejection(_ fault: String, lines: [String] = []) -> MarkedReport {
    MarkedReport(status: 1, lines: lines, errors: ["bench-report: invalid marked log: \(fault)"])
}

private let loadedRunLines = [
    "marks: scenario b, policy full", "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 484 device pixels", "marks pass",
    "recovery: hold at update 1, +0.100 s from path start: full marks after 0.000 ms", "recovery: worst 0.000 ms over 1 hold",
    "recovery pass",
]

@Test("bench-report rejects the log of a run with marks that does not name its policy, its board or how its tail ended, or that names a control's: one line on stderr names the field at the path's first update, and no verdict on its marks prints")
func markedLoadHeader() throws {
    let folder = try TemporaryFolder()
    let valid = loadedRun()
    #expect(try markedReport(valid, in: folder) == MarkedReport(status: 0, lines: loadedRunLines, errors: []))
    func report(_ change: (inout BenchLog) -> Void) throws -> MarkedReport {
        var run = valid
        change(&run)
        return try markedReport(run, in: folder)
    }
    #expect(try report { $0.markPolicy = nil } == rejection("window 1 update 0 markPolicy: mark evidence incomplete"))
    #expect(try report { $0.markedBoard = nil } == rejection("window 1 update 0 markedBoard: mark evidence incomplete"))
    #expect(try report { $0.markRecovery = nil } == rejection("window 1 update 0 markRecovery: mark evidence incomplete"))
    #expect(try report { $0.markRecovery = .unmarked }
        == rejection("window 1 update 0 markRecovery: unmarked, which a run with marks never is"))
    #expect(try report { $0.markPolicy = .controlFull }
        == rejection("window 1 update 0 markPolicy: controlFull, which a run with marks never plays"))
    // The board and the frames' records of their marks still show a run with marks.
    #expect(try report { ($0.markPolicy, $0.markRecovery) = (nil, .unmarked) }
        == rejection("window 1 update 0 markPolicy: mark evidence incomplete"))
}

@Test("bench-report rejects a log whose view no drawable can have before it places a mark: a side of 0, of 16,385 or of 1e20 device pixels is named, the width first, and a side of 16,384 is judged")
func markedLoadView() throws {
    let folder = try TemporaryFolder()
    func report(width: Double = 484, height: Double = 484) throws -> MarkedReport {
        var run = loadedRun()
        run.markedBoard?.deviceWidth = width
        run.markedBoard?.deviceHeight = height
        return try markedReport(run, in: folder)
    }
    for side in [0, 16385, 1e20] {
        #expect(try report(width: side) == rejection("window 1 update 0 markedBoard.deviceWidth: outside (0, 16384]"), "width \(side)")
        #expect(try report(height: side) == rejection("window 1 update 0 markedBoard.deviceHeight: outside (0, 16384]"), "height \(side)")
    }
    #expect(try report(width: 16385, height: 0) == rejection("window 1 update 0 markedBoard.deviceWidth: outside (0, 16384]"))
    var wide = loadedRunLines
    wide[1] = "marks: board (0, 0)-(240, 240) at revision 2 in a view 16384 x 484 device pixels"
    #expect(try report(width: 16384) == MarkedReport(status: 0, lines: wide, errors: []))
    var tall = loadedRunLines
    tall[1] = "marks: board (0, 0)-(240, 240) at revision 2 in a view 484 x 16384 device pixels"
    #expect(try report(height: 16384) == MarkedReport(status: 0, lines: tall, errors: []))
}

@Test("bench-report rejects a log that records one update of the measured window twice from its path's start on, or whose complete tail names a last update no frame has; the same update in another window is another frame")
func markedLoadIdentity() throws {
    let folder = try TemporaryFolder()
    var twice = loadedRun()
    twice.frames.append(twice.frames[2])
    #expect(try markedReport(twice, in: folder) == rejection("window 1 update 2 update: recorded 2 times"))
    var other = loadedRun()
    other.frames.append(frame(2, window: 2, presentedAt: 110))
    #expect(try markedReport(other, in: folder) == MarkedReport(status: 0, lines: loadedRunLines, errors: []))
    var absent = loadedRun()
    absent.markRecovery = .complete(lastUpdate: 9)
    #expect(try markedReport(absent, in: folder)
        == rejection("window 1 update 0 markRecovery.complete.lastUpdate: 9 is no update of the run"))
}

@Test("bench-report rejects the log of a run with marks whose measured window is not window 1, naming the window it gives, and judges the same log of window 1")
func markedLoadMeasuredWindow() throws {
    let folder = try TemporaryFolder()
    #expect(try markedReport(loadedRun(), in: folder) == MarkedReport(status: 0, lines: loadedRunLines, errors: []))
    var moved = loadedRun()
    moved.measuredWindow = 2
    for index in moved.frames.indices {
        moved.frames[index].window = 2
    }
    #expect(try markedReport(moved, in: folder) == rejection("window 2 update 0 measuredWindow: expected 1, got 2"))
}

@Test("bench-report rejects a log of a run with marks in which a frame from the path's start on lacks whether its camera moved, its record of its marks, or that record's revision, GPU verdict, regions or a region's scale, naming the field; no marks, no motion and no regions are facts it judges, and frames before the path or of another window need none")
func markedLoadFields() throws {
    let folder = try TemporaryFolder()
    func report(_ change: (inout BenchLog) -> Void) throws -> MarkedReport {
        var run = loadedRun()
        change(&run)
        return try markedReport(run, in: folder)
    }
    let missing = { (field: String) in rejection("window 1 update 2 \(field): mark evidence incomplete") }
    #expect(try report { $0.frames[2].moving = nil } == missing("moving"))
    #expect(try report { $0.frames[2].overlay = nil } == missing("overlay"))
    #expect(try report { $0.frames[2].overlay?.displayedRevision = nil } == missing("overlay.displayedRevision"))
    #expect(try report { $0.frames[2].overlay?.completion = nil } == missing("overlay.completion"))
    #expect(try report { $0.frames[2].overlay?.regions = nil } == missing("overlay.regions"))
    #expect(try report { $0.frames[2].overlay?.regions?[0].sourceScale = nil } == missing("overlay.regions[0].sourceScale"))
    let halves = [
        MarkRegion(rect: SceneBox(minX: 0, minY: 0, maxX: 120, maxY: 240), sourceScale: 2),
        MarkRegion(rect: SceneBox(minX: 120, minY: 0, maxX: 240, maxY: 240), sourceScale: nil),
    ]
    #expect(try report { $0.frames[2].overlay?.regions = halves } == missing("overlay.regions[1].sourceScale"))
    // The first field a frame lacks, of the first frame that lacks one.
    #expect(try report { run in
        run.frames[3].moving = nil
        run.frames[2].overlay?.completion = nil
        run.frames[2].overlay?.regions = nil
    } == missing("overlay.completion"))
    #expect(try report { ($0.scenario, $0.frames[2].overlay) = ("c", nil) } == missing("overlay"))

    // What a frame says it did not do is judged as any other fact.
    let head = Array(loadedRunLines.prefix(2))
    let recovered = Array(loadedRunLines.suffix(3))
    #expect(try report { $0.frames[0].overlay?.displayedRevision = DisplayedRevision.none }
        == MarkedReport(status: 0, lines: head + ["marks: update 0 drew no marks, not revision 2", "marks FAIL"] + recovered, errors: []))
    // At 2x the board, 240 scene pixels square, covers 480 x 480 device pixels.
    #expect(try report { $0.frames[0].overlay?.regions = [] } == MarkedReport(
        status: 0,
        lines: head + ["marks: update 0 left 230400 of 230400 device pixels of the board in view without marks", "marks FAIL"] + recovered,
        errors: []))
    #expect(try report { $0.frames[0].moving = false } == MarkedReport(
        status: 0,
        lines: head + ["marks not judged: no update in motion showed the board", "recovery: no hold of 250 ms", "recovery not judged"],
        errors: []))
    // A frame before the path's start and one of window 2 carry no record of marks.
    #expect(try report { $0.frames += [frame(-1, presentedAt: -100), frame(1, window: 2, presentedAt: 100)] }
        == MarkedReport(status: 0, lines: loadedRunLines, errors: []))

    // At 2.01x the board covers 482 x 482 device pixels; the one region, its upper-left quarter, covers
    // 241 x 241 and gives no scale: the hole stands beside the rejection.
    let quarter = MarkRegion(rect: SceneBox(minX: 0, minY: 0, maxX: 120, maxY: 120), sourceScale: nil)
    let holed = markedLog([
        markedFrame(0, presentedAt: 0, regions: [quarter]), markedFrame(1, presentedAt: 8, regions: [region(0, 0, 240, scale: 2)]),
    ])
    #expect(try markedReport(holed, in: folder) == rejection(
        "window 1 update 0 overlay.regions[0].sourceScale: mark evidence incomplete",
        lines: ["marks: update 0 left 174243 of 232324 device pixels of the board in view without marks", "marks FAIL"]))
}

@Test("bench-report rejects a log in which a frame the GPU finished has no GPU end time, naming the frame and the field, and takes no failure from what is missing")
func markedLoadTailEnd() throws {
    let folder = try TemporaryFolder()
    var run = loadedRun()
    run.frames[3].gpuEnd = nil
    #expect(try markedReport(run, in: folder) == rejection("window 1 update 3 gpuEnd: missing for succeeded"))
}

@Test("bench-report rejects a complete tail with a frame up to its last update that has no presentation time or is still on the GPU, and a frame whose GPU times contradict its verdict, naming the field; a dropped frame, a pending frame of a tail that timed out and a pending frame past a complete tail's last update are judged")
func markedLoadSettlement() throws {
    let folder = try TemporaryFolder()
    func report(_ change: (inout BenchLog) -> Void) throws -> MarkedReport {
        var run = loadedRun()
        change(&run)
        return try markedReport(run, in: folder)
    }
    let pending = { (frame: inout FrameRecord) in
        frame.overlay?.completion = .pending
        (frame.gpuStart, frame.gpuEnd) = (nil, nil)
    }
    #expect(try report { $0.frames[3].presented = nil } == rejection("window 1 update 3 presented: missing in a tail complete through 3"))
    #expect(try report { pending(&$0.frames[3]) } == rejection("window 1 update 3 overlay.completion: pending in a tail complete through 3"))
    #expect(try report { run in
        run.markRecovery = .timeout
        run.frames[3].overlay?.completion = .pending
    } == rejection("window 1 update 3 gpuStart: present for pending"))
    #expect(try report { $0.frames[3].gpuStart = nil } == rejection("window 1 update 3 gpuStart: missing for succeeded"))
    #expect(try report { run in
        run.frames[3].overlay?.completion = .failed
        run.frames[3].gpuEnd = nil
    } == rejection("window 1 update 3 gpuEnd: missing for failed"))

    let head = Array(loadedRunLines.prefix(2))
    // Update 3 was dropped: the rest on screen lasts 10 ms.
    #expect(try report { $0.frames[3].presented = 0 }
        == MarkedReport(status: 0, lines: head + ["marks pass", "recovery: no hold of 250 ms", "recovery not judged"], errors: []))
    #expect(try report { run in
        run.markRecovery = .timeout
        pending(&run.frames[3])
    } == MarkedReport(
        status: 0,
        lines: head + ["marks not judged: the log was written before window 1's tail settled"] + loadedRunLines[3...4]
            + ["recovery not judged", "mark tail timeout"],
        errors: []))
    // Update 4, past the tail's last update, has neither handler's facts.
    #expect(try report { run in
        var late = heldFrame(4, at: 400, tile: 2)
        late.presented = nil
        pending(&late)
        run.frames.append(late)
    } == MarkedReport(status: 0, lines: loadedRunLines, errors: []))
}

@Test("bench-report rejects a complete tail whose last update comes before the path's last, and still fails the marks of an update past it that the GPU failed in motion")
func markedLoadShortPrefix() throws {
    let folder = try TemporaryFolder()
    // The path ends at 400 ms with update 4, in motion, which the GPU failed; the tail is complete through 3.
    var run = loadedRun()
    run.path = PathSpan(start: 10, end: 10.4)
    run.frames.append(heldFrame(4, at: 400, tile: 2, moving: true, completion: .failed))
    #expect(try markedReport(run, in: folder) == rejection(
        "window 1 update 4 markRecovery.complete.lastUpdate: 3 excludes path endpoint 4",
        lines: ["marks: update 4 its frame failed on the GPU", "marks FAIL"]))
    // Complete through 4 it is a log as a run writes it, and fails in the ordinary way.
    run.markRecovery = .complete(lastUpdate: 4)
    #expect(try markedReport(run, in: folder) == MarkedReport(
        status: 0,
        lines: loadedRunLines.prefix(2) + ["marks: update 4 its frame failed on the GPU", "marks FAIL"] + loadedRunLines.suffix(3),
        errors: []))
}

@Test("bench-report rejects no log but one that shows a run with marks: a log from before marks were measured, a control, a log that only says whether its frames moved, another scenario's and one whose path never started end as they did")
func markedLoadControls() throws {
    let folder = try TemporaryFolder()
    var legacy = log([frame(0, presentedAt: 0), frame(1, presentedAt: 100)], path: (0, 100))
    legacy.scenario = "b"
    #expect(try markedReport(legacy, in: folder)
        == MarkedReport(status: 0, lines: ["marks: scenario b, policy not logged", "marks: mark evidence not logged"], errors: []))
    var partial = legacy
    partial.frames[0].moving = true
    #expect(try markedReport(partial, in: folder) == MarkedReport(
        status: 0,
        lines: [
            "marks: scenario b, policy not logged",
            "marks: mark evidence incomplete: the log does not name the policy window 1's marks played", "marks not judged",
        ],
        errors: []))
    var control = legacy
    control.markPolicy = .controlFull
    control.markRecovery = .unmarked
    control.frames = control.frames.map { var frame = $0; frame.moving = false; return frame }
    #expect(try markedReport(control, in: folder)
        == MarkedReport(status: 0, lines: ["marks: scenario b, policy controlFull", "marks: unmarked control"], errors: []))
    // Scenario a measures no marks: a frame without its record of them is no fault.
    var other = loadedRun()
    other.scenario = "a"
    other.frames[2].overlay = nil
    let report = try markedReport(other, in: folder)
    #expect(report.status == 0)
    #expect(report.errors == [])
    var pathless = loadedRun()
    pathless.path = nil
    pathless.markRecovery = nil
    #expect(try markedReport(pathless, in: folder)
        == MarkedReport(status: 1, lines: [], errors: ["bench-report: the b log has no path: it never started"]))
}

@Test("A hold that seems to miss is not known when a frame at rest with full marks and no presentation time comes just before it: on screen, it started the hold with full marks; such a frame with less than full marks changes nothing, and of two the one that could recover the hold is named")
func presentedRecoveryPossibleEarlierFull() throws {
    // In motion at 0 ms; update 1 at rest with 2x tiles, due at 100 ms; 1x tiles on screen at 110 and 360 ms. The tail timed out.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 2), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 360, tile: 1),
    ])
    run.markRecovery = .timeout
    let later = 10 + 110.0 / 1000
    let unknown = { (update: Int) in MarkHold.Outcome.unknown("update \(update) has no presentedTime: the hold may have started with it") }
    run.frames[1].presented = nil
    #expect(run.markHolds() == [MarkHold(update: 2, start: later, outcome: unknown(1))])
    let folder = try TemporaryFolder()
    #expect(try markedReport(run, in: folder) == MarkedReport(
        status: 1,
        lines: loadedRunLines.prefix(2) + [
            "marks not judged: the log was written before window 1's tail settled",
            "recovery: hold at update 2, +0.110 s from path start: not known: update 1 has no presentedTime: the hold may have started with it",
            "recovery: worst not known over 1 hold", "recovery not judged", "mark tail timeout",
        ],
        errors: ["bench-report: 1 frames of the path have no presentedTime, so the frames cannot be counted"]))
    run.frames[1].presented = 10 + 100.0 / 1000
    #expect(run.markHolds() == [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: .recovered(microseconds: 0))])
    run.frames[1].presented = 0
    #expect(run.markHolds() == [MarkHold(update: 2, start: later, outcome: .missed(firstFull: nil))])

    // Update 1 drew 1x tiles: whenever it reached the screen, no frame drew full marks.
    run.frames[1] = heldFrame(1, at: 100, tile: 1)
    run.frames[1].presented = nil
    #expect(run.markHolds() == [MarkHold(update: 2, start: later, outcome: .missed(firstFull: nil))])
    // Updates 1 and 2 have no presentation time, 1 with 1x tiles and 2 with 2x: only 2 could recover the hold.
    var pair = heldLog([
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 105, tile: 2),
        heldFrame(3, at: 110, tile: 1), heldFrame(4, at: 360, tile: 1),
    ])
    pair.markRecovery = .timeout
    pair.frames[1].presented = nil
    pair.frames[2].presented = nil
    #expect(pair.markHolds() == [MarkHold(update: 3, start: later, outcome: unknown(2))])
}

@Test("bench-report fails a hold proven to miss and gives its first full marks no time when a full frame after the miss has no presentation time: it may have come first; the worst is then not known, unless another hold never drew full marks; resolved either way the time is exact, and a tail complete before that frame ignores it")
func presentedRecoveryLateGapReport() throws {
    let folder = try TemporaryFolder()
    // At rest from 100 ms with 1x tiles on screen through 351 ms; 2x tiles at update 4, due at 360 ms
    // with no presentation time, and on screen at 400 ms. The tail timed out.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 351, tile: 1), heldFrame(4, at: 360, tile: 2), heldFrame(5, at: 400, tile: 2),
    ])
    run.markRecovery = .timeout
    run.frames[4].presented = nil
    let head = loadedRunLines.prefix(2) + ["marks not judged: the log was written before window 1's tail settled"]
    let hold = "recovery: hold at update 1, +0.100 s from path start: no full marks within 250 ms,"
    #expect(try markedReport(run, in: folder) == MarkedReport(
        status: 0,
        lines: head + ["\(hold) first full time unknown", "recovery: worst not known over 1 hold", "recovery FAIL", "mark tail timeout"],
        errors: []))
    var shown = run
    shown.frames[4].presented = 10 + 360.0 / 1000
    #expect(try markedReport(shown, in: folder).lines == head + [
        "\(hold) first after 260.000 ms", "recovery: worst 260.000 ms over 1 hold", "recovery FAIL", "mark tail timeout",
    ])
    var dropped = run
    dropped.frames[4].presented = 0
    #expect(try markedReport(dropped, in: folder).lines == head + [
        "\(hold) first after 300.000 ms", "recovery: worst 300.000 ms over 1 hold", "recovery FAIL", "mark tail timeout",
    ])
    // Complete through update 3, at 351 ms: the log judges no frame after it.
    var cut = run
    cut.markRecovery = .complete(lastUpdate: 3)
    #expect(try markedReport(cut, in: folder) == MarkedReport(
        status: 0,
        lines: loadedRunLines.prefix(3) + ["\(hold) nor after", "recovery: worst never over 1 hold", "recovery FAIL"],
        errors: []))

    // A hold from 100 ms full after 10 ms; motion at 360 ms; a hold from 400 ms with 1x tiles through
    // 651 ms, 2x at update 8 with no presentation time, and 2x on screen at 700 ms.
    var beside = heldLog([
        heldFrame(0, at: 0, tile: 1, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 2),
        heldFrame(3, at: 350, tile: 2), heldFrame(4, at: 360, tile: 2, moving: true), heldFrame(5, at: 400, tile: 1),
        heldFrame(6, at: 410, tile: 1), heldFrame(7, at: 651, tile: 1), heldFrame(8, at: 660, tile: 2), heldFrame(9, at: 700, tile: 2),
    ])
    beside.markRecovery = .timeout
    beside.frames[8].presented = nil
    let known = "recovery: hold at update 1, +0.100 s from path start: full marks after 10.000 ms"
    let late = "recovery: hold at update 5, +0.400 s from path start: no full marks within 250 ms, first full time unknown"
    #expect(try markedReport(beside, in: folder).lines == head + [
        known, late, "recovery: worst not known over 2 holds", "recovery FAIL", "mark tail timeout",
    ])
    // Motion at 710 ms, then a hold from 800 ms that never drew 2x tiles.
    beside.frames += [
        heldFrame(10, at: 710, tile: 2, moving: true), heldFrame(11, at: 800, tile: 1), heldFrame(12, at: 810, tile: 1),
        heldFrame(13, at: 1100, tile: 1),
    ]
    #expect(try markedReport(beside, in: folder).lines == head + [
        known, late, "recovery: hold at update 11, +0.800 s from path start: no full marks within 250 ms, nor after",
        "recovery: worst never over 3 holds", "recovery FAIL", "mark tail timeout",
    ])
}

@Test("A hold proven to miss with no full marks on screen has no known first-full time when a frame after its last on screen drew its camera at rest with full marks and has no presentation time: on screen at 360 ms it drew them 260 ms in; dropped, with less than full marks, or after the last update a complete tail needs, the hold never drew them")
func presentedRecoveryTrailingFull() throws {
    // At rest from 100 ms with 1x tiles on screen through 351 ms; 2x tiles at update 4, due at 360 ms
    // with no presentation time, the last frame logged. The tail timed out.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 351, tile: 1), heldFrame(4, at: 360, tile: 2),
    ])
    run.markRecovery = .timeout
    run.frames[4].presented = nil
    let hold = { (outcome: MarkHold.Outcome) in [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: outcome)] }
    #expect(run.markHolds() == hold(.missedUnknownTime))
    let folder = try TemporaryFolder()
    #expect(try markedReport(run, in: folder) == MarkedReport(
        status: 0,
        lines: loadedRunLines.prefix(2) + [
            "marks not judged: the log was written before window 1's tail settled",
            "recovery: hold at update 1, +0.100 s from path start: no full marks within 250 ms, first full time unknown",
            "recovery: worst not known over 1 hold", "recovery FAIL", "mark tail timeout",
        ],
        errors: []))
    var shown = run
    shown.frames[4].presented = 10 + 360.0 / 1000
    #expect(shown.markHolds() == hold(.missed(firstFull: 260_000)))
    var dropped = run
    dropped.frames[4].presented = 0
    #expect(dropped.markHolds() == hold(.missed(firstFull: nil)))
    var short = run
    short.frames[4] = heldFrame(4, at: 360, tile: 1)
    short.frames[4].presented = nil
    #expect(short.markHolds() == hold(.missed(firstFull: nil)))
    var cut = run
    cut.markRecovery = .complete(lastUpdate: 3)
    #expect(cut.markHolds() == hold(.missed(firstFull: nil)))
}

@Test("A hold proven to miss has no known first-full time when a frame at rest with its camera just before it, with less than full marks, has no presentation time: on screen at 100 ms it started the hold, 300 ms before its full marks; dropped, the hold starts at 110 ms, 290 ms before them")
func presentedRecoveryShortStartTime() throws {
    // In motion at 0 ms; update 1 at rest with 1x tiles, due at 100 ms with no presentation time; 1x
    // tiles on screen at 110 and 361 ms, 2x at 400 ms. The tail timed out.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 361, tile: 1), heldFrame(4, at: 400, tile: 2),
    ])
    run.markRecovery = .timeout
    run.frames[1].presented = nil
    let later = 10 + 110.0 / 1000
    #expect(run.markHolds() == [MarkHold(update: 2, start: later, outcome: .missedUnknownTime)])
    let folder = try TemporaryFolder()
    #expect(try markedReport(run, in: folder) == MarkedReport(
        status: 1,
        lines: loadedRunLines.prefix(2) + [
            "marks not judged: the log was written before window 1's tail settled",
            "recovery: hold at update 2, +0.110 s from path start: no full marks within 250 ms, first full time unknown",
            "recovery: worst not known over 1 hold", "recovery FAIL", "mark tail timeout",
        ],
        errors: ["bench-report: 1 frames of the path have no presentedTime, so the frames cannot be counted"]))
    run.frames[1].presented = 10 + 100.0 / 1000
    #expect(run.markHolds() == [MarkHold(update: 1, start: 10 + 100.0 / 1000, outcome: .missed(firstFull: 300_000))])
    run.frames[1].presented = 0
    #expect(run.markHolds() == [MarkHold(update: 2, start: later, outcome: .missed(firstFull: 290_000))])
}

@Test("bench-report still fails the holds a rejected log proves missed, by its frames before the update at fault: a hold that ended among them keeps its line, one they stop short of has no first-full time, and the failures of its marks come first")
func markedLoadHoldMiss() throws {
    let folder = try TemporaryFolder()
    // A hold from 100 ms with 1x tiles through 351 ms; motion at 360 ms; a hold from 400 ms with 1x
    // tiles through 700 ms and 2x at 710 ms.
    var run = heldLog([
        heldFrame(0, at: 0, tile: 2, moving: true), heldFrame(1, at: 100, tile: 1), heldFrame(2, at: 110, tile: 1),
        heldFrame(3, at: 351, tile: 1), heldFrame(4, at: 360, tile: 2, moving: true), heldFrame(5, at: 400, tile: 1),
        heldFrame(6, at: 410, tile: 1), heldFrame(7, at: 660, tile: 1), heldFrame(8, at: 700, tile: 1), heldFrame(9, at: 710, tile: 2),
    ])
    let first = "recovery: hold at update 1, +0.100 s from path start: no full marks within 250 ms, nor after"
    #expect(try markedReport(run, in: folder).lines.suffix(4) == [
        first, "recovery: hold at update 5, +0.400 s from path start: no full marks within 250 ms, first after 310.000 ms",
        "recovery: worst never over 2 holds", "recovery FAIL",
    ])
    // Update 8 has no record of its marks: the frames before it show the second hold miss at 660 ms, not when it drew 2x tiles.
    run.frames[8].overlay = nil
    #expect(try markedReport(run, in: folder) == rejection("window 1 update 8 overlay: mark evidence incomplete", lines: [
        first, "recovery: hold at update 5, +0.400 s from path start: no full marks within 250 ms, first full time unknown",
        "recovery FAIL",
    ]))
    // Update 6 has none either, and update 0 drew no marks: the frames before update 6 show the first hold alone.
    run.frames[6].overlay = nil
    run.frames[0].overlay?.displayedRevision = DisplayedRevision.none
    #expect(try markedReport(run, in: folder) == rejection("window 1 update 6 overlay: mark evidence incomplete", lines: [
        "marks: update 0 drew no marks, not revision 2", "marks FAIL", first, "recovery FAIL",
    ]))
    // The run wrote <log>.failed: its failures print, and neither verdict.
    try Data("4321\nwindow 1's view changed during the path\n".utf8).write(to: folder.url.appending(path: "run.json.failed"))
    #expect(try markedReport(run, in: folder) == MarkedReport(
        status: 1,
        lines: [
            "marks: update 0 drew no marks, not revision 2", "marks not judged, the run wrote run.json.failed", first,
            "recovery not judged, the run wrote run.json.failed",
        ],
        errors: [
            "bench-report: invalid marked log: window 1 update 6 overlay: mark evidence incomplete",
            "bench-report: the run wrote run.json.failed, so it does not count: window 1's view changed during the path",
        ]))
}
