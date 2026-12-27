import CoreGraphics
import Foundation
import ImageIO
@testable import TackCore
@testable import TackViewer
import Testing
import UniformTypeIdentifiers

/// The documented output of `tack export`.
private struct ExportOutput: Decodable, Equatable {
    let board: String
    let height: Int
    let output: String
    let revision: UInt64
    let width: Int

    var size: [Int] { [width, height] }
}

/// One pixel as 8-bit red, green, blue and alpha.
private struct RGBA: Equatable, CustomStringConvertible {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8

    init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    var description: String { "(\(red), \(green), \(blue), \(alpha))" }

    static let red = RGBA(255, 0, 0)
    static let green = RGBA(0, 255, 0)
    static let blue = RGBA(0, 0, 255)
    /// A note's default fill, #ffe27a.
    static let yellow = RGBA(255, 226, 122)
    /// The canvas colour, sRGB grey 0.118: 30 of 255.
    static let canvas = RGBA(30, 30, 30)
}

/// Writes a PNG of `width` x `height` pixels tagged with the colour space `space`, each pixel
/// `pixel(x, y)`, not premultiplied, with y = 0 the top row. Unlike `writeImage`, it writes pure
/// primaries, other colour spaces and transparency.
private func writePixels(
    _ path: String, width: Int, height: Int, space: CFString = CGColorSpace.sRGB,
    pixel: (_ x: Int, _ y: Int) -> RGBA
) throws {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let value = pixel(x, y)
            bytes += [value.red, value.green, value.blue, value.alpha]
        }
    }
    let colorSpace = try #require(CGColorSpace(name: space))
    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
    let image = try #require(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let destination = try #require(CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
}

/// A PNG read with ImageIO, apart from tack, and drawn into 8-bit RGBA in sRGB, premultiplied, top
/// row first. Opaque pixels keep their values.
private struct DecodedPNG {
    let width: Int
    let height: Int
    /// The name of the colour space ImageIO reads from the file.
    let colorSpace: String?
    let bytes: [UInt8]

    init(_ path: String) throws {
        let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier, "\(path) is not a PNG")
        #expect(CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete, "\(path) does not decode whole")
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let (width, height) = (image.width, image.height)
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drawn, "no context to decode \(path) into")
        self.width = width
        self.height = height
        colorSpace = image.colorSpace?.name as String?
        self.bytes = bytes
    }

    var size: [Int] { [width, height] }

    subscript(x: Int, y: Int) -> RGBA {
        let index = (y * width + x) * 4
        return RGBA(bytes[index], bytes[index + 1], bytes[index + 2], bytes[index + 3])
    }

    /// Every pixel of the rectangle from (`x`, `y`), `width` x `height` pixels.
    func pixels(x: Int, y: Int, width: Int, height: Int) -> [RGBA] {
        (y..<(y + height)).flatMap { row in (x..<(x + width)).map { self[$0, row] } }
    }
}

/// An entry of a folder as the tests compare it: its kind, and the bytes of a file or the target of a
/// link.
private enum Entry: Equatable {
    case file(Data)
    case link(target: Data)
    case folder
    case other(type: String?)
}

/// Everything under `folder` by relative path, links not followed.
private func contents(of folder: String) throws -> [String: Entry] {
    var contents: [String: Entry] = [:]
    for relative in try FileManager.default.subpathsOfDirectory(atPath: folder) {
        let path = "\(folder)/\(relative)"
        let type = try FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
        switch type {
        case .typeRegular: contents[relative] = .file(try fileBytes(path))
        case .typeSymbolicLink: contents[relative] = .link(target: Data(try FileManager.default.destinationOfSymbolicLink(atPath: path).utf8))
        case .typeDirectory: contents[relative] = .folder
        default: contents[relative] = .other(type: type?.rawValue)
        }
    }
    return contents
}

/// Runs `tack export` and expects it to succeed: exit 0, nothing on stderr, and on stdout one JSON
/// document, ending in a newline, with exactly the receipt's keys. Gives the receipt.
private func export(
    _ arguments: [String], in folder: TemporaryFolder, sourceLocation: SourceLocation = #_sourceLocation
) throws -> ExportOutput {
    try expectSuccess(tack(["export"] + arguments, in: folder), sourceLocation: sourceLocation)
}

/// Expects `result`, an export's, to be a success as `export(_:in:)` does. Gives the receipt.
private func expectSuccess(_ result: CommandResult, sourceLocation: SourceLocation = #_sourceLocation) throws -> ExportOutput {
    try #require(result.status == 0, "\(result.stderr)", sourceLocation: sourceLocation)
    #expect(result.stderr == "", sourceLocation: sourceLocation)
    #expect(result.stdout.hasSuffix("\n"), sourceLocation: sourceLocation)
    let receipt = try #require(
        try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any], sourceLocation: sourceLocation)
    #expect(receipt.keys.sorted() == ["board", "height", "output", "revision", "sheet", "width"], sourceLocation: sourceLocation)
    return try result.output(ExportOutput.self)
}

/// Runs `tack export` and expects it to fail with exit 1, nothing on stdout and exactly the error line
/// of `code` and `message` on stderr, leaving each folder of `unchanged` as it was: no file in it
/// changed, and none added, a temporary file included.
private func expectRefusal(
    _ arguments: [String], _ code: String, _ message: String, unchanged: [String], in folder: TemporaryFolder,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    let before = try unchanged.map(contents(of:))
    let result = try tack(["export"] + arguments, in: folder)
    #expect(result == CommandResult(status: 1, stdout: "", stderr: errorLine(code, message)), sourceLocation: sourceLocation)
    #expect(try unchanged.map(contents(of:)) == before, sourceLocation: sourceLocation)
}

/// Makes the board `name` in `folder` and adds `images` to it as one round of `columns`. Gives the add's
/// panel ids in order.
@discardableResult
private func makeBoard(_ name: String, columns: Int, images: [String], in folder: TemporaryFolder) throws -> [String] {
    try #require(try tack("new", name, in: folder).status == 0)
    let added = try tack(["add", name, "-c", String(columns)] + images, in: folder)
    try #require(added.status == 0, "\(added.stderr)")
    return try added.output(AddOutput.self).panels.map(\.id)
}

/// The board's bounds as `tack list` gives them, as [width, height].
private func listedBounds(_ board: String, in folder: TemporaryFolder) throws -> [Double] {
    let listed = try tack("list", board, in: folder)
    try #require(listed.status == 0, "\(listed.stderr)")
    let bounds = try listed.output(ListOutput.self).bounds
    return [bounds.width, bounds.height]
}

/// The path of the stored image of a board's one panel, as `tack list` names it.
private func storedImage(of board: String, in folder: TemporaryFolder) throws -> String {
    let listed = try tack("list", board, in: folder)
    try #require(listed.status == 0, "\(listed.stderr)")
    return try #require(try listed.output(ListOutput.self).rounds.first?.panels.first?.image)
}

private let absentPanel = "p-00000000-0000-4000-8000-000000000000"

