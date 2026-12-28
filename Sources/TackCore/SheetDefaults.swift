import Darwin
import Foundation

/// The entries of the app's defaults that say which sheet of a board its window shows: the one it showed last, a sheet's
/// id, which the app writes, and the sheet or the picture `tack open` asked for, a `SheetRequest`, which the command writes
/// and the app takes out once it showed it. The app and whatever else reads or writes them go through here.
public struct SheetDefaults: Sendable {
    /// The board's folder, whose real path the keys hold: both come from one look at the folder, held open.
    public let folder: FileID
    private let board: String
    private let realPath: String

    public var shownKey: String { "Shown Sheet \(realPath)" }
    public var askedKey: String { "Asked Sheet \(realPath)" }

    /// The entries of the board at `url`: the same ones for every path that leads to the board, through links or the data
    /// volume's own path, in any case of its letters, with or without a slash at its end. Nil when no folder at `url`
    /// can be opened for searching.
    public init?(ofBoardAt url: URL) {
        let descriptor = open(url.filePath, O_SEARCH | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        self.init(of: descriptor, at: url.filePath)
    }

    /// The entries of the board whose folder `descriptor` is open on, found at the path `board`. Nil when the folder is at no
    /// path by now.
    init?(of descriptor: Int32, at board: String) {
        guard let folder = try? FileID(of: descriptor, path: board), let path = try? TackCore.realPath(of: descriptor, path: board)
        else { return nil }
        self.board = board
        self.folder = folder
        realPath = path
    }

    /// Asks for `sheet` in the defaults `domain`, for the app they belong to, running or not, to show when it is next
    /// asked for the board. `domain` is that app's bundle id, or the absolute path of a defaults file without its ending.
    /// Fails as `FileID.confirmBoard(at:)` does when the board's path leads to another folder by now, and with
    /// sheet-not-remembered when the defaults cannot be written.
    public func ask(for sheet: SheetID, in domain: String) throws(TackError) {
        try ask(for: .sheet(sheet), in: domain)
    }

    /// Asks for `picture`, on whatever sheet it is then, as `ask` does for a sheet.
    public func ask(for picture: PanelID, in domain: String) throws(TackError) {
        try ask(for: .picture(picture), in: domain)
    }

    private func ask(for wanted: SheetRequest.Wanted, in domain: String) throws(TackError) {
        try folder.confirmBoard(at: board)
        let defaults = domain as CFString
        CFPreferencesSetValue(
            askedKey as CFString, SheetRequest(wanted: wanted, folder: folder).entry as CFDictionary, defaults,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(defaults, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw .sheetNotRemembered(domain: domain)
        }
    }

    /// The request `defaults` hold under the board's path; nil when they hold none.
    public func request(in defaults: UserDefaults) -> SheetRequest? {
        SheetRequest(entry: defaults.object(forKey: askedKey))
    }

    /// Takes `request` out of `defaults`. One that took its place since it was read stays; only one the command writes
    /// between this look and the removal right after it is lost.
    public func end(_ request: SheetRequest, in defaults: UserDefaults) {
        guard self.request(in: defaults) == request else { return }
        defaults.removeObject(forKey: askedKey)
    }
}

/// A sheet or a picture asked for, with the folder of the board it was found on: another board can be at the path the request
/// is kept under by the time it is read, with a sheet of the same id.
public struct SheetRequest: Equatable, Sendable {
    public enum Wanted: Equatable, Sendable {
        case sheet(SheetID)
        /// A picture, and the sheet it is on.
        case picture(PanelID)
    }

    public let wanted: Wanted
    public let folder: FileID

    init(wanted: Wanted, folder: FileID) {
        self.wanted = wanted
        self.folder = folder
    }

    /// The picture asked for; nil when a sheet is.
    public var picture: PanelID? {
        if case .picture(let picture) = wanted { picture } else { nil }
    }

    /// The sheet of `board` to show; nil when it does not have what is asked for.
    public func sheet(on board: Board) -> SheetID? {
        switch wanted {
        case .sheet(let sheet): board.sheets.contains { $0.id == sheet } ? sheet : nil
        case .picture(let picture): board.sheet(of: picture)?.id
        }
    }

    /// The request as the defaults hold it.
    var entry: [String: String] {
        let (key, id) = switch wanted {
        case .sheet(let sheet): ("sheet", sheet.rawValue)
        case .picture(let picture): ("picture", picture.rawValue)
        }
        return [key: id, "device": String(folder.device), "inode": String(folder.inode)]
    }

    /// Nil when `entry` is not one that `SheetRequest.entry` makes.
    init?(entry: Any?) {
        guard let entry = entry as? [String: String], entry.count == 3,
              let wanted = entry["sheet"].flatMap(SheetID.init(rawValue:)).map(Wanted.sheet)
                  ?? entry["picture"].flatMap(PanelID.init(rawValue:)).map(Wanted.picture),
              let device = entry["device"].flatMap({ dev_t($0) }), let inode = entry["inode"].flatMap({ ino_t($0) })
        else { return nil }
        self.init(wanted: wanted, folder: FileID(device: device, inode: inode))
    }
}
