import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What an export draws.
public enum ExportSelection: Hashable, Sendable {
    /// The whole board, scaled to `width` pixels wide.
    case board(width: ExportWidth)
    /// One panel's image at its own size.
    case panel(PanelID)
}

/// The limits on the size of a whole-board export. A panel export is as large as its image.
public enum ExportLimits {
    public static let maxSide = 65536
    /// 256 MiB of 8-bit RGBA.
    public static let maxPixels = 67_108_864
}

/// The width of a whole-board export in pixels: from 1 to `ExportLimits.maxSide`.
public struct ExportWidth: Hashable, Sendable {
    public let value: Int

    public init?(_ value: Int) {
        guard (1...ExportLimits.maxSide).contains(value) else { return nil }
        self.value = value
    }
}

/// What an export wrote: its PNG's size, and the revision of the board it drew.
public struct ExportReceipt: Sendable {
    public let width: Int
    public let height: Int
    public let revision: Revision
}

extension BoardFolder {
    /// Draws this board into a PNG at `output`, in sRGB over the canvas colour, without the app: the
    /// whole board scaled to a width, each panel's image and then its label as the layout places them,
    /// or one panel's image at its own size, flattened as the app's thumbnails are. Unless
    /// `drawingMarks` is false, the board's marks are drawn over that, as `MarkPainter` draws them: in a
    /// panel export, that panel's marks and the board's, cropped to its image. Each image is read
    /// from its stored file at full size, never from a thumbnail file. It draws from one read of
    /// board.json, made without a lock, so the PNG shows the board as one revision held it, whatever
    /// lands while it draws.
    ///
    /// The PNG is written to a temporary file beside `output` and renamed to it only when no entry has
    /// that name, so a reader finds the whole PNG or nothing. Nothing is written inside the board
    /// folder: before drawing, before the temporary file is made and before the rename, export walks
    /// up from the folder `output` names through every folder above it to the root, comparing each
    /// with the board folder by device and inode. Just before the rename, the board's path must still
    /// lead to the board folder that was read.
    ///
    /// Fails, in this order:
    /// - as `open(at:)` does, checking the folder again through its descriptor, or with io "open"
    ///   naming its images folder;
    /// - with empty-board, panel-not-found or export-too-large, then, unless `drawingMarks` is false,
    ///   export-render for the first mark the export draws whose box, its points grown by its width or a
    ///   note's box, reaches the PNG and that is too large to draw at the export's scale, also when its
    ///   ink stops short of the PNG;
    /// - with io "open" naming the folder `output` names when it cannot be opened, or io "stat" naming
    ///   the board when its folder cannot be looked up through its descriptor;
    /// - with output-in-board, or io "stat" or "open" naming a folder on the walk up from the output's;
    /// - with output-exists, or io "open" naming the output when its name cannot be looked up;
    /// - with export-render when Core Graphics makes no bitmap, a stored image's error in board order,
    ///   and export-render again when the drawn bitmap gives no image;
    /// - publishing: output-in-board again, or io for its walk; io "create" naming the output; io
    ///   "stat" naming the temporary file when the file just made cannot be looked up; export-encode
    ///   when ImageIO makes no data consumer or PNG destination; io "write" naming the output;
    ///   export-encode when ImageIO does not finish the PNG; io "close" naming the output;
    ///   output-in-board again, or io for its walk; board-not-found when the board's path leads to
    ///   another folder or nowhere, or io "open" naming that path when it cannot be looked up; io
    ///   "stat" or "rename" naming the temporary file when it cannot be looked up or another entry has
    ///   its name; output-exists, or io "store" naming the output when the rename fails otherwise.
    ///
    /// A failure once the temporary file exists removes it when it is still the file this export made.
    /// When that removal fails, or the file just made cannot be looked up, the error's message ends
    /// with the temporary file's path and why it was left.
    public func export(_ selection: ExportSelection, drawingMarks: Bool, to output: URL) throws(TackError) -> ExportReceipt {
        try withHeldBoard { held, read throws(TackError) in
            let plan = try ExportPlan(board: read, selection: selection, drawingMarks: drawingMarks, boardPath: held.folder.path)
            return try withOutputFolder(output) { folder throws(TackError) in
                let root = try FileID(of: held.root, path: held.folder.path)
                try folder.checkOutside(board: root, path: held.folder.path)
                try folder.checkAbsent()
                let image = try plan.render(from: held)
                try folder.publish(image, board: root, path: held.folder.path)
                return ExportReceipt(width: plan.width, height: plan.height, revision: read.revision)
            }
        }
    }
}

