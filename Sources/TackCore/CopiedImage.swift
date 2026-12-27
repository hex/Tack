import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Why bytes copied elsewhere make no image for a board.
public enum CopiedImageProblem: Error, Equatable, Sendable {
    case notAnImage
    /// A side is longer than an image on a board can have.
    case tooLarge(width: Int, height: Int)
    /// A PNG or a JPEG ends before its end marker.
    case cutShort
    /// ImageIO writes no PNG of it.
    case notEncoded
}

/// A PNG of the first image `bytes` hold, which nobody has checked, as an add takes it: upright, with the pixels, the
/// transparency and the colour space of that image. A PNG of one upright image comes back byte for byte. What the image is and
/// how large is read, and refused, before a pixel of it is decoded.
public func stillPNG(of bytes: Data) throws(CopiedImageProblem) -> Data {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(bytes as CFData, options),
          let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), type.conforms(to: .image),
          CGImageSourceGetCount(source) > 0,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0
    else { throw .notAnImage }
    guard width <= PixelSize.maxSide, height <= PixelSize.maxSide else { throw .tooLarge(width: width, height: height) }
    switch imageEnd(size: bytes.count, read: { count, offset in Array(bytes.dropFirst(offset).prefix(count)) }) {
    case .whole, .unchecked: break
    case .missing: throw .cutShort
    case .noImage: throw .notAnImage
    }
    let isUpright = properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1
    if type == .png, isUpright, CGImageSourceGetCount(source) == 1 { return bytes }

    let image = if isUpright {
        CGImageSourceCreateImageAtIndex(source, 0, options)
    } else {
        // At the size of the image itself nothing is scaled: this turns it.
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height), kCGImageSourceShouldCache: false,
        ] as CFDictionary)
    }
    guard let image else { throw .notAnImage }
    let png = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { throw .notEncoded }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw .notEncoded }
    return png as Data
}
