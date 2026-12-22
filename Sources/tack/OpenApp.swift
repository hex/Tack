import Darwin
import Foundation
import TackCore

/// The app whose Contents/Helpers folder holds this command, links resolved: the build puts the
/// command in Tack.app as Contents/Helpers/tack, and a link to it finds the app it leads into.
func enclosingApp() throws(TackError) -> String {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var path = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&path, &size) == 0 else { preconditionFailure("the buffer has the size the first call asked for") }
    let executable = path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    guard let resolved = realpath(executable, nil) else { throw .io(operation: "resolve", path: executable, errno: errno) }
    defer { free(resolved) }
    let command = String(cString: resolved)
    let helpers = URL(filePath: command).deletingLastPathComponent()
    let contents = helpers.deletingLastPathComponent()
    let app = contents.deletingLastPathComponent()
    // The path has no links left, so an app folder that holds the command is a real folder.
    guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents", app.pathExtension == "app" else {
        throw .appNotFound(command: command)
    }
    return app.filePath
}

/// The variables that start the app's bench mode, passed on to the app when they are set here.
let benchVariables = ["TACK_BENCH", "TACK_BENCH_LOG"]

/// Asks Launch Services, through /usr/bin/open, to open `board` with the app at `app`, without
/// bringing the app to the front. The bench variables reach the app only when it starts: an app
/// already running keeps its own environment.
func openInBackground(_ board: String, with app: String) throws(TackError) {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/open")
    let environment = ProcessInfo.processInfo.environment
    let passed = benchVariables.flatMap { name in environment[name].map { ["--env", "\(name)=\($0)"] } ?? [] }
    process.arguments = ["-g"] + passed + ["-a", app, board]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    let errors = Pipe()
    process.standardError = errors
    do {
        try process.run()
    } catch {
        throw .appLaunchFailed(app: app, board: board, status: -1, detail: error.localizedDescription)
    }
    let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
        throw .appLaunchFailed(
            app: app, board: board, status: process.terminationStatus,
            detail: detail.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
