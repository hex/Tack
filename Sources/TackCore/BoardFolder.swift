import Darwin
import Foundation

/// A board folder held open while an add runs. Every file of the board the add reads or writes is
/// reached from these descriptors, so it is in the folder the add started on, wherever that
/// folder's path leads by then. `folder` gives the paths that errors name.
struct HeldBoard {
    let folder: BoardFolder
    /// The board folder, open for searching.
    let root: Int32
    /// The board's images folder, open for searching.
    let images: Int32

    fileprivate init(folder: BoardFolder, root: Int32, images: Int32) {
        self.folder = folder
        self.root = root
        self.images = images
    }
}

/// A board on disk: `name.tack/` holding board.json and images/.
public struct BoardFolder: Sendable {
    public static let fileExtension = "tack"

    public let url: URL

    init(url: URL) {
        self.url = url
    }

    public var path: String { url.filePath }
    /// The absolute path of board.json.
    public var boardFile: String { url.appending(path: "board.json").filePath }
    var imagesFolder: URL { url.appending(path: "images", directoryHint: .isDirectory) }

    /// The absolute path of a stored image.
    public func path(of image: ImageRef) -> String {
        url.appending(path: image.path).filePath
    }

    /// Refuses a board path whose name, as given, does not end in .tack.
    private static func checkName(of url: URL) throws(TackError) {
        guard url.pathExtension == fileExtension else { throw .boardNameWithoutExtension(path: url.filePath) }
    }

    /// An image whose stored file's name has the longest extension a stored image's name can have. The
    /// digest is 64 lowercase hex digits and the extension 8 lowercase letters, so both are valid.
    private static let widestImage = ImageRef(
        digest: ImageDigest(rawValue: String(repeating: "f", count: 64))!, fileExtension: "abcdefgh")!

    /// Refuses, as io ENAMETOOLONG for `operation` naming `board`, a board path at which a file the
    /// board stores would have a path no command can look up: one of PATH_MAX bytes or more, counted in
    /// UTF-8, as PATH_MAX counts the terminating NUL. The longest are board.json's, the path of an image
    /// with the longest extension and its thumbnail's, as `boardFile`, `path(of:)` and
    /// `thumbnailPath(of:)` make them; the thumbnail's is the longest of all.
    static func checkStoredPathsFit(at board: String, operation: String) throws(TackError) {
        let folder = BoardFolder(url: URL(filePath: board))
        let stored = [folder.boardFile, folder.path(of: widestImage), folder.thumbnailPath(of: widestImage)]
        guard stored.allSatisfy({ $0.utf8.count < Int(PATH_MAX) }) else {
            throw .io(operation: operation, path: board, errno: ENAMETOOLONG)
        }
    }

    /// `url`'s path through its folder's real path, links on the way resolved as they lead now. Fails
    /// with the system error as io for `operation` naming `path`.
    fileprivate static func realBoardPath(of url: URL, operation: String, path: String) throws(TackError) -> String {
        guard let resolved = realpath(url.deletingLastPathComponent().filePath, nil) else {
            throw .io(operation: operation, path: path, errno: errno)
        }
        defer { free(resolved) }
        let folder = String(cString: resolved)
        // The root folder's real path already ends in the slash that joins a name to it.
        return folder.hasSuffix("/") ? folder + url.lastPathComponent : "\(folder)/\(url.lastPathComponent)"
    }

    /// Refuses a path to an existing board whose real name, links resolved, does not end in .tack;
    /// the error names the resolved path. A path that leads nowhere is board-not-found.
    public static func checkRealName(of url: URL) throws(TackError) {
        guard let resolved = realpath(url.filePath, nil) else {
            if errno == ENOENT { throw .boardNotFound(path: url.filePath) }
            throw .io(operation: "resolve", path: url.filePath, errno: errno)
        }
        defer { free(resolved) }
        try checkName(of: URL(filePath: String(cString: resolved)))
    }

    /// Creates an empty board at revision 0.
    public static func create(at url: URL) throws(TackError) -> BoardFolder {
        try stage(at: url).publish()
        return BoardFolder(url: url)
    }

