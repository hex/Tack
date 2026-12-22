import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import TackCore
import Testing
import UniformTypeIdentifiers

/// The v1 header as docs/REFERENCE.md documents it, field by field, little-endian: "THMB", version 1, header
/// length 88, the original's width and height, the thumbnail's width and height, the payload's length,
/// the original's SHA-256, and the SHA-256 of the 56 bytes before it and the payload. The magic,
/// version, header length and declared payload length can be set to others, the checksum still
/// matching.
private func thumbnailFile(
    digest: String, original: (width: UInt32, height: UInt32), reduced: (width: UInt16, height: UInt16), payload: [UInt8],
    magic: String = "THMB", version: UInt16 = 1, headerLength: UInt16 = 88, payloadLength: UInt32? = nil
) -> [UInt8] {
    var header: [UInt8] = Array(magic.utf8)
    func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
    }
    append(version)
    append(headerLength)
    append(original.width)
    append(original.height)
    append(reduced.width)
    append(reduced.height)
    append(payloadLength ?? UInt32(payload.count))
    var hex = digest[...]
    while !hex.isEmpty {
        header.append(UInt8(hex.prefix(2), radix: 16)!)
        hex = hex.dropFirst(2)
    }
    var checksum = SHA256()
    checksum.update(data: header)
    checksum.update(data: payload)
    return header + Array(checksum.finalize()) + payload
}

/// Writes a 3 x 2 PNG in sRGB holding exactly `pixels`, 8-bit RGB, top row first.
private func writeChart(_ path: String, pixels: [[UInt8]]) throws {
    let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
        data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 12,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let memory = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    for (index, pixel) in pixels.enumerated() {
        memory[index * 4] = pixel[0]
        memory[index * 4 + 1] = pixel[1]
        memory[index * 4 + 2] = pixel[2]
        memory[index * 4 + 3] = 255
    }
    let destination = try #require(CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(destination))
}

/// The pixels the app decodes for the image's thumbnail when no thumbnail file is there.
private func decodedThumbnail(_ path: String) throws -> (width: Int, height: Int, pixels: [UInt8]) {
    let image = try openImage(atPath: path, longestSide: 256).get()
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    pixels.withUnsafeMutableBytes { flattenOntoCanvas(image, into: $0) }
    return (image.width, image.height, pixels)
}

@Test("An add writes each image's thumbnail file: its 256-pixel thumbnail flattened onto the canvas, rows top first, behind a header naming the image and both sizes")
func addWritesThumbnailFiles() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    let chart: [[UInt8]] = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 255], [0, 0, 0], [10, 20, 30]]
    try writeChart(folder.path("chart.png"), pixels: chart)
    try writeImage(folder.path("wide.png"), width: 600, height: 300, shade: 1)
    try writeImage(folder.path("tall.png"), width: 922, height: 2054, shade: 2)
    // 1 x 2: on top (255, 51, 0) at alpha 170, below a clear pixel.
    try writeHalves(
        folder.path("alpha.png"), width: 1, height: 2, space: CGColorSpace.sRGB,
        top: [1, 51.0 / 255, 0, 170.0 / 255], bottom: [0, 0, 0, 0])

    let result = try tack("add", "b.tack", "chart.png", "wide.png", "tall.png", "alpha.png", in: folder)
    #expect(result.status == 0)
    #expect(result.stderr == "")
    let stored = try result.output(AddOutput.self).panels.map(\.image)
    let digests = stored.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
    #expect(try listing(folder.path("b.tack/thumbnails")) == ["v1"])
    let names: [String] = digests.map { "\($0).rgba" }.sorted()
    #expect(try listing(folder.path("b.tack/thumbnails/v1")) == names)
    func file(_ index: Int) throws -> [UInt8] {
        Array(try fileBytes(folder.path("b.tack/thumbnails/v1/\(digests[index]).rgba")))
    }

    // An image smaller than 256 pixels is its own thumbnail: its pixels as written, opaque.
    let chartPayload: [UInt8] = chart.flatMap { $0 + [255] }
    #expect(try file(0) == thumbnailFile(digest: digests[0], original: (3, 2), reduced: (3, 2), payload: chartPayload))
    // 600 x 300 is 256 x 128, 131,072 bytes of pixels; 922 x 2054 is 115 x 256, 117,760 bytes.
    let wide = try decodedThumbnail(stored[1])
    let wideShape: [Int] = [wide.width, wide.height, wide.pixels.count]
    #expect(wideShape == [256, 128, 131_072])
    #expect(try file(1) == thumbnailFile(digest: digests[1], original: (600, 300), reduced: (256, 128), payload: wide.pixels))
    let tall = try decodedThumbnail(stored[2])
    let tallShape: [Int] = [tall.width, tall.height, tall.pixels.count]
    #expect(tallShape == [115, 256, 117_760])
    #expect(try file(2) == thumbnailFile(digest: digests[2], original: (922, 2054), reduced: (115, 256), payload: tall.pixels))
    #expect(try file(2).count == 88 + 117_760)
    // Over the canvas grey, 0.118 of 255 = 30 in sRGB: the clear pixel is the grey, and the other is
    // itself at 170/255 plus the grey at 85/255, 255 x 2/3 + 10 = 180, 51 x 2/3 + 10 = 44, 0 + 10 = 10.
    #expect(try file(3) == thumbnailFile(
        digest: digests[3], original: (1, 2), reduced: (1, 2), payload: [180, 44, 10, 255, 30, 30, 30, 255]))
}

