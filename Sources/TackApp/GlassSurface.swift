import AppKit

/// Glass that floats over a board: as wide and as high as `content` and `insets` around it. Every control over
/// the canvas is made of it, so all of them read as one material.
@MainActor
func glassSurface(holding content: NSView, insets: NSEdgeInsets, cornerRadius: CGFloat) -> NSGlassEffectView {
    let padded = NSView()
    content.translatesAutoresizingMaskIntoConstraints = false
    padded.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: padded.leadingAnchor, constant: insets.left),
        content.trailingAnchor.constraint(equalTo: padded.trailingAnchor, constant: -insets.right),
        content.topAnchor.constraint(equalTo: padded.topAnchor, constant: insets.top),
        content.bottomAnchor.constraint(equalTo: padded.bottomAnchor, constant: -insets.bottom),
    ])
    let glass = NSGlassEffectView()
    glass.cornerRadius = cornerRadius
    glass.contentView = padded
    glass.translatesAutoresizingMaskIntoConstraints = false
    return glass
}
