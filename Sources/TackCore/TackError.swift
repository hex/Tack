import Darwin
import Foundation

/// Every failure Tack reports. Each case carries the values at fault.
public enum TackError: Error, Equatable, Sendable {
    case boardExists(path: String)
    case boardNotFound(path: String)
    case notABoard(path: String, missing: String)
    case boardNameWithoutExtension(path: String)
    /// `found` is the format number as board.json writes it, which may be too large for any integer type.
    case unsupportedFormat(file: String, found: String, supported: [Int])
    case malformedBoard(file: String, at: String, problem: String)
    /// A mark batch read from `source`, a file path or "stdin", with a bad value at the jq path `at`.
    case invalidMarks(source: String, at: String, problem: String)
    /// An edit batch read from `source`, a file path or "stdin", with a bad value at the jq path `at`.
    case invalidEdit(source: String, at: String, problem: String)
    /// A picture or its sheet would extend beyond the allowed edges.
    case invalidTransform(source: String, at: String, problem: String)
    /// A label an edit batch gives at the jq path `at`, with a line break or a control character in it.
    case invalidLabel(source: String, at: String)
    /// What an edit batch puts pictures or a round before, named at the jq path `at`: no picture that stays in the round they go
    /// into, or no round that stays on the sheet, at this step.
    case invalidGap(source: String, at: String, before: BoardObject)
    /// An edit batch names at the jq path `at` a picture or a round the sheet at `place` does not have at this step.
    case editObjectNotFound(source: String, at: String, object: BoardObject, place: SheetPlace)
    /// An edit batch moves pictures or a round, at the jq path `at`, to a sheet that is not on the board.
    case editSheetNotFound(source: String, at: String, id: SheetID, board: String)
    /// An edit batch moves pictures or a round, at the jq path `at`, to the sheet they are on.
    case sameSheet(source: String, at: String, sheet: SheetID)
    /// A batch for the sheet at `place`, made against revision `expected` of a board at revision `found`.
    case revisionConflict(source: String, place: SheetPlace, found: Revision, expected: Revision)
    /// A board with `count` sheets, several, where a sheet had to be chosen and none was.
    case sheetRequired(board: String, count: Int)
    /// No sheet of the board has the name asked for.
    case sheetNameNotFound(SheetName, board: String)
    /// No sheet of the board has the id asked for.
    case sheetIDNotFound(SheetID, board: String)
    /// A name a sheet cannot have, as given.
    case invalidSheetName(String)
    /// A new sheet's name that a sheet of the board already has.
    case duplicateSheet(SheetName, board: String)
    /// A rename of the sheet named `from` when it began, which has the name `found` by the time it would be written.
    case sheetRenamed(from: SheetName, found: SheetName, board: String)
    /// A label for a picture or a round of the sheet at `place`, whose own is another one than when the edit began.
    case labelChanged(BoardObject, place: SheetPlace)
    /// Pictures to take off the sheet at `place` or to put back on it, which are no longer there as they were, or whose place
    /// or marks are not.
    case picturesChanged(place: SheetPlace)
    /// The picture edit depends on a view of the sheet that no longer holds.
    case editConflict(place: SheetPlace)
    /// Pictures or a round to move on the sheet at `place`, where what they were to go beside, or what they come from, no longer
    /// stands as it did.
    case orderChanged(place: SheetPlace)
    /// A picture to put back whose stored image, at `path`, is missing or holds other bytes than its name says.
    case imageAltered(path: String)
    /// An add, a mark, an edit, a new sheet, a rename, a label or a change of pictures on a board at `Revision.last`, which board.json cannot advance past.
    case revisionExhausted(board: String)
    /// A change that would take the picture `id` off the board while a comment on it is not sent.
    case openComments(id: PanelID, board: String)
    /// An edit batch deletes at the jq path `at` the picture `id`, or the round it is in, while a comment on it is not sent.
    case editOpenComments(source: String, at: String, id: PanelID)
    /// A wait for a board that `process` waits for.
    case alreadyWaiting(process: pid_t, board: String)
    /// A wait that ended with no batch of comments to claim.
    case waitTimeout(board: String)
    /// A replay of a batch of comments the board does not have.
    case batchNotFound(Int64, board: String)
    /// What the comments of the board refused, with the number of the comment or the batch.
    case comments(CommentRefusal, board: String)
    /// A point of a batch's mark, at the jq path `at` of the batch read from `source`, outside the
    /// space it must lie in: `area`, named `space`, the panel's id or "board".
    case markOutOfBounds(source: String, at: String, point: MarkPoint, space: String, area: SceneRect)
    /// A laid-out note exceeds its space. A nil suggestion means no origin can contain it.
    case noteOutOfBounds(
        source: String, at: String, point: MarkPoint, box: SceneSize, space: String, size: SceneSize, suggestion: ScenePoint?)
    /// A batch's explicit board target on the sheet at `place`, which has no panels and so no board space.
    case markOnEmptyBoard(source: String, at: String, place: SheetPlace)
    /// A mark's target at `at` in `source` names a missing panel.
    case markPanelNotFound(source: String, at: String, id: PanelID, fix: String)
    /// A create op at `source` names an existing mark id at the field path `at`. `otherSheet` is the sheet
    /// that has the mark when the batch is for another one.
    case markExists(source: String, at: String, id: MarkID, board: String, otherSheet: SheetName?)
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
    /// The app's Info.plist, `file`, gives no bundle id, for the reason `problem`.
    case appIDNotFound(file: String, problem: String)
    /// The defaults `domain` did not take the sheet a board's window is to show.
    case sheetNotRemembered(domain: String)
    /// `open` exited with `status`; `detail` is what it wrote to its error output.
    case appLaunchFailed(app: String, board: String, status: Int32, detail: String)
    /// An export named a panel the sheet at `place` does not have.
    case panelNotFound(id: PanelID, place: SheetPlace)
    /// A label for a round the sheet at `place` does not have.
    case roundNotFound(id: RoundID, place: SheetPlace)
    /// A whole-board export of the sheet at `place`, which has no panels.
    case emptyBoard(place: SheetPlace)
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
        case .sheetRequired: "sheet-required"
        case .sheetNameNotFound, .sheetIDNotFound, .editSheetNotFound: "sheet-not-found"
        case .invalidSheetName: "invalid-sheet-name"
        case .duplicateSheet: "duplicate-sheet"
        case .sheetRenamed: "sheet-renamed"
        case .labelChanged: "label-changed"
        case .editConflict: "edit-conflict"
        case .picturesChanged: "pictures-changed"
        case .orderChanged: "order-changed"
        case .imageAltered: "image-altered"
        case .invalidMarks: "invalid-marks"
        case .invalidEdit: "invalid-edit"
        case .invalidTransform: "invalid-transform"
        case .invalidLabel: "invalid-label"
        case .invalidGap: "invalid-gap"
        case .editObjectNotFound(_, _, .picture, _): "panel-not-found"
        case .editObjectNotFound(_, _, .round, _): "round-not-found"
        case .sameSheet: "same-sheet"
        case .revisionConflict: "revision-conflict"
        case .revisionExhausted: "revision-exhausted"
        case .comments(let refusal, _): refusal.code
        case .openComments, .editOpenComments: "open-comments"
        case .alreadyWaiting: "already-waiting"
        case .waitTimeout: "wait-timeout"
        case .batchNotFound: "batch-not-found"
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
        case .appIDNotFound: "app-id-not-found"
        case .sheetNotRemembered: "sheet-not-remembered"
        case .appLaunchFailed: "app-launch-failed"
        case .panelNotFound, .markPanelNotFound: "panel-not-found"
        case .roundNotFound: "round-not-found"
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
    /// `sheet` is the sheet the mark was for, whose records tell whether it did.
    public func markMessage(boardPath: String, sheet: SheetTarget = .only) -> String {
        batchMessage(before: "marking", boardPath: boardPath, sheet: sheet)
    }

