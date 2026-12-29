import Foundation
import TackCore

private func run(_ command: Command) throws(TackError) -> any Encodable {
    switch command {
    case .new(let boardURL, let sheet):
        let name = try sheet.map(sheetName) ?? .initial
        let folder = try BoardFolder.create(at: boardURL, naming: name)
        return NewOutput(board: folder.path, revision: try folder.read().revision.value)
    case .add(let boardURL, let argument, let columns, let images):
        let target: AddTarget = switch argument {
        case .sheet(let sheet): .sheet(try sheetTarget(sheet))
        case .newSheet(let name): .newSheet(try sheetName(name))
        }
        let folder = try BoardFolder.open(at: boardURL)
        var requests: [ImportRequest] = []
        for argument in images {
            requests.append(try importRequest(for: argument))
        }
        // By default every image goes in one row. parseCommand requires at least one
        // image, so the count is a valid ColumnCount.
        let columns = columns ?? ColumnCount(requests.count)!
        let (board, sheet, round, thumbnailFailures) = try folder.addRound(requests, columns: columns, to: target)
        return AddOutput(
            board: folder.path, revision: board.revision.value, sheet: SheetOutput(sheet), round: round.id.rawValue,
            panels: round.panels.map { panel in
                AddOutput.Panel(id: panel.id.rawValue, label: panel.label, image: folder.path(of: panel.image))
            },
            // Present only when a thumbnail file was not written: a clean add's receipt has no such key.
            thumbnailFailures: thumbnailFailures.isEmpty ? nil : thumbnailFailures.map { failure in
                AddOutput.ThumbnailFailure(
                    image: folder.path(of: failure.image), error: failure.error.code, message: failure.error.message)
            })
    case .list(let boardURL, let sheet):
        let target = try sheetTarget(sheet)
        let folder = try BoardFolder.open(at: boardURL)
        let board = try folder.read()
        if target == .only, board.sheets.count > 1 { return SheetsOutput(folder: folder, board: board) }
        return ListOutput(folder: folder, revision: board.revision, sheet: try board.sheet(target, at: folder.path))
    case .open(let boardURL, let argument, let panel):
        let board = boardURL.path(percentEncoded: false)
        var found: (sheet: BoardSheet, defaults: SheetDefaults)?
        if argument != nil || panel != nil {
            let target = try sheetTarget(argument)
            found = try BoardFolder.open(at: boardURL).find(target, picture: panel)
        } else {
            // Only a missing board or a real name without .tack is refused here; the window shows
            // anything else wrong with it.
            var info = stat()
            guard stat(board, &info) == 0 else {
                if errno == ENOENT { throw .boardNotFound(path: board) }
                throw .io(operation: "open", path: board, errno: errno)
            }
            try BoardFolder.checkRealName(of: boardURL)
        }
        let app = try enclosingApp()
        if let found {
            // The window reads there which sheet or picture to show, once it is asked for the board.
            let domain = try bundleID(ofAppAt: app)
            if let panel { try found.defaults.ask(for: panel, in: domain) } else { try found.defaults.ask(for: found.sheet.id, in: domain) }
        }
        // The window looks there for its project too. The board opens all the same when the defaults cannot be found or written.
        let project = (try? bundleID(ofAppAt: app)).flatMap {
            BoardProject.give(toBoardAt: boardURL, from: .currentDirectory(), home: .homeDirectory, in: $0)
        }
        try openInBackground(board, with: app)
        return OpenOutput(
            board: board, app: app, sheet: (found?.sheet).map(SheetOutput.init), panel: panel?.rawValue, project: project?.name)
    case .export(let boardURL, let sheet, let selection, let drawingMarks, let outputURL):
        let target = try sheetTarget(sheet)
        let folder = try BoardFolder.open(at: boardURL)
        let receipt = try folder.export(selection, of: target, drawingMarks: drawingMarks, to: outputURL)
        return ExportOutput(
            board: folder.path, height: receipt.height, output: outputURL.filePath,
            revision: receipt.revision.value, sheet: SheetOutput(receipt.sheet), width: receipt.width)
    case .mark(let boardURL, let sheet, let input):
        let target = try sheetTarget(sheet)
        // The whole batch is read, and its envelope checked, before the board is opened.
        let batch = try MarkBatch.read(input, boardPath: boardURL.filePath)
        let folder = try BoardFolder.open(at: boardURL)
        let (board, sheet, ids) = try folder.mark(batch, on: target)
        return MarkOutput(
            board: folder.path, revision: board.revision.value, sheet: SheetOutput(sheet), ids: ids.map(\.rawValue))
    case .edit(let boardURL, let sheet, let input):
        let target = try sheetTarget(sheet)
        // As for a mark, the batch comes before the board.
        let batch = try EditBatch.read(input, boardPath: boardURL.filePath)
        let folder = try BoardFolder.open(at: boardURL)
        let (board, sheet, results) = try folder.edit(batch, on: target)
        return EditOutput(
            board: folder.path, revision: board.revision.value, sheet: SheetOutput(sheet),
            results: results.map { EditOutput.Result(ids: $0.objects.map(\.id), newRound: $0.newRound?.rawValue) })
    case .comments(let boardURL):
        return try BoardFolder.open(at: boardURL).comments()
    case .crop(let boardURL, let number, let outputURL):
        return try BoardFolder.open(at: boardURL).cropComment(number, to: outputURL)
    case .done(let boardURL, let input):
        // As for a mark, the batch comes before the board.
        let batch = try DoneBatch.read(input, boardPath: boardURL.filePath)
        return try BoardFolder.open(at: boardURL).done(batch)
    case .wait(let boardURL, let timeout):
        let deadline = ContinuousClock.now + timeout
        return try BoardFolder.open(at: boardURL).wait(until: deadline, in: .current())
    case .replay(let boardURL, let batch):
        return try BoardFolder.open(at: boardURL).replay(batch)
    }
}

