import Foundation
import TackCore
import TackViewer
import Metal
import Synchronization

/// One board window's textures. Pixels are made off the main thread, a few at a time across all
/// windows; a frame copies them into GPU-private textures and builds their mipmaps. Every panel has
/// its image's thumbnail, 256 pixels on its longest side, and its label while the board names them:
/// `TextureLedger` keeps what each is waiting for. A thumbnail's read holds one of the window's read
/// slots until its pixels are gone. A panel whose size on screen needs more holds one larger level of
/// its image, 512, 1024 or full, from a pool every window shares under one cap. One that shows a part of
/// its image holds a level of that part alone.
@MainActor
final class TextureStore {
    typealias State = TextureLedger<MadePixels, any MTLTexture>.State
    typealias Details = DetailPool<FileID, StagedPixels, any MTLTexture>
    typealias Reads = ReadSlots<ImageRef>

    /// The threads decoding images and rasterising labels.
    static let decodeThreads = 4

    /// Decoding and rasterising for every window share these threads. Thumbnails and labels go
    /// ahead of larger levels.
    private static let pixelQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "tack.pixels"
        queue.maxConcurrentOperationCount = decodeThreads
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// The levels above thumbnail resolution of every window, under one cap that follows the window
    /// that can need the most: see `setDrawableSize`.
    private static var details = Details(capacity: 0) { size in
        // The pool is used on the main thread only: every TextureStore method runs there.
        MainActor.assumeIsolated { detailBytes(size) }
    }
    /// The full levels each open window can need at once, from its drawable's size.
    private static var windowLevels: [Details.Owner: Int] = [:]
    /// Each open window's `onChange`, called when the cap rises or room it was refused comes back.
    private static var windowChanges: [Details.Owner: () -> Void] = [:]

    /// The thumbnails a window reads ahead of its uploads at most: about 31 uploads a frame at rest, a
    /// slot coming back within two frames. Their staging pixels are at most 64 x 262,144 bytes, 16.8 MB,
    /// for each open window. A window that stops drawing keeps its slots until it draws again or closes.
    static let readsPerWindow = 64
    private var reads = Reads(capacity: readsPerWindow)

    // Lazy, to give the ledger's pixels back to this store; the ledger lives and dies with it.
    private lazy var ledger = TextureLedger<MadePixels, any MTLTexture> { [unowned self] made in
        // The ledger runs on the main thread: every TextureStore method does.
        MainActor.assumeIsolated { giveBack(made) }
    }
    /// Set by `close`, after which the store loads nothing.
    private var isClosed = false
    /// Labels being made, which a new folder or closing the window cancels.
    private var operations: [Operation] = []
    /// Whether the thumbnail reads started from this folder still want their pixels; a new folder or
    /// closing the window turns it off, and a read not yet started then reads nothing.
    private var readsWanted = DecodeFlag()
    /// The size of each image the board last laid out shows, for the reads waiting for a slot.
    private var imageSizes: [ImageRef: PixelSize] = [:]
    /// The folder the board was last read from.
    private var folderID: FileID?
    private var folder: BoardFolder?
    private let owner: Details.Owner
    /// Whether each larger level asked for and not yet decoded is still wanted.
    private var detailFlags: [Details.Key: DecodeFlag] = [:]
    /// Called when pixels are made, an image fails to load, the cap rises, or room for a larger level
    /// this window was refused comes back.
    private let onChange: () -> Void
    /// Bench mode: called with each thumbnail and label whose pixels are made and still wanted, and
    /// where a thumbnail's pixels came from; nil for a label.
    var onMade: ((TextureKey, ThumbnailSource?) -> Void)?

    /// This window's thumbnail reads that did not get a slot when they asked, since it opened.
    var readsWaited: Int {
        reads.waited
    }

