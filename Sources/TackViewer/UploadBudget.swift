/// The GPU time one frame gives to copying staged pixels into textures and building their mipmaps.
/// An upload's time is estimated from its staged bytes: 0.06 ms, plus 0.021 ms per MB, as measured for
/// RGBA8 sRGB textures with mipmaps on this Mac's GPU.
public struct UploadBudget {
    private var left: Double
    private var first = true

    public init(milliseconds: Double) {
        left = milliseconds
    }

    /// Takes an upload of `bytes` staged bytes if its estimated time fits what is left, or if it is the
    /// frame's first: a texture too large for any frame's budget still loads.
    public mutating func admits(bytes: Int) -> Bool {
        let cost = 0.06 + 0.021 * Double(bytes) / 1_000_000
        guard first || cost <= left else { return false }
        first = false
        left -= cost
        return true
    }
}
