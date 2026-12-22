import Foundation
import Testing
import TackCore

struct NewOutput: Decodable, Equatable {
    let board: String
    let revision: UInt64
}

@Test("new creates an empty board folder: board.json at revision 0 and images")
func newCreatesAnEmptyBoard() throws {
    let folder = try TemporaryFolder()
    let result = try tack("new", "b.tack", in: folder)
    #expect(result.status == 0)
    #expect(result.stderr == "")
    #expect(try result.output(NewOutput.self) == NewOutput(board: folder.path("b.tack"), revision: 0))
    #expect(try listing(folder.path("b.tack")) == ["board.json", "images"])
    #expect(try listing(folder.path("b.tack/images")) == [])
    #expect(try BoardFile.parse(fileBytes(folder.path("b.tack/board.json")), file: "board.json") == .empty)
}

@Test("new on an existing path is refused and leaves what is there untouched")
func newOnAnExistingPathIsRefused() throws {
    let folder = try TemporaryFolder()
    try FileManager.default.createDirectory(atPath: folder.path("folder.tack"), withIntermediateDirectories: false)
    try Data("notes".utf8).write(to: folder.url.appending(path: "folder.tack/notes.txt"))
    try Data("a file".utf8).write(to: folder.url.appending(path: "file.tack"))

    for name in ["folder.tack", "file.tack"] {
        let result = try tack("new", name, in: folder)
        #expect(result == CommandResult(
            status: 1, stdout: "",
            stderr: #"{"error":"board-exists","message":"\#(folder.path(name)) already exists"}"# + "\n"))
    }
    #expect(try listing(folder.path("folder.tack")) == ["notes.txt"])
    #expect(try fileBytes(folder.path("folder.tack/notes.txt")) == Data("notes".utf8))
    #expect(try fileBytes(folder.path("file.tack")) == Data("a file".utf8))
}

@Test("new refuses a board name that does not end in .tack")
func newRefusesANameWithoutTheExtension() throws {
    let folder = try TemporaryFolder()
    let result = try tack("new", "board", in: folder)
    #expect(result.status == 1)
    #expect(result.error == ["error": "board-name", "message": "a board's name must end in .tack, got \(folder.path("board"))"])
    #expect(!FileManager.default.fileExists(atPath: folder.path("board")))
}

@Test("list, add and open refuse a board folder whose real name does not end in .tack, also through a link whose name does, and leave its board.json as it was")
func boardFolderWithoutTheExtensionIsRefused() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 4)
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    #expect(try tack("add", "b.tack", "a.png", in: folder).status == 0)
    let boardBefore = try fileBytes(folder.path("b.tack/board.json"))
    var current = "b.tack"
    for name in ["b.board", "b"] {
        try FileManager.default.moveItem(atPath: folder.path(current), toPath: folder.path(name))
        current = name
        let link = "link-to-\(name).tack"
        try FileManager.default.createSymbolicLink(atPath: folder.path(link), withDestinationPath: name)
        for typed in [name, link] {
            // The built command sits in no app's Contents/Helpers folder, so open cannot launch the app.
            for arguments in [["list", typed], ["add", typed, "a.png"], ["open", typed]] {
                let result = try tack(arguments, in: folder)
                #expect(result == CommandResult(
                    status: 1, stdout: "",
                    stderr: #"{"error":"board-name","message":"a board's name must end in .tack, got \#(folder.path(name))"}"# + "\n"))
            }
        }
        #expect(try fileBytes(folder.path("\(name)/board.json")) == boardBefore)
    }
}

@Test("add and list on a missing board are refused and create nothing")
func missingBoardIsRefused() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 4)
    for arguments in [["add", "missing.tack", "a.png"], ["list", "missing.tack"]] {
        let result = try tack(arguments, in: folder)
        #expect(result == CommandResult(
            status: 1, stdout: "",
            stderr: #"{"error":"board-not-found","message":"no board at \#(folder.path("missing.tack"))"}"# + "\n"))
    }
    #expect(try listing(folder.path("")).filter { !$0.hasPrefix(".") } == ["a.png"])
}

