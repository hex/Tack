import Darwin
import Foundation
import TackCore

/// Where a request to open a board came from, kept with it until the board shows.
public enum OpenOrigin: Hashable, Sendable {
    /// A URL event: Finder, `tack open` or another app. External, even while Tack is active.
    case urlEvent
    /// The blank board: a drop on it, or a pick from it.
    case blankBoard
    /// A drop on a board window, a temporary board's or a saved one's.
    case boardWindow
}

/// A saved board to show, at its path with links resolved: a path outside the store of temporary
/// boards.
public struct ResolvedBoard: Hashable, Sendable {
    /// The board's path, links resolved; when it leads nowhere, its folder's links resolved.
    public let path: String
    public let origin: OpenOrigin

    public init(path: String, origin: OpenOrigin) {
        self.path = path
        self.origin = origin
    }
}

/// One item of a drag or a picker's selection, as the app reads it from the pasteboard.
public enum OfferedItem: Hashable, Sendable {
    /// A URL: a file's, or another kind, such as a web address.
    case url(URL)
    /// Text, a promised file, pixels or anything else that is not a URL.
    case notAFile
}

/// The window an offer is dropped on.
public enum DropTarget: Hashable, Sendable {
    /// The blank board.
    case blankBoard
    /// The window of the temporary board `DraftID`, which this process holds.
    case draft(DraftID)
    /// A saved board's window.
    case savedBoard

    var origin: OpenOrigin {
        switch self {
        case .blankBoard: .blankBoard
        case .draft, .savedBoard: .boardWindow
        }
    }
}

/// The temporary boards a path may lead to: those in `store`, and which of them this process holds.
public struct DraftOwnership: Sendable {
    public let store: DraftStore
    public let held: Set<DraftID>

    public init(store: DraftStore, held: Set<DraftID>) {
        self.store = store
        self.held = held
    }
}

/// What a whole offer does on its target.
public enum DropIntent: Equatable, Sendable {
    /// Open this saved board in a window of its own; the target stays as it is.
    case open(ResolvedBoard)
    /// Show the window of this temporary board, which this process holds: it stays temporary.
    case reuse(DraftID)
    /// This temporary board is open in another copy of Tack, which holds it: nothing opens.
    case busy(DraftID)
    /// This temporary board is held by no process, as one left by a crash: reopen it as a temporary
    /// board, through the store.
    case reopen(DraftID)
    /// Make a temporary board whose first round holds these images, one row in this order.
    case startDraft([ImportRequest])
    /// Add these images to the temporary board as one round, one row in this order.
    case addRound(to: DraftID, [ImportRequest])
    /// Add these images to the saved board of the window as one round, one row in this order: to the sheet the window
    /// showed when they were dropped on it.
    case addToBoard([ImportRequest])
    case refused(DropRefusal)
}

/// Why an offer does nothing. A refused offer opens nothing and adds nothing, also for the items
/// in it that would do on their own.
public enum DropRefusal: Equatable, Sendable {
    /// Nothing, or something other than files: text, a web address, a promised file or pixels.
    case filesOnly
    /// More than one board, or a board with anything else.
    case oneBoardOnly
    /// A folder that is not a board, or a package of another kind, at `path`: never searched.
    case folder(path: String)
    /// An entry at `path` that is not a regular file, such as a FIFO: it is not an image, and is
    /// not opened.
    case notAnImage(path: String)
    /// Looking up `path` failed with `errno`: a broken link, a missing file or a folder that may
    /// not be searched.
    case lookup(path: String, errno: Int32)
    /// The lone board cannot be opened, for the reason BoardFolder gives, which names its real path.
    case board(TackError)
    /// Images dropped on the window of a saved board that showed no sheet then, for them to go to.
    case noSheetShown
    /// A board at `path`, links resolved, inside the store of temporary boards but not where the
    /// store puts one: no temporary board it holds, and never shown as a saved board.
    case notATemporaryBoard(path: String)
    /// The temporary board cannot be looked at, for the store's reason.
    case temporaryBoard(DraftStoreError)
    /// A temporary board at `path` that no round was ever added to, as a crash during its first drop
    /// leaves one: there is nothing on it to reopen.
    case emptyTemporaryBoard(path: String)
    /// A temporary board at `path` with rounds on it that its draft's record does not name, as a
    /// crash before the record named it leaves one once `tack add` adds to it: whose board it is is
    /// not known, so it is not reopened.
    case unrecordedTemporaryBoard(path: String)
}