@Test("export refuses a board as list does, before its panel or its output is looked at: a missing board, a folder without images/, a newer format, text that is not JSON, a real name without .tack, also through a link or on a folder that cannot be searched; and an empty board, or a panel the board does not have")
func exportRefusesBadBoards() throws {
    let folder = try TemporaryFolder()
    let out = folder.path("out")
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: false)
    try Data("taken".utf8).write(to: URL(fileURLWithPath: folder.path("out/taken.png")))

    try #require(try tack("new", "noimages.tack", in: folder).status == 0)
    try FileManager.default.removeItem(atPath: folder.path("noimages.tack/images"))
    try #require(try tack("new", "format.tack", in: folder).status == 0)
    try Data(#"{"format":4,"revision":0,"rounds":[]}"#.utf8).write(to: URL(fileURLWithPath: folder.path("format.tack/board.json")))
    try #require(try tack("new", "notjson.tack", in: folder).status == 0)
    try Data(#"{"format":1,"#.utf8).write(to: URL(fileURLWithPath: folder.path("notjson.tack/board.json")))
    try #require(try tack("new", "plain.tack", in: folder).status == 0)
    try FileManager.default.moveItem(atPath: folder.path("plain.tack"), toPath: folder.path("plain"))
    // A board folder whose real name does not end in .tack and which has no images folder, through a
    // link whose name does: the name is refused first.
    try #require(try tack("new", "B.tack", in: folder).status == 0)
    try FileManager.default.removeItem(atPath: folder.path("B.tack/images"))
    try FileManager.default.moveItem(atPath: folder.path("B.tack"), toPath: folder.path("B.board"))
    try #require(symlink("B.board", folder.path("x.tack")) == 0)
    try #require(try tack("new", "empty.tack", in: folder).status == 0)

    // list reports text that is not JSON with the parser's reason, which export repeats.
    let notJSON = try tack("list", "notjson.tack", in: folder)
    #expect(notJSON.status == 1)
    #expect(notJSON.error?["error"] == "malformed-board")
    let notJSONMessage = try #require(notJSON.error?["message"])
    #expect(notJSONMessage.hasPrefix("\(folder.path("notjson.tack/board.json")) at .: not valid JSON: "))

    let refusals: [(board: String, code: String, message: String)] = [
        ("missing.tack", "board-not-found", "no board at \(folder.path("missing.tack"))"),
        ("noimages.tack", "not-a-board", "\(folder.path("noimages.tack")) is not a board: it has no images folder"),
        ("format.tack", "unsupported-format", "\(folder.path("format.tack/board.json")) has format 4; this version of Tack reads formats 2 and 3 only"),
        ("notjson.tack", "malformed-board", notJSONMessage),
        ("plain", "board-name", "a board's name must end in .tack, got \(folder.path("plain"))"),
        ("x.tack", "board-name", "a board's name must end in .tack, got \(folder.path("B.board"))"),
    ]
    for refusal in refusals {
        let boardFolder = refusal.board == "x.tack" ? folder.path("B.board") : folder.path(refusal.board)
        let unchanged = FileManager.default.fileExists(atPath: boardFolder) ? [boardFolder, out] : [out]
        for selector in [["--width", "100"], ["--panel", absentPanel]] {
            try expectRefusal([refusal.board] + selector + ["out/taken.png"], refusal.code, refusal.message, unchanged: unchanged, in: folder)
            if refusal.board == "missing.tack" {
                #expect(try !listing(folder.path("")).contains("missing.tack"), "export made something at missing.tack")
            }
        }
    }

    // A folder that cannot be searched, whose real name does not end in .tack: its name is refused
    // before the folder is opened, by list and export alike.
    try FileManager.default.createDirectory(atPath: folder.path("bad.board"), withIntermediateDirectories: false)
    try #require(chmod(folder.path("bad.board"), 0) == 0)
    defer { chmod(folder.path("bad.board"), 0o755) }
    // The folder itself can still be looked up; a name inside it cannot.
    errno = 0
    try #require(access(folder.path("bad.board/any"), F_OK) == -1 && errno == EACCES, "bad.board must refuse a search")
    let badName = "a board's name must end in .tack, got \(folder.path("bad.board"))"
    let listedBad = try tack("list", "bad.board", in: folder)
    #expect(listedBad == CommandResult(status: 1, stdout: "", stderr: errorLine("board-name", badName)))
    for selector in [["--width", "100"], ["--panel", absentPanel]] {
        try expectRefusal(["bad.board"] + selector + ["out/taken.png"], "board-name", badName, unchanged: [out], in: folder)
    }
    try expectRefusal(
        ["empty.tack", "--width", "100", "out/empty.png"], "empty-board",
        "the board at \(folder.path("empty.tack")) has no panels to export", unchanged: [folder.path("empty.tack"), out], in: folder)
    try expectRefusal(
        ["empty.tack", "--panel", absentPanel, "out/empty.png"], "panel-not-found",
        "no panel \(absentPanel) on the board at \(folder.path("empty.tack"))", unchanged: [folder.path("empty.tack"), out], in: folder)
}

@Test("A whole-board export draws the layout scaled to the width asked for, its height rounded to the nearest pixel, ties up and at least 1, and a panel export draws one panel at its own size; the receipt gives both sizes and the revision read")
func exportDrawsTheLayout() throws {
    let folder = try TemporaryFolder()
    try FileManager.default.createDirectory(atPath: folder.path("out"), withIntermediateDirectories: false)
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    try writePixels(folder.path("blue.png"), width: 100, height: 60) { _, _ in .blue }
    try writePixels(folder.path("green.png"), width: 100, height: 60) { _, _ in .green }
    let fixture = try DecodedPNG(folder.path("red.png"))
    try #require(fixture.size == [100, 60])
    try #require(fixture[0, 0] == .red && fixture[99, 59] == .red, "the red fixture must decode as pure red")
    let ids = try makeBoard("b.tack", columns: 2, images: ["red.png", "blue.png"], in: folder)
    // Cells 100 wide and 48 + 60 tall, 80 apart: the blue panel starts at x 180.
    try #require(try listedBounds("b.tack", in: folder) == [280, 108])

    let first = try export(["b.tack", "--width", "280", "out/a.png"], in: folder)
    #expect(first == ExportOutput(board: folder.path("b.tack"), height: 108, output: folder.path("out/a.png"), revision: 1, width: 280))
    let a = try DecodedPNG(folder.path("out/a.png"))
    try #require(a.size == [280, 108])
    #expect(a.colorSpace == CGColorSpace.sRGB as String)
    #expect(a[50, 78] == .red)
    #expect(a[230, 78] == .blue)
    #expect(a[140, 78] == .canvas)
    #expect(a[50, 24] == .canvas)

    let double = try export(["--width", "560", "b.tack", "out/b.png"], in: folder)
    #expect(double == ExportOutput(board: folder.path("b.tack"), height: 216, output: folder.path("out/b.png"), revision: 1, width: 560))
    let b = try DecodedPNG(folder.path("out/b.png"))
    try #require(b.size == [560, 216])
    #expect(b[460, 156] == .blue)
    #expect(b[280, 156] == .canvas)
    #expect(b[100, 156] == .red)

    // 7 x 108 / 280 = 2.7.
    let small = try export(["b.tack", "out/out.PNG", "--width", "0007"], in: folder)
    #expect(small == ExportOutput(board: folder.path("b.tack"), height: 3, output: folder.path("out/out.PNG"), revision: 1, width: 7))
    let smallPNG = try DecodedPNG(folder.path("out/out.PNG"))
    #expect(smallPNG.size == [7, 3])
    #expect(smallPNG.colorSpace == CGColorSpace.sRGB as String)

    // Round 2 starts 108 + 80 below round 1: its image runs from y 236 to 296.
    try #require(try tack("add", "b.tack", "green.png", in: folder).status == 0)
    try #require(try listedBounds("b.tack", in: folder) == [280, 296])
    let second = try export(["b.tack", "--width", "280", "out/c.png"], in: folder)
    #expect(second == ExportOutput(board: folder.path("b.tack"), height: 296, output: folder.path("out/c.png"), revision: 2, width: 280))
    let c = try DecodedPNG(folder.path("out/c.png"))
    try #require(c.size == [280, 296])
    #expect(c[50, 266] == .green)
    #expect(c[50, 78] == .red)

    let panel = try export(["--panel", ids[1], "--", "b.tack", "out/d.png"], in: folder)
    #expect(panel == ExportOutput(board: folder.path("b.tack"), height: 60, output: folder.path("out/d.png"), revision: 2, width: 100))
    let d = try DecodedPNG(folder.path("out/d.png"))
    try #require(d.size == [100, 60])
    #expect(d.colorSpace == CGColorSpace.sRGB as String)
    #expect(d.pixels(x: 0, y: 0, width: 100, height: 60) == Array(repeating: .blue, count: 6000))

    // After "--", an argument that starts with "-" is the board, not an option.
    try FileManager.default.copyItem(atPath: folder.path("b.tack"), toPath: folder.path("-b.tack"))
    let dashed = try export(["--panel", ids[1], "--", "-b.tack", "out/f.png"], in: folder)
    #expect(dashed == ExportOutput(board: folder.path("-b.tack"), height: 60, output: folder.path("out/f.png"), revision: 2, width: 100))
    let f = try DecodedPNG(folder.path("out/f.png"))
    try #require(f.size == [100, 60])
    #expect(f.colorSpace == CGColorSpace.sRGB as String)
    #expect(f.pixels(x: 0, y: 0, width: 100, height: 60) == Array(repeating: .blue, count: 6000))

    try expectRefusal(
        ["b.tack", "--panel", absentPanel, "out/e.png"], "panel-not-found",
        "no panel \(absentPanel) on the board at \(folder.path("b.tack"))", unchanged: [folder.path("b.tack"), folder.path("out")], in: folder)

    // Bounds 2 x 49: 1 x 49 / 2 = 24.5, a tie, rounds up.
    try writePixels(folder.path("tiny.png"), width: 2, height: 1) { _, _ in .red }
    try makeBoard("tiny.tack", columns: 1, images: ["tiny.png"], in: folder)
    try #require(try listedBounds("tiny.tack", in: folder) == [2, 49])
    let tiny = try export(["tiny.tack", "--width", "1", "out/tiny.png"], in: folder)
    #expect(tiny.size == [1, 25])
    let tinyPNG = try DecodedPNG(folder.path("out/tiny.png"))
    #expect(tinyPNG.size == [1, 25])
    #expect(tinyPNG.colorSpace == CGColorSpace.sRGB as String)
    // Bounds 16384 x 201: 1 x 201 / 16384 rounds to 0, and the height is at least 1.
    try writePixels(folder.path("wide.png"), width: 16384, height: 1) { _, _ in .red }
    try makeBoard("wide.tack", columns: 1, images: ["wide.png"], in: folder)
    try #require(try listedBounds("wide.tack", in: folder) == [16384, 201])
    let wide = try export(["wide.tack", "--width", "1", "out/wide.png"], in: folder)
    #expect(wide.size == [1, 1])
    let widePNG = try DecodedPNG(folder.path("out/wide.png"))
    #expect(widePNG.size == [1, 1])
    #expect(widePNG.colorSpace == CGColorSpace.sRGB as String)
}

@Test("A whole-board export is refused, writing nothing, when a side would pass 65536 px or the whole 67108864 px; at the limit it is written")
func exportRefusesTooLargeSizes() throws {
    let folder = try TemporaryFolder()
    let out = folder.path("out")
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: false)
    try writePixels(folder.path("square.png"), width: 100, height: 52) { _, _ in .red }
    try makeBoard("square.tack", columns: 1, images: ["square.png"], in: folder)
    try #require(try listedBounds("square.tack", in: folder) == [100, 100])
    let largest = try export(["square.tack", "--width", "8192", "out/largest.png"], in: folder)
    #expect(largest.size == [8192, 8192])
    let largestPNG = try DecodedPNG(folder.path("out/largest.png"))
    #expect(largestPNG.size == [8192, 8192])
    #expect(largestPNG.colorSpace == CGColorSpace.sRGB as String)
    try FileManager.default.removeItem(atPath: folder.path("out/largest.png"))
    try expectRefusal(
        ["square.tack", "--width", "8193", "out/square.png"], "export-too-large",
        "a 8193x8193 px export is too large: each side must be at most 65536 px and the whole at most 67108864 px",
        unchanged: [folder.path("square.tack"), out], in: folder)

    try writePixels(folder.path("tall.png"), width: 1, height: 16384) { _, _ in .red }
    try makeBoard("tall.tack", columns: 1, images: ["tall.png"], in: folder)
    try #require(try listedBounds("tall.tack", in: folder) == [1, 16432])
    try expectRefusal(
        ["tall.tack", "--width", "4", "out/tall.png"], "export-too-large",
        "a 4x65728 px export is too large: each side must be at most 65536 px and the whole at most 67108864 px",
        unchanged: [folder.path("tall.tack"), out], in: folder)
}