/// Pixels in memory, for `loadThumbnail` to fill.
private final class TestPixels: PixelBuffer {
    let width: Int
    let height: Int
    let bytes: UnsafeMutableRawBufferPointer

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = .allocate(byteCount: width * height * 4, alignment: 16)
        bytes.initializeMemory(as: UInt8.self, repeating: 0)
    }

    deinit { bytes.deallocate() }
}

/// Writes a PNG in `space` whose top half is `top` and bottom half `bottom`, colour components then
/// alpha; a partial alpha is kept in the file.
private func writeHalves(_ path: String, width: Int, height: Int, space: CFString, top: [CGFloat], bottom: [CGFloat]) throws {
    let colorSpace = try #require(CGColorSpace(name: space))
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    // Core Graphics puts y = 0 at the bottom.
    context.setFillColor(try #require(CGColor(colorSpace: colorSpace, components: bottom)))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
    context.setFillColor(try #require(CGColor(colorSpace: colorSpace, components: top)))
    context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
    let destination = try #require(CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(destination))
}

@Test("Opening a board reads each thumbnail from its file, the pixels decoding the image gives, and so does a copy of the board with new inodes and dates")
func thumbnailFileGivesTheDecodedPixels() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeHalves(folder.path("p3.png"), width: 640, height: 480, space: CGColorSpace.displayP3, top: [1, 0, 0, 1], bottom: [0, 0.6, 0.2, 1])
    try writeHalves(folder.path("half.png"), width: 300, height: 500, space: CGColorSpace.sRGB, top: [1, 1, 1, 0.5], bottom: [0.9, 0.1, 0.1, 0.25])
    try writeImage(folder.path("photo.jpg"), width: 600, height: 300, shade: 3, type: .jpeg)
    try writeImage(folder.path("tall.png"), width: 922, height: 2054, shade: 4)
    #expect(try tack("add", "b.tack", "p3.png", "half.png", "photo.jpg", "tall.png", in: folder).status == 0)
    try FileManager.default.copyItem(atPath: folder.path("b.tack"), toPath: folder.path("copy.tack"))
    let copied = try FileManager.default.subpathsOfDirectory(atPath: folder.path("copy.tack"))
    for file in copied {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: folder.path("copy.tack/\(file)"))
    }
    let thumbnail = try #require(copied.first { $0.hasSuffix(".rgba") })
    let inode = { (path: String) in try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int }
    #expect(try inode(folder.path("copy.tack/\(thumbnail)")) != inode(folder.path("b.tack/\(thumbnail)")))

    for name in ["b.tack", "copy.tack"] {
        let board = try BoardFolder.open(at: folder.url.appending(path: name))
        let panels = try board.read().rounds.flatMap(\.panels)
        #expect(panels.count == 4)
        for panel in panels {
            let loaded = try loadThumbnail(of: panel.image, size: panel.size, in: board, allocate: TestPixels.init).get()
            #expect(loaded.source == .file, "\(name) \(panel.image)")
            let decoded = try decodedThumbnail(board.path(of: panel.image))
            let loadedShape: [Int] = [loaded.pixels.width, loaded.pixels.height]
            let decodedShape: [Int] = [decoded.width, decoded.height]
            #expect(loadedShape == decodedShape)
            #expect(Array(loaded.pixels.bytes) == decoded.pixels, "\(name) \(panel.image)")
        }
    }
}

