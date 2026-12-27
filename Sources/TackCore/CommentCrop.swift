import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO

/// The PNG's path and its left, top, width and height in pixels of the picture.
public struct CommentCrop: Encodable, Sendable {
    public let output: String
    public let crop: [Int]
}

extension BoardFolder {
    /// Writes the pixels around a pin with just that comment's drawings, using the picture as sent for Sent and Done.
    public func cropComment(_ number: Int64, to output: URL) throws(TackError) -> CommentCrop {
        try withHeldBoard { held, board throws(TackError) in
            let root = try held.identity(expecting: nil)
            guard let item = board.comments.items.first(where: { $0.number == number }) else {
                throw .comments(.changed(number), board: path)
            }
            guard let target = item.state.target ?? CommentTarget.pictures(in: board.sheets)[item.panel] else {
                throw .comments(.missingPicture(number), board: path)
            }
            guard let crop = item.at?.crop(in: target.size) else { throw .comments(.pixel(number), board: path) }
            return try withOutputFolder(output) { folder throws(TackError) in
                try folder.checkOutside(board: root, path: path)
                try folder.checkCropDestination()
                try folder.checkAbsent()
                let source = try held.verifiedPicture(target)
                let image = try item.renderCrop(crop, from: source)
                try folder.checkCropDestination()
                try folder.publish(image, board: root, path: path)
                return CommentCrop(output: folder.output, crop: crop)
            }
        }
    }
}

private extension OutputFolder {
    /// A link to a folder inside another board leads inside that board too.
    func checkCropDestination() throws(TackError) {
        let name = UnsafeMutablePointer<CChar>.allocate(capacity: Int(MAXPATHLEN))
        defer { name.deallocate() }
        guard fcntl(descriptor, F_GETPATH, name) == 0 else { throw .io(operation: "resolve", path: path, errno: errno) }
        var parent = URL(filePath: String(cString: name), directoryHint: .isDirectory)
        while parent.filePath != "/" {
            if parent.pathExtension == BoardFolder.fileExtension {
                throw .outputInBoard(output: output, board: parent.filePath)
            }
            parent.deleteLastPathComponent()
        }
    }
}

private extension HeldBoard {
    /// ImageIO reads the same bytes whose digest matched the stored name.
    func verifiedPicture(_ target: CommentTarget) throws(TackError) -> CGImage {
        let ref = target.image
        let path = folder.path(of: ref)
        let name = "\(ref.digest).\(ref.fileExtension)"
        switch try readRegularFile(name, in: images, path: path) {
        case .missing: throw .imageNotFound(path: path)
        case .notAFile: throw .imageAltered(path: path)
        case .contents(let data, _):
            guard SHA256.hash(data: data).elementsEqual(ThumbnailFile.digestBytes(ref.digest)) else {
                throw .imageAltered(path: path)
            }
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            let (_, image) = try firstFrame(of: source, atPath: path).get()
            try checkSize(of: image, atPath: path, is: target.size).get()
            return image
        }
    }
}

extension CommentDrawing {
    /// Temporary ink in picture pixels, clipped by the painter when attached to a live panel.
    public func mark(on panel: PanelID?) -> Mark {
        let shape: MarkShape = switch self {
        case .arrow(let line, let stroke): .arrow(line, stroke)
        case .rect(let box, let stroke): .rect(box, stroke)
        }
        return Mark(id: .generate(), panel: panel, shape: shape)
    }
}

private extension Comment {
    func renderCrop(_ crop: [Int], from image: CGImage) throws(TackError) -> CGImage {
        let (x, y, width, height) = (crop[0], crop[1], crop[2], crop[3])
        let failure = TackError.exportRender(width: width, height: height)
        guard let context = canvasContext(data: nil, width: width, height: height),
              let region = image.cropping(to: CGRect(x: x, y: y, width: width, height: height)) else { throw failure }
        drawOntoCanvas(region, in: CGRect(x: 0, y: 0, width: width, height: height), of: context)
        let marks = drawings.map { $0.mark(on: nil) }
        let painter = try MarkPainter(
            marks: marks, layout: BoardLayout(rounds: []), origin: ScenePoint(x: Double(x), y: Double(y)),
            scale: 1, width: width, height: height)
        painter.draw(into: context)
        guard let result = context.makeImage() else { throw failure }
        return result
    }
}

extension TackError {
    /// How to find a pin or recover its original picture when a crop fails.
    public func cropMessage(boardPath: String) -> String {
        switch self {
        case .comments(.changed(let number), _):
            return "No comment \(number) on this board. Run \(commentsCommand(boardPath)) and choose a pin."
        case .comments(.pixel(let number), _):
            return "Comment \(number) covers the whole picture and has no crop. Choose a comment with a pin."
        case .imageAltered(let path):
            return "The bytes at \(path) do not match the stored image name. Restore the original image."
        case .imageNotFound, .imageUnreadable, .imageSizeChanged, .notAnImage, .imageTooLarge:
            return message + ". Restore the original image and try again."
        default: return message
        }
    }
}
