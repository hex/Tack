import CoreGraphics
import Foundation
import ImageIO
@testable import TackCore
import TackViewer
import Testing
import UniformTypeIdentifiers

/// A folder under the system temporary folder, removed when the value goes away.
final class TemporaryFolder: Sendable {
    let url: URL

    init() throws {
        let created = FileManager.default.temporaryDirectory
            .appending(path: "tack-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: created, withIntermediateDirectories: false)
        // The real path, as the command sees it through getcwd: /var is a link to /private/var.
        let real = try #require(realpath(created.path(percentEncoded: false), nil))
        defer { free(real) }
        url = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    func path(_ name: String) -> String {
        url.appending(path: name).path(percentEncoded: false)
    }

    deinit {
        // Tests chmod some files and folders; give write access back so removal succeeds.
        if let paths = FileManager.default.enumerator(atPath: url.path(percentEncoded: false)) {
            for case let relative as String in paths {
                chmod(url.appending(path: relative).path(percentEncoded: false), 0o755)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }
}

/// The JSON of a stored board.json with one sheet, for a test that changes it by hand, past the checks
/// `tack` makes.
struct StoredBoard {
    var revision: Int
    /// The one sheet's keys: `id`, `name`, `rounds` and `marks`.
    var sheet: [String: Any]

    init(_ path: String) throws {
        let document = try #require(try JSONSerialization.jsonObject(with: fileBytes(path)) as? [String: Any])
        try #require(Set(document.keys) == ["format", "revision", "sheets"] && document["format"] as? Int == 3)
        let sheets = try #require(document["sheets"] as? [[String: Any]])
        try #require(sheets.count == 1)
        revision = try #require(document["revision"] as? Int)
        sheet = sheets[0]
    }

    func json() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": 3, "revision": revision, "sheets": [sheet]])
    }
}

/// Most tests work on a board with one sheet, whose rounds and marks these give and change.
extension Board {
    fileprivate var onlySheet: BoardSheet {
        precondition(sheets.count == 1, "a test took a board with \(sheets.count) sheets for a board with one")
        return sheets[0]
    }

    var rounds: [Round] { onlySheet.rounds }
    var marks: [Mark] { onlySheet.marks }

    init(revision: Revision, rounds: [Round], marks: [Mark]) {
        self.init(revision: revision, sheets: [BoardSheet(id: .initial, name: .initial, rounds: rounds, marks: marks)])
    }

    /// A board nobody commented on.
    init(revision: Revision, sheets: [BoardSheet]) {
        self.init(revision: revision, sheets: sheets, comments: Comments())
    }

    func appending(_ round: Round) -> Board { putting(onlySheet.appending(round)) }
}

extension MarkOverlay {
    /// Takes the sheet of a board with one.
    mutating func accept(_ snapshot: BoardSnapshot, fit: Bool) -> ShowAction {
        accept(snapshot.board.onlySheet, of: snapshot, fit: fit)
    }
}

/// Tests that use a path directly confirm its folder at the call.
extension Draft {
    func move(to destination: URL) throws(DraftStoreError) -> DraftSaved {
        try move(to: ConfirmedDestination.confirming(destination))
    }

    func copyBoard(to destination: URL) throws(DraftStoreError) -> BoardCopied {
        try copyBoard(to: ConfirmedDestination.confirming(destination))
    }
}

extension DraftStore {
    func copyBoard(at source: URL, to destination: URL) throws(DraftStoreError) -> BoardCopied {
        try copyBoard(at: source, to: ConfirmedDestination.confirming(destination))
    }
}

extension BoardDestination {
    static func with<T>(_ destination: URL, _ body: (BoardDestination) throws(DraftStoreError) -> T) throws(DraftStoreError) -> T {
        try with(ConfirmedDestination.confirming(destination), body)
    }
}

/// A test that gives a URL expects its destination folder to be available.
private func confirmed(_ url: URL) -> ConfirmedDestination {
    do {
        return try ConfirmedDestination.confirming(url)
    } catch {
        preconditionFailure("Cannot confirm \(url.filePath): \(error)")
    }
}

extension DraftWork {
    static func save(to url: URL) -> Self { .save(to: confirmed(url)) }
    static func copy(to url: URL) -> Self { .copy(to: confirmed(url)) }
}

extension CloseAnswer {
    static func save(to url: URL) -> Self { .save(to: confirmed(url)) }
    static func copy(to url: URL) -> Self { .copy(to: confirmed(url)) }
}

extension AppRouting {
    mutating func save(_ window: WindowID, to url: URL) -> [AppEffect] {
        save(window, to: confirmed(url))
    }

    mutating func copy(_ window: WindowID, to url: URL) -> [AppEffect] {
        copy(window, to: confirmed(url))
    }

    /// A drop on a window whose board has one sheet, or that shows no board.
    mutating func drop(_ offer: [OfferedItem], on window: WindowID) -> [AppEffect] {
        drop(offer, on: window, showing: nil)
    }
}

private final class ProductsAnchor {}

struct CommandResult: Equatable {
    let status: Int32
    let stdout: String
    let stderr: String

    /// stdout decoded as the JSON document a successful command prints outside help. A command that
    /// exited with a status other than 0 throws CommandFailed with its status and stderr.
    func output<T: Decodable>(_ type: T.Type) throws -> T {
        guard status == 0 else { throw CommandFailed(status: status, stderr: stderr) }
        return try JSONDecoder().decode(type, from: Data(stdout.utf8))
    }

    /// stderr decoded as the one-line error object every failure prints.
    var error: [String: String]? {
        try? JSONDecoder().decode([String: String].self, from: Data(stderr.utf8))
    }
}

/// Runs the built `tack` command in `folder` and waits for it.
func tack(_ arguments: String..., in folder: TemporaryFolder) throws -> CommandResult {
    try tack(arguments, in: folder)
}

/// `stdin`, when given, is the path of the file `tack` reads as its standard input; without it, `tack`
/// inherits the test runner's.
func tack(_ arguments: [String], in folder: TemporaryFolder, stdin: String? = nil) throws -> CommandResult {
    try startTack(arguments, in: folder, stdin: stdin).finish()
}

func startTack(_ arguments: [String], in folder: TemporaryFolder, stdin: String? = nil) throws -> RunningCommand {
    try RunningCommand(productPath("tack"), arguments, in: folder, stdin: stdin)
}

/// Runs the built command `name` in `folder` and waits for it.
func runProduct(_ name: String, _ arguments: [String], in folder: TemporaryFolder) throws -> CommandResult {
    try RunningCommand(productPath(name), arguments, in: folder).finish()
}

/// The path of the built command `name`, beside the test bundle.
func productPath(_ name: String) -> String {
    Bundle(for: ProductsAnchor.self).bundleURL.deletingLastPathComponent().appending(path: name).path(percentEncoded: false)
}

struct CommandFailed: Error, CustomStringConvertible {
    let status: Int32
    let stderr: String
    var description: String { "the command exited with status \(status); stderr: \(stderr)" }
}

struct CommandTimedOut: Error, CustomStringConvertible {
    let command: [String]
    var description: String { "killed after its time limit: \(command.joined(separator: " "))" }
}

/// A child process started with posix_spawn and reaped with wait4, or with waitpid once it is killed
/// at its time limit; both work from any thread.
/// Output goes to files in the folder, so a large document cannot block a pipe.
struct RunningCommand {
    let pid: pid_t
    let command: [String]
    let stdoutPath: String
    let stderrPath: String

    init(_ executable: String, _ arguments: [String], in folder: TemporaryFolder, stdin: String? = nil) throws {
        let id = UUID().uuidString
        stdoutPath = folder.path(".stdout-\(id)")
        stderrPath = folder.path(".stderr-\(id)")
        command = [executable] + arguments
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdoutPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderrPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if let stdin {
            posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, stdin, O_RDONLY, 0)
        }
        posix_spawn_file_actions_addchdir(&actions, folder.url.path(percentEncoded: false))
        let argv = command.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, nil, argv, environ)
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EINVAL) }
        self.pid = pid
    }

    /// Waits up to `limit` for the process to exit; past it, kills the process and throws.
    func finish(limit: Duration = .seconds(60)) throws -> CommandResult {
        try finishMeasured(limit: limit).result
    }

    /// Waits as `finish(limit:)` does, and also gives the most memory the process itself had resident
    /// at once, in bytes, as the kernel reports it when the process is reaped.
    func finishMeasured(limit: Duration = .seconds(60)) throws -> (result: CommandResult, maxResidentBytes: Int) {
        let deadline = ContinuousClock.now + limit
        var status: Int32 = 0
        var usage = rusage()
        while true {
            let reaped = wait4(pid, &status, WNOHANG, &usage)
            if reaped == pid { break }
            if reaped == -1, errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EINVAL) }
            if ContinuousClock.now > deadline {
                kill(pid, SIGKILL)
                waitpid(pid, &status, 0)
                throw CommandTimedOut(command: command)
            }
            usleep(1000)
        }
        let signal = status & 0x7f
        let result = CommandResult(
            status: signal == 0 ? (status >> 8) & 0xff : 128 + signal,
            stdout: try String(contentsOfFile: stdoutPath, encoding: .utf8),
            stderr: try String(contentsOfFile: stderrPath, encoding: .utf8))
        // On macOS ru_maxrss counts bytes.
        return (result, usage.ru_maxrss)
    }
}