    /// Builds an empty board at revision 0 in a working folder beside `url`, once `url` has passed
    /// new's name check, nothing has its path, its folder is on a volume Tack can keep a board on, as
    /// `checkSupportedVolume` tells it, and the files the board stores would have paths that can
    /// be looked up, at `url` as given and through its folder's real path, as `checkStoredPathsFit`
    /// tells it, for `publish()` to give it that path. Removes what it made on failure. `failure`, for tests, is asked before each `StageCall` and simulates that
    /// call failing with the errno it gives; nil, or a nil errno, makes the call.
    static func stage(at url: URL, failure: ((StageCall) -> Int32?)? = nil) throws(TackError) -> StagedBoard {
        try checkName(of: url)
        var existing = stat()
        if lstat(url.filePath, &existing) == 0 { throw .boardExists(path: url.filePath) }
        if errno != ENOENT { throw .io(operation: "create", path: url.filePath, errno: errno) }
        // A board built through descriptors can get a board.json whose path is too long for any
        // command to look it up by; such a board is not made.
        let boardFile = url.appending(path: "board.json").filePath
        var probe = stat()
        if lstat(boardFile, &probe) != 0, errno == ENAMETOOLONG {
            throw .io(operation: "create", path: boardFile, errno: ENAMETOOLONG)
        }
        let parent = url.deletingLastPathComponent()
        let parentFolder = Darwin.open(parent.filePath, O_SEARCH | O_DIRECTORY | O_CLOEXEC)
        guard parentFolder >= 0 else { throw .io(operation: "create a board in", path: parent.filePath, errno: errno) }
        defer { close(parentFolder) }
        try checkSupportedVolume(parentFolder, board: url.filePath)
        try checkStoredPathsFit(at: url.filePath, operation: "create")
        // A short path can lead through a link to a folder whose real path is long.
        try checkStoredPathsFit(
            at: try realBoardPath(of: url, operation: "create a board in", path: parent.filePath), operation: "create")
        // Named without the board's name, so a board name of the most bytes a name can have still
        // leaves room for it.
        let staging = parent.appending(path: ".tack-\(UUID().uuidString.lowercased()).creating")
        guard mkdir(staging.filePath, 0o755) == 0 else {
            throw .io(operation: "create a board in", path: parent.filePath, errno: errno)
        }
        // Nothing else proves that the folder at the working folder's path is the one made: without
        // its identity, a failure below leaves it.
        var made = stat()
        let madeFolder = lstat(staging.filePath, &made) == 0 ? FileID(made) : nil
        // The working folder's entries are made, and on failure removed, through this descriptor, so
        // the removal takes nothing from a folder another process puts at the working folder's name.
        let stage: Int32
        if let injected = failure?(.openStage) {
            errno = injected
            stage = -1
        } else {
            stage = Darwin.open(staging.filePath, O_SEARCH | O_CLOEXEC)
        }
        guard stage >= 0 else {
            let failure = errno
            if let madeFolder { removeWorkingFolder(at: staging, ifStill: madeFolder) }
            throw .io(operation: "create a board in", path: parent.filePath, errno: failure)
        }
        var madeImages = false
        do throws(TackError) {
            let folderID = try FileID(of: stage, path: staging.filePath)
            let images = staging.appending(path: "images").filePath
            guard mkdirat(stage, "images", 0o755) == 0 else { throw .io(operation: "create", path: images, errno: errno) }
            madeImages = true
            var imagesEntry = stat()
            let looked: Int32
            if let injected = failure?(.statImages) {
                errno = injected
                looked = -1
            } else {
                looked = fstatat(stage, "images", &imagesEntry, AT_SYMLINK_NOFOLLOW)
            }
            guard looked == 0 else { throw .io(operation: "create", path: images, errno: errno) }
            let boardFile = staging.appending(path: "board.json").filePath
            let boardFileID = try writeNewFile("board.json", in: stage, path: boardFile, contents: BoardFile.encode(.empty))
            return StagedBoard(
                url: url, staging: staging, stage: stage, folder: folderID, images: FileID(imagesEntry), boardFile: boardFileID)
        } catch {
            removeWorkingFolder(stage, at: staging, folder: madeFolder, images: madeImages, boardFile: nil)
            close(stage)
            throw error
        }
    }

