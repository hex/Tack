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

/// Shows `board` in the app at `app` without bringing the app to the front: the app takes the board
/// itself when it runs and answers, and otherwise Launch Services, through /usr/bin/open, opens the
/// board with it. The bench variables are passed on that way, and reach the app only when it starts:
/// an app already running keeps its own environment.
func openInBackground(_ board: String, with app: String) throws(TackError) {
    let environment = ProcessInfo.processInfo.environment
    // A running app is asked first, since macOS makes an app the front one when an open through Launch
    // Services reaches it while its window lies over a window of the front app.
    let taken = DirectOpen.isTaken(environment: environment) {
        DirectOpen.address(ofAppAt: app).map { DirectOpen.send(board, to: $0) } ?? false
    }
    if taken { return }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/open")
    let passed = DirectOpen.benchVariables.flatMap { name in environment[name].map { ["--env", "\(name)=\($0)"] } ?? [] }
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
