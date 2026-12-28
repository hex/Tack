import Foundation
import Testing

@Test("Help prints the command's usage on stdout before looking up any path")
func commandHelp() throws {
    let folder = try TemporaryFolder()
    let cases = [
        ("new", "usage: tack new <board.tack> [--sheet NAME]"),
        ("add", "usage: tack add <board.tack> [--sheet NAME|--sheet-id ID|--new-sheet NAME] [-c columns] <image[=Label]>..."),
        ("list", "usage: tack list <board.tack> [--sheet NAME|--sheet-id ID]"),
        ("comments", "usage: tack comments <board.tack> [--crop N <output.png>]"),
        ("mark", "usage: tack mark <board.tack> [--sheet NAME|--sheet-id ID] <batch.json|->"),
        ("edit", "usage: tack edit <board.tack> [--sheet NAME|--sheet-id ID] <batch.json|->"),
        ("wait", "usage: tack wait <board.tack> [--timeout SECONDS|--replay N]"),
        ("done", "usage: tack done <board.tack> <batch.json|->"),
        ("open", "usage: tack open <board.tack> [--sheet NAME|--sheet-id ID] [--panel ID]"),
        ("export", "usage: tack export <board.tack> [--sheet NAME|--sheet-id ID] --width N|--panel ID [--no-marks] <output.png>"),
    ]
    let root = try tack("--help", in: folder)
    #expect(root.status == 0 && root.stderr.isEmpty)
    #expect(root.stdout.hasPrefix("usage: tack new|add|list|comments|mark|edit|wait|done|open|export <board.tack> ...\n"))
    #expect(root.stdout.contains("Start with tack list <board.tack>"))
    #expect(try tack("unknown", "--help", in: folder) == root)
    for (verb, usage) in cases {
        let help = try tack(verb, "--help", in: folder)
        #expect(help.status == 0 && help.stderr.isEmpty, "\(verb)")
        #expect(help.stdout.hasPrefix(usage + "\n"))
        #expect(help.stdout.contains("tack \(verb) review.tack"))
        #expect(try tack(verb, "missing.tack", "--help", in: folder) == help)
    }
    #expect(!FileManager.default.fileExists(atPath: folder.path("missing.tack")))
    let exportHelp = try tack("export", "--help", in: folder)
    #expect(try tack("export", "missing.tack", "--width", "--help", "out.png", in: folder) == exportHelp)
    #expect(!FileManager.default.fileExists(atPath: folder.path("out.png")))
    let addHelp = try tack("add", "--help", in: folder)
    #expect(try tack("add", "missing.tack", "--", "--help", in: folder) == addHelp)
}

@Test("The mark help example works verbatim on stdin and ./--help names a literal batch")
func markHelpExample() throws {
    let folder = try TemporaryFolder()
    let help = try tack("mark", "--help", in: folder)
    let start = try #require(help.stdout.range(of: "tack mark review.tack - <<'JSON'\n"))
    let example = help.stdout[start.upperBound...]
    let end = try #require(example.range(of: "\nJSON\n"))
    let batch = String(example[..<end.lowerBound])
    #expect(help.stdout.contains("A Today must be at least 80x40 pixels"))
    #expect(batch.contains(#"{"label":"A Today"}"#))
    #expect(!batch.contains("\"id\""))
    #expect(help.stdout.contains("tack list review.tack"))
    #expect(help.stdout.contains("tack export review.tack --panel"))
    try Data(batch.utf8).write(to: folder.url.appending(path: "--help"))
    try writeImage(folder.path("today.png"), width: 80, height: 40)
    try writeImage(folder.path("other.png"), width: 200, height: 100, shade: 1)
    for board in ["review.tack", "literal.tack"] {
        try #require(try tack("new", board, in: folder).status == 0)
        let added = try tack("add", board, "today.png=A Today", "other.png=B Other", in: folder).output(AddOutput.self)
        let path = folder.path("\(board)/board.json")
        let before = try fileBytes(path)
        #expect(try tack("mark", board, "--help", in: folder) == help)
        #expect(try fileBytes(path) == before)
        let result = board == "review.tack"
            ? try tack(["mark", board, "-"], in: folder, stdin: folder.path("--help"))
            : try tack("mark", board, "./--help", in: folder)
        #expect(result.status == 0 && result.stderr.isEmpty, "\(result.stderr)")
        let listed = try tack("list", board, in: folder).output(MarkedBoard.self)
        #expect(listed.revision == 2)
        #expect(listed.marks.map(\.on) == [added.panels[0].id])
        #expect(listed.marks.map(\.type) == ["arrow"])
    }
}

@Test("The edit help example works verbatim on the board tack add --help makes, and labels its first picture")
func editHelpExample() throws {
    let folder = try TemporaryFolder()
    let help = try tack("edit", "--help", in: folder).stdout
    let start = try #require(help.range(of: "tack list review.tack | jq"))
    let end = try #require(help[start.lowerBound...].range(of: "| tack edit review.tack -\n"))
    try writeImage(folder.path("today.png"), width: 80, height: 40)
    try writeImage(folder.path("other.png"), width: 200, height: 100, shade: 1)
    for arguments in [["new", "review.tack"], ["add", "review.tack", "today.png=A Today", "other.png=B Other"]] {
        try #require(try tack(arguments, in: folder).status == 0)
    }
    let commands = URL(filePath: productPath("tack")).deletingLastPathComponent().path(percentEncoded: false)
    let script = "PATH=\"$1:$PATH\"\n" + help[start.lowerBound..<end.upperBound]
    let result = try RunningCommand("/bin/sh", ["-c", script, "sh", commands], in: folder).finish()
    #expect(result.status == 0 && result.stderr == "", "\(result.stderr)")
    let listed = try tack("list", "review.tack", in: folder).output(ListOutput.self)
    #expect(listed.revision == 2 && listed.rounds[0].panels.map(\.label) == ["A Proof", "B Other"])
}

private struct MarkedBoard: Decodable {
    struct Mark: Decodable {
        let on: String
        let type: String
    }
    let revision: Int
    let marks: [Mark]
}