@Test("export draws each panel from its stored image, never its thumbnail file, which it neither reads nor writes, and refuses a stored image that is missing, unreadable, cut short, of another size or too large")
func exportReadsStoredImages() throws {
    let folder = try TemporaryFolder()
    let out = folder.path("out")
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: false)
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    try writePixels(folder.path("blue.png"), width: 100, height: 60) { _, _ in .blue }
    let ids = try makeBoard("b.tack", columns: 1, images: ["red.png"], in: folder)
    let stored = try storedImage(of: "b.tack", in: folder)
    let digest = URL(fileURLWithPath: stored).deletingPathExtension().lastPathComponent
    let thumbnail = folder.path("b.tack/thumbnails/v1/\(digest).rgba")
    let thumbnailBefore = try fileBytes(thumbnail)
    // The stored file replaced by hand with an image of the same size; its thumbnail file stays red.
    try writePixels(stored, width: 100, height: 60) { _, _ in .blue }

    _ = try export(["b.tack", "--panel", ids[0], "out/panel.png"], in: folder)
    let panel = try DecodedPNG(folder.path("out/panel.png"))
    try #require(panel.size == [100, 60])
    #expect(panel.pixels(x: 0, y: 0, width: 100, height: 60) == Array(repeating: .blue, count: 6000))
    _ = try export(["b.tack", "--width", "100", "out/whole.png"], in: folder)
    let whole = try DecodedPNG(folder.path("out/whole.png"))
    try #require(whole.size == [100, 108])
    #expect(whole.pixels(x: 0, y: 48, width: 100, height: 60) == Array(repeating: .blue, count: 6000))
    #expect(try fileBytes(thumbnail) == thumbnailBefore)

    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))
    _ = try export(["b.tack", "--width", "100", "out/unthumbnailed.png"], in: folder)
    #expect(try fileBytes(folder.path("out/unthumbnailed.png")) == fileBytes(folder.path("out/whole.png")))
    #expect(try listing(folder.path("b.tack")) == ["board.json", "images"])

    // Faults in the stored file of a board whose one image board.json gives as 512 x 512.
    try writePixels(folder.path("square.png"), width: 512, height: 512) { _, _ in .red }
    let squareIDs = try makeBoard("s.tack", columns: 1, images: ["square.png"], in: folder)
    let squareStored = try storedImage(of: "s.tack", in: folder)
    let original = try fileBytes(squareStored)
    let modes = [["--width", "100"], ["--panel", squareIDs[0]]]

    try FileManager.default.removeItem(atPath: squareStored)
    for mode in modes {
        try expectRefusal(["s.tack"] + mode + ["out/s.png"], "image-not-found", "no such image file: \(squareStored)", unchanged: [folder.path("s.tack"), out], in: folder)
    }
    try original.write(to: URL(fileURLWithPath: squareStored))

    // Baselines before the chmod, compared once the mode is back.
    let boardBefore = try contents(of: folder.path("s.tack"))
    let outBefore = try contents(of: out)
    try #require(chmod(squareStored, 0) == 0)
    for mode in modes {
        let result = try tack(["export", "s.tack"] + mode + ["out/s.png"], in: folder)
        #expect(result == CommandResult(status: 1, stdout: "", stderr: errorLine("image-unreadable", "cannot read \(squareStored): Permission denied")))
    }
    try #require(chmod(squareStored, 0o644) == 0)
    #expect(try contents(of: folder.path("s.tack")) == boardBefore)
    #expect(try contents(of: out) == outBefore)

    // Without its IEND chunk: the last 12 bytes.
    try original.dropLast(12).write(to: URL(fileURLWithPath: squareStored))
    for mode in modes {
        try expectRefusal(
            ["s.tack"] + mode + ["out/s.png"], "image-truncated", "\(squareStored) is cut short: it does not end with its format's end marker",
            unchanged: [folder.path("s.tack"), out], in: folder)
    }
    try writePixels(squareStored, width: 600, height: 300) { _, _ in .red }
    for mode in modes {
        try expectRefusal(
            ["s.tack"] + mode + ["out/s.png"], "image-size-changed", "\(squareStored) is 600x300 px; board.json gives it 512x512 px",
            unchanged: [folder.path("s.tack"), out], in: folder)
    }
    try writePixels(squareStored, width: 16385, height: 1) { _, _ in .red }
    for mode in modes {
        try expectRefusal(
            ["s.tack"] + mode + ["out/s.png"], "image-too-large", "\(squareStored) is 16385x1 px; each side must be at most 16384 px",
            unchanged: [folder.path("s.tack"), out], in: folder)
    }

    // A panel export reads only its own panel's stored image.
    let pairIDs = try makeBoard("pair.tack", columns: 2, images: ["red.png", "blue.png"], in: folder)
    let pairListed = try tack("list", "pair.tack", in: folder)
    try #require(pairListed.status == 0, "\(pairListed.stderr)")
    let pair = try pairListed.output(ListOutput.self).rounds[0].panels.map(\.image)
    try FileManager.default.removeItem(atPath: pair[0])
    _ = try export(["pair.tack", "--panel", pairIDs[1], "out/second.png"], in: folder)
    let second = try DecodedPNG(folder.path("out/second.png"))
    try #require(second.size == [100, 60])
    #expect(second.pixels(x: 0, y: 0, width: 100, height: 60) == Array(repeating: .blue, count: 6000))
    try expectRefusal(
        ["pair.tack", "--width", "100", "out/pair.png"], "image-not-found", "no such image file: \(pair[0])",
        unchanged: [folder.path("pair.tack"), out], in: folder)
}