    /// Opens an existing board whose real name ends in .tack and checks that its board.json parses,
    /// so a board this library cannot write to is refused before anything is stored in it. Nothing
    /// is created or repaired.
    public static func open(at url: URL) throws(TackError) -> BoardFolder {
        var info = stat()
        guard stat(url.filePath, &info) == 0 else {
            if errno == ENOENT { throw .boardNotFound(path: url.filePath) }
            throw .io(operation: "open", path: url.filePath, errno: errno)
        }
        try checkRealName(of: url)
        let folder = BoardFolder(url: url)
        guard (info.st_mode & S_IFMT) == S_IFDIR, isRegularFile(folder.boardFile) else {
            throw .notABoard(path: url.filePath, missing: "board.json")
        }
        guard isDirectory(folder.imagesFolder.filePath) else {
            throw .notABoard(path: url.filePath, missing: "images folder")
        }
        _ = try folder.read()
        return folder
    }

    /// The board as board.json holds it now.
    public func read() throws(TackError) -> Board {
        try BoardFile.parse(readFile(boardFile), file: boardFile)
    }

    /// Imports the images and appends them to the board as one round, then writes the thumbnail file
    /// of each image the board shows that has no valid one, outside the lock: the board as it stands
    /// after the add, rounds other writers appended included. A thumbnail file not written does not
    /// undo the round: it is returned with its error. A board at `Revision.last` refuses the round
    /// with revision-exhausted: one at it when the add checks the board gets no image stored, and
    /// one that reaches it before the add takes the lock has the images the add stored removed
    /// again, those board.json names excepted.
    ///
    /// The whole add goes to the folder at the board's path when the add starts, once that folder's
    /// real name has passed the .tack check. That folder moved or renamed while the add runs, or a
    /// link to it switched, takes the add with it: the folder then at the path is not written to.
    /// Another folder put in place of its images folder meanwhile fails the add before board.json
    /// names the images it stored. An import's source is looked up by its own path, also one that
    /// goes through the board's path. A board whose folder or images folder is on a volume Tack cannot
    /// keep a board on, as `checkSupportedVolume` tells it, is refused before the add writes anything.
    public func addRound(
        _ imports: [ImportRequest], columns: ColumnCount
    ) throws(TackError) -> (board: Board, round: Round, thumbnailFailures: [ThumbnailFailure]) {
        guard let first = imports.first else { throw .nothingToAdd }
        return try withHeldBoard { () throws(TackError) in
            try CheckedSource(first)
        } body: { (held, board, first) throws(TackError) in
            try append(first, then: imports.dropFirst(), columns: columns, id: .generate(), to: held, checked: board, recording: nil)
        }
    }

    /// Adds `imports` as the round `id` to the board folder `root` is open on, as `addRound(_:columns:)`
    /// adds to the folder at the board's path: the folder is checked the same way from its real name
    /// on, and the board's writer lock is taken through `root`, which stays open. A board that already
    /// holds a round of id `id` is left as it is, its images not imported again: that round is given
    /// back, with the board as board.json holds it and the thumbnail files written as an add writes them.
    /// Each image the add stores is recorded in `stored`, when given, as `ImageImport.publish` records it.
    func addRound(
        _ imports: [ImportRequest], columns: ColumnCount, id: RoundID, in root: Int32, recording stored: PublishedImages?
    ) throws(TackError) -> (board: Board, round: Round, thumbnailFailures: [ThumbnailFailure]) {
        guard let first = imports.first else { throw .nothingToAdd }
        if let added = try withHeldBoard(root: root, beforeImages: {}, body: { (held, board, _) throws(TackError) in
            try roundAdded(id, to: held, checked: board)
        }) {
            return added
        }
        return try withHeldBoard(root: root) { () throws(TackError) in
            try CheckedSource(first)
        } body: { (held, board, first) throws(TackError) in
            try append(first, then: imports.dropFirst(), columns: columns, id: id, to: held, checked: board, recording: stored)
        }
    }

