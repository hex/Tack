import AppKit
import TackCore
import TackViewer

/// The project's name along the foot of the Tack icon or a miniaturised board.
@MainActor
final class ProjectTile: NSView {
    private let project: BoardProject
    private weak var tile: NSDockTile?
    private let icon: NSImage?
    private var drawer: SheetPreviewDrawer?
    private var sheet: SheetID?
    private var picture: CGImage?

    /// Names `project` on the app's icon. Without one the icon is macOS's own.
    static func nameOnIcon(_ project: BoardProject?) {
        let tile = NSApp.dockTile
        guard (tile.contentView as? ProjectTile)?.project.name != project?.name else { return }
        tile.contentView = project.map { ProjectTile($0, on: tile, icon: NSApp.applicationIconImage) }
        tile.display()
    }

    private init(_ project: BoardProject, on tile: NSDockTile, icon: NSImage?) {
        self.project = project
        self.tile = tile
        self.icon = icon
        super.init(frame: NSRect(origin: .zero, size: tile.size))
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Tack makes its own Dock tiles")
    }

    /// The window owns this view only while miniaturised. Its picture takes the place of the system preview.
    static func miniature(_ project: BoardProject, on tile: NSDockTile) -> ProjectTile {
        let view = ProjectTile(project, on: tile, icon: nil)
        tile.showsApplicationBadge = false
        tile.contentView = view
        tile.display()
        return view
    }

    func remove() {
        guard let tile, tile.contentView === self else { return }
        drawer = nil
        tile.contentView = nil
        tile.showsApplicationBadge = true
        tile.display()
    }

    /// Ask for just the sheet on screen. The drawer skips pictures whose panels have not changed.
    func show(_ id: SheetID, of snapshot: BoardSnapshot) {
        if sheet != id {
            sheet = id
            let drawer = SheetPreviewDrawer(inView: { [id] in [id] }) { [weak self] _, image in
                guard let self, self.picture !== image else { return }
                picture = image
                tile?.display()
            }
            drawer.size = CGSize(width: 108, height: 66)
            self.drawer = drawer
        }
        drawer?.read(snapshot)
        drawer?.draw()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let side = min(bounds.width, bounds.height)
        context.translateBy(x: bounds.midX - side / 2, y: bounds.midY - side / 2)
        context.scaleBy(x: side / 128, y: side / 128)
        if let icon {
            icon.draw(in: NSRect(x: 0, y: 0, width: 128, height: 128))
        } else {
            let frame = NSRect(x: 6, y: 22, width: 116, height: 89)
            NSColor(white: 0.11, alpha: 1).setFill()
            NSBezierPath(roundedRect: frame, xRadius: 9, yRadius: 9).fill()
            for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 14 + CGFloat(index) * 8, y: 100, width: 5, height: 5)).fill()
            }
            if let picture { context.draw(picture, in: CGRect(x: 10, y: 29, width: 108, height: 66)) }
        }
        drawStrip()
    }

    private func drawStrip() {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: project.name, attributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: style,
        ])
        let dot: CGFloat = icon == nil ? 16 : 0
        let width = min(126, ceil(text.size().width) + 18 + dot)
        let frame = NSRect(x: (128 - width) / 2, y: 2, width: width, height: 28)
        let strip = NSBezierPath(roundedRect: frame, xRadius: 14, yRadius: 14)
        NSColor(white: 0.09, alpha: 0.97).setFill()
        strip.fill()
        NSColor(white: 1, alpha: 0.25).setStroke()
        strip.lineWidth = 1
        strip.stroke()
        if dot > 0 {
            project.dotColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: frame.minX + 9, y: 11, width: 10, height: 10)).fill()
        }
        text.draw(in: NSRect(x: frame.minX + 9 + dot, y: 6, width: width - 18 - dot, height: 21))
    }
}

extension BoardProject {
    fileprivate var dotColor: NSColor {
        let rgb = color
        return NSColor(srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
    }
}
