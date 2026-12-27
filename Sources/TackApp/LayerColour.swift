import AppKit

extension NSColor {
    /// As it shows in Tack's windows, which are dark also on a Mac that is light. A layer keeps the colour it is given, and outside
    /// of drawing that is the Mac's.
    var inDarkWindow: CGColor {
        guard let dark = NSAppearance(named: .darkAqua) else { preconditionFailure("AppKit has a dark appearance") }
        var shown = cgColor
        dark.performAsCurrentDrawingAppearance { shown = cgColor }
        return shown
    }
}