    /// The read slots this window's thumbnails hold now: reads running, and pixels not yet uploaded or
    /// in a frame not yet completed.
    var readSlotsHeld: Int {
        reads.held
    }

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        owner = Self.details.open()
        Self.windowChanges[owner] = onChange
    }

    /// Takes the size of this window's drawable, `width` x `height` device pixels. The cap on every
    /// window's larger levels is the full levels the window that can need the most can need at once;
    /// when it rises, every window draws again, so one that settled for a lower level asks again.
    func setDrawableSize(width: Int, height: Int) {
        let levels = DetailCap.levels(windowWidth: width, height: height)
        guard Self.windowLevels[owner] != levels else { return }
        Self.windowLevels[owner] = levels
        Self.updateCapacity()
    }

    private static func updateCapacity() {
        let before = details.capacity
        details.setCapacity(fullLevels: windowLevels.values.max() ?? 0)
        if details.capacity > before {
            windowChanges.values.forEach { $0() }
        }
    }

    func texture(_ key: TextureKey) -> State? {
        ledger.state(of: key)
    }

    /// What there is to draw as the label of `placement`, as the ledger has it.
    func label(of placement: BoardLayout.Placement) -> (texture: any MTLTexture, scale: Double, isItsOwn: Bool)? {
        ledger.label(of: placement)
    }

    /// The highest level that `source` is held at by itself, if any: of a whole image one above its thumbnail.
    func detail(_ source: PictureSource) -> (level: ImageLevel, texture: any MTLTexture)? {
        Self.details.best(owner: owner, image: source.image, crop: source.crop)
    }

    var hasPendingUploads: Bool {
        ledger.hasPendingUploads || Self.details.hasStaged(owner: owner)
    }

    /// Whether the last `need` left a level waiting for the bytes of released textures, which come
    /// back as frames complete.
    private(set) var waitsForRoom = false

    /// The images of the sheet shown that failed to load, thumbnails first, one error each, in the order they failed.
    var failures: [TackError] {
        // The pool still knows the levels that failed on the sheets shown before.
        windowFailures(
            thumbnails: ledger.failures, levels: Self.details.failures(owner: owner).filter { imageSizes[$0.image] != nil })
    }

    /// Starts making the thumbnails and labels `placements` show that are not loaded or loading, in
    /// the order given, from `snapshot`'s folder, and drops the ones no placement shows any more. A
    /// thumbnail starts once its read has a slot; until then it waits, and is withdrawn when no
    /// placement shows it. From another folder at the board's path, the old folder's reads and
    /// labels not yet started are stopped, and the images that failed and the textures still being made
    /// are made again there; pixels already made, and textures uploaded, stay. After `close` it loads
    /// nothing: a board reading queued before the window closed can still arrive.
    func load(_ placements: [BoardLayout.Placement], from snapshot: BoardSnapshot) {
        guard !isClosed else { return }
        if snapshot.folderID != folderID {
            // `want` makes again every texture the old folder was still making, so none of them is
            // still wanted from there. One already running finishes, and `made` drops what it gives.
            operations.forEach { $0.cancel() }
            operations = []
            readsWanted.set(false)
            readsWanted = DecodeFlag()
            folderID = snapshot.folderID
        }
        folder = snapshot.folder
        operations.removeAll(where: \.isFinished)
        let device = GPU.shared.device
        let folderID = snapshot.folderID
        imageSizes = Dictionary(placements.map { ($0.panel.image, $0.panel.size) }) { first, _ in first }
        let toMake = ledger.want(placements, from: folderID)
        // A read stays, waiting in its place or running, while its texture is still loading from this
        // folder and not asked for again; one asked for again, from another folder or after the board
        // stopped showing it, is read again in the board's order, and the old read is not wanted.
        let asked = Set(toMake.compactMap { if case .image(let ref) = $0 { ref } else { nil } })
        reads.withdraw { ref in
            guard !asked.contains(ref), case .loading(let source) = ledger.state(of: .image(ref)) else { return false }
            return source == folderID
        }
        for key in toMake {
            switch key {
            case .image(let ref):
                reads.request([ref])
                startGranted()
            case .label(let text, let width, let height):
                let operation = BlockOperation { [weak self] in
                    let pixels = signposter.withIntervalSignpost("label", id: signposter.makeSignpostID(), "\(text, privacy: .public)") {
                        rasterizeLabel(text, width: width, height: height, device: device)
                    }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self?.made(key, from: folderID, .success(MadePixels(pixels: pixels, slot: nil)), source: nil)
                        }
                    }
                }
                operation.queuePriority = .high
                operations.append(operation)
                Self.pixelQueue.addOperation(operation)
            }
        }
        // Pixels `want` dropped gave their slots back.
        startGranted()
    }

    /// Starts `grant`'s read of its thumbnail from the folder the board was last read from; the read
    /// holds its slot until its pixels are gone.
    private func startRead(_ grant: Reads.Grant) {
        let ref = grant.key
        guard let folder, let folderID, let size = imageSizes[ref] else {
            preconditionFailure("a read of \(ref) was granted a slot that the board does not show")
        }
        let wanted = readsWanted
        let device = GPU.shared.device
        let operation = BlockOperation { [weak self] in
            let result: Result<(pixels: StagedPixels, source: ThumbnailSource), TackError>? = if wanted.isWanted {
                Self.readThumbnail(of: ref, size: size, in: folder, device: device)
            } else {
                nil
            }
            DispatchQueue.main.async {
                // A store that is gone took its slots with it.
                MainActor.assumeIsolated { self?.read(grant, gave: result, from: folderID) }
            }
        }
        operation.queuePriority = .high
        Self.pixelQueue.addOperation(operation)
    }

    /// Reads `ref`'s thumbnail, of an image of `size` pixels, from `folder` into staging pixels.
    nonisolated private static func readThumbnail(
        of ref: ImageRef, size: PixelSize, in folder: BoardFolder, device: any MTLDevice
    ) -> Result<(pixels: StagedPixels, source: ThumbnailSource), TackError> {
        let interval = signposter.beginInterval("thumbnail", id: signposter.makeSignpostID(), "\(folder.path(of: ref), privacy: .public)")
        let loaded = loadThumbnail(of: ref, size: size, in: folder) { width, height in
            stagingBuffer(width: width, height: height, format: .color, device: device)
        }
        let source = switch loaded {
        case .success((_, .file)): "file"
        case .success((_, .decoded)): "decoded"
        case .failure: "failed"
        }
        signposter.endInterval("thumbnail", interval, "\(source, privacy: .public)")
        return loaded
    }

    /// Takes what `grant`'s read from the folder `folderID` names gave: nothing when the folder changed
    /// or the window closed before it started. The read's slot goes with its pixels into the ledger,
    /// which keeps or hands them back; a read no longer wanted, or one that gave no pixels, gives it back
    /// here.
    private func read(
        _ grant: Reads.Grant, gave result: Result<(pixels: StagedPixels, source: ThumbnailSource), TackError>?,
        from folderID: FileID
    ) {
        defer { startGranted() }
        // A read withdrawn after its grant may have read a file that has changed since.
        guard reads.finish(grant) else {
            reads.release(grant.slot)
            return
        }
        switch result {
        case .success(let read)?:
            made(.image(grant.key), from: folderID, .success(MadePixels(pixels: read.pixels, slot: grant.slot)), source: read.source)
        case .failure(let error)?:
            made(.image(grant.key), from: folderID, .failure(error), source: nil)
            reads.release(grant.slot)
        case nil:
            // A new folder and closing the window both withdraw every read they turn the flag off for.
            preconditionFailure("a read of \(grant.key) the window still wants read nothing")
        }
    }

    /// Starts the waiting thumbnail reads that a slot is free for.
    private func startGranted() {
        for grant in reads.grant() {
            startRead(grant)
        }
    }

    /// Gives back the slot of pixels the ledger let go of without a frame uploading them.
    private func giveBack(_ made: MadePixels) {
        if let slot = made.slot {
            reads.release(slot)
        }
    }

    /// Asks for the levels above thumbnail resolution that the panels in view need, most wanted first,
    /// from the folder the board was last read from. After `close` it asks for nothing.
    func need(_ needs: [Details.Need]) {
        guard !isClosed else { return }
        guard let folder, let folderID else {
            precondition(needs.isEmpty, "a board is loaded before its panels need more than thumbnails")
            return
        }
        let requests = Self.details.need(needs, owner: owner, from: folderID)
        Self.wakeRefused()
        waitsForRoom = requests.waits
        for key in requests.stop {
            detailFlags[key]?.set(false)
        }
        for key in requests.resume {
            detailFlags[key]?.set(true)
        }
        let device = GPU.shared.device
        let sizes = Dictionary(needs.map { ($0.image, $0.size) }) { first, _ in first }
        for key in requests.start {
            let flag = DecodeFlag()
            detailFlags[key] = flag
            let path = folder.path(of: key.image)
            let size = sizes[key.image]!
            let side = Self.longestSide(key.level, of: key.crop.map { max($0.width, $0.height) } ?? max(size.width, size.height))
            let operation = BlockOperation { [weak self] in
                let decoded: Details.Decoded = if flag.isWanted {
                    signposter.withIntervalSignpost("decode", id: signposter.makeSignpostID(), "\(path, privacy: .public) \(side.map(String.init) ?? "full", privacy: .public)") {
                        switch decodeImage(atPath: path, size: size, crop: key.crop, longestSide: side, device: device) {
                        case .success(let pixels): .pixels(pixels)
                        case .failure(let error): .failed(error)
                        }
                    }
                } else {
                    .skipped
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // The pool takes every decode's report, the closed window's included, to give
                        // its bytes back.
                        _ = TextureStore.details.made(key, from: folderID, decoded)
                        TextureStore.wakeRefused()
                        self?.detailFlags[key] = nil
                        self?.onChange()
                    }
                }
            }
            operation.queuePriority = .normal
            Self.pixelQueue.addOperation(operation)
        }
    }

    /// Stops making pixels and gives back what the window holds, for a closed window: its textures, the
    /// pixels waiting for a frame, the reads waiting for a slot, and the larger levels. Operations not
    /// yet started do nothing; those already running finish, and what they give is not wanted. The
    /// store loads nothing after.
    func close() {
        isClosed = true
        operations.forEach { $0.cancel() }
        operations = []
        readsWanted.set(false)
        reads.withdraw { _ in false }
        ledger.close()
        for key in Self.details.close(owner) {
            detailFlags[key]?.set(false)
        }
        Self.wakeRefused()
        Self.windowLevels[owner] = nil
        Self.windowChanges[owner] = nil
        Self.updateCapacity()
    }

    /// Takes what making `key` gave; `source` says where a thumbnail's pixels came from.
    private func made(
        _ key: TextureKey, from folderID: FileID, _ result: Result<MadePixels, TackError>, source: ThumbnailSource?
    ) {
        // A texture dropped by `load` while its pixels were made is not wanted any more.
        if ledger.made(key, from: folderID, result) {
            if case .success = result {
                onMade?(key, source)
            }
            onChange()
        }
    }

    /// Begins a frame, whose uploads and drawing the pool tracks until `completed`.
    func beginFrame() -> Details.Frame {
        Self.details.beginFrame()
    }

    /// Gives back the staged pixels `frame` copied and the larger levels released while it might draw
    /// them, once every frame begun before it has completed too, whether the GPU finished it or not.
    /// It runs with the frame's window closed too: the pool is every window's.
    static func completed(_ frame: Details.Frame) {
        details.completed(frame)
        wakeRefused()
    }

    /// Gives back `readSlots`, those of the thumbnails a frame uploaded, once it has completed, whether
    /// the GPU finished it or not.
    func uploadsCompleted(readSlots: [Reads.Slot]) {
        readSlots.forEach { reads.release($0) }
        startGranted()
    }

    /// Fails the textures `frame` uploaded, `thumbnails` among them, for a frame the GPU did not finish
    /// for `reason`: they hold no image. Each gets its line in the problem strip.
    func uploadsFailed(_ thumbnails: [TextureKey], in frame: Details.Frame, reason: String) {
        guard let folder else { preconditionFailure("textures were uploaded before a board was shown") }
        var failedAny = false
        for key in thumbnails {
            let texture = switch key {
            case .image(let ref): folder.path(of: ref)
            case .label(let text, _, _): "label \"\(text)\""
            }
            if ledger.uploadFailed(key, .uploadFailed(texture: texture, reason: reason)) {
                failedAny = true
            }
        }
        if Self.details.uploadsFailed(in: frame, { key in .uploadFailed(texture: folder.path(of: key.image), reason: reason) }) {
            failedAny = true
        }
        // Drawing again for a frame that failed nothing would, while the GPU keeps failing, never stop.
        if failedAny {
            onChange()
        }
    }

    /// Draws again in each window refused room for a larger level that now fits, so it asks again.
    private static func wakeRefused() {
        for owner in details.woken() {
            windowChanges[owner]?()
        }
    }

    /// Copies waiting textures to the GPU and builds their mipmaps, thumbnails and labels before larger
    /// levels, while `budget` admits them, in `commandBuffer` ahead of `frame`'s drawing, which then
    /// sees them. The command buffer keeps each staging buffer alive until the GPU has read it. Returns
    /// how many textures it copied, their bytes, the thumbnails and labels among them, and the slots of
    /// the thumbnails' reads, which `uploadsCompleted` gives back.
    func encodeUploads(
        into commandBuffer: any MTLCommandBuffer, budget: inout UploadBudget, frame: Details.Frame
    ) -> (count: Int, bytes: Int, thumbnails: [TextureKey], readSlots: [Reads.Slot]) {
        func fits(_ pixels: StagedPixels) -> Bool {
            budget.admits(bytes: pixels.bytesPerRow * pixels.height)
        }
        let thumbnails = ledger.takeUploads { fits($0.pixels) }
        let levels = Self.details.takeUploads(owner: owner, while: fits)
        guard !thumbnails.isEmpty || !levels.isEmpty else { return (0, 0, [], []) }
        let interval = signposter.beginInterval("upload", id: signposter.makeSignpostID(), "\(thumbnails.count + levels.count) textures")
        defer { signposter.endInterval("upload", interval) }
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { preconditionFailure("Metal made no blit encoder") }
        var bytes = 0
        func upload(_ pixels: StagedPixels) -> any MTLTexture {
            let descriptor = Self.textureDescriptor(width: pixels.width, height: pixels.height, format: pixels.format)
            guard let texture = GPU.shared.device.makeTexture(descriptor: descriptor) else {
                preconditionFailure("Metal could not allocate a \(pixels.width) x \(pixels.height) texture")
            }
            blit.copy(
                from: pixels.buffer, sourceOffset: 0, sourceBytesPerRow: pixels.bytesPerRow, sourceBytesPerImage: 0,
                sourceSize: MTLSize(width: pixels.width, height: pixels.height, depth: 1),
                to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            if texture.mipmapLevelCount > 1 {
                blit.generateMipmaps(for: texture)
            }
            bytes += pixels.bytesPerRow * pixels.height
            return texture
        }
        for (key, made) in thumbnails {
            ledger.ready(key, upload(made.pixels))
        }
        for (key, pixels) in levels {
            Self.details.uploaded(key, upload(pixels), in: frame)
        }
        blit.endEncoding()
        return (thumbnails.count + levels.count, bytes, thumbnails.map(\.key), thumbnails.compactMap(\.pixels.slot))
    }

    /// A GPU-private, mipmapped texture for `width` x `height` pixels of `format`.
    private static func textureDescriptor(width: Int, height: Int, format: StagedFormat) -> MTLTextureDescriptor {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format.pixelFormat, width: width, height: height, mipmapped: true)
        descriptor.storageMode = .private
        descriptor.usage = .shaderRead
        return descriptor
    }

    /// What a level of `size` pixels costs: its texture, as Metal sizes it, and its staged pixels.
    private static func detailBytes(_ size: PixelSize) -> DetailBytes {
        let descriptor = textureDescriptor(width: size.width, height: size.height, format: .color)
        let texture = GPU.shared.device.heapTextureSizeAndAlign(descriptor: descriptor).size
        return DetailBytes(texture: texture, staging: size.width * size.height * 4)
    }

    /// The longest side to decode `level` at, of pixels whose longest side is `longest`; nil for all of them.
    private static func longestSide(_ level: ImageLevel, of longest: Int) -> Int? {
        level == .full ? nil : level.longestSide(ofImage: longest)
    }
}

/// A thumbnail's or label's pixels, waiting for a frame to upload them, with the slot a thumbnail's
/// read holds until they are gone; a label holds none.
struct MadePixels {
    let pixels: StagedPixels
    let slot: TextureStore.Reads.Slot?
}

/// Whether a decode of a larger level is still wanted when its thread starts it. The main thread
/// stops and resumes it; the decode reads it once, before decoding.
private final class DecodeFlag: Sendable {
    private let wanted = Mutex(true)

    var isWanted: Bool {
        wanted.withLock { $0 }
    }

    func set(_ value: Bool) {
        wanted.withLock { $0 = value }
    }
}
