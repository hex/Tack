import CryptoKit
import Darwin
import Foundation

/// A board Save As copied: the copy at `board` holds the original's board as it was at `revision`,
/// which other writers may have moved past since.
public struct BoardCopied: Equatable, Sendable {
    public let board: URL
    public let revision: Revision
    /// Why the destination's folder could not be flushed once the copy was in place: the copy stands,
    /// but may not survive a power loss.
    public let flushFailed: TackError?
    /// Why the hidden folder the copy was built in could not be removed once the copy was in place:
    /// the copy stands.
    public let stagingLeft: TackError?
}

/// Why Save As refused to copy a board.
public enum CopyProblem: Equatable, Sendable {
    /// An image the board names is not in its images folder.
    case imageMissing
    /// An image the board names is a link, a folder or another kind of entry, not a file.
    case imageNotAFile
    /// An image's bytes do not have the digest its name gives: they hash to `found`.
    case imageAltered(found: String)
    /// The copy, read back before it is put in place, is not the board copied.
    case copyDiffers
    /// The board's path leads to a link or a file, not a board's folder.
    case sourceNotAFolder
    /// The board's board.json is a link, a folder or another kind of entry, not a file.
    case boardFileNotAFile
}

extension DraftStore {
    /// Save As: copies the board at `source` to `destination`, whose name must end in .tack and be
    /// free, outside any board and the draft store. The board is read once under its writer lock, so
    /// the copy holds one revision whole while other writers go on; each image it names is copied
    /// once, from the images folder held open, refused when it is missing, not a file or not the
    /// bytes its digest names. Thumbnails, which are made again on demand, and any other entry are
    /// left out. The copy is built in a hidden folder beside the destination, on its volume, read back
    /// and compared, and put in place by one rename that replaces nothing; the original is not
    /// changed. A destination on a volume Tack cannot keep a board on, as `checkSupportedVolume` tells
    /// it, is refused before anything is written there. A destination at which a file the copy stores would have a path too long to look up,
    /// as given or through its folder's real path, is refused as `BoardDestination.checkStoredPathsFit`
    /// refuses it. A refused copy leaves nothing at the destination.
    public func copyBoard(at source: URL, to destination: ConfirmedDestination) throws(DraftStoreError) -> BoardCopied {
        try copy(to: destination) { () throws(DraftStoreError) in try CopySource(source) }
    }

    /// Save As of the board `capture` opens and reads, run once `destination` has passed its checks.
    func copy(to destination: ConfirmedDestination, from capture: () throws(DraftStoreError) -> CopySource) throws(DraftStoreError) -> BoardCopied {
        try BoardDestination.with(destination) { (destination) throws(DraftStoreError) in
            try destination.checkPlacement(outside: self)
            try destination.checkFree()
            try tack { () throws(TackError) in try checkSupportedVolume(destination.folder, board: destination.path) }
            try destination.checkStoredPathsFit(resolved: try destination.resolvedPath(), operation: "copy")
            let captured = try capture()
            let staged = try StagedCopy(of: captured, in: destination)
            let published = try staged.publish(outside: self)
            return BoardCopied(
                board: published.board, revision: captured.board.revision, flushFailed: published.flushFailed,
                stagingLeft: staged.removeStaging())
        }
    }
}

/// A board being copied: its folder and images folder held open, and its board as read under its
/// writer lock.
final class CopySource {
    let folder: BoardFolder
    /// The board folder, open for reading.
    let root: Int32
    /// The board's images folder, open for searching.
    let images: Int32
    let board: Board

    /// Opens the board folder at `url`, not following a link in its place, and reads it as
    /// `init(root:folder:)` does.
    convenience init(_ url: URL) throws(DraftStoreError) {
        let path = url.filePath
        let root = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else {
            switch errno {
            case ENOENT: throw .tack(.boardNotFound(path: path))
            // O_NOFOLLOW with O_DIRECTORY refuses a link with ENOTDIR, or ELOOP.
            case ENOTDIR, ELOOP: throw .copyRefused(path: path, .sourceNotAFolder)
            case let failure: throw .tack(.io(operation: "open", path: path, errno: failure))
            }
        }
        try self.init(root: root, folder: BoardFolder(url: url))
    }

