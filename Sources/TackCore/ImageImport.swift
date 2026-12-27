import CryptoKit
import Darwin
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// An image to add to a board, with the label to show above it.
public struct ImportRequest: Hashable, Sendable {
    public let source: URL
    /// Absent or non-empty.
    public let label: String?

    public init(source: URL, label: String?) {
        precondition(label != "", "an import's label is absent or non-empty")
        self.source = source
        self.label = label
    }
}

/// An import whose source was a readable regular file when it was checked. `path` is the source's
/// path, which errors about the image name.
struct CheckedSource {
    let request: ImportRequest
    let path: String

    /// Fails, naming the source, when it is missing, cannot be looked up or read, or is not a
    /// regular file, which is not an image.
    init(_ request: ImportRequest) throws(TackError) {
        let source = request.source.filePath
        var info = stat()
        guard stat(source, &info) == 0 else {
            if errno == ENOENT { throw .imageNotFound(path: source) }
            throw .imageUnreadable(path: source, errno: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw .notAnImage(path: source) }
        guard access(source, R_OK) == 0 else { throw .imageUnreadable(path: source, errno: errno) }
        self.request = request
        path = source
    }
}

/// An image copied into images/ under a temporary name, checked and hashed. Published, it has its
/// digest's name, unless images/ held that image already: then the copy stays at its temporary name.
struct StagedImage {
    /// The copy's name in images/.
    let temporary: String
    /// The copy's identity: the only file at `temporary` a cleanup removes.
    let id: FileID
    let ref: ImageRef
    let size: PixelSize
    let label: String?

    /// The name in images/ of the image the copy is of.
    var name: String { "\(ref.digest).\(ref.fileExtension)" }
}

/// The images a draft's first drop stored, each by its name in images/ with the identity of the copy
/// renamed to that name: the only image files the drop's rollback may remove. A name shaped like a
/// stored image's, or a store that found the name taken, proves nothing about who made the file.
final class PublishedImages: Sendable {
    private let names = Mutex<[String: FileID]>([:])

    fileprivate func record(_ name: String, id: FileID) {
        names.withLock { $0[name] = id }
    }

    /// Each image stored so far, by its name in images/.
    var stored: [String: FileID] { names.withLock { $0 } }
}

enum ImageImport {
    /// Copies `first` and then each of `rest` into the images folder `images` is open on, under a
    /// temporary name, and checks it; the source of each of `rest` is checked just before its copy.
    /// On any failure, tries to remove every temporary copy still at its name, then throws. An error opening, measuring,
    /// mapping, hashing or flushing a copy names the copy; any other, reading the copy's end included,
    /// names the image's source. `folder` is the images folder's path, for errors that name a copy.
    static func stage(
        _ first: CheckedSource, then rest: ArraySlice<ImportRequest>, in images: Int32, at folder: URL
    ) throws(TackError) -> [StagedImage] {
        var staged: [StagedImage] = []
        do throws(TackError) {
            staged.append(try stage(first, in: images, at: folder))
            for request in rest {
                staged.append(try stage(CheckedSource(request), in: images, at: folder))
            }
        } catch {
            for image in staged { discard(image, in: images) }
            throw error
        }
        return staged
    }

    /// Moves each staged copy to <digest>.<extension> in the images folder `images` is open on, whose
    /// path is `folder`. A stored image is never replaced: when an entry is already at that name, the
    /// copy stays at its temporary name if the entry is that image, as `checkStored` checks, and the
    /// publish fails otherwise. A copy no longer at its name fails the publish. On failure, removes
    /// the copies not yet stored. A copy is removed only while it is still at its name. Each copy this
    /// publish renames to its digest's name is recorded in `stored`, when given, as it lands, so the
    /// record survives a failure later in the publish or after it.
    ///
    /// The entry an image was found at can be another add's, which takes it back when the board refuses
    /// that add. So `restore` publishes the copies left again, under the board's writer lock, and the
    /// caller discards those still left after it.
    static func publish(
        _ staged: [StagedImage], in images: Int32, at folder: URL, recording stored: PublishedImages? = nil
    ) throws(TackError) {
        do throws(TackError) {
            for image in staged {
                let path = folder.appending(path: image.name).filePath
                // The entry can go, or be stored again, between the rename that finds it and the end of
                // its check: the copy then takes the name, or the entry there now is checked.
                while try !store(image, in: images, path: path, recording: stored) {
                    if try checkStored(image.name, in: images, digest: image.ref.digest, path: path) { break }
                }
            }
        } catch {
            discard(staged, in: images)
            throw error
        }
    }