@Test("A panel export converts its image from its colour profile to sRGB and flattens it onto the canvas colour exactly as the app's thumbnails are, top row first, and tags the PNG sRGB")
func exportConvertsColour() throws {
    let folder = try TemporaryFolder()
    try FileManager.default.createDirectory(atPath: folder.path("out"), withIntermediateDirectories: false)
    // Display P3 primaries, some half transparent, and one pixel fully transparent.
    try writePixels(folder.path("p3.png"), width: 8, height: 4, space: CGColorSpace.displayP3) { x, y in
        if x == 0 && y == 0 { return RGBA(0, 0, 0, 0) }
        let alpha: UInt8 = (x + y) % 2 == 0 ? 128 : 255
        switch (x + 2 * y) % 3 {
        case 0: return RGBA(255, 0, 0, alpha)
        case 1: return RGBA(0, 255, 0, alpha)
        default: return RGBA(0, 0, 255, alpha)
        }
    }
    let p3Source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: folder.path("p3.png")) as CFURL, nil))
    let p3 = try #require(CGImageSourceCreateImageAtIndex(p3Source, 0, nil))
    try #require(p3.colorSpace?.name == CGColorSpace.displayP3, "the fixture must carry a Display P3 profile")
    try #require(p3.alphaInfo != .none && p3.alphaInfo != .noneSkipLast && p3.alphaInfo != .noneSkipFirst, "the fixture must have alpha")
    let ids = try makeBoard("p3.tack", columns: 1, images: ["p3.png"], in: folder)
    let stored = try storedImage(of: "p3.tack", in: folder)

    _ = try export(["p3.tack", "--panel", ids[0], "out/p3.png"], in: folder)
    let exported = try DecodedPNG(folder.path("out/p3.png"))
    try #require(exported.size == [8, 4])
    #expect(exported.colorSpace == CGColorSpace.sRGB as String)
    #expect(exported[0, 0] == .canvas)
    let image = try openImage(atPath: stored, size: try #require(PixelSize(width: 8, height: 4))).get()
    var flattened = [UInt8](repeating: 0, count: 8 * 4 * 4)
    flattened.withUnsafeMutableBytes { flattenOntoCanvas(image, into: $0) }
    #expect(exported.bytes == flattened)
    // A half-transparent Display P3 red, converted and flattened, is neither sRGB red nor the canvas.
    #expect(exported[6, 0] != .red && exported[6, 0] != .canvas)

    try writePixels(folder.path("halves.png"), width: 10, height: 10) { _, y in y < 5 ? .red : .blue }
    let halvesIDs = try makeBoard("halves.tack", columns: 1, images: ["halves.png"], in: folder)
    _ = try export(["halves.tack", "--panel", halvesIDs[0], "out/halves.png"], in: folder)
    let halves = try DecodedPNG(folder.path("out/halves.png"))
    try #require(halves.size == [10, 10])
    #expect(halves[5, 2] == .red)
    #expect(halves[5, 7] == .blue)
    // The image sits under its 48 px label band.
    _ = try export(["halves.tack", "--width", "10", "out/halves-board.png"], in: folder)
    let board = try DecodedPNG(folder.path("out/halves-board.png"))
    try #require(board.size == [10, 58])
    #expect(board[5, 50] == .red)
    #expect(board[5, 55] == .blue)
}

@Test("A label is drawn inside its own band and nowhere else, cut short when too long; a band with no label, or too narrow for an ellipsis, stays the canvas colour")
func exportDrawsLabels() throws {
    let folder = try TemporaryFolder()
    try FileManager.default.createDirectory(atPath: folder.path("out"), withIntermediateDirectories: false)
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    try writePixels(folder.path("blue.png"), width: 100, height: 60) { _, _ in .blue }
    try makeBoard("plain.tack", columns: 2, images: ["red.png", "blue.png"], in: folder)
    let longLabel = String(repeating: "A label far too long for its panel ", count: 8)
    try makeBoard("long.tack", columns: 2, images: ["red.png=\(longLabel)", "blue.png"], in: folder)

    _ = try export(["plain.tack", "--width", "280", "out/plain.png"], in: folder)
    let plain = try DecodedPNG(folder.path("out/plain.png"))
    try #require(plain.size == [280, 108])
    #expect(plain.pixels(x: 0, y: 0, width: 100, height: 48) == Array(repeating: .canvas, count: 4800))
    #expect(plain.pixels(x: 180, y: 0, width: 100, height: 48) == Array(repeating: .canvas, count: 4800))

    _ = try export(["long.tack", "--width", "280", "out/long.png"], in: folder)
    let long = try DecodedPNG(folder.path("out/long.png"))
    try #require(long.size == plain.size)
    #expect(long.pixels(x: 0, y: 0, width: 100, height: 48).contains { $0 != .canvas }, "the label drew nothing in its band")
    var outside: [String] = []
    for y in 0..<long.height {
        for x in 0..<long.width where !(x < 100 && y < 48) && long[x, y] != plain[x, y] {
            outside.append("(\(x), \(y))")
        }
    }
    #expect(outside.isEmpty, "the label drew outside its band at \(outside.prefix(5))")

    try writePixels(folder.path("thin.png"), width: 1, height: 10) { _, _ in .red }
    try makeBoard("thin.tack", columns: 1, images: ["thin.png=Hello"], in: folder)
    _ = try export(["thin.tack", "--width", "1", "out/thin.png"], in: folder)
    let thin = try DecodedPNG(folder.path("out/thin.png"))
    try #require(thin.size == [1, 58])
    #expect(thin.pixels(x: 0, y: 0, width: 1, height: 48) == Array(repeating: .canvas, count: 48))
}