/// Writes a solid-colour image; a different `shade` gives different bytes.
func writeImage(
    _ path: String, width: Int, height: Int, shade: Int = 0,
    type: UTType = .png, properties: [CFString: Any] = [:]
) throws {
    let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: CGFloat(shade % 256) / 255, green: 0.5, blue: 0.25, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let destination = try #require(CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, type.identifier as CFString, 1, nil))
    let image = try #require(context.makeImage())
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

/// The line a failing command prints on stderr: one JSON object with the keys `error` and `message`,
/// sorted, its quotes and backslashes escaped, then a newline.
func errorLine(_ code: String, _ message: String) -> String {
    let escaped = message.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    return #"{"error":""# + code + #"","message":""# + escaped + "\"}\n"
}

func fileBytes(_ path: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: path))
}

func listing(_ path: String) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: path).sorted()
}

/// Writes a file of `length` bytes that is not an image: eight bytes no image format starts with,
/// then a hole to its end, which takes no room on disk.
func writeSparseNonImage(_ path: String, length: Int) throws {
    try Data("notanimg".utf8).write(to: URL(fileURLWithPath: path))
    #expect(truncate(path, off_t(length)) == 0)
    var info = stat()
    #expect(stat(path, &info) == 0)
    #expect(info.st_size == off_t(length))
    // st_blocks counts 512-byte blocks: the hole must not be stored.
    #expect(info.st_blocks < 2048, "\(path) takes \(info.st_blocks) blocks on disk")
}

/// Expects `actual` within 1e-9 of `expected`, a value worked out by hand.
func expectNear(_ actual: Double, _ expected: Double, _ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(actual - expected) < 1e-9, "\(what) \(actual), expected \(expected)", sourceLocation: sourceLocation)
}

/// Expects `camera` within 1e-9 of a scale and an offset worked out by hand.
func expectClose(_ camera: Camera, scale: Double, offset: (Double, Double), sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(camera.scale - scale) < 1e-9, "scale \(camera.scale), expected \(scale)", sourceLocation: sourceLocation)
    #expect(abs(camera.offset.x - offset.0) < 1e-9, "offset.x \(camera.offset.x), expected \(offset.0)", sourceLocation: sourceLocation)
    #expect(abs(camera.offset.y - offset.1) < 1e-9, "offset.y \(camera.offset.y), expected \(offset.1)", sourceLocation: sourceLocation)
}