@Test("A thumbnail file never hides a stored image that is missing, unreadable, cut short or empty: loading the thumbnail fails as decoding the image does, and allocates nothing")
func thumbnailFileKeepsTheImageErrors() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 400, height: 200, shade: 5)
    try writeImage(folder.path("b.jpg"), width: 200, height: 400, shade: 6, type: .jpeg)
    #expect(try tack("add", "b.tack", "a.png", "b.jpg", in: folder).status == 0)
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    for panel in try board.read().rounds.flatMap(\.panels) {
        let path = board.path(of: panel.image)
        let original = try fileBytes(path)
        #expect(FileManager.default.fileExists(atPath: board.thumbnailPath(of: panel.image)))
        func expectFailure(_ expected: TackError) {
            #expect(throws: expected) { try openImage(atPath: path, size: panel.size).get() }
            var allocations = 0
            let result = loadThumbnail(of: panel.image, size: panel.size, in: board) { width, height in
                allocations += 1
                return TestPixels(width: width, height: height)
            }
            #expect(throws: expected) { try result.get() }
            #expect(allocations == 0, "\(expected.code) \(path)")
        }

        #expect(unlink(path) == 0)
        expectFailure(.imageNotFound(path: path))
        try original.write(to: URL(fileURLWithPath: path))
        #expect(chmod(path, 0o000) == 0)
        expectFailure(.imageUnreadable(path: path, errno: EACCES))
        #expect(chmod(path, 0o644) == 0)
        try original.dropLast().write(to: URL(fileURLWithPath: path))
        expectFailure(.imageTruncated(path: path))
        try Data().write(to: URL(fileURLWithPath: path))
        expectFailure(.notAnImage(path: path))
        // Only the start of the format's signature: 1 to 7 of a PNG's 8 bytes, 1 of a JPEG's 2.
        let signatureLength = path.hasSuffix(".png") ? 8 : 2
        for length in 1..<signatureLength {
            try original.prefix(length).write(to: URL(fileURLWithPath: path))
            expectFailure(.notAnImage(path: path))
        }
        try original.write(to: URL(fileURLWithPath: path))
        #expect(try loadThumbnail(of: panel.image, size: panel.size, in: board, allocate: TestPixels.init).get().source == .file)
    }
}

/// What `tack add` prints, with the thumbnail files it could not write.
private struct AddReceipt: Decodable {
    struct Failure: Decodable, Equatable {
        let image: String
        let error: String
        let message: String
    }

    let revision: UInt64
    let panels: [AddOutput.Panel]
    let thumbnailFailures: [Failure]?
}

