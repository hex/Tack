import TackCore

/// What a texture in the detail pool costs: its bytes on the GPU with every mipmap, and the
/// bytes of its decoded pixels while they wait to be copied there.
public struct DetailBytes: Hashable, Sendable {
    public let texture: Int
    public let staging: Int

    public init(texture: Int, staging: Int) {
        self.texture = texture
        self.staging = staging
    }
}

/// A level of a picture. The size verifies the original, and the crop determines the texture size.
public struct DetailNeed: Sendable {
    public let image: ImageRef
    public let size: PixelSize
    public let level: ImageLevel
    public let crop: PictureTransform.Crop?

    var nativeSize: PixelSize {
        crop.map { PixelSize(width: $0.width, height: $0.height)! } ?? size
    }

    public init(image: ImageRef, size: PixelSize, level: ImageLevel) {
        self.init(image: image, size: size, level: level, crop: nil)
    }

    public init(image: ImageRef, size: PixelSize, level: ImageLevel, crop: PictureTransform.Crop?) {
        precondition(level > .thumbnail || crop != nil, "the window's ledger holds the full-image thumbnail")
        self.image = image
        if let crop {
            precondition(crop.x >= 0 && crop.y >= 0 && crop.width > 0 && crop.height > 0
                         && crop.width <= size.width - crop.x && crop.height <= size.height - crop.y)
        }
        self.size = size
        self.level = level
        self.crop = crop
    }
}

/// One cap on texture bytes for every window. A crop needs isolated pixels even at thumbnail resolution.
public struct DetailPool<Source: Hashable, Pixels, Texture> {
    public struct Owner: Hashable, Sendable {
        fileprivate let number: Int
    }

    public struct Key: Hashable, Sendable {
        public let owner: Owner
        public let image: ImageRef
        public let level: ImageLevel
        public let crop: PictureTransform.Crop?

        public init(owner: Owner, image: ImageRef, level: ImageLevel) {
            self.init(owner: owner, image: image, level: level, crop: nil)
        }

        public init(owner: Owner, image: ImageRef, level: ImageLevel, crop: PictureTransform.Crop?) {
            self.owner = owner
            self.image = image
            self.level = level
            self.crop = crop
        }
    }

    public typealias Need = DetailNeed

    /// A command buffer that draws a frame, in the order frames are begun.
    public struct Frame: Hashable, Sendable {
        fileprivate let number: Int
    }

    public enum Decoded {
        case pixels(Pixels)
        case failed(TackError)
        /// The decode found its level no longer needed when it started, and did nothing.
        case skipped
    }

    public struct Requests: Equatable {
        /// Decodes to start.
        public var start: [Key] = []
        /// Decodes not yet started that should do nothing when they start.
        public var stop: [Key] = []
        /// Decodes stopped earlier that should run after all.
        public var resume: [Key] = []
        /// A need waits for the bytes of released textures, which come back as frames complete: ask
        /// again after the next completes.
        public var waits = false

        public init() {}
    }

    private enum State {
        case requested
        case staged(Pixels)
        /// Uploaded; its staged pixels are held until `stagingUntil` completes, when one is named.
        case ready(Texture, stagingUntil: Frame?)
        /// Not asked for again while its owner reads from `source`.
        case failed(TackError, from: Source)
    }

    private struct Entry {
        var state: State
        let bytes: DetailBytes
        /// Needed by its owner's last `need`.
        var wanted = true
        /// The `need` that last needed it.
        var lastNeeded: Int

        var charge: Int {
            switch state {
            case .requested, .staged, .ready(_, stagingUntil: .some): bytes.texture + bytes.staging
            case .ready(_, stagingUntil: nil): bytes.texture
            case .failed: 0
            }
        }
    }

    /// The most bytes the pool holds at once.
    public private(set) var capacity: Int
    /// The bytes held now: decodes asked for, pixels staged, textures, the staged pixels a frame not
    /// yet completed may still copy from, and the textures released while such a frame may draw them.
    public private(set) var charged = 0
    private var entries: [Key: Entry] = [:]

    /// An owner's image.
    private struct OwnedImage: Hashable {
        let owner: Owner
        let image: ImageRef
        let crop: PictureTransform.Crop?
    }

