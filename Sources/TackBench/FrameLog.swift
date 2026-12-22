import Foundation
import TackCore
import TackViewer

/// What bench mode writes when its path ends: every frame the app's windows drew from launch on.
/// Times are media-clock seconds, the clock CACurrentMediaTime() and the display link read, unless
/// named wall-clock.
public struct BenchLog: Codable, Hashable, Sendable {
    public var scenario: String
    /// The two clocks read back to back at launch, to turn a media time into a wall-clock time.
    public var clock: ClockReading
    /// The window the path moves; windows are numbered from 1 in the order they opened.
    public var measuredWindow: Int
    /// The first and last presentation times the path covers; nil if the path never started.
    public var path: PathSpan?
    /// MTLDevice.currentAllocatedSize when the path started, in bytes.
    public var allocatedAtPathStart: Int?
    /// The process's memory budget for the windows open when the path started.
    public var budget: MemoryBudget?
    /// The windows open when the path started, by number; empty until it starts.
    public var windowsAtPathStart: [Int] = []
    /// When the main thread was busy: each span from the main run loop waking to its next sleep,
    /// without the display-link callbacks inside it.
    public var mainThreadBusy: [BusySpan] = []
    /// The display-link updates the self-test skipped on purpose: no drawable presented.
    public var skipped: [SkippedUpdate]
    /// Each image and label texture whose pixels reached the main thread, ready to upload.
    public var made: [MadeTexture] = []
    /// For each window open when the log was written, its thumbnail reads that did not get a slot
    /// when they asked; nil in a log written before they were counted.
    public var readsWaited: [Int: Int]?
    /// For each window open when the log was written, the read slots its thumbnails held then; nil in
    /// a log written before they were counted.
    public var readSlotsHeld: [Int: Int]?
    /// What macOS reported about the windows and the app while bench mode ran: a covered window or
    /// another app in front explains frames that never reached the screen.
    public var events: [BenchEvent] = []
    public var frames: [FrameRecord]
    /// b and c: the policy window 1's marks played; nil for the other scenarios and in a log written
    /// before marks were measured.
    public var markPolicy: MarkPolicy?
    /// b and c with marks: the board and view the path played them over; nil otherwise.
    public var markedBoard: MarkedBoard?
    /// b and c: how window 1's tail ended before the log was written; nil for the other scenarios.
    public var markRecovery: MarkRecovery?

    public init(
        scenario: String, clock: ClockReading, measuredWindow: Int, path: PathSpan?, allocatedAtPathStart: Int?,
        skipped: [SkippedUpdate], frames: [FrameRecord]
    ) {
        self.scenario = scenario
        self.clock = clock
        self.measuredWindow = measuredWindow
        self.path = path
        self.allocatedAtPathStart = allocatedAtPathStart
        self.skipped = skipped
        self.frames = frames
    }
}

/// How window 1 of a b or c run paints its marks.
public enum MarkPolicy: String, Codable, Hashable, Sendable {
    /// Every frame paints its marks at the scale its camera needs.
    case full
    /// A frame drawn while the camera moves paints them one scale below that.
    case coarse
    /// full, on a board with no marks: the control run, which has no marks to measure.
    case controlFull

    /// The level window 1 plans a frame's marks at. `active` is whether the camera moves in that frame:
    /// a gesture, its momentum, or a glide alone, as a wheel notch starts.
    public func level(active: Bool) -> MarkLevel {
        self == .coarse && active ? .coarse : .full
    }
}

/// A coarse run given a board with no marks: it has nothing to measure.
public struct MissingWorkload: Error, Hashable, Sendable, CustomStringConvertible {
    public let selector: String

    public init(selector: String) {
        self.selector = selector
    }

    public var description: String {
        "TACK_BENCH is \"\(selector)\", which measures marks, and the board has none"
    }
}

/// TACK_BENCH's value: a scenario's name, and for b and c the policy of window 1's marks, coarse after
/// "+coarse" and full without it.
public struct BenchSelector: Hashable, Sendable {
    /// The scenario's name, as the log records it.
    public let scenario: String
    /// full or coarse for b and c; nil for the other scenarios.
    public let marks: MarkPolicy?