@Test("A stored image that is not a regular file fails its thumbnail and holds up nothing: with a FIFO in its place, an add of that image is refused at once, and an add of another image lands and reports the FIFO as not an image")
func storedFIFOFailsItsThumbnail() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 40, height: 20, shade: 3)
    try writeImage(folder.path("b.png"), width: 20, height: 40, shade: 9)
    let first = try tack("add", "b.tack", "a.png", in: folder)
    #expect(first.status == 0)
    let stored = try #require(try first.output(AddReceipt.self).panels.first).image
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let image = try #require(try board.read().rounds.first?.panels.first).image
    #expect(unlink(board.thumbnailPath(of: image)) == 0)
    #expect(unlink(stored) == 0)
    #expect(mkfifo(stored, 0o644) == 0)
    // Opening a FIFO to read waits for a writer, and none comes.
    let same = try startTack(["add", "b.tack", "a.png"], in: folder).finish(limit: .seconds(10))
    #expect(same == CommandResult(status: 1, stdout: "", stderr: errorLine("io", "store \(stored): File exists")))
    #expect(try board.read().revision == Revision(1))
    let second = try startTack(["add", "b.tack", "b.png"], in: folder).finish(limit: .seconds(10))
    #expect(second.status == 0, "\(second.stderr)")
    let receipt = try second.output(AddReceipt.self)
    #expect(receipt.revision == 2)
    #expect(receipt.thumbnailFailures == [.init(image: stored, error: "not-an-image", message: "\(stored) is not an image")])
}

@Test("An add refuses a 1 GiB file that is not an image, as a source or as a stored image without a thumbnail file, without holding the file in memory")
func largeNonImageIsRefusedWithoutHoldingItInMemory() throws {
    let length = 1_073_741_824
    let limit = 268_435_456

    // As a source: the add is refused.
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    let boardBefore = try fileBytes(folder.path("b.tack/board.json"))
    try writeSparseNonImage(folder.path("junk.png"), length: length)
    let refused = try startTack(["add", "b.tack", "junk.png"], in: folder).finishMeasured()
    #expect(refused.result == CommandResult(
        status: 1, stdout: "",
        stderr: #"{"error":"not-an-image","message":"\#(folder.path("junk.png")) is not an image"}"# + "\n"))
    #expect(try fileBytes(folder.path("b.tack/board.json")) == boardBefore)
    #expect(try listing(folder.path("b.tack/images")) == [])
    #expect(refused.maxResidentBytes > 0, "the add's own memory use could not be read")
    #expect(refused.maxResidentBytes < limit, "the refused add had \(refused.maxResidentBytes) bytes resident")

    // As a stored image replaced by hand, with no thumbnail file: the next add lands and reports it.
    let seeded = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: seeded).status == 0)
    try writeImage(seeded.path("a.png"), width: 40, height: 20, shade: 3)
    let first = try tack("add", "b.tack", "a.png", in: seeded)
    #expect(first.status == 0)
    let stored = try #require(try first.output(AddReceipt.self).panels.first).image
    let board = try BoardFolder.open(at: seeded.url.appending(path: "b.tack"))
    let image = try #require(try board.read().rounds.first?.panels.first).image
    #expect(unlink(board.thumbnailPath(of: image)) == 0)
    #expect(unlink(stored) == 0)
    try writeSparseNonImage(stored, length: length)
    try writeImage(seeded.path("small.png"), width: 12, height: 8, shade: 4)
    let second = try startTack(["add", "b.tack", "small.png"], in: seeded).finishMeasured()
    #expect(second.result.status == 0, "\(second.result.stderr)")
    #expect(second.result.stderr == "")
    let receipt = try second.result.output(AddReceipt.self)
    #expect(receipt.revision == 2)
    #expect(receipt.thumbnailFailures == [.init(image: stored, error: "not-an-image", message: "\(stored) is not an image")])
    #expect(second.maxResidentBytes > 0, "the add's own memory use could not be read")
    #expect(second.maxResidentBytes < limit, "the add that read the stored file had \(second.maxResidentBytes) bytes resident")
}

@Test(
    "A thumbnail file that is missing, not a regular file, cut short, too long, or whose header names another version, image or size, or whose checksum fails, is not read: the image is decoded instead, and the file left as it is",
    .timeLimit(.minutes(1)))