    /// The highest level of an owner's image held as a texture.
    private struct Highest {
        let level: ImageLevel
        let texture: Texture
    }

    /// What `best` answers for each owner's image held as a texture, kept in step with `entries` by
    /// `set`.
    private var highest: [OwnedImage: Highest] = [:]
    /// The folder each owner last read from.
    private var sources: [Owner: Source] = [:]
    /// The owners whose last `need` was refused room for a level, with what it was refused.
    private var refused: [Owner: Refusal] = [:]
    /// Failed levels, in the order they failed.
    private var failed: [Key] = []
    /// Textures released, held until every frame begun up to `after` completes.
    private var releases: [(after: Int, bytes: Int)] = []
    private var needs = 0
    /// Staged pixels, oldest first.
    private var staged: [Key] = []
    private var owners = 0
    private var framesBegun = 0
    /// Frames begun and not yet completed.
    private var running: Set<Int> = []

    /// What a level's texture and staged pixels cost, from its size in pixels.
    private let bytes: (PixelSize) -> DetailBytes

    public init(capacity: Int, bytes: @escaping (PixelSize) -> DetailBytes) {
        self.capacity = capacity
        self.bytes = bytes
    }

    /// Sets the cap to `count` full levels of `DetailCap.image`, each charged with its staged pixels:
    /// the levels the largest window open can need at once. Over a lowered cap, the textures no window
    /// needs go, least recently needed first; those a window needs stay until it no longer needs them.
    public mutating func setCapacity(fullLevels count: Int) {
        let level = bytes(DetailCap.image)
        capacity = count * (level.texture + level.staging)
        releaseUnneeded(toFit: 0)
    }

    public mutating func open() -> Owner {
        owners += 1
        return Owner(number: owners)
    }

    /// Takes the levels `owner`'s panels need now, read from `source`, most wanted first, and no
    /// others. Every level of a needed image held or asked for stays. A need above them is asked for
    /// when its bytes fit the cap; if they fit only once textures no window needs go, those go, least
    /// recently needed first, and the need waits for their bytes, with every need after it; if they fit
    /// only once decodes no window wants any more report, the need waits for those, with every need
    /// after it; if they do not fit at all, a lower level above what is held is asked for instead, or
    /// none. `woken` names the window once a level refused fits, or once the decodes a level waits for
    /// are wanted again.
    public mutating func need(_ needs: [Need], owner: Owner, from source: Source) -> Requests {
        self.needs += 1
        refused[owner] = nil
        if sources[owner] != source {
            sources[owner] = source
            for key in failed where key.owner == owner {
                set(key, nil)
            }
        }
        let owned = entries.filter { $0.key.owner == owner }
        for key in owned.keys {
            entries[key]?.wanted = false
        }
        var uncovered: [Need] = []
        for need in needs {
            let keys = keys(owner: owner, image: need.image, crop: need.crop)
            for key in keys {
                entries[key]?.wanted = true
                entries[key]?.lastNeeded = self.needs
            }
            let hasFailed = keys.contains { key in
                if case .failed = entries[key]?.state { true } else { false }
            }
            if !hasFailed, !keys.contains(where: { $0.level >= need.level }) {
                uncovered.append(need)
            }
        }
        var requests = Requests()
        for (key, before) in owned {
            guard let now = entries[key] else { continue }
            switch now.state {
            case .requested where before.wanted != now.wanted:
                if now.wanted {
                    requests.resume.append(key)
                } else {
                    requests.stop.append(key)
                }
            case .staged where !now.wanted:
                set(key, nil)
                staged.removeAll { $0 == key }
            case .requested, .staged, .ready, .failed:
                break
            }
        }
        // Over a cap lowered while they were needed.
        releaseUnneeded(toFit: 0)
        placing: for need in uncovered {
            let held = keys(owner: owner, image: need.image, crop: need.crop).map(\.level).max()
            for level in ImageLevel.allCases.reversed() where level <= need.level {
                if let held, level <= held { break }
                if level == .thumbnail && need.crop == nil { break }
                let key = Key(owner: owner, image: need.image, level: level, crop: need.crop)
                let entry = Entry(state: .requested, bytes: bytes(level.size(ofImage: need.nativeSize)), lastNeeded: self.needs)
                switch makeRoom(for: entry.charge) {
                case .now:
                    set(key, entry)
                    requests.start.append(key)
                    continue placing
                case .later:
                    requests.waits = true
                    break placing
                case .afterDecodes:
                    refused[owner, default: Refusal(smallest: entry.charge)].refuse(entry.charge, awaitingDecodes: true)
                    break placing
                case .never:
                    refused[owner, default: Refusal(smallest: entry.charge)].refuse(entry.charge, awaitingDecodes: false)
                    continue
                }
            }
        }
        return requests
    }

