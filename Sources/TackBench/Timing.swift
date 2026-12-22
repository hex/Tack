import Foundation
import TackViewer

extension BenchLog {
    /// Seconds from `openedAt`, the wall-clock time `tack open` ran, to when `window` first showed
    /// every panel of its board drawn from an image, and every label; nil if it never did.
    public func coldOpen(window: Int, openedAt: Double) -> Double? {
        firstAllDrawn(window: window)?.presented.map { clock.wallTime(ofMedia: $0) - openedAt }
    }

    /// `window`'s first frame on screen that drew every panel of its board from an image, and every
    /// label.
    private func firstAllDrawn(window: Int) -> FrameRecord? {
        frames.first { frame in
            frame.window == window && frame.placements > 0 && frame.visible == frame.placements && frame.complete
                && (frame.presented ?? 0) > 0
        }
    }
}

/// A time the measured window's camera stopped within the path: two or more frames in a row drawn
/// with the same camera, after a frame drawn with another one.
public struct CameraStop: Hashable, Sendable {
    /// When the first frame at rest reached the screen.
    public let start: Double
    /// Seconds from `start` to the first frame at rest with every panel in view sharp and every label
    /// drawn; nil if the camera moved again, or the path ended, first.
    public let toSharp: Double?
    /// Seconds from the first frame at rest to the last.
    public let length: Double
}

extension BenchLog {
    public func stops() -> [CameraStop] {
        guard let path else { preconditionFailure("the \(scenario) log has no path: it never started") }
        let shown: [(frame: FrameRecord, presented: Double)] = frames.compactMap { frame in
            guard frame.window == measuredWindow, path.contains(frame.presentation), let presented = frame.presented,
                  presented > 0
            else { return nil }
            return (frame, presented)
        }
        var stops: [CameraStop] = []
        var index = 1
        while index < shown.count {
            guard !shown[index].frame.hasSameCamera(as: shown[index - 1].frame) else {
                index += 1
                continue
            }
            var end = index
            while end + 1 < shown.count && shown[end + 1].frame.hasSameCamera(as: shown[index].frame) {
                end += 1
            }
            if end > index {
                let start = shown[index].presented
                let sharp = shown[index...end].first { $0.frame.sharp == $0.frame.visible && $0.frame.complete }
                stops.append(CameraStop(
                    start: start, toSharp: sharp.map { $0.presented - start }, length: shown[end].presented - start))
            }
            index = end + 1
        }
        return stops
    }
}

/// How the regions a frame drew marks over cover the part of the board it shows.
public enum MarkCoverage: Hashable, Sendable {
    /// Every point of it inside exactly one region; with none of the board shown, no region.
    case exact
    /// `missing` of its `area` inside no region, in the square units the rectangles are given in:
    /// device pixels for a frame's.
    case holes(missing: Double, area: Double)
    /// A region that is not a finite rectangle with an area inside it, or two regions over one point.
    case invalid(String)
}

/// How `regions` cover `expected`, the part of the board a frame shows; nil when it shows none. The
/// scene is cut into strips at every region's left and right edge; in each strip the regions' spans,
/// top to bottom, must run from its top to its bottom, each starting where the one before ends.
public func markCoverage(of regions: [MarkRegion], over expected: SceneBox?) -> MarkCoverage {
    guard let expected else {
        return regions.isEmpty ? .exact : .invalid("\(regions.count) region\(regions.count == 1 ? "" : "s") over a frame that shows none of the board")
    }
    for region in regions.map(\.rect) {
        if let fault = rectangleFault(of: region, within: expected) {
            return .invalid(fault)
        }
    }
    let edges = Set(regions.flatMap { [$0.rect.minX, $0.rect.maxX] } + [expected.minX, expected.maxX]).sorted()
    var overlap = false
    var missing = 0.0
    for (left, right) in zip(edges, edges.dropFirst()) {
        let spans = regions.map(\.rect).filter { $0.minX <= left && right <= $0.maxX }
            .map { (minY: $0.minY, maxY: $0.maxY) }.sorted { ($0.minY, $0.maxY) < ($1.minY, $1.maxY) }
        let strip = sweep(spans, from: expected.minY, to: expected.maxY)
        overlap = overlap || strip.overlap
        missing += strip.uncovered * (right - left)
    }
    if overlap { return .invalid("regions overlap") }
    return missing == 0 ? .exact : .holes(missing: missing, area: expected.area)
}

/// Why `region` is no part of `expected`: not a finite rectangle with an area, or reaching outside it;
/// nil when it is one.
private func rectangleFault(of region: SceneBox, within expected: SceneBox) -> String? {
    guard [region.minX, region.minY, region.maxX, region.maxY].allSatisfy(\.isFinite),
          region.minX < region.maxX, region.minY < region.maxY
    else { return "region \(region) is not a finite rectangle with an area" }
    guard expected.contains(region) else { return "region \(region) reaches outside the board in view, \(expected)" }
    return nil
}

/// Why `region` cannot be what one tile drew of `expected`, the board in view: no part of it, a scale
/// no tile is painted at, or a rectangle reaching outside one cell of that scale, the scene square one
/// tile covers, counted from the scene's origin in both directions; nil when it can.
private func sourceFault(of region: MarkRegion, within expected: SceneBox) -> String? {
    if let fault = rectangleFault(of: region.rect, within: expected) {
        return fault
    }
    // A region that does not give its tile's scale is judged on where it lies alone.
    guard let scale = region.sourceScale else { return nil }
    // A power of two has a significand of 1.
    guard scale.isFinite, scale > 0, scale.significand == 1, scale <= Camera.maximumScale else {
        return "region \(region.rect) comes from a tile at \(reportNumber(scale))x, which is no scale tiles are painted at"
    }
    let side = Double(MarkTile.interior) / scale
    let column = (region.rect.minX / side).rounded(.down)
    let row = (region.rect.minY / side).rounded(.down)
    guard region.rect.maxX <= (column + 1) * side, region.rect.maxY <= (row + 1) * side else {
        return "region \(region.rect) reaches outside one tile at \(reportNumber(scale))x, a square \(reportNumber(side)) scene pixels wide"
    }
    return nil
}