/// What an export draws and the size of its PNG, worked out from the board before any stored image is
/// read or the output bitmap is made.
private struct ExportPlan {
    enum Drawing {
        /// Every placement of `layout`, scaled by `scale` output pixels per scene pixel.
        case board(BoardLayout, scale: Double)
        /// One panel's image, filling the PNG.
        case panel(Panel)
    }

    let drawing: Drawing
    /// The board's marks, drawn over the images and labels; nil to leave them out.
    let marks: MarkPainter?
    let width: Int
    let height: Int

    /// Fails with empty-board for a whole-board export of a board with no panels, panel-not-found for
    /// a panel the board does not have, export-too-large for a whole-board export past the limits, and
    /// then, unless `drawingMarks` is false, as `MarkPainter` does for a mark too large to draw.
    /// `boardPath` is the board's path, for errors.
    init(board: Board, selection: ExportSelection, drawingMarks: Bool, boardPath: String) throws(TackError) {
        switch selection {
        case .board(let width):
            let layout = BoardLayout(board: board)
            guard !layout.placements.isEmpty else { throw .emptyBoard(board: boardPath) }
            // The layout places everything at whole scene pixels.
            let boundsWidth = Int(layout.bounds.size.width)
            let boundsHeight = Int(layout.bounds.size.height)
            // width x boundsHeight / boundsWidth to the nearest whole pixel, ties up, in integers. A
            // panel adds at most 16,664 px of height, so the product overflows only for billions of panels.
            let height = max(1, (2 * width.value * boundsHeight + boundsWidth) / (2 * boundsWidth))
            guard height <= ExportLimits.maxSide, width.value * height <= ExportLimits.maxPixels else {
                throw .exportTooLarge(width: width.value, height: height)
            }
            let scale = Double(width.value) / Double(boundsWidth)
            self.init(
                drawing: .board(layout, scale: scale),
                marks: drawingMarks
                    ? try MarkPainter(
                        marks: board.marks, layout: layout, origin: ScenePoint(x: 0, y: 0), scale: scale, width: width.value,
                        height: height)
                    : nil,
                width: width.value, height: height)
        case .panel(let id):
            let layout = BoardLayout(board: board)
            guard let placement = layout.placements.first(where: { $0.panel.id == id }) else {
                throw .panelNotFound(id: id, board: boardPath)
            }
            let panel = placement.panel
            self.init(
                drawing: .panel(panel),
                // The board's marks are cropped to the image; another panel's marks are left out.
                marks: drawingMarks
                    ? try MarkPainter(
                        marks: board.marks.filter { $0.panel == nil || $0.panel == id }, layout: layout,
                        origin: placement.imageFrame.origin, scale: 1, width: panel.size.width, height: panel.size.height)
                    : nil,
                width: panel.size.width, height: panel.size.height)
        }
    }

    private init(drawing: Drawing, marks: MarkPainter?, width: Int, height: Int) {
        self.drawing = drawing
        self.marks = marks
        self.width = width
        self.height = height
    }

