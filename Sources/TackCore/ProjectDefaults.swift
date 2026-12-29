import Foundation

/// The entry of the app's defaults that says which project a board has that lies in none: that of the folder `tack open` was run
/// in, which the command writes and the app reads.
struct ProjectDefaults {
    private let location: BoardLocation

    private var key: String { "Project \(location.realPath)" }

    /// The entry of the board at `url`, as `SheetDefaults(ofBoardAt:)` finds its own.
    init?(ofBoardAt url: URL) {
        guard let location = BoardLocation(ofBoardAt: url) else { return nil }
        self.location = location
    }

    /// Keeps `project` for the board in `domain`, as `writeEntry` takes it. False when the defaults cannot be written.
    func keep(_ project: BoardProject, in domain: String) -> Bool {
        writeEntry(location.folder.entry.merging(["project": project.folder.filePath]) { $1 }, forKey: key, in: domain)
    }

    /// The project `defaults` keep for the board. Nil when they keep none, or one for another board that was at the path before,
    /// and when its folder is no project any more.
    func project(in defaults: UserDefaults, home: URL) -> BoardProject? {
        guard let entry = defaults.object(forKey: key) as? [String: String], FileID(entry: entry) == location.folder,
              let path = entry["project"],
              let project = BoardProject(folder: URL(filePath: path, directoryHint: .isDirectory), home: home),
              project.folder.filePath == path
        else { return nil }
        return project
    }
}

extension BoardProject {
    /// The project the board at `board` lies in, or else the one `defaults` keep for it.
    public init?(board: URL, home: URL, keptIn defaults: UserDefaults) {
        guard let project = BoardProject(board: board, home: home)
            ?? ProjectDefaults(ofBoardAt: board)?.project(in: defaults, home: home)
        else { return nil }
        self = project
    }

    /// Gives the board at `board` the project of `workingFolder` when it lies in none: the app finds it in its defaults `domain`, the
    /// app's bundle id or the absolute path of a defaults file without its ending. Nil when nothing is written: the board has a
    /// project of its own, the folder has none, or the defaults cannot be written.
    public static func give(toBoardAt board: URL, from workingFolder: URL, home: URL, in domain: String) -> BoardProject? {
        guard BoardProject(board: board, home: home) == nil, let project = BoardProject(folder: workingFolder, home: home),
              ProjectDefaults(ofBoardAt: board)?.keep(project, in: domain) == true
        else { return nil }
        return project
    }
}