@Test("A confirmed export replaces one regular file and leaves a reader of the old file on its original bytes")
func exportReplacesConfirmedFile() throws {
    let folder = try TemporaryFolder()
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    try makeBoard("b.tack", columns: 1, images: ["red.png"], in: folder)
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let output = folder.url.appending(path: "out.png")
    try writePixels(output.filePath, width: 10, height: 10) { _, _ in .blue }
    let old = try Data(contentsOf: output)
    let reader = try FileHandle(forReadingFrom: output)
    defer { try? reader.close() }
    let choice = try #require(PNGReplacement(at: output))
    let selection = ExportSelection.board(width: ExportWidth(100)!)
    let taken = TackError.outputExists(output: output.filePath)
    #expect(throws: taken) { try board.export(selection, drawingMarks: true, to: output) }
    _ = try board.export(selection, drawingMarks: true, to: output, replacing: choice)
    #expect(try reader.readToEnd() == old)
    let png = try DecodedPNG(output.filePath)
    #expect(png[50, 78] == .red)
    let bytes = try Data(contentsOf: output)
    #expect(throws: taken) { try board.export(selection, drawingMarks: true, to: output, replacing: choice) }
    #expect(try Data(contentsOf: output) == bytes)

    let other = folder.url.appending(path: "other.png")
    let current = try #require(PNGReplacement(at: output))
    try FileManager.default.moveItem(at: output, to: other)
    try #require(symlink("other.png", output.filePath) == 0)
    #expect(PNGReplacement(at: output) == nil)
    #expect(throws: taken) { try board.export(selection, drawingMarks: true, to: output, replacing: current) }
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: output.filePath) == "other.png")
    try FileManager.default.removeItem(at: output)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
    #expect(PNGReplacement(at: output) == nil)
    #expect(throws: taken) { try board.export(selection, drawingMarks: true, to: output, replacing: current) }
    #expect(try listing(output.filePath) == [])
    #expect(try Data(contentsOf: other) == bytes)
}

@Test("A board missing at the last check leaves the previous PNG and no temporary file")
func exportKeepsFileWhenBoardDisappears() throws {
    let folder = try TemporaryFolder()
    let output = folder.url.appending(path: "out.png")
    try writePixels(output.filePath, width: 10, height: 10) { _, _ in .blue }
    let old = try Data(contentsOf: output)
    let choice = try #require(PNGReplacement(at: output))
    let input = folder.url.appending(path: "red.png")
    try writePixels(input.filePath, width: 10, height: 10) { _, _ in .red }
    let source = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let board = folder.url.appending(path: "b.tack", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: board, withIntermediateDirectories: false)
    var info = stat()
    try #require(stat(board.filePath, &info) == 0)
    let id = FileID(info)
    try FileManager.default.removeItem(at: board)
    #expect(throws: TackError.boardNotFound(path: board.filePath)) {
        try withOutputFolder(output) { destination throws(TackError) in
            try destination.publish(image, board: id, path: board.filePath, replacing: choice)
        }
    }
    #expect(try Data(contentsOf: output) == old)
    #expect(try listing(folder.url.filePath) == ["out.png", "red.png"])
}

@Test("export writes only outside the board, never over an existing entry, and when two exports race for one output exactly one writes it")
func exportPublishesOutsideTheBoard() throws {
    let folder = try TemporaryFolder()
    let out = folder.path("out")
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: false)
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    let ids = try makeBoard("b.tack", columns: 1, images: ["red.png"], in: folder)
    try #require(FileManager.default.fileExists(atPath: folder.path("b.tack/thumbnails/v1")))
    try #require(symlink("b.tack/images", folder.path("imgs")) == 0)
    let board = folder.path("b.tack")
    let modes = [["--width", "100"], ["--panel", ids[0]]]

    for output in ["b.tack/out.png", "b.tack/images/out.png", "b.tack/thumbnails/v1/out.png", "imgs/out.png"] {
        for mode in modes {
            try expectRefusal(
                ["b.tack"] + mode + [output], "output-in-board",
                "\(folder.path(output)) is inside the board at \(board); export writes outside the board",
                unchanged: [board, out], in: folder)
        }
    }
    // Beside the board, in a folder whose name starts with the board's.
    try FileManager.default.createDirectory(atPath: folder.path("b.tack-copy"), withIntermediateDirectories: false)
    let beside = try export(["b.tack", "--width", "100", "b.tack-copy/out.png"], in: folder)
    #expect(beside.output == folder.path("b.tack-copy/out.png"))
    #expect(try listing(folder.path("b.tack-copy")) == ["out.png"])
    let besidePNG = try DecodedPNG(folder.path("b.tack-copy/out.png"))
    #expect(besidePNG.size == [100, 108])
    #expect(besidePNG.colorSpace == CGColorSpace.sRGB as String)

    try Data("not mine".utf8).write(to: URL(fileURLWithPath: folder.path("out/file.png")))
    try FileManager.default.createDirectory(atPath: folder.path("out/folder.png"), withIntermediateDirectories: false)
    try #require(symlink("nowhere.png", folder.path("out/dangling.png")) == 0)
    for output in ["out/file.png", "out/folder.png", "out/dangling.png"] {
        for mode in modes {
            try expectRefusal(
                ["b.tack"] + mode + [output], "output-exists", "\(folder.path(output)) already exists",
                unchanged: [board, out], in: folder)
        }
    }
    try expectRefusal(
        ["b.tack", "--width", "100", "out/missing/out.png"], "io",
        "open \(folder.path("out/missing")): No such file or directory", unchanged: [board, out], in: folder)

    let racers = try (0..<2).map { _ in try startTack(["export", "b.tack", "--width", "100", "out/race.png"], in: folder) }
    let results = try racers.map { try $0.finish() }
    #expect(results.map(\.status).sorted() == [0, 1])
    #expect(results.filter { $0.status == 1 } == [
        CommandResult(status: 1, stdout: "", stderr: errorLine("output-exists", "\(folder.path("out/race.png")) already exists"))
    ])
    let winner = try #require(results.first { $0.status == 0 })
    let won = try expectSuccess(winner)
    #expect(won == ExportOutput(board: board, height: 108, output: folder.path("out/race.png"), revision: 1, width: 100))
    let race = try DecodedPNG(folder.path("out/race.png"))
    try #require(race.size == [100, 108])
    #expect(race.colorSpace == CGColorSpace.sRGB as String)
    #expect(race[50, 78] == .red)
    #expect(try listing(out) == ["dangling.png", "file.png", "folder.png", "race.png"])
}

/// Makes b.tack holding one 100 x 60 image in a round whose columns board.json gives as the largest
/// 64-bit integer.
private func makeBoardWithTheMostColumns(in folder: TemporaryFolder) throws {
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    try makeBoard("b.tack", columns: 1, images: ["red.png"], in: folder)
    let file = folder.path("b.tack/board.json")
    var stored = try StoredBoard(file)
    var rounds = try #require(stored.sheet["rounds"] as? [[String: Any]])
    rounds[0]["columns"] = Int.max
    stored.sheet["rounds"] = rounds
    try stored.json().write(to: URL(fileURLWithPath: file))
}

@Test("list lays out a round whose columns is the largest 64-bit integer as one row")
func listLaysOutTheMostColumns() throws {
    let folder = try TemporaryFolder()
    try makeBoardWithTheMostColumns(in: folder)
    let listed = try tack("list", "b.tack", in: folder)
    try #require(listed.status == 0, "\(listed.stderr)")
    let board = try listed.output(ListOutput.self)
    #expect(board.bounds == ListOutput.Rect(x: 0, y: 0, width: 100, height: 108))
    #expect(board.rounds.map(\.columns) == [Int.max])
    let panel = try #require(board.rounds.first?.panels.first)
    #expect(panel.row == 0)
    #expect(panel.column == 0)
    #expect(panel.imageFrame == ListOutput.Rect(x: 0, y: 48, width: 100, height: 60))
}

