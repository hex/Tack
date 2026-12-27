@testable import TackCore
import TackViewer
import Testing

private func quadProjection(_ scale: Double) -> Projection {
    Projection(camera: Camera(scale: scale, offset: DevicePoint(x: 0, y: 0)))
}

private func quadPanel(_ transform: PictureTransform, x: Int? = nil) throws -> Panel {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let position = try x.map { try SheetPosition(x: $0, y: 20, image: transform.displayed, band: 48) }
    return Panel(id: .generate(), label: "A", image: image, size: transform.source, position: position, transform: transform)
}

private func firstQuads(_ panels: [Panel]) throws -> PictureQuads {
    let round = Round(id: .generate(), columns: ColumnCount(panels.count)!, panels: panels)!
    let layout = BoardLayout(rounds: [round])
    let exposure = try #require(layout.exposure[panels[0].id])
    return PictureQuads(layout.placements[0], exposure: exposure)
}

@Test("A cover cuts the upright label and the mirrored, clockwise image at different texture coordinates")
func coveredPictureQuads() throws -> Void {
    let transform = try PictureTransform(source: PixelSize(width: 16, height: 8)!,
                                         crop: .init(x: 4, y: 2, width: 8, height: 4),
                                         flipX: true, quarterTurns: 1, scale: 2)
    let panel = try quadPanel(transform, x: 10)
    let quads = try firstQuads([panel, quadPanel(transform, x: 14)])
    let left = SceneRect(x: 10, y: 68, width: 4, height: 16)
    var placeholders: [SceneRect] = []
    quads.image.forEachRect { placeholders.append($0) }
    #expect(placeholders == [left])
    let band = SceneRect(x: 10, y: 20, width: 4, height: 48)
    #expect(quads.band.rectangles == [band])
    let label = try #require(quads.label(in: band, width: 6))
    #expect(label.rect == band)
    #expect(label.top == SIMD4<Float>(0, 0, 2.0 / 3, 0))
    #expect(label.bottom == SIMD4<Float>(0, 1, 2.0 / 3, 1))

    let native = try #require(quads.imageTexture(.picture(PixelSize(width: 8, height: 4)!), projection: quadProjection(1)))
    #expect(native.sampling == .nearest)
    let piece = native.quad(in: left)
    #expect(piece.top == SIMD4<Float>(1, 1, 1, 0.5))
    #expect(piece.bottom == SIMD4<Float>(0, 1, 0, 0.5))

    // The full thumbnail contains the crop at x=2…6, y=1…3. Inset once, before cutting the image.
    let thumb = try #require(quads.imageTexture(.fullThumbnail(PixelSize(width: 8, height: 4)!), projection: quadProjection(1)))
    #expect(thumb.sampling == .bilinear)
    let fallback = thumb.quad(in: left)
    #expect(fallback.top == SIMD4<Float>(0.6875, 0.625, 0.6875, 0.5))
    #expect(fallback.bottom == SIMD4<Float>(0.3125, 0.625, 0.3125, 0.5))
    // One with a texel for each pixel of the image gives just those of the crop.
    let full = try #require(quads.imageTexture(.fullThumbnail(PixelSize(width: 16, height: 8)!), projection: quadProjection(1)))
    let cut = full.quad(in: left)
    #expect(full.sampling == .nearest && cut.top == SIMD4<Float>(0.75, 0.75, 0.75, 0.5) && cut.bottom == SIMD4<Float>(0.25, 0.75, 0.25, 0.5))
    let small = PixelSize(width: 2, height: 1)!
    #expect(quads.imageTexture(.fullThumbnail(small), projection: quadProjection(1)) == nil)

    // A cover on the left leaves only the last two columns of the six-column label.
    let right = try firstQuads([panel, quadPanel(transform, x: 6)])
    let remaining = try #require(right.band.rectangles.first)
    let tail = try #require(right.label(in: remaining, width: 6))
    #expect(tail.rect == SceneRect(x: 14, y: 20, width: 2, height: 48))
    #expect(tail.top == SIMD4<Float>(2.0 / 3, 0, 1, 0))
    #expect(right.label(in: remaining, width: 4) == nil)

    let hidden = try firstQuads([panel, quadPanel(transform, x: 10)])
    hidden.image.forEachRect { _ in Issue.record("Covered image drew a placeholder") }
    hidden.band.forEachRect { _ in Issue.record("Covered band drew a label") }
}