    private static let coarse = "+coarse"

    /// nil for a value with a suffix other than "+coarse" after b or c.
    public init?(_ value: String) {
        switch value {
        case "b", "c":
            (scenario, marks) = (value, .full)
        case "b" + Self.coarse, "c" + Self.coarse:
            (scenario, marks) = (String(value.dropLast(Self.coarse.count)), .coarse)
        default:
            guard !value.contains("+") else { return nil }
            (scenario, marks) = (value, nil)
        }
    }

    /// The value it was read from.
    public var name: String {
        marks == .coarse ? scenario + Self.coarse : scenario
    }

    /// The policy window 1 plays on a board with marks, or without when `marked` is false: a full run
    /// on a board without marks is the control. nil for a scenario other than b and c.
    public func policy(marked: Bool) -> Result<MarkPolicy, MissingWorkload>? {
        guard let marks else { return nil }
        guard !marked else { return .success(marks) }
        return marks == .coarse ? .failure(MissingWorkload(selector: name)) : .success(.controlFull)
    }
}

/// The camera window 1 jumps to at its path's first update in b and c.
public enum BenchJump {
    /// b's scale: 25%.
    public static let coldPanScale = 0.25

    /// b: 25%, the board's top-left corner, from `bounds`, at the view's.
    public static func coldPan(bounds: SceneRect) -> Camera {
        Camera(scale: coldPanScale, offset: DevicePoint(x: -bounds.minX * coldPanScale, y: -bounds.minY * coldPanScale))
    }

    /// c: Actual Size, the top-right corner of `lastImage`, the frame of the board's last image, at the
    /// view's centre.
    public static func farRow(lastImage: SceneRect, viewport: Viewport) -> Camera {
        let center = DevicePoint(x: viewport.deviceWidth / 2, y: viewport.deviceHeight / 2)
        return Camera(scale: 1, offset: DevicePoint(
            x: center.x - lastImage.maxX, y: center.y - lastImage.minY))
    }
}

/// A file bench mode writes beside its log, `<log>.<suffix>`: its lines, each ending in a newline.
public struct BenchMarker: Hashable, Sendable {
    public let suffix: String
    public let lines: [String]

    public init(suffix: String, lines: [String]) {
        self.suffix = suffix
        self.lines = lines
    }

    /// The marks of window 1, the window the path moves, are ready for its path's first camera: the
    /// app's process ID, then the revision of those marks.
    public static func overlayReady(pid: Int32, revision: Revision) -> BenchMarker {
        BenchMarker(suffix: "overlay-ready-1", lines: [String(pid), String(revision.value)])
    }

    /// Writes the file beside `log`, replacing any there at once.
    public func write(besideLog log: String) throws {
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: URL(filePath: "\(log).\(suffix)"), options: .atomic)
    }
}

/// What window 1 shows once every tile of marks its path's first camera needs is ready: the set of
/// marks, by generation and revision, its view and that camera. A board from another folder or with
/// another layout is always another generation.
public struct MarkStartCertificate: Hashable, Sendable {
    public var generation: Int
    public var revision: Revision
    public var viewport: Viewport
    public var camera: Camera

    public init(generation: Int, revision: Revision, viewport: Viewport, camera: Camera) {
        self.generation = generation
        self.revision = revision
        self.viewport = viewport
        self.camera = camera
    }

    /// Why the path cannot start on `now`, what window 1 shows as it would start, nil when the tiles
    /// are not all ready then; nil when `now` is this.
    public func mismatch(_ now: MarkStartCertificate?) -> String? {
        guard let now else { return "the tiles of marks for the path's first camera are no longer all ready" }
        if now.generation != generation || now.revision != revision {
            return "window 1 shows marks of generation \(now.generation) at revision \(now.revision), "
                + "not generation \(generation) at revision \(revision), whose tiles were ready"
        }
        func describe(_ viewport: Viewport) -> String {
            String(format: "%g x %g points at %gx", viewport.size.width, viewport.size.height, viewport.backingScale)
        }
        if now.viewport != viewport {
            return "window 1 is \(describe(now.viewport)), not \(describe(viewport)) as when its marks were ready"
        }
        func describe(_ camera: Camera) -> String {
            // A negated zero offset prints as 0.
            let number = { (value: Double) in String(format: "%g", value == 0 ? 0 : value) }
            return "\(number(camera.scale))x from (\(number(camera.offset.x)), \(number(camera.offset.y)))"
        }
        if now.camera != camera {
            return "the path's first camera is at \(describe(now.camera)), not \(describe(camera)) as when its marks were ready"
        }
        return nil
    }
}