@Test("export draws a round whose columns is the largest 64-bit integer as one row")
func exportLaysOutTheMostColumns() throws {
    let folder = try TemporaryFolder()
    try makeBoardWithTheMostColumns(in: folder)
    try FileManager.default.createDirectory(atPath: folder.path("out"), withIntermediateDirectories: false)
    let receipt = try export(["b.tack", "--width", "100", "out/out.png"], in: folder)
    #expect(receipt.size == [100, 108])
    #expect(try listing(folder.path("out")) == ["out.png"])
    let exported = try DecodedPNG(folder.path("out/out.png"))
    try #require(exported.size == [100, 108])
    #expect(exported[50, 78] == .red)
}


/// Makes b.tack in `folder` holding two unlabelled 100 x 60 images as one round of two columns, red then
/// blue, and the folder out/. Gives their panel ids. The red image starts at (0, 48) and the blue one at
/// (180, 48), in bounds of 280 x 108.
private func makePair(in folder: TemporaryFolder) throws -> (red: String, blue: String) {
    try FileManager.default.createDirectory(atPath: folder.path("out"), withIntermediateDirectories: false)
    try writePixels(folder.path("red.png"), width: 100, height: 60) { _, _ in .red }
    try writePixels(folder.path("blue.png"), width: 100, height: 60) { _, _ in .blue }
    let ids = try makeBoard("b.tack", columns: 2, images: ["red.png", "blue.png"], in: folder)
    try #require(try listedBounds("b.tack", in: folder) == [280, 108])
    return (ids[0], ids[1])
}

/// Creates `records` on b.tack in `folder`, in order and each with an id of its own, in one batch made
/// against revision 1, and expects the board to reach revision 2. Gives the ids in order.
@discardableResult
private func markBoard(_ records: [[String: Any]], in folder: TemporaryFolder) throws -> [String] {
    let ids = records.map { _ in "m-" + UUID().uuidString.lowercased() }
    let ops = zip(records, ids).map { record, id in
        record.merging(["op": "create", "id": id]) { _, op in op }
    }
    try JSONSerialization.data(withJSONObject: ["revision": 1, "ops": ops]).write(to: URL(fileURLWithPath: folder.path("batch.json")))
    let marked = try tack("mark", "b.tack", "batch.json", in: folder)
    try #require(marked.status == 0, "\(marked.stderr)")
    let receipt = try #require(try JSONSerialization.jsonObject(with: Data(marked.stdout.utf8)) as? [String: Any])
    try #require(receipt["revision"] as? Int == 2)
    return ids
}

/// Exports b.tack in `folder` with `options` to `output`, a path in out/ that nothing has, and expects it to
/// succeed with a receipt that gives `size` and `revision`. Gives the PNG, which must be `size` and sRGB.
private func exportPNG(
    _ options: [String], to output: String, size: [Int], revision: UInt64 = 2, in folder: TemporaryFolder,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> DecodedPNG {
    let receipt = try export(["b.tack"] + options + [output], in: folder, sourceLocation: sourceLocation)
    #expect(
        receipt == ExportOutput(
            board: folder.path("b.tack"), height: size[1], output: folder.path(output), revision: revision, width: size[0]),
        sourceLocation: sourceLocation)
    let png = try DecodedPNG(folder.path(output))
    try #require(png.size == size, sourceLocation: sourceLocation)
    #expect(png.colorSpace == CGColorSpace.sRGB as String, sourceLocation: sourceLocation)
    return png
}

@Test("A mark on a panel lands on the panel's image in both forms: scaled with the board in a whole-board export, at the image's own size in a panel export")
func exportScalesPanelRect() throws {
    let folder = try TemporaryFolder()
    let (_, blue) = try makePair(in: folder)
    try markBoard([["type": "rect", "on": blue, "from": [10, 16], "to": [90, 44], "width": 16, "color": "#00ff00"]], in: folder)

    // At 2 px per scene pixel the rect's top edge, 48 + 16 down the board, lies at y 128, and its
    // 32 px stroke spans y 112 to 144.
    let double = try exportPNG(["--width", "560"], to: "out/double.png", size: [560, 216], in: folder)
    #expect(double[460, 128] == .green)
    #expect(double[460, 140] == .green)
    #expect(double[460, 150] == .blue)

    let native = try exportPNG(["--panel", blue], to: "out/native.png", size: [100, 60], in: folder)
    #expect(native[50, 16] == .green)
    #expect(native[50, 30] == .blue)
}

@Test("A mark on a panel is clipped to the panel's image: the part of its stroke past the image's edge leaves the gap the canvas colour")
func exportClipsPanelInk() throws {
    let folder = try TemporaryFolder()
    let (_, blue) = try makePair(in: folder)
    // Along the image's left edge, 24 wide: uncut, it would run from x 168 to 192 on the board.
    try markBoard([["type": "line", "on": blue, "from": [0, 5], "to": [0, 55], "width": 24, "color": "#00ff00"]], in: folder)

    let board = try exportPNG(["--width", "280"], to: "out/board.png", size: [280, 108], in: folder)
    #expect(board[185, 78] == .green)
    #expect(board[175, 78] == .canvas)
    #expect(board[200, 78] == .blue)
}

@Test("Marks are drawn in layer order across the board and the panels: a later mark covers an earlier one wherever they cross, whichever space each is in")
func exportKeepsGlobalOrder() throws {
    let folder = try TemporaryFolder()
    let (_, blue) = try makePair(in: folder)
    // The pen runs through the left label band, across the gap and down over the blue image. The red
    // line on the blue image crosses it at x 230, and the last board line crosses the red one at x 255.
    try markBoard([
        ["type": "pen", "on": "board", "points": [[20, 24], [230, 24], [230, 100]], "width": 16, "color": "#00ff00"],
        ["type": "line", "on": blue, "from": [10, 30], "to": [90, 30], "width": 16, "color": "#ff0000"],
        ["type": "line", "on": "board", "from": [255, 50], "to": [255, 100], "width": 12, "color": "#00ff00"],
    ], in: folder)

    let board = try exportPNG(["--width", "280"], to: "out/board.png", size: [280, 108], in: folder)
    #expect(board[140, 24] == .green)
    #expect(board[230, 60] == .green)
    #expect(board[230, 78] == .red)
    #expect(board[255, 78] == .green)
}

@Test("A panel export crops the board's marks that cross its image into it, as they lie over the image in a whole-board export")
func exportCropsBoardInk() throws {
    let folder = try TemporaryFolder()
    let (_, blue) = try makePair(in: folder)
    // From the gap onto the blue image, whose top-left corner is board point (180, 48): in the image's
    // own pixels the line runs from (-30, 30) to (30, 30).
    try markBoard([["type": "line", "on": "board", "from": [150, 78], "to": [210, 78], "width": 16, "color": "#00ff00"]], in: folder)

    let native = try exportPNG(["--panel", blue], to: "out/native.png", size: [100, 60], in: folder)
    #expect(native[10, 30] == .green)
    #expect(native[50, 30] == .blue)
}

@Test("A circle mark is the ellipse that fills the box its two corners make, in whichever order they come")
func exportUsesEllipseBounds() throws {
    let folder = try TemporaryFolder()
    let (_, blue) = try makePair(in: folder)
    // Corners given bottom-right first: the ellipse is centred at (50, 30) with radii 40 and 20.
    try markBoard([["type": "circle", "on": blue, "from": [90, 50], "to": [10, 10], "width": 10, "color": "#00ff00"]], in: folder)

    let native = try exportPNG(["--panel", blue], to: "out/native.png", size: [100, 60], in: folder)
    #expect(native[50, 10] == .green)
    #expect(native[90, 30] == .green)
    #expect(native[50, 30] == .blue)
    #expect(native[10, 10] == .blue)
}

@Test("An arrow mark carries its head at its to end: a filled head four widths long and two across its base, and a shaft that stops at the head's base")
func exportPointsArrowAtTo() throws {
    let folder = try TemporaryFolder()
    _ = try makePair(in: folder)
    // Through the label bands and the gap: the head is 64 long, from x 116 to its tip at 180, and 32
    // across its base; the shaft is 16 wide.
    try markBoard([["type": "arrow", "on": "board", "from": [20, 24], "to": [180, 24], "width": 16, "color": "#00ff00"]], in: folder)

    let board = try exportPNG(["--width", "280"], to: "out/board.png", size: [280, 108], in: folder)
    #expect(board[122, 36] == .green)
    #expect(board[78, 36] == .canvas)
}

