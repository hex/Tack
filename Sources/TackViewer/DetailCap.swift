import TackCore

/// How many levels above thumbnail resolution one window can need at once: the pool's cap in the
/// process's memory budget is this many full levels of the densest image of the big board's shape mix.
///
/// Images of that shape, 922 x 2054, need their full level once drawn larger than the 1024-pixel
/// level, above 1024 / 2054 device pixels per image pixel. Just above that scale a window W x H
/// device pixels shows W x 2054 / 1024 by H x 2054 / 1024 image pixels, which reach into at most
/// ceil((W x 2054 / 1024 + 922) / pitch) columns of images, and as many rows by the same rule, in a
/// round laid out as `BoardLayout` lays it out, however many columns the round has.
public enum DetailCap {
    /// The densest image of the big board's shape mix.
    public static let image = PixelSize(width: 922, height: 2054)!
    /// The longest side of `image`'s largest level below full, 1024 pixels: `image` needs its full
    /// level once drawn larger than this.
    private static let largestReduced = ImageLevel.large.longestSide(ofImage: max(image.width, image.height))

    /// The full levels of `image` a window `width` x `height` device pixels can need at once.
    public static func levels(windowWidth width: Int, height: Int) -> Int {
        let across = image.width + BoardLayout.gap
        let down = BoardLayout.labelBandHeight(cellWidth: image.width) + image.height + BoardLayout.gap
        return reached(width, image: image.width, pitch: across)
            * reached(height, image: image.height, pitch: down)
    }

    /// The most images `image` pixels long, `pitch` apart, that `device` pixels reach into at the
    /// scale where `DetailCap.image` needs its full level.
    private static func reached(_ device: Int, image: Int, pitch: Int) -> Int {
        // ceil((device x longest / largestReduced + image) / pitch), in whole numbers.
        let longest = max(Self.image.width, Self.image.height)
        let numerator = device * longest + image * largestReduced
        let denominator = pitch * largestReduced
        return (numerator + denominator - 1) / denominator
    }
}