/// How `spans`, sorted by top, cover `top..<bottom`: how much of it none covers, and whether one
/// starts above the bottom of those before it, a point in two regions.
private func sweep(
    _ spans: [(minY: Double, maxY: Double)], from top: Double, to bottom: Double
) -> (uncovered: Double, overlap: Bool) {
    var cursor = top
    var uncovered = 0.0
    var overlap = false
    for span in spans {
        guard span.minY == cursor else {
            overlap = overlap || span.minY < cursor
            uncovered += max(span.minY - cursor, 0)
            cursor = max(cursor, span.maxY)
            continue
        }
        cursor = span.maxY
    }
    return (uncovered + max(bottom - cursor, 0), overlap)
}

/// How the tiles a frame drew cover the board on its screen.
public struct MarkPixelCoverage: Hashable, Sendable {
    /// How its regions cover the device pixels of the board it shows, `holes` counted in device pixels.
    public let coverage: MarkCoverage
    /// Whether the frame shows at least one device pixel of the board: one that shows none draws no
    /// tile, and so says nothing about how the app draws marks.
    public let showsBoard: Bool
}

extension MarkedBoard {
    /// The most device pixels a side of a view Metal draws to: its largest texture.
    static let largestDrawable = 16384.0

    /// How `regions`, the tiles `frame` drew, cover the board on the screen: the part of the board in
    /// view and each region go through the rounding the renderer cuts a tile to, `Projection.devicePixels`,
    /// from the camera the frame drew, and the pixels each covers are swept as `markCoverage` sweeps
    /// rectangles. A strip of the board in view that covers no pixel's centre is no part of what the
    /// screen shows, and no tile draws it.
    public func pixelCoverage(of regions: [MarkRegion], in frame: FrameRecord) -> MarkPixelCoverage {
        let numbers = [frame.scale, frame.offsetX, frame.offsetY, deviceWidth, deviceHeight, bounds.minX, bounds.minY, bounds.maxX, bounds.maxY]
        guard numbers.allSatisfy(\.isFinite), frame.scale > 0, deviceWidth >= 1, deviceHeight >= 1 else {
            return MarkPixelCoverage(
                coverage: .invalid("the camera, the view or the board's bounds are not finite numbers, the scale and the view above zero"),
                showsBoard: false)
        }
        guard deviceWidth <= Self.largestDrawable, deviceHeight <= Self.largestDrawable else {
            return MarkPixelCoverage(
                coverage: .invalid(
                    "the view is \(reportNumber(deviceWidth)) x \(reportNumber(deviceHeight)) device pixels, "
                        + "and no drawable is over \(Int(Self.largestDrawable)) a side"),
                showsBoard: false)
        }
        let viewport = Viewport(size: ViewSize(width: deviceWidth, height: deviceHeight), backingScale: 1)
        let projection = Projection(camera: Camera(scale: frame.scale, offset: DevicePoint(x: frame.offsetX, y: frame.offsetY)))
        let visibleBoard = inView(of: frame)
        func pixels(_ box: SceneBox) -> SceneBox? {
            let rect = projection.devicePixels(
                minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY,
                width: Int(viewport.deviceWidth.rounded()), height: Int(viewport.deviceHeight.rounded()))
            guard !rect.isEmpty else { return nil }
            return SceneBox(minX: Double(rect.left), minY: Double(rect.top), maxX: Double(rect.right), maxY: Double(rect.bottom))
        }
        guard let pixelBoard = visibleBoard.flatMap(pixels) else {
            return MarkPixelCoverage(coverage: markCoverage(of: regions, over: nil), showsBoard: false)
        }
        var pixelRegions: [MarkRegion] = []
        for region in regions {
            if let fault = visibleBoard.flatMap({ sourceFault(of: region, within: $0) }) {
                return MarkPixelCoverage(coverage: .invalid(fault), showsBoard: true)
            }
            guard let box = pixels(region.rect) else {
                return MarkPixelCoverage(coverage: .invalid("region \(region.rect) covers no device pixel"), showsBoard: true)
            }
            pixelRegions.append(MarkRegion(rect: box, sourceScale: region.sourceScale))
        }
        return MarkPixelCoverage(coverage: markCoverage(of: pixelRegions, over: pixelBoard), showsBoard: true)
    }
}

/// A number as the report gives it: up to ten significant digits.
public func reportNumber(_ value: Double) -> String {
    String(format: "%.10g", value)
}
/// What a b or c log shows of window 1's marks.
public enum MarkEvidence: Hashable, Sendable {
    /// A log written before marks were measured.
    case notLogged
    /// A full run on a board without marks: it measures none.
    case control
    /// The log names its marks' policy but lacks this fact about the whole run, and shows no update in
    /// motion whose marks fail.
    case incomplete(String)
    case marked(MarkJudgement)
}

/// One update of window 1 in motion whose marks fail the bar.
public struct MarkMiss: Hashable, Sendable {
    public let update: Int
    public let reason: String

    public init(update: Int, reason: String) {
        self.update = update
        self.reason = reason
    }
}

/// What window 1 drew of its marks from its path's start on, in a run with marks.
public struct MarkJudgement: Hashable, Sendable {
    public let policy: MarkPolicy
    /// The first fact the log lacks: about the whole run, or else naming its update; nil when it has
    /// them all.
    public let missing: String?
    /// The updates in motion that drew marks other than the set measured, from a frame the GPU did not
    /// finish, or with the board in view not covered exactly once, by what the log shows of each.
    public let misses: [MarkMiss]
    /// The updates in motion that are judged: one that lacks a fact and shows no failure is left out.
    public let updatesInMotion: Int
    /// Updates in motion that drew a tile one scale below the one their camera needs.
    public let coarseUpdates: Int
    /// Updates in motion that showed no device pixel of the board and drew no tile: they prove nothing
    /// of how the app draws marks.
    public let updatesOffBoard: Int

    public init(
        policy: MarkPolicy, missing: String?, misses: [MarkMiss], updatesInMotion: Int, coarseUpdates: Int,
        updatesOffBoard: Int = 0
    ) {
        self.policy = policy
        self.missing = missing
        self.misses = misses
        self.updatesInMotion = updatesInMotion
        self.coarseUpdates = coarseUpdates
        self.updatesOffBoard = updatesOffBoard
    }
}