    /// The levels a `need` was refused room for.
    private struct Refusal {
        /// The bytes of the smallest.
        var smallest: Int
        /// The bytes of the one that waits for decodes no window wants any more, if one does.
        var awaitingDecodes: Int?

        mutating func refuse(_ bytes: Int, awaitingDecodes waits: Bool) {
            smallest = min(smallest, bytes)
            if waits {
                awaitingDecodes = bytes
            }
        }
    }

    private enum Room {
        case now
        /// Once the frames that may draw released textures complete.
        case later
        /// Once decodes no window wants any more report; `woken` then names the owner.
        case afterDecodes
        case never
    }

    /// Releases textures no window needs, least recently needed first, until `bytes` more fit the cap
    /// once released textures and the staged pixels of running frames come back; none when they would
    /// not fit even then.
    private mutating func makeRoom(for bytes: Int) -> Room {
        if charged + bytes <= capacity {
            return .now
        }
        guard bytes <= freeable else {
            return bytes <= freeable + abandoned ? .afterDecodes : .never
        }
        releaseUnneeded(toFit: bytes)
        return charged + bytes <= capacity ? .now : .later
    }

    /// The bytes free once textures no window needs go and released textures and the staged pixels
    /// of running frames come back.
    private var freeable: Int {
        capacity - charged + returning + wantedStaging + unneeded.reduce(0) { $0 + $1.value.charge }
    }

    /// The bytes of decodes no window wants any more, which come back when they report.
    private var abandoned: Int {
        entries.values.reduce(0) { sum, entry in
            if case .requested = entry.state, !entry.wanted { sum + entry.charge } else { sum }
        }
    }

    /// Releases textures no window needs, least recently needed first, until `bytes` more fit the cap
    /// once released textures and the staged pixels of running frames come back, or none is left.
    private mutating func releaseUnneeded(toFit bytes: Int) {
        guard charged + bytes > capacity else { return }
        // Released here, an unneeded texture's staged pixels come back through `returning`.
        let wantedStaging = wantedStaging
        for (key, _) in unneeded where charged - returning - wantedStaging + bytes > capacity {
            release(key)
        }
    }

    /// The textures no window needs, least recently needed first.
    private var unneeded: [(key: Key, value: Entry)] {
        entries.filter { _, entry in
            if case .ready = entry.state { !entry.wanted } else { false }
        }.sorted { $0.value.lastNeeded < $1.value.lastNeeded }
    }

    /// The staged pixels of needed textures that a running frame may still copy from.
    private var wantedStaging: Int {
        entries.values.reduce(0) { sum, entry in
            if case .ready(_, stagingUntil: .some) = entry.state, entry.wanted { sum + entry.bytes.staging } else { sum }
        }
    }

    /// Drops `key`'s texture. Its bytes stay charged until every frame begun so far completes.
    private mutating func release(_ key: Key) {
        guard let entry = entries[key] else { preconditionFailure("\(key) is not held") }
        set(key, nil)
        if framesBegun > completedThrough {
            releases.append((framesBegun, entry.charge))
            charged += entry.charge
        }
    }