@Test("A whole picture keeps its unit corners. Nearest needs whole device pixels on both rounded sides")
func pictureQuadSampling() throws -> Void {
    let size = PixelSize(width: 8, height: 4)!
    let plain = try firstQuads([quadPanel(PictureTransform(source: size))])
    let rect = SceneRect(x: 0, y: 48, width: 8, height: 4)
    #expect(plain.image == .whole(rect))
    let texture = try #require(plain.imageTexture(.picture(size), projection: quadProjection(2)))
    #expect(texture.sampling == .nearest)
    let quad = texture.quad(in: rect)
    #expect(quad.top == SIMD4<Float>(0, 0, 1, 0))
    #expect(quad.bottom == SIMD4<Float>(0, 1, 1, 1))
    let reduced = PixelSize(width: 4, height: 2)!
    #expect(plain.imageTexture(.picture(reduced), projection: quadProjection(2))?.sampling == .trilinear)

    // 8 × 4 at 0.625 rounds to 5 × 3. At 4x the ratios are 2.5 and 3, at 8x they are 5 and 6.
    let scaled = try firstQuads([quadPanel(PictureTransform(source: size, scale: 0.625))])
    #expect(scaled.imageTexture(.picture(size), projection: quadProjection(1))?.sampling == .trilinear)
    #expect(scaled.imageTexture(.picture(size), projection: quadProjection(4))?.sampling == .bilinear)
    #expect(scaled.imageTexture(.picture(size), projection: quadProjection(8))?.sampling == .nearest)
}

@Test("All of a cropped picture lies around its crop, also left of the sheet, with the corners of the image where the turn and the mirror have them")
func wholeSourceQuad() throws -> Void {
    let size = PixelSize(width: 6, height: 4)!
    let transform = try PictureTransform(source: size, crop: .init(x: 1, y: 1, width: 4, height: 2), flipX: true, quarterTurns: 1, scale: 2)
    let panel = try quadPanel(transform, x: 10)
    let round = Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel])!
    let sheet = BoardSheet(id: .initial, name: .initial, rounds: [round], marks: [])
    let crop = try #require(CropSession(on: sheet, picture: panel.id))
    #expect(crop.source.frame == SceneRect(x: 8, y: 66, width: 8, height: 12) && crop.kept == SceneRect(x: 10, y: 68, width: 4, height: 8))
    // Two rows of it lie over the label.
    #expect(crop.source.coversLabel)
    let texture = crop.source.imageTexture(size, projection: quadProjection(1))
    #expect(texture.sampling == .nearest)
    let quad = texture.quad(in: crop.source.frame)
    #expect(quad.top == SIMD4<Float>(1, 1, 1, 0) && quad.bottom == SIMD4<Float>(0, 1, 0, 0))
    #expect(crop.source.imageTexture(PixelSize(width: 3, height: 2)!, projection: quadProjection(1)).sampling == .trilinear)

    // Twelve pixels of the sheet need no more than the thumbnail. 1200 need all of an image that is 600 long.
    #expect(crop.source.need(scale: 1) == nil)
    let long = try quadPanel(PictureTransform(source: PixelSize(width: 600, height: 4)!, crop: .init(x: 0, y: 0, width: 5, height: 4), scale: 2))
    let row = Round(id: .generate(), columns: ColumnCount(1)!, panels: [long])!
    let wide = try #require(CropSession(on: BoardSheet(id: .initial, name: .initial, rounds: [row], marks: []), picture: long.id))
    let need = try #require(wide.source.need(scale: 1))
    #expect(need.level == .full && need.crop == nil && need.image == long.image && need.size == long.size)
    #expect(!wide.source.coversLabel)
}