/// What a frame logged of the marks it drew: each fact, nil when the log lacks it, and the first one
/// it lacks, naming its update.
private struct OverlayFacts {
    var revision: DisplayedRevision?
    var completion: FrameCompletion?
    /// The tiles it drew as logged, a scale missing or not; nil when the log lacks the list.
    var listed: [MarkRegion]?
    /// The tiles it drew, each with its scale; nil when the log lacks the list or one tile's scale.
    var regions: [MarkRegion]?
    var missing: String?

    init(_ frame: FrameRecord) {
        let update = "update \(frame.update)"
        guard let overlay = frame.overlay else {
            missing = "\(update) has no record of its marks"
            return
        }
        var lacks: [String] = []
        revision = overlay.displayedRevision
        if revision == nil {
            lacks.append("\(update) does not name the revision of the marks it drew")
        }
        completion = overlay.completion
        if completion == nil {
            lacks.append("\(update) does not say whether the GPU finished its frame")
        }
        listed = overlay.regions
        if let listed {
            if listed.allSatisfy({ $0.sourceScale != nil }) {
                regions = listed
            } else {
                lacks.append("\(update) does not give the scale of a tile it drew marks from")
            }
        } else {
            lacks.append("\(update) does not list the regions it drew marks over")
        }
        missing = lacks.first
    }

    /// That `frame` had not completed on the GPU when the log was written.
    static func pending(_ frame: FrameRecord) -> String {
        "update \(frame.update)'s frame had not completed on the GPU when the log was written"
    }
}

/// What one update of window 1 shows of its marks.
private struct MarkReading {
    /// The first fact the log lacks about the update, naming it; nil when it has them all.
    var missing: String?
    /// Whether the camera moved in it; false too when the log does not say.
    var inMotion = false
    /// In motion: why its marks fail the bar, as far as the log shows; nil when nothing it shows fails.
    var miss: String?
    /// In motion: its marks pass with a tile one scale below the one the camera needs.
    var coarse = false
    /// In motion: it showed no device pixel of the board, and drew no tile.
    var offBoard = false
}

extension BenchLog {
    /// What the log shows of window 1's marks, from its path's first frame to the last one logged; nil
    /// for a scenario other than b and c. A fact the log lacks never hides a failure it shows: both stand.
    public func markEvidence() -> MarkEvidence? {
        guard scenario == "b" || scenario == "c" else { return nil }
        guard markPolicy != nil || markedBoard != nil || markRecovery != nil
            || frames.contains(where: { $0.moving != nil || $0.overlay != nil })
        else { return .notLogged }
        guard let markPolicy else { return .incomplete("the log does not name the policy window 1's marks played") }
        let measured = markFrames
        guard markPolicy != .controlFull else {
            guard markRecovery == .unmarked else {
                return .incomplete(markRecovery == nil
                    ? "the log does not say how window 1's tail ended" : "the log gives a control a tail of marks")
            }
            let unknown = measured.first { $0.moving == nil }
            return unknown.map { .incomplete("update \($0.update) does not say whether its camera moved") } ?? .control
        }
        guard let markedBoard else { return .incomplete("the log does not give the board and view its marks played over") }
        let tail: String? = switch markRecovery {
        case nil: "the log does not say how window 1's tail ended"
        case .unmarked?: "the log calls window 1's tail unmarked, which a run with marks never is"
        case .complete?, .timeout?: nil
        }
        var missing = tail
        var misses: [MarkMiss] = []
        var inMotion = 0
        var coarse = 0
        var offBoard = 0
        for frame in measured {
            let reading = reading(of: frame, on: markedBoard)
            missing = missing ?? reading.missing
            // An update in motion that lacks a fact and shows no failure is not counted: it is not judged.
            guard reading.inMotion, reading.missing == nil || reading.miss != nil else { continue }
            inMotion += 1
            if let miss = reading.miss {
                misses.append(MarkMiss(update: frame.update, reason: miss))
            }
            coarse += reading.coarse ? 1 : 0
            offBoard += reading.offBoard ? 1 : 0
        }
        if let tail, misses.isEmpty {
            return .incomplete(tail)
        }
        return .marked(MarkJudgement(
            policy: markPolicy, missing: missing, misses: misses, updatesInMotion: inMotion, coarseUpdates: coarse,
            updatesOffBoard: offBoard))
    }

    private func reading(of frame: FrameRecord, on board: MarkedBoard) -> MarkReading {
        var reading = MarkReading()
        guard let moving = frame.moving else {
            reading.missing = "update \(frame.update) does not say whether its camera moved"
            return reading
        }
        let facts = OverlayFacts(frame)
        reading.missing = facts.missing
        reading.inMotion = moving
        // At rest the camera's holds judge the marks.
        guard moving else { return reading }
        var misses: [String] = []
        let completion = facts.completion
        if completion == .pending {
            reading.missing = reading.missing ?? OverlayFacts.pending(frame)
        }
        if completion == .failed {
            misses.append("its frame failed on the GPU")
        }
        switch facts.revision {
        case DisplayedRevision.none?:
            misses.append("drew no marks, not revision \(board.revision)")
        case .revision(let drawn)? where drawn != board.revision:
            misses.append("drew revision \(drawn), not \(board.revision)")
        case .revision?, nil:
            break
        }
        // Where the regions lie proves a hole or an overlap whether or not each gives its tile's scale.
        if let listed = facts.listed {
            let pixels = board.pixelCoverage(of: listed, in: frame)
            switch pixels.coverage {
            case .exact:
                // Only regions that all give their scale, in a frame the log shows whole and passing,
                // prove what was drawn.
                if let regions = facts.regions {
                    reading.offBoard = !pixels.showsBoard
                    let coarse = MarkScale(covering: frame.scale).halved.value
                    reading.coarse = misses.isEmpty && reading.missing == nil && regions.contains { $0.sourceScale == coarse }
                }
            case .holes(let missing, let area):
                misses.append(
                    "left \(reportNumber(missing)) of \(reportNumber(area)) device pixels of the board in view without marks")
            case .invalid(let reason):
                misses.append(reason)
            }
        }
        reading.miss = misses.first
        return reading
    }
}