@Test("A note mark fills a box whose top-left corner is its at, as wide as its width and as tall as its padding and lines, a CR LF ending a line as an LF does, scaled with the board")
func exportPlacesNotes() throws {
    let folder = try TemporaryFolder()
    _ = try makePair(in: folder)
    // In the gap: padding min(10 / 2, 60 / 4) = 5 on each side and one 14 px line make a box 60 x 24
    // from (110, 8). Below it, "A" and the empty line after its CR LF make a box 60 x 38 from (110, 50).
    // Each sample lies in padding, in the empty line or outside the box, away from the glyphs.
    try markBoard([
        ["type": "note", "on": "board", "at": [110, 8], "text": "A", "size": 10, "width": 60],
        ["type": "note", "on": "board", "at": [110, 50], "text": "A\r\n", "size": 10, "width": 60],
    ], in: folder)

    let board = try exportPNG(["--width", "280"], to: "out/board.png", size: [280, 108], in: folder)
    #expect(board[165, 12] == .yellow)
    #expect(board[175, 12] == .canvas)
    #expect(board[140, 80] == .yellow)
    #expect(board[140, 92] == .canvas)

    let double = try exportPNG(["--width", "560"], to: "out/double.png", size: [560, 216], in: folder)
    #expect(double[330, 24] == .yellow)
    #expect(double[350, 24] == .canvas)
    #expect(double[280, 160] == .yellow)
    #expect(double[280, 184] == .canvas)
}

@Test("--no-marks, in either form, draws the board at the marked revision as it was before its marks")
func exportWithoutMarksMatchesBase() throws {
    let folder = try TemporaryFolder()
    let (_, blue) = try makePair(in: folder)
    let baseBoard = try exportPNG(["--width", "280"], to: "out/base-board.png", size: [280, 108], revision: 1, in: folder)
    let baseNative = try exportPNG(["--panel", blue], to: "out/base-native.png", size: [100, 60], revision: 1, in: folder)
    try markBoard([
        ["type": "rect", "on": blue, "from": [10, 16], "to": [90, 44], "width": 16, "color": "#00ff00"],
        ["type": "line", "on": "board", "from": [150, 78], "to": [210, 78], "width": 16, "color": "#00ff00"],
    ], in: folder)

    let board = try exportPNG(["--width", "280", "--no-marks"], to: "out/board.png", size: [280, 108], in: folder)
    #expect(board.bytes == baseBoard.bytes)
    #expect(board[185, 78] == .blue)
    #expect(board[175, 78] == .canvas)

    let native = try exportPNG(["--no-marks", "--panel", blue], to: "out/native.png", size: [100, 60], in: folder)
    #expect(native.bytes == baseNative.bytes)
    #expect(native[50, 16] == .blue)
    #expect(native[50, 30] == .blue)
    #expect(native[10, 30] == .blue)

    let marked = try exportPNG(["--panel", blue], to: "out/marked.png", size: [100, 60], in: folder)
    #expect(marked[50, 16] == .green)
    #expect(marked[10, 30] == .green)
}

@Test(
    "export refuses, writing nothing, a mark that comes to more than 4194304 px at its scale, naming the mark and the value; --no-marks still draws the board",
    arguments: zip([1e308, 2_097_153], ["1e+308", "2097153"]))
func exportRefusesMarksTooLargeToDraw(width: Double, shown: String) throws {
    let folder = try TemporaryFolder()
    _ = try makePair(in: folder)
    // mark takes any positive finite width. At 2 px per scene pixel, 1e308 comes to more than any Double,
    // and 2097153 to 4194306 px, 2 px past the limit.
    let ids = try markBoard([["type": "line", "on": "board", "from": [10, 24], "to": [100, 24], "width": width, "color": "#00ff00"]], in: folder)

    try expectRefusal(
        ["b.tack", "--width", "560", "out/wide.png"], "export-render",
        "mark \(ids[0]) is too large to draw at this size: its width \(shown) comes to more than 4194304 px",
        unchanged: [folder.path("b.tack"), folder.path("out")], in: folder)
    _ = try exportPNG(["--width", "560", "--no-marks"], to: "out/clean.png", size: [560, 216], in: folder)
}

/// Appends `lines`, line records without an id, a type or a colour, to the marks board.json of b.tack in
/// `folder` holds, each green and with an id of its own, so that none passes the checks mark makes.
private func storeLines(_ lines: [[String: Any]], in folder: TemporaryFolder) throws {
    let file = folder.path("b.tack/board.json")
    var stored = try StoredBoard(file)
    var marks = try #require(stored.sheet["marks"] as? [[String: Any]])
    marks += lines.map { line in
        line.merging(["id": "m-" + UUID().uuidString.lowercased(), "type": "line", "color": "#00ff00"]) { value, _ in value }
    }
    stored.sheet["marks"] = marks
    try stored.json().write(to: URL(fileURLWithPath: file))
}

