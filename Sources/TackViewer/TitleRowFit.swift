/// How the title row shares its width: the board's name after the window buttons, the tabs after that, and a part kept free. The
/// name gives way before the tabs get less room than they need.
public struct TitleRowFit: Sendable {
    /// The least room to drag the window by.
    public static let free = 40.0
    /// Between the window buttons and tabs with no name before them.
    public static let tabsGap = 20.0
    /// Between the window buttons and the name. The room at the name's own sides puts its text where such tabs would begin.
    private static let nameGap = 12.0
    /// Between the name and the tabs.
    private static let gapAfterName = 8.0
    private static let widestName = 280.0
    /// A name cut shorter than this says too little to stay.
    private static let narrowestCut = 56.0

    public let nameStart: Double
    /// Nil when there is no name, or too little room for it.
    public let nameWidth: Double?
    public let tabsStart: Double

    /// The window buttons end at `buttonsEnd`. `name` is how wide the whole name is, nil when the row has none, and `tabs` the
    /// least room the tabs and their plus need, nil while they are elsewhere.
    public init(width: Double, buttonsEnd: Double, name: Double?, tabs: Double?) {
        nameStart = buttonsEnd + Self.nameGap
        let room = width - nameStart - (tabs.map { Self.gapAfterName + $0 } ?? 0) - Self.free
        nameWidth = if let name, room >= min(name, Self.narrowestCut) { min(name, room, Self.widestName) } else { nil }
        tabsStart = nameWidth.map { [nameStart] in nameStart + $0 + Self.gapAfterName } ?? buttonsEnd + Self.tabsGap
    }
}
