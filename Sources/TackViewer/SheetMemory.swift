import Foundation
import TackCore

/// Which sheet a board's window shows, as the app's defaults remember it and `tack open` asks for it there. Every
/// reading of the board and every tab chosen goes through here to the window's BoardStatus. A sheet asked for stays so
/// until the window shows it or someone chooses a tab. A temporary board's window remembers no sheet.
public struct SheetMemory {
    /// Nil when the window neither remembers a sheet nor answers a request for one.
    private let defaults: UserDefaults?
    private let board: URL
    private let isTemporary: Bool
    /// Whether the board was asked for, for a new window or again, and no good reading of it came since.
    private var isAskedFor = true
    /// How many requests for a sheet the window answered.
    public private(set) var answered = 0

    public init(ofBoardAt board: URL, isTemporary: Bool, in defaults: UserDefaults?) {
        self.board = board
        self.isTemporary = isTemporary
        self.defaults = defaults
    }

    /// The sheet the board's window showed last; nil when none is remembered.
    public var lastShown: SheetID? {
        guard let defaults, !isTemporary, let entries = SheetDefaults(ofBoardAt: board) else { return nil }
        return defaults.string(forKey: entries.shownKey).flatMap(SheetID.init(rawValue:))
    }

    /// The board was asked for again: its next good reading answers.
    public mutating func askAgain() {
        isAskedFor = true
    }

    /// Applies `reading` to `status`, what the window shows, and gives what changed. The first good one since the board
    /// was asked for shows the sheet asked for, when the board has it. `leaving` gives where the view leaves the sheet on
    /// screen, and is called only when another one takes its place. While the window is `staying` on the sheet it shows, one
    /// asked for that is another waits for `answer`.
    public mutating func apply(
        _ reading: Result<BoardSnapshot, TackError>, to status: inout BoardStatus, staying: Bool = false,
        leaving: () -> SheetView?
    ) -> BoardStatus.Update {
        let update = status.apply(reading)
        guard !staying || waitingRequest(in: status) == nil else {
            status.stopWaiting()
            remember(status)
            return update
        }
        return answer(in: &status, after: update, leaving: leaving)
    }

    /// The sheet asked for that `status` can show and does not; nil when there is none.
    public func waitingRequest(in status: BoardStatus) -> SheetID? {
        guard isAskedFor, status.problem == nil, let request = request(of: status.shown), request.sheet != status.shownSheet?.id,
              status.board?.sheets.contains(where: { $0.id == request.sheet }) == true
        else { return nil }
        return request.sheet
    }

    /// Follows pictures once the window is free. A sheet asked for by name or id goes first.
    public func followPictures(in status: inout BoardStatus, staying: Bool, leaving: () -> SheetView?) -> BoardStatus.Update {
        guard status.hasNewPictures, !staying, !isAskedFor || request(of: status.shown) == nil else { return .unchanged }
        let update = status.followPictures(leaving: leaving)
        if update != .unchanged { remember(status) }
        return update
    }

    /// Shows the sheet asked for in `status`, when there is one that waits. `leaving` is as `apply` takes it.
    public mutating func answer(in status: inout BoardStatus, leaving: () -> SheetView?) -> BoardStatus.Update {
        guard waitingRequest(in: status) != nil else { return .unchanged }
        return answer(in: &status, after: .unchanged, leaving: leaving)
    }

    /// Answers a request in `status`, which a reading changed by `update`, and gives what changed in all.
    private mutating func answer(
        in status: inout BoardStatus, after update: BoardStatus.Update, leaving: () -> SheetView?
    ) -> BoardStatus.Update {
        var update = update
        if isAskedFor, status.problem == nil {
            isAskedFor = false
            // A reading from before the sheet was made leaves the request to the reading its own opening brings.
            if let request = request(of: status.shown), status.board?.sheets.contains(where: { $0.id == request.sheet }) == true {
                status.stopWaiting()
                if request.sheet != status.shownSheet?.id {
                    // The view is on the sheet left, unless the reading itself brought that one, or its first images.
                    let view = switch update {
                    case .unchanged, .problemChanged, .sheetKept, .board(fit: false): leaving()
                    case .board(fit: true): nil as SheetView?
                    case .back(let view): view
                    }
                    update = status.select(request.sheet, leaving: view)
                }
                end(request)
                answered += 1
            }
        }
        remember(status)
        return update
    }

    /// Shows the sheet `id` in `status`, as a click on its tab asks. `leaving` is as `apply` takes it.
    public func choose(_ id: SheetID, in status: inout BoardStatus, leaving: () -> SheetView?) -> BoardStatus.Update {
        status.stopWaiting()
        if let request = request(of: status.shown) { end(request) }
        return show(id, in: &status, leaving: leaving)
    }

    /// Shows the sheet `id` in `status`, as the window does by itself: a request for a sheet stays, for the reading that
    /// answers it. `leaving` is as `apply` takes it.
    public func show(_ id: SheetID, in status: inout BoardStatus, leaving: () -> SheetView?) -> BoardStatus.Update {
        guard id != status.shownSheet?.id else { return .unchanged }
        let update = status.select(id, leaving: leaving())
        remember(status)
        return update
    }

    /// The request for a sheet of the board `shown` is of that no window answered yet. One for another board that was at
    /// the path before, or is there now, is not this window's to answer or to end.
    private func request(of shown: BoardSnapshot?) -> SheetRequest? {
        guard let defaults, let request = SheetDefaults(ofBoardAt: board)?.request(in: defaults), request.folder == shown?.folderID
        else { return nil }
        return request
    }

    private func end(_ request: SheetRequest) {
        guard let defaults else { return }
        SheetDefaults(ofBoardAt: board)?.end(request, in: defaults)
    }

    /// Remembers the sheet `status` shows. A path that leads nowhere, or to another folder than the one on screen, has no
    /// such board to remember it for now: done again after each reading, the sheet is remembered once the board is back.
    private func remember(_ status: BoardStatus) {
        guard let defaults, !isTemporary, let shown = status.shown, let sheet = status.shownSheet?.id,
              let entries = SheetDefaults(ofBoardAt: board), entries.folder == shown.folderID,
              defaults.string(forKey: entries.shownKey) != sheet.rawValue
        else { return }
        defaults.set(sheet.rawValue, forKey: entries.shownKey)
    }
}