extension BenchLog {
    /// The updates in motion whose marks fail by what their own frames logged, for a log the report
    /// rejects: every frame of the measured window from the path's start on, the tail's last update
    /// trusted for none. Without a board in a view a drawable can have, only a frame the GPU failed
    /// proves a failure.
    public func provenMarkMisses() -> [MarkMiss] {
        measuredFrames.compactMap { frame in
            guard frame.moving == true else { return nil }
            let reason: String?
            if let markedBoard, markedBoard.undrawableSide == nil {
                reason = reading(of: frame, on: markedBoard).miss
            } else {
                reason = frame.overlay?.completion == .failed ? "its frame failed on the GPU" : nil
            }
            return reason.map { MarkMiss(update: frame.update, reason: $0) }
        }
    }
}

extension MarkedBoard {
    /// The part of the board `frame` shows, from the camera it drew; nil when it shows none.
    public func inView(of frame: FrameRecord) -> SceneBox? {
        let viewport = Viewport(size: ViewSize(width: deviceWidth, height: deviceHeight), backingScale: 1)
        let camera = Camera(scale: frame.scale, offset: DevicePoint(x: frame.offsetX, y: frame.offsetY))
        return SceneBox(Projection(camera: camera).visibleRect(in: viewport)).intersection(bounds)
    }
}

extension BenchLog {
    /// Why neither verdict on window 1's marks can be a pass, whatever its frames drew; nil for a run
    /// that counts, and for one without marks. A void or incomplete run, one whose tail timed out or is
    /// not named, one with a frame the verdicts rest on whose presented handler had not run, that does
    /// not say whether its camera moved or that lacks a fact about its marks, and one on a board that is
    /// not the fixture's cannot pass; what its frames prove failed still fails.
    public func markVerdictBar() -> String? {
        guard markPolicy == .full || markPolicy == .coarse, let markedBoard, path != nil else { return nil }
        if !voidReasons().isEmpty {
            return "the run is void"
        }
        if !shortfalls().isEmpty {
            return "the run is incomplete"
        }
        switch markRecovery {
        case nil: return "the log does not say how window 1's tail ended"
        case .unmarked?: return "the log calls window 1's tail unmarked, which a run with marks never is"
        case .timeout?: return "the log was written before window 1's tail settled"
        case .complete?: break
        }
        // The frames the verdicts rest on: those the tail kept, and every frame of the path.
        let kept = Set(markFrames.map(\.update))
        let needed = (markFrames + pathFrames.filter { !kept.contains($0.update) }).sorted { $0.update < $1.update }
        if let unresolved = needed.first(where: { $0.presented == nil }) {
            return "update \(unresolved.update) has no presentedTime"
        }
        for frame in needed {
            if frame.moving == nil {
                return "update \(frame.update) does not say whether its camera moved"
            }
            if let missing = OverlayFacts(frame).missing {
                return missing
            }
            if frame.overlay?.completion == .pending {
                return OverlayFacts.pending(frame)
            }
        }
        guard markedBoard.playsFixtureMarks else {
            return "the board's marks are revision \(markedBoard.revision), and the fixture's are revision 2"
        }
        return nil
    }
}

/// A time window 1's camera held still, in a b or c run with marks: from the first frame drawn at rest
/// after motion, confirmed by the next frame on screen drawing the same camera at rest, for at least
/// `BenchLog.markRecoveryLimit`.
public struct MarkHold: Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        /// The first frame that drew full marks came this long after the hold's start, within the limit.
        case recovered(microseconds: Int)
        /// No frame drew full marks within the limit; `firstFull` is how long after the start one first
        /// did, nil when none did.
        case missed(firstFull: Int?)
        /// No frame drew full marks within the limit, and how long after the start one first did is not
        /// known: a frame that may have drawn them on screen first has no presentation time, or the
        /// GPU's verdict on it, or a frame that may have started the hold has no presentation time.
        case missedUnknownTime
        /// The fact the log lacks to tell, naming its update.
        case unknown(String)
    }

    /// The update of the hold's first frame at rest, and when it reached the screen.
    public let update: Int
    public let start: Double
    public let outcome: Outcome

    public init(update: Int, start: Double, outcome: Outcome) {
        self.update = update
        self.start = start
        self.outcome = outcome
    }
}

extension BenchLog {
    /// How long a hold may take to draw full marks, in seconds.
    public static let markRecoveryLimit = 0.25

    /// Each hold of window 1's camera from its path's start on, in a b or c run with marks; nil for any
    /// other run. Frames are taken in update order. A hold starts at the first frame on screen at rest
    /// after a frame logged in motion, and runs while the frames on screen draw its camera at rest, for
    /// `markRecoveryLimit` or longer by the times logged. It recovers at its first frame on screen that
    /// drew the revision measured, from a frame the GPU finished, over the board in view exactly once
    /// from tiles at the scale its camera needs or finer. A miss stands once a frame reached the screen
    /// after the limit with nothing before it in doubt; the time of its first full marks is not known
    /// when a frame after the miss may have drawn them on screen first and the log cannot tell, or when
    /// a frame with no presentation time just before the hold may have started it. A
    /// recovery is not known when a frame before it may have drawn full marks on screen and the log
    /// cannot tell, when a frame with no presentation time may have started or ended the hold, or when
    /// a frame of the hold drew another revision or names none. Nor is a miss known when a frame with
    /// no presentation time just before the hold drew its camera at rest with marks not known to be
    /// short: on screen, it started the hold recovered.
    public func markHolds() -> [MarkHold]? {
        guard markPolicy == .full || markPolicy == .coarse, let markedBoard else { return nil }
        return holds(of: markFrames.sorted { $0.update < $1.update }, on: markedBoard).map(\.hold)
    }

