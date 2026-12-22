import CoreGraphics
import CoreText
import Foundation
import TackCore
import TackViewer
import Metal

/// What staged pixels hold.
enum StagedFormat {
    /// 8-bit RGBA in sRGB, opaque: an image.
    case color
    /// 8-bit coverage, 0 to 1: how much of each pixel a label's text covers.
    case coverage
    /// 8-bit RGBA in sRGB, premultiplied by alpha in its encoded values as Core Graphics draws it: marks
    /// on a transparent bitmap. The mark shader decodes it, so its texture does not.
    case marks

    var pixelFormat: MTLPixelFormat {
        switch self {
        case .color: GPU.texturePixelFormat
        case .coverage: .r8Unorm
        case .marks: .rgba8Unorm
        }
    }

    var bytesPerPixel: Int {
        switch self {
        case .color, .marks: 4
        case .coverage: 1
        }
    }
}

/// Pixels ready to copy into a texture: rows packed tightly, top row first, in a buffer the GPU can
/// read.
///
/// Unchecked: the decoding thread writes the buffer and hands it over; after that only the GPU reads it.
struct StagedPixels: @unchecked Sendable {
    let buffer: any MTLBuffer
    let width: Int
    let height: Int
    let format: StagedFormat

    var bytesPerRow: Int { width * format.bytesPerPixel }
}

extension StagedPixels: PixelBuffer {
    /// The buffer's bytes, for colour pixels only: a `PixelBuffer` holds RGBA.
    var bytes: UnsafeMutableRawBufferPointer {
        precondition(format == .color, "only colour pixels hold RGBA")
        return UnsafeMutableRawBufferPointer(start: buffer.contents(), count: bytesPerRow * height)
    }
}

/// Decodes the first frame of the image at `path`, reduced so its longest side is `longestSide` pixels
/// when one is given and otherwise at `size`, the size board.json gives it, converted from its embedded
/// colour profile to sRGB and flattened onto the canvas colour. Fails as `openImage` does.
func decodeImage(
    atPath path: String, size: PixelSize, longestSide: Int?, device: any MTLDevice
) -> Result<StagedPixels, TackError> {
    let opened = if let longestSide {
        openImage(atPath: path, longestSide: longestSide)
    } else {
        openImage(atPath: path, size: size)
    }
    return opened.map { image in
        let staged = stagingBuffer(width: image.width, height: image.height, format: .color, device: device)
        flattenOntoCanvas(image, into: staged.bytes)
        return staged
    }
}

/// The coverage of a label band's text, `height` pixels high and as wide as the text drawn: left-
/// aligned, centred top to bottom, cut short with an ellipsis when it does not fit `width`. A band
/// where not even the ellipsis fits has a single uncovered column.
func rasterizeLabel(_ text: String, width: Int, height: Int, device: any MTLDevice) -> StagedPixels {
    // Coverage is drawn white on black; the label shader colours it.
    let label = LabelText(text, bandWidth: Double(width), bandHeight: Double(height), color: CGColor(gray: 1, alpha: 1))
    // One column past the text's width keeps the antialiased edge of its last glyph.
    let staged = stagingBuffer(width: min(width, Int(label.width.rounded(.up)) + 1), height: height, format: .coverage, device: device)
    let context = coverageContext(on: staged)
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: staged.width, height: staged.height))
    // Nil when not even the ellipsis fits: the band stays empty.
    guard let line = label.line else { return staged }
    context.setShouldSmoothFonts(false)
    context.textPosition = CGPoint(x: 0, y: label.baseline)
    CTLineDraw(line, context)
    return staged
}

/// A buffer for `width` x `height` pixels of `format`.
func stagingBuffer(width: Int, height: Int, format: StagedFormat, device: any MTLDevice) -> StagedPixels {
    let length = width * height * format.bytesPerPixel
    guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
        preconditionFailure("Metal could not allocate \(length) bytes for \(width) x \(height) pixels")
    }
    return StagedPixels(buffer: buffer, width: width, height: height, format: format)
}

/// A bitmap context drawing straight into the staging buffer of a label's coverage: one gray channel.
/// Core Graphics keeps the top row first in memory, the order Metal copies.
private func coverageContext(on staged: StagedPixels) -> CGContext {
    precondition(staged.format == .coverage, "a coverage context draws into coverage pixels")
    guard let space = CGColorSpace(name: CGColorSpace.linearGray),
          let context = CGContext(
              data: staged.buffer.contents(), width: staged.width, height: staged.height,
              bitsPerComponent: 8, bytesPerRow: staged.bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { preconditionFailure("Core Graphics makes 8-bit gray contexts") }
    return context
}