    /// Draws the plan into a bitmap of its own and gives the bitmap's image. Each stored image is read
    /// from the images folder of `held` and its pixels are drawn and let go before the next is read.
    func render(from held: HeldBoard) throws(TackError) -> CGImage {
        guard let context = canvasContext(data: nil, width: width, height: height) else {
            throw .exportRender(width: width, height: height)
        }
        switch drawing {
        case .panel(let panel):
            try withStoredImage(of: panel, in: held) { image in
                drawOntoCanvas(image, in: CGRect(x: 0, y: 0, width: width, height: height), of: context)
            }
        case .board(let layout, let scale):
            context.setFillColor(canvasColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            for placement in layout.placements {
                // The image's decoded pixels, and anything ImageIO or Core Text keeps for it, go here.
                let drawn: Result<Void, TackError> = autoreleasepool {
                    do throws(TackError) {
                        try withStoredImage(of: placement.panel, in: held) { image in
                            context.draw(image, in: frame(of: placement.imageFrame, scale: scale))
                        }
                    } catch {
                        return .failure(error)
                    }
                    if let text = placement.panel.label {
                        drawLabel(text, in: placement.labelFrame, scale: scale, on: context)
                    }
                    return .success(())
                }
                try drawn.get()
            }
        }
        marks?.draw(into: context)
        guard let image = context.makeImage() else { throw .exportRender(width: width, height: height) }
        return image
    }

    /// `rect`, in scene pixels from the board's top-left corner, as a rectangle of the PNG in Quartz's
    /// coordinates, from its bottom-left corner, at `scale` PNG pixels per scene pixel.
    private func frame(of rect: SceneRect, scale: Double) -> CGRect {
        CGRect(
            x: scale * rect.minX, y: Double(height) - scale * rect.maxY,
            width: scale * rect.size.width, height: scale * rect.size.height)
    }

    /// Draws `text` in the label colour, laid out in `band`, in scene pixels, as the app lays it out at
    /// one scene pixel per point, so it is cut short at the same place at every scale, then scaled and
    /// clipped to the band.
    private func drawLabel(_ text: String, in band: SceneRect, scale: Double, on context: CGContext) {
        let label = LabelText(text, bandWidth: band.size.width, bandHeight: band.size.height, color: labelTextColor)
        guard let line = label.line else { return }
        let bandFrame = frame(of: band, scale: scale)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bandFrame)
        context.translateBy(x: bandFrame.minX, y: bandFrame.minY)
        context.scaleBy(x: scale, y: scale)
        context.setShouldSmoothFonts(false)
        context.textPosition = CGPoint(x: 0, y: label.baseline)
        CTLineDraw(line, context)
    }
}

/// Runs `draw` on the full-size first frame of `panel`'s stored image, read from the images folder of
/// `held`, which is decoded where `draw` draws it. Fails as `withStoredImage` does, naming the image's
/// path under the board's path.
private func withStoredImage(of panel: Panel, in held: HeldBoard, _ draw: (CGImage) -> Void) throws(TackError) {
    try withStoredImage(
        "\(panel.image.digest).\(panel.image.fileExtension)", in: held.images, path: held.folder.path(of: panel.image),
        size: panel.size
    ) { _, image in
        draw(image)
    }
}

/// A file's identity: its device and inode.
struct FileID: Equatable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }

    /// The identity of the file `descriptor` is open on. Errors name `path`.
    init(of descriptor: Int32, path: String) throws(TackError) {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw .io(operation: "stat", path: path, errno: errno) }
        self.init(info)
    }
}

/// The folder an export's output is named in, open for searching from before the board is drawn
/// until the PNG is published there, so the folder checked is the folder written to.
private struct OutputFolder {
    let descriptor: Int32
    /// The folder's path, as the output names it.
    let path: String
    /// The output's name in the folder.
    let leaf: String
    /// The output's absolute path.
    let output: String

    /// The path of `name` in this folder.
    func path(of name: String) -> String {
        path == "/" ? "/\(name)" : "\(path)/\(name)"
    }