/// The sheet the command line means: the board's only one when it chooses none.
private func sheetTarget(_ argument: SheetArgument?) throws(TackError) -> SheetTarget {
    switch argument {
    case nil: .only
    case .name(let name): .named(try sheetName(name))
    case .id(let id): .id(id)
    }
}

private func sheetName(_ text: String) throws(TackError) -> SheetName {
    guard let name = SheetName(text) else { throw .invalidSheetName(text) }
    return name
}

/// The sheet a command read or changed.
private struct SheetOutput: Encodable {
    let id: String
    let name: String

    init(_ sheet: BoardSheet) {
        id = sheet.id.rawValue
        name = sheet.name.rawValue
    }
}

private struct MarkOutput: Encodable {
    let board: String
    let revision: UInt64
    let sheet: SheetOutput
    let ids: [String]
}

private struct EditOutput: Encodable {
    struct Result: Encodable {
        let ids: [String]
        /// The round pictures moved to another sheet got there.
        let newRound: String?
    }

    let board: String
    let revision: UInt64
    let sheet: SheetOutput
    /// One for each op, in op order.
    let results: [Result]
}

private struct OpenOutput: Encodable {
    let board: String
    let app: String
    /// The sheet the window is to show; no such key when the command line chose neither one nor a panel.
    let sheet: SheetOutput?
    /// The panel to fill the window with; no such key when the command line chose none.
    let panel: String?
    /// The project of the folder the command ran in, for a board that lies in none; no such key when the board got none.
    let project: String?
}

private struct ExportOutput: Encodable {
    let board: String
    let height: Int
    let output: String
    let revision: UInt64
    let sheet: SheetOutput
    let width: Int
}

private struct NewOutput: Encodable {
    let board: String
    let revision: UInt64
}

private struct AddOutput: Encodable {
    struct Panel: Encodable {
        let id: String
        let label: String?
        let image: String

        enum CodingKeys: String, CodingKey {
            case id, label, image
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(label, forKey: .label)
            try container.encode(image, forKey: .image)
        }
    }

    struct ThumbnailFailure: Encodable {
        let image: String
        let error: String
        let message: String
    }

    let board: String
    let revision: UInt64
    let sheet: SheetOutput
    let round: String
    let panels: [Panel]
    let thumbnailFailures: [ThumbnailFailure]?
}

/// What list gives for a board with several sheets when none is chosen.
private struct SheetsOutput: Encodable {
    struct Sheet: Encodable {
        let id: String
        let name: String
        let roundCount: Int
        let panelCount: Int
        let markCount: Int
    }

    let board: String
    let revision: UInt64
    let sheets: [Sheet]

