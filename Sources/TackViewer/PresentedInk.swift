import TackCore

/// The most recent frame to reach the screen, including only the device pixels drawn for its marks.
public struct PresentedInk: Sendable {
    struct Frame: Sendable {
        let sequence: Int
        let folder: FileID
        let sheet: SheetID
        let generation: Int?
        let board: DrawnBoard
        let clips: [DevicePixelRect]

        /// Whether `board` shows the sheet at the same place and as large.
        func isDrawn(as board: DrawnBoard) -> Bool {
            self.board.projection == board.projection && self.board.viewport == board.viewport
        }

        /// A tile clip belongs to the layout it was drawn over. Equal ordered frames and grid membership
        /// give equal paint order and exposure without computing any intersections here.
        func matches(_ layout: BoardLayout) -> Bool {
            let shown = board.layout
            if shown.sharesGeometry(with: layout) { return true }
            return shown.hasFrames(of: layout) && shown.placements.elementsEqual(layout.placements) {
                $0.liesAs($1) && ($0.panel.position == nil) == ($1.panel.position == nil)
            }
        }

        func covers(_ point: ViewPoint) -> Bool {
            let pixel = board.viewport.devicePoint(point)
            return clips.contains {
                Double($0.left) <= pixel.x && pixel.x < Double($0.right) && Double($0.top) <= pixel.y && pixel.y < Double($0.bottom)
            }
        }
    }

    private var frame: Frame?

    public init() {}

    /// Supply the displayed generation and the scissors of its draws, including any fallback squares.
    /// A frame with no draws also replaces the previous coverage.
    public mutating func present(
        sequence: Int, folder: FileID, sheet: SheetID, generation: Int?, board: DrawnBoard, clips: [DevicePixelRect]
    ) {
        if let frame, frame.sequence >= sequence { return }
        frame = Frame(sequence: sequence, folder: folder, sheet: sheet, generation: generation, board: board, clips: clips)
    }

    public mutating func present(_ frame: PresentedFrame) {
        present(
            sequence: frame.sequence, folder: frame.folder, sheet: frame.sheet, generation: frame.generation, board: frame.board,
            clips: frame.clips)
    }

    /// The frame with the ink of that generation. A revision alone does not change a generation.
    func frame(folder: FileID, sheet: SheetID, generation: Int?) -> Frame? {
        guard let frame, let generation, frame.generation == generation, frame.folder == folder, frame.sheet == sheet else { return nil }
        return frame
    }

    /// The board as the frame of that sheet has it, which a press on it goes by; nil until one is on the screen.
    public func board(folder: FileID, sheet: SheetID) -> DrawnBoard? {
        guard let frame, frame.folder == folder, frame.sheet == sheet else { return nil }
        return frame.board
    }
}
