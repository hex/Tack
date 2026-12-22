import Foundation
import OSLog
import TackCore

/// A PNG to write of the board of a window, whole and with its marks, for Export as PNG… or Share…. The app writes it
/// off the main thread, then gives what came of it to `AppRouting.pictured`.
public final class BoardPicture: Equatable, Sendable {
    /// What the PNG is for.
    public enum Use: Equatable, Sendable {
        /// Export as PNG…: it goes to this place, chosen in the Save panel.
        case export(to: URL)
        /// Share…, pressed on the window's controls or else picked from the menu: it goes into this folder.
        case share(ShareFolder, fromControls: Bool)
    }

    let window: WindowID
    let use: Use
    private let board: URL

    init(of board: URL, in window: WindowID, for use: Use) {
        self.board = board
        self.window = window
        self.use = use
    }

    public static func == (left: BoardPicture, right: BoardPicture) -> Bool { left === right }

    var isShare: Bool {
        if case .share = use { return true }
        return false
    }

    /// The name of the PNG of the board at `board`.
    public static func name(of board: URL) -> String {
        "\(board.deletingPathExtension().lastPathComponent).png"
    }

    /// Writes the PNG, here: it reads and draws every image at full size, so runs off the main thread. The folder of
    /// a share that fails goes.
    public func perform() -> CompletedPicture {
        CompletedPicture(picture: self, outcome: Result { () throws(TackError) in
            switch use {
            case .export(let place):
                try write(to: place)
                return place
            case .share(let folder, _):
                do throws(TackError) {
                    let place = try folder.make().appending(path: Self.name(of: board))
                    try write(to: place)
                    return place
                } catch {
                    folder.remove()
                    throw error
                }
            }
        })
    }

    /// Writes it at `place`, as wide as `BoardLayout.exportWidth` says. Fails as `BoardFolder.export` does.
    private func write(to place: URL) throws(TackError) {
        let folder = try BoardFolder.open(at: board)
        let width = BoardLayout(board: try folder.read()).exportWidth
        _ = try folder.export(.board(width: width), drawingMarks: true, to: place)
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
