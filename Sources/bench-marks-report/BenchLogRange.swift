import TackBench

/// The ranges a bench log's values must lie in before the analyzer, or a TackBench check it calls, does
/// arithmetic on them: far beyond any real launch, and small enough that no sum, product or difference
/// the analysis takes of them overflows or loses its finite value.
enum BenchLogRange {
    /// Media-clock seconds: about 31 years of uptime.
    static let seconds: ClosedRange<Double> = 0...1e9
    /// Wall-clock seconds since 1970: into the year 5138.
    static let wallSeconds: ClosedRange<Double> = 0...1e11
    /// Window and update numbers: about 2.3 hours of refreshes at 120 Hz, so that the updates a path
    /// covers, first to last, stay few enough to list.
    static let numbers = 0...1_000_000
    /// Counts within one frame or one budget: placements, labels, uploads, panels, decode threads.
    static let counts = 0...1_000_000
    /// Windows a budget names.
    static let windows = 0...1024
    /// A window's width or height in device pixels.
    static let pixels = 0...100_000
    /// Bytes of one allocation, upload or budget term: 1 TiB.
    static let bytes = 0...(1 << 40)
    /// Scene and device coordinates, offsets, scales and sizes.
    static let geometry: ClosedRange<Double> = -1e9...1e9
    /// Entries in one list of the log: frames, skips, events, regions.
    static let entries = 0...(1 << 22)

    /// The first value of `log` outside its range, named by its place in the log; nil when all are in range.
    static func firstOutOfRange(in log: BenchLog) -> String? {
        var check = Check()
        check.require(seconds.contains(log.clock.media), "clock.media")
        check.require(wallSeconds.contains(log.clock.wall), "clock.wall")
        check.require(numbers.contains(log.measuredWindow), "measuredWindow")
        if let path = log.path {
            check.require(seconds.contains(path.start), "path.start")
            check.require(seconds.contains(path.end), "path.end")
        }
        if let allocated = log.allocatedAtPathStart {
            check.require(bytes.contains(allocated), "allocatedAtPathStart")
        }
        if let budget = log.budget {
            check.require(windows.contains(budget.windows.count), "budget.windows")
            for (index, window) in budget.windows.enumerated() {
                check.require(pixels.contains(window.width), "budget.windows[\(index)].width")
                check.require(pixels.contains(window.height), "budget.windows[\(index)].height")
                check.require(bytes.contains(window.drawable), "budget.windows[\(index)].drawable")
            }
            check.require(counts.contains(budget.panels), "budget.panels")
            check.require(bytes.contains(budget.levelTexture), "budget.levelTexture")
            check.require(bytes.contains(budget.levelStaging), "budget.levelStaging")
            check.require(bytes.contains(budget.thumbnail), "budget.thumbnail")
            check.require(counts.contains(budget.decodeThreads), "budget.decodeThreads")
        }
        for (index, window) in log.windowsAtPathStart.enumerated() {
            check.require(numbers.contains(window), "windowsAtPathStart[\(index)]")
        }
        for (index, span) in log.mainThreadBusy.enumerated() {
            check.require(seconds.contains(span.start), "mainThreadBusy[\(index)].start")
            check.require(seconds.contains(span.end), "mainThreadBusy[\(index)].end")
        }
        check.require(entries.contains(log.skipped.count), "skipped")
        for (index, skip) in log.skipped.enumerated() {
            check.require(numbers.contains(skip.window), "skipped[\(index)].window")
            check.require(numbers.contains(skip.update), "skipped[\(index)].update")
            check.require(seconds.contains(skip.presentation), "skipped[\(index)].presentation")
        }
        for (index, made) in log.made.enumerated() {
            check.require(numbers.contains(made.window), "made[\(index)].window")
            check.require(seconds.contains(made.time), "made[\(index)].time")
        }
        for (index, event) in log.events.enumerated() {
            check.require(seconds.contains(event.time), "events[\(index)].time")
            if let window = event.window {
                check.require(numbers.contains(window), "events[\(index)].window")
            }
        }
        check.require(entries.contains(log.frames.count), "frames")
        for (index, frame) in log.frames.enumerated() {
            let name = "frames[\(index)]"
            check.require(numbers.contains(frame.window), "\(name).window")
            check.require(numbers.contains(frame.update), "\(name).update")
            for (field, time) in [
                ("target", frame.target), ("presentation", frame.presentation), ("callback", frame.callback),
                ("encodeStart", frame.encodeStart), ("encodeEnd", frame.encodeEnd), ("presentReturned", frame.presentReturned),
                ("presented", frame.presented ?? 0), ("gpuStart", frame.gpuStart ?? 0), ("gpuEnd", frame.gpuEnd ?? 0),
            ] {
                check.require(seconds.contains(time), "\(name).\(field)")
            }
            for (field, value) in [("scale", frame.scale), ("offsetX", frame.offsetX), ("offsetY", frame.offsetY)] {
                check.require(geometry.contains(value), "\(name).\(field)")
            }
            for (field, count) in [
                ("placements", frame.placements), ("visible", frame.visible), ("drawn", frame.drawn), ("sharp", frame.sharp),
                ("labelsVisible", frame.labelsVisible), ("labelsDrawn", frame.labelsDrawn), ("uploads", frame.uploads),
            ] {
                check.require(counts.contains(count), "\(name).\(field)")
            }
            check.require(bytes.contains(frame.uploadBytes), "\(name).uploadBytes")
            check.require(bytes.contains(frame.allocated), "\(name).allocated")
            let regions = frame.overlay?.regions ?? []
            check.require(entries.contains(regions.count), "\(name).overlay.regions")
            for (region, mark) in regions.enumerated() {
                check.require(contains(mark.rect), "\(name).overlay.regions[\(region)].rect")
                check.require(geometry.contains(mark.sourceScale ?? 0), "\(name).overlay.regions[\(region)].sourceScale")
            }
        }
        if let board = log.markedBoard {
            check.require(contains(board.bounds), "markedBoard.bounds")
            check.require(geometry.contains(board.deviceWidth), "markedBoard.deviceWidth")
            check.require(geometry.contains(board.deviceHeight), "markedBoard.deviceHeight")
        }
        if case .complete(let lastUpdate) = log.markRecovery {
            check.require(numbers.contains(lastUpdate), "markRecovery.complete.lastUpdate")
        }
        return check.failed
    }

    private static func contains(_ box: SceneBox) -> Bool {
        [box.minX, box.minY, box.maxX, box.maxY].allSatisfy(geometry.contains)
    }

    /// The first requirement that failed, by name.
    private struct Check {
        private(set) var failed: String?

        mutating func require(_ inRange: Bool, _ name: @autoclosure () -> String) {
            if failed == nil, !inRange {
                failed = name()
            }
        }
    }
}
