import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Test("A bad source image refuses the whole add, names the image, and leaves the board unchanged")
func badImageRefusesTheWholeAdd() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("good.png"), width: 8, height: 6)
    #expect(try tack("add", "b.tack", "good.png=Good", in: folder).status == 0)
    let boardBefore = try fileBytes(folder.path("b.tack/board.json"))
    let imagesBefore = try listing(folder.path("b.tack/images"))
    #expect(imagesBefore.count == 1)
    // Without thumbnail files, as a board made before them: a refused add writes none.
    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))

    try Data("just text\n".utf8).write(to: URL(fileURLWithPath: folder.path("notes.png")))
    try writeImage(folder.path("wide.png"), width: 16385, height: 1)
    try writeImage(folder.path("rotated.jpg"), width: 8, height: 6, type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
    let rotated = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: folder.path("rotated.jpg")) as CFURL, nil))
    let rotatedProperties = try #require(CGImageSourceCopyPropertiesAtIndex(rotated, 0, nil) as? [CFString: Any])
    #expect(rotatedProperties[kCGImagePropertyOrientation] as? Int == 6, "the fixture must carry orientation 6")
    try writeImage(folder.path("locked.png"), width: 8, height: 6, shade: 9)
    #expect(chmod(folder.path("locked.png"), 0) == 0)
    try FileManager.default.createDirectory(atPath: folder.path("pictures"), withIntermediateDirectories: false)
    // A folder tack may not search: it cannot even tell whether a path inside it exists.
    try FileManager.default.createDirectory(atPath: folder.path("sealed"), withIntermediateDirectories: false)
    try writeImage(folder.path("sealed/inside.png"), width: 8, height: 6, shade: 10)
    #expect(chmod(folder.path("sealed"), 0) == 0)
    // The first half of a whole PNG and of a whole JPEG, as a file still being written holds.
    for name in ["cut.png", "cut.jpg"] {
        let whole = folder.path("whole-" + name)
        try writeImage(whole, width: 400, height: 300, shade: 11, type: name.hasSuffix("png") ? .png : .jpeg)
        let bytes = try fileBytes(whole)
        try bytes.prefix(bytes.count / 2).write(to: URL(fileURLWithPath: folder.path(name)))
    }

    let refusals: [(argument: String, code: String, message: String)] = [
        ("gone.png", "image-not-found", "no such image file: gone.png"),
        ("notes.png=Notes", "not-an-image", "\(folder.path("notes.png")) is not an image"),
        ("wide.png", "image-too-large", "\(folder.path("wide.png")) is 16385x1 px; each side must be at most 16384 px"),
        ("rotated.jpg", "image-orientation", "\(folder.path("rotated.jpg")) has EXIF orientation 6; only 1 (up) is supported"),
        ("locked.png", "image-unreadable", "cannot read \(folder.path("locked.png")): Permission denied"),
        ("pictures", "not-an-image", "\(folder.path("pictures")) is not an image"),
        ("pictures=Pictures", "not-an-image", "\(folder.path("pictures")) is not an image"),
        ("sealed/inside.png", "image-unreadable", "cannot read \(folder.path("sealed/inside.png")): Permission denied"),
        // The whole argument is tried first, and tack cannot look it up either, so the label stays in the path.
        ("sealed/inside.png=Inside", "image-unreadable", "cannot read \(folder.path("sealed/inside.png=Inside")): Permission denied"),
        ("cut.png", "image-truncated", "\(folder.path("cut.png")) is cut short: it does not end with its format's end marker"),
        ("cut.jpg=Cut", "image-truncated", "\(folder.path("cut.jpg")) is cut short: it does not end with its format's end marker"),
    ]
    for refusal in refusals {
        let result = try tack("add", "b.tack", "good.png", refusal.argument, in: folder)
        #expect(result.status == 1, "\(refusal.argument)")
        #expect(result.stdout == "", "\(refusal.argument)")
        #expect(result.error == ["error": refusal.code, "message": refusal.message])
        #expect(try fileBytes(folder.path("b.tack/board.json")) == boardBefore, "\(refusal.argument)")
        #expect(try listing(folder.path("b.tack/images")) == imagesBefore, "\(refusal.argument)")
        #expect(try listing(folder.path("b.tack")) == ["board.json", "images"], "\(refusal.argument)")
    }
    // The whole PNG and JPEG the cut files came from end with their markers and are added.
    let whole = try tack("add", "b.tack", "whole-cut.png", "whole-cut.jpg", in: folder)
    #expect(whole.status == 0)
    #expect(whole.stderr == "")
    #expect(try listing(folder.path("b.tack/images")).count == imagesBefore.count + 2)
    #expect(chmod(folder.path("sealed"), 0o755) == 0)
}

@Test("With an images folder that cannot be searched, an add reports its first image when that is at fault, and otherwise that it cannot open the images folder; the board is unchanged")
func unsearchableImagesFolderIsReportedAfterTheFirstImage() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 8, height: 6)
    try FileManager.default.createDirectory(atPath: folder.path("pictures"), withIntermediateDirectories: false)
    let images = folder.path("b.tack/images")
    let boardBefore = try fileBytes(folder.path("b.tack/board.json"))
    #expect(chmod(images, 0) == 0)
    defer { chmod(images, 0o755) }
    // The folder itself can still be looked up; a name inside it cannot.
    errno = 0
    try #require(access(folder.path("b.tack/images/any"), F_OK) == -1 && errno == EACCES, "images/ must refuse a search")

    let notAnImage = #"{"error":"not-an-image","message":"\#(folder.path("pictures")) is not an image"}"# + "\n"
    let cannotOpen = #"{"error":"io","message":"open \#(images): Permission denied"}"# + "\n"
    #expect(try tack("add", "b.tack", "pictures", in: folder) == CommandResult(status: 1, stdout: "", stderr: notAnImage))
    #expect(try tack("add", "b.tack", "a.png", in: folder) == CommandResult(status: 1, stdout: "", stderr: cannotOpen))
    // Only the first image is checked before the images folder is opened.
    #expect(try tack("add", "b.tack", "a.png", "pictures", in: folder) == CommandResult(status: 1, stdout: "", stderr: cannotOpen))
    #expect(try fileBytes(folder.path("b.tack/board.json")) == boardBefore)
    #expect(chmod(images, 0o755) == 0)
    #expect(try listing(images) == [])
}