    /// The holds a log the report rejects for a fault at `update` still proves missed, by the measured
    /// window's frames before that update alone, the tail's last update trusted for none; none when the
    /// fault names no update, or the board's view is one no drawable can have. A hold those frames do
    /// not show the end of, with no full marks among them, has no known first-full time.
    public func provenHoldMisses(before update: Int?) -> [MarkHold] {
        guard let update, let markedBoard, markedBoard.undrawableSide == nil else { return [] }
        return holds(of: measuredFrames.filter { $0.update < update }, on: markedBoard).compactMap { hold, open in
            switch hold.outcome {
            case .missed(nil):
                open ? MarkHold(update: hold.update, start: hold.start, outcome: .missedUnknownTime) : hold
            case .missed, .missedUnknownTime:
                hold
            case .recovered, .unknown:
                nil
            }
        }
    }

    /// Each hold among `frames`, in update order, as `markHolds` tells them, and whether it is open: no
    /// frame on screen follows its last, so frames after these may belong to it.
    private func holds(of frames: [FrameRecord], on markedBoard: MarkedBoard) -> [(hold: MarkHold, open: Bool)] {
        var holds: [(hold: MarkHold, open: Bool)] = []
        // Whether a frame was logged in motion since the last frame on screen at rest.
        var moved = false
        // The first frame with no presentation time since the last frame on screen.
        var unresolved: FrameRecord?
        // The frames with no presentation time since the last frame on screen that follow motion: on
        // screen, one at rest started a hold.
        var possibleStarts: [FrameRecord] = []
        var index = 0
        while index < frames.count {
            let first = frames[index]
            index += 1
            guard let start = first.presented, start > 0 else {
                // A frame known to be dropped moved the camera all the same.
                moved = moved || first.moving == true
                if first.presented == nil {
                    unresolved = unresolved ?? first
                    if moved {
                        possibleStarts.append(first)
                    }
                }
                continue
            }
            guard first.moving == false, moved else {
                moved = moved || first.moving == true
                unresolved = nil
                possibleStarts = []
                continue
            }
            var end = index - 1
            var open = true
            for next in index..<frames.count {
                guard let presented = frames[next].presented, presented > 0 else { continue }
                guard frames[next].moving == false, frames[next].hasSameCamera(as: first) else {
                    open = false
                    break
                }
                end = next
            }
            let hold = frames[(index - 1)...end]
            // The frames with no presentation time between the hold's last frame on screen and the next.
            let trailing = frames[(end + 1)...].prefix { ($0.presented ?? 0) <= 0 }.filter { $0.presented == nil }
            let before = unresolved
            let starts = possibleStarts
            index = end + 1
            moved = false
            unresolved = nil
            possibleStarts = []
            guard let last = frames[end].presented, last >= start + Self.markRecoveryLimit else { continue }
            let outcome = outcome(of: hold, after: before, possibleStarts: starts, trailing: trailing, on: markedBoard)
            holds.append((MarkHold(update: first.update, start: start, outcome: outcome), open))
        }
        return holds
    }

    /// How the hold of `frames`, from its first on screen to its last, came to full marks. `before` is a
    /// frame with no presentation time between the frame on screen before the hold and its first, and
    /// `possibleStarts` are those of them that follow motion. `trailing` are the frames with no
    /// presentation time between the hold's last frame and the next frame on screen: on screen, one at
    /// rest with the hold's camera went on with it.
    private func outcome(
        of frames: ArraySlice<FrameRecord>, after before: FrameRecord?, possibleStarts: [FrameRecord], trailing: [FrameRecord],
        on board: MarkedBoard
    ) -> MarkHold.Outcome {
        guard let first = frames.first, let start = first.presented else { preconditionFailure("a hold starts at a frame on screen") }
        let deadline = start + Self.markRecoveryLimit
        // The first frame that may have drawn full marks on screen in time while the log cannot tell.
        var doubt: String?
        // A frame reached the screen after the deadline with no doubt before it: updates reach the
        // screen in order, so no later one recovers the hold in time.
        var missed = false
        // After the miss, a frame that may have drawn full marks on screen while the log cannot tell:
        // the first frame known to draw them may not be the first that did.
        var lateDoubt = false
        var outcome: MarkHold.Outcome?
        for frame in frames where outcome == nil {
            let fullness = fullness(of: frame, on: board)
            guard let presented = frame.presented else {
                // It hides an earlier recovery unless it drew less than full marks at rest with the hold's camera.
                if !missed && !(frame.isAtRest(with: first) && fullness == .short) {
                    doubt = doubt ?? "update \(frame.update) has no presentedTime: its presented handler had not run when the log was written"
                }
                lateDoubt = lateDoubt || (missed && !(frame.isAtRest(with: first) && fullness == .short))
                continue
            }
            guard presented > 0 else { continue }
            missed = missed || (presented > deadline && doubt == nil)
            switch fullness {
            case .full:
                let after = Self.microseconds(presented - start)
                if missed {
                    outcome = lateDoubt ? .missedUnknownTime : .missed(firstFull: after)
                } else if let doubt {
                    outcome = .unknown(doubt)
                } else {
                    outcome = .recovered(microseconds: after)
                }
            case .short:
                break
            case .unknown(let fact):
                if presented <= deadline {
                    doubt = doubt ?? fact
                }
                lateDoubt = lateDoubt || missed
            }
        }
        let unsettled: MarkHold.Outcome? = missed ? (lateDoubt ? .missedUnknownTime : nil) : doubt.map(MarkHold.Outcome.unknown)
        var settled = outcome ?? unsettled ?? .missed(firstFull: nil)
        // A hold with no full marks on screen may have drawn them in a frame after its last on screen.
        if settled == .missed(firstFull: nil),
           trailing.contains(where: { $0.isAtRest(with: first) && fullness(of: $0, on: board) != .short })
        {
            settled = .missedUnknownTime
        }
        // A miss is not known while a frame that may have reached the screen just before the hold drew
        // its camera at rest with marks not known to be short: on screen, it started the hold recovered.
        switch settled {
        case .missed, .missedUnknownTime:
            if let start = possibleStarts.first(where: { $0.isAtRest(with: first) && fullness(of: $0, on: board) != .short }) {
                return .unknown("update \(start.update) has no presentedTime: the hold may have started with it")
            }
            // With less than full marks such a frame leaves the miss standing; on screen, it started the
            // hold earlier, so how long after the start full marks first came is not known.
            if case .missed(_?) = settled, possibleStarts.contains(where: { $0.isAtRest(with: first) }) {
                return .missedUnknownTime
            }
            return settled
        case .unknown:
            return settled
        case .recovered:
            break
        }
        // A hold that recovered kept one camera and the marks measured on screen from its first frame on.
        if let before {
            return .unknown("update \(before.update) has no presentedTime: the hold may have started with it")
        }
        for frame in frames {
            guard let presented = frame.presented else {
                if !frame.isAtRest(with: first) {
                    return .unknown("update \(frame.update) has no presentedTime: it drew in motion or another camera, and may have ended the hold")
                }
                continue
            }
            guard presented > 0 else { continue }
            switch frame.overlay?.displayedRevision {
            case nil:
                return .unknown("update \(frame.update) does not name the revision of the marks it drew")
            case DisplayedRevision.none?:
                return .unknown("update \(frame.update) drew no marks, not revision \(board.revision): the marks changed during the hold")
            case .revision(let drawn)? where drawn != board.revision:
                return .unknown("update \(frame.update) drew revision \(drawn), not \(board.revision): the marks changed during the hold")
            case .revision?:
                break
            }
        }
        return settled
    }