/// Why a board window 1 takes before its path starts ends the run; nil when the run goes on with
/// `policy`, the one that board sets. `markStart` is what `<log>.overlay-ready-1` was written for, nil
/// when it was not written: a board without marks at `revision` after it would start the path as a
/// control on marks the harness was told are ready.
public func certifiedStartRefusal(markStart: MarkStartCertificate?, policy: MarkPolicy, revision: Revision) -> String? {
    guard markStart != nil && policy == .controlFull, let markStart else { return nil }
    return "window 1 took revision \(revision) of its board, which has no marks, after the marks of revision "
        + "\(markStart.revision) were named ready for the path's first camera"
}

/// A rectangle of the scene by its edges, which stay exact where an origin plus a size would round.
public struct SceneBox: Codable, Hashable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public init(_ rect: SceneRect) {
        self.init(minX: rect.minX, minY: rect.minY, maxX: rect.maxX, maxY: rect.maxY)
    }

    /// Where it and `other` overlap; nil when they share no area.
    public func intersection(_ other: SceneBox) -> SceneBox? {
        let box = SceneBox(
            minX: max(minX, other.minX), minY: max(minY, other.minY), maxX: min(maxX, other.maxX), maxY: min(maxY, other.maxY))
        return box.minX < box.maxX && box.minY < box.maxY ? box : nil
    }

    public var area: Double {
        (maxX - minX) * (maxY - minY)
    }

    /// Whether every point of `other` is inside it.
    public func contains(_ other: SceneBox) -> Bool {
        minX <= other.minX && other.maxX <= maxX && minY <= other.minY && other.maxY <= maxY
    }
}

extension SceneBox: CustomStringConvertible {
    /// Its top-left and bottom-right corners, as the report gives them.
    public var description: String {
        "(\(reportNumber(minX)), \(reportNumber(minY)))-(\(reportNumber(maxX)), \(reportNumber(maxY)))"
    }
}

/// Where one tile of marks a frame drew shows: the scene it covered, its square cut to the board and
/// the view, and the scale the tile was painted at.
public struct MarkRegion: Codable, Hashable, Sendable {
    public var rect: SceneBox
    /// Bitmap pixels per scene pixel; nil only in a log that lacks it.
    public var sourceScale: Double?

    public init(rect: SceneBox, sourceScale: Double?) {
        self.rect = rect
        self.sourceScale = sourceScale
    }
}

/// The revision of the set of marks a frame drew, or that it drew none.
public enum DisplayedRevision: Codable, Hashable, Sendable {
    case none
    case revision(UInt64)

    /// Read from a number, or the word "none".
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let revision = try? container.decode(UInt64.self) {
            self = .revision(revision)
            return
        }
        let word = try container.decode(String.self)
        guard word == "none" else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "a displayed revision is a number or \"none\", got \"\(word)\"")
        }
        self = .none
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .none: try container.encode("none")
        case .revision(let revision): try container.encode(revision)
        }
    }
}

/// Whether the GPU finished a frame's command buffer, as far as the log knows.
public enum FrameCompletion: String, Codable, Hashable, Sendable {
    /// Not known when the log was written.
    case pending
    case succeeded
    case failed
}

/// What one frame of window 1 drew of its marks in a b or c run with marks. A field is nil only in a
/// log that lacks it.
public struct OverlayFrame: Codable, Hashable, Sendable {
    public var displayedRevision: DisplayedRevision?
    public var completion: FrameCompletion?
    /// Each tile drawn, in the order drawn; empty when the frame drew none.
    public var regions: [MarkRegion]?

    public init(displayedRevision: DisplayedRevision?, completion: FrameCompletion?, regions: [MarkRegion]?) {
        self.displayedRevision = displayedRevision
        self.completion = completion
        self.regions = regions
    }
}

