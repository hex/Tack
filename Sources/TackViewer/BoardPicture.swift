import Foundation
import OSLog
import TackCore

/// The sheet a PNG is to show, as a window showed it when the PNG was asked for.
public struct PicturedSheet: Hashable, Sendable {
    public let id: SheetID
    /// The sheet's name when its board has other sheets, which the PNG's name then tells it from.
    public let name: SheetName?
    /// The folder of its board: another one at the board's path holds another board.
    let folderID: FileID
}

/// A PNG of a sheet or selected pictures with their marks, for export or sharing. The app writes it
/// off the main thread, then gives what came of it to `AppRouting.pictured`.
public final class BoardPicture: Equatable, Sendable {
    /// What the PNG is for.
    public enum Use: Equatable, Sendable {
        /// Export…: it goes to this place, chosen in the Save panel.
        case export(to: URL, replacing: PNGReplacement? = nil)
        /// Export Selection… writes these pictures as they lie on the sheet when it is read.
        case selection([PanelID], to: URL, replacing: PNGReplacement? = nil)
        /// Share…, pressed on the window's controls or else picked from the menu: it goes into this folder.
        case share(ShareFolder, fromControls: Bool)
    }

    let window: WindowID
    let use: Use
    /// How wide it is, unless that is too large for an export.
    private static let width = ExportWidth(2000)!
    private let sheet: PicturedSheet
    private let board: URL

    init(of sheet: PicturedSheet, on board: URL, in window: WindowID, for use: Use) {
        self.sheet = sheet
        self.board = board
        self.window = window
        self.use = use
    }

    public static func == (left: BoardPicture, right: BoardPicture) -> Bool { left === right }

    var isShare: Bool {
        if case .share = use { return true }
        return false
    }

    /// The name of the PNG of `sheet` on the board at `board`: the board's, and the sheet's when the board has others,
    /// with a dash for a slash and for a colon, which the Finder shows as a slash, cut to fit a file's name.
    public static func name(of sheet: PicturedSheet, on board: URL) -> String {
        let ending = ".png"
        var name = board.deletingPathExtension().lastPathComponent
        if let sheet = sheet.name { name += " \(sheet.rawValue)" }
        // By scalars: an accent after a slash joins it into one character, which is still a slash in a path.
        name = String(String.UnicodeScalarView(name.unicodeScalars.map { $0 == "/" || $0 == ":" ? "-" : $0 }))
        while name.utf8.count + ending.utf8.count > Int(NAME_MAX) { name.removeLast() }
        return name + ending
    }

    /// Writes the PNG, here: it reads and draws the requested images at full size, so runs off the main thread. The folder of
    /// a share that fails goes.
    public func perform() -> CompletedPicture {
        CompletedPicture(picture: self, outcome: Result { () throws(TackError) in
            switch use {
            case .export(let place, let replacement), .selection(_, let place, let replacement):
                try write(to: place, replacing: replacement)
                return place
            case .share(let folder, _):
                do throws(TackError) {
                    let place = try folder.make().appending(path: Self.name(of: sheet, on: board))
                    try write(to: place)
                    return place
                } catch {
                    folder.remove()
                    throw error
                }
            }
        })
    }

    /// Writes it at `place`. Fails as `BoardFolder.export` does, with board-not-found too when the board's path leads to
    /// another folder than the one the sheet was shown from.
    private func write(to place: URL, replacing replacement: PNGReplacement? = nil) throws(TackError) {
        let selection: ExportSelection = switch use {
        case .selection(let ids, _, _): .pictures(ids, upTo: Self.width)
        case .export, .share: .boardUpTo(width: Self.width)
        }
        _ = try BoardFolder.open(at: board).export(
            selection, of: .id(sheet.id), from: sheet.folderID, drawingMarks: true, to: place, replacing: replacement)
    }
}

/// A PNG of a board and what came of it: where it is. Only `BoardPicture.perform` makes one.
public struct CompletedPicture: Sendable {
    let picture: BoardPicture
    let outcome: Result<URL, TackError>

    fileprivate init(picture: BoardPicture, outcome: Result<URL, TackError>) {
        self.picture = picture
        self.outcome = outcome
    }
}

/// A folder under the system's temporary folder for the PNG of one share.
public struct ShareFolder: Hashable, Sendable {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "tack-share-\(UUID().uuidString.lowercased())", directoryHint: .isDirectory)

    public init() {}

    /// Makes the folder, which only the user can open, and gives where it is.
    fileprivate func make() throws(TackError) -> URL {
        guard mkdir(url.filePath, 0o700) == 0 else { throw .io(operation: "create", path: url.filePath, errno: errno) }
        return url
    }

    /// Removes the folder with what it holds, when it was made. What cannot be removed is left to the system, which
    /// clears its temporary folder itself, and the log says so.
    public func remove() {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Logger(subsystem: "com.hexul.tack", category: "share")
                .error("could not remove \(url.filePath, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
