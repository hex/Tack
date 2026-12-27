import CoreGraphics
import Foundation
import Metal
import TackCore
import TackViewer

/// One board window's marks. `MarkOverlay` decides which tiles to paint, upload and draw; this paints
/// them with `MarkPainter` off the main thread, six at a time, each on one of the window's lanes, and
/// copies them to textures in a frame.
@MainActor
final class MarkTiles {
    typealias Overlay = MarkOverlay<StagedPixels, any MTLTexture>

    /// The tiles one window paints at once.
    private static let painters = 6
    private var overlay = Overlay()
    /// Painting runs here, one tile on each lane.
    private let lanes = MarkLanes(count: painters, label: "tack.marks")
    /// Set by `close`, after which nothing is painted and what painting gives is dropped.
    private var isClosed = false
    /// Called when a tile is painted or a frame that uploaded tiles completes, and when the reasons the
    /// window cannot draw marks change.
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    /// Why the window cannot draw marks the last frame needs, each reason once.
    var problems: [TackError] {
        overlay.problems
    }

    /// Whether painted tiles wait for a frame to upload them.
    var hasPendingUploads: Bool {
        overlay.hasPendingUploads
    }

    /// The number of the set of marks accepted last, and whether it is still painted or uploaded.
    var expected: Int? { overlay.expected }
    var isInkComing: Bool { overlay.isInkComing }

    /// Takes the sheet the window shows now; see `MarkOverlay.accept`.
    func accept(
        _ sheet: BoardSheet, of snapshot: BoardSnapshot, fit: Bool, hiding hidden: Set<MarkID>, movingInk: Bool
    ) -> ShowAction {
        let action = overlay.accept(sheet, of: snapshot, fit: fit, hiding: hidden, movingInk: movingInk)
        lanes.keep(live: overlay.liveGenerations)
        return action
    }

    /// The texture ready for `key`'s tile; see `MarkOverlay.readyTexture`.
    func readyTexture(of key: MarkTileKey) -> (any MTLTexture)? {
        overlay.readyTexture(of: key)
    }

    /// How far the tiles the last frame's start camera needs have come; see `MarkOverlay.plan`.
    var start: MarkStart {
        overlay.start
    }

    /// Plans a frame drawn with `camera` in `viewport` at `level`, with the tiles `start` needs when
    /// given and those `target`, where a glide takes the camera, needs, and starts painting the tiles it
    /// needs.
    func plan(
        camera: Camera, viewport: Viewport, level: MarkLevel, start: Camera?, target: Camera?
    ) -> MarkDrawPlan<any MTLTexture> {
        let problems = overlay.problems
        let plan = overlay.plan(camera: camera, viewport: viewport, level: level, start: start, target: target)
        lanes.keep(live: overlay.liveGenerations)
        startPainting()
        if overlay.problems != problems {
            onChange()
        }
        return plan
    }

    /// Copies painted tiles to textures in `commandBuffer`, ahead of the frame's drawing, while `budget`
    /// admits them; the frame's images go first. The command buffer keeps each tile's staging buffer
    /// until the GPU has read it. Returns the tiles copied, for `uploadsCompleted`.
    func encodeUploads(into commandBuffer: any MTLCommandBuffer, budget: inout UploadBudget) -> [MarkTileKey] {
        guard overlay.hasPendingUploads else { return [] }
        let device = GPU.shared.device
        var blit: (any MTLBlitCommandEncoder)?
        let uploaded = overlay.upload(while: { budget.admits(bytes: $0.bytesPerRow * $0.height) }) { pixels in
            if blit == nil {
                blit = commandBuffer.makeBlitCommandEncoder()
            }
            guard let blit else { preconditionFailure("Metal made no blit encoder") }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: pixels.format.pixelFormat, width: pixels.width, height: pixels.height, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                preconditionFailure("Metal could not allocate a \(pixels.width) x \(pixels.height) texture")
            }
            blit.copy(
                from: pixels.buffer, sourceOffset: 0, sourceBytesPerRow: pixels.bytesPerRow, sourceBytesPerImage: 0,
                sourceSize: MTLSize(width: pixels.width, height: pixels.height, depth: 1),
                to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            return texture
        }
        blit?.endEncoding()
        return uploaded
    }

    /// Takes the end of the frame that uploaded `keys`, which the GPU did not finish when `failure` is
    /// set. A frame that uploaded no tile changes nothing, so it asks for no frame.
    func uploadsCompleted(_ keys: [MarkTileKey], failure: String?) {
        guard !isClosed, !keys.isEmpty else { return }
        overlay.uploadsCompleted(keys, failure: failure)
        onChange()
    }

    /// Stops painting for a closed window: tiles not yet started are never painted, what a painting
    /// under way gives is dropped, and the lanes let go of what they hold.
    func close() {
        isClosed = true
        overlay = Overlay()
        lanes.close()
    }

    /// Starts painting the tiles wanted most, while fewer than `painters` are under way; see
    /// `MarkOverlay.takeRequests` for the lanes a glide's target takes.
    private func startPainting() {
        guard !isClosed else { return }
        let device = GPU.shared.device
        for request in overlay.takeRequests(limit: Self.painters) {
            lanes.run({ paintTile(request, layouts: $0, device: device) }) { [weak self] painted in
                self?.painted(request.key, painted)
            }
        }
    }

    /// Takes what painting `key`'s tile gave, and starts the next.
    private func painted(_ key: MarkTileKey, _ result: Result<StagedPixels, TackError>) {
        guard !isClosed else { return }
        _ = overlay.prepared(key, result)
        startPainting()
        onChange()
    }
}

/// Paints `request`'s tile into staging pixels: its marks over a transparent bitmap, which the painter
/// clips to the board's bounds as an export of the whole board is, its notes' lines from `layouts`, on
/// whose queue this runs. Fails as `MarkPainter` does, before it draws.
private func paintTile(
    _ request: MarkTileRequest, layouts: NoteLayouts, device: any MTLDevice
) -> Result<StagedPixels, TackError> {
    let painter: MarkPainter
    do throws(TackError) {
        painter = try MarkPainter(
            marks: request.marks, layout: request.layout, origin: request.origin, scale: request.scale,
            width: request.width, height: request.height, layouts: layouts, generation: request.key.generation,
            live: request.live)
    } catch {
        return .failure(error)
    }
    let staged = stagingBuffer(width: request.width, height: request.height, format: .marks, device: device)
    // Core Graphics keeps the top row first in memory, the order Metal copies.
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: staged.buffer.contents(), width: staged.width, height: staged.height, bitsPerComponent: 8,
              bytesPerRow: staged.bytesPerRow, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    else { preconditionFailure("Core Graphics makes 8-bit RGBA contexts") }
    context.clear(CGRect(x: 0, y: 0, width: staged.width, height: staged.height))
    painter.draw(into: context)
    return .success(staged)
}