func invalidThumbnailFileIsDecoded() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("wide.png"), width: 600, height: 300, shade: 7)
    try writeImage(folder.path("small.png"), width: 200, height: 100, shade: 8)
    #expect(try tack("add", "b.tack", "wide.png", "small.png", in: folder).status == 0)
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let panels = try board.read().rounds.flatMap(\.panels)
    let (wide, small) = (panels[0], panels[1])
    let digest = wide.image.digest.rawValue
    let pixels = try decodedThumbnail(board.path(of: wide.image))
    let smallPixels = try decodedThumbnail(board.path(of: small.image))
    let valid = thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 128), payload: pixels.pixels)
    let path = board.thumbnailPath(of: wide.image)

    func load(_ panel: Panel) throws -> (source: ThumbnailSource, bytes: [UInt8]) {
        let loaded = try loadThumbnail(of: panel.image, size: panel.size, in: board, allocate: TestPixels.init).get()
        return (loaded.source, Array(loaded.pixels.bytes))
    }
    /// Expects the panel's thumbnail decoded, the decoded pixels, and the file unchanged by the read.
    func expectDecoded(_ row: String, _ panel: Panel = wide, expected: [UInt8]? = nil) throws {
        let before = FileManager.default.contents(atPath: board.thumbnailPath(of: panel.image))
        let loaded = try load(panel)
        #expect(loaded.source == .decoded, "\(row)")
        #expect(loaded.bytes == (expected ?? pixels.pixels), "\(row)")
        #expect(FileManager.default.contents(atPath: board.thumbnailPath(of: panel.image)) == before, "\(row)")
    }
    func write(_ bytes: [UInt8], to file: String = path) throws {
        unlink(file)
        try Data(bytes).write(to: URL(fileURLWithPath: file))
    }

    // The control: the file as docs/REFERENCE.md documents it is read.
    try write(valid)
    let control = try load(wide)
    #expect(control.source == .file)
    #expect(control.bytes == pixels.pixels)

    try write(Array(valid[..<40]))
    try expectDecoded("header cut short")
    try write(Array(valid.dropLast()))
    try expectDecoded("one pixel byte missing")
    try write(valid + [0])
    try expectDecoded("one byte too many")
    var flipped = valid
    flipped[88 + 1000] ^= 0x01
    try write(flipped)
    try expectDecoded("one pixel bit flipped")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 128), payload: pixels.pixels, magic: "THMX"))
    try expectDecoded("another magic")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 128), payload: pixels.pixels, version: 2))
    try expectDecoded("version 2")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 128), payload: pixels.pixels, headerLength: 96))
    try expectDecoded("header length 96")
    try write(thumbnailFile(digest: small.image.digest.rawValue, original: (600, 300), reduced: (256, 128), payload: pixels.pixels))
    try expectDecoded("another image's digest")
    try write(thumbnailFile(digest: digest, original: (601, 300), reduced: (256, 128), payload: pixels.pixels))
    try expectDecoded("original 601 x 300")
    try write(thumbnailFile(digest: digest, original: (600, 301), reduced: (256, 128), payload: pixels.pixels))
    try expectDecoded("original 600 x 301")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (0, 128), payload: []))
    try expectDecoded("thumbnail 0 x 128")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (257, 128), payload: [UInt8](repeating: 9, count: 257 * 128 * 4)))
    try expectDecoded("thumbnail 257 x 128")
    // 600 x 300 reduces to 256 x exactly 128; a short side from 127 to 128 is read, one outside is not.
    let lower = [UInt8](repeating: 9, count: 256 * 127 * 4)
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 127), payload: lower))
    let lowerLoaded = try load(wide)
    #expect(lowerLoaded.source == .file)
    #expect(lowerLoaded.bytes == lower)
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 126), payload: [UInt8](repeating: 9, count: 256 * 126 * 4)))
    try expectDecoded("thumbnail 256 x 126")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 129), payload: [UInt8](repeating: 9, count: 256 * 129 * 4)))
    try expectDecoded("thumbnail 256 x 129")
    try write(thumbnailFile(
        digest: digest, original: (.max, .max), reduced: (.max, .max), payload: pixels.pixels, payloadLength: .max))
    try expectDecoded("every size field at its maximum")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 128), payload: pixels.pixels, payloadLength: 131_073))
    try expectDecoded("pixel length one more than 256 x 128")
    try write(thumbnailFile(digest: digest, original: (600, 300), reduced: (256, 128), payload: pixels.pixels + [0]))
    try expectDecoded("pixel length and the file one byte longer than 256 x 128")
    // An image smaller than a thumbnail is never enlarged.
    try write(
        thumbnailFile(digest: small.image.digest.rawValue, original: (200, 100), reduced: (256, 128), payload: [UInt8](repeating: 9, count: 256 * 128 * 4)),
        to: board.thumbnailPath(of: small.image))
    try expectDecoded("200 x 100 enlarged to 256 x 128", small, expected: smallPixels.pixels)

    try write(valid)
    #expect(chmod(path, 0o000) == 0)
    try expectDecoded("unreadable")
    #expect(chmod(path, 0o644) == 0)
    #expect(unlink(path) == 0)
    #expect(mkfifo(path, 0o644) == 0)
    try expectDecoded("a FIFO")
    #expect(unlink(path) == 0)
    try expectDecoded("no file")
    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))
    try expectDecoded("no thumbnails folder")
    #expect(try BoardFolder.open(at: folder.url.appending(path: "b.tack")).read().rounds.count == 1)
}