    /// The measured window's frames from its path's start on, through the last one the log needs when
    /// its tail completed; none when the path never started.
    private var markFrames: [FrameRecord] {
        guard let path else { return [] }
        let last: Int? = if case .complete(let lastUpdate)? = markRecovery { lastUpdate } else { nil }
        return frames.filter { frame in
            frame.window == measuredWindow && path.start <= frame.presentation && last.map { frame.update <= $0 } ?? true
        }
    }

    /// The last update the tail of a run with marks needs: the later of the path's last update and the
    /// first frame on screen `markRecoveryLimit` or longer after the first frame of the final hold, the
    /// frames at rest drawing one camera that the frames on screen end with. Nil until such a frame
    /// reached the screen, and while a frame up to that last update has no presentation time: it may
    /// yet reach the screen with another camera, and split the hold or start another.
    public func lastRequiredUpdate() -> Int? {
        let frames = markFrames.sorted { $0.update < $1.update }
        let shown = frames.compactMap { frame -> (frame: FrameRecord, presented: Double)? in
            guard let presented = frame.presented, presented > 0 else { return nil }
            return (frame, presented)
        }
        guard let pathEndUpdate = pathFrames.map(\.update).max(), let last = shown.last, last.frame.moving == false
        else { return nil }
        var first = shown.count - 1
        while first > 0, shown[first - 1].frame.moving == false, shown[first - 1].frame.hasSameCamera(as: last.frame) {
            first -= 1
        }
        let confirmed = shown[first].presented + Self.markRecoveryLimit
        guard let candidate = shown[first...].first(where: { $0.presented >= confirmed })?.frame.update else { return nil }
        let required = max(pathEndUpdate, candidate)
        guard !frames.contains(where: { $0.presented == nil && $0.update <= required }) else { return nil }
        return required
    }

    /// Whether every frame of the measured window in the path ran its presented and completed handlers.
    public var pathHandlersRan: Bool {
        !pathFrames.contains { $0.presented == nil || $0.gpuEnd == nil }
    }

    /// Whether every frame of the measured window from the path's start through `update` reached the
    /// screen or was dropped, has its GPU end time, and says in its record of its marks whether the GPU
    /// finished it; later updates are not looked at. A failure settles a frame, and stays in the log.
    func tailHandlersRan(through update: Int) -> Bool {
        !markFrames.contains { frame in
            let completion = frame.overlay?.completion
            return frame.update <= update && (frame.presented == nil || frame.gpuEnd == nil || completion == nil || completion == .pending)
        }
    }

    /// `seconds` in whole microseconds, the unit holds are judged in: a difference of two media times
    /// in seconds carries rounding error that can put 250 ms on either side of the limit.
    private static func microseconds(_ seconds: Double) -> Int {
        Int((seconds * 1_000_000).rounded())
    }

    private enum Fullness: Equatable {
        case full
        case short
        /// The fact the log lacks to tell, naming the update.
        case unknown(String)
    }

    /// Whether `frame` drew full marks: the revision measured over the board in view exactly once, from
    /// tiles at the scale its camera needs or finer, in a frame the GPU finished. A frame that shows
    /// none of the board draws none to judge.
    private func fullness(of frame: FrameRecord, on board: MarkedBoard) -> Fullness {
        let facts = OverlayFacts(frame)
        if facts.completion == .failed {
            return .short
        }
        if let missing = facts.missing {
            return .unknown(missing)
        }
        guard let completion = facts.completion, let regions = facts.regions else {
            preconditionFailure("a frame that lacks no fact has them all")
        }
        let pixels = board.pixelCoverage(of: regions, in: frame)
        if !pixels.showsBoard && pixels.coverage == .exact {
            return .unknown("update \(frame.update) shows none of the board, so it draws no marks to judge")
        }
        let needed = MarkScale(covering: frame.scale).value
        guard facts.revision == .revision(board.revision), pixels.coverage == .exact,
              regions.allSatisfy({ $0.sourceScale.map { $0 >= needed } ?? false })
        else { return .short }
        return completion == .pending ? .unknown(OverlayFacts.pending(frame)) : .full
    }
}

/// What a run with marks does with its log at a poll after its path ended.
public enum Publication: Hashable, Sendable {
    case wait
    case complete
    case timeout
}

/// What to do with the log at `now`: write it once the path's frames and the tail's frames ran their
/// handlers, `pathDone` and `recoveryDone`, else at `deadline` with what is known then, else wait.
public func publication(at now: Double, deadline: Double, pathDone: Bool, recoveryDone: Bool) -> Publication {
    if pathDone && recoveryDone { return .complete }
    return now >= deadline ? .timeout : .wait
}

/// The tail of a b or c run with marks, from its path's end until its log is written, once.
public struct MarkTail: Sendable {
    /// How long after the path's end the tail waits for the frames its log needs, in seconds.
    public static let limit = 2.0

