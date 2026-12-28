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

private let addUsage = "usage: tack add <board.tack> [--sheet NAME|--sheet-id ID|--new-sheet NAME] [-c columns] <image[=Label]>..."
private let exportUsage = "usage: tack export <board.tack> [--sheet NAME|--sheet-id ID] --width N|--panel ID [--no-marks] <output.png>"
private let commentsUsage = "usage: tack comments <board.tack> [--crop N <output.png>]"
private let doneUsage = "usage: tack done <board.tack> <batch.json|->"
private let waitUsage = "usage: tack wait <board.tack> [--timeout SECONDS|--replay N]"
private let somePanel = "p-00000000-0000-4000-8000-000000000000"

@Test("A malformed command line exits 2 with a usage error", arguments: [
    UsageCase(arguments: [], message: "usage: tack new|add|list|comments|mark|edit|wait|done|open|export <board.tack> ... Start with tack list <board.tack>."),
    UsageCase(arguments: ["paint", "b.tack"], message: "unknown command \"paint\"; usage: tack new|add|list|comments|mark|edit|wait|done|open|export <board.tack> ... Choose a command from this list."),
    UsageCase(arguments: ["new"], message: "usage: tack new <board.tack> [--sheet NAME]" + ". Supply one unused .tack path."),
    UsageCase(arguments: ["list", "a.tack", "b.tack"], message: "usage: tack list <board.tack> [--sheet NAME|--sheet-id ID]" + ". Supply one existing .tack path."),
    UsageCase(arguments: ["open"], message: "usage: tack open <board.tack> [--sheet NAME|--sheet-id ID] [--panel ID]" + ". Supply one existing .tack path."),
    UsageCase(arguments: ["mark", "b.tack"], message: "usage: tack mark <board.tack> [--sheet NAME|--sheet-id ID] <batch.json|->. Supply a board and a batch file or - for stdin."),
    UsageCase(arguments: ["mark", "b.tack", "--sheet", "Step 2"], message: "usage: tack mark <board.tack> [--sheet NAME|--sheet-id ID] <batch.json|->. Supply a board and a batch file or - for stdin."),
    UsageCase(
        arguments: ["edit", "b.tack", "--sheet", "X", "--sheet-id", "bad", "-"],
        message: #"edit takes one of --sheet NAME and --sheet-id ID, got "--sheet X" and "--sheet-id bad". Keep only one sheet option."#),
    UsageCase(
        arguments: ["edit", "b.tack", "--sheet-id", "bad", "-"],
        message: #"--sheet-id takes a sheet id such as s-00000000-0000-4000-8000-000000000000, got "bad". Copy a sheet id from tack list '@board'."#),
    UsageCase(arguments: ["list", "b.tack", "--sheet"], message: "--sheet takes a sheet's name, got nothing. Quote a name with a space, as in --sheet 'Step 2'."),
    UsageCase(
        arguments: ["list", "b.tack", "--sheet", "Step 2", "--sheet", "Step 3"],
        message: #"list takes one of --sheet NAME and --sheet-id ID, got "--sheet Step 2" and "--sheet Step 3". Keep only one sheet option."#),
    UsageCase(
        arguments: ["add", "--sheet-id", "Step 2", "-c", "2", "b.tack", "a.png"],
        message: #"--sheet-id takes a sheet id such as s-00000000-0000-4000-8000-000000000000, got "Step 2". Copy a sheet id from tack list '@board'."#),
    UsageCase(
        arguments: ["add", "b.tack", "--sheet", "Step 2", "--new-sheet", "Step 3", "a.png"],
        message: #"add takes one of --sheet NAME, --sheet-id ID and --new-sheet NAME, got "--sheet Step 2" and "--new-sheet Step 3". Keep only one sheet option."#),
    UsageCase(
        arguments: ["export", "b.tack", "--new-sheet", "Step 2", "--width", "100", "out.png"],
        message: "unknown option \"--new-sheet\"; " + exportUsage + ". Remove the option or put -- before paths starting with a dash."),
    UsageCase(arguments: ["comments"], message: commentsUsage + ". Supply one existing .tack path."),
    UsageCase(arguments: ["comments", "b.tack", "--sheet", "X"], message: commentsUsage + ". Supply one existing .tack path."),
    UsageCase(arguments: ["comments", "b.tack", "--crop", "5"], message: commentsUsage + ". Supply a board, the number of a comment and an unused PNG path."),
    UsageCase(
        arguments: ["comments", "b.tack", "--sheet", "X", "--crop", "5", "pin.png"],
        message: commentsUsage + ". Supply a board, the number of a comment and an unused PNG path."),
    UsageCase(
        arguments: ["comments", "b.tack", "--crop"],
        message: "--crop takes the number of a comment, at least 1, got nothing. Copy it from tack comments '@board'."),
    UsageCase(
        arguments: ["comments", "b.tack", "--crop", "0", "pin.png"],
        message: "--crop takes the number of a comment, at least 1, got \"0\". Copy it from tack comments '@board'."),
    UsageCase(
        arguments: ["comments", "--crop", "9223372036854775808", "b.tack", "pin.png"],
        message: "--crop takes the number of a comment, at least 1, got \"9223372036854775808\". Copy it from tack comments '@board'."),
    UsageCase(
        arguments: ["comments", "b.tack", "--crop", "5", "--crop", "x", "pin.png"],
        message: #"comments takes --crop N once, got "--crop 5" and "--crop x". Keep only one."#),
    UsageCase(
        arguments: ["comments", "b.tack", "--crop", "5", "pin.jpg"],
        message: "the output of comments must end in .png, got \"pin.jpg\". Choose an unused path ending in .png."),
    UsageCase(arguments: ["done"], message: doneUsage + ". Supply a board and a batch file or - for stdin."),
    UsageCase(arguments: ["done", "b.tack"], message: doneUsage + ". Supply a board and a batch file or - for stdin."),
    UsageCase(arguments: ["done", "b.tack", "--sheet", "X", "-"], message: doneUsage + ". Supply a board and a batch file or - for stdin."),
    UsageCase(arguments: ["wait", "--timeout", "0"], message: waitUsage + ". Supply one existing .tack path."),
    UsageCase(arguments: ["wait", "--follow", "b.tack"], message: "unknown option \"--follow\"; " + waitUsage + ". Remove the option or put -- before a path starting with a dash."),
    UsageCase(arguments: ["wait", "b.tack", "--timeout", "86401"], message: "--timeout takes a whole number of seconds from 0 to 86400, got \"86401\". Use --timeout 600 for ten minutes."),
    UsageCase(arguments: ["wait", "b.tack", "--timeout", "-1"], message: "--timeout takes a whole number of seconds from 0 to 86400, got \"-1\". Use --timeout 600 for ten minutes."),
    UsageCase(arguments: ["wait", "b.tack", "--timeout"], message: "--timeout takes a whole number of seconds from 0 to 86400, got nothing. Use --timeout 600 for ten minutes."),
    UsageCase(arguments: ["wait", "b.tack", "--replay", "0"], message: "--replay takes the number of a batch, at least 1, got \"0\". Copy it from tack comments '@board'."),
    UsageCase(
        arguments: ["wait", "b.tack", "--replay", "3", "--timeout", "0"],
        message: #"wait takes one of --timeout SECONDS and --replay N, got "--replay 3" and "--timeout 0". Keep only one."#),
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

@Test("A bad export panel names the board and the sheet chosen, before or after the selector")
func exportPanelCorrectionNamesBoard() throws {
    let folder = try TemporaryFolder()
    let cases = [
        (["export", "b.tack", "--panel", "x", "out.png"], "'\(folder.path("b.tack"))'"),
        (["export", "--panel", "x", "--no-marks", "/work/Sam's board.tack", "out.png"], "'/work/Sam'\\''s board.tack'"),
        (["export", "--panel", "x", "--", "-b.tack", "out.png"], "'\(folder.path("-b.tack"))'"),
        (["export", "b.tack", "--sheet", "Bob's step", "--panel", "x", "out.png"], "'\(folder.path("b.tack"))' --sheet 'Bob'\\''s step'"),
        (["export", "b.tack", "--panel", "x", "--sheet", "Step 2", "out.png"], "'\(folder.path("b.tack"))' --sheet 'Step 2'"),
        (["export", "--panel", "x", "b.tack", "out.png", "--sheet-id", "s-00000000-0000-4000-8000-000000000002"],
         "'\(folder.path("b.tack"))' --sheet-id s-00000000-0000-4000-8000-000000000002"),
    ]
    for (arguments, board) in cases {
        let message = "--panel takes a panel id such as p-00000000-0000-4000-8000-000000000000, got \"x\". Copy a panel id from tack list \(board) or, if it lists no panels, add an image with tack add first and list again."
        let result = try tack(arguments, in: folder)
        #expect(result == CommandResult(status: 2, stdout: "", stderr: errorLine("usage", message)))
    }
}
