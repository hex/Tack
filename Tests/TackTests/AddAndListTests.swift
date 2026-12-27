import Foundation
import Testing

/// The documented output of `tack list`.
struct ListOutput: Decodable, Equatable {
    struct Rect: Decodable, Equatable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    struct Size: Decodable, Equatable {
        let width: Double
        let height: Double
    }

    struct Round: Decodable, Equatable {
        let id: String
        let columns: Int
        let cellPitch: Size
        let panels: [Panel]
    }

    struct Panel: Decodable, Equatable {
        let id: String
        let label: String?
        let image: String
        let width: Int
        let height: Int
        let row: Int
        let column: Int
        let imageFrame: Rect
        let labelFrame: Rect
    }

    let board: String
    let revision: UInt64
    let bounds: Rect
    let rounds: [Round]
}

/// The documented output of `tack add`.
struct AddOutput: Decodable, Equatable {
    struct Panel: Decodable, Equatable {
        let id: String
        let label: String?
        let image: String
    }

    let board: String
    let revision: UInt64
    let round: String
    let panels: [Panel]
}

@Test("An image argument splits at the first \"=\" whose left side names an existing file")
func labelArgumentRule() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("plain.png"), width: 10, height: 10, shade: 1)
    try writeImage(folder.path("a=b.png"), width: 10, height: 10, shade: 2)
    try writeImage(folder.path("x.png"), width: 10, height: 10, shade: 3)
    // A folder whose name is the text before the first "=" of an image's name.
    try FileManager.default.createDirectory(atPath: folder.path("c"), withIntermediateDirectories: false)
    try writeImage(folder.path("c=d.png"), width: 10, height: 10, shade: 4)
    // Too long for one path component, so the whole argument cannot be looked up.
    let longLabel = String(repeating: "L", count: 300)

    let cases: [(argument: String, source: String, label: String?)] = [
        ("plain.png", "plain.png", nil),
        ("a=b.png", "a=b.png", nil),
        ("a=b.png=Label", "a=b.png", "Label"),
        ("x.png=L=M", "x.png", "L=M"),
        ("x.png=", "x.png", nil),
        ("plain.png=A Today", "plain.png", "A Today"),
        ("c=d.png=Label", "c=d.png", "Label"),
        ("plain.png=\(longLabel)", "plain.png", longLabel),
    ]
    let result = try tack(["add", "b.tack"] + cases.map(\.argument), in: folder)
    #expect(result.status == 0)
    #expect(result.stderr == "")
    let added = try result.output(AddOutput.self)
    #expect(added.panels.map(\.label) == cases.map(\.label))
    for (panel, example) in zip(added.panels, cases) {
        #expect(try fileBytes(panel.image) == fileBytes(folder.path(example.source)), "\(example.argument)")
    }
    let listed = try tack("list", "b.tack", in: folder).output(ListOutput.self)
    #expect(listed.rounds.flatMap(\.panels).map(\.label) == cases.map(\.label))

    let refused = try tack("add", "b.tack", "nope.png=L", in: folder)
    #expect(refused.status == 1)
    #expect(refused.error == ["error": "image-not-found", "message": "no such image file: nope.png=L"])
}

@Test("A combining mark after the equals sign begins the label and reaches the receipt unchanged")
func labelBeginningWithCombiningMark() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 10, height: 10)
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    let result = try tack("add", "b.tack", "a.png=\u{301}proof", in: folder)
    #expect(result.status == 0)
    let added = try result.output(AddOutput.self)
    #expect(added.panels.count == 1)
    let label = try #require(added.panels.first?.label)
    #expect(label.unicodeScalars.elementsEqual("\u{301}proof".unicodeScalars))
}

@Test("The same image added twice is stored once, named by its type, and never rewritten")
func sameImageIsStoredOnce() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 12, height: 7, shade: 4)
    try FileManager.default.copyItem(atPath: folder.path("a.png"), toPath: folder.path("copy.PNG"))

    let first = try tack("add", "b.tack", "a.png=One", "a.png=Two", in: folder).output(AddOutput.self)
    let images = try listing(folder.path("b.tack/images"))
    #expect(images.count == 1)
    let stored = try #require(images.first)
    #expect(stored.hasSuffix(".png"))
    let inode = try #require(FileManager.default.attributesOfItem(atPath: folder.path("b.tack/images/\(stored)"))[.systemFileNumber] as? Int)

    let second = try tack("add", "b.tack", "copy.PNG=Three", in: folder).output(AddOutput.self)
    #expect(try listing(folder.path("b.tack/images")) == [stored])
    #expect(try FileManager.default.attributesOfItem(atPath: folder.path("b.tack/images/\(stored)"))[.systemFileNumber] as? Int == inode)
    let panels = first.panels + second.panels
    #expect(panels.map(\.label) == ["One", "Two", "Three"])
    #expect(Set(panels.map(\.id)).count == 3)
    #expect(panels.map(\.image) == Array(repeating: folder.path("b.tack/images/\(stored)"), count: 3))
}
