import AppKit
import TackCore
import TackViewer

/// The two front pictures on a recovery tile. A row can go away while its files are being read.
@MainActor
final class BoardPreviews: NSView {
    private var reading: Task<Void, Never>?

    init(entry: RecoveryEntry) {
        super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: 78).isActive = true
        heightAnchor.constraint(equalToConstant: 62).isActive = true
        let photo = tile(at: .zero)
        photo.image = PanelArt.symbol("photo")
        photo.contentTintColor = .secondaryLabelColor
        photo.imageScaling = .scaleNone
        reading = Task { [weak self] in
            let pictures = await PreviewReader.shared.pictures(for: entry)
            guard !Task.isCancelled, let self, !pictures.isEmpty else { return }
            photo.removeFromSuperview()
            for (index, picture) in pictures.enumerated().reversed() {
                let position = index == 0 ? NSPoint.zero : NSPoint(x: 10, y: 8)
                let view = self.tile(at: position)
                view.image = NSImage(cgImage: picture, size: .zero)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Recovery creates its previews in code")
    }

    func stop() {
        reading?.cancel()
        reading = nil
    }

    private func tile(at origin: NSPoint) -> NSImageView {
        let view = NSImageView(frame: NSRect(origin: origin, size: NSSize(width: 68, height: 54)))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.inDarkWindow
        view.layer?.cornerRadius = 7
        view.layer?.masksToBounds = true
        view.setAccessibilityElement(false)
        addSubview(view)
        return view
    }
}

/// Serializes the file reads off the main actor, for all windows. Only the scan owns recovery decisions.
actor PreviewReader {
    static let shared = PreviewReader()

    func pictures(for entry: RecoveryEntry) -> [CGImage] {
        let url: URL
        switch entry.state {
        case .saved(let path, _):
            url = URL(filePath: path, directoryHint: .isDirectory)
        case .recoverable, .inUse:
            url = entry.folder.appending(path: DraftStore.boardName, directoryHint: .isDirectory)
        case .problem, .nothingAdded:
            return []
        }
        guard !Task.isCancelled else { return [] }
        do {
            let folder = try BoardFolder.open(at: url)
            let board = try folder.read()
            var pictures: [CGImage] = []
            for panel in board.panels {
                guard !Task.isCancelled else { return [] }
                let source: SheetPreview.Source = panel.transform.storedCrop == nil ? .thumbnail : .stored(longestSide: ThumbnailFile.longestSide)
                // An unreadable panel leaves room for the next one.
                if let pixels = image(of: panel, from: source, in: folder), let picture = SheetPreview.upright(pixels, as: panel.transform) {
                    pictures.append(picture)
                    if pictures.count == 2 { return pictures }
                }
            }
            return pictures
        } catch {
            // A moved or unreadable board keeps the photo tile and the scan's message.
            return []
        }
    }

    /// The picture of the sheet `request` is for, on nothing. A panel whose image is not read, or cannot be, is a plain
    /// rectangle. Once its task is cancelled no other image is read.
    func picture(for request: SheetPreviews<CGImage>.Request) -> CGImage {
        let preview = SheetPreview(of: request.rounds, size: request.size), size = request.size
        let scale = SheetPreview.pixelsPerPoint
        let context = CGContext(
            data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.interpolationQuality = .high
        var pixels: [PictureSource: CGImage] = [:]
        for panel in preview.toRead where !Task.isCancelled {
            pixels[PictureSource(panel)] = image(of: panel, from: preview.source(of: panel), in: request.folder)
        }
        // Back to front, also those with no image: what lies over another picture covers it.
        for place in preview.places { place.draw(pixels[place.key], in: context, height: size.height) }
        return context.makeImage()!
    }

    /// The part `panel` shows of its image in the board `folder`, as that is stored, on the canvas colour; nil when it cannot be read.
    private func image(of panel: Panel, from source: SheetPreview.Source, in folder: BoardFolder) -> CGImage? {
        switch source {
        case .thumbnail:
            let result = loadThumbnail(of: panel.image, size: panel.size, in: folder, allocate: PreviewPixels.init)
            guard case .success(let thumbnail) = result else { return nil }
            return thumbnail.pixels.image()
        case .stored(let longestSide):
            guard case .success(let reduced) = openPicture(
                atPath: folder.path(of: panel.image), size: panel.size, crop: panel.transform.storedCrop, longestSide: longestSide)
            else { return nil }
            let pixels = PreviewPixels(width: reduced.width, height: reduced.height)
            flattenOntoCanvas(reduced, into: pixels.bytes)
            return pixels.image()
        }
    }
}

/// Owns the RGBA bytes until the image provider has its own copy.
private final class PreviewPixels: PixelBuffer {
    let width: Int
    let height: Int
    let bytes: UnsafeMutableRawBufferPointer

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = .allocate(byteCount: width * height * 4, alignment: 16)
    }

    deinit { bytes.deallocate() }

    func image() -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
