import CoreGraphics
import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

@Test("One read paints two places, and moving the second invalidates a late preview")
func previewFollowsPosition() throws -> Void {
    let board = try CommentedBoard("A")
    try board.run("add", "Review.tack", "A.png=B")
    let id = try board.picture("B")
    func place(_ x: Int, at revision: Int) throws -> Void {
        try #require(try board.edit(at: revision, #"{"op":"place","id":"\#(id)","position":[\#(x),0]}"#).status == 0)
    }
    try place(280, at: 2)
    var previews = SheetPreviews<Int>()
    previews.read(try readSnapshot(board.url.path))
    let request = try #require(previews.next(among: [.initial]))
    let preview = SheetPreview(of: request.rounds, size: CGSize(width: 496, height: 164))
    #expect(preview.toRead.count == 1)
    #expect(preview.places.map(\.frame.minX) == [8, 288])
    #expect(preview.places[1].band.height == 48)
    try place(40, at: 3)
    previews.read(try readSnapshot(board.url.path))
    previews.take(3, for: request)
    #expect(previews.picture(of: .initial) == nil)
    let moved = try #require(previews.next(among: [.initial]))
    let mirror = #"{"op":"transform","id":"\#(id)","flipX":true}"#
    try #require(try board.edit(at: 4, mirror).status == 0)
    previews.read(try readSnapshot(board.url.path))
    previews.take(4, for: moved)
    #expect(previews.picture(of: .initial) == nil)
}

@Test("A turn reuses its half of a 6 by 4 image. Both windows keep charges through completion")
func cropLevelsSurviveSwitches() throws -> Void {
    let size = PixelSize(width: 6, height: 4)!
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let left = try PictureTransform(source: size, crop: .init(x: 0, y: 0, width: 3, height: 4))
    let right = try PictureTransform(source: size, crop: .init(x: 3, y: 0, width: 3, height: 4))
    let panels = [left, right, left.turnedRight()].map {
        Panel(id: .generate(), label: nil, image: image, size: size, transform: $0)
    }
    let rounds = [Round(id: .generate(), columns: ColumnCount(3)!, panels: panels)!]
    let preview = SheetPreview(of: rounds)
    #expect(preview.places.count == 3 && preview.toRead.count == 2)
    #expect(preview.source(of: panels[0]) == .stored(longestSide: 2))
    var details = DetailNeeds(layout: BoardLayout(rounds: rounds))
    let viewport = Viewport(size: ViewSize(width: 400, height: 200), backingScale: 1)
    let camera = Camera(scale: 1, keeping: ScenePoint(x: 0, y: 0), at: DevicePoint(x: 0, y: 0))
    let needs = details.at(camera, in: viewport)
    #expect(Set(needs.compactMap(\.crop)) == [left.crop, right.crop])
    try #require(needs.count == 2)
    #expect(needs.allSatisfy { $0.level == .thumbnail })
    let large = try PictureTransform(source: PixelSize(width: 2000, height: 1000)!,
                                     crop: .init(x: 0, y: 0, width: 800, height: 400), scale: 0.5)
    #expect(ImageLevel.needed(for: large, scale: 0.5) == .thumbnail)
    #expect(ImageLevel.needed(for: large, scale: 1) == .medium)
    #expect(ImageLevel.needed(for: large, scale: 4) == .full)
    var pool = DetailPool<Int, Int, Int>(capacity: 96) { size in
        DetailBytes(texture: size.width * size.height, staging: size.width * size.height)
    }
    let first = pool.open(), second = pool.open()
    let keys = pool.need(needs, owner: first, from: 1).start
    let pending = pool.need(needs, owner: second, from: 1).start
    try #require(keys.count == 2 && pending.count == 2)
    for i in 0..<100 {
        let changes = pool.need([needs[i % 2]], owner: second, from: 1)
        #expect(changes.start.isEmpty)
    }
    for (i, key) in keys.enumerated() {
        let taken = pool.made(key, from: 1, .pixels(i))
        #expect(taken)
    }
    let frame = pool.beginFrame()
    for upload in pool.takeUploads(owner: first, while: { _ in true }) {
        pool.uploaded(upload.key, upload.pixels, in: frame)
    }
    #expect(pool.best(owner: first, image: image, crop: keys[0].crop)?.texture == 0)
    #expect(pool.best(owner: first, image: image, crop: keys[1].crop)?.texture == 1)
    #expect(pool.best(owner: first, image: image) == nil)
    _ = pool.close(first)
    _ = pool.close(second)
    for key in pending { _ = pool.made(key, from: 1, .skipped) }
    #expect(pool.charged == 48)
    pool.completed(frame)
    #expect(pool.charged == 0)
}