    /// On the media clock. What a handler brings after it is not in the run, whenever a poll first sees it.
    public let deadline: Double
    /// When the tail began, on the media clock; nil for one made from its deadline.
    public let began: Double?
    /// When the presented handler of each update of window 1 ran since the tail began, on the media
    /// clock, and when its completed handler did. A handler not noted ran in time.
    private var presentedAt: [Int: Double] = [:]
    private var completedAt: [Int: Double] = [:]
    /// The last update of window 1 the log needs, once a frame at least 250 ms into the final hold
    /// reached the screen with every frame through that update resolved; it stays.
    public private(set) var lastRequired: Int?
    /// How the tail ended, once it did.
    public private(set) var ended: MarkRecovery?

    public init(deadline: Double) {
        self.deadline = deadline
        began = nil
    }

    /// The tail of a path whose last frame's presentation was due at `targetTime`, the end its log
    /// gives the path, begun in a callback that ran at `callbackTime`: the deadline is `limit` after
    /// the path's logged end, not after the callback.
    public init(pathEnd targetTime: Double, callback callbackTime: Double) {
        deadline = targetTime + Self.limit
        began = callbackTime
    }

    /// Whether the run draws window 1's final camera still: until the last update the log needs is known.
    public var wantsFrames: Bool {
        lastRequired == nil && ended == nil
    }

    /// Notes that the presented handler of window 1's `update` ran at `time`.
    public mutating func presented(update: Int, at time: Double) {
        presentedAt[update] = time
    }

    /// Notes that the completed handler of window 1's `update` ran at `time`.
    public mutating func completed(update: Int, at time: Double) {
        completedAt[update] = time
    }

    /// Notes that both handlers of window 1's `update` had run by `time`.
    public mutating func arrived(update: Int, at time: Double) {
        presented(update: update, at: time)
        completed(update: update, at: time)
    }

    /// `log` as it stood at the deadline: a frame whose presented handler ran later has no presentation
    /// time, and one whose completed handler ran later has no GPU times and is pending.
    public func asOfDeadline(_ log: BenchLog) -> BenchLog {
        func inTime(_ readyAt: Double?) -> Bool {
            guard let readyAt else { return true }
            return readyAt <= deadline
        }
        var log = log
        for index in log.frames.indices where log.frames[index].window == log.measuredWindow {
            let update = log.frames[index].update
            if !inTime(presentedAt[update]) {
                log.frames[index].presented = nil
            }
            if !inTime(completedAt[update]) {
                (log.frames[index].gpuStart, log.frames[index].gpuEnd) = (nil, nil)
                log.frames[index].overlay?.completion = .pending
            }
        }
        return log
    }

    /// Takes the log as it is at `now`; returns how the tail ended at the one poll that ends it, after
    /// which the log is written as of the deadline, and nil at every other. The log is judged as of
    /// the deadline: a poll after it completes the tail only on what handlers brought by then.
    public mutating func poll(_ log: BenchLog, at now: Double) -> MarkRecovery? {
        guard ended == nil else { return nil }
        let log = asOfDeadline(log)
        if lastRequired == nil {
            lastRequired = log.lastRequiredUpdate()
        }
        let settled = lastRequired.flatMap { log.tailHandlersRan(through: $0) ? $0 : nil }
        switch publication(at: now, deadline: deadline, pathDone: log.pathHandlersRan, recoveryDone: settled != nil) {
        case .wait:
            return nil
        case .complete:
            guard let settled else { preconditionFailure("the tail completes only once its last required frame ran its handlers") }
            ended = .complete(lastUpdate: settled)
        case .timeout:
            ended = .timeout
        }
        return ended
    }
}

/// Where a window's cold open went, each in seconds from `tack open`; nil for what never happened.
public struct OpenBreakdown: Hashable, Sendable {
    public let firstFrame: Double?
    public let lastImage: Double?
    public let lastLabel: Double?
    public let allDrawn: Double?
}

extension BenchLog {
    /// `window`'s cold open, its textures counted up to the first frame that draws everything: those
    /// made after that frame began encoding are not part of it.
    public func openBreakdown(window: Int, openedAt: Double) -> OpenBreakdown {
        let since = { (media: Double) in clock.wallTime(ofMedia: media) - openedAt }
        let firstShown = frames.first { $0.window == window && ($0.presented ?? 0) > 0 }?.presented
        let end = firstAllDrawn(window: window)?.encodeStart ?? .infinity
        let lastMade = { (kind: MadeTexture.Kind) in
            made.filter { $0.window == window && $0.kind == kind && $0.time <= end }.map(\.time).max()
        }
        return OpenBreakdown(
            firstFrame: firstShown.map(since), lastImage: lastMade(.image).map(since),
            lastLabel: lastMade(.label).map(since), allDrawn: coldOpen(window: window, openedAt: openedAt))
    }
}

extension BenchLog {
    /// The events that make the run void, in the order they came; empty for a run that counts: the
    /// measured window's last cover or show at or before the path's start when it is a cover, and
    /// within the path, ends included, the measured window covered or the screens changed.
    public func voidReasons() -> [BenchEvent] {
        guard let path else { return [] }
        let startState = events.last { event in
            event.time <= path.start && event.window == measuredWindow
                && (event.kind == .windowCovered || event.kind == .windowVisible)
        }
        let coveredAtStart = startState.flatMap { $0.kind == .windowCovered && $0.time < path.start ? $0 : nil }
        return (coveredAtStart.map { [$0] } ?? []) + events.filter { event in
            guard path.start <= event.time && event.time <= path.end else { return false }
            return switch event.kind {
            case .windowCovered: event.window == measuredWindow
            case .screensChanged: true
            case .windowVisible, .windowScreen, .windowResized, .windowClosed, .appActive, .appInactive: false
            }
        }
    }
}

extension BenchLog {
    /// Whether macOS resized the measured window during the path, ends included. Metal gives frames
    /// drawn while a window resizes a presentedTime of 0, though they reach the screen: such a path has
    /// no count of its frames on screen.
    public var resizesWindow: Bool {
        guard let path else { return false }
        return events.contains { $0.kind == .windowResized && $0.window == measuredWindow && path.contains($0.time) }
    }
}

extension BenchLog {
    /// The images d's `tack add` puts on the board while its path plays.
    public static let imagesAdded = 50