    /// Moves each of `staged` that `publish` left at its temporary name to its digest's name when the
    /// entry it found there is gone. A copy no longer at its temporary name must be the entry at its
    /// digest's name, or another file of the same image must be, as `checkStored` checks: fails with io
    /// naming that entry otherwise, with ENOENT when nothing has the name. The caller holds the board's
    /// writer lock, under which alone an add takes an image back, so each image of `staged` then stays
    /// stored until the lock is let go.
    static func restore(
        _ staged: [StagedImage], in images: Int32, at folder: URL, recording stored: PublishedImages?
    ) throws(TackError) {
        for image in staged {
            let path = folder.appending(path: image.name).filePath
            if checkEntry(image.temporary, in: images, against: image.id) == .made {
                _ = try store(image, in: images, path: path, recording: stored)
            } else if checkEntry(image.name, in: images, against: image.id) != .made {
                guard try checkStored(image.name, in: images, digest: image.ref.digest, path: path) else {
                    throw .io(operation: "store", path: path, errno: ENOENT)
                }
            }
        }
    }

    /// Moves `image`'s copy to its digest's name, whose path is `path`, and records it in `stored`, when
    /// given. False when an entry has that name already: the copy stays where it is.
    private static func store(
        _ image: StagedImage, in images: Int32, path: String, recording stored: PublishedImages?
    ) throws(TackError) -> Bool {
        // A file put at the copy's name in its place is not the one checked and hashed, and is not
        // stored under the copy's digest; it is reported as ENOENT. The check narrows the time in
        // which such a change goes unseen; it does not close it.
        switch checkEntry(image.temporary, in: images, against: image.id) {
        case .made: break
        case .replaced: throw .io(operation: "store", path: path, errno: ENOENT)
        case .lookupFailed(let failure): throw .io(operation: "store", path: path, errno: failure)
        }
        guard renameatx_np(images, image.temporary, images, image.name, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { return false }
            throw .io(operation: "store", path: path, errno: errno)
        }
        stored?.record(image.name, id: image.id)
        return true
    }