/// The board and view window 1's path plays its marks over in a b or c run with marks: the revision of
/// those marks, the board's bounds and the view's size in device pixels.
public struct MarkedBoard: Codable, Hashable, Sendable {
    public var revision: UInt64
    public var bounds: SceneBox
    public var deviceWidth: Double
    public var deviceHeight: Double

    public init(revision: UInt64, bounds: SceneBox, deviceWidth: Double, deviceHeight: Double) {
        self.revision = revision
        self.bounds = bounds
        self.deviceWidth = deviceWidth
        self.deviceHeight = deviceHeight
    }
}

/// Why a run whose marks were named ready in `certifiedViewport` cannot count when window 1 is about to
/// draw in `viewport`; nil while the view is the one certified. `ended` is whether the path has ended:
/// until the log is written its tail draws the frames the log needs, in the same view.
public func certifiedViewRefusal(certifiedViewport: Viewport, viewport: Viewport, ended: Bool) -> String? {
    guard viewport != certifiedViewport else { return nil }
    return ended
        ? "window 1's view changed after the path, before its log was written"
        : "window 1's view changed during the path"
}

extension MarkedBoard {
    /// Whether the path played the fixture's marks: the fixture's board with marks is revision 2, one
    /// batch of marks over the control's revision 1.
    public var playsFixtureMarks: Bool {
        revision == 2
    }
}

/// How the tail of a b or c run ended: after its path, a run with marks draws window 1's final camera
/// until the frame 250 ms after its first frame at rest reached the screen, and writes its log once
/// every frame of window 1 through that one ran its handlers, or 2 s after the path's end.
public enum MarkRecovery: Codable, Hashable, Sendable {
    /// A control, a run on a board without marks: its log is written as for the other scenarios.
    case unmarked
    /// Every frame through `lastUpdate`, the last one the log needs, ran its handlers.
    case complete(lastUpdate: Int)
    /// The tail had not settled 2 s after the path's end: the log holds what was known then.
    case timeout
}

/// A change macOS reported to a window or to the app.
public struct BenchEvent: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// At least part of the window is on screen.
        case windowVisible
        /// The window is fully covered, off screen or on another Space.
        case windowCovered
        /// The screen the window is on, when it opens and each time it moves to another.
        case windowScreen
        /// The window's size changed.
        case windowResized
        /// A display was added, removed, or changed its size or arrangement.
        case screensChanged
        /// The window closed: it draws no more frames.
        case windowClosed
        case appActive
        case appInactive
    }

    /// Media-clock seconds.
    public var time: Double
    /// nil for the app's events.
    public var window: Int?
    public var kind: Kind
    /// For windowScreen: the screen's name, display id and maximum refresh rate; for windowResized: the
    /// window's new size in points.
    public var detail: String

    public init(time: Double, window: Int?, kind: Kind, detail: String) {
        self.time = time
        self.window = window
        self.kind = kind
        self.detail = detail
    }
}

public struct MadeTexture: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case image
        case label
    }

    /// Where an image's thumbnail pixels came from.
    public enum Source: String, Codable, Sendable {
        /// Its thumbnail file.
        case file
        /// A decode of the stored image.
        case decoded
    }

    public var window: Int
    public var kind: Kind
    /// Media-clock seconds.
    public var time: Double
    /// For an image; nil for a label, and in a log written before sources were logged.
    public var source: Source?
    /// For an image, the path board.json gives it, as "images/<digest>.<extension>"; nil for a label,
    /// and in a log written before images were logged.
    public var image: String?

    public init(window: Int, kind: Kind, time: Double, source: Source? = nil, image: String? = nil) {
        self.window = window
        self.kind = kind
        self.time = time
        self.source = source
        self.image = image
    }
}

public struct SkippedUpdate: Codable, Hashable, Sendable {
    public var window: Int
    public var update: Int
    /// The display link's targetPresentationTimestamp for the update.
    public var presentation: Double

    public init(window: Int, update: Int, presentation: Double) {
        self.window = window
        self.update = update
        self.presentation = presentation
    }
}

