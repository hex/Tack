/// How the controls share the full width of a window with the panel name and the bottom sheet button.
public struct ControlsFit: Sendable {
    /// Tool and Target keep both slots even when Select hides Target.
    public enum Tools: Sendable {
        case absent, words, symbols
    }

    /// Zoom to Fit stays visible. Zoom In and Zoom Out share one button in the menu.
    public enum Zoom: Sendable {
        case percentage, buttons, menu
    }

    public let tools: Tools
    public let zoom: Zoom
    /// Nil when there is too little room for the name and ordinal.
    public let placeWidth: Double?
    /// Nil for sheets at the top or left.
    public let buttonWidth: Double?
    public let isStacked: Bool

    private static let divider = 11.0
    private static let button = 224.0
    private static let narrowButton = 192.0

    /// `controls` includes the insets, full zoom controls and Comments where present, excluding the place, tools
    /// and sheet button. `widestShown` is the width the window keeps for the widest panel name it has shown.
    public init(width: Double, controls: Double, tools: Bool, bottom: Bool, widestShown: Double) {
        var room = width - 16 - controls
        if !tools {
            self.tools = .absent
            zoom = .percentage
        } else if room >= 88 + 104 + (bottom ? Self.divider + Self.button : 0) {
            self.tools = .words
            room -= 88 + 104
            zoom = .percentage
        } else {
            self.tools = .symbols
            room -= 64
            if room >= 0 {
                zoom = .percentage
            } else if room >= -46 {
                zoom = .buttons
                room += 46
            } else {
                zoom = .menu
                room += 46 + 32
            }
        }

        isStacked = bottom && room < Self.divider + Self.narrowButton
        if bottom && !isStacked {
            room -= Self.divider
            buttonWidth = room >= Self.button ? Self.button : Self.narrowButton
            room -= Self.button
        } else {
            buttonWidth = bottom ? Self.button : nil
        }
        // Without tools a separate row keeps its preferred name width and lets the window compress it.
        let preferred = !tools && (!bottom || isStacked) ? widestShown : room
        placeWidth = room < 96 ? nil : min(preferred, 200)
    }
}
