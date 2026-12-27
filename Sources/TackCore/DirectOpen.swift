import Darwin
import Foundation

/// What the command asks of a running Tack without Launch Services: to show one board. Each copy of the app listens
/// at an address of its own and answers `taken` once the board is queued for its main thread.
public enum DirectOpen {
    /// The variables that start the app's bench mode. An app in bench mode does not listen.
    public static let benchVariables = ["TACK_BENCH", "TACK_BENCH_LOG"]
    /// The form of a request's bytes, sent with them. A listener refuses any other.
    public static let version: Int32 = 1
    /// The answer of an app that queued the board.
    public static let taken = Data([1])

    /// Where the copy of the app in the folder `app` listens, links followed: one address for each user and folder,
    /// so that a board reaches the copy the command belongs to and no other. nil when the folder cannot be looked up.
    public static func address(ofAppAt app: String) -> String? {
        var info = stat()
        guard stat(app, &info) == 0 else { return nil }
        let folder = FileID(info)
        return "tack.open.\(version).\(getuid()).\(folder.device).\(folder.inode)"
    }

    /// The request for `board`: its path's UTF-8 bytes. nil unless the path is absolute, has no zero byte and is
    /// at most PATH_MAX bytes long.
    public static func message(for board: String) -> Data? {
        let bytes = Data(board.utf8)
        return isAbsolutePath(bytes) ? bytes : nil
    }

    /// The board a request of `version` asks for; nil when the version is another one, or the bytes are missing,
    /// are no UTF-8 or are not what `message(for:)` makes. Whether a board is at the path is not looked up.
    public static func board(in message: Data?, version: Int32) -> String? {
        guard version == self.version, let message, isAbsolutePath(message) else { return nil }
        return String(validating: message, as: UTF8.self)
    }

    private static func isAbsolutePath(_ bytes: Data) -> Bool {
        bytes.first == UInt8(ascii: "/") && bytes.count <= Int(PATH_MAX) && !bytes.contains(0)
    }

    /// Whether the app that listens at `address` took `board`. False when nobody listens there, the path makes no
    /// request, the request is not sent within 50 ms, no answer comes within 200 ms or the answer is another one.
    /// An app that was too slow to answer can still show the board later.
    public static func send(_ board: String, to address: String) -> Bool {
        guard let message = message(for: board), let listener = CFMessagePortCreateRemote(nil, address as CFString) else {
            return false
        }
        var answer: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(
            listener, version, message as CFData, 0.05, 0.2, CFRunLoopMode.defaultMode.rawValue, &answer)
        guard status == kCFMessagePortSuccess, let answer else { return false }
        return answer.takeRetainedValue() as Data == taken
    }

    /// Whether a running app took the board `send` sends. `send` is not called when `environment` has a bench
    /// variable, whatever its value: those reach an app only as Launch Services starts it.
    public static func isTaken(environment: [String: String], send: () -> Bool) -> Bool {
        benchVariables.allSatisfy { environment[$0] == nil } && send()
    }
}
