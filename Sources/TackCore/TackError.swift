import Darwin
import Foundation

/// Every failure Tack reports. Each case carries the values at fault.
public enum TackError: Error, Equatable, Sendable {
    case boardExists(path: String)
    case boardNotFound(path: String)
    case notABoard(path: String, missing: String)
    case boardNameWithoutExtension(path: String)
    /// `found` is the format number as board.json writes it, which may be too large for any integer type.
    case unsupportedFormat(file: String, found: String, supported: Int)
    case malformedBoard(file: String, at: String, problem: String)
    /// A mark batch read from `source`, a file path or "stdin", with a bad value at the jq path `at`.
    case invalidMarks(source: String, at: String, problem: String)
    /// A mark batch made against revision `expected` of a board at revision `found`.
    case revisionConflict(source: String, board: String, found: Revision, expected: Revision)
    /// An add or a mark on a board at `Revision.last`, which board.json cannot advance past.
    case revisionExhausted(board: String)
    /// A point of a batch's mark, at the jq path `at` of the batch read from `source`, outside the
    /// space it must lie in: `area`, named `space`, the panel's id or "board".
    case markOutOfBounds(source: String, at: String, point: MarkPoint, space: String, area: SceneRect)
    /// A laid-out note exceeds its space. A nil suggestion means no origin can contain it.
    case noteOutOfBounds(
        source: String, at: String, point: MarkPoint, box: SceneSize, space: String, size: SceneSize, suggestion: ScenePoint?)
    /// A batch's explicit board target at `board`, which has no panels and so no board space.
    case markOnEmptyBoard(source: String, at: String, board: String)
    /// A mark's target at `at` in `source` names a missing panel.
    case markPanelNotFound(source: String, at: String, id: PanelID, fix: String)
    /// A create op at `source` names an existing mark id at the field path `at`.
    case markExists(source: String, at: String, id: MarkID, board: String)
    /// A replace or delete op named a mark absent at this step.
    case markNotFound(source: String, at: String, id: MarkID, fix: String)
    /// board.json went back to a revision older than the one a window shows.
    case olderRevision(file: String, shown: Revision, found: Revision)
    case imageNotFound(path: String)
    case imageUnreadable(path: String, errno: Int32)
    case notAnImage(path: String)
    case imageNotUpright(path: String, orientation: Int)
    case imageTooLarge(path: String, width: Int, height: Int)
    /// A stored image whose size is not the one board.json gives it, as when its file was replaced by hand.
    case imageSizeChanged(path: String, width: Int, height: Int, boardWidth: Int, boardHeight: Int)
    /// A PNG or JPEG that does not end with its format's end marker.
    case imageTruncated(path: String)
    /// ImageIO reduced the stored image at `path`, of `originalWidth` x `originalHeight` pixels, to a
    /// thumbnail outside the size a thumbnail file may have, so `tack add` wrote none for it.
    case thumbnailSizeUnexpected(path: String, width: Int, height: Int, originalWidth: Int, originalHeight: Int)
    /// The GPU did not finish the frame that copied `texture`, an image's path or a label, to a texture.
    case uploadFailed(texture: String, reason: String)
    case nothingToAdd
    case io(operation: String, path: String, errno: Int32)
    /// A board at `path` that would be written on a volume of `format`, FAT32 or ExFAT, which Tack
    /// cannot keep a board on.
    case unsupportedVolume(path: String, format: String)
    /// `operation` on `path` refused because the entry there, or one Tack made on the way to it, is no
    /// longer the file or folder Tack checked, or no longer holds the bytes Tack read from it. Its code
    /// is "io", as for `io`, with no system error to give.
    case replaced(operation: String, path: String)
    /// `tack open` ran from `command`, links resolved, which is not in an app's Contents/Helpers folder.
    case appNotFound(command: String)
    /// `open` exited with `status`; `detail` is what it wrote to its error output.
    case appLaunchFailed(app: String, board: String, status: Int32, detail: String)
    /// An export named a panel the board at `board` does not have.
    case panelNotFound(id: PanelID, board: String)
    /// A whole-board export of a board with no panels.
    case emptyBoard(board: String)
    /// A whole-board export whose PNG would pass the limits on its size.
    case exportTooLarge(width: Int, height: Int)
    /// An export's output whose folder is the board folder or lies inside it.
    case outputInBoard(output: String, board: String)
    /// An export's output whose name an entry, a link included, already has.
    case outputExists(output: String)
    /// Core Graphics made no bitmap, or no image of it, for an export of `width` x `height` pixels.
    case exportRender(width: Int, height: Int)
    /// ImageIO did not write an export's PNG, and no write to its file failed.
    case exportEncode(output: String)
    /// A mark with a point or a length past `MarkPainter.maxReach` where it is drawn: `field` is its key in
    /// board.json, or "point" for a pen's, and `value` that point or length as a message shows it.
    case markTooLarge(id: MarkID, field: String, value: String)
    /// `error` stopped an export after it created its temporary file `temporary`, which then could
    /// not be removed. Its code is `error`'s.
    indirect case temporaryNotRemoved(error: TackError, temporary: String, errno: Int32)