struct UsageCase: CustomTestStringConvertible, Sendable {
    let arguments: [String]
    let message: String
    var testDescription: String { arguments.joined(separator: " ") }
}

private let addUsage = "usage: tack add <board.tack> [-c columns] <image[=Label]>..."
private let exportUsage = "usage: tack export <board.tack> --width N|--panel ID [--no-marks] <output.png>"
private let somePanel = "p-00000000-0000-4000-8000-000000000000"

@Test("A malformed command line exits 2 with a usage error", arguments: [
    UsageCase(arguments: [], message: "usage: tack new|add|list|mark|open|export <board.tack> ... Start with tack list <board.tack>."),
    UsageCase(arguments: ["paint", "b.tack"], message: "unknown command \"paint\"; usage: tack new|add|list|mark|open|export <board.tack> ... Choose a command from this list."),
    UsageCase(arguments: ["new"], message: "usage: tack new <board.tack>" + ". Supply one unused .tack path."),
    UsageCase(arguments: ["list", "a.tack", "b.tack"], message: "usage: tack list <board.tack>" + ". Supply one existing .tack path."),
    UsageCase(arguments: ["open"], message: "usage: tack open <board.tack>" + ". Supply one existing .tack path."),
    UsageCase(arguments: ["mark", "b.tack"], message: "usage: tack mark <board.tack> <batch.json|->. Supply a board and a batch file or - for stdin."),
    UsageCase(arguments: ["add", "b.tack"], message: addUsage + " Supply a board and at least one image."),
    UsageCase(arguments: ["add", "b.tack", "-c", "0", "a.png"], message: "-c takes a whole number of at least 1, got \"0\"" + ". Use -c 1 for one column."),
    UsageCase(arguments: ["add", "b.tack", "a.png", "-c"], message: "-c takes a whole number of at least 1, got nothing" + ". Use -c 1 for one column."),
    UsageCase(arguments: ["add", "-x", "b.tack", "a.png"], message: "unknown option \"-x\"; " + addUsage + " Remove the option or put -- before image paths starting with a dash."),
    UsageCase(arguments: ["export"], message: exportUsage + ". Supply a board, one selector and an unused PNG path."),
    UsageCase(arguments: ["export", "b.tack", "out.png"], message: exportUsage + ". Supply a board, one selector and an unused PNG path."),
    UsageCase(
        arguments: ["export", "b.tack", "--width", "100", "--panel", somePanel, "out.png"],
        message: "export takes one of --width N and --panel ID, got \"--width 100\" and \"--panel \(somePanel)\"" + ". Keep only one selector."),
    UsageCase(
        arguments: ["export", "b.tack", "--width", "100", "--width", "200", "out.png"],
        message: #"export takes one of --width N and --panel ID, got "--width 100" and "--width 200""# + ". Keep only one selector."),
    UsageCase(
        arguments: ["export", "b.tack", "--panel", somePanel, "--panel", somePanel, "out.png"],
        message: "export takes one of --width N and --panel ID, got \"--panel \(somePanel)\" and \"--panel \(somePanel)\"" + ". Keep only one selector."),
    UsageCase(arguments: ["export", "-x", "b.tack", "--width", "100", "out.png"], message: "unknown option \"-x\"; " + exportUsage + ". Remove the option or put -- before paths starting with a dash."),
    UsageCase(arguments: ["export", "b.tack", "--width", "100", "out.png", "extra.png"], message: exportUsage + ". Supply a board, one selector and an unused PNG path."),
    UsageCase(arguments: ["export", "b.tack", "--width", "100"], message: exportUsage + ". Supply a board, one selector and an unused PNG path."),
    UsageCase(arguments: ["export", "b.tack", "--width", "0", "out.png"], message: "--width takes a whole number from 1 to 65536, got \"0\"" + ". Use a width such as --width 1200."),
    UsageCase(arguments: ["export", "b.tack", "--width", "-1", "out.png"], message: "--width takes a whole number from 1 to 65536, got \"-1\"" + ". Use a width such as --width 1200."),
    UsageCase(arguments: ["export", "b.tack", "--width", "1.5", "out.png"], message: "--width takes a whole number from 1 to 65536, got \"1.5\"" + ". Use a width such as --width 1200."),
    UsageCase(arguments: ["export", "b.tack", "--width", "65537", "out.png"], message: "--width takes a whole number from 1 to 65536, got \"65537\"" + ". Use a width such as --width 1200."),
    UsageCase(
        arguments: ["export", "b.tack", "--width", "9223372036854775808", "out.png"],
        message: "--width takes a whole number from 1 to 65536, got \"9223372036854775808\"" + ". Use a width such as --width 1200."),
    UsageCase(arguments: ["export", "b.tack", "out.png", "--width"], message: "--width takes a whole number from 1 to 65536, got nothing" + ". Use a width such as --width 1200."),
    UsageCase(
        arguments: ["export", "b.tack", "--panel", "A", "out.png"],
        message: "--panel takes a panel id such as p-00000000-0000-4000-8000-000000000000, got \"A\"" + ". Copy a panel id from tack list '@board' or, if it lists no panels, add an image with tack add first and list again."),
    UsageCase(
        arguments: ["export", "b.tack", "out.png", "--panel"],
        message: "--panel takes a panel id such as p-00000000-0000-4000-8000-000000000000, got nothing. Copy a panel id from tack list '@board' or, if it lists no panels, add an image with tack add first and list again."),
    UsageCase(
        arguments: ["export", "--panel"],
        message: "--panel takes a panel id such as p-00000000-0000-4000-8000-000000000000, got nothing" + ". Copy a panel id from tack list <board.tack> or, if it lists no panels, add an image with tack add first and list again."),
    UsageCase(arguments: ["export", "b.tack", "--width", "100", ""], message: "the output of export must end in .png, got \"\"" + ". Choose an unused path ending in .png."),
    UsageCase(arguments: ["export", "b.tack", "--width", "100", "out.jpg"], message: "the output of export must end in .png, got \"out.jpg\"" + ". Choose an unused path ending in .png."),
    UsageCase(arguments: ["export", "b.tack", "--width", "100", "out.png/"], message: "the output of export must end in .png, got \"out.png/\"" + ". Choose an unused path ending in .png."),
])
func usageErrors(_ example: UsageCase) throws {
    let folder = try TemporaryFolder()
    let result = try tack(example.arguments, in: folder)
    #expect(result.status == 2)
    #expect(result.stdout == "")
    let message = example.message.replacingOccurrences(of: "@board", with: folder.path("b.tack"))
    #expect(result.error == ["error": "usage", "message": message])
    #expect(result.stderr == errorLine("usage", message))
}

@Test("A bad export panel names the board before or after the selector")
func exportPanelCorrectionNamesBoard() throws {
    let folder = try TemporaryFolder()
    let cases = [
        (["export", "b.tack", "--panel", "x", "out.png"], "'\(folder.path("b.tack"))'"),
        (["export", "--panel", "x", "--no-marks", "/work/Sam's board.tack", "out.png"], "'/work/Sam'\\''s board.tack'"),
        (["export", "--panel", "x", "--", "-b.tack", "out.png"], "'\(folder.path("-b.tack"))'"),
    ]
    for (arguments, board) in cases {
        let message = "--panel takes a panel id such as p-00000000-0000-4000-8000-000000000000, got \"x\". Copy a panel id from tack list \(board) or, if it lists no panels, add an image with tack add first and list again."
        let result = try tack(arguments, in: folder)
        #expect(result == CommandResult(status: 2, stdout: "", stderr: errorLine("usage", message)))
    }
}