    /// The round of id `id` when `board`, as the board `held` holds was checked, already has it: given
    /// back with the board as board.json holds it now and the thumbnail files an add writes, once the
    /// board has passed `checkSupportedVolumes`. Rounds are never removed, so a board checked with the
    /// round still has it.
    private func roundAdded(
        _ id: RoundID, to held: HeldBoard, checked board: Board
    ) throws(TackError) -> (board: Board, round: Round, thumbnailFailures: [ThumbnailFailure])? {
        guard let round = board.rounds.first(where: { $0.id == id }) else { return nil }
        try checkSupportedVolumes(of: held)
        let current = try read(in: held.root)
        return (current, round, held.writeThumbnails(missingThumbnails(of: current, in: held)))
    }

    /// Refuses a write to the board `held` holds when its folder or its images folder, which can be
    /// another volume mounted there, is on a volume Tack cannot keep a board on, as
    /// `checkSupportedVolume` tells it.
    private func checkSupportedVolumes(of held: HeldBoard) throws(TackError) {
        try checkSupportedVolume(held.root, board: path)
        try checkSupportedVolume(held.images, board: path)
    }

    /// Stores `first` and `rest` in the board `held` holds, appends them as the round `id`, and
    /// writes the missing thumbnail files, as `addRound(_:columns:)` says; `checked` is the board as
    /// its board.json was checked. Each image stored is recorded in `stored`, when given.
    private func append(
        _ first: CheckedSource, then rest: ArraySlice<ImportRequest>, columns: ColumnCount, id: RoundID, to held: HeldBoard,
        checked: Board, recording stored: PublishedImages?
    ) throws(TackError) -> (board: Board, round: Round, thumbnailFailures: [ThumbnailFailure]) {
        try checkSupportedVolumes(of: held)
        let staged = try ImageImport.stage(first, then: rest, in: held.images, at: imagesFolder)
        // A board at the last revision when the add checked it gets no new image names. One that
        // reaches it before the lock is taken refuses the round below, which removes them again.
        guard checked.revision < .last else {
            ImageImport.discard(staged, in: held.images)
            throw .revisionExhausted(board: path)
        }
        try ImageImport.publish(staged, in: held.images, at: imagesFolder, recording: stored)
        let panels = staged.map { image in
            Panel(id: .generate(), label: image.label, image: image.ref, size: image.size)
        }
        // `first` is staged, so `panels` is not empty.
        let appended = Round(id: id, columns: columns, panels: panels)!
        // Read again under the lock: other writers may have appended rounds since the board was checked,
        // and a round of this id is not added twice.
        var existing: Round?
        let board = try rewriteBoard(in: held.root) { current throws(TackError) -> Board? in
            if let round = current.rounds.first(where: { $0.id == id }) {
                existing = round
                return nil
            }
            guard current.revision < .last else {
                try removeUnnamed(staged, of: current, in: held, after: .revisionExhausted(board: path))
                throw .revisionExhausted(board: path)
            }
            // The images went to the folder held.images is open on; another folder at images/ by
            // now lacks them, and board.json would name images its images folder does not hold.
            var stored = stat(), atName = stat()
            guard fstat(held.images, &stored) == 0, fstatat(held.root, "images", &atName, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw .io(operation: "write", path: boardFile, errno: errno)
            }
            guard FileID(stored) == FileID(atName) else { throw .io(operation: "write", path: boardFile, errno: ENOENT) }
            return current.appending(appended)
        }
        return (board, existing ?? appended, held.writeThumbnails(missingThumbnails(of: board, in: held)))
    }

    /// Removes each of `staged` that this add stored and `board`, read under the lock, does not name,
    /// from the images folder `held` holds: an image is this add's while the entry at its digest's name
    /// is the copy it renamed there. Called only for a board at `Revision.last`, on which no round can
    /// land, so no other add can name such an image later. Fails with `error` and the image's path
    /// when a removal fails. The check narrows the time in which a change at the name goes unseen; it
    /// does not close it.
    private func removeUnnamed(_ staged: [StagedImage], of board: Board, in held: HeldBoard, after error: TackError) throws(TackError) {
        let named = Set(board.rounds.flatMap(\.panels).map(\.image))
        for image in staged where !named.contains(image.ref) {
            let name = "\(image.ref.digest).\(image.ref.fileExtension)"
            guard checkEntry(name, in: held.images, against: image.id) == .made else { continue }
            guard unlinkat(held.images, name, 0) == 0 else {
                throw .temporaryNotRemoved(error: error, temporary: imagesFolder.appending(path: name).filePath, errno: errno)
            }
        }
    }