/// Turns a drop or a picker's selection into what it does, from the whole offer as it is on disk
/// at the call: a hover and the drop after it each look again. Reads, never writes: it opens no
/// file but a lone board's board.json and, for a temporary board nobody holds, its folder and
/// record, under a lease let go before it returns.
public enum BoardIntake {
    /// The board a URL event names, links resolved: a temporary board in `drafts`' store as the store
    /// holds it, or else a saved board, of which nothing is checked: its window shows what is wrong
    /// with it.
    public static func resolve(_ url: URL, origin: OpenOrigin, drafts: DraftOwnership) -> DropIntent {
        guard url.isFileURL, isOnThisMachine(url) else { return .refused(.filesOnly) }
        let path = canonicalPath(of: url.filePath)
        if let temporary = temporaryBoard(at: path, drafts) { return temporary }
        return .open(ResolvedBoard(path: path, origin: origin))
    }

    /// A lone board opens on its own whatever the target. Any board with anything else, any item
    /// that is not a local file, and any item that cannot be an image refuse the whole offer, which
    /// otherwise is one round of images on the target, in the order given, repeats kept, each named
    /// as it is: no "=" in a name is read as a label.
    public static func classify(_ offer: [OfferedItem], on target: DropTarget, drafts: DraftOwnership) -> DropIntent {
        let items = offer.map(Item.init)
        guard !items.isEmpty else { return .refused(.filesOnly) }
        if items.contains(where: \.isBoard) {
            guard items.count == 1, case .board(let board) = items[0] else { return .refused(.oneBoardOnly) }
            if let temporary = temporaryBoard(at: board.filePath, drafts) { return temporary }
            do throws(TackError) {
                _ = try BoardFolder.open(at: board)
            } catch {
                return .refused(.board(error))
            }
            return .open(ResolvedBoard(path: board.filePath, origin: target.origin))
        }
        // Anything that is not a file refuses the offer before a file that is refused, wherever it is.
        if items.contains(where: \.isNotAFile) { return .refused(.filesOnly) }
        for case .refused(let refusal) in items { return .refused(refusal) }
        // Every item left is a regular file.
        let requests = items.compactMap { item -> ImportRequest? in
            guard case .image(let source) = item else { return nil }
            return ImportRequest(source: source, label: nil)
        }
        switch target {
        case .blankBoard: return .startDraft(requests)
        case .draft(let id): return .addRound(to: id, requests)
        case .savedBoard: return .addToBoard(requests)
        }
    }
}

/// What one offered item is, looked up on disk without opening it.
private enum Item {
    /// A board, or what claims to be one: its name, or its real name, ends in .tack. Its real path,
    /// or when it leads nowhere its folder's, for BoardFolder to name what is wrong.
    case board(URL)
    /// A regular file, which the import may take as an image; its URL as offered.
    case image(URL)
    case notAFile
    case refused(DropRefusal)