public struct ClockReading: Codable, Hashable, Sendable {
    /// Seconds since 1970.
    public var wall: Double
    public var media: Double

    public init(wall: Double, media: Double) {
        self.wall = wall
        self.media = media
    }

    public func wallTime(ofMedia time: Double) -> Double {
        wall + (time - media)
    }
}

public struct PathSpan: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public func contains(_ time: Double) -> Bool {
        start <= time && time <= end
    }
}

/// A span of media time in which the main thread was busy.
public struct BusySpan: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

/// One frame a window drew: a display-link update it rendered and presented.
public struct FrameRecord: Codable, Hashable, Sendable {
    public var window: Int
    /// Counts the window's display-link updates from 0, skipped ones included.
    public var update: Int
    /// The display link's targetTimestamp: the deadline to present by.
    public var target: Double
    /// The display link's targetPresentationTimestamp: when the frame should reach the screen.
    public var presentation: Double
    /// When the update reached the app.
    public var callback: Double
    /// The CPU's work on the frame, from after bench mode's path step to present: the step runs from
    /// `callback` to `encodeStart`.
    public var encodeStart: Double
    public var encodeEnd: Double
    /// Read as the drawable's present() returned: the latest the app can have called it.
    public var presentReturned: Double
    /// The drawable's presentedTime: when it reached the screen, 0 if it never did.
    public var presented: Double?
    /// The command buffer's GPU work.
    public var gpuStart: Double?
    public var gpuEnd: Double?
    /// The first update after the display link was paused, or the window's first.
    public var resumed: Bool
    /// The camera the frame drew.
    public var scale: Double
    public var offsetX: Double
    public var offsetY: Double
    /// Panels on the board, panels whose image is in view, those drawn from an image texture, and
    /// those drawn at the resolution their size on screen needs. A panel with only its label band in
    /// view counts in the labels alone.
    public var placements: Int
    public var visible: Int
    public var drawn: Int
    public var sharp: Int
    /// Labels in view, and those drawn.
    public var labelsVisible: Int
    public var labelsDrawn: Int
    /// Textures uploaded in this frame's command buffer, and their pixel bytes.
    public var uploads: Int
    public var uploadBytes: Int
    /// MTLDevice.currentAllocatedSize as the frame was encoded, in bytes.
    public var allocated: Int
    /// Whether the camera moved in the frame: a gesture, its momentum or a glide. nil in a log written
    /// before it was recorded.
    public var moving: Bool?
    /// b and c with marks: what window 1's frame drew of them from the path's start on; nil otherwise.
    public var overlay: OverlayFrame?

    public init(
        window: Int, update: Int, target: Double, presentation: Double, callback: Double, encodeStart: Double,
        encodeEnd: Double, presentReturned: Double, presented: Double?, gpuStart: Double?, gpuEnd: Double?,
        resumed: Bool, scale: Double, offsetX: Double, offsetY: Double, placements: Int, visible: Int, drawn: Int,
        sharp: Int, labelsVisible: Int, labelsDrawn: Int, uploads: Int, uploadBytes: Int, allocated: Int,
        moving: Bool? = nil, overlay: OverlayFrame? = nil
    ) {
        self.window = window
        self.update = update
        self.target = target
        self.presentation = presentation
        self.callback = callback
        self.encodeStart = encodeStart
        self.encodeEnd = encodeEnd
        self.presentReturned = presentReturned
        self.presented = presented
        self.gpuStart = gpuStart
        self.gpuEnd = gpuEnd
        self.resumed = resumed
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.placements = placements
        self.visible = visible
        self.drawn = drawn
        self.sharp = sharp
        self.labelsVisible = labelsVisible
        self.labelsDrawn = labelsDrawn
        self.uploads = uploads
        self.uploadBytes = uploadBytes
        self.allocated = allocated
        self.moving = moving
        self.overlay = overlay
    }

    /// Every panel in view drawn from its image, and every label in view drawn.
    public var complete: Bool {
        drawn == visible && labelsDrawn == labelsVisible
    }

    public func hasSameCamera(as other: FrameRecord) -> Bool {
        scale == other.scale && offsetX == other.offsetX && offsetY == other.offsetY
    }
}