    /// Takes `root`, open on the board folder `folder` names, and closes it when done: checks that
    /// the folder's real name ends in .tack and that its images folder is a folder, not reached
    /// through a link, then reads its board.json through `root` under the board's writer lock, only
    /// once it is a regular file, not a link.
    init(root: Int32, folder: BoardFolder) throws(DraftStoreError) {
        let path = folder.path
        let images: Int32
        do throws(DraftStoreError) {
            let real = try realPath(of: root, path: path)
            guard URL(filePath: real).pathExtension == BoardFolder.fileExtension else {
                throw .tack(.boardNameWithoutExtension(path: real))
            }
            // O_SEARCH needs no read permission, which a board's folders may lack.
            images = openat(root, "images", O_SEARCH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard images >= 0 else {
                switch errno {
                // O_NOFOLLOW with O_DIRECTORY refuses a link with ENOTDIR, or ELOOP.
                case ENOENT, ENOTDIR, ELOOP: throw .tack(.notABoard(path: path, missing: "images folder"))
                case let failure: throw .tack(.io(operation: "open", path: "\(path)/images", errno: failure))
                }
            }
        } catch {
            close(root)
            throw error
        }
        do throws(DraftStoreError) {
            board = try readBoardFile(of: folder, in: root)
        } catch {
            close(images)
            close(root)
            throw error
        }
        self.folder = folder
        self.root = root
        self.images = images
    }

    deinit {
        close(images)
        close(root)
    }
}

/// The board as the board.json of the board folder `root` is open on holds it, read under the board's
/// writer lock, taken through `root`, only once board.json is a regular file reached without a link.
private func readBoardFile(of folder: BoardFolder, in root: Int32) throws(DraftStoreError) -> Board {
    let boardFile = folder.boardFile
    let read = try tack { () throws(TackError) -> RegularFile in
        try folder.withExclusiveLock(on: root) { () throws(TackError) -> RegularFile in
            try readRegularFile("board.json", in: root, path: boardFile)
        }
    }
    switch read {
    case .missing: throw .tack(.notABoard(path: folder.path, missing: "board.json"))
    case .notAFile: throw .copyRefused(path: boardFile, .boardFileNotAFile)
    case .contents(let data, _): return try tack { () throws(TackError) in try BoardFile.parse(data, file: boardFile) }
    }
}

/// A copy of a board built in a hidden folder in the destination's folder, not yet in place. Every
/// folder it makes is held open from its creation, and every file it writes is known by its name and
/// inode, so removing the copy removes only what it made.
final class StagedCopy {
    let destination: BoardDestination
    /// The hidden folder's name in the destination's folder.
    let stagingName: String
    /// The hidden folder, open.
    let staging: Int32
    let stagingInode: UInt64
    /// The copy's board folder, named as the destination, in the hidden folder, open.
    let board: Int32
    let boardInode: UInt64
    /// The copy's images folder, open.
    let images: Int32
    let imagesInode: UInt64
    /// Each image file the copy wrote in its images folder, by name, with its inode.
    private(set) var imageFiles: [String: UInt64] = [:]
    /// The inode of the board.json the copy wrote, once written.
    private(set) var boardFileInode: UInt64?
    /// The board the copy holds: the source's, as read.
    let expected: Board
    var stagingPath: String { "\(destination.folderPath)/\(stagingName)" }
    var boardPath: String { "\(stagingPath)/\(destination.name)" }

    /// Builds the copy of `source` in a new hidden folder in `destination`'s folder; on failure,
    /// removes what it made.
    init(of source: CopySource, in destination: BoardDestination) throws(DraftStoreError) {
        self.destination = destination
        expected = source.board
        stagingName = ".tack-\(UUID().uuidString.lowercased()).copying"
        let stagingPath = "\(destination.folderPath)/\(stagingName)"
        (staging, stagingInode) = try makeFolder(stagingName, in: destination.folder, mode: 0o700, path: stagingPath)
        do throws(DraftStoreError) {
            (board, boardInode) = try makeFolder(destination.name, in: staging, mode: 0o755, path: "\(stagingPath)/\(destination.name)")
        } catch {
            unlinkat(destination.folder, stagingName, AT_REMOVEDIR)
            close(staging)
            throw error
        }
        do throws(DraftStoreError) {
            (images, imagesInode) = try makeFolder("images", in: board, mode: 0o755, path: "\(stagingPath)/\(destination.name)/images")
        } catch {
            unlinkat(staging, destination.name, AT_REMOVEDIR)
            unlinkat(destination.folder, stagingName, AT_REMOVEDIR)
            close(board)
            close(staging)
            throw error
        }
        do throws(DraftStoreError) {
            try build(source)
        } catch {
            throw discard(after: error)
        }
    }