    /// Each image `board` shows whose thumbnail file in the board `held` holds is missing or not valid,
    /// with the size its first panel gives it. A thumbnail file is named by the image's digest alone:
    /// the first panel naming a digest writes it.
    private func missingThumbnails(of board: Board, in held: HeldBoard) -> [(ref: ImageRef, size: PixelSize)] {
        var seen: Set<ImageDigest> = []
        return board.rounds.flatMap(\.panels)
            .filter { seen.insert($0.image.digest).inserted && !held.hasValidThumbnail(of: $0.image, size: $0.size) }
            .map { ($0.image, $0.size) }
    }

    /// Applies `batch` to the board as one transaction, in the folder at the board's path when the
    /// mark starts, as `addRound` does: under the lock, on board.json as other writers left it. A
    /// batch refused at any op writes nothing. Returns the board written and each op's id, in op order.
    public func mark(_ batch: MarkBatch) throws(TackError) -> (board: Board, ids: [MarkID]) {
        try withHeldBoard { held, _ throws(TackError) in
            var ids: [MarkID] = []
            let board = try rewriteBoard(in: held.root) { board throws(TackError) in
                let applied = try batch.apply(to: board, at: path)
                ids = applied.ids
                return applied.board
            }
            return (board, ids)
        }
    }

    /// Writes the thumbnail file of each of `images`, given with the size board.json gives it, in the
    /// folder at the board's path, as an add does. Returns the files not written, in the order of
    /// `images`, each with its error: every one of them when the folder is not a board.
    func writeThumbnails(_ images: [(ref: ImageRef, size: PixelSize)]) -> [ThumbnailFailure] {
        do throws(TackError) {
            return try withHeldBoard { } body: { held, _, _ in held.writeThumbnails(images) }
        } catch {
            return images.map { ThumbnailFailure(image: $0.ref, error: error) }
        }
    }

    /// Runs `body` on this board's folder, held open until `body` ends, and on the board its board.json
    /// held when the folder was checked, read once. Fails as `open(at:)` fails, in the same order, with
    /// the folder's descriptor in place of its path, and with io "open" when its images folder cannot
    /// be opened, a link at images/ included: it is not followed.
    func withHeldBoard<T>(_ body: (HeldBoard, Board) throws(TackError) -> T) throws(TackError) -> T {
        try withHeldBoard { } body: { held, board, _ throws(TackError) in try body(held, board) }
    }

    /// Runs `body` on the folder at the board's path, held open until `body` ends. The folder is
    /// checked through its descriptor as `open(at:)` checks a path, in the same order: its real name,
    /// which is the name the descriptor's folder has, ends in .tack; it holds a board.json that parses
    /// and an images folder. A folder renamed after the name check stays the board it was.
    ///
    /// `beforeImages` runs once the folder has passed those checks and before its images folder is
    /// opened, so what it throws is reported ahead of an images folder that cannot be opened; `body`
    /// gets what it returns, and the board as the board.json checked held it.
    private func withHeldBoard<Checked, T>(
        beforeImages: () throws(TackError) -> Checked, body: (HeldBoard, Board, Checked) throws(TackError) -> T
    ) throws(TackError) -> T {
        // O_SEARCH needs no read permission, which a board's folders may lack.
        let root = Darwin.open(path, O_SEARCH | O_CLOEXEC)
        guard root >= 0 else {
            let failure = errno
            if failure == ENOENT { throw .boardNotFound(path: path) }
            guard failure == ENOTDIR else { throw .io(operation: "open", path: path, errno: failure) }
            try Self.checkRealName(of: url)
            throw .notABoard(path: path, missing: "board.json")
        }
        defer { close(root) }
        return try withHeldBoard(root: root, beforeImages: beforeImages, body: body)
    }

