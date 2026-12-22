import CoreGraphics
import ImageIO
import TackCore
import TackViewer
import Testing

@Test("A stored image opens at full size, or reduced so its longest side is the size asked for, keeping its shape; never enlarged, and never turned, as its full size is not")
func storedImageOpensReduced() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("wide.png"), width: 600, height: 300)
    try writeImage(folder.path("tall.png"), width: 922, height: 2054)
    try writeImage(folder.path("small.png"), width: 200, height: 100)
    // A stored file replaced by hand can carry an orientation `tack add` refuses.
    try writeImage(folder.path("rotated.jpg"), width: 80, height: 60, type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
    let full = try openImage(atPath: folder.path("wide.png"), size: PixelSize(width: 600, height: 300)!).get()
    #expect([full.width, full.height] == [600, 300])
    let wide = try openImage(atPath: folder.path("wide.png"), longestSide: 256).get()
    #expect([wide.width, wide.height] == [256, 128])
    // 922 x 256 / 2054 = 114.9.
    let tall = try openImage(atPath: folder.path("tall.png"), longestSide: 256).get()
    #expect([tall.width, tall.height] == [115, 256])
    let small = try openImage(atPath: folder.path("small.png"), longestSide: 256).get()
    #expect([small.width, small.height] == [200, 100])
    let rotatedFull = try openImage(atPath: folder.path("rotated.jpg"), size: PixelSize(width: 80, height: 60)!).get()
    #expect([rotatedFull.width, rotatedFull.height] == [80, 60])
    let rotated = try openImage(atPath: folder.path("rotated.jpg"), longestSide: 40).get()
    #expect([rotated.width, rotated.height] == [40, 30])
}

@Test("A stored image opened at full size whose size is not the one board.json gives it fails, naming both sizes")
func fullImageOfAnotherSizeFails() throws {
    let folder = try TemporaryFolder()
    // A stored file replaced by hand with an image of another size.
    let path = folder.path("replaced.png")
    try writeImage(path, width: 600, height: 300)
    let changed = TackError.imageSizeChanged(path: path, width: 600, height: 300, boardWidth: 512, boardHeight: 512)
    #expect(throws: changed) { try openImage(atPath: path, size: PixelSize(width: 512, height: 512)!).get() }
    #expect(changed.code == "image-size-changed")
    #expect(changed.message == "\(path) is 600x300 px; board.json gives it 512x512 px")
    let same = try openImage(atPath: path, size: PixelSize(width: 600, height: 300)!).get()
    #expect([same.width, same.height] == [600, 300])
}