    deinit {
        close(images)
        close(board)
        close(staging)
    }

    /// Writes the copy's files: each image `source`'s board names, once, then board.json; reads the
    /// copy back and compares it with that board; flushes what it wrote.
    private func build(_ source: CopySource) throws(DraftStoreError) {
        var copied: Set<ImageRef> = []
        for panel in source.board.rounds.flatMap(\.panels) where copied.insert(panel.image).inserted {
            try copyImage(panel.image, from: source)
        }
        let boardFile = "\(boardPath)/board.json"
        try tack { () throws(TackError) in _ = try writeNewFile("board.json", in: board, path: boardFile, contents: BoardFile.encode(source.board)) }
        var info = stat()
        guard fstatat(board, "board.json", &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw .tack(.io(operation: "stat", path: boardFile, errno: errno)) }
        boardFileInode = UInt64(info.st_ino)
        let staged = URL(filePath: "\(try realPath(of: staging, path: stagingPath))/\(destination.name)")
        let reread = try tack { () throws(TackError) in try BoardFolder.open(at: staged).read() }
        guard reread == source.board else { throw .copyRefused(path: boardPath, .copyDiffers) }
        for (descriptor, path) in [(images, "\(boardPath)/images"), (board, boardPath), (staging, stagingPath)] {
            guard fsync(descriptor) == 0 else { throw .tack(.io(operation: "flush", path: path, errno: errno)) }
        }
    }

