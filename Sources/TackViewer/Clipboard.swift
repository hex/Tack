import Foundation
import ImageIO
import TackCore
import UniformTypeIdentifiers

/// What Paste takes of a clipboard.
public enum PasteOffer: Equatable, Sendable {
    /// Files, as a drop of them.
    case files
    /// One image, whose bytes are read as this type.
    case image(type: String)

    /// The types of an image that are read before any other, in this order.
    private static let preferred = [UTType.png, .tiff].map(\.identifier)
    private static let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// Told by the `types` the clipboard offers, with nothing of it read; nil when there is nothing to paste. With a file
    /// among them no image is taken: it is a picture of the file. Text and addresses do not count.
    public init?(types: [String]) {
        guard !types.contains(UTType.fileURL.identifier) else {
            self = .files
            return
        }
        let images = types.filter { Self.readable.contains($0) && UTType($0)?.conforms(to: .image) == true }
        guard let type = Self.preferred.first(where: images.contains) ?? images.first else { return nil }
        self = .image(type: type)
    }
}

/// What a person copied, as Paste read it.
public enum Clipping: Equatable, Sendable {
    /// The items in order, also those that are no file.
    case files([OfferedItem])
    /// The bytes of one image, not looked at yet.
    case image(Data)
}

/// Why nothing was pasted.
public enum PasteRefusal: Error, Equatable, Sendable {
    /// The clipboard changed while it was read.
    case clipboardChanged
    /// The clipboard offers an image and gives no bytes of it.
    case noBytes
    /// Its bytes make no image for a board.
    case image(CopiedImageProblem)
    /// No file was made of the image, for this reason.
    case failed(reason: String)
}

/// A clipboard, as the app has it read.
public struct ClipboardReader {
    /// How often it changed so far.
    let changeCount: () -> Int
    /// The types of all its items.
    let types: () -> [String]
    let files: () -> [OfferedItem]
    /// The bytes it has of this type.
    let bytes: (String) -> Data?

    public init(
        changeCount: @escaping () -> Int, types: @escaping () -> [String], files: @escaping () -> [OfferedItem],
        bytes: @escaping (String) -> Data?
    ) {
        self.changeCount = changeCount
        self.types = types
        self.files = files
        self.bytes = bytes
    }

    /// Whether there is something to paste, told by the types alone.
    public var hasOffer: Bool { PasteOffer(types: types()) != nil }

    /// Reads what Paste takes; nil when there is nothing to paste. Refused when the clipboard changes meanwhile: what is read
    /// can then be of two copies.
    public func read() throws(PasteRefusal) -> Clipping? {
        let before = changeCount()
        guard let offer = PasteOffer(types: types()) else { return nil }
        let clipping: Clipping? = switch offer {
        case .files: .files(files())
        case .image(let type): bytes(type).map(Clipping.image)
        }
        guard changeCount() == before else { throw .clipboardChanged }
        guard let clipping else { throw .noBytes }
        return clipping
    }
}
