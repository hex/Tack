import CoreGraphics
import CoreText
import Foundation

/// A label's text, in sRGB.
public let labelTextColor = CGColor(srgbRed: 0.85, green: 0.85, blue: 0.85, alpha: 1)

/// A label's text set as one line for its band, a box `bandWidth` x `bandHeight` units: in the system
/// UI font, or Helvetica when there is none, at half the band's height; left-aligned; cut short at its
/// end with an ellipsis when wider than the band; centred top to bottom by its ascent and descent.
public struct LabelText {
    /// Nil when not even the ellipsis fits the band, which then stays empty.
    public let line: CTLine?
    /// The line's typographic width, 0 without a line.
    public let width: Double
    /// The height of the line's baseline above the band's bottom edge.
    public let baseline: Double

    /// The line draws in `color`.
    public init(_ text: String, bandWidth: Double, bandHeight: Double, color: CGColor) {
        let font = textFont(size: bandHeight * 0.5)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let fitted = CTLineCreateTruncatedLine(whole, bandWidth, .end, ellipsis)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        line = fitted
        width = fitted.map { CTLineGetTypographicBounds($0, &ascent, &descent, nil) } ?? 0
        baseline = (bandHeight - ascent - descent) / 2 + descent
    }
}

/// The font Tack sets labels and notes in: the system UI font at `size`, or Helvetica when there is none.
func textFont(size: Double) -> CTFont {
    CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
}
