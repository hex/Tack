import CoreGraphics
import Foundation

/// A set of a bitmap's pixels, a bit for each, top row first.
struct PixelMask {
    private var words: [UInt64]
    /// How many pixels the bitmap has.
    let pixels: Int
    /// How many of them the set holds.
    private(set) var count = 0

    /// The empty set of a bitmap of `pixels` pixels.
    init(pixels: Int) {
        self.pixels = pixels
        words = [UInt64](repeating: 0, count: (pixels + 63) / 64)
    }

    /// The set of a bitmap of `pixels` pixels that `words` holds: pixel n is bit n % 64 of word n / 64, and
    /// the last word has no bit past the bitmap's last pixel.
    init(pixels: Int, words: [UInt64]) {
        precondition(words.count == (pixels + 63) / 64, "\(words.count) words given for a \(pixels)-pixel bitmap")
        self.pixels = pixels
        self.words = words
        count = words.reduce(0) { $0 + $1.nonzeroBitCount }
    }

    /// Whether the set holds every pixel of the bitmap.
    var isFull: Bool { count == pixels }

    /// Whether the set holds every pixel of `other`, a set of the same bitmap.
    func holds(_ other: PixelMask) -> Bool {
        precondition(other.pixels == pixels, "sets of a \(pixels)-pixel bitmap and of a \(other.pixels)-pixel one compared")
        guard other.count <= count else { return false }
        for index in words.indices where other.words[index] & ~words[index] != 0 {
            return false
        }
        return true
    }

    /// Adds the pixels of `other`, a set of the same bitmap, and tells whether the set grew.
    mutating func formUnion(_ other: PixelMask) -> Bool {
        precondition(other.pixels == pixels, "sets of a \(pixels)-pixel bitmap and of a \(other.pixels)-pixel one joined")
        var added = 0
        for index in words.indices {
            added += (other.words[index] & ~words[index]).nonzeroBitCount
            words[index] |= other.words[index]
        }
        count += added
        return added > 0
    }
}

/// What one mark does to a tile's bitmap whatever the bitmap holds, as two drawings of it alone show.
struct MarkCertificate {
    /// The pixels the mark can change.
    let support: PixelMask
    /// The pixels the mark sets to the same four bytes whatever they held.
    let overwrite: PixelMask
}

/// Two bitmaps of a tile's size and pixel format, to draw one mark alone into: over transparent black and
/// over opaque white. Every pixel a bitmap of that format can hold lies between the two, byte by byte,
/// and a mark's colour laid over a pixel moves each byte toward one value by the mark's coverage there.
/// So a pixel the mark leaves as it was in both is one it never changes, and a pixel it leaves opaque and
/// with the same bytes in both is one it sets whatever was there.
final class CertificateScratch {
    private let overClear: CGContext
    private let overWhite: CGContext
    private let pixels: Int

    init(width: Int, height: Int) {
        func bitmap() -> CGContext {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { preconditionFailure("Core Graphics makes 8-bit RGBA contexts") }
            return context
        }
        overClear = bitmap()
        overWhite = bitmap()
        pixels = width * height
    }

    /// The certificate of the mark `draw` draws into the context it is given, which it must draw the same
    /// way both times.
    func certificate(of draw: (CGContext) -> Void) -> MarkCertificate {
        // A context made with no data of its own has some, a row right after the last.
        let clear = overClear.data!.bindMemory(to: UInt32.self, capacity: pixels)
        let white = overWhite.data!.bindMemory(to: UInt32.self, capacity: pixels)
        clear.update(repeating: 0, count: pixels)
        white.update(repeating: .max, count: pixels)
        draw(overClear)
        draw(overWhite)
        var support = [UInt64](repeating: 0, count: (pixels + 63) / 64)
        var overwrite = support
        for word in support.indices {
            let first = word * 64
            var changed: UInt64 = 0
            var set: UInt64 = 0
            for pixel in first..<min(first + 64, pixels) {
                let (onClear, onWhite) = (clear[pixel], white[pixel])
                let bit: UInt64 = 1 << UInt64(pixel - first)
                if onClear != 0 || onWhite != .max { changed |= bit }
                // Alpha is a pixel's last byte in memory, the top one of the pixel read as one number.
                if onClear == onWhite && onClear >> 24 == 0xff { set |= bit }
            }
            support[word] = changed
            overwrite[word] = set
        }
        return MarkCertificate(
            support: PixelMask(pixels: pixels, words: support), overwrite: PixelMask(pixels: pixels, words: overwrite))
    }
}
