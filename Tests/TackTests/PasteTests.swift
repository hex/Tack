import CoreGraphics
import Foundation
import ImageIO
@testable import TackCore
@testable import TackViewer
import Testing
import UniformTypeIdentifiers

/// An image of `width` pixels a row, each as red, green, blue and alpha, those multiplied by the last.
func image(_ pixels: [[UInt8]], width: Int, in space: CFString = CGColorSpace.sRGB) throws -> CGImage {
    let bytes = Data(pixels.flatMap { $0 })
    let provider = try #require(CGDataProvider(data: bytes as CFData)), space = try #require(CGColorSpace(name: space))
    return try #require(CGImage(
        width: width, height: pixels.count / width, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
        space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
}

/// `frames` as a file of `type`, the first shown as `orientation` says.
func encoded(_ frames: [CGImage], as type: UTType, orientation: Int = 1) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, frames.count, nil))
    for (index, frame) in frames.enumerated() {
        CGImageDestinationAddImage(destination, frame, [kCGImagePropertyOrientation: index == 0 ? orientation : 1] as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

/// What the one frame of the image file `bytes` holds: its type, the name of its colour space, its width, and its pixels as
/// `image` takes them.
func decoded(_ bytes: Data) throws -> (type: String, space: String, width: Int, pixels: [[UInt8]]) {
    let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    try #require(CGImageSourceGetCount(source) == 1)
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    #expect(properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let space = try #require(image.colorSpace)
    var pixels = [UInt8](repeating: 0, count: 4 * image.width * image.height)
    try pixels.withUnsafeMutableBytes { buffer in
        let context = try #require(CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 4 * image.width,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    let type = try #require(CGImageSourceGetType(source)) as String
    return (type, space.name as String? ?? "none", image.width, stride(from: 0, to: pixels.count, by: 4).map { Array(pixels[$0..<$0 + 4]) })
}

private let red: [UInt8] = [200, 40, 20, 255], green: [UInt8] = [10, 180, 60, 255], blue: [UInt8] = [30, 50, 220, 255]
private let clear: [UInt8] = [0, 0, 0, 0], faint: [UInt8] = [64, 32, 0, 128]

@Test("An image copied elsewhere is made a PNG of its first frame with the same pixels, transparent ones too, in the same colour space, turned as it was to be shown. A PNG of one upright frame stays byte for byte. One that is too large, cut short or no image is refused before it is decoded")
func copiedImagesBecomeStillPNGs() throws {
    let p3 = CGColorSpace.displayP3
    let tiff = try decoded(stillPNG(of: encoded([image([red, clear, faint, green], width: 2, in: p3)], as: .tiff)))
    #expect(tiff == ("public.png", p3 as String, 2, [red, clear, faint, green]))

    // Stored as two rows of three: the columns, from the bottom up, are the rows shown, and so on for each of the eight.
    let stored = [red, green, blue, clear, faint, red]
    let shown: [Int: (width: Int, pixels: [[UInt8]])] = [
        1: (3, [red, green, blue, clear, faint, red]), 2: (3, [blue, green, red, red, faint, clear]),
        3: (3, [red, faint, clear, blue, green, red]), 4: (3, [clear, faint, red, red, green, blue]),
        5: (2, [red, clear, green, faint, blue, red]), 6: (2, [clear, red, faint, green, red, blue]),
        7: (2, [red, blue, faint, green, clear, red]), 8: (2, [blue, red, green, faint, red, clear]),
    ]
    for (orientation, expected) in shown {
        let turned = try decoded(stillPNG(of: encoded([image(stored, width: 3, in: p3)], as: .tiff, orientation: orientation)))
        #expect(turned == ("public.png", p3 as String, expected.width, expected.pixels), "\(orientation)")
    }

    let first = try image([red, green], width: 2), second = try image([blue, blue], width: 2)
    let png = try encoded([first], as: .png)
    #expect(try stillPNG(of: png) == png)
    for type in [UTType.tiff, .gif, .png] {
        #expect(try decoded(stillPNG(of: encoded([first, second], as: type))).pixels == [red, green], "\(type)")
    }

    func problem(_ bytes: Data) -> CopiedImageProblem? {
        do throws(CopiedImageProblem) { _ = try stillPNG(of: bytes) } catch { return error }
        return nil
    }
    #expect(problem(try encoded([image([[UInt8]](repeating: red, count: 16385), width: 16385)], as: .tiff)) == .tooLarge(width: 16385, height: 1))
    #expect(problem(try encoded([image([[UInt8]](repeating: red, count: 16385), width: 1)], as: .png)) == .tooLarge(width: 1, height: 16385))
    #expect(problem(png.dropLast(4)) == .cutShort)
    #expect(problem(try encoded([first], as: .jpeg).dropLast(2)) == .cutShort)
    #expect([Data(), png.prefix(5), Data("text".utf8), Data("%PDF-1.4 text".utf8)].map(problem) == [.notAnImage, .notAnImage, .notAnImage, .notAnImage])
}
