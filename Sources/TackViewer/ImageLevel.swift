import TackCore

/// The native pixels shared by every orientation and display size of one crop.
public struct PictureSource: Hashable, Sendable {
    public let image: ImageRef
    public let crop: PictureTransform.Crop?

    public init(image: ImageRef, crop: PictureTransform.Crop?) {
        self.image = image
        self.crop = crop
    }

    public init(_ panel: Panel) {
        self.init(image: panel.image, crop: panel.transform.storedCrop)
    }
}

/// The sizes an image's texture comes in: a thumbnail, which every panel has while its board names
/// it, and larger ones, of which a panel holds at most one while its size on screen needs more.
/// A reduced level is decoded with its longest side at 256, 512 or 1024 pixels. One that would be no
/// smaller than the image is the full image: an image of 256 pixels or less is whole in its thumbnail.
public enum ImageLevel: Int, CaseIterable, Comparable, Hashable, Sendable {
    case thumbnail
    case medium
    case large
    case full

    public static func < (a: ImageLevel, b: ImageLevel) -> Bool {
        a.rawValue < b.rawValue
    }

    /// The longest side of each reduced level, in pixels.
    private var reducedSide: Int? {
        switch self {
        case .thumbnail: ThumbnailFile.longestSide
        case .medium: 512
        case .large: 1024
        case .full: nil
        }
    }

    /// The level an image whose longest side is `imageLongestSide` pixels needs when its longest side
    /// spans `onScreen` device pixels: the smallest that covers it, the full image when none does.
    public static func needed(imageLongestSide: Int, onScreen: Double) -> ImageLevel {
        if imageLongestSide <= 256 {
            return .thumbnail
        }
        let covering = [ImageLevel.thumbnail, .medium, .large].first { level in
            guard let side = level.reducedSide, side < imageLongestSide else { return false }
            return onScreen <= Double(side)
        }
        return covering ?? .full
    }

    /// The level an image of `size` pixels needs when drawn at `scale` device pixels per image pixel.
    public static func needed(for size: PixelSize, scale: Double) -> ImageLevel {
        let longest = max(size.width, size.height)
        return needed(imageLongestSide: longest, onScreen: Double(longest) * scale)
    }

    /// The display size selects a level. The native crop limits its resolution.
    public static func needed(for transform: PictureTransform, scale: Double) -> ImageLevel {
        let displayed = transform.displayed
        let crop = transform.crop
        let longest = max(crop.width, crop.height)
        return needed(imageLongestSide: longest, onScreen: Double(max(displayed.width, displayed.height)) * scale)
    }

    /// The longest side, in pixels, of this level's texture of an image whose longest side is
    /// `imageLongestSide`.
    public func longestSide(ofImage imageLongestSide: Int) -> Int {
        reducedSide.map { min($0, imageLongestSide) } ?? imageLongestSide
    }
}

extension ImageLevel {
    /// This level's texture size for an image of `image` pixels: the image's shape, its longest side
    /// `longestSide(ofImage:)`, the other rounded to the nearest pixel and at least one.
    public func size(ofImage image: PixelSize) -> PixelSize {
        let longest = max(image.width, image.height)
        let side = longestSide(ofImage: longest)
        func scaled(_ length: Int) -> Int {
            max(1, Int((Double(length) * Double(side) / Double(longest)).rounded()))
        }
        // Each side is at most `side`, which is at most the image's own.
        return PixelSize(width: scaled(image.width), height: scaled(image.height))!
    }
}