    /// Copies the stored image `image` from `source`'s images folder into the copy's: only a regular
    /// file, reached without a link, whose bytes, as copied, have the digest its name gives.
    private func copyImage(_ image: ImageRef, from source: CopySource) throws(DraftStoreError) {
        let folder = "\(boardPath)/images"
        let name = "\(image.digest.rawValue).\(image.fileExtension)"
        let sourcePath = source.folder.path(of: image)
        let from = openat(source.images, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard from >= 0 else {
            switch errno {
            case ENOENT: throw .copyRefused(path: sourcePath, .imageMissing)
            case ELOOP: throw .copyRefused(path: sourcePath, .imageNotAFile)
            case let failure: throw .tack(.io(operation: "open", path: sourcePath, errno: failure))
            }
        }
        defer { close(from) }
        var info = stat()
        guard fstat(from, &info) == 0 else { throw .tack(.io(operation: "stat", path: sourcePath, errno: errno)) }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw .copyRefused(path: sourcePath, .imageNotAFile) }
        let copyPath = "\(folder)/\(name)"
        let copy = openat(images, name, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard copy >= 0 else { throw .tack(.io(operation: "create", path: copyPath, errno: errno)) }
        defer { close(copy) }
        guard fstat(copy, &info) == 0 else { throw .tack(.io(operation: "stat", path: copyPath, errno: errno)) }
        imageFiles[name] = UInt64(info.st_ino)
        guard fcopyfile(from, copy, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
            throw .tack(.io(operation: "copy", path: sourcePath, errno: errno))
        }
        let found = try tack { () throws(TackError) in try sha256(of: copy, path: copyPath) }
        guard found == image.digest.rawValue else { throw .copyRefused(path: sourcePath, .imageAltered(found: found)) }
    }

    /// Puts the copy in place, once the destination's placement outside any board and `store` has
    /// passed again and the copy is unchanged: renames it from the hidden folder to the destination,
    /// refusing to replace anything there, then flushes the destination's folder. Gives the board's
    /// path through the destination folder's real path, resolved after the copy is checked and just
    /// before the rename, where `BoardDestination.checkStoredPathsFit` must pass it, and why the flush
    /// failed, which names the destination's folder as given: the copy is in place all the same. A
    /// refused copy removes what it made.
    @discardableResult
    func publish(outside store: DraftStore) throws(DraftStoreError) -> (board: URL, flushFailed: TackError?) {
        let board: URL
        do throws(DraftStoreError) {
            try destination.checkPlacement(outside: store)
            try checkUnchanged()
            let resolved = try destination.resolvedPath()
            try destination.checkStoredPathsFit(resolved: resolved, operation: "copy")
            board = URL(filePath: resolved)
        } catch {
            throw discard(after: error)
        }
        guard renameatx_np(staging, destination.name, destination.folder, destination.name, UInt32(RENAME_EXCL)) == 0 else {
            let failure = errno
            let error: DraftStoreError = failure == EEXIST
                ? .tack(.boardExists(path: destination.path))
                : .tack(.io(operation: "move", path: destination.path, errno: failure))
            throw discard(after: error)
        }
        guard fsync(destination.folder) == 0 else { return (board, .io(operation: "flush", path: destination.folderPath, errno: errno)) }
        return (board, nil)
    }

    /// Checks that the copy is still what `build` wrote and checked, through the folders held open:
    /// the board folder at its name in the hidden folder, holding board.json and images only; the
    /// images folder holding the images written and nothing else, each still the file written, a
    /// regular file whose bytes, read again through the images folder without following a link or
    /// waiting on a pipe, have the digest its name gives, and still at its name after that read; and
    /// board.json the file written, reading as the board copied. Fails with copy-differs otherwise,
    /// and with io when an image cannot be opened or read. A change made after an image was read
    /// goes unseen.
    private func checkUnchanged() throws(DraftStoreError) {
        let differs = DraftStoreError.copyRefused(path: boardPath, .copyDiffers)
        guard leads(destination.name, in: staging, to: boardInode), let boardFileInode else { throw differs }
        let boardFile = "\(boardPath)/board.json"
        let folder = try tack { () throws(TackError) in try entries(of: board, path: boardPath) }
        guard folder.sorted() == ["board.json", "images"], leads("images", in: board, to: imagesInode),
              leads("board.json", in: board, to: boardFileInode)
        else { throw differs }
        let names = try tack { () throws(TackError) in try entries(of: images, path: "\(boardPath)/images") }
        guard names.sorted() == imageFiles.keys.sorted(), imageFiles.allSatisfy({ leads($0.key, in: images, to: $0.value) }) else {
            throw differs
        }
        for (name, inode) in imageFiles.sorted(by: { $0.key < $1.key }) {
            guard try holdsDigest(name, inode: inode), leads(name, in: images, to: inode) else { throw differs }
        }
        guard case .contents(let data, _) = try tack({ () throws(TackError) in try readRegularFile("board.json", in: board, path: boardFile) }),
              try tack({ () throws(TackError) in try BoardFile.parse(data, file: boardFile) }) == expected,
              leads("board.json", in: board, to: boardFileInode)
        else { throw differs }
    }

    /// Whether the image file `name` in the copy's images folder, opened through that folder without
    /// following a link or waiting on a pipe, is a regular file of inode `inode` whose bytes have the
    /// digest its name gives, the part before its first dot. Errors name the file.
    private func holdsDigest(_ name: String, inode: UInt64) throws(DraftStoreError) -> Bool {
        let path = "\(boardPath)/images/\(name)"
        let file = openat(images, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else {
            switch errno {
            case ENOENT, ELOOP: return false
            case let failure: throw .tack(.io(operation: "open", path: path, errno: failure))
            }
        }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { throw .tack(.io(operation: "stat", path: path, errno: errno)) }
        guard (info.st_mode & S_IFMT) == S_IFREG, UInt64(info.st_ino) == inode else { return false }
        let digest = name.prefix { $0 != "." }
        return try tack { () throws(TackError) in try sha256(of: file, path: path) } == digest
    }

    /// Removes the hidden folder, empty once the copy is in place; gives why it could not.
    func removeStaging() -> TackError? {
        guard holdsStaging() else { return .io(operation: "remove", path: stagingPath, errno: ENOTDIR) }
        guard unlinkat(destination.folder, stagingName, AT_REMOVEDIR) == 0 else {
            return .io(operation: "remove", path: stagingPath, errno: errno)
        }
        return nil
    }

    /// Removes what the copy made after `failure`: each file it wrote and each folder it made, each
    /// only while its name still leads to it, through the folders held open; then the hidden folder,
    /// once it holds nothing else. Gives the error to report: `failure`, or `failure` with what was
    /// left and why.
    private func discard(after failure: DraftStoreError) -> DraftStoreError {
        let name = destination.name
        var removals: [TackError?] = imageFiles.sorted { $0.key < $1.key }.map { image in
            removeEntry(image.key, in: images, inode: image.value, path: "\(boardPath)/images/\(image.key)")
        }
        if let boardFileInode {
            removals.append(removeEntry("board.json", in: board, inode: boardFileInode, path: "\(boardPath)/board.json"))
        }
        removals.append(removeEntry("images", in: board, inode: imagesInode, path: "\(boardPath)/images"))
        removals.append(removeEntry(name, in: staging, inode: boardInode, path: boardPath))
        if let removal = removals.compactMap({ $0 }).first { return .leftBehind(failure, folder: stagingPath, .removalFailed(removal)) }
        guard holdsStaging() else { return .leftBehind(failure, folder: stagingPath, .folderReplaced) }
        do throws(TackError) {
            let left = try leftEntries()
            guard left.isEmpty else { return .leftBehind(failure, folder: stagingPath, .unknownEntries(left)) }
        } catch {
            return .leftBehind(failure, folder: stagingPath, .removalFailed(error))
        }
        guard unlinkat(destination.folder, stagingName, AT_REMOVEDIR) == 0 else {
            return .leftBehind(failure, folder: stagingPath, .removalFailed(.io(operation: "remove", path: stagingPath, errno: errno)))
        }
        return failure
    }

    /// The entries left in the hidden folder that the copy did not make, by their paths in it: in the
    /// copy's board folder and images folder too while their names still lead to them.
    private func leftEntries() throws(TackError) -> [String] {
        let name = destination.name
        var left: [String] = []
        for entry in try entries(of: staging, path: stagingPath) {
            guard entry == name, leads(entry, in: staging, to: boardInode) else {
                left.append(entry)
                continue
            }
            for inside in try entries(of: board, path: boardPath) {
                guard inside == "images", leads(inside, in: board, to: imagesInode) else {
                    left.append("\(name)/\(inside)")
                    continue
                }
                left += try entries(of: images, path: "\(boardPath)/images").map { "\(name)/images/\($0)" }
            }
        }
        return left.sorted()
    }

    /// Whether the hidden folder's name still leads to the folder this copy made, links not followed.
    private func holdsStaging() -> Bool {
        leads(stagingName, in: destination.folder, to: stagingInode)
    }
}

/// Makes the folder `name` in the folder `parent` is open on, with `mode`, and opens it; gives its
/// descriptor and inode. Errors name `path`.
private func makeFolder(_ name: String, in parent: Int32, mode: mode_t, path: String) throws(DraftStoreError) -> (Int32, UInt64) {
    guard mkdirat(parent, name, mode) == 0 else { throw .tack(.io(operation: "create", path: path, errno: errno)) }
    let descriptor = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    var info = stat()
    guard descriptor >= 0, fstat(descriptor, &info) == 0 else {
        let failure = errno
        if descriptor >= 0 { close(descriptor) }
        unlinkat(parent, name, AT_REMOVEDIR)
        throw .tack(.io(operation: "open", path: path, errno: failure))
    }
    return (descriptor, UInt64(info.st_ino))
}

/// Whether `name`, in the folder `parent` is open on, is the entry of inode `inode`, links not followed.
private func leads(_ name: String, in parent: Int32, to inode: UInt64) -> Bool {
    var info = stat()
    return fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && UInt64(info.st_ino) == inode
}

/// Removes `name`, a file or an empty folder, from the folder `parent` is open on while it is still
/// the entry of inode `inode`, links not followed. An entry that is gone or another is left; a folder
/// holding something stays, for its caller to name what. Gives why a removal failed otherwise.
private func removeEntry(_ name: String, in parent: Int32, inode: UInt64, path: String) -> TackError? {
    var info = stat()
    guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0, UInt64(info.st_ino) == inode else { return nil }
    let isFolder = (info.st_mode & S_IFMT) == S_IFDIR
    guard unlinkat(parent, name, isFolder ? AT_REMOVEDIR : 0) == 0 else {
        if isFolder && errno == ENOTEMPTY { return nil }
        return .io(operation: "remove", path: path, errno: errno)
    }
    return nil
}

/// The SHA-256 of the bytes of the file `descriptor` is open on, from its start to its end, as 64
/// lowercase hex characters. Errors name `path`.
private func sha256(of descriptor: Int32, path: String) throws(TackError) -> String {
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
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}