    /// A stable name for the failure, for scripts to branch on.
    public var code: String {
        switch self {
        case .boardExists: "board-exists"
        case .boardNotFound: "board-not-found"
        case .notABoard: "not-a-board"
        case .boardNameWithoutExtension: "board-name"
        case .unsupportedFormat: "unsupported-format"
        case .malformedBoard: "malformed-board"
        case .invalidMarks: "invalid-marks"
        case .revisionConflict: "revision-conflict"
        case .revisionExhausted: "revision-exhausted"
        case .markOutOfBounds, .noteOutOfBounds: "mark-out-of-bounds"
        case .markOnEmptyBoard: "empty-board"
        case .markExists: "mark-exists"
        case .markNotFound: "mark-not-found"
        case .olderRevision: "older-revision"
        case .imageNotFound: "image-not-found"
        case .imageUnreadable: "image-unreadable"
        case .notAnImage: "not-an-image"
        case .imageNotUpright: "image-orientation"
        case .imageTooLarge: "image-too-large"
        case .imageSizeChanged: "image-size-changed"
        case .imageTruncated: "image-truncated"
        case .thumbnailSizeUnexpected: "thumbnail-size"
        case .uploadFailed: "upload-failed"
        case .nothingToAdd: "nothing-to-add"
        case .io: "io"
        case .unsupportedVolume: "unsupported-volume"
        case .replaced: "io"
        case .appNotFound: "app-not-found"
        case .appLaunchFailed: "app-launch-failed"
        case .panelNotFound, .markPanelNotFound: "panel-not-found"
        case .emptyBoard: "empty-board"
        case .exportTooLarge: "export-too-large"
        case .outputInBoard: "output-in-board"
        case .outputExists: "output-exists"
        case .exportRender: "export-render"
        case .exportEncode: "export-encode"
        case .markTooLarge: "export-render"
        case .temporaryNotRemoved(let error, _, _): error.code
        }
    }

    /// Recovery for failures shared with other commands. Only mark can have committed this batch.
    public func markMessage(boardPath: String) -> String {
        switch self {
        case .boardNotFound, .notABoard, .boardNameWithoutExtension:
            message + ". Supply the path of an existing .tack folder containing board.json and images."
        case .unsupportedFormat:
            message + ". Open the board with a version of Tack that supports its format."
        case .malformedBoard:
            message + ". Restore a valid board from a backup before marking."
        case .revisionExhausted:
            message + ". Create a separate board with tack new <board.tack>."
        case .io(operation: "flush", path: _, errno: _), .replaced:
            message + ". Run \(markListCommand(boardPath)) and compare records before retrying."
        case .io(operation: "write", path: _, errno: _):
            message + ". Check free space and write access to the board folder."
        case .io(operation: "lock", path: _, errno: _):
            message + ". Use a board folder on a volume that supports file locking."
        case .io:
            message + ". Check the path and read permissions, including the board's images folder."
        default:
            message
        }
    }

