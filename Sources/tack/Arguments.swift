import Darwin
import Foundation
import TackCore

/// A command line that does not match any command's form. Exits 2.
struct UsageError: Error {
    let message: String
}

enum Command {
    case new(board: URL)
    case add(board: URL, columns: ColumnCount?, images: [String])
    case list(board: URL)
    case open(board: URL)
    case export(board: URL, selection: ExportSelection, drawingMarks: Bool, output: URL)
    case mark(board: URL, input: MarkInput)
}

enum Usage {
    static let all = "usage: tack new|add|list|mark|open|export <board.tack> ..."
    static let new = "usage: tack new <board.tack>"
    static let add = "usage: tack add <board.tack> [-c columns] <image[=Label]>..."
    static let list = "usage: tack list <board.tack>"
    static let open = "usage: tack open <board.tack>"
    static let export = "usage: tack export <board.tack> --width N|--panel ID [--no-marks] <output.png>"
    static let mark = "usage: tack mark <board.tack> <batch.json|->"
}

/// Parses the arguments after the program name. Image arguments stay raw here; `importRequest`
/// resolves them against the file system.
func parseCommand(_ arguments: [String]) throws(UsageError) -> Command {
    guard let name = arguments.first else { throw UsageError(message: Usage.all + " Start with tack list <board.tack>.") }
    let rest = Array(arguments.dropFirst())
    switch name {
    case "new":
        guard rest.count == 1 else { throw UsageError(message: Usage.new + ". Supply one unused .tack path.") }
        return .new(board: absoluteURL(rest[0]))
    case "list":
        guard rest.count == 1 else { throw UsageError(message: Usage.list + ". Supply one existing .tack path.") }
        return .list(board: absoluteURL(rest[0]))
    case "open":
        guard rest.count == 1 else { throw UsageError(message: Usage.open + ". Supply one existing .tack path.") }
        return .open(board: absoluteURL(rest[0]))
    case "add":
        return try parseAdd(rest)
    case "export":
        return try parseExport(rest)
    case "mark":
        guard rest.count == 2 else { throw UsageError(message: Usage.mark + ". Supply a board and a batch file or - for stdin.") }
        return .mark(board: absoluteURL(rest[0]), input: rest[1] == "-" ? .standardInput : .file(absoluteURL(rest[1])))
    default:
        throw UsageError(message: "unknown command \"\(name)\"; " + Usage.all + " Choose a command from this list.")
    }
}

/// `-c N` may come anywhere; `--` ends options, so an image path may start with "-".
private func parseAdd(_ arguments: [String]) throws(UsageError) -> Command {
    var columns: ColumnCount?
    var positional: [String] = []
    var index = 0
    var optionsEnded = false
    while index < arguments.count {
        let argument = arguments[index]
        index += 1
        if optionsEnded || !argument.hasPrefix("-") || argument == "-" {
            positional.append(argument)
        } else if argument == "--" {
            optionsEnded = true
        } else if argument == "-c" {
            guard index < arguments.count else {
                throw UsageError(message: "-c takes a whole number of at least 1, got nothing" + ". Use -c 1 for one column.")
            }
            let value = arguments[index]
            index += 1
            guard let number = Int(value), let count = ColumnCount(number) else {
                throw UsageError(message: "-c takes a whole number of at least 1, got \"\(value)\"" + ". Use -c 1 for one column.")
            }
            columns = count
        } else {
            throw UsageError(message: "unknown option \"\(argument)\"; " + Usage.add + " Remove the option or put -- before image paths starting with a dash.")
        }
    }
    guard positional.count >= 2 else { throw UsageError(message: Usage.add + " Supply a board and at least one image.") }
    return .add(board: absoluteURL(positional[0]), columns: columns, images: Array(positional.dropFirst()))
}

