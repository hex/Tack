import Foundation
@testable import TackViewer
import Testing

/// A home under which the markers and empty board folders stand in for projects.
private struct Projects {
    let folder: TemporaryFolder
    let home: URL

    init() throws {
        folder = try TemporaryFolder()
        home = folder.url.appending(path: "Home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    }

    func directory(_ path: String) throws -> URL {
        let url = home.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func file(_ path: String) throws {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
    }
}

@Test("A worktree's own markers leave the board in the outer session, also through a link from another project")
func outerBoardSession() throws {
    let projects = try Projects()
    try projects.file("Studio/.cs/README.md")
    try projects.file("Studio/.cs/local/wt/Topic/.cs/README.md")
    try projects.file("Studio/.cs/local/wt/Topic/.git")
    let board = try projects.directory("Studio/.cs/local/wt/Topic/Review.tack")
    try projects.file("Other/.cs/README.md")
    let link = projects.home.appending(path: "Other/Link.tack")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: board)
    let project = try #require(BoardProject(board: board, home: projects.home))
    #expect(project.name == "Studio")
    #expect(BoardProject(board: link, home: projects.home) == project)
}

@Test("Without a session the nearest repository wins, whether .git is a folder or a file")
func nearestBoardRepository() throws {
    let projects = try Projects()
    _ = try projects.directory("Outer/.git")
    _ = try projects.directory("Outer/Inner/.git")
    let board = try projects.directory("Outer/Inner/Art/A.tack")
    #expect(BoardProject(board: board, home: projects.home)?.name == "Inner")
    try projects.file("Outer/Inner/Art/.git")
    #expect(BoardProject(board: board, home: projects.home)?.name == "Art")
}

@Test("The home and its ancestors never supply a project, even with both markers")
func boardProjectHomeBoundary() throws {
    let projects = try Projects()
    try projects.file(".cs/README.md")
    _ = try projects.directory(".git")
    try projects.file("../.cs/README.md")
    let board = try projects.directory("Pictures/A.tack")
    #expect(BoardProject(board: board, home: projects.home) == nil)
    let sibling = try projects.directory("../Other/B.tack")
    #expect(BoardProject(board: sibling, home: projects.home) == nil)
    try projects.file("Pictures/.git")
    #expect(BoardProject(board: board, home: projects.home)?.name == "Pictures")
}

@Test("A project's name alone fixes the dot's sRGB bytes")
func boardProjectColors() throws {
    let projects = try Projects()
    func color(_ name: String) throws -> BoardProject.Color? {
        try projects.file("\(name)/.git")
        let board = try projects.directory("\(name)/A.tack")
        return BoardProject(board: board, home: projects.home)?.color
    }
    #expect(try color("Atlas") == BoardProject.Color(red: 236, green: 133, blue: 199))
    #expect(try color("Studio") == BoardProject.Color(red: 145, green: 128, blue: 255))
    #expect(try color("Garden") == BoardProject.Color(red: 255, green: 179, blue: 71))
}

@Test("The Dock groups by folder, sorts numbers as Finder does and keeps window order for tied titles")
func boardProjectSections() throws {
    let projects = try Projects()
    func project(_ path: String) throws -> BoardProject {
        try projects.file("\(path)/.git")
        let board = try projects.directory("\(path)/A.tack")
        return try #require(BoardProject(board: board, home: projects.home))
    }
    let west = try project("West/Set 2"), east = try project("East/Set 2"), ten = try project("Set 10")
    #expect(west.color == east.color)
    let a = ProjectBoard(window: WindowID(), title: "Page 2", project: west)
    let b = ProjectBoard(window: WindowID(), title: "Page 10", project: west)
    let c = ProjectBoard(window: WindowID(), title: "Page 2", project: west)
    let d = ProjectBoard(window: WindowID(), title: "Review", project: east)
    let e = ProjectBoard(window: WindowID(), title: "First", project: ten)
    let f = ProjectBoard(window: WindowID(), title: "Z", project: nil)
    let g = ProjectBoard(window: WindowID(), title: "A", project: nil)
    let sections = ProjectBoard.sections([f, e, b, c, d, g, a])
    #expect(sections.map(\.name) == ["Set 2 (East)", "Set 2 (West)", "Set 10", nil])
    #expect(sections.map(\.boards) == [[d], [c, a, b], [e], [g, f]])
    let sameParent = try project("North/West/Set 2")
    let h = ProjectBoard(window: WindowID(), title: "Page 2", project: sameParent)
    let shared = ProjectBoard.sections([h, a])
    #expect(shared.map(\.name) == ["Set 2 (Home/West)", "Set 2 (North/West)"])
}