    /// Takes what decoding `key` from `source` gave. Pixels are good from any folder: a stored image's
    /// name is the digest of its bytes. A failure from a folder its owner no longer reads from is
    /// dropped, and so is a decode that skipped; a level needed again after that is asked for again.
    /// Returns false, keeping nothing, for those, for pixels no longer wanted, and for pixels of a level
    /// below one of its image already staged or uploaded, which would only sit beside it.
    public mutating func made(_ key: Key, from source: Source, _ decoded: Decoded) -> Bool {
        guard let entry = entries[key], case .requested = entry.state else { return false }
        switch decoded {
        case .pixels where !entry.wanted || holdsHigherLevel(than: key):
            set(key, nil)
            return false
        case .pixels(let pixels):
            setState(key, .staged(pixels))
            staged.append(key)
            return true
        case .failed(let error) where source == sources[key.owner]:
            setState(key, .failed(error, from: source))
            return true
        case .failed, .skipped:
            set(key, nil)
            return false
        }
    }

    public mutating func beginFrame() -> Frame {
        framesBegun += 1
        running.insert(framesBegun)
        return Frame(number: framesBegun)
    }

    public func hasStaged(owner: Owner) -> Bool {
        staged.contains { $0.owner == owner }
    }

    /// Takes `owner`'s staged pixels, oldest first, while `fits` takes each.
    public mutating func takeUploads(owner: Owner, while fits: (Pixels) -> Bool) -> [(key: Key, pixels: Pixels)] {
        var taken: [(key: Key, pixels: Pixels)] = []
        for key in staged where key.owner == owner {
            guard case .staged(let pixels) = entries[key]?.state, fits(pixels) else { break }
            taken.append((key, pixels))
        }
        let keys = Set(taken.map(\.key))
        staged.removeAll { keys.contains($0) }
        return taken
    }

    /// Records the texture `frame` uploads for `key`, which replaces the lower levels of its image held.
    public mutating func uploaded(_ key: Key, _ texture: Texture, in frame: Frame) {
        guard case .staged = entries[key]?.state else {
            preconditionFailure("\(key) was uploaded without staged pixels")
        }
        setState(key, .ready(texture, stagingUntil: frame))
        for lower in keys(owner: key.owner, image: key.image, crop: key.crop) where lower.level < key.level {
            if case .ready = entries[lower]?.state {
                release(lower)
            }
        }
    }

    /// Gives back what frames up to `frame` held, once every frame begun before it has completed too.
    public mutating func completed(_ frame: Frame) {
        running.remove(frame.number)
        let done = completedThrough
        for release in releases where release.after <= done {
            charged -= release.bytes
        }
        releases.removeAll { $0.after <= done }
        for (key, entry) in entries {
            if case .ready(let texture, .some(let until)) = entry.state, until.number <= done {
                setState(key, .ready(texture, stagingUntil: nil))
            }
        }
    }

    /// Fails each level `frame` uploaded with `error(level)`, for a frame the GPU did not finish: its
    /// texture holds no image. Call it before `completed(frame)`. Its bytes stay charged until every
    /// frame begun so far completes, as a released texture's do; the lower levels it replaced stay
    /// released. Returns whether `frame` uploaded any level.
    public mutating func uploadsFailed(in frame: Frame, _ error: (Key) -> TackError) -> Bool {
        var failedAny = false
        for (key, entry) in entries {
            guard case .ready(_, stagingUntil: frame) = entry.state, let source = sources[key.owner] else { continue }
            release(key)
            set(key, Entry(state: .failed(error(key), from: source), bytes: entry.bytes, wanted: entry.wanted, lastNeeded: entry.lastNeeded))
            failedAny = true
        }
        return failedAny
    }

    /// Lets go of everything `owner` holds, for a closed window. Returns the decodes to stop; those
    /// already running give their bytes back when they report, and textures when every frame begun so
    /// far completes.
    public mutating func close(_ owner: Owner) -> [Key] {
        sources[owner] = nil
        refused[owner] = nil
        var stop: [Key] = []
        for (key, entry) in entries where key.owner == owner {
            switch entry.state {
            case .requested:
                if entry.wanted {
                    stop.append(key)
                }
                entries[key]?.wanted = false
            case .staged:
                set(key, nil)
                staged.removeAll { $0 == key }
            case .ready:
                release(key)
            case .failed:
                set(key, nil)
            }
        }
        return stop
    }