    /// Checks that the entry at `name` in the images folder `images` is open on is the image of
    /// `digest`: opened there without following a link or waiting on a pipe, a readable regular file
    /// whose bytes have that digest, and still the entry at `name` once they are read. False when the
    /// entry went, or another took its name, before that: what has the name now is not checked. Fails
    /// with io naming `path`, the entry's path: with the error of the open, or of the read, or of the
    /// last lookup, and with EEXIST when the entry is something else. A change made to the file after it
    /// is read goes unseen.
    private static func checkStored(
        _ name: String, in images: Int32, digest: ImageDigest, path: String
    ) throws(TackError) -> Bool {
        let file = openat(images, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else {
            if errno == ENOENT { return false }
            throw .io(operation: "store", path: path, errno: errno)
        }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { throw .io(operation: "store", path: path, errno: errno) }
        guard (info.st_mode & S_IFMT) == S_IFREG, try Self.digest(of: file, path: path) == digest else {
            throw .io(operation: "store", path: path, errno: EEXIST)
        }
        switch checkEntry(name, in: images, against: FileID(info)) {
        case .made: return true
        case .replaced, .lookupFailed(errno: ENOENT): return false
        case .lookupFailed(let failure): throw .io(operation: "store", path: path, errno: failure)
        }
    }

    /// Checks that the image `image` is stored in the images folder `images` is open on, whose path is `folder`, as
    /// `checkStored` checks: fails with image-altered when the entry at its name is gone or is something else.
    static func check(_ image: ImageRef, in images: Int32, at folder: URL) throws(TackError) {
        let name = "\(image.digest).\(image.fileExtension)", path = folder.appending(path: name).filePath
        do throws(TackError) {
            // An entry replaced while it is read is read again.
            while try !checkStored(name, in: images, digest: image.digest, path: path) {
                var info = stat()
                guard fstatat(images, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw .imageAltered(path: path) }
            }
        } catch {
            // Another file, or a link or a folder, is at the name.
            if case .io(_, _, errno: EEXIST) = error { throw .imageAltered(path: path) }
            if case .io(_, _, errno: ELOOP) = error { throw .imageAltered(path: path) }
            throw error
        }
    }

    /// Removes each of `staged` from the images folder `images` is open on, as `discard(_:in:)` removes
    /// one: a copy publish stored or dropped is no longer at its temporary name and is left.
    static func discard(_ staged: [StagedImage], in images: Int32) {
        for image in staged { discard(image, in: images) }
    }

    /// Removes `image`'s copy from the images folder `images` is open on when the entry at its name is
    /// still that copy; an entry another process put at the name is left. The check narrows the time
    /// in which such a change goes unseen; it does not close it.
    private static func discard(_ image: StagedImage, in images: Int32) {
        guard checkEntry(image.temporary, in: images, against: image.id) == .made else { return }
        unlinkat(images, image.temporary, 0)
    }

    private static func stage(_ checked: CheckedSource, in images: Int32, at folder: URL) throws(TackError) -> StagedImage {
        let source = checked.path
        let temporary = ".import-\(UUID().uuidString.lowercased()).tmp"
        let temporaryPath = folder.appending(path: temporary).filePath
        try cloneOrCopy(source, to: temporary, in: images, path: temporaryPath)
        do throws(TackError) {
            // The copy is opened once: what is inspected and hashed is the file checked for its end.
            let descriptor = openat(images, temporary, O_RDONLY | O_CLOEXEC)
            guard descriptor >= 0 else { throw .io(operation: "open", path: temporaryPath, errno: errno) }
            defer { close(descriptor) }
            let id = try FileID(of: descriptor, path: temporaryPath)
            let (type, size) = try withImageSource(
                on: descriptor, path: temporaryPath, options: [kCGImageSourceShouldCache: false] as CFDictionary
            ) { image throws(TackError) in
                try inspect(image, source: source)
            }
            try checkImageEnd(descriptor, path: source)
            guard let fileExtension = UTType(type)?.preferredFilenameExtension,
                  let ref = ImageRef(
                      digest: try digest(of: descriptor, path: temporaryPath), fileExtension: fileExtension.lowercased())
            else { throw .notAnImage(path: source) }
            return StagedImage(temporary: temporary, id: id, ref: ref, size: size, label: checked.request.label)
        } catch {
            unlinkat(images, temporary, 0)
            throw error
        }
    }

    /// Clones `source` (APFS, same volume) to `name` in the images folder `images` is open on; copies
    /// its bytes when cloning is not possible: another volume (EXDEV) or a file system without clones
    /// (ENOTSUP). A copy is fsynced, so the F_FULLFSYNC of board.json that later names it also
    /// persists it. `path` is the copy's path, for the error of a flush that fails.
    private static func cloneOrCopy(_ source: String, to name: String, in images: Int32, path: String) throws(TackError) {
        if clonefileat(AT_FDCWD, source, images, name, 0) == 0 { return }
        let cloneFailure = errno
        guard cloneFailure == EXDEV || cloneFailure == ENOTSUP else {
            throw .io(operation: "copy", path: source, errno: cloneFailure)
        }
        let from = open(source, O_RDONLY | O_CLOEXEC)
        guard from >= 0 else { throw .io(operation: "copy", path: source, errno: errno) }
        defer { close(from) }
        let copy = openat(images, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard copy >= 0 else { throw .io(operation: "copy", path: source, errno: errno) }
        defer { close(copy) }
        guard fcopyfile(from, copy, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
            let copyFailure = errno
            unlinkat(images, name, 0)
            throw .io(operation: "copy", path: source, errno: copyFailure)
        }
        guard fsync(copy) == 0 else {
            let flushFailure = errno
            unlinkat(images, name, 0)
            throw .io(operation: "flush", path: path, errno: flushFailure)
        }
    }

    /// Reads the image type and frame 0's size from the header of the image file `image` is open on;
    /// nil is a file ImageIO opens no image source on, which is not an image. Refuses an image that
    /// is not upright (no orientation means upright) or has a side over the texture limit. Errors
    /// name `source`.
    private static func inspect(_ image: CGImageSource?, source: String) throws(TackError) -> (type: String, size: PixelSize) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let image,
              let type = CGImageSourceGetType(image),
              CGImageSourceGetCount(image) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw .notAnImage(path: source) }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        guard orientation == 1 else { throw .imageNotUpright(path: source, orientation: orientation) }
        guard width <= PixelSize.maxSide, height <= PixelSize.maxSide else {
            throw .imageTooLarge(path: source, width: width, height: height)
        }
        guard let size = PixelSize(width: width, height: height) else { throw .notAnImage(path: source) }
        return (type as String, size)
    }

    /// The SHA-256 of the bytes of the image file `descriptor` is open on, read a part at a time
    /// from its start to its end, wherever its read position is. Errors name `path`.
    private static func digest(of descriptor: Int32, path: String) throws(TackError) -> ImageDigest {
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var offset: off_t = 0
        while true {
            let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, offset) }
            if count < 0 {
                if errno == EINTR { continue }
                throw .io(operation: "read", path: path, errno: errno)
            }
            if count == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            offset += off_t(count)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        // SHA-256 gives 32 bytes, which print as 64 lowercase hex characters.
        return ImageDigest(rawValue: hex)!
    }
}