    /// Runs `body` on the board folder `root` is open on, checked and held as
    /// `withHeldBoard(beforeImages:body:)` checks and holds the folder at the board's path, from its
    /// real name on. `root` stays open.
    private func withHeldBoard<Checked, T>(
        root: Int32, beforeImages: () throws(TackError) -> Checked, body: (HeldBoard, Board, Checked) throws(TackError) -> T
    ) throws(TackError) -> T {
        try Self.checkName(of: URL(filePath: realPath(of: root)))
        guard isRegularFile("board.json", in: root) else { throw .notABoard(path: path, missing: "board.json") }
        guard isDirectory("images", in: root) else { throw .notABoard(path: path, missing: "images folder") }
        let board = try read(in: root)
        let checked = try beforeImages()
        // A link at images/ is not followed: the images go into the board's own folder.
        let images = openat(root, "images", O_SEARCH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard images >= 0 else {
            let failure = errno
            throw .io(operation: "open", path: imagesFolder.filePath, errno: failure)
        }
        defer { close(images) }
        return try body(HeldBoard(folder: self, root: root, images: images), board, checked)
    }

    /// The absolute path, links resolved, of the folder `root` is open on, wherever it has moved.
    private func realPath(of root: Int32) throws(TackError) -> String {
        let name = UnsafeMutablePointer<CChar>.allocate(capacity: Int(MAXPATHLEN))
        defer { name.deallocate() }
        guard fcntl(root, F_GETPATH, name) == 0 else { throw .io(operation: "resolve", path: path, errno: errno) }
        return String(cString: name)
    }

    /// The board as the board.json of the folder `root` is open on holds it now.
    private func read(in root: Int32) throws(TackError) -> Board {
        try BoardFile.parse(readFile("board.json", in: root, path: boardFile), file: boardFile)
    }

    /// The board.json of the folder `root` is open on as it is now, its file and its bytes read
    /// through one descriptor, a link followed as `read(in:)` follows it. Errors name board.json.
    func readManifest(in root: Int32) throws(TackError) -> ManifestRead {
        let descriptor = openat(root, "board.json", O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw .io(operation: "open", path: boardFile, errno: errno) }
        defer { close(descriptor) }
        let id = try FileID(of: descriptor, path: boardFile)
        return ManifestRead(id: id, bytes: try readToEnd(descriptor, path: boardFile))
    }

    /// Holding the exclusive lock on the board folder `root` is open on, reads its board.json again,
    /// makes the next board from it with `change`, and replaces board.json with that board: what an add
    /// and a mark write through. `change` runs after that read and before the next board is staged; nil
    /// from it writes nothing. Returns the board written, or the board read when `change` gives nil;
    /// `change` failing writes nothing.
    func rewriteBoard(in root: Int32, _ change: (Board) throws(TackError) -> Board?) throws(TackError) -> Board {
        try withExclusiveLock(on: root) { () throws(TackError) -> Board in
            let manifest = try readManifest(in: root)
            let current = try BoardFile.parse(manifest.bytes, file: boardFile)
            guard let next = try change(current) else { return current }
            let staged = try stageBoardFile(in: root, contents: BoardFile.encode(next), replacing: manifest)
            try publishBoardFile(staged, in: root)
            return next
        }
    }

    /// Runs `body` holding an exclusive flock on the board folder itself, so writers read, change and
    /// write board.json one at a time. No file deleted or replaced inside the folder can split the
    /// lock between two inodes.
    func withExclusiveLock<T>(_ body: () throws(TackError) -> T) throws(TackError) -> T {
        let descriptor = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
        defer { close(descriptor) }
        return try withExclusiveLock(on: descriptor, body)
    }

    /// Runs `body` holding an exclusive flock on the board folder `root` is open on, and releases it
    /// when `body` ends, leaving `root` open.
    func withExclusiveLock<T>(on root: Int32, _ body: () throws(TackError) -> T) throws(TackError) -> T {
        while flock(root, LOCK_EX) != 0 {
            guard errno == EINTR else { throw .io(operation: "lock", path: path, errno: errno) }
        }
        defer { flock(root, LOCK_UN) }
        return try body()
    }

    /// Writes `contents`, the board made from `manifest`, to a temporary file beside the board.json of
    /// the folder `root` is open on, for `publishBoardFile(_:in:)` to rename over board.json, so a
    /// reader or a crash sees either the whole old board or the whole new one. The temporary file is
    /// flushed with F_FULLFSYNC, which also persists the images stored before it. Failures name
    /// board.json.
    func stageBoardFile(in root: Int32, contents: Data, replacing manifest: ManifestRead) throws(TackError) -> StagedBoardFile {
        let temporary = ".board.json.\(UUID().uuidString.lowercased()).tmp"
        do throws(TackError) {
            let written = try writeNewFile(temporary, in: root, path: url.appending(path: temporary).filePath, contents: contents)
            return StagedBoardFile(name: temporary, id: written, replacing: manifest)
        } catch {
            if case .io(_, _, let failure) = error { throw .io(operation: "write", path: boardFile, errno: failure) }
            throw error
        }
    }

    /// Renames `temporary` over the board.json of the folder `root` is open on, and fsyncs the folder:
    /// only while the entry at the temporary's name is the file staged and board.json is the file the
    /// staged board was made from, holding the bytes read then. Another entry at the temporary's name
    /// is left where it is, and a board.json replaced or changed since that read is left as it is with
    /// the staged file removed: either way the write fails with `replaced`. A board.json gone or
    /// unreadable fails it with the system error. Failures name board.json, or the folder for its flush.
    func publishBoardFile(_ temporary: StagedBoardFile, in root: Int32) throws(TackError) {
        // The checks narrow the time in which another process's change goes unseen; a change between
        // the last of them and the rename is still published over.
        switch checkEntry(temporary.name, in: root, against: temporary.id) {
        case .made: break
        case .replaced: throw .replaced(operation: "write", path: boardFile)
        case .lookupFailed(let failure): throw .io(operation: "write", path: boardFile, errno: failure)
        }
        let current: ManifestRead
        do throws(TackError) {
            current = try readManifest(in: root)
        } catch {
            removeStaged(temporary, in: root)
            if case .io(_, _, let failure) = error { throw .io(operation: "write", path: boardFile, errno: failure) }
            throw error
        }
        guard current.id == temporary.replacing.id, current.bytes == temporary.replacing.bytes else {
            removeStaged(temporary, in: root)
            throw .replaced(operation: "write", path: boardFile)
        }
        guard renameat(root, temporary.name, root, "board.json") == 0 else {
            let failure = errno
            removeStaged(temporary, in: root)
            throw .io(operation: "write", path: boardFile, errno: failure)
        }
        guard fsync(root) == 0 else { throw .io(operation: "flush", path: path, errno: errno) }
    }

    /// Removes `temporary` from the folder `root` is open on while the entry at its name is still the
    /// file staged.
    private func removeStaged(_ temporary: StagedBoardFile, in root: Int32) {
        if checkEntry(temporary.name, in: root, against: temporary.id) == .made { unlinkat(root, temporary.name, 0) }
    }
}

/// A call `BoardFolder.stage(at:failure:)` makes that a test can make fail.
enum StageCall {
    /// The open of the working folder just made.
    case openStage
    /// The lookup of the images folder just made in it.
    case statImages
}

/// An empty board built in a working folder beside the path it is to have. Holds the working folder
/// open until `publish()` renames it to that path, or until it is dropped unpublished.
struct StagedBoard: ~Copyable {
    /// The path the board is to have.
    let url: URL
    /// The working folder's path.
    let staging: URL
    private let stage: Int32
    private let folder: FileID
    private let images: FileID
    private let boardFile: FileID