@Test("A line on the board keeps its place, and a PNG of the board its size, when the only picture under it is taken off: the board takes marks up to where it reached, also read again, and is as small as its pictures once the line is gone")
func inkKeepsItsBoardWithoutPictures() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    let line = "m-00000000-0000-4000-8000-000000000001"
    func batch(_ name: String, _ revision: Int, _ op: String) throws {
        try Data(#"{"revision": \#(revision), "ops": [\#(op)]}"#.utf8).write(to: folder.url.appending(path: name))
    }
    try batch("line.json", 1, #"{"op": "create", "id": "\#(line)", "on": "board", "type": "line", "from": [1, 1], "to": [190, 140]}"#)
    for arguments in [["new", "b.tack"], ["add", "b.tack", "a.png"], ["mark", "b.tack", "line.json"]] {
        try #require(try tack(arguments, in: folder).status == 0)
    }
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let sheet = try board.read().sheets[0]
    _ = try board.make(.taking(try #require(SheetPieces([sheet.rounds[0].panels[0].id], of: sheet))))

    let left = try BoardFolder.open(at: folder.url.appending(path: "b.tack")).read().sheets[0]
    #expect(left.rounds.isEmpty && left.marks == sheet.marks && left.minimumSize == SheetSize(width: 200, height: 148))
    try #require(try tack("export", "b.tack", "--width", "200", "ink.png", in: folder).status == 0)
    let png = try #require(CGImageSourceCreateWithURL(folder.url.appending(path: "ink.png") as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    #expect(png.width == 200 && png.height == 148)

    try batch("dot.json", 3, #"{"op": "create", "on": "board", "type": "rect", "from": [180, 130], "to": [190, 140]}"#)
    try #require(try tack("mark", "b.tack", "dot.json", in: folder).status == 0)
    let ids = try board.read().sheets[0].marks.map { #"{"op": "delete", "id": "\#($0.id)"}"# }
    try batch("clear.json", 4, ids.joined(separator: ", "))
    try #require(try tack("mark", "b.tack", "clear.json", in: folder).status == 0)
    #expect(try board.read().sheets[0].minimumSize == .zero)
}

@Test("A sheet with ink alone is exported at the size it keeps, up to the largest there is, with a height worked out exactly: a square stays one, asked for at a width or at most at it")
func exportOfTheLargestSheetIsSquare() throws {
    let folder = try TemporaryFolder()
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try storeLines([["from": [1, 1], "to": [9_007_199_254_740_990, 9_007_199_254_740_990], "width": 10]], in: folder)
    let file = folder.path("b.tack/board.json")
    var stored = try StoredBoard(file)
    stored.sheet["minimumSize"] = [9_007_199_254_740_991, 9_007_199_254_740_991]
    try stored.json().write(to: URL(filePath: file))
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let width = try #require(ExportWidth(1024))
    for (name, selection) in [("at.png", ExportSelection.board(width: width)), ("upTo.png", .boardUpTo(width: width))] {
        let receipt = try board.export(selection, drawingMarks: true, to: folder.url.appending(path: name))
        #expect(receipt.width == 1024 && receipt.height == 1024)
    }
}

@Test("A mark whose points grown by its width miss the output draws nothing and does not refuse the export, however far past 4194304 px it lies, and a stroke from outside an image still draws in it: both forms match the board without the far marks")
func exportLeavesOutMarksThatMissTheOutput() throws {
    let folder = try TemporaryFolder()
    let (red, blue) = try makePair(in: folder)
    // Four board lines 16 px wide, each with both points 4 px outside an output and its stroke, 8 px to each
    // side, reaching 4 px into it, so the export draws it: in the label band above the red image, in the gap
    // right of it, in the gap left of the blue image, and below the board, where only a stored point can lie.
    try markBoard([
        ["type": "rect", "on": red, "from": [10, 16], "to": [90, 44], "width": 16, "color": "#00ff00"],
        ["type": "line", "on": "board", "from": [20, 44], "to": [80, 44], "width": 16, "color": "#00ff00"],
        ["type": "line", "on": "board", "from": [104, 60], "to": [104, 96], "width": 16, "color": "#00ff00"],
        ["type": "line", "on": "board", "from": [176, 60], "to": [176, 96], "width": 16, "color": "#00ff00"],
    ], in: folder)
    try storeLines([["from": [20, 112], "to": [80, 112], "width": 16]], in: folder)
    let baseBoard = try exportPNG(["--width", "280"], to: "out/base-board.png", size: [280, 108], in: folder)
    let baseRed = try exportPNG(["--panel", red], to: "out/base-red.png", size: [100, 60], in: folder)
    let baseBlue = try exportPNG(["--panel", blue], to: "out/base-blue.png", size: [100, 60], in: folder)
    #expect(baseRed[50, 16] == .green)
    // Inside each output's top, right, left and bottom edge, in that order; the rect ends at x = 98.
    #expect(baseRed[50, 2] == .green)
    #expect(baseBoard[50, 50] == .green)
    #expect(baseRed[99, 30] == .green)
    #expect(baseBoard[99, 78] == .green)
    #expect(baseBlue[1, 30] == .green)
    #expect(baseBoard[181, 78] == .green)
    #expect(baseRed[50, 58] == .green)
    #expect(baseBoard[50, 106] == .green)

    // One line far above the board and one far to its right, each more than 4194304 px from every output's
    // corner.
    try storeLines([
        ["from": [10, -5_000_000_000], "to": [20, -5_000_000_000], "width": 10],
        ["from": [5_000_000, 24], "to": [5_000_000, 60], "width": 10],
    ], in: folder)

    let board = try exportPNG(["--width", "280"], to: "out/board.png", size: [280, 108], in: folder)
    #expect(board.bytes == baseBoard.bytes)
    let redPanel = try exportPNG(["--panel", red], to: "out/red.png", size: [100, 60], in: folder)
    #expect(redPanel.bytes == baseRed.bytes)
    let bluePanel = try exportPNG(["--panel", blue], to: "out/blue.png", size: [100, 60], in: folder)
    #expect(bluePanel.bytes == baseBlue.bytes)
}

@Test("A stored note crossing its panel edge still lists and exports clipped without a board rewrite")
func storedOverflowingNoteStillExports() throws {
    let folder = try TemporaryFolder()
    let (red, _) = try makePair(in: folder)
    let file = folder.path("b.tack/board.json")
    var stored = try StoredBoard(file)
    let note: [String: Any] = [
        "id": "m-00000000-0000-4000-8000-000000000001", "on": red, "type": "note",
        "at": [90, 50], "text": "A", "width": 60, "size": 10, "color": "#1a1a1a", "fill": "#ffe27a",
    ]
    stored.sheet["marks"] = [note]
    let before = try stored.json()
    try before.write(to: URL(fileURLWithPath: file))
    let listed = try tack("list", "b.tack", in: folder)
    try #require(listed.status == 0, "\(listed.stderr)")
    let output = try #require(try JSONSerialization.jsonObject(with: Data(listed.stdout.utf8)) as? NSDictionary)
    #expect(output["marks"] as? NSArray == [note] as NSArray)
    let crop = try exportPNG(["--panel", red], to: "out/crop.png", size: [100, 60], revision: 1, in: folder)
    #expect(crop[89, 52] == .red)
    #expect(crop[99, 52] == .yellow)
    let board = try exportPNG(["--width", "280"], to: "out/board.png", size: [280, 108], revision: 1, in: folder)
    #expect(board[99, 100] == .yellow)
    #expect(board[101, 100] == .canvas)
    #expect(try fileBytes(file) == before)
}

@Test("A red line on the second of two white pictures that goes onto the background is red at (20,20) of that picture as before, until the pictures change places: then it is no longer on it. One left on the picture goes along")
func retargetedLineStaysOnTheSheet() throws {
    let folder = try TemporaryFolder()
    try writePixels(folder.path("a.png"), width: 200, height: 100) { _, _ in RGBA(255, 255, 255) }
    for arguments in [["new", "b.tack"], ["add", "b.tack", "-c", "2", "a.png=A", "a.png=B"], ["add", "b.tack", "--new-sheet", "Y", "-c", "2", "a.png=A", "a.png=B"]] {
        try #require(try tack(arguments, in: folder).status == 0)
    }
    let board = URL(filePath: folder.path("b.tack"))
    func onDisk() throws -> Board { try BoardFolder.open(at: board).read() }
    func run(_ command: String, on sheet: String, _ op: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: ["revision": try onDisk().revision.value, "ops": [op]] as [String: Any])
            .write(to: folder.url.appending(path: "batch.json"))
        let result = try tack(command, "b.tack", "--sheet", sheet, "batch.json", in: folder)
        try #require(result.status == 0, "\(result.stderr)")
    }
    let second = try onDisk().sheets.map { $0.rounds[0].panels[1].id }
    var exports = 0
    func pixels() throws -> [RGBA] {
        try second.enumerated().map { index, picture in
            exports += 1
            let name = "out-\(exports).png"
            _ = try export(["b.tack", "--sheet", ["Sheet 1", "Y"][index], "--panel", picture.rawValue, name], in: folder)
            return try DecodedPNG(folder.path(name))[20, 20]
        }
    }
    for (sheet, picture) in zip(["Sheet 1", "Y"], second) {
        try run("mark", on: sheet, [
            "op": "create", "type": "line", "on": picture.rawValue, "from": [10, 20], "to": [30, 20], "width": 4, "color": "#ff0000",
        ])
    }
    #expect(try pixels() == [.red, .red])

    var (status, selection, drawing) = (BoardStatus(), BoardSelection(), StrokeDrawing())
    _ = status.apply(.success(try readSnapshot(board.filePath)))
    drawing.read(status.shownSheet, of: status.shown, isInDoubt: false, selection: &selection)
    let isTyped = drawing.edit(try #require(status.shownSheet?.marks.first).id)
    #expect(isTyped)
    try drawing.retarget(to: nil)
    guard case .write(let change, let identity) = drawing.apply(), case .write(let edit) = BoardEditing().mark(change, in: identity),
          case .success = EditWrite(edit, on: board, in: WindowID()).perform().outcome else {
        Issue.record("the line was not written")
        return
    }
    #expect(try pixels() == [.red, .red])
    for (index, sheet) in ["Sheet 1", "Y"].enumerated() {
        let round = try onDisk().sheets[index].rounds[0]
        try run("edit", on: sheet, [
            "op": "insert", "panels": [second[index].rawValue], "round": round.id.rawValue, "before": round.panels[0].id.rawValue,
        ])
    }
    #expect(try pixels() == [RGBA(255, 255, 255), .red])
}
