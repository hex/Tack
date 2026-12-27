import TackCore

/// The saved boards open that `tack open` showed in the background, or that something other than the app changed, since
/// the person last looked at them: at the key window of the front app, or at one they click or scroll in.
public struct UnseenBoards: Sendable {
    private struct Window: Sendable {
        var isUnseen: Bool
        /// The folder and the revision of the last reading; nil until the first.
        var last: (folder: FileID, revision: Revision)?
        /// The app's own writes that no reading has shown yet. Each makes one revision.
        var ownWrites: UInt64 = 0
    }

    private var windows: [WindowID: Window] = [:]

    public init() {}

    /// What the Dock icon says; nil when every board was looked at.
    public var badge: String? {
        let count = windows.values.count { $0.isUnseen }
        return count == 0 ? nil : String(count)
    }

    public mutating func opened(_ id: WindowID, inBackground: Bool) {
        windows[id] = Window(isUnseen: inBackground)
    }

    /// A window open before came to the front of the screen, for a board asked for again.
    public mutating func broughtForward(_ id: WindowID, inBackground: Bool) {
        if inBackground { windows[id]?.isUnseen = true }
    }

    /// The app starts a write to the board of the window.
    public mutating func writes(on id: WindowID) {
        windows[id]?.ownWrites += 1
    }

    /// A write the app started left the board as it was.
    public mutating func wroteNothing(on id: WindowID) {
        guard let window = windows[id], window.ownWrites > 0 else { return }
        windows[id]?.ownWrites -= 1
    }

    /// The window read its board well. The first reading of a folder is what later ones are compared with. `claims` are the
    /// revisions in which a waiter took comments, which are no news: the person sent those.
    public mutating func read(_ revision: Revision, in folder: FileID, on id: WindowID, claims: [Revision] = [], looking: Bool) {
        guard var window = windows[id] else { return }
        let last = window.last
        window.last = (folder, revision)
        if looking { window.isUnseen = false }
        if let last, last.folder == folder, last.revision < revision {
            let claimed = claims.count { last.revision < $0 && $0 <= revision }
            let written = revision.value - last.revision.value - UInt64(claimed)
            if !looking, written > window.ownWrites { window.isUnseen = true }
            window.ownWrites -= min(written, window.ownWrites)
        }
        windows[id] = window
    }

    public mutating func looked(at id: WindowID) {
        windows[id]?.isUnseen = false
    }

    public mutating func closed(_ id: WindowID) {
        windows[id] = nil
    }
}