    /// Recovery as `markMessage` has it, for the edit of the sheet `sheet`.
    public func editMessage(boardPath: String, sheet: SheetTarget = .only) -> String {
        batchMessage(before: "editing", boardPath: boardPath, sheet: sheet)
    }

    /// Recovery for a wait, which can have claimed the batch it does not give.
    public func waitMessage(boardPath: String) -> String {
        guard case .io(operation: "flush", path: _, errno: _) = self else { return message }
        return message + ". A batch may be claimed. Run \(commentsCommand(boardPath)), and \(waitCommand(boardPath)) --replay with its number to read it."
    }

    /// `work` is what the batch does to a board once it is valid.
    private func batchMessage(before work: String, boardPath: String, sheet: SheetTarget) -> String {
        switch self {
        case .boardNotFound, .notABoard, .boardNameWithoutExtension:
            message + ". Supply the path of an existing .tack folder containing board.json and images."
        case .unsupportedFormat:
            message + ". Open the board with a version of Tack that supports its format."
        case .malformedBoard:
            message + ". Restore a valid board from a backup before \(work)."
        case .revisionExhausted:
            message + ". Create a separate board with tack new <board.tack>."
        case .io(operation: "flush", path: _, errno: _), .replaced:
            message + ". Run \(markListCommand(boardPath, sheet: sheet)) and compare records before retrying."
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
            "\(file) has format \(found); this version of Tack reads formats \(supported.map(String.init).joined(separator: " and ")) only"
        case .malformedBoard(let file, let at, let problem):
            "\(file) at \(at): \(problem)"
        case .sheetRequired(let board, let count):
            "the board at \(board) has \(count) sheets and none was chosen. Run \(markListCommand(board)) to see them and choose one with --sheet or --sheet-id."
        case .sheetNameNotFound(let name, let board):
            "no sheet named \"\(name)\" on the board at \(board). Copy a name from \(markListCommand(board)) or make the sheet with tack add --new-sheet."
        case .sheetIDNotFound(let id, let board):
            "no sheet \(id) on the board at \(board). Copy a sheet's id from \(markListCommand(board))."
        case .invalidSheetName(let text):
            "a sheet's name must not be blank, start or end with whitespace, or hold a line break or control character, got \"\(text)\". Use a name such as 'Step 2'."
        case .duplicateSheet(let name, let board):
            "the board at \(board) has a sheet named \"\(name)\" already. Choose another name, or add to that sheet with --sheet."
        case .sheetRenamed(let from, let found, let board):
            "the sheet \"\(from)\" of the board at \(board) was renamed \"\(found)\" meanwhile and keeps that name. Rename it again from \"\(found)\"."
        case .labelChanged(.picture(let id), let place):
            "the label of panel \(id) on \(place) was changed meanwhile, and stays as it is"
        case .labelChanged(.round(let id), let place):
            "the label of round \(id) on \(place) was changed meanwhile, and stays as it is"
        case .editConflict(let place):
            "the pictures on \(place) changed meanwhile. Check their positions and appearance and try again."
        case .picturesChanged(let place):
            "the pictures or marks on \(place) were changed meanwhile, and stay as they are"
        case .orderChanged(let place):
            "the order of the pictures on \(place) was changed meanwhile, and stays as it is"
        case .imageAltered(let path):
            "\(path) is missing or is not the image its name says, so the picture of it stays off the board"
        case .invalidMarks(let source, let at, let problem), .invalidEdit(let source, let at, let problem),
             .invalidTransform(let source, let at, let problem):
            "\(source) at \(at): \(problem)"
        case .invalidLabel(let source, let at):
            "\(source) at \(at): a label must not hold a line break or control character. Use one line of text."
        case .invalidGap(let source, let at, .picture(let id)):
            "\(source) at \(at): no stationary panel \(id) at this step in the receiving round. Use a panel that stays in that round or null for the end."
        case .invalidGap(let source, let at, .round(let id)):
            "\(source) at \(at): no stationary round \(id) at this step on this sheet. Use a round that stays on this sheet or null for the end."
        case .editObjectNotFound(let source, let at, let object, let place):
            "\(source) at \(at): no \(object.kind) \(object.id). Use an id from \(place.listCommand) that is still present at this step, or drop this op."
        case .editSheetNotFound(let source, let at, let id, let board):
            "\(source) at \(at): \(TackError.sheetIDNotFound(id, board: board).message)"
        case .sameSheet(let source, let at, let sheet):
            "\(source) at \(at): sheet \(sheet) is the source sheet. Use another sheet or use insert or orderRound on this sheet."
        case .revisionConflict(let source, let place, let found, let expected):
            "\(source) at .revision: expected \(expected), board has revision \(found). Run \(place.listCommand) and rebuild the batch."
        case .revisionExhausted(let board):
            "\(board) is at the last revision, \(Revision.last), and takes no more changes"
        case .comments(let refusal, let board):
            refusal.message(board: board)
        case .alreadyWaiting(let process, let board):
            "process \(process) waits for the board at \(board) already, and only one can. Let it take the next batch, or end it."
        case .waitTimeout(let board):
            "no comments to collect from the board at \(board) in the time given. Run \(waitCommand(board)) again to go on waiting."
        case .batchNotFound(let number, let board):
            "no batch \(number) on the board at \(board). Run \(commentsCommand(board)) to see its batches."
        case .openComments(let id, let board):
            "panel \(id) of the board at \(board) has open comments. Send or remove them before deleting the picture."
        case .editOpenComments(let source, let at, let id):
            "\(source) at \(at): panel \(id) has open comments. Send or remove them in Tack before deleting the picture."
        case .markOutOfBounds(let source, let at, let point, let space, let area):
            "\(source) at \(at): point [\(concise(point.x)),\(concise(point.y))] outside \(space) "
                + "x=\(range(area.minX, area.maxX)) y=\(range(area.minY, area.maxY)). Use a point inside both ranges."
        case .noteOutOfBounds(let source, let at, let point, let box, let space, let size, let suggestion):
            "\(source) at \(at): " + noteOverflow(point: point, box: box, space: space, size: size, suggestion: suggestion)
        case .markOnEmptyBoard(let source, let at, let place):
            "\(source) at \(at): \(place) has no panels to mark. Add an image with tack add before marking."
        case .markPanelNotFound(let source, let at, let id, let fix):
            "\(source) at \(at): no panel \(id). \(fix)"
        case .markExists(let source, let at, let id, let board, let otherSheet?):
            "\(source) at \(at): mark \(id) is already in use on the sheet \"\(otherSheet)\" of \(board). Use an unused id for this create and all later references to the new mark."
        case .markExists(let source, let at, let id, let board, nil):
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
        case .appIDNotFound(let file, let problem):
            "no bundle id in \(file): \(problem). Install Tack.app again and use the tack command in it, or open the board without --sheet, --sheet-id or --panel."
        case .sheetNotRemembered(let domain):
            "could not write the sheet to show into the defaults of \(domain), so nothing was opened. Check that your Preferences folder can be written, or open the board without --sheet, --sheet-id or --panel and click the sheet's tab."
        case .appLaunchFailed(let app, let board, let status, let detail):
            "open -g -a \(app) \(board) exited with status \(status)" + (detail.isEmpty ? "" : ": \(detail)")
        case .panelNotFound(let id, let place):
            "no panel \(id) on \(place)"
        case .roundNotFound(let id, let place):
            "no round \(id) on \(place)"
        case .emptyBoard(let place):
            "\(place) has no panels to export"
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

extension CommentRefusal {
    /// A stable name for the failure, for scripts to branch on.
    fileprivate var code: String {
        switch self {
        case .changed: "comment-changed"
        case .missingPicture: "panel-not-found"
        case .pixel, .text, .drawings, .reply, .replyCount, .repeated: "invalid-comment"
        case .notSent: "comment-not-sent"
        case .nextNumber, .nextBatch, .tooManyComments, .tooManyBatches, .tooManyOpen: "too-many-comments"
        case .revisionConflict: "revision-conflict"
        case .revisions: "revision-exhausted"
        case .commentOrder, .batchOrder, .batchItems, .membership, .sentRevision, .claimedRevision: "malformed-board"
        }
    }

    fileprivate func message(board: String) -> String {
        let problem = switch self {
        case .changed(let number): "comment \(number) or its picture was changed or sent meanwhile, and stays as it is"
        case .missingPicture(let number): "the picture of comment \(number) is gone"
        case .pixel(let number): "comment \(number) must be at a pixel of its picture"
        case .text(let number): "comment \(number) must have from 1 to 4096 bytes of text that is not blank"
        case .drawings(let number): "comment \(number) can have up to 32 drawings, each inside its picture"
        case .reply(let number): "the reply to comment \(number) must be one line of at most 512 bytes"
        case .replyCount: "from 1 to 100 comments can be marked done at once"
        case .repeated(let number): "comment \(number) is given twice"
        case .notSent(let number): "comment \(number) is not one that was sent and is not done"
        case .nextNumber(let number): "there is no number after \(number) for another comment"
        case .nextBatch(let number): "there is no number after \(number) for another batch of comments"
        case .tooManyComments(let number): "there is no room for comment \(number): a board holds at most 10000"
        case .tooManyBatches(let number): "there is no room for batch \(number): a board holds at most 10000"
        case .tooManyOpen(let number): "there is no room for comment \(number): at most 100 can wait to be sent. Send them first"
        case .revisionConflict: "the board is at another revision than expected"
        case .revisions: "its last revisions are kept for the batches of comments that are queued. Take them with \(waitCommand(board)) first"
        case .commentOrder(let number): "comment \(number) is out of order"
        case .batchOrder(let number): "batch \(number) is out of order"
        case .batchItems(let number): "the comments of batch \(number) are not from 1 to 100 numbers in order"
        case .membership(let number, let batch): "comment \(number) and batch \(batch) do not name each other"
        case .sentRevision(let number): "the revision at which batch \(number) was sent is out of order"
        case .claimedRevision(let number): "the revision at which batch \(number) was claimed is out of order"
        }
        return "the board at \(board): \(problem)."
    }
}

extension BoardObject {
    /// What errors and commands call it.
    fileprivate var kind: String {
        switch self {
        case .picture: "panel"
        case .round: "round"
        }
    }
}

/// How errors name a sheet: by its board alone when the board has no other, else by its name too.
public struct SheetPlace: Equatable, Sendable, CustomStringConvertible {
    let board: String
    /// Nil for a board's only sheet.
    let sheet: BoardSheet?

    public var description: String {
        sheet.map { "the sheet \"\($0.name)\" of the board at \(board)" } ?? "the board at \(board)"
    }

    /// The command that lists the sheet.
    var listCommand: String {
        markListCommand(board, sheet: sheet?.commandTarget ?? .only)
    }
}

extension BoardSheet {
    /// What a command line chooses the sheet by: its name, or its id when it is named --help, which the command line
    /// reads as a request for help wherever it stands.
    public var commandTarget: SheetTarget {
        name.rawValue == "--help" ? .id(id) : .named(name)
    }
}

/// The command that lists the comments of the board at the path `board`.
public func commentsCommand(_ board: String) -> String {
    "tack comments \(shellQuoted(board))"
}

/// The command that waits for the comments of the board at the path `board`.
private func waitCommand(_ board: String) -> String {
    "tack wait \(shellQuoted(board))"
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