    /// What the scenario did not do, one line each; empty when it ran in full: a path that started
    /// before its window showed the board, one with fewer than two frames on screen and so no frame
    /// time to count unless its window resized, frames with no GPU end time whose GPU deadline cannot be checked, c whose screen
    /// never showed the largest scale, d whose window drew fewer than `imagesAdded` more panels in the
    /// path than at its start, e without three windows open when its path started or with one of them
    /// closed before it ended, f with frames that left the fit, each named.
    public func shortfalls() -> [String] {
        guard path != nil else { preconditionFailure("the \(scenario) log has no path: it never started") }
        let inPath = pathFrames
        let early = inPath.first?.placements == 0
            ? ["the path started before the board loaded: its first frame shows no panels"] : []
        let shown = inPath.filter { ($0.presented ?? 0) > 0 }.count
        let uncounted = shown < 2 && !resizesWindow
            ? ["\(shown) of \(inPath.count) frames in the path reached the screen: no frame time to count"] : []
        let neverCompleted = inPath.filter { $0.gpuEnd == nil }.count
        let incomplete = neverCompleted > 0
            ? ["\(neverCompleted) of \(inPath.count) frames in the path never completed on the GPU before the log was written: their GPU deadline cannot be checked"]
            : []
        let zeroEnd = inPath.filter { ($0.gpuEnd ?? 1) <= 0 }.count
        let untimed = zeroEnd > 0
            ? ["\(zeroEnd) of \(inPath.count) frames in the path completed with zero GPU timestamps: their GPU deadline cannot be checked"]
            : []
        return early + uncounted + incomplete + untimed + scenarioShortfalls(inPath)
    }

    private func scenarioShortfalls(_ inPath: [FrameRecord]) -> [String] {
        switch scenario {
        case "c":
            let largest = inPath.map(\.scale).max() ?? 0
            guard largest >= Camera.maximumScale else {
                return ["c never zoomed to \(Int(Camera.maximumScale))x: the largest scale in the path is \(String(format: "%g", largest))x"]
            }
            let shown = inPath.filter { ($0.presented ?? 0) > 0 }.map(\.scale).max() ?? 0
            guard shown < Camera.maximumScale else { return [] }
            return ["c never showed \(Int(Camera.maximumScale))x: its \(Int(Camera.maximumScale))x frames in the path never reached the screen, the largest scale shown is \(String(format: "%g", shown))x"]
        case "d":
            guard let first = inPath.first?.placements else { return ["d drew no frame in the path"] }
            let most = inPath.map(\.placements).max() ?? first
            guard most > first else { return ["d added no panels: \(first) throughout the path"] }
            let added = most - first
            guard added < Self.imagesAdded else { return [] }
            return ["d added \(added) panel\(added == 1 ? "" : "s"), not \(Self.imagesAdded): \(first) to \(most) in the path"]
        case "e":
            let open = windowsAtPathStart.count
            let tooFew = open < 3 ? ["e had \(open) window\(open == 1 ? "" : "s") open when its path started, not 3"] : []
            // The windows are counted at the update that starts the path, before its first presentation.
            let closed = events.filter { event in
                guard event.kind == .windowClosed, let window = event.window, let path else { return false }
                return windowsAtPathStart.contains(window) && event.time <= path.end
            }
            return tooFew + closed.compactMap(\.window).map { "e closed window \($0) before its path ended" }
        case "f":
            let short = inPath.filter { $0.visible < $0.placements }
            guard !short.isEmpty else { return [] }
            let frames = short.map { "update \($0.update) shows \($0.visible) of \($0.placements) panels" }
            return ["f left the fit in \(short.count) of \(inPath.count) frames in the path: \(frames.joined(separator: ", "))"]
        default:
            return []
        }
    }
}

extension BenchLog {
    /// Whether `window`'s latest frame that reached the screen drew `camera` with every panel whose
    /// image is in view sharp and every label in view drawn.
    public func shownSharp(window: Int, at camera: Camera) -> Bool {
        guard let shown = frames.last(where: { $0.window == window && ($0.presented ?? 0) > 0 }) else { return false }
        return shown.scale == camera.scale && shown.offsetX == camera.offset.x && shown.offsetY == camera.offset.y
            && shown.complete && shown.sharp == shown.visible
    }
}

/// The longest GPU time of the measured window's frames in the path, and how many of them it covers:
/// a frame whose command buffer never completed, or completed with zero GPU timestamps, has none.
public struct GPUMaximum: Hashable, Sendable {
    /// Seconds; nil when no frame has a GPU time.
    public let time: Double?
    public let frames: Int
    /// Frames whose command buffer never completed before the log was written.
    public let neverCompleted: Int
    /// Frames whose command buffer completed with zero GPU timestamps: Metal gave no timing.
    public let zeroTimestamps: Int
    public let of: Int
}

extension BenchLog {
    /// The measured window's frames in the path whose presented handler never ran before the log was
    /// written.
    public func unpresented() -> [FrameRecord] {
        pathFrames.filter { $0.presented == nil }
    }

    public func gpuMaximum() -> GPUMaximum {
        let frames = pathFrames
        let times = frames.compactMap(\.gpuTime)
        let neverCompleted = frames.filter { $0.gpuEnd == nil }.count
        return GPUMaximum(
            time: times.max(), frames: times.count, neverCompleted: neverCompleted,
            zeroTimestamps: frames.count - times.count - neverCompleted, of: frames.count)
    }

    /// The measured window's frames whose presentation falls within the path, ends included; none
    /// when the path never started.
    public var pathFrames: [FrameRecord] {
        guard let path else { return [] }
        return frames.filter { $0.window == measuredWindow && path.contains($0.presentation) }
    }
}

extension FrameRecord {
    /// Whether the frame drew `other`'s camera with no motion logged.
    fileprivate func isAtRest(with other: FrameRecord) -> Bool {
        moving == false && hasSameCamera(as: other)
    }

    /// The GPU's time on the frame; nil until its command buffer completed, and when it completed
    /// with zero GPU timestamps.
    public var gpuTime: Double? {
        guard let start = gpuStart, let end = gpuEnd, start > 0, end > 0 else { return nil }
        return end - start
    }
}
