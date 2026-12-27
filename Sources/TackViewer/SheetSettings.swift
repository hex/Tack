import Foundation

/// Where a window shows the sheets of its board.
public enum SheetPlacement: String, Sendable {
    /// As tabs in the title row.
    case titleRow = "title"
    /// As cells in a sidebar on the window's left.
    case left
    /// As cells in a row that opens over the bar at the window's bottom edge.
    case bottom
}

/// The ways a window can show the sheets of its board, one of which is chosen in the settings.
public enum SheetStyle: CaseIterable, Sendable {
    /// As tabs in the title row, each with its name alone.
    case titleRowNames
    /// As tabs in the title row, each with a small picture before its name.
    case titleRowPictures
    /// As cells in a sidebar on the window's left.
    case leftSide
    /// As one button in the bar at the window's bottom edge, which opens a row of cells over it.
    case bottomBar
}

/// How windows show the sheets of their boards, as set in the app's defaults. A value there that says nothing of it counts
/// as none, and stays. Each window has its own of these, and all hear when one of them sets something.
@MainActor
public final class SheetSettings: NSObject {
    private static let placementKey = "Sheet Placement"
    private static let thumbnailsKey = "Sheet Thumbnails"
    private static let changed = Notification.Name("SheetSettingsChanged")

    private let defaults: UserDefaults
    private let onChange: () -> Void

    /// `onChange` runs each time something is set in `defaults` through one of these, this one included.
    public init(in defaults: UserDefaults, onChange: @escaping () -> Void) {
        self.defaults = defaults
        self.onChange = onChange
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(hear(_:)), name: Self.changed, object: defaults)
    }

    /// Where the sheets are: in the title row unless the defaults say otherwise.
    public var placement: SheetPlacement {
        (defaults.object(forKey: Self.placementKey) as? String).flatMap(SheetPlacement.init) ?? .titleRow
    }

    /// Whether the tabs in the title row show a small picture of their sheets: they do unless a Boolean in the defaults says
    /// no.
    public var showsThumbnails: Bool {
        defaults.object(forKey: Self.thumbnailsKey) as? Bool ?? true
    }

    /// The way the sheets are shown. Choosing one is heard once, also where it sets two values. The left side and
    /// the bottom bar leave the thumbnails of the title row as they are set.
    public var style: SheetStyle {
        get {
            switch placement {
            case .titleRow: showsThumbnails ? .titleRowPictures : .titleRowNames
            case .left: .leftSide
            case .bottom: .bottomBar
            }
        }
        set {
            switch newValue {
            case .titleRowNames: setTitleRow(thumbnails: false)
            case .titleRowPictures: setTitleRow(thumbnails: true)
            case .leftSide: defaults.set(SheetPlacement.left.rawValue, forKey: Self.placementKey)
            case .bottomBar: defaults.set(SheetPlacement.bottom.rawValue, forKey: Self.placementKey)
            }
            NotificationCenter.default.post(name: Self.changed, object: defaults)
        }
    }

    private func setTitleRow(thumbnails: Bool) {
        defaults.set(SheetPlacement.titleRow.rawValue, forKey: Self.placementKey)
        defaults.set(thumbnails, forKey: Self.thumbnailsKey)
    }

    @objc private func hear(_ notification: Notification) {
        onChange()
    }
}
