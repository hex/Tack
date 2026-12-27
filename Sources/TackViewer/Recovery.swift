import Foundation
import TackCore

/// What recovery offers for a temporary board a scan found. Only Move to Trash changes anything on disk.
public enum RecoveryChoice: Equatable, Sendable {
    /// Open it again as a temporary board.
    case reopen
    /// Open the board where its save put it, at this URL.
    case openSaved(URL)
    /// Show its folder in the Finder.
    case reveal
    /// Leave it as it is, to be found again.
    case later
    case moveToTrash

    /// The choices for what a scan found.
    static func offered(_ state: FoundState) -> [RecoveryChoice] {
        switch state {
        case .recoverable(_, let lastDrop): offered(lastDrop: lastDrop)
        case .nothingAdded: [.reveal, .later, .moveToTrash]
        // Its folder is gone, unless something kept it.
        case .saved(let board, let folderLeft):
            [.openSaved(URL(filePath: board, directoryHint: .isDirectory))] + (folderLeft == nil ? [.later] : [.reveal, .later])
        case .inUse: []
        case .problem: [.reveal, .later]
        }
    }

    /// The choices for a board whose record names `lastDrop` as the last drop begun on it, as the scan gives
    /// it.
    public static func offered(lastDrop: LastDrop?) -> [RecoveryChoice] {
        // A record naming no drop never named the board: whose its rounds are is not known.
        lastDrop == nil ? [.reveal, .later, .moveToTrash] : [.reopen, .reveal, .later, .moveToTrash]
    }

    public var title: String {
        switch self {
        case .reopen: "Reopen"
        case .openSaved: "Open Saved Board"
        case .reveal: "Reveal in Finder"
        case .later: "Later"
        case .moveToTrash: "Move to Trash…"
        }
    }
}

/// An entry of the store of temporary boards, as a scan found it.
public struct RecoveryEntry: Equatable, Sendable {
    public let id: DraftID
    /// Its folder in the store.
    public let folder: URL
    public let state: FoundState
    /// When its board.json last changed, where the board is now; nil when that cannot be read.
    public let changed: Date?

    /// What recovery offers for it, none when another copy of Tack holds it.
    public var choices: [RecoveryChoice] { RecoveryChoice.offered(state) }

    /// What the scan found, in words.
    public var message: String { state.message }

    /// Says when its board last changed, in `format`'s words.
    public func dateLine(_ format: (Date) -> String) -> String {
        changed.map { "Last changed \(format($0))" } ?? "Date unavailable"
    }
}

/// What the recovery window shows.
public struct RecoveryList: Equatable, Sendable {
    public let entries: [RecoveryEntry]
    /// What came of the last scan, or of the last move to the Trash, when it needs saying.
    public let message: String?
    /// The boards being reopened or moved to the Trash.
    public internal(set) var busy: Set<DraftID> = []

    /// The choices `entry` has now: none while the last one made for it is being done.
    public func choices(for entry: RecoveryEntry) -> [RecoveryChoice] {
        entries.contains(entry) && !busy.contains(entry.id) ? entry.choices : []
    }

    public var isEmpty: Bool { entries.isEmpty && message == nil }

    public var title: String {
        entries.count == 1 ? "1 temporary board to recover" : "\(entries.count) temporary boards to recover"
    }
}

/// A scan of the store of temporary boards. The app makes it off the main thread, on the queue that looks
/// requests up, then gives what it found to `AppRouting.recovered`.
public final class RecoveryScan: Equatable, Sendable {
    /// Whether File > Recover Temporary Boards… asked for it, rather than a launch.
    private let asked: Bool
    private let store: DraftStore

    init(asked: Bool, in store: DraftStore) {
        self.asked = asked
        self.store = store
    }

    public static func == (left: RecoveryScan, right: RecoveryScan) -> Bool { left === right }