    /// Fails with output-in-board when this folder is the board folder, whose identity is `board`, or
    /// lies inside it: walks up from it through ".." until a folder is its own parent, comparing each
    /// folder with the board folder by device and inode. `path` is the board's path, for errors.
    func checkOutside(board: FileID, path boardPath: String) throws(TackError) {
        var current = descriptor
        var currentPath = path
        defer {
            if current != descriptor { close(current) }
        }
        var currentID = try FileID(of: current, path: currentPath)
        while currentID != board {
            let parentPath = currentPath == "/" ? "/.." : "\(currentPath)/.."
            let parent = openat(current, "..", O_SEARCH | O_CLOEXEC)
            guard parent >= 0 else { throw .io(operation: "open", path: parentPath, errno: errno) }
            if current != descriptor { close(current) }
            current = parent
            currentPath = parentPath
            let parentID = try FileID(of: parent, path: parentPath)
            // The root folder is its own parent.
            if parentID == currentID { return }
            currentID = parentID
        }
        throw .outputInBoard(output: output, board: boardPath)
    }

    /// Fails with output-exists when an entry of any kind, a link that leads nowhere included, has the
    /// output's name.
    func checkAbsent() throws(TackError) {
        var info = stat()
        guard fstatat(descriptor, leaf, &info, AT_SYMLINK_NOFOLLOW) != 0 else { throw .outputExists(output: output) }
        let failure = errno
        guard failure == ENOENT else { throw .io(operation: "open", path: output, errno: failure) }
    }

    /// Writes `image` as a PNG to a new temporary file in this folder and renames it to the output's
    /// name, which it takes only while no entry has it. The folder is checked to lie outside the board
    /// folder, whose identity is `board` and whose path is `boardPath`, before the temporary file is
    /// made and again before the rename, when `boardPath` must also still lead to the board folder.
    func publish(_ image: CGImage, board: FileID, path boardPath: String) throws(TackError) {
        try checkOutside(board: board, path: boardPath)
        let name = ".tack-export-\(UUID().uuidString.lowercased()).tmp"
        let temporaryPath = path(of: name)
        let file = openat(descriptor, name, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw .io(operation: "create", path: output, errno: errno) }
        var info = stat()
        guard fstat(file, &info) == 0 else {
            // Without the file's identity, the entry at its name cannot be told to be export's own.
            let failure = errno
            close(file)
            throw .temporaryNotRemoved(
                error: .io(operation: "stat", path: temporaryPath, errno: failure), temporary: temporaryPath, errno: failure)
        }
        let temporary = Temporary(name: name, path: temporaryPath, id: FileID(info))
        do throws(TackError) {
            do throws(TackError) {
                try writePNG(image, to: file, output: output)
            } catch {
                close(file)
                throw error
            }
            guard close(file) == 0 else { throw .io(operation: "close", path: output, errno: errno) }
            try checkOutside(board: board, path: boardPath)
            try checkBoardPath(boardPath, leadsTo: board)
            var entry = stat()
            guard fstatat(descriptor, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw .io(operation: "stat", path: temporaryPath, errno: errno)
            }
            // Another entry has the temporary's name: it is not export's to rename, and discard leaves it.
            guard FileID(entry) == temporary.id else { throw .io(operation: "rename", path: temporaryPath, errno: ENOENT) }
            guard renameatx_np(descriptor, name, descriptor, leaf, UInt32(RENAME_EXCL)) == 0 else {
                let failure = errno
                throw failure == EEXIST ? .outputExists(output: output) : .io(operation: "store", path: output, errno: failure)
            }
        } catch {
            throw discard(temporary, after: error)
        }
    }

    /// Removes `temporary` from this folder when the entry at its name is still the file export made,
    /// and gives `error`; when that removal fails, gives `error` with the temporary's path and why.
    private func discard(_ temporary: Temporary, after error: TackError) -> TackError {
        var info = stat()
        guard fstatat(descriptor, temporary.name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            let failure = errno
            // Nothing is left at the name.
            if failure == ENOENT { return error }
            return .temporaryNotRemoved(error: error, temporary: temporary.path, errno: failure)
        }
        // Another entry has the name: it is not export's to remove.
        guard FileID(info) == temporary.id else { return error }
        guard unlinkat(descriptor, temporary.name, 0) == 0 else {
            return .temporaryNotRemoved(error: error, temporary: temporary.path, errno: errno)
        }
        return error
    }
}

