import TackCore

/// What a texture shows: a stored image, or a label's text rasterised at its band's size. Two labels
/// are the same texture only when their text is the same UTF-8 bytes: strings that compare equal can
/// spell a letter with other code points, which a font may draw otherwise.
public enum TextureKey: Hashable, Sendable {
    case image(ImageRef)
    case label(text: String, width: Int, height: Int)

    public static func == (a: TextureKey, b: TextureKey) -> Bool {
        switch (a, b) {
        case (.image(let first), .image(let second)):
            first == second
        case (.label(let firstText, let firstWidth, let firstHeight), .label(let secondText, let secondWidth, let secondHeight)):
            firstText.utf8.elementsEqual(secondText.utf8) && firstWidth == secondWidth && firstHeight == secondHeight
        case (.image, .label), (.label, .image):
            false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .image(let ref):
            hasher.combine(0)
            hasher.combine(ref)
        case .label(let text, let width, let height):
            hasher.combine(1)
            hasher.combine(Array(text.utf8))
            hasher.combine(width)
            hasher.combine(height)
        }
    }
}

extension BoardLayout.Placement {
    /// The texture of this panel's label, at its band's size in scene pixels; nil for a panel
    /// without a label.
    public var labelKey: TextureKey? {
        panel.label.map { .label(text: $0, width: Int(labelFrame.size.width), height: Int(labelFrame.size.height)) }
    }
}

/// The textures one board's window wants, from the moment it asks for one until it draws with it: one
/// per stored image however many panels show it, and one per distinct label and band size. Making a
/// texture gives `Pixels`, which wait for a frame to upload them as a `Texture`. Every texture stays
/// while the board names it.
///
/// Pixels made and a texture a frame has uploaded are good for any folder: a stored image's name is
/// the digest of its bytes. A failure and a texture still being made belong to the folder they are
/// read from. When the board comes from another folder at its path, made again there, those are made
/// again from that folder, and what the old folder gives later is dropped.
public struct TextureLedger<Pixels, Texture> {
    public enum State {
        case loading(from: FolderID)
        /// Pixels made, waiting for a frame to upload them. Good for any folder, as a texture is.
        case made
        case ready(Texture)
        case failed(TackError)
    }

    private var states: [TextureKey: State] = [:]
    /// Pixels made, waiting for a frame to upload them, oldest first.
    private var uploads: [(key: TextureKey, pixels: Pixels)] = []
    /// The images that failed to load, one error each, in the order they failed.
    public private(set) var failures: [(key: TextureKey, error: TackError)] = []
    /// The folder the board was last read from.
    private var folderID: FolderID?
    /// Takes the pixels the ledger lets go of without a frame uploading them.
    private let handBack: (Pixels) -> Void

    /// A ledger that gives `handBack` each of its pixels no frame will upload: those of a texture
    /// the board no longer names, and those it refuses.
    public init(handBack: @escaping (Pixels) -> Void = { _ in }) {
        self.handBack = handBack
    }

    public func state(of key: TextureKey) -> State? {
        states[key]
    }

    public var hasPendingUploads: Bool { !uploads.isEmpty }

    /// Wants the image and label textures `placements` show, read from the folder `folderID` names, and
    /// no others: drops the rest, with their pixels and their errors. From another folder than the last
    /// one, it also drops the textures still loading and those that failed, to make again from it; made
    /// pixels and uploaded textures stay. Returns the textures to start making from that folder, in the
    /// order of `placements`, each now loading.
    public mutating func want(_ placements: [BoardLayout.Placement], from folderID: FolderID) -> [TextureKey] {
        let keys = placements.flatMap { placement in
            [.image(placement.panel.image)] + (placement.labelKey.map { [$0] } ?? [])
        }
        let wanted = Set(keys)
        let otherFolder = folderID != self.folderID
        self.folderID = folderID
        states = states.filter { key, state in
            guard wanted.contains(key) else { return false }
            switch state {
            case .made, .ready: return true
            case .loading, .failed: return !otherFolder
            }
        }
        let dropped = uploads.filter { states[$0.key] == nil }
        uploads.removeAll { states[$0.key] == nil }
        dropped.forEach { handBack($0.pixels) }
        failures.removeAll { states[$0.key] == nil }
        var toMake: [TextureKey] = []
        for key in keys where states[key] == nil {
            states[key] = .loading(from: folderID)
            toMake.append(key)
        }
        return toMake
    }

    /// Takes what making `key` from the folder `folderID` names gave: its pixels wait for an upload, or
    /// its failure stays with its error. Returns false and keeps nothing for a texture no longer loading
    /// from that folder: `want` dropped it meanwhile. Pixels it refuses go to `handBack`.
    public mutating func made(_ key: TextureKey, from folderID: FolderID, _ result: Result<Pixels, TackError>) -> Bool {
        guard case .loading(let source) = states[key], source == folderID else {
            if case .success(let pixels) = result {
                handBack(pixels)
            }
            return false
        }
        switch result {
        case .success(let pixels):
            states[key] = .made
            uploads.append((key, pixels))
        case .failure(let error):
            states[key] = .failed(error)
            failures.append((key, error))
        }
        return true
    }

    /// Takes up to `limit` of the waiting pixels, oldest first, to upload; `ready` records each texture.
    public mutating func takeUploads(limit: Int) -> [(key: TextureKey, pixels: Pixels)] {
        var taken = 0
        return takeUploads { _ in
            taken += 1
            return taken <= limit
        }
    }

    /// Takes the waiting pixels, oldest first, while `fits` takes each; `ready` records each texture.
    public mutating func takeUploads(while fits: (Pixels) -> Bool) -> [(key: TextureKey, pixels: Pixels)] {
        let batch = Array(uploads.prefix { fits($0.pixels) })
        uploads.removeFirst(batch.count)
        return batch
    }

    /// Drops every texture, for a closed window: pixels waiting for a frame go to `handBack`, and pixels
    /// a read still running gives later are refused.
    public mutating func close() {
        states = [:]
        uploads.forEach { handBack($0.pixels) }
        uploads = []
        failures = []
    }

    public mutating func ready(_ key: TextureKey, _ texture: Texture) {
        states[key] = .ready(texture)
    }

    /// Fails `key`'s texture with `error`, for a frame the GPU did not finish: the texture holds no image.
    /// A texture the board no longer names is left out. Returns whether it failed `key`.
    public mutating func uploadFailed(_ key: TextureKey, _ error: TackError) -> Bool {
        guard case .ready = states[key] else { return false }
        states[key] = .failed(error)
        failures.append((key, error))
        return true
    }
}