    init(_ offered: OfferedItem) {
        guard case .url(let url) = offered, url.isFileURL, isOnThisMachine(url) else {
            self = .notAFile
            return
        }
        let path = url.filePath
        var info = stat()
        // stat follows links and reads no file, so a FIFO or a device is never opened.
        guard stat(path, &info) == 0, let real = realPath(of: path) else {
            let failure = errno
            self = url.pathExtension == BoardFolder.fileExtension
                ? .board(URL(filePath: canonicalPath(of: path))) : .refused(.lookup(path: path, errno: failure))
            return
        }
        let resolved = URL(filePath: real)
        if url.pathExtension == BoardFolder.fileExtension || resolved.pathExtension == BoardFolder.fileExtension {
            self = .board(resolved)
            return
        }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: self = .refused(.folder(path: path))
        case S_IFREG: self = .image(url)
        default: self = .refused(.notAnImage(path: path))
        }
    }

    var isBoard: Bool {
        if case .board = self { return true }
        return false
    }

    var isNotAFile: Bool {
        if case .notAFile = self { return true }
        return false
    }
}

/// Whether the file URL `url` names this machine: no host, or localhost. Another host's file is
/// never looked up at the same path here.
private func isOnThisMachine(_ url: URL) -> Bool {
    guard let host = url.host(percentEncoded: false), !host.isEmpty else { return true }
    return host.lowercased() == "localhost"
}

/// What a board at `path`, links resolved, is when it is in `drafts`' store: nil when it is not. It is
/// in the store when a folder it is in is the store's folder by device and inode, whatever path names
/// that folder, as the data volume's firmlinks give a second one. Only a board where the store puts
/// one, the board of a folder named as a temporary board's id, is one: shown again when this process
/// holds it, busy when another lease holds it, reopened when nobody does and a round was added to
/// it. A board nobody holds is looked at under a lease of its own, let go before this returns.
private func temporaryBoard(at path: String, _ drafts: DraftOwnership) -> DropIntent? {
    guard let inside = components(of: path, below: drafts.store.root.filePath) else { return nil }
    guard inside.count == 2, inside[1] == DraftStore.boardName, let id = DraftID(rawValue: String(inside[0])) else {
        return .refused(.notATemporaryBoard(path: path))
    }
    if drafts.held.contains(id) { return .reuse(id) }
    do throws(DraftStoreError) {
        let draft = try drafts.store.openDraft(id)
        let lastDrop = try draft.lastDrop()
        do throws(TackError) {
            // A board at revision 0 never committed a round.
            guard try BoardFolder.open(at: draft.boardURL).read().revision != Revision(0) else {
                return .refused(.emptyTemporaryBoard(path: path))
            }
        } catch {
            return .refused(.board(error))
        }
        // A record naming no drop never named the board, which tack add may have added rounds to.
        guard lastDrop != nil else { return .refused(.unrecordedTemporaryBoard(path: path)) }
    } catch {
        if case .inUse = error { return .busy(id) }
        return .refused(.temporaryBoard(error))
    }
    return .reopen(id)
}

/// The components of `path` below the folder `root` names, when one of the folders `path` is in
/// is that folder by device and inode; nil when none is. Only the folders `path` is in are looked up,
/// links not followed, never the entry at `path`, which may be gone.
private func components(of path: String, below root: String) -> [Substring]? {
    var rootInfo = stat()
    guard stat(root, &rootInfo) == 0 else { return nil }
    var inside: [Substring] = []
    var folder = Substring(path)
    while let slash = folder.lastIndex(of: "/") {
        inside.insert(folder[folder.index(after: slash)...], at: 0)
        folder = folder[..<slash]
        var info = stat()
        if lstat(folder.isEmpty ? "/" : String(folder), &info) == 0, info.st_dev == rootInfo.st_dev, info.st_ino == rootInfo.st_ino {
            return inside
        }
    }
    return nil
}

/// `path` with links resolved; when it leads nowhere, its folder's real path and its name, so an
/// entry that is gone is still named as in the folder it would be in; as given when its folder
/// leads nowhere too.
private func canonicalPath(of path: String) -> String {
    if let real = realPath(of: path) { return real }
    let url = URL(filePath: path)
    guard let folder = realPath(of: url.deletingLastPathComponent().filePath) else { return path }
    return URL(filePath: folder, directoryHint: .isDirectory).appending(component: url.lastPathComponent).filePath
}

/// `path` with links resolved, or nil when it leads nowhere.
private func realPath(of path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}
