import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import Synchronization

/// An image's thumbnail as the app uploads it, kept in the board folder so that opening the board can
/// read it instead of decoding the image: thumbnails/v1/<digest>.rgba, named by the image's digest.
/// `tack add` writes them; the app only reads them. A file holds an 88-byte header, integers
/// little-endian, then the thumbnail's pixels:
///
/// - bytes 0-3: "THMB"
/// - 4-5: the version, 1
/// - 6-7: the header's length, 88
/// - 8-15: the image's width and height, a UInt32 each
/// - 16-19: the thumbnail's width and height, a UInt16 each
/// - 20-23: the pixels' length in bytes, a UInt32
/// - 24-55: the image's SHA-256
/// - 56-87: the SHA-256 of bytes 0-55 and the pixels
///
/// The pixels are the image's first frame as ImageIO reduces it to at most 256 pixels on its longest
/// side, never enlarged and never turned, converted to sRGB and flattened onto the canvas colour: 8-bit
/// RGBA, rows packed tightly, top row first.
public enum ThumbnailFile {
    /// The longest side of a thumbnail, in pixels, unless the image's own is shorter.
    public static let longestSide = 256
    static let headerLength = 88
    /// The header's bytes the checksum covers ahead of the pixels: every field but the checksum.
    static let checkedHeaderLength = 56

    /// Whether `width` x `height` pixels is a size ImageIO reduces an image of `original` pixels to:
    /// the longest side `longestSide`, or the image's own when shorter, on the image's longest side, and
    /// the other side the image's shape at that scale, from one under it rounded down to it rounded up,
    /// and at least one. ImageIO rounds that side its own way, within this: measured over 3,619 PNG
    /// shapes, and 666 more each as PNG and as JPEG up to 16384 pixels, it lay from 1.09 under the exact
    /// length to 0.95 over it.
    static func fits(width: Int, height: Int, original: PixelSize) -> Bool {
        let originalLongest = max(original.width, original.height)
        let side = min(longestSide, originalLongest)
        let (long, short, originalShort) = original.width >= original.height
            ? (width, height, original.height)
            : (height, width, original.width)
        guard long == side else { return false }
        let exact = Double(originalShort) * Double(side) / Double(originalLongest)
        return short >= max(1, Int(exact.rounded(.down)) - 1) && short <= Int(exact.rounded(.up))
    }

    /// The header and pixels of the thumbnail file of the image `digest` names, `original` pixels in
    /// size, whose thumbnail is `width` x `height`, with `fill` writing its pixels into the space given.
    static func encode(
        digest: ImageDigest, original: PixelSize, width: Int, height: Int,
        fill: (UnsafeMutableRawBufferPointer) -> Void
    ) -> [UInt8] {
        let payloadLength = width * height * 4
        var bytes: [UInt8] = []
        bytes.reserveCapacity(headerLength + payloadLength)
        bytes.append(contentsOf: Array("THMB".utf8))
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        append(UInt16(1))
        append(UInt16(headerLength))
        append(UInt32(original.width))
        append(UInt32(original.height))
        append(UInt16(width))
        append(UInt16(height))
        append(UInt32(payloadLength))
        bytes.append(contentsOf: digestBytes(digest))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: headerLength - checkedHeaderLength + payloadLength))
        bytes.withUnsafeMutableBytes { file in
            fill(UnsafeMutableRawBufferPointer(rebasing: file[headerLength...]))
            var checksum = SHA256()
            checksum.update(bufferPointer: UnsafeRawBufferPointer(rebasing: file[..<checkedHeaderLength]))
            checksum.update(bufferPointer: UnsafeRawBufferPointer(rebasing: file[headerLength...]))
            for (offset, byte) in checksum.finalize().enumerated() {
                file[checkedHeaderLength + offset] = byte
            }
        }
        return bytes
    }

    /// The thumbnail in the file at `path`, read into pixels `allocate` gives, when the file is valid
    /// for the image `digest` names, of `original` pixels: a regular file of exactly its header and
    /// pixels, its header version 1 naming that image and that size and a thumbnail size `fits` allows,
    /// and its checksum matching. Nil for any other file, or none.
    static func read<Pixels: PixelBuffer>(
        atPath path: String, digest: ImageDigest, original: PixelSize,
        allocate: (_ width: Int, _ height: Int) -> Pixels
    ) -> Pixels? {
        read(named: path, in: AT_FDCWD, digest: digest, original: original, allocate: allocate)
    }

    /// The thumbnail in the file `name` names in the folder `directory` is open on, as
    /// `read(atPath:digest:original:allocate:)` reads the file at a path.
    static func read<Pixels: PixelBuffer>(
        named name: String, in directory: Int32, digest: ImageDigest, original: PixelSize,
        allocate: (_ width: Int, _ height: Int) -> Pixels
    ) -> Pixels? {
        // Without O_NONBLOCK, opening a FIFO would wait for a writer.
        let descriptor = openat(directory, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        var header = [UInt8](repeating: 0, count: headerLength)
        guard header.withUnsafeMutableBytes({ readFully(descriptor, into: $0, at: 0) }) else { return nil }
        func field<T: FixedWidthInteger>(_ offset: Int, _: T.Type) -> Int {
            Int(T(littleEndian: header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }))
        }
        let width = field(16, UInt16.self)
        let height = field(18, UInt16.self)
        let payloadLength = field(20, UInt32.self)
        guard header[0..<4].elementsEqual("THMB".utf8),
              field(4, UInt16.self) == 1,
              field(6, UInt16.self) == headerLength,
              field(8, UInt32.self) == original.width,
              field(12, UInt32.self) == original.height,
              fits(width: width, height: height, original: original),
              payloadLength == width * height * 4,
              header[24..<checkedHeaderLength].elementsEqual(digestBytes(digest)),
              info.st_size == headerLength + payloadLength
        else { return nil }
        let pixels = allocate(width, height)
        precondition(pixels.bytes.count == payloadLength, "\(pixels.bytes.count) bytes given for \(width) x \(height) RGBA pixels")
        guard readFully(descriptor, into: pixels.bytes, at: headerLength) else { return nil }
        var checksum = SHA256()
        header.withUnsafeBytes { checksum.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<checkedHeaderLength])) }
        checksum.update(bufferPointer: UnsafeRawBufferPointer(pixels.bytes))
        guard checksum.finalize().elementsEqual(header[checkedHeaderLength...]) else { return nil }
        return pixels
    }

    /// Fills `buffer` from `offset` in the file; false when the file ends first or cannot be read.
    private static func readFully(_ descriptor: Int32, into buffer: UnsafeMutableRawBufferPointer, at offset: Int) -> Bool {
        var done = 0
        while done < buffer.count {
            let count = pread(descriptor, buffer.baseAddress! + done, buffer.count - done, off_t(offset + done))
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            done += count
        }
        return true
    }

    /// The 32 bytes the 64 hex digits of `digest` spell.
    static func digestBytes(_ digest: ImageDigest) -> [UInt8] {
        let hex = Array(digest.rawValue.utf8)
        func value(_ digit: UInt8) -> UInt8 {
            // ImageDigest holds lowercase hex digits only.
            digit <= 0x39 ? digit - 0x30 : digit - 0x61 + 10
        }
        return stride(from: 0, to: hex.count, by: 2).map { value(hex[$0]) << 4 | value(hex[$0 + 1]) }
    }
}