    fileprivate init(url: URL, staging: URL, stage: Int32, folder: FileID, images: FileID, boardFile: FileID) {
        self.url = url
        self.staging = staging
        self.stage = stage
        self.folder = folder
        self.images = images
        self.boardFile = boardFile
    }

    deinit { close(stage) }

    /// Renames the working folder to the board's path, which it takes only while nothing has it and the
    /// files the board stores would still have paths that can be looked up through its folder's real
    /// path, as `BoardFolder.checkStoredPathsFit` tells it. On failure removes only the entries new made
    /// in the working folder, board.json only while it is still the file written, then the folder at
    /// the working folder's path if it is empty.
    consuming func publish() throws(TackError) {
        do throws(TackError) {
            // A name taken meanwhile is refused as it is when new starts, ahead of any other change.
            var existing = stat()
            if lstat(url.filePath, &existing) == 0 { throw .boardExists(path: url.filePath) }
            if errno != ENOENT { throw .io(operation: "create", path: url.filePath, errno: errno) }
            // The rename publishes whatever folder has the working folder's name: it must be the one
            // built here, still holding the images folder and board.json made in it. The check
            // narrows the time in which another process's change goes unseen; it does not close it.
            // Another entry in place of one made is reported as ENOENT, as export reports it.
            var named = stat()
            guard lstat(staging.filePath, &named) == 0 else { throw .io(operation: "create", path: staging.filePath, errno: errno) }
            guard FileID(named) == folder else { throw .io(operation: "create", path: url.filePath, errno: ENOENT) }
            for (name, id) in [("images", images), ("board.json", boardFile)] {
                switch checkEntry(name, in: stage, against: id) {
                case .made: continue
                case .replaced: throw .io(operation: "create", path: url.filePath, errno: ENOENT)
                case .lookupFailed(let failure): throw .io(operation: "create", path: staging.appending(path: name).filePath, errno: failure)
                }
            }
            // A folder above the board's renamed since the board was staged can lengthen its real path.
            try BoardFolder.checkStoredPathsFit(
                at: try BoardFolder.realBoardPath(of: url, operation: "create", path: url.filePath), operation: "create")
            // RENAME_EXCL refuses to replace anything that appeared at the path since the check above.
            guard renamex_np(staging.filePath, url.filePath, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw .boardExists(path: url.filePath) }
                throw .io(operation: "create", path: url.filePath, errno: errno)
            }
        } catch {
            removeWorkingFolder(stage, at: staging, folder: folder, images: true, boardFile: boardFile)
            throw error
        }
    }
}

