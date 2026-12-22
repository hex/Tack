import AppKit
import TackViewer
import Metal

/// The Metal objects every board window shares: the device, one command queue, the five pipelines,
/// the samplers and the art of the placeholders.
@MainActor
final class GPU {
    static let shared = GPU()

    /// The drawable's format. Metal encodes the shader's linear output to sRGB on write.
    nonisolated static let drawablePixelFormat = MTLPixelFormat.bgra8Unorm_srgb
    /// Every image and label texture's format. Metal decodes sRGB to linear on sampling, so
    /// filtering happens in linear light.
    nonisolated static let texturePixelFormat = MTLPixelFormat.rgba8Unorm_srgb

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let texturePipeline: any MTLRenderPipelineState
    let colorPipeline: any MTLRenderPipelineState
    let labelPipeline: any MTLRenderPipelineState
    let markPipeline: any MTLRenderPipelineState
    let tilePipeline: any MTLRenderPipelineState
    /// Made when a placeholder is first drawn, and kept.
    private(set) lazy var tileArt = TileArt(device: device)
    private let samplers: [Sampling: any MTLSamplerState]

    private init() {
        guard let device = MTLCreateSystemDefaultDevice() else { preconditionFailure("this Mac reports no Metal device") }
        guard let queue = device.makeCommandQueue() else { preconditionFailure("Metal made no command queue") }
        let library: any MTLLibrary
        do {
            library = try device.makeDefaultLibrary(bundle: .main)
        } catch {
            preconditionFailure("Tack.app holds default.metallib, which scripts/build-app compiles: \(error)")
        }
        self.device = device
        self.queue = queue
        texturePipeline = makePipeline(device: device, library: library, fragment: "textureFragment")
        colorPipeline = makePipeline(device: device, library: library, fragment: "colorFragment")
        labelPipeline = makePipeline(device: device, library: library, fragment: "labelFragment")
        markPipeline = makePipeline(device: device, library: library, fragment: "markFragment")
        tilePipeline = makePipeline(device: device, library: library, fragment: "tileFragment")
        samplers = [
            .nearest: makeSampler(device: device, filter: .nearest, mipFilter: .notMipmapped),
            .bilinear: makeSampler(device: device, filter: .linear, mipFilter: .notMipmapped),
            .trilinear: makeSampler(device: device, filter: .linear, mipFilter: .linear),
        ]
    }

    func sampler(_ sampling: Sampling) -> any MTLSamplerState {
        // The initializer makes one sampler for every case.
        samplers[sampling]!
    }
}

/// What stands at the middle of a panel whose image is not there.
@MainActor
struct TileArt {
    /// A bitmap for the mark shader and the size it is drawn at, in points.
    struct Picture {
        let texture: any MTLTexture
        let size: CGSize
    }

    /// A photo: the image is loading.
    let loading: Picture
    /// A photo with a warning: the image cannot be read.
    let failed: Picture
    /// The same, with words that say so below it.
    let failedInWords: Picture

    init(device: any MTLDevice) {
        let photo = Self.symbol("photo", color: .secondaryLabelColor)
        let warning = Self.symbol("photo.badge.exclamationmark", color: .systemOrange)
        let words = NSAttributedString(string: "Can’t read this image", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor,
        ])
        loading = Self.picture(size: photo.size, device: device) { photo.draw(in: $0) }
        failed = Self.picture(size: warning.size, device: device) { warning.draw(in: $0) }
        let line = words.size()
        let gap = 9.0
        let size = CGSize(width: max(warning.size.width, line.width), height: warning.size.height + gap + line.height)
        failedInWords = Self.picture(size: size, device: device) { bounds in
            words.draw(at: CGPoint(x: (bounds.width - line.width) / 2, y: 0))
            warning.draw(in: CGRect(
                x: (bounds.width - warning.size.width) / 2, y: line.height + gap, width: warning.size.width,
                height: warning.size.height))
        }
    }

    private static func symbol(_ name: String, color: NSColor) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let symbol = PanelArt.symbol(name).withSymbolConfiguration(configuration) else {
            preconditionFailure("the symbol \(name) takes a size and a colour")
        }
        return symbol
    }

    /// What `draw` draws in a rectangle of `size` points, in the dark appearance of a board's window, at two
    /// pixels per point.
    private static func picture(size: CGSize, device: any MTLDevice, draw: (CGRect) -> Void) -> Picture {
        let pixelsPerPoint = 2.0
        let (width, height) = (Int((size.width * pixelsPerPoint).rounded(.up)), Int((size.height * pixelsPerPoint).rounded(.up)))
        // Core Graphics keeps the top row first in memory, the order Metal copies.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = context.data
        else { preconditionFailure("Core Graphics makes 8-bit RGBA contexts") }
        context.scaleBy(x: pixelsPerPoint, y: pixelsPerPoint)
        // Smoothing thickens text for an opaque background, which the bitmap does not have.
        context.setShouldSmoothFonts(false)
        guard let dark = NSAppearance(named: .darkAqua) else { preconditionFailure("AppKit has a dark appearance") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        dark.performAsCurrentDrawingAppearance { draw(CGRect(origin: .zero, size: size)) }
        NSGraphicsContext.restoreGraphicsState()

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: StagedFormat.marks.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            preconditionFailure("Metal could not allocate a \(width) x \(height) texture")
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        return Picture(
            texture: texture, size: CGSize(width: Double(width) / pixelsPerPoint, height: Double(height) / pixelsPerPoint))
    }
}

private func makePipeline(device: any MTLDevice, library: any MTLLibrary, fragment: String) -> any MTLRenderPipelineState {
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "quadVertex")
    descriptor.fragmentFunction = library.makeFunction(name: fragment)
    precondition(descriptor.vertexFunction != nil && descriptor.fragmentFunction != nil,
                 "Shaders.metal defines quadVertex and \(fragment)")
    let attachment = descriptor.colorAttachments[0]!
    attachment.pixelFormat = GPU.drawablePixelFormat
    // Premultiplied alpha over what is already drawn.
    attachment.isBlendingEnabled = true
    attachment.sourceRGBBlendFactor = .one
    attachment.sourceAlphaBlendFactor = .one
    attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
    attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    do {
        return try device.makeRenderPipelineState(descriptor: descriptor)
    } catch {
        preconditionFailure("the \(fragment) pipeline does not build: \(error)")
    }
}

private func makeSampler(device: any MTLDevice, filter: MTLSamplerMinMagFilter, mipFilter: MTLSamplerMipFilter) -> any MTLSamplerState {
    let descriptor = MTLSamplerDescriptor()
    descriptor.minFilter = filter
    descriptor.magFilter = filter
    descriptor.mipFilter = mipFilter
    descriptor.sAddressMode = .clampToEdge
    descriptor.tAddressMode = .clampToEdge
    guard let sampler = device.makeSamplerState(descriptor: descriptor) else { preconditionFailure("Metal made no sampler") }
    return sampler
}