    public var message: String {
        switch self {
        case .boardExists(let path):
            "\(path) already exists"
        case .boardNotFound(let path):
            "no board at \(path)"
        case .notABoard(let path, let missing):
            "\(path) is not a board: it has no \(missing)"
        case .boardNameWithoutExtension(let path):
            "a board's name must end in .tack, got \(path)"
        case .unsupportedFormat(let file, let found, let supported):
            "\(file) has format \(found); this version of Tack reads format \(supported) only"
        case .malformedBoard(let file, let at, let problem):
            "\(file) at \(at): \(problem)"
        case .invalidMarks(let source, let at, let problem):
            "\(source) at \(at): \(problem)"
        case .revisionConflict(let source, let board, let found, let expected):
            "\(source) at .revision: expected \(expected), board has revision \(found). Run \(markListCommand(board)) and rebuild the batch."
        case .revisionExhausted(let board):
            "\(board) is at the last revision, \(Revision.last), and takes no more changes"
        case .markOutOfBounds(let source, let at, let point, let space, let area):
            "\(source) at \(at): point [\(concise(point.x)),\(concise(point.y))] outside \(space) "
                + "x=\(range(area.minX, area.maxX)) y=\(range(area.minY, area.maxY)). Use a point inside both ranges."
        case .noteOutOfBounds(let source, let at, let point, let box, let space, let size, let suggestion):
            "\(source) at \(at): " + noteOverflow(point: point, box: box, space: space, size: size, suggestion: suggestion)
        case .markOnEmptyBoard(let source, let at, let board):
            "\(source) at \(at): the board at \(board) has no panels to mark. Add an image with tack add before marking."
        case .markPanelNotFound(let source, let at, let id, let fix):
            "\(source) at \(at): no panel \(id). \(fix)"
        case .markExists(let source, let at, let id, let board):
            "\(source) at \(at): mark \(id) is already in use at this step for \(board). Use an unused id for this create and all later references to the new mark, or use replace to edit the existing mark."
        case .markNotFound(let source, let at, let id, let fix):
            "\(source) at \(at): no mark \(id). \(fix)"
        case .olderRevision(let file, let shown, let found):
            "\(file) has revision \(found), older than revision \(shown) on screen"
        case .imageNotFound(let path):
            "no such image file: \(path)"
        case .imageUnreadable(let path, let errno):
            "cannot read \(path): \(String(cString: strerror(errno)))"
        case .notAnImage(let path):
            "\(path) is not an image"
        case .imageNotUpright(let path, let orientation):
            "\(path) has EXIF orientation \(orientation); only 1 (up) is supported"
        case .imageTooLarge(let path, let width, let height):
            "\(path) is \(width)x\(height) px; each side must be at most \(PixelSize.maxSide) px"
        case .imageSizeChanged(let path, let width, let height, let boardWidth, let boardHeight):
            "\(path) is \(width)x\(height) px; board.json gives it \(boardWidth)x\(boardHeight) px"
        case .imageTruncated(let path):
            "\(path) is cut short: it does not end with its format's end marker"
        case .thumbnailSizeUnexpected(let path, let width, let height, let originalWidth, let originalHeight):
            "\(path) reduced to a \(width)x\(height) px thumbnail, outside the size a thumbnail file allows for a \(originalWidth)x\(originalHeight) px image"
        case .uploadFailed(let texture, let reason):
            "the GPU did not finish copying \(texture) to a texture: \(reason)"
        case .nothingToAdd:
            "an add needs at least one image"
        case .io(let operation, let path, let errno):
            "\(operation) \(path): \(String(cString: strerror(errno)))"
        case .unsupportedVolume(let path, let format):
            // "an" before a format whose name starts with a vowel letter, as ExFAT's does.
            "Cannot write “\(path)” on \(format.first.map { "AEIOU".contains($0) } == true ? "an" : "a") \(format) volume. "
                + "Choose an APFS or Mac OS Extended volume."
        case .replaced(let operation, let path):
            "\(operation) \(path): changed by another process since Tack checked it"
        case .appNotFound(let command):
            "no Tack.app holds \(command); open needs the command in Tack.app/Contents/Helpers"
        case .appLaunchFailed(let app, let board, let status, let detail):
            "open -g -a \(app) \(board) exited with status \(status)" + (detail.isEmpty ? "" : ": \(detail)")
        case .panelNotFound(let id, let board):
            "no panel \(id) on the board at \(board)"
        case .emptyBoard(let board):
            "the board at \(board) has no panels to export"
        case .exportTooLarge(let width, let height):
            "a \(width)x\(height) px export is too large: each side must be at most \(ExportLimits.maxSide) px and the whole at most \(ExportLimits.maxPixels) px"
        case .outputInBoard(let output, let board):
            "\(output) is inside the board at \(board); export writes outside the board"
        case .outputExists(let output):
            "\(output) already exists"
        case .exportRender(let width, let height):
            "could not make a \(width)x\(height) px bitmap for the export"
        case .exportEncode(let output):
            "ImageIO could not write the PNG \(output)"
        case .markTooLarge(let id, let field, let value):
            "mark \(id) is too large to draw at this size: its \(field) \(value) comes to more than \(Int(MarkPainter.maxReach)) px"
        case .temporaryNotRemoved(let error, let temporary, let errno):
            error.message + "; could not remove \(temporary): \(String(cString: strerror(errno)))"
        }
    }
}

private func noteOverflow(point: MarkPoint, box: SceneSize, space: String, size: SceneSize, suggestion: ScenePoint?) -> String {
    // Suppress roundoff in the displayed height only. Keep the suggested coordinates round-trippable.
    let height = String(format: "%.15g", box.height)
    let note = "note box \(concise(box.width))x\(height) at [\(concise(point.x)),\(concise(point.y))]"
    let bounds = "\(space) \(concise(size.width))x\(concise(size.height))"
    guard let suggestion else {
        return "\(note) cannot fit \(bounds) at any origin. Use shorter text, a smaller size or a smaller width."
    }
    return "\(note) exceeds \(bounds). Use [\(concise(suggestion.x)),\(concise(suggestion.y))]."
}

/// A number as a message shows it: a whole number without a fraction, any other as Swift writes it.
func concise(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
}

/// A closed coordinate range.
private func range(_ low: Double, _ high: Double) -> String {
    "[\(concise(low)),\(concise(high))]"
}
