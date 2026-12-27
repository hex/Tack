import AppKit
import TackCore
import TackViewer

/// Draws small pictures of a board's sheets, those in view alone, one after another off the main thread. The one being
/// drawn is given up when the drawer goes.
@MainActor
final class SheetPreviewDrawer {
    private var previews = SheetPreviews<CGImage>()
    private var drawing: Task<Void, Never>?
    /// How large the next pictures are, in points: as in a tab, unless their owner has other room for them.
    var size = SheetPreview.size
    private let inView: () -> [SheetID]
    private let onDraw: (SheetID, CGImage) -> Void

    /// `inView` gives the sheets whose pictures are in view, the one to draw first first. `onDraw` is given each picture.
    init(inView: @escaping () -> [SheetID], onDraw: @escaping (SheetID, CGImage) -> Void) {
        self.inView = inView
        self.onDraw = onDraw
    }

    deinit { drawing?.cancel() }

    /// The picture drawn last of `sheet`; nil when there is none.
    func picture(of sheet: SheetID) -> CGImage? { previews.picture(of: sheet) }

    /// The window shows `snapshot` now.
    func read(_ snapshot: BoardSnapshot) {
        previews.read(snapshot)
    }

    /// Draws what is in view and not drawn as it is. To be told when other pictures come into view.
    func draw() {
        guard drawing == nil, let request = previews.next(among: inView(), size: size) else { return }
        drawing = Task { [weak self] in
            let picture = await PreviewReader.shared.picture(for: request)
            self?.take(picture, for: request)
        }
    }

    private func take(_ picture: CGImage, for request: SheetPreviews<CGImage>.Request) {
        drawing = nil
        previews.take(picture, for: request)
        if let shown = previews.picture(of: request.sheet) { onDraw(request.sheet, shown) }
        draw()
    }
}