/// Exactly one of `--width N` and `--panel ID`, and `--no-marks` when wanted, which may come anywhere;
/// `--` ends options. Then the board and the output, whose name must end in .png in any case. A
/// second selector is refused before its value is read, naming both as written.
private func parseExport(_ arguments: [String]) throws(UsageError) -> Command {
    var selection: ExportSelection?
    // The selector given, as written: the option and the argument after it.
    var given = ""
    var drawingMarks = true
    var positional: [String] = []
    var index = 0
    var optionsEnded = false
    while index < arguments.count {
        let argument = arguments[index]
        index += 1
        if optionsEnded || !argument.hasPrefix("-") || argument == "-" {
            positional.append(argument)
        } else if argument == "--" {
            optionsEnded = true
        } else if argument == "--width" || argument == "--panel" {
            let value = index < arguments.count ? arguments[index] : nil
            let written = value.map { "\(argument) \($0)" } ?? argument
            // A second selector, the same one or the other, is refused.
            guard selection == nil else {
                throw UsageError(message: "export takes one of --width N and --panel ID, got \"\(given)\" and \"\(written)\"" + ". Keep only one selector.")
            }
            index += 1
            selection = try exportSelection(
                argument, value: value, board: positional.first ?? exportBoard(in: arguments.dropFirst(index)))
            given = written
        } else if argument == "--no-marks" {
            drawingMarks = false
        } else {
            throw UsageError(message: "unknown option \"\(argument)\"; " + Usage.export + ". Remove the option or put -- before paths starting with a dash.")
        }
    }
    guard positional.count == 2, let selection else { throw UsageError(message: Usage.export + ". Supply a board, one selector and an unused PNG path.") }
    let output = positional[1]
    guard output.lowercased().hasSuffix(".png") else {
        throw UsageError(message: "the output of export must end in .png, got \"\(output)\"" + ". Choose an unused path ending in .png.")
    }
    return .export(board: absoluteURL(positional[0]), selection: selection, drawingMarks: drawingMarks, output: absoluteURL(output))
}

/// Find the first positional argument after a bad panel id without validating later options.
private func exportBoard(in remaining: ArraySlice<String>) -> String? {
    var tokens = remaining.makeIterator()
    while let token = tokens.next() {
        if token == "--" { return tokens.next() }
        if token == "--width" || token == "--panel" {
            _ = tokens.next()
        } else if !token.hasPrefix("-") || token == "-" {
            return token
        }
    }
    return nil
}

/// Reads `--width`'s whole number or `--panel`'s panel id; `value` is nil when the option is last.
private func exportSelection(
    _ option: String, value: String?, board: @autoclosure () -> String?
) throws(UsageError) -> ExportSelection {
    if option == "--width" {
        let expected = "--width takes a whole number from 1 to \(ExportLimits.maxSide), got "
        guard let value else { throw UsageError(message: expected + "nothing" + ". Use a width such as --width 1200.") }
        guard let number = Int(value), let width = ExportWidth(number) else {
            throw UsageError(message: expected + "\"\(value)\"" + ". Use a width such as --width 1200.")
        }
        return .board(width: width)
    }
    let expected = "--panel takes a panel id such as p-00000000-0000-4000-8000-000000000000, got "
    if let value, let id = PanelID(rawValue: value) { return .panel(id) }
    let list = board().map { markListCommand(absoluteURL($0).filePath) } ?? "tack list <board.tack>"
    let found = value.map { "\"\($0)\"" } ?? "nothing"
    throw UsageError(message: expected + found + ". Copy a panel id from \(list) or, if it lists no panels, add an image with tack add first and list again.")
}

/// Reads `path[=Label]`. When the whole argument names an existing file, it is a path with no
/// label. Otherwise it splits at the first "=" whose left side names an existing file. An empty
/// label means no label. When no reading names a file, the same search runs again for a path that
/// names anything at all, such as a folder or a path tack cannot look up, so the add can report
/// what is wrong with it.
func importRequest(for argument: String) throws(TackError) -> ImportRequest {
    if let request = resolve(argument, takingPathsWhere: isFile) ?? resolve(argument, takingPathsWhere: namesSomething) {
        return request
    }
    throw .imageNotFound(path: argument)
}

/// The whole argument when `accepts` takes it, otherwise the split at the first "=" whose left
/// side `accepts` takes.
private func resolve(_ argument: String, takingPathsWhere accepts: (String) -> Bool) -> ImportRequest? {
    if accepts(argument) {
        return ImportRequest(source: absoluteURL(argument), label: nil)
    }
    var searchStart = argument.startIndex
    while let separator = argument[searchStart...].firstIndex(of: "=") {
        let path = String(argument[..<separator])
        if accepts(path) {
            let label = String(argument[argument.index(after: separator)...])
            return ImportRequest(source: absoluteURL(path), label: label.isEmpty ? nil : label)
        }
        searchStart = argument.index(after: separator)
    }
    return nil
}

private func isFile(_ path: String) -> Bool {
    var info = stat()
    return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
}