    init(folder: BoardFolder, board: Board) {
        self.board = folder.path
        revision = board.revision.value
        sheets = board.sheets.map { sheet in
            Sheet(
                id: sheet.id.rawValue, name: sheet.name.rawValue, roundCount: sheet.rounds.count,
                panelCount: sheet.rounds.flatMap(\.panels).count, markCount: sheet.marks.count)
        }
    }
}

private struct ListOutput: Encodable {
    struct Rect: Encodable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double

        init(_ rect: SceneRect) {
            x = rect.minX
            y = rect.minY
            width = rect.size.width
            height = rect.size.height
        }
    }

    struct Size: Encodable {
        let width: Double
        let height: Double
    }

    struct Round: Encodable {
        let id: String
        /// Written only when the round has one.
        let label: String?
        let columns: Int
        let cellPitch: Size
        let panels: [Panel]
    }

    struct Panel: Encodable {
        let id: String
        let label: String?
        let image: String
        let width: Int
        let height: Int
        let row: Int
        let column: Int
        let imageFrame: Rect
        let labelFrame: Rect
        let position: [Int]?
        let transform: PictureTransform

        enum CodingKeys: String, CodingKey {
            case id, label, image, width, height, row, column, imageFrame, labelFrame, position
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(label, forKey: .label)
            try container.encode(image, forKey: .image)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
            try container.encode(row, forKey: .row)
            try container.encode(column, forKey: .column)
            try container.encode(imageFrame, forKey: .imageFrame)
            try container.encode(labelFrame, forKey: .labelFrame)
            try container.encodeIfPresent(position, forKey: .position)
            try transform.encodeFields(to: encoder)
        }
    }

    let board: String
    let revision: UInt64
    let sheet: SheetOutput
    let bounds: Rect
    let rounds: [Round]
    let marks: [Mark]

    init(folder: BoardFolder, revision: Revision, sheet: BoardSheet) {
        let layout = BoardLayout(sheet)
        board = folder.path
        self.revision = revision.value
        self.sheet = SheetOutput(sheet)
        bounds = Rect(layout.bounds)
        rounds = sheet.rounds.enumerated().map { roundIndex, round in
            let pitch = layout.rounds[roundIndex].cellPitch
            return Round(
                id: round.id.rawValue, label: round.label?.text, columns: round.columns.value,
                cellPitch: Size(width: pitch.width, height: pitch.height),
                panels: layout.placements.filter { $0.roundID == round.id }.map { placement in
                    Panel(
                        id: placement.panel.id.rawValue, label: placement.panel.label,
                        image: folder.path(of: placement.panel.image),
                        width: placement.panel.size.width, height: placement.panel.size.height,
                        row: placement.row, column: placement.column,
                        imageFrame: Rect(placement.imageFrame), labelFrame: Rect(placement.labelFrame),
                        position: placement.panel.position.map { [$0.x, $0.y] },
                        transform: placement.panel.transform)
                })
        }
        marks = sheet.marks
    }
}

private func encoded(_ value: some Encodable, pretty: Bool) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty
        ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        : [.sortedKeys, .withoutEscapingSlashes]
    do {
        return try encoder.encode(value) + Data("\n".utf8)
    } catch {
        preconditionFailure("command output holds only strings and numbers, which always encode: \(error)")
    }
}

private func fail(code: String, message: String, status: Int32) -> Never {
    FileHandle.standardError.write(encoded(["error": code, "message": message], pretty: false))
    exit(status)
}

let arguments = Array(CommandLine.arguments.dropFirst())
if let help = Usage.help(for: arguments) {
    print(help)
    exit(0)
}

let command: Command
do {
    command = try parseCommand(arguments)
} catch {
    fail(code: "usage", message: error.message, status: 2)
}
do {
    FileHandle.standardOutput.write(encoded(try run(command), pretty: true))
} catch {
    let message = switch command {
    case .mark(let boardURL, let sheet, _): error.markMessage(boardPath: boardURL.filePath, sheet: sheet?.target ?? .only)
    case .edit(let boardURL, let sheet, _): error.editMessage(boardPath: boardURL.filePath, sheet: sheet?.target ?? .only)
    case .crop(let boardURL, _, _): error.cropMessage(boardPath: boardURL.filePath)
    case .done(let boardURL, _): error.doneMessage(boardPath: boardURL.filePath)
    case .wait(let boardURL, _): error.waitMessage(boardPath: boardURL.filePath)
    case .new, .add, .list, .open, .export, .comments, .replay: error.message
    }
    fail(code: error.code, message: message, status: 1)
}