    /// The windows refused room for a level by their last `need` that would place a level now: one it
    /// was refused fits once textures no window needs go and released bytes come back, or the decodes
    /// a level waits for are wanted again, so it takes a lower one. Each is reported once.
    public mutating func woken() -> [Owner] {
        guard !refused.isEmpty else { return [] }
        let room = freeable
        let comingBack = abandoned
        let woken = refused.filter { _, refusal in
            refusal.smallest <= room || refusal.awaitingDecodes.map { $0 > room + comingBack } ?? false
        }.keys.sorted { $0.number < $1.number }
        for owner in woken {
            refused[owner] = nil
        }
        return woken
    }

    /// The images whose levels failed to load for `owner`, each once with the error of its first level
    /// to fail, in the order they failed.
    public func failures(owner: Owner) -> [(image: ImageRef, error: TackError)] {
        var listed: Set<ImageRef> = []
        return failed.filter { $0.owner == owner && listed.insert($0.image).inserted }.map { key in
            guard case .failed(let error, _) = entries[key]?.state else { preconditionFailure("\(key) is listed as failed") }
            return (key.image, error)
        }
    }

    /// The highest level of `image` that `owner` holds as a texture.
    public func best(owner: Owner, image: ImageRef) -> (level: ImageLevel, texture: Texture)? {
        best(owner: owner, image: image, crop: nil)
    }

    public func best(owner: Owner, image: ImageRef, crop: PictureTransform.Crop?) -> (level: ImageLevel, texture: Texture)? {
        highest[OwnedImage(owner: owner, image: image, crop: crop)].map { ($0.level, $0.texture) }
    }

    /// The bytes of released textures, which come back as frames complete.
    private var returning: Int {
        releases.reduce(0) { $0 + $1.bytes }
    }

    /// The last frame such that it and every frame begun before it have completed.
    private var completedThrough: Int {
        (running.min() ?? framesBegun + 1) - 1
    }

    /// Whether `key`'s owner holds a level of its image above it, staged or uploaded.
    private func holdsHigherLevel(than key: Key) -> Bool {
        keys(owner: key.owner, image: key.image, crop: key.crop).contains { other in
            guard other.level > key.level, let state = entries[other]?.state else { return false }
            return switch state {
            case .staged, .ready: true
            case .requested, .failed: false
            }
        }
    }

    /// The levels of `image` that `owner` holds or has asked for.
    private func keys(owner: Owner, image: ImageRef, crop: PictureTransform.Crop?) -> [Key] {
        ImageLevel.allCases.compactMap { level in
            let key = Key(owner: owner, image: image, level: level, crop: crop)
            return entries[key] == nil ? nil : key
        }
    }

    /// Replaces `key`'s entry, keeping `charged` the sum of every entry's charge and the releases', and
    /// `highest` the highest level of its image its owner holds as a texture.
    private mutating func set(_ key: Key, _ entry: Entry?) {
        charged -= entries[key]?.charge ?? 0
        if case .failed = entries[key]?.state {
            failed.removeAll { $0 == key }
        }
        entries[key] = entry
        let owned = OwnedImage(owner: key.owner, image: key.image, crop: key.crop)
        highest[owned] = nil
        for level in ImageLevel.allCases.reversed() {
            if case .ready(let texture, _) = entries[Key(owner: key.owner, image: key.image, level: level, crop: key.crop)]?.state {
                highest[owned] = Highest(level: level, texture: texture)
                break
            }
        }
        charged += entry?.charge ?? 0
        if case .failed = entry?.state {
            failed.append(key)
        }
    }

    private mutating func setState(_ key: Key, _ state: State) {
        guard var entry = entries[key] else { preconditionFailure("\(key) has no entry") }
        entry.state = state
        set(key, entry)
    }
}

extension DetailPool.Decoded: Sendable where Pixels: Sendable {}

/// The failures a window lists, one per image: its thumbnails' and labels' first, in the order they
/// failed, then each image whose larger level failed and whose thumbnail did not.
public func windowFailures(
    thumbnails: [(key: TextureKey, error: TackError)], levels: [(image: ImageRef, error: TackError)]
) -> [TackError] {
    let failedThumbnails = Set(thumbnails.compactMap { failure -> ImageRef? in
        if case .image(let image) = failure.key { image } else { nil }
    })
    return thumbnails.map(\.error) + levels.filter { !failedThumbnails.contains($0.image) }.map(\.error)
}
