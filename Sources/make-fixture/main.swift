import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

// make-fixture [--count N] <out-dir>
//
// Writes N PNGs (81 by default) shaped like the big review board Tack is measured against. At
// 81 that is 74 at 922x2054, one at 2860x2054, two at 732x1278 and four at 1300 wide. Each holds
// noise, 1 px lines and its own large index number, so a sampling error or a wrong panel shows at a
// glance. The output is the same bytes on every run: the noise comes from a generator seeded with
// the image's index.

struct FixtureImage {
    let index: Int
    let width: Int
    let height: Int
    let nameDigits: Int

    var fileName: String { "fixture-" + String(format: "%0\(nameDigits)d", index) + ".png" }
}

/// The 81-image mix: 922x2054 fills whatever the other shapes leave.
let commonShape = (width: 922, height: 2054)
let otherShapes: [(width: Int, height: Int, count: Int)] = [
    (2860, 2054, 1), (732, 1278, 2), (1300, 709, 1), (1300, 714, 1), (1300, 648, 1), (1300, 790, 1),
]
let mixSize = 81
/// The most images one run writes, about 20 GB at the 300 mix's size.
let largestCount = 10_000

/// The shapes of `count` images, in the order they are written. Each shape other than 922x2054 gets
/// its 81-mix count times count/81 rounded up; the last of those shapes then give up one each, last
/// first and round after round, until they total 7/81 of `count` rounded to the nearest whole; the
/// rest are 922x2054. 81 gives the 81 mix and 300 gives 274, 4, 8, 4, 4, 3, 3.
func shapes(count: Int) -> [(width: Int, height: Int, count: Int)] {
    let otherTotal = otherShapes.reduce(0) { $0 + $1.count }
    let scale = (count + mixSize - 1) / mixSize
    var counts = otherShapes.map { $0.count * scale }
    let target = (2 * otherTotal * count + mixSize) / (2 * mixSize)
    var excess = counts.reduce(0, +) - target
    while excess > 0 {
        for index in counts.indices.reversed() where excess > 0 && counts[index] > 0 {
            counts[index] -= 1
            excess -= 1
        }
    }
    let others = zip(otherShapes, counts).map { (width: $0.width, height: $0.height, count: $1) }
    return [(commonShape.width, commonShape.height, count - target)] + others
}

/// SplitMix64: small, fast and fully determined by its seed.
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum FixtureError: Error, CustomStringConvertible {
    case usage
    case cannotDraw(String)
    case cannotWrite(String)

    var description: String {
        switch self {
        case .usage: "usage: make-fixture [--count N] <out-dir>"
        case .cannotDraw(let file): "could not draw \(file)"
        case .cannotWrite(let file): "could not write \(file)"
        }
    }
}

/// RGBX pixels, 4 bytes each, rows top to bottom.
func pixels(for image: FixtureImage) -> [UInt8] {
    var generator = SeededGenerator(seed: UInt64(image.index))
    // A base colour per image, then luma noise of +-12 on every pixel.
    let base = (r: Int(generator.next() % 120) + 60, g: Int(generator.next() % 120) + 60, b: Int(generator.next() % 120) + 60)
    var pixels = [UInt8](repeating: 255, count: image.width * image.height * 4)
    var bits: UInt64 = 0
    var bitsLeft = 0
    for offset in stride(from: 0, to: pixels.count, by: 4) {
        if bitsLeft < 5 {
            bits = generator.next()
            bitsLeft = 64
        }
        let noise = Int(bits & 0x1F) - 12
        bits >>= 5
        bitsLeft -= 5
        pixels[offset] = UInt8(clamping: base.r + noise)
        pixels[offset + 1] = UInt8(clamping: base.g + noise)
        pixels[offset + 2] = UInt8(clamping: base.b + noise)
    }

    func set(_ x: Int, _ y: Int, _ value: UInt8) {
        let offset = (y * image.width + x) * 4
        pixels[offset] = value
        pixels[offset + 1] = value
        pixels[offset + 2] = value
    }
    // A 1 px grid every 64 px, black and white in turn.
    for x in stride(from: 0, to: image.width, by: 64) {
        for y in 0..<image.height { set(x, y, x / 64 % 2 == 0 ? 0 : 255) }
    }
    for y in stride(from: 0, to: image.height, by: 64) {
        for x in 0..<image.width { set(x, y, y / 64 % 2 == 0 ? 0 : 255) }
    }
    // Resolution targets in the top left: 1 px vertical stripes, then 1 px horizontal stripes.
    let target = min(192, image.width / 4)
    for y in 8..<(8 + target) {
        for x in 8..<(8 + target) { set(x, y, x % 2 == 0 ? 0 : 255) }
        for x in (16 + target)..<(16 + 2 * target) { set(x, y, y % 2 == 0 ? 0 : 255) }
    }
    return pixels
}

func drawIndex(_ image: FixtureImage, in context: CGContext) {
    let fontSize = CGFloat(min(image.width, image.height)) * 0.5
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        NSAttributedString.Key(kCTStrokeColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        NSAttributedString.Key(kCTStrokeWidthAttributeName as String): -4,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(image.index), attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    context.textPosition = CGPoint(
        x: (CGFloat(image.width) - bounds.width) / 2 - bounds.minX,
        y: (CGFloat(image.height) - bounds.height) / 2 - bounds.minY)
    CTLineDraw(line, context)
}

func write(_ image: FixtureImage, to folder: URL) throws {
    var bytes = pixels(for: image)
    let file = folder.appending(path: image.fileName)
    try bytes.withUnsafeMutableBytes { buffer in
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw FixtureError.cannotDraw(image.fileName) }
        drawIndex(image, in: context)
        guard let rendered = context.makeImage() else { throw FixtureError.cannotDraw(image.fileName) }
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw FixtureError.cannotWrite(file.path(percentEncoded: false)) }
        CGImageDestinationAddImage(destination, rendered, nil)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError.cannotWrite(file.path(percentEncoded: false)) }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let count: Int
let outPath: String
switch arguments.count {
case 1:
    count = mixSize
    outPath = arguments[0]
case 3 where arguments[0] == "--count":
    guard let parsed = Int(arguments[1]), (1...largestCount).contains(parsed) else {
        FileHandle.standardError.write(
            Data("make-fixture: --count takes a whole number from 1 to \(largestCount), got \"\(arguments[1])\"\n".utf8))
        exit(2)
    }
    count = parsed
    outPath = arguments[2]
default:
    FileHandle.standardError.write(Data("\(FixtureError.usage)\n".utf8))
    exit(2)
}
let nameDigits = max(2, String(count).count)
let images = shapes(count: count).flatMap { shape in Array(repeating: (shape.width, shape.height), count: shape.count) }
    .enumerated().map { offset, size in
        FixtureImage(index: offset + 1, width: size.0, height: size.1, nameDigits: nameDigits)
    }
let folder = URL(filePath: outPath, directoryHint: .isDirectory)
do {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
} catch {
    FileHandle.standardError.write(Data("could not create \(outPath): \(error.localizedDescription)\n".utf8))
    exit(1)
}
let failures = Mutex<[String]>([])
DispatchQueue.concurrentPerform(iterations: images.count) { index in
    do {
        try write(images[index], to: folder)
    } catch {
        failures.withLock { $0.append("\(error)") }
    }
}
let failed = failures.withLock { $0.sorted() }
guard failed.isEmpty else {
    FileHandle.standardError.write(Data((failed.joined(separator: "\n") + "\n").utf8))
    exit(1)
}
for image in images {
    print(folder.appending(path: image.fileName).path(percentEncoded: false))
}
