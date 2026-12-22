import TackCore
import TackViewer
import Testing

@Test("A panel needs the smallest of 256, 512 and 1024 px that covers its longest side on screen, and the full image past 1024 or once a reduced size would not be smaller than the image")
func neededLevelCoversTheLongestSideOnScreen() {
    // 922x2054 (longest 2054) at scales 0.04 (82 px on screen), 0.1246 (255.9), 0.1247 (256.1),
    // 0.2493 (512.06), 0.4985 (1023.9), 0.4986 (1024.1), 1 and 32.
    let tall = [0.04, 0.1246, 0.1247, 0.2493, 0.4985, 0.4986, 1, 32].map {
        ImageLevel.needed(imageLongestSide: 2054, onScreen: 2054 * $0)
    }
    #expect(tall == [.thumbnail, .thumbnail, .medium, .large, .large, .full, .full, .full])
    // 1300 wide: 650 px on screen fits 1024, 1040 needs the full 1300.
    #expect(ImageLevel.needed(imageLongestSide: 1300, onScreen: 650) == .large)
    #expect(ImageLevel.needed(imageLongestSide: 1300, onScreen: 1040) == .full)
    // 800 px: 600 on screen passes 512, and 1024 would not be smaller than the image.
    #expect(ImageLevel.needed(imageLongestSide: 800, onScreen: 600) == .full)
    #expect(ImageLevel.needed(imageLongestSide: 800, onScreen: 500) == .medium)
    // 400 px: anything past 256 is the full image. 200 px: the thumbnail is the whole image, at any size.
    #expect(ImageLevel.needed(imageLongestSide: 400, onScreen: 300) == .full)
    #expect(ImageLevel.needed(imageLongestSide: 200, onScreen: 6400) == .thumbnail)
}

@Test("A level's decode size is its longest side, or the image's own when the image is no larger")
func levelDecodeSize() {
    #expect(ImageLevel.allCases.map { $0.longestSide(ofImage: 2054) } == [256, 512, 1024, 2054])
    #expect(ImageLevel.thumbnail.longestSide(ofImage: 200) == 200)
}

@Test("A level's texture keeps the image's shape, its longest side the level's, the other rounded to the nearest pixel")
func levelPixelSize() {
    let tall = PixelSize(width: 922, height: 2054)!
    // 922 x 1024 / 2054 = 459.66; 922 x 256 / 2054 = 114.9.
    #expect(ImageLevel.large.size(ofImage: tall) == PixelSize(width: 460, height: 1024))
    #expect(ImageLevel.thumbnail.size(ofImage: tall) == PixelSize(width: 115, height: 256))
    #expect(ImageLevel.full.size(ofImage: tall) == tall)
    let square = PixelSize(width: 2048, height: 2048)!
    #expect(ImageLevel.medium.size(ofImage: square) == PixelSize(width: 512, height: 512))
    // 200 x 100 is whole in its thumbnail. A 3000 x 2 strip keeps a row at 512 wide.
    #expect(ImageLevel.thumbnail.size(ofImage: PixelSize(width: 200, height: 100)!) == PixelSize(width: 200, height: 100))
    #expect(ImageLevel.medium.size(ofImage: PixelSize(width: 3000, height: 2)!) == PixelSize(width: 512, height: 1))
}
