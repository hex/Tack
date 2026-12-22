import Foundation
import TackCore

private func run(_ command: Command) throws(TackError) -> any Encodable {
    switch command {
    case .new(let boardURL):
        let folder = try BoardFolder.create(at: boardURL)
        return NewOutput(board: folder.path, revision: try folder.read().revision.value)
    case .add(let boardURL, let columns, let images):
        let folder = try BoardFolder.open(at: boardURL)
        var requests: [ImportRequest] = []
        for argument in images {
            requests.append(try importRequest(for: argument))
        }
        // By default every image goes in one row. parseCommand requires at least one
        // image, so the count is a valid ColumnCount.
        let columns = columns ?? ColumnCount(requests.count)!
        let (board, round, thumbnailFailures) = try folder.addRound(requests, columns: columns)
        return AddOutput(
            board: folder.path, revision: board.revision.value, round: round.id.rawValue,
            panels: round.panels.map { panel in
                AddOutput.Panel(id: panel.id.rawValue, label: panel.label, image: folder.path(of: panel.image))
            },
            // Present only when a thumbnail file was not written: a clean add's receipt has no such key.
            thumbnailFailures: thumbnailFailures.isEmpty ? nil : thumbnailFailures.map { failure in
                AddOutput.ThumbnailFailure(
                    image: folder.path(of: failure.image), error: failure.error.code, message: failure.error.message)
            })
    case .list(let boardURL):
        let folder = try BoardFolder.open(at: boardURL)
        return ListOutput(folder: folder, board: try folder.read())
    case .open(let boardURL):
        let board = boardURL.path(percentEncoded: false)
        // Only a missing board or a real name without .tack is refused here; the window shows
        // anything else wrong with it.
        var info = stat()
        guard stat(board, &info) == 0 else {
            if errno == ENOENT { throw .boardNotFound(path: board) }
            throw .io(operation: "open", path: board, errno: errno)
        }
        try BoardFolder.checkRealName(of: boardURL)
        let app = try enclosingApp()
        try openInBackground(board, with: app)
        return OpenOutput(board: board, app: app)
    case .export(let boardURL, let selection, let drawingMarks, let outputURL):
        let folder = try BoardFolder.open(at: boardURL)
        let receipt = try folder.export(selection, drawingMarks: drawingMarks, to: outputURL)
        return ExportOutput(
            board: folder.path, height: receipt.height, output: outputURL.filePath,
            revision: receipt.revision.value, width: receipt.width)
    case .mark(let boardURL, let input):
        // The whole batch is read, and its envelope checked, before the board is opened.
        let batch = try MarkBatch.read(input, boardPath: boardURL.filePath)
        let folder = try BoardFolder.open(at: boardURL)
        let (board, ids) = try folder.mark(batch)
        return MarkOutput(board: folder.path, revision: board.revision.value, ids: ids.map(\.rawValue))
    }
}

private struct MarkOutput: Encodable {
    let board: String
    let revision: UInt64
    let ids: [String]
}

private struct OpenOutput: Encodable {
    let board: String
    let app: String
}

private struct ExportOutput: Encodable {
    let board: String
    let height: Int
    let output: String
    let revision: UInt64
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
    let round: String
    let panels: [Panel]
    let thumbnailFailures: [ThumbnailFailure]?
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

        enum CodingKeys: String, CodingKey {
            case id, label, image, width, height, row, column, imageFrame, labelFrame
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
        }
    }

    let board: String
    let revision: UInt64
    let bounds: Rect
    let rounds: [Round]
    let marks: [Mark]

    init(folder: BoardFolder, board: Board) {
        let layout = BoardLayout(board: board)
        self.board = folder.path
        revision = board.revision.value
        bounds = Rect(layout.bounds)
        rounds = board.rounds.enumerated().map { roundIndex, round in
            let pitch = layout.rounds[roundIndex].cellPitch
            return Round(
                id: round.id.rawValue, columns: round.columns.value,
                cellPitch: Size(width: pitch.width, height: pitch.height),
                panels: layout.placements.filter { $0.roundID == round.id }.map { placement in
                    Panel(
                        id: placement.panel.id.rawValue, label: placement.panel.label,
                        image: folder.path(of: placement.panel.image),
                        width: placement.panel.size.width, height: placement.panel.size.height,
                        row: placement.row, column: placement.column,
                        imageFrame: Rect(placement.imageFrame), labelFrame: Rect(placement.labelFrame))
                })
        }
        marks = board.marks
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
    if case .mark(let boardURL, _) = command {
        fail(code: error.code, message: error.markMessage(boardPath: boardURL.filePath), status: 1)
    }
    fail(code: error.code, message: error.message, status: 1)
}