/// A thumbnail file `tack add` could not write, and why. The add stands; opening the board decodes
/// that image instead.
public struct ThumbnailFailure: Sendable {
    public let image: ImageRef
    public let error: TackError
}

extension BoardFolder {
    /// The absolute path of the thumbnail file of a stored image.
    public func thumbnailPath(of image: ImageRef) -> String {
        url.appending(path: "thumbnails/v1/\(image.digest.rawValue).rgba").filePath
    }

    /// Whether the thumbnail file of `image`, of `size` pixels, is there and valid: one opening the
    /// board would read.
    func hasValidThumbnail(of image: ImageRef, size: PixelSize) -> Bool {
        ThumbnailFile.read(atPath: thumbnailPath(of: image), digest: image.digest, original: size, allocate: CheckedPixels.init) != nil
    }
}

extension HeldBoard {
    /// Writes the thumbnail file of each of `images`, given with the size board.json gives it, from its
    /// stored file, at most four at a time. Each is written to a temporary file in thumbnails/v1 and
    /// renamed over its name, so a reader sees a whole file or none. thumbnails/ and thumbnails/v1/ are
    /// created when missing; a link in their place is not followed. Returns the files not written, in
    /// the order of `images`, each with its error.
    func writeThumbnails(_ images: [(ref: ImageRef, size: PixelSize)]) -> [ThumbnailFailure] {
        let thumbnails: Int32
        do throws(TackError) {
            thumbnails = try openThumbnailFolder()
        } catch {
            return images.map { ThumbnailFailure(image: $0.ref, error: error) }
        }
        defer { close(thumbnails) }
        let next = Mutex(0)
        let failures = Mutex<[Int: TackError]>([:])
        DispatchQueue.concurrentPerform(iterations: min(4, images.count)) { _ in
            while true {
                let index = next.withLock { index in
                    defer { index += 1 }
                    return index
                }
                guard index < images.count else { return }
                let image = images[index]
                // Each image's decoded pixels go as soon as its file is written.
                let failure = autoreleasepool { writeThumbnail(of: image.ref, size: image.size, in: thumbnails) }
                if let failure {
                    failures.withLock { $0[index] = failure }
                }
            }
        }
        return failures.withLock { failures in
            failures.keys.sorted().map { ThumbnailFailure(image: images[$0].ref, error: failures[$0]!) }
        }
    }

    /// Whether the thumbnail file of `image`, of `size` pixels, is there and valid in the held folder:
    /// one opening the board would read.
    func hasValidThumbnail(of image: ImageRef, size: PixelSize) -> Bool {
        ThumbnailFile.read(
            named: "thumbnails/v1/\(image.digest.rawValue).rgba", in: root,
            digest: image.digest, original: size, allocate: CheckedPixels.init) != nil
    }

