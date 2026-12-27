import AppKit
import QuartzCore
import TackViewer

/// Draws the icon's tiles as they come in, on a layer of its own over the place they go to.
@MainActor
final class MosaicLiquid: NSObject {
    /// How far a tile on its way gets past the icon, as a fraction of its side. Only from above do they come from further.
    private static let room = 0.14
    private static let roomAbove = 0.32
    /// The most one frame moves on, in seconds: a wait as the window opens skips nothing.
    private static let longestStep = 1.0 / 30

    let layer = CAMetalLayer()
    private let entrance: MosaicEntrance
    private let onEnd: () -> Void
    private let link: CAMetalDisplayLink
    private var icon = CGRect.zero
    private var seconds = 0.0
    /// When the frame before reaches the screen.
    private var before: Double?

    /// Starts at once, and calls `onEnd` when every tile is in its place.
    init(_ entrance: MosaicEntrance, onEnd: @escaping () -> Void) {
        self.entrance = entrance
        self.onEnd = onEnd
        layer.device = GPU.shared.device
        layer.pixelFormat = GPU.overlayPixelFormat
        layer.framebufferOnly = true
        layer.isOpaque = false
        link = CAMetalDisplayLink(metalLayer: layer)
        super.init()
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.delegate = self
        link.add(to: .main, forMode: .common)
    }

    isolated deinit {
        link.invalidate()
    }

    /// Has the tiles go to `icon` in `view`, whose layer holds this one's.
    func place(icon: CGRect, in view: NSView) {
        self.icon = icon
        let frame = CGRect(
            x: icon.minX - Self.room * icon.width, y: icon.minY - Self.roomAbove * icon.height,
            width: (1 + 2 * Self.room) * icon.width, height: (1 + Self.roomAbove + Self.room) * icon.height)
        layer.frame = view.backingAlignedRect(frame, options: .alignAllEdgesOutward)
        layer.contentsScale = view.window?.backingScaleFactor ?? 2
        layer.drawableSize = CGSize(
            width: layer.frame.width * layer.contentsScale, height: layer.frame.height * layer.contentsScale)
    }

    /// Where the tiles are now, and how round they are, in points of the view.
    var tiles: [(frame: CGRect, radius: Double)] {
        Mosaic.tiles.map {
            let tile = entrance.tile(at: seconds, of: $0)
            let size = CGSize(width: tile.size.width * icon.width, height: tile.size.height * icon.height)
            let corner = CGPoint(
                x: icon.minX + tile.center.x * icon.width - size.width / 2, y: icon.minY + tile.center.y * icon.height - size.height / 2)
            return (CGRect(origin: corner, size: size), min(tile.radius * icon.width, min(size.width, size.height) / 2))
        }
    }

    /// LiquidTile of Shaders.metal.
    private struct Tile {
        let box: SIMD4<Float>
        let look: SIMD4<Float>
    }

    /// Liquid of Shaders.metal.
    private struct Liquid {
        let origin: SIMD2<Float>
        let size: SIMD2<Float>
        let join: Float
        let pixel: Float
        let line: Float
    }

    private func draw(to drawable: any CAMetalDrawable) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = GPU.shared.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            preconditionFailure("Metal made no command buffer for the icon's tiles")
        }
        // Clip space from the left top corner to the right bottom one.
        var whole = SIMD4<Float>(-1, 1, 1, -1)
        var liquid = Liquid(
            origin: SIMD2(Float((layer.frame.minX - icon.minX) / icon.width), Float((layer.frame.minY - icon.minY) / icon.height)),
            size: SIMD2(Float(layer.frame.width / icon.width), Float(layer.frame.height / icon.height)),
            join: Float(entrance.join(at: seconds)), pixel: Float(1 / (layer.contentsScale * icon.width)),
            line: Float(0.5 / icon.width))
        let tiles = Mosaic.tiles.map { place in
            let tile = entrance.tile(at: seconds, of: place)
            let shade = Mosaic.shade(of: place)
            return Tile(
                box: SIMD4(Float(tile.center.x), Float(tile.center.y), Float(tile.size.width / 2), Float(tile.size.height / 2)),
                look: SIMD4(Float(tile.radius), Float(tile.opacity), Float(shade.top), Float(shade.bottom)))
        }
        encoder.setRenderPipelineState(GPU.shared.liquidPipeline)
        encoder.setVertexBytes(&whole, length: MemoryLayout.stride(ofValue: whole), index: 0)
        encoder.setFragmentBytes(&liquid, length: MemoryLayout.stride(ofValue: liquid), index: 0)
        encoder.setFragmentBytes(tiles, length: MemoryLayout<Tile>.stride * tiles.count, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        buffer.commit()
        drawable.present()
    }
}

extension MosaicLiquid: @preconcurrency CAMetalDisplayLinkDelegate {
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let presented = update.targetPresentationTimestamp
        if let before { seconds += min(presented - before, Self.longestStep) }
        before = presented
        if seconds < entrance.duration {
            draw(to: update.drawable)
        } else {
            link.isPaused = true
            onEnd()
        }
    }
}