@Test("A thumbnail file add cannot write leaves the add standing: exit 0, its round on the board, each failure in the receipt, and no temporary file behind")
func thumbnailFailureKeepsTheRound() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("first.png"), width: 30, height: 20, shade: 11)
    let clean = try tack("add", "b.tack", "first.png", in: folder)
    #expect(clean.status == 0)
    #expect(!clean.stdout.contains("thumbnailFailures"))
    let v1 = folder.path("b.tack/thumbnails/v1")
    /// A stored image is named by the SHA-256 of its bytes.
    func digest(_ name: String) throws -> String {
        SHA256.hash(data: try fileBytes(folder.path(name))).map { String(format: "%02x", $0) }.joined()
    }
    /// The digest of each image added, first.png first.
    var digests = [try digest("first.png")]

    /// Writes a new image, runs `prepare` with the path its thumbnail file will have, adds the image,
    /// and expects the add to stand with an `io` failure for each image of `failing`, indexes into
    /// the images added in board order, the new one included, with `message` given its file's path.
    func expectAddStands(
        _ row: String, prepare: (_ thumbnail: String) throws -> Void = { _ in },
        failing: [Int], message: (_ thumbnail: String) -> String
    ) throws {
        let name = "image-\(digests.count + 1).png"
        try writeImage(folder.path(name), width: 30, height: 20, shade: 11 + digests.count + 1)
        digests.append(try digest(name))
        try prepare("\(v1)/\(digests.last!).rgba")
        let result = try tack("add", "b.tack", name, in: folder)
        #expect(result.status == 0, "\(row)")
        #expect(result.stderr == "", "\(row)")
        let receipt = try result.output(AddReceipt.self)
        #expect(receipt.revision == UInt64(digests.count), "\(row)")
        let stored = try #require(receipt.panels.first).image
        #expect(stored == folder.path("b.tack/images/\(digests.last!).png"), "\(row)")
        let expected: [AddReceipt.Failure] = failing.map { index in
            .init(
                image: folder.path("b.tack/images/\(digests[index]).png"), error: "io",
                message: message("\(v1)/\(digests[index]).rgba"))
        }
        #expect(receipt.thumbnailFailures == expected, "\(row)")
        let board = try BoardFile.parse(fileBytes(folder.path("b.tack/board.json")), file: "board.json")
        #expect(board.rounds.count == digests.count, "\(row)")
        #expect(board.rounds.last?.panels.first.map { folder.path("b.tack/\($0.image.path)") } == stored, "\(row)")
        if FileManager.default.fileExists(atPath: v1) {
            #expect(try listing(v1).filter { $0.hasPrefix(".") } == [], "\(row)")
        }
    }

    try expectAddStands(
        "a folder at the file's own name",
        prepare: { thumbnail in
            try FileManager.default.createDirectory(atPath: thumbnail, withIntermediateDirectories: false)
            try Data("inside".utf8).write(to: URL(fileURLWithPath: "\(thumbnail)/inside.txt"))
        },
        failing: [1], message: { thumbnail in "store \(thumbnail): Is a directory" })

    // Each add tries again every image of the board without a valid file: image 2 from here on.
    #expect(chmod(v1, 0o555) == 0)
    try expectAddStands("thumbnails/v1 read-only", failing: [1, 2]) { thumbnail in "create \(thumbnail): Permission denied" }
    #expect(chmod(v1, 0o755) == 0)

    let sentinel = folder.path("sentinel")
    try FileManager.default.createDirectory(atPath: sentinel, withIntermediateDirectories: false)
    try Data("keep".utf8).write(to: URL(fileURLWithPath: folder.path("sentinel/keep.txt")))
    // Removing v1 takes first.png's file with it.
    try FileManager.default.removeItem(atPath: v1)
    #expect(symlink(sentinel, v1) == 0)
    // O_NOFOLLOW with O_DIRECTORY refuses a link as not a directory.
    try expectAddStands("thumbnails/v1 a link to another folder", failing: [0, 1, 2, 3]) { _ in "open \(v1): Not a directory" }
    #expect(try listing(sentinel) == ["keep.txt"])
    #expect(try fileBytes(folder.path("sentinel/keep.txt")) == Data("keep".utf8))
    #expect(unlink(v1) == 0)

    let thumbnails = folder.path("b.tack/thumbnails")
    try FileManager.default.removeItem(atPath: thumbnails)
    try Data("not a folder".utf8).write(to: URL(fileURLWithPath: thumbnails))
    try expectAddStands("a file named thumbnails", failing: [0, 1, 2, 3, 4]) { _ in "open \(thumbnails): Not a directory" }
    #expect(try fileBytes(thumbnails) == Data("not a folder".utf8))
}

