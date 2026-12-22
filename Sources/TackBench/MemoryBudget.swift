import TackViewer

/// The memory budget for the whole process, set by window size: what
/// the boards open and their windows can hold at once. Bench mode logs it when the path
/// starts; scenario e's peak footprint is held to its total.
public struct MemoryBudget: Codable, Hashable, Sendable {
    /// A board window open when the path started: its size in device pixels, and what Metal
    /// allocates for a drawable that size.
    public struct Window: Codable, Hashable, Sendable {
        public var width: Int
        public var height: Int
        public var drawable: Int

        public init(width: Int, height: Int, drawable: Int) {
            self.width = width
            self.height = height
            self.drawable = drawable
        }
    }

    /// The board windows open.
    public var windows: [Window]
    /// Panels across every board open.
    public var panels: Int
    /// What Metal allocates for a full level of `DetailCap.image` with its mipmaps, and the bytes of
    /// its decoded pixels.
    public var levelTexture: Int
    public var levelStaging: Int
    /// What Metal allocates for the thumbnail of `DetailCap.image`.
    public var thumbnail: Int
    /// Threads decoding images, each holding ImageIO's decoded copy of one image.
    public var decodeThreads: Int

    /// The base excludes drawables. At rest with three empty boards open
    /// in 3600 x 2260 windows, it equals the footprint of 136,299,456 B minus the 3
    /// drawable surfaces of 33,243,136 B the three windows held.
    public static let base = 36_570_048
    /// The Metal driver's working memory, which the footprint charges and Metal's allocated size
    /// leaves out, measured: 201,326,592 B while render passes run and 167,772,160 B while blit passes
    /// run, each given back once that work stops. One run's footprint fell by both amounts after its
    /// path, and probes without the app hold the same.
    public static let driver = 369_098_752
    /// Memory per panel beyond the base. In one run,
    /// at the start of the path with 900 panels open, the footprint outside graphics and surfaces measured
    /// 94,962,912 B, 58,392,864 B over the base; 58,392,864 / 900 rounded up. One run at one panel
    /// count, so how it grows with the panels is not measured.
    public static let perPanel = 64_881
    /// A label's coverage texture: the mean over the 300 fixture labels, measured.
    public static let label = 180_736
    /// The drawables each window's layer keeps. In two runs, three windows
    /// on the built-in display held 498,647,040 B of IOSurface, 15 surfaces of 33,243,136 B.
    public static let drawablesPerWindow = 5

    public init(
        windows: [Window], panels: Int, levelTexture: Int, levelStaging: Int, thumbnail: Int,
        decodeThreads: Int
    ) {
        self.windows = windows
        self.panels = panels
        self.levelTexture = levelTexture
        self.levelStaging = levelStaging
        self.thumbnail = thumbnail
        self.decodeThreads = decodeThreads
    }

    /// The full levels the window that can need the most can need at once.
    public var levels: Int {
        windows.map { DetailCap.levels(windowWidth: $0.width, height: $0.height) }.max() ?? 0
    }
    /// The process's own memory for the panels open.
    public var panelMemory: Int { panels * Self.perPanel }
    public var thumbnails: Int { panels * thumbnail }
    public var labels: Int { panels * Self.label }
    /// Every window's drawables, each the size of its window.
    public var drawables: Int { windows.map { Self.drawablesPerWindow * $0.drawable }.reduce(0, +) }
    /// The pool's cap: `levels` full levels, each charged with its staged pixels.
    public var pool: Int { levels * (levelTexture + levelStaging) }
    /// ImageIO's decoded copies, one full image per decode thread.
    public var decodes: Int { decodeThreads * levelStaging }
    public var total: Int { Self.base + Self.driver + panelMemory + thumbnails + labels + drawables + pool + decodes }
}
