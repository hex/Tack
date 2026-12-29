import Darwin
import Foundation

/// The folder at a board's path and that folder's real path, from one look at it, held open. The app's defaults keep what they
/// know of a board under that real path: it is the same one for every path that leads to the board, through links or the data
/// volume's own path, in any case of its letters, with or without a slash at its end.
struct BoardLocation: Sendable {
    /// The path the board was looked for at.
    let path: String
    let folder: FileID
    let realPath: String

    /// Nil when no folder at `url` can be opened for searching.
    init?(ofBoardAt url: URL) {
        let descriptor = open(url.filePath, O_SEARCH | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        self.init(of: descriptor, at: url.filePath)
    }

    /// The board whose folder `descriptor` is open on, found at `path`. Nil when the folder is at no path by now.
    init?(of descriptor: Int32, at path: String) {
        guard let folder = try? FileID(of: descriptor, path: path), let realPath = try? TackCore.realPath(of: descriptor, path: path)
        else { return nil }
        self.path = path
        self.folder = folder
        self.realPath = realPath
    }
}

extension FileID {
    /// What an entry of the app's defaults says of a board's folder. Another board can be at the path the entry is kept under
    /// by the time it is read.
    var entry: [String: String] { ["device": String(device), "inode": String(inode)] }

    /// The folder `entry` names; nil when it names none.
    init?(entry: [String: String]) {
        guard let device = entry["device"].flatMap({ dev_t($0) }), let inode = entry["inode"].flatMap({ ino_t($0) }) else { return nil }
        self.init(device: device, inode: inode)
    }
}

/// Writes `entry` under `key` into the defaults `domain`: the bundle id of the app they belong to, running or not, or the absolute
/// path of a defaults file without its ending. False when they cannot be written.
func writeEntry(_ entry: [String: String], forKey key: String, in domain: String) -> Bool {
    let defaults = domain as CFString
    CFPreferencesSetValue(key as CFString, entry as CFDictionary, defaults, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    return CFPreferencesSynchronize(defaults, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
}