@Test("A preview mirrors a picture before it turns it: red left of green ends with green above red")
func previewFacesAsOnTheSheet() throws -> Void {
    let transform = try PictureTransform(source: PixelSize(width: 2, height: 1)!, flipX: true, quarterTurns: 1)
    let native = try #require(canvasContext(data: nil, width: 2, height: 1))
    for (x, color) in [CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)].enumerated() {
        native.setFillColor(color)
        native.fill(CGRect(x: x, y: 0, width: 1, height: 1))
    }
    let output = try #require(canvasContext(data: nil, width: 1, height: 2))
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let place = SheetPreview.Place(image: image, frame: CGRect(x: 0, y: 0, width: 1, height: 2), band: .zero, transform: transform)
    place.draw(native.makeImage(), in: output, height: 2)
    let bytes = try #require(output.data)
    // The top row comes first in memory.
    #expect(Array(UnsafeRawBufferPointer(start: bytes, count: 8)) == [0, 255, 0, 255, 255, 0, 0, 255])
}

@Test("The 1 by 2 display samples no magenta or white outside the crop")
func isolatedCropLevel() throws -> Void {
    let transform = try PictureTransform(source: PixelSize(width: 6, height: 4)!,
                                         crop: .init(x: 1, y: 1, width: 4, height: 2),
                                         flipX: true, quarterTurns: 1, scale: 0.5)
    #expect(transform.displayed == SheetSize(width: 1, height: 2))
    func pixels(_ green: CGFloat) throws -> [UInt8] {
        let context = try #require(canvasContext(data: nil, width: 6, height: 4))
        context.setFillColor(red: 1, green: green, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 6, height: 4))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 1, y: 1, width: 4, height: 2))
        let image = try #require(context.makeImage())
        let level = try #require(CropPixels.level(of: image, crop: transform.crop, longestSide: 2))
        #expect(level.width == 2 && level.height == 1)
        let output = try #require(canvasContext(data: nil, width: 1, height: 2))
        let imageRef = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
        let place = SheetPreview.Place(image: imageRef, frame: CGRect(x: 0, y: 0, width: 1, height: 2),
                                       band: .zero, transform: transform)
        place.draw(level, in: output, height: 2)
        let bytes = try #require(output.data)
        return Array(UnsafeRawBufferPointer(start: bytes, count: 8))
    }
    let magenta = try pixels(0)
    #expect(magenta == [0, 255, 0, 255, 0, 255, 0, 255])
    #expect(try pixels(1) == magenta)
}

@Test("A crop thumbnail rounds 64.5 rows up to 65 in both the decode and the pool charge")
func croppedThumbnailCharge() throws -> Void {
    let size = PixelSize(width: 1200, height: 300)!
    let crop = PictureTransform.Crop(x: 80, y: 20, width: 1024, height: 258)
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "b", count: 64))!, fileExtension: "png")!
    let need = DetailNeed(image: image, size: size, level: .thumbnail, crop: crop)
    let context = try #require(canvasContext(data: nil, width: size.width, height: size.height))
    let original = try #require(context.makeImage())
    let side = need.level.longestSide(ofImage: max(crop.width, crop.height))
    let pixels = try #require(CropPixels.level(of: original, crop: crop, longestSide: side))
    #expect(pixels.width == 256 && pixels.height == 65)
    var pool = DetailPool<Int, Int, Int>(capacity: 66560) { level in
        DetailBytes(texture: 0, staging: level.width * level.height * 4)
    }
    let owner = pool.open()
    let requests = pool.need([need], owner: owner, from: 1)
    #expect(requests.start.count == 1)
    #expect(pool.charged == 66560)
}
