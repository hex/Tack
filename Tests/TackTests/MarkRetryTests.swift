import Foundation
import Testing

struct MarkRetryCase: CustomTestStringConvertible, Sendable {
    enum Board: Sendable {
        case front, empty, unlabelled, twoFront, seeded
    }

    let testDescription: String
    let board: Board
    let arguments: [String]
    let input: String
    let code: String
    let path: String?
    let fix: String
    /// Nil means the fix says to send no batch. Those rows give the full problem and fix.
    let retry: String?
    let nextPath: String?
    let expectedPanelLabel: String?

    init(
        _ name: String, board: Board = .front, arguments: [String] = ["mark", "b.tack", "batch.json"],
        input: String, code: String = "invalid-marks", path: String?, fix: String, retry: String?,
        nextPath: String? = nil, expectedPanelLabel: String? = nil
    ) {
        testDescription = name
        self.board = board
        self.arguments = arguments
        self.input = input
        self.code = code
        self.path = path
        self.fix = fix
        self.retry = retry
        self.nextPath = nextPath
        self.expectedPanelLabel = expectedPanelLabel
    }
}

// Each row starts with a fresh board. A nil path denotes a command or file error.
// @board stands for the absolute CLI path. Retry values marked with @ come from tack list.
private let markRetries: [MarkRetryCase] = [
    // Command and file errors
    .init("mark arity", arguments: ["mark", "b.tack"],
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        code: "usage", path: nil, fix: "Supply a board and a batch file or - for stdin.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("existing board path", arguments: ["mark", "missing.tack", "batch.json"],
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        code: "board-not-found", path: nil, fix: "Supply the path of an existing .tack folder containing board.json and images.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("readable batch path", arguments: ["mark", "b.tack", "missing.json"],
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        code: "io", path: nil, fix: "Check the path and read permissions, including the board's images folder.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("export panel on an empty board", board: .empty,
        arguments: ["export", "b.tack", "--panel", "x", "out.png"],
        input: "", code: "usage", path: nil,
        fix: "Copy a panel id from tack list '@board' or, if it lists no panels, add an image with tack add first and list again.", retry: "@panel"),
    // Document and operation structure
    .init("zero byte",
        input: "\0" + ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".", fix: "Send UTF-8 JSON without zero bytes.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("incomplete JSON",
        input: ##"{"##,
        path: ".", fix: "Send one valid UTF-8 JSON object with revision and ops.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("array root",
        input: ##"[]"##,
        path: ".", fix: "Use a JSON object with revision and ops.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("missing revision on readable board",
        input: ##"{"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".revision", fix: "Run tack list '@board' and copy revision.",
        retry: ##"{"revision":@revision,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("quoted revision on readable board",
        input: ##"{"revision":"1","ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".revision", fix: "Use the nonnegative integer revision from tack list '@board'.",
        retry: ##"{"revision":@revision,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("stale revision without competing writer",
        input: ##"{"revision":0,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        code: "revision-conflict", path: ".revision", fix: "Run tack list '@board' and rebuild the batch.",
        retry: ##"{"revision":@revision,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("missing ops",
        input: ##"{"revision":1}"##,
        path: ".ops", fix: "Supply a nonempty array of operations.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("empty ops",
        input: ##"{"revision":1,"ops":[]}"##,
        path: ".ops", fix: "Supply at least one operation in ops.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("scalar operation",
        input: ##"{"revision":1,"ops":[5]}"##,
        path: ".ops[0]", fix: "Use an operation object with an op key.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("unknown operation",
        input: ##"{"revision":1,"ops":[{"op":"paint","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].op", fix: "Use create, replace or delete.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("extra field",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"font":5}]}"##,
        path: ".ops[0].font", fix: "Remove this key.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("repeated long key",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}],"abcdefghijklmnopqrstuvwxyzabcdefghijklmno":1,"abcdefghijklmnopqrstuvwxyzabcdefghijklmno":2}"##,
        path: ".", fix: "Remove every occurrence of this key.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("repeated revision",
        input: ##"{"revision":1,"revision":0,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".", fix: "Keep one value for \"revision\" if this key is allowed here, or remove every occurrence of it.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("repeated forbidden root key",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}],"extra":1,"extra":2}"##,
        path: ".", fix: "Keep one value for \"extra\" if this key is allowed here, or remove every occurrence of it.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("repeated on keeps the panel target",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"arrow","on":{"label":"Front"},"on":"board","from":[10,55],"to":[80,90]}]}"##,
        path: ".ops[0]", fix: "Keep one value for \"on\" if this key is allowed here, or remove every occurrence of it.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"arrow","on":{"label":"Front"},"from":[10,55],"to":[80,90]}]}"##,
        expectedPanelLabel: "Front"),
    .init("escaped duplicate label in second op",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]},{"op":"create","type":"line","on":{"label":"Front","lab\u0065l":"Back"},"from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[1].on", fix: "Keep one value for \"label\" if this key is allowed here, or remove every occurrence of it.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]},{"op":"create","type":"line","on":{"label":"Front"},"from":[0,0],"to":[1,1]}]}"##),
    // Mark IDs
    .init("numeric create ID omitted",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"id":5}]}"##,
        path: ".ops[0].id", fix: "Omit id or use \"m-\" and a lowercase UUID.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("bad create ID replaced with free ID",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"id":"x"}]}"##,
        path: ".ops[0].id", fix: "Omit id or supply a valid mark id.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"id":"m-00000000-0000-4000-8000-000000000001"}]}"##),
    .init("malformed edit ID with one mark", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"delete","id":"bad"}]}"##,
        path: ".ops[0].id", fix: "Copy only the intended mark's id from tack list '@board' or, if that mark is absent, drop this op and send no batch if no ops remain.",
        retry: ##"{"revision":2,"ops":[{"op":"delete","id":"@mark"}]}"##),
    .init("missing edit ID with one mark", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"delete"}]}"##,
        path: ".ops[0].id", fix: "Copy only the intended mark's id from tack list '@board' or, if that mark is absent, drop this op and send no batch if no ops remain.",
        retry: ##"{"revision":2,"ops":[{"op":"delete","id":"@mark"}]}"##),
    .init("duplicate create after an earlier create",
        input: ##"{"revision":1,"ops":[{"op":"create","id":"m-00000000-0000-4000-8000-000000000001","type":"line","on":"board","from":[0,0],"to":[1,1]},{"op":"create","id":"m-00000000-0000-4000-8000-000000000001","type":"line","on":"board","from":[2,2],"to":[3,3]}]}"##,
        code: "mark-exists", path: ".ops[1].id",
        fix: "mark m-00000000-0000-4000-8000-000000000001 is already in use at this step for @board. Use an unused id for this create and all later references to the new mark, or use replace to edit the existing mark.",
        retry: ##"{"revision":1,"ops":[{"op":"create","id":"m-00000000-0000-4000-8000-000000000001","type":"line","on":"board","from":[0,0],"to":[1,1]},{"op":"create","id":"m-00000000-0000-4000-8000-000000000002","type":"line","on":"board","from":[2,2],"to":[3,3]}]}"##),
    .init("duplicate create without later references", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"id":"m-00000000-0000-4000-8000-000000000001"}]}"##,
        code: "mark-exists", path: ".ops[0].id",
        fix: "Use an unused id for this create and all later references to the new mark, or use replace to edit the existing mark.",
        retry: ##"{"revision":2,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"id":"m-00000000-0000-4000-8000-000000000002"}]}"##),
    .init("duplicate create with later delete", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"create","id":"m-00000000-0000-4000-8000-000000000001","type":"line","on":"board","from":[2,2],"to":[3,3]},{"op":"delete","id":"m-00000000-0000-4000-8000-000000000001"}]}"##,
        code: "mark-exists", path: ".ops[0].id",
        fix: "Use an unused id for this create and all later references to the new mark, or use replace to edit the existing mark.",
        retry: ##"{"revision":2,"ops":[{"op":"create","id":"m-00000000-0000-4000-8000-000000000002","type":"line","on":"board","from":[2,2],"to":[3,3]},{"op":"delete","id":"m-00000000-0000-4000-8000-000000000002"}]}"##),
    .init("unknown edit ID with one mark", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"delete","id":"m-00000000-0000-4000-8000-000000000002"}]}"##,
        code: "mark-not-found", path: ".ops[0].id", fix: "Copy only the intended mark's id from tack list '@board' or, if that mark is absent, drop this op and send no batch if no ops remain.",
        retry: ##"{"revision":2,"ops":[{"op":"delete","id":"@mark"}]}"##),
    .init("absent intended mark leaves the listed mark alone", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"delete","id":"m-00000000-0000-4000-8000-000000000002"}]}"##,
        code: "mark-not-found", path: ".ops[0].id",
        fix: "no mark m-00000000-0000-4000-8000-000000000002. Copy only the intended mark's id from tack list '@board' or, if that mark is absent, drop this op and send no batch if no ops remain.", retry: nil),
    .init("sole edit with malformed ID",
        input: ##"{"revision":1,"ops":[{"op":"delete","id":5}]}"##,
        path: ".ops[0].id", fix: "expected a string, found 5. There is nothing to edit. Send no batch.", retry: nil),
    .init("sole edit with missing ID",
        input: ##"{"revision":1,"ops":[{"op":"delete"}]}"##,
        path: ".ops[0].id", fix: "missing. There is nothing to edit. Send no batch.", retry: nil),
    .init("sole edit with unknown ID",
        input: ##"{"revision":1,"ops":[{"op":"delete","id":"m-00000000-0000-4000-8000-000000000002"}]}"##,
        code: "mark-not-found", path: ".ops[0].id",
        fix: "no mark m-00000000-0000-4000-8000-000000000002. There is nothing to edit. Send no batch.", retry: nil),
    .init("malformed edit ID without marks",
        input: ##"{"revision":1,"ops":[{"op":"delete","id":5},{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].id", fix: "Use an id from tack list '@board' that is still present at this step, or drop this op.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("missing edit ID without marks",
        input: ##"{"revision":1,"ops":[{"op":"delete"},{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].id", fix: "Use an id from tack list '@board' that is still present at this step, or drop this op.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("unknown edit ID without marks",
        input: ##"{"revision":1,"ops":[{"op":"delete","id":"m-00000000-0000-4000-8000-000000000002"},{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        code: "mark-not-found", path: ".ops[0].id", fix: "Use an id from tack list '@board' that is still present at this step, or drop this op.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("listed mark deleted by first op", board: .seeded,
        input: ##"{"revision":2,"ops":[{"op":"delete","id":"m-00000000-0000-4000-8000-000000000001"},{"op":"delete","id":"m-00000000-0000-4000-8000-000000000001"}]}"##,
        code: "mark-not-found", path: ".ops[1].id", fix: "Use an id from tack list '@board' that is still present at this step, or drop this op.",
        retry: ##"{"revision":2,"ops":[{"op":"delete","id":"m-00000000-0000-4000-8000-000000000001"}]}"##),
    // Target resolution
    .init("missing target on populated board",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].on", fix: "Use a panel id, {\"label\":\"<whole label>\"} or \"board\".",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("blank label with unique Front",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":{"label":" "},"from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].on.label", fix: "Use a nonblank whole panel label.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":{"label":"@label"},"from":[0,0],"to":[1,1]}]}"##),
    .init("unknown label with unique Front",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":{"label":"Back"},"from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].on.label", fix: "Run tack list '@board' to see the labels.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":{"label":"@label"},"from":[0,0],"to":[1,1]}]}"##),
    .init("two Front panels across rounds", board: .twoFront,
        input: ##"{"revision":2,"ops":[{"op":"create","type":"line","on":{"label":"Front"},"from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].on.label", fix: "Set \"on\" to a panel id string from tack list '@board'.",
        retry: ##"{"revision":2,"ops":[{"op":"create","type":"line","on":"@panel","from":[0,0],"to":[1,1]}]}"##),
    .init("unknown panel on populated board",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"p-00000000-0000-4000-8000-000000000099","from":[0,0],"to":[1,1]}]}"##,
        code: "panel-not-found", path: ".ops[0].on", fix: "Set \"on\" to a panel id string from tack list '@board'.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"@panel","from":[0,0],"to":[1,1]}]}"##),
    .init("unknown label without labels", board: .unlabelled,
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":{"label":"Back"},"from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].on.label", fix: "Set \"on\" to a panel id string from tack list '@board'.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"@panel","from":[0,0],"to":[1,1]}]}"##),
    .init("unknown panel without panels", board: .empty,
        input: ##"{"revision":0,"ops":[{"op":"create","type":"line","on":"p-00000000-0000-4000-8000-000000000099","from":[0,0],"to":[1,1]}]}"##,
        code: "panel-not-found", path: ".ops[0].on", fix: "Add an image with tack add, then use the revision and set \"on\" to the panel id string from tack list '@board'.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"@panel","from":[0,0],"to":[1,1]}]}"##),
    .init("adding first image advances revision", board: .empty,
        input: ##"{"revision":0,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##,
        code: "empty-board", path: ".ops[0].on", fix: "Add an image with tack add before marking.",
        retry: ##"{"revision":0,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##, nextPath: ".revision"),
    // Shapes and styles
    .init("missing type",
        input: ##"{"revision":1,"ops":[{"op":"create","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].type", fix: "Use note, circle, rect, line, dashed, arrow or pen.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("unknown type",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"spline","on":"board","from":[0,0],"to":[1,1]}]}"##,
        path: ".ops[0].type", fix: "Use one of the listed mark types.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("malformed pen point",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"pen","on":"board","points":[[0,0],[1]]}]}"##,
        path: ".ops[0].points[1]", fix: "Supply an array of in-bounds [x,y] points with finite coordinates where at least two consecutive points differ.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"pen","on":"board","points":[[0,0],[0,1]]}]}"##),
    .init("null pen coordinate",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"pen","on":"board","points":[[0,0],[0,null]]}]}"##,
        path: ".ops[0].points[1][1]", fix: "Supply an array of in-bounds [x,y] points with finite coordinates where at least two consecutive points differ.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"pen","on":"board","points":[[0,0],[0,1]]}]}"##),
    .init("coincident pen points with room to move",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"pen","on":"board","points":[[0,0],[0,0]]}]}"##,
        path: ".ops[0].points", fix: "Make two consecutive points different.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"pen","on":"board","points":[[0,0],[0,1]]}]}"##),
    .init("box start opposite known end",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"rect","on":"board","to":[1,1]}]}"##,
        path: ".ops[0].from", fix: "Supply an in-bounds point that differs from `to` in both coordinates.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"rect","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("malformed box end",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"rect","on":"board","from":[0,0],"to":[1]}]}"##,
        path: ".ops[0].to", fix: "Supply an in-bounds point that differs from `from` in both coordinates.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"rect","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("flat box with room to move",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"rect","on":"board","from":[0,0],"to":[0,0]}]}"##,
        path: ".ops[0].to", fix: "Change both coordinates of to relative to from.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"rect","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("segment start opposite known end",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","to":[1,1]}]}"##,
        path: ".ops[0].from", fix: "Supply an in-bounds point different from `to`.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("missing segment end",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0]}]}"##,
        path: ".ops[0].to", fix: "Supply an in-bounds point different from `from`.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("equal segment ends with room to move",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[0,0]}]}"##,
        path: ".ops[0].to", fix: "Change at least one coordinate of to.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[0,1]}]}"##),
    .init("outside endpoint with distinct retry",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[201,1]}]}"##,
        code: "mark-out-of-bounds", path: ".ops[0].to", fix: "Use a point inside both ranges.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"##),
    .init("missing origin with room for note",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","text":"A","size":10,"width":60}]}"##,
        path: ".ops[0].at", fix: "Supply a point such as [0,0].",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("short origin with room for note",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0],"text":"A","size":10,"width":60}]}"##,
        path: ".ops[0].at", fix: "Use two finite numbers such as [0,0].",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("null coordinate with room for note",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,null],"text":"A","size":10,"width":60}]}"##,
        path: ".ops[0].at[1]", fix: "Use a finite number such as 0.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("missing note text",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"size":10,"width":60}]}"##,
        path: ".ops[0].text", fix: "Supply a nonblank string.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("numeric text quoted as nonblank string",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":5,"size":10,"width":60}]}"##,
        path: ".ops[0].text", fix: "Supply a JSON string in double quotes.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"5","size":10,"width":60}]}"##),
    .init("blank note text",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":" ","size":10,"width":60}]}"##,
        path: ".ops[0].text", fix: "Include at least one non-whitespace character.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("nonpositive size",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":0,"width":60}]}"##,
        path: ".ops[0].size", fix: "Use a positive number such as 10.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("numeric color",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"color":5}]}"##,
        path: ".ops[0].color", fix: "Use a color such as \"#ff3b30\".",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"color":"#ff3b30"}]}"##),
    .init("numeric fill",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60,"fill":5}]}"##,
        path: ".ops[0].fill", fix: "Use a color such as \"#ff3b30\".",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60,"fill":"#ff3b30"}]}"##),
    .init("replace invalid color string contents",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"color":"red"}]}"##,
        path: ".ops[0].color", fix: "Use a color such as #ff3b30.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"line","on":"board","from":[0,0],"to":[1,1],"color":"#ff3b30"}]}"##),
    .init("oversize width with room for one line",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":201}]}"##,
        code: "mark-out-of-bounds", path: ".ops[0].at", fix: "Use shorter text, a smaller size or a smaller width.",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":"board","at":[0,0],"text":"A","size":10,"width":60}]}"##),
    .init("move note to both panel edges",
        input: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":{"label":"Front"},"at":[141,77],"text":"A","size":10,"width":60}]}"##,
        code: "mark-out-of-bounds", path: ".ops[0].at", fix: "Use [140,76].",
        retry: ##"{"revision":1,"ops":[{"op":"create","type":"note","on":{"label":"Front"},"at":[140,76],"text":"A","size":10,"width":60}]}"##),
]

private struct RetryListing: Decodable {
    struct Mark: Decodable {
        let id: String
        let on: String?
    }

    let revision: UInt64
    let rounds: [ListOutput.Round]
    let marks: [Mark]
}

private func prepareRetryBoard(_ board: MarkRetryCase.Board, in folder: TemporaryFolder) throws {
    let created = try tack("new", "b.tack", in: folder)
    try #require(created.status == 0, "\(created.stderr)")
    try writeImage(folder.path("image.png"), width: 200, height: 100)
    if board == .empty { return }
    let image = board == .unlabelled ? "image.png" : "image.png=Front"
    _ = try tack("add", "b.tack", image, in: folder).output(AddOutput.self)
    if board == .twoFront {
        _ = try tack("add", "b.tack", image, in: folder).output(AddOutput.self)
    }
    if board == .seeded {
        let seed = #"{"revision":1,"ops":[{"op":"create","id":"m-00000000-0000-4000-8000-000000000001","type":"line","on":"board","from":[0,0],"to":[1,1]}]}"#
        try Data(seed.utf8).write(to: URL(fileURLWithPath: folder.path("seed.json")))
        let result = try tack("mark", "b.tack", "seed.json", in: folder)
        try #require(result.status == 0, "\(result.stderr)")
    }
}

// A missing value is a failed instruction. Do not invent a target or skip the case.
private func retryDocument(_ template: String, in folder: TemporaryFolder) throws -> String {
    guard template.contains("@") else { return template }
    let list = try tack("list", "b.tack", in: folder).output(RetryListing.self)
    if template.contains("@mark") {
        let id = try #require(list.marks.first { $0.id == "m-00000000-0000-4000-8000-000000000001" }?.id)
        return template.replacingOccurrences(of: "@mark", with: id)
    }
    if template.contains("@panel") {
        let id = try #require(list.rounds.first?.panels.first?.id, "The fix asks for a panel ID but list has no panels.")
        return template.replacingOccurrences(of: "@panel", with: id)
    }
    if template.contains("@label") {
        let label = try #require(list.rounds.first?.panels.first?.label, "The fix asks for a label but list has none.")
        return template.replacingOccurrences(of: "@label", with: label)
    }
    return template.replacingOccurrences(of: "@revision", with: String(list.revision))
}

@Test("A correction clears the refused field", arguments: markRetries)
func markCorrectionOnRetry(_ row: MarkRetryCase) throws {
    let folder = try TemporaryFolder()
    try prepareRetryBoard(row.board, in: folder)
    let file = folder.path("batch.json")
    let url = URL(fileURLWithPath: file)
    let boardFile = folder.path("b.tack/board.json")
    let before = try fileBytes(boardFile)
    try Data(row.input.utf8).write(to: url)
    let result = try tack(row.arguments, in: folder)
    let status: Int32 = row.code == "usage" ? 2 : 1
    try #require(result.status == status, "\(result.stderr)")
    try #require(result.error?["error"] == row.code, "\(result.stderr)")
    let message = try #require(result.error?["message"])
    if let path = row.path {
        try #require(message.hasPrefix("\(file) at \(path): "), "\(message)")
    }
    let fix = row.fix.replacingOccurrences(of: "@board", with: folder.path("b.tack"))
    #expect(message.hasSuffix(fix), "\(message)")
    #expect(result.stdout.isEmpty)
    try #require(try fileBytes(boardFile) == before)

    guard let template = row.retry else {
        let path = try #require(row.path)
        #expect(message == "\(file) at \(path): \(fix)")
        if row.board == .seeded {
            let list = try tack("list", "b.tack", in: folder).output(RetryListing.self)
            #expect(list.marks.map(\.id) == ["m-00000000-0000-4000-8000-000000000001"])
        }
        return
    }
    if row.arguments.first == "export" {
        let list = try tack("list", "b.tack", in: folder).output(RetryListing.self)
        try #require(list.rounds.isEmpty)
        _ = try tack("add", "b.tack", "image.png", in: folder).output(AddOutput.self)
        let panel = try retryDocument(template, in: folder)
        let exported = try tack("export", "b.tack", "--panel", panel, "out.png", in: folder)
        #expect(exported.status == 0, "\(exported.stderr)")
        return
    }
    if row.board == .empty {
        _ = try tack("add", "b.tack", "image.png=Front", in: folder).output(AddOutput.self)
    }
    let retry = try retryDocument(template, in: folder)
    try Data(retry.utf8).write(to: url)
    let second = try tack("mark", "b.tack", "batch.json", in: folder)
    if let next = row.nextPath {
        #expect(row.path != next)
        #expect(second.status == 1)
        #expect(second.error?["error"] == "revision-conflict")
        let problem = try #require(second.error?["message"])
        #expect(problem.hasPrefix("\(file) at \(next): "), "\(problem)")
    } else {
        #expect(second.status == 0, "\(message) Retry: \(second.stderr)")
        if let label = row.expectedPanelLabel {
            let list = try tack("list", "b.tack", in: folder).output(RetryListing.self)
            let panel = try #require(list.rounds.flatMap(\.panels).first { $0.label == label })
            #expect(list.marks.count == 1)
            #expect(list.marks.first?.on == panel.id)
        }
        if row.code == "mark-exists" {
            let list = try tack("list", "b.tack", in: folder).output(RetryListing.self)
            #expect(list.marks.first?.id == "m-00000000-0000-4000-8000-000000000001")
        }
    }
}