/// False only when the path certainly names nothing: it is missing, runs through a file, or has a
/// part too long to exist. A path tack cannot look up, such as one inside a folder it may not
/// search, counts as named.
private func namesSomething(_ path: String) -> Bool {
    var info = stat()
    guard stat(path, &info) != 0 else { return true }
    let failure = errno
    return failure != ENOENT && failure != ENOTDIR && failure != ENAMETOOLONG
}

/// Makes `path` absolute against the working folder and drops "." parts, repeated slashes and a
/// trailing slash. ".." stays for the kernel to resolve, since a lexical rewrite is wrong across links.
private func absoluteURL(_ path: String) -> URL {
    let absolute = path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
    let parts = absolute.split(separator: "/").filter { $0 != "." }
    return URL(filePath: "/" + parts.joined(separator: "/"), directoryHint: .notDirectory)
}

extension Usage {
    static func help(for arguments: [String]) -> String? {
        guard arguments.contains("--help") else { return nil }
        switch arguments.first {
        case "new":
            return """
            \(new)
            Create an empty board at revision 0. Use an unused .tack path
            in an existing folder. Add images with tack add.

            tack new review.tack
            """
        case "add":
            return """
            \(add)
            Add images to an existing board as one round, in argument order.
            Use -c N for N columns (at least 1). The default is one row.
            Quote path=Label as one argument when it contains spaces.

            tack add review.tack 'today.png=A Today' 'other.png=B Other'
            """
        case "list":
            return """
            \(list)
            Read the board as JSON. Find panel ids, labels and native image
            dimensions in rounds[].panels[]. Check bounds and marks, and copy
            revision into your next mark batch.

            tack list review.tack
            """
        case "mark":
            return markHelp
        case "open":
            return """
            \(open)
            Open an existing board in the background with Tack.app.
            Use the tack command installed from the app. A successful launch
            does not guarantee that the window could load the board.

            tack open review.tack
            """
        case "export":
            return """
            \(export)
            Write to an unused .png path. Choose one selector:
              --width N   whole board, 1 to 65536 pixels wide
              --panel ID  native image size, using a panel id from tack list
            Marks are included unless you pass --no-marks.

            tack export review.tack --width 1200 review.png
            """
        default:
            return """
            \(all)
            Start with tack list <board.tack> to inspect an existing board.

              new     Create an empty .tack board.
              add     Add a round of images with optional labels.
              list    Read the revision, panels, bounds and marks as JSON.
              mark    Apply a JSON batch of edits to marks.
              open    Show the board in Tack.app.
              export  Save the board or a panel as a PNG.

            Pass a file named --help as ./--help. For a batch example, run:
            tack mark --help
            """
        }
    }

    private static let markHelp = """
    \(mark)
    Run tack list review.tack first. Send one UTF-8 JSON object with its
    revision and a nonempty ops array. Use - for stdin. All ops apply in
    order or none do. Use each key only once per object.
    If the revision changed, list again and rebuild.

    Each op has an op field:
      create   Supply on, type and shape fields. Omit id to generate one,
               or supply an unused m- followed by a lowercase UUID.
      replace  Supply an existing id and the full mark, including on.
      delete   Supply only op and an existing id.
    The receipt gives ids in op order, including generated ids.

    Choose one on value for each create or replace:
      "p-..."               panel id from list
      {"label":"A Today"}   whole nonblank label, case-sensitive, unique
                            across all rounds
      "board"               board pixels within bounds from list
    Labels match canonically equivalent Unicode text (K matches K).
    For either panel form use native image pixels. Origin is top left,
    x right and y down. Keep all [x,y] points inside the chosen space.

    Type and shape fields:
      line, dashed, arrow  from and to (distinct points)
      rect, circle         from and to (opposite corners)
      pen                  points (at least one nonzero segment)
      note                 at and nonblank text. The entire note must fit.
                           Move it or reduce text, size or width.

    Example at revision 1 after adding the images in tack add --help.
    A Today must be at least 80x40 pixels for this arrow.
    tack mark review.tack - <<'JSON'
    {"revision":1,"ops":[
      {"op":"create","on":{"label":"A Today"},"type":"arrow",
       "from":[10,10],"to":[80,40]}
    ]}
    JSON

    Check the stored mark with tack list review.tack. Replace PANEL_ID
    with its on value to inspect the image:
    tack export review.tack --panel PANEL_ID check.png
    """
}