@Test("An add writes the thumbnail files the board lacks or holds invalid, for every image it shows, and leaves valid ones as they are; an image it cannot read is reported and the others are written")
func addFillsInThumbnailFiles() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    for (index, name) in ["a.png", "b.png", "c.png", "d.png", "e.png"].enumerated() {
        try writeImage(folder.path(name), width: 40 + index, height: 30, shade: 30 + index)
    }
    let first = try tack("add", "b.tack", "a.png=One", "a.png=Two", in: folder).output(AddReceipt.self)
    let a = first.panels[0].image
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    func thumbnail(_ stored: String) -> String {
        "\(folder.path("b.tack/thumbnails/v1"))/\(URL(fileURLWithPath: stored).deletingPathExtension().lastPathComponent).rgba"
    }
    func inode(_ path: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int
    }
    func expectEveryImageReadsItsFile(_ row: String) throws {
        for panel in try board.read().rounds.flatMap(\.panels) {
            let loaded = try loadThumbnail(of: panel.image, size: panel.size, in: board, allocate: TestPixels.init).get()
            #expect(loaded.source == .file, "\(row): \(panel.image)")
        }
    }

    // A board made before thumbnail files: the next add writes them for its old images too.
    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))
    let second = try tack("add", "b.tack", "b.png=Three", in: folder)
    #expect(!second.stdout.contains("thumbnailFailures"))
    let b = try second.output(AddReceipt.self).panels[0].image
    #expect(try listing(folder.path("b.tack/thumbnails/v1")) == [thumbnail(a), thumbnail(b)].map { URL(fileURLWithPath: $0).lastPathComponent }.sorted())
    try expectEveryImageReadsItsFile("after the backfill")

    // Valid files are not written again, the round's own included.
    let (inodeA, inodeB) = (try inode(thumbnail(a)), try inode(thumbnail(b)))
    #expect(try tack("add", "b.tack", "a.png=Four", "b.png=Five", in: folder).status == 0)
    #expect(try inode(thumbnail(a)) == inodeA)
    #expect(try inode(thumbnail(b)) == inodeB)

    // An invalid file is written again; a temporary file a killed add left is ignored.
    var damaged = try fileBytes(thumbnail(a))
    damaged[damaged.count - 1] ^= 0x01
    try damaged.write(to: URL(fileURLWithPath: thumbnail(a)))
    try Data([1, 2, 3]).write(to: URL(fileURLWithPath: folder.path("b.tack/thumbnails/v1/.thumbnail-left-by-a-killed-add.tmp")))
    #expect(try tack("add", "b.tack", "c.png=Six", in: folder).status == 0)
    #expect(try inode(thumbnail(a)) != inodeA)
    #expect(try inode(thumbnail(b)) == inodeB)
    try expectEveryImageReadsItsFile("after the damaged file")

    // An old image cut short since it was added: reported, and the rest written.
    let fourth = try tack("add", "b.tack", "d.png=Seven", in: folder).output(AddReceipt.self)
    let d = fourth.panels[0].image
    try FileManager.default.removeItem(atPath: thumbnail(d))
    try fileBytes(d).dropLast().write(to: URL(fileURLWithPath: d))
    try FileManager.default.removeItem(atPath: thumbnail(b))
    let fifth = try tack("add", "b.tack", "e.png=Eight", in: folder)
    #expect(fifth.status == 0)
    let receipt = try fifth.output(AddReceipt.self)
    #expect(receipt.thumbnailFailures == [.init(image: d, error: "image-truncated", message: "\(d) is cut short: it does not end with its format's end marker")])
    #expect(FileManager.default.fileExists(atPath: thumbnail(b)))
    #expect(FileManager.default.fileExists(atPath: thumbnail(receipt.panels[0].image)))
    #expect(!FileManager.default.fileExists(atPath: thumbnail(d)))
    let labels = try board.read().rounds.flatMap(\.panels).map(\.label)
    #expect(labels == ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"])

    // An old image replaced since it was added by one of its shape at twice its size, which reduces to
    // the same thumbnail size: reported as opening it at full size reports it, and no file written.
    try writeImage(folder.path("f.png"), width: 600, height: 300, shade: 36)
    let wide = try tack("add", "b.tack", "f.png=Nine", in: folder).output(AddReceipt.self).panels[0].image
    try FileManager.default.removeItem(atPath: thumbnail(wide))
    try writeImage(wide, width: 1200, height: 600, shade: 36)
    try writeImage(folder.path("g.png"), width: 44, height: 30, shade: 37)
    let seventh = try tack("add", "b.tack", "g.png=Ten", in: folder)
    #expect(seventh.status == 0)
    #expect(try seventh.output(AddReceipt.self).thumbnailFailures == [
        .init(image: d, error: "image-truncated", message: "\(d) is cut short: it does not end with its format's end marker"),
        .init(image: wide, error: "image-size-changed", message: "\(wide) is 1200x600 px; board.json gives it 600x300 px"),
    ])
    #expect(!FileManager.default.fileExists(atPath: thumbnail(wide)))
}