    /// Opens thumbnails/v1 in the held folder, creating each folder of it that is missing, without
    /// following a link.
    private func openThumbnailFolder() throws(TackError) -> Int32 {
        let thumbnails = try openOrCreateFolder("thumbnails", in: root, path: "\(folder.path)/thumbnails")
        defer { close(thumbnails) }
        return try openOrCreateFolder("v1", in: thumbnails, path: "\(folder.path)/thumbnails/v1")
    }

    /// Opens the folder `name` names in the folder `parent` is open on, creating it when missing,
    /// without following a link. Errors name `path`.
    private func openOrCreateFolder(_ name: String, in parent: Int32, path: String) throws(TackError) -> Int32 {
        if mkdirat(parent, name, 0o755) != 0, errno != EEXIST {
            throw .io(operation: "create", path: path, errno: errno)
        }
        let child = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard child >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
        return child
    }

    /// Writes the thumbnail file of `image`, of `size` pixels, into the folder `thumbnails` is open on,
    /// from the image's stored file in the held images folder.
    private func writeThumbnail(of image: ImageRef, size: PixelSize, in thumbnails: Int32) -> TackError? {
        let stored = folder.path(of: image)
        let bytes: [UInt8]
        do throws(TackError) {
            // The header gives board.json's size: an image replaced by one of another size has no file.
            bytes = try withStoredImage(
                "\(image.digest).\(image.fileExtension)", in: images, path: stored,
                size: size, longestSide: ThumbnailFile.longestSide
            ) { reduced throws(TackError) in
                guard ThumbnailFile.fits(width: reduced.width, height: reduced.height, original: size) else {
                    throw .thumbnailSizeUnexpected(
                        path: stored, width: reduced.width, height: reduced.height,
                        originalWidth: size.width, originalHeight: size.height)
                }
                return ThumbnailFile.encode(digest: image.digest, original: size, width: reduced.width, height: reduced.height) {
                    flattenOntoCanvas(reduced, into: $0)
                }
            }
        } catch {
            return error
        }
        let name = "\(image.digest.rawValue).rgba"
        let destination = folder.thumbnailPath(of: image)
        let temporary = ".thumbnail-\(UUID().uuidString.lowercased()).tmp"
        let descriptor = openat(thumbnails, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return .io(operation: "create", path: destination, errno: errno) }
        var failure: TackError?
        bytes.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = .io(operation: "write", path: destination, errno: errno)
                    return
                }
                // A write that takes nothing would be tried again forever.
                guard written > 0 else {
                    failure = .io(operation: "write", path: destination, errno: EIO)
                    return
                }
                offset += written
            }
        }
        if close(descriptor) != 0, failure == nil {
            failure = .io(operation: "write", path: destination, errno: errno)
        }
        if failure == nil, renameat(thumbnails, temporary, thumbnails, name) != 0 {
            failure = .io(operation: "store", path: destination, errno: errno)
        }
        if failure != nil {
            unlinkat(thumbnails, temporary, 0)
        }
        return failure
    }
}

/// Memory for `width` x `height` pixels of 8-bit RGBA, which lives as long as the value does.
public protocol PixelBuffer {
    var width: Int { get }
    var height: Int { get }
    /// Exactly `width` x `height` x 4 bytes.
    var bytes: UnsafeMutableRawBufferPointer { get }
}

/// Pixels read only to check a thumbnail file, given back when the check is done.
private final class CheckedPixels: PixelBuffer {
    let width: Int
    let height: Int
    let bytes: UnsafeMutableRawBufferPointer

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = .allocate(byteCount: width * height * 4, alignment: 16)
    }

    deinit { bytes.deallocate() }
}

/// Where a thumbnail's pixels came from.
public enum ThumbnailSource: Sendable {
    /// Read from the image's thumbnail file.
    case file
    /// Decoded from the stored image.
    case decoded
}

/// The thumbnail of the stored image `image`, of `size` pixels as board.json gives it, in `folder`,
/// in pixels `allocate` gives for its width and height: as the app uploads it, its longest side
/// `ThumbnailFile.longestSide` pixels or less, flattened onto the canvas colour. Read from the image's
/// thumbnail file when that is valid, decoded from the stored image otherwise. Fails as `openImage`
/// does: a valid thumbnail file does not hide a stored image that is missing, unreadable, empty or cut
/// short.
public func loadThumbnail<Pixels: PixelBuffer>(
    of image: ImageRef, size: PixelSize, in folder: BoardFolder,
    allocate: (_ width: Int, _ height: Int) -> Pixels
) -> Result<(pixels: Pixels, source: ThumbnailSource), TackError> {
    do throws(TackError) {
        try checkStoredImage(atPath: folder.path(of: image))
    } catch {
        return .failure(error)
    }
    if let pixels = ThumbnailFile.read(
        atPath: folder.thumbnailPath(of: image), digest: image.digest, original: size, allocate: allocate) {
        return .success((pixels, .file))
    }
    return openImage(atPath: folder.path(of: image), longestSide: ThumbnailFile.longestSide).map { reduced in
        let pixels = allocate(reduced.width, reduced.height)
        flattenOntoCanvas(reduced, into: pixels.bytes)
        return (pixels, .decoded)
    }
}