/// A new board.json written under a temporary name beside board.json, not yet renamed over it.
struct StagedBoardFile {
    /// Its name in the board folder.
    let name: String
    /// The file written, the only one at that name renamed over board.json.
    let id: FileID
    /// The board.json the new one was made from, as the read under the writer lock found it.
    let replacing: ManifestRead
}

/// A board.json as one read of it found it.
struct ManifestRead {
    /// The file read.
    let id: FileID
    /// Its bytes, whole, as read.
    let bytes: Data
}

/// Removes from the working folder `stage` is open on the entries new made in it: its images folder
/// when `images` is true and board.json while it is still the file `boardFile` identifies. Then
/// removes the folder at the working folder's path `staging` as `removeWorkingFolder(at:ifStill:)`
/// does, when `folder` is known.
private func removeWorkingFolder(_ stage: Int32, at staging: URL, folder: FileID?, images: Bool, boardFile: FileID?) {
    if let boardFile, checkEntry("board.json", in: stage, against: boardFile) == .made { unlinkat(stage, "board.json", 0) }
    if images { unlinkat(stage, "images", AT_REMOVEDIR) }
    if let folder { removeWorkingFolder(at: staging, ifStill: folder) }
}

/// Removes the folder at the working folder's path `staging` while that path, a link not followed,
/// leads to the folder `folder` identifies, and it is empty: rmdir removes no folder that holds
/// anything. Another folder put at that path stays, empty or not. One put there between the check
/// and the rmdir goes unseen, and an empty one is removed.
private func removeWorkingFolder(at staging: URL, ifStill folder: FileID) {
    var named = stat()
    guard lstat(staging.filePath, &named) == 0, FileID(named) == folder else { return }
    rmdir(staging.filePath)
}

/// Whether `name`, looked up in the folder `directory` is open on, is a regular file, links followed.
private func isRegularFile(_ name: String, in directory: Int32 = AT_FDCWD) -> Bool {
    var info = stat()
    return fstatat(directory, name, &info, 0) == 0 && (info.st_mode & S_IFMT) == S_IFREG
}

/// Whether `name`, looked up in the folder `directory` is open on, is a folder, links followed.
private func isDirectory(_ name: String, in directory: Int32 = AT_FDCWD) -> Bool {
    var info = stat()
    return fstatat(directory, name, &info, 0) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
}