@Test("An add writes one thumbnail file per image's bytes: two panels whose images share a SHA-256 under different extensions get one file, from the first panel that names it, and no failure")
func backfillWritesOneFilePerDigest() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 40, height: 30, shade: 50)
    try writeImage(folder.path("b.png"), width: 41, height: 30, shade: 51)
    #expect(try tack("add", "b.tack", "a.png", in: folder).status == 0)
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let old = try board.read()
    let a = try #require(old.rounds.first?.panels.first)
    // A board.json edited by hand: a second panel names a's bytes as a JPEG, which is not stored.
    let jpeg = try #require(ImageRef(digest: a.image.digest, fileExtension: "jpeg"))
    let round = try #require(Round(id: .generate(), columns: ColumnCount(1)!, panels: [Panel(id: .generate(), label: nil, image: jpeg, size: a.size)]))
    try BoardFile.encode(old.appending(round)).write(to: URL(fileURLWithPath: folder.path("b.tack/board.json")))
    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))

    let added = try tack("add", "b.tack", "b.png", in: folder)
    #expect(added.status == 0)
    #expect(try added.output(AddReceipt.self).thumbnailFailures == nil)
    let b = try #require(try board.read().rounds.last?.panels.first).image
    #expect(try listing(folder.path("b.tack/thumbnails/v1")) == ["\(a.image.digest.rawValue).rgba", "\(b.digest.rawValue).rgba"].sorted())
}
