import Darwin
import Foundation

/// The folder a saved board belongs to. Two folders of the same name are separate projects.
public struct BoardProject: Hashable, Sendable {
    /// Its path has its links resolved.
    package let folder: URL

    public var name: String { folder.lastPathComponent }

    /// The project the board at `board` lies in. The outermost session takes precedence
    /// over the nearest repository. The home folder and its ancestors count as neither.
    public init?(board: URL, home: URL) {
        guard let folder = resolved(board) else { return nil }
        self.init(from: folder.deletingLastPathComponent(), home: home)
    }

    /// The project the folder at `folder` lies in, or is itself.
    public init?(folder: URL, home: URL) {
        guard let folder = resolved(folder) else { return nil }
        self.init(from: folder, home: home)
    }

    /// Looks from the folder `start` up, whose links are resolved.
    private init?(from start: URL, home: URL) {
        let homePath = (resolved(home) ?? home).filePath
        var candidate = start
        var session: URL?
        var repository: URL?
        while candidate.filePath != "/" {
            let path = candidate.filePath
            if homePath.utf8.elementsEqual(path.utf8) || homePath.utf8.starts(with: (path + "/").utf8) { break }
            var info = stat()
            if stat(path + "/.cs/README.md", &info) == 0, info.st_mode & S_IFMT == S_IFREG {
                session = candidate
            } else if session == nil, repository == nil, stat(path + "/.git", &info) == 0,
                      info.st_mode & S_IFMT == S_IFDIR || info.st_mode & S_IFMT == S_IFREG {
                repository = candidate
            }
            candidate.deleteLastPathComponent()
        }
        guard let project = session ?? repository else { return nil }
        folder = project
    }
}

private func resolved(_ url: URL) -> URL? {
    guard let path = realpath(url.filePath, nil) else { return nil }
    defer { free(path) }
    return URL(filePath: String(cString: path), directoryHint: .isDirectory)
}