/// A temporary file an export made in its output's folder.
private struct Temporary {
    /// Its name in the output's folder.
    let name: String
    let path: String
    /// The file export made, the only one at that name it may rename or remove.
    let id: FileID
}

/// Fails with board-not-found, naming `path`, when the board's path, links followed, no longer leads
/// to the board folder whose identity is `board`, as when a link to it was switched; with io "open"
/// when the path cannot be looked up.
private func checkBoardPath(_ path: String, leadsTo board: FileID) throws(TackError) {
    var info = stat()
    guard stat(path, &info) == 0 else {
        let failure = errno
        if failure == ENOENT { throw .boardNotFound(path: path) }
        throw .io(operation: "open", path: path, errno: failure)
    }
    guard FileID(info) == board else { throw .boardNotFound(path: path) }
}

/// Encodes `image` as a PNG and writes it to the file `descriptor` is open on, as ImageIO hands over
/// its bytes. A write that fails is io "write", naming `output`, whatever ImageIO reports after it.
private func writePNG(_ image: CGImage, to descriptor: Int32, output: String) throws(TackError) {
    let writer = PNGWriter(descriptor: descriptor)
    // Once this returns, no byte goes to the descriptor, which the caller then closes.
    defer { writer.stop() }
    var callbacks = CGDataConsumerCallbacks(
        putBytes: { info, bytes, count in
            Unmanaged<PNGWriter>.fromOpaque(info!).takeUnretainedValue().write(bytes, count: count)
        },
        releaseConsumer: { info in
            Unmanaged<PNGWriter>.fromOpaque(info!).release()
        })
    // The consumer holds the writer until it releases it. Should no consumer be made, the writer is
    // not released here: whether a consumer not made calls its release is not documented, and an
    // extra release would free the writer twice.
    guard let consumer = CGDataConsumer(info: Unmanaged.passRetained(writer).toOpaque(), cbks: &callbacks) else {
        throw .exportEncode(output: output)
    }
    guard let destination = CGImageDestinationCreateWithDataConsumer(consumer, UTType.png.identifier as CFString, 1, nil) else {
        throw .exportEncode(output: output)
    }
    CGImageDestinationAddImage(destination, image, nil)
    let finished = CGImageDestinationFinalize(destination)
    if let failure = writer.failure { throw .io(operation: "write", path: output, errno: failure) }
    guard finished else { throw .exportEncode(output: output) }
}

/// Writes the bytes ImageIO hands a data consumer to a file, until a write fails or it is stopped.
private final class PNGWriter {
    private var descriptor: Int32?
    /// The errno of the first write that failed.
    private(set) var failure: Int32?

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// Writes all `count` bytes at `bytes` and gives `count`; gives 0, writing nothing more, once a
    /// write has failed or the writer is stopped. A write that takes nothing fails with EIO.
    func write(_ bytes: UnsafeRawPointer, count: Int) -> Int {
        guard failure == nil, let descriptor else { return 0 }
        var offset = 0
        while offset < count {
            let written = Darwin.write(descriptor, bytes + offset, count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                failure = errno
                return 0
            }
            // A write that takes nothing would be tried again forever.
            guard written > 0 else {
                failure = EIO
                return 0
            }
            offset += written
        }
        return count
    }

    func stop() {
        descriptor = nil
    }
}

/// Runs `body` on the folder `output` is named in, open until `body` ends. Fails with io "open",
/// naming the folder, when it cannot be opened for searching.
private func withOutputFolder<T>(_ output: URL, _ body: (OutputFolder) throws(TackError) -> T) throws(TackError) -> T {
    let path = output.deletingLastPathComponent().filePath
    let descriptor = Darwin.open(path, O_SEARCH | O_CLOEXEC)
    guard descriptor >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
    defer { close(descriptor) }
    return try body(OutputFolder(descriptor: descriptor, path: path, leaf: output.lastPathComponent, output: output.filePath))
}