    /// Scans, here: it blocks on the boards' files, and settles a save a crash stopped, as the store does.
    public func perform() -> CompletedScan {
        CompletedScan(asked: asked, found: Result { () throws(DraftStoreError) in
            try store.recoverableDrafts().map { RecoveryEntry($0, in: store) }
        })
    }
}

/// What a scan found. Only `RecoveryScan.perform` makes one.
public struct CompletedScan: Sendable {
    let asked: Bool
    let found: Result<[RecoveryEntry], DraftStoreError>
}

/// A move to the Trash of what recovery lists, confirmed as it was listed. The app makes it off the main
/// thread, on the queue that looks requests up, then gives what came of it to `AppRouting.trashed`.
public final class RecoveryTrash: Equatable, Sendable {
    private let entry: RecoveryEntry
    private let store: DraftStore

    init(_ entry: RecoveryEntry, in store: DraftStore) {
        self.entry = entry
        self.store = store
    }

    public static func == (left: RecoveryTrash, right: RecoveryTrash) -> Bool { left === right }

    /// Looks at the entry again, and moves its folder to the Trash when it is as it was listed, here:
    /// it blocks on the board's files. `moveToTrash` moves the folder as it does for
    /// `DraftOperation.perform`, under a lease taken for this move alone.
    public func perform(movingToTrash moveToTrash: (URL) throws(TrashRefusal) -> Void) -> CompletedTrash {
        do throws(DraftStoreError) {
            let now = try store.recoverableDrafts().first { $0.name == entry.id.rawValue }.map { RecoveryEntry($0, in: store) }
            guard let now, now.state == entry.state else { return CompletedTrash(id: entry.id, outcome: .changed(now)) }
            let moved = try store.openDraft(entry.id).withFolderToTrash { folder in
                Result { () throws(TrashRefusal) in try moveToTrash(folder) }
            }
            switch moved {
            case .success: return CompletedTrash(id: entry.id, outcome: .moved)
            case .failure(let refusal):
                return CompletedTrash(id: entry.id, outcome: .failed(.notMoved(path: entry.folder.filePath, reason: refusal.reason)))
            }
        } catch {
            return CompletedTrash(id: entry.id, outcome: .failed(.refused(error)))
        }
    }
}

/// What came of a move to the Trash from recovery. Only `RecoveryTrash.perform` makes one.
public struct CompletedTrash: Sendable {
    enum Outcome {
        case moved
        /// Nothing was moved: the entry is this one now, or its folder is gone.
        case changed(RecoveryEntry?)
        case failed(TrashFailure)
    }

    let id: DraftID
    let outcome: Outcome
}

extension RecoveryEntry {
    fileprivate init(_ found: FoundDraft, in store: DraftStore) {
        guard let id = DraftID(rawValue: found.name) else { preconditionFailure("\(found.name) is no id, and a scan gives ids") }
        let folder = store.root.appending(path: found.name, directoryHint: .isDirectory)
        let board: String
        if case .saved(let saved, _) = found.state {
            board = saved
        } else {
            board = folder.appending(path: DraftStore.boardName, directoryHint: .isDirectory).filePath
        }
        let changed = try? FileManager.default.attributesOfItem(atPath: "\(board)/board.json")[.modificationDate] as? Date
        self.init(id: id, folder: folder, state: found.state, changed: changed)
    }
}

extension FoundState {
    fileprivate var message: String {
        switch self {
        case .recoverable(_, .committed): "The last images dropped on it were added."
        case .recoverable(_, .notCommitted): "The last images dropped on it are not on it."
        case .recoverable(_, .mayHaveBeenRemoved): LastDrop.mayHaveBeenRemovedMessage
        case .recoverable(_, nil): "Its record names none of the rounds on it, so whose they are is not known."
        case .nothingAdded: "Nothing was ever added to it."
        case .saved(let board, let folderLeft):
            "It was saved at \(board)." + (folderLeft.map { " Its temporary folder stays: \(sentence($0.message))" } ?? "")
        case .inUse: DraftRequest.busyMessage
        case .problem(let problem): "Tack can’t use it: \(sentence(problem.message))"
        }
    }
}
