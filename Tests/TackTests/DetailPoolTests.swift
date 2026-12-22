import Darwin
import TackCore
import TackViewer
import Testing

/// Pixels and textures are names here: the pool only keeps them. Sources are folder numbers.
private typealias Pool = DetailPool<Int, String, String>

private func image(_ letter: Character) -> ImageRef {
    ImageRef(digest: ImageDigest(rawValue: String(repeating: letter, count: 64))!, fileExtension: "png")!
}

private let a = image("a")
private let b = image("b")
private let c = image("c")
private let square = PixelSize(width: 2048, height: 2048)!

/// Small numbers to work by hand: a 1024 x 1024 level costs 256 for its texture and 128 for its
/// staged pixels, 384 in all; a 512 x 512 one 64 and 32, 96 in all.
private func bytes(_ size: PixelSize) -> DetailBytes {
    DetailBytes(texture: size.width * size.height / 4096, staging: size.width * size.height / 8192)
}

private func need(_ image: ImageRef, _ level: ImageLevel) -> Pool.Need {
    Pool.Need(image: image, size: square, level: level)
}

/// Decodes and uploads `key` in a frame of its own, which then completes.
private func load(_ key: Pool.Key, into pool: inout Pool, from source: Int = 1) {
    let taken = pool.made(key, from: source, .pixels("\(key.level)"))
    #expect(taken)
    let frame = pool.beginFrame()
    let uploads = pool.takeUploads(owner: key.owner) { _ in true }
    #expect(uploads.map(\.key) == [key])
    pool.uploaded(key, "texture \(key.level)", in: frame)
    pool.completed(frame)
}

@Test("A level is asked for once and charged from the moment it is asked for; its staged pixels are charged until the frame that uploads them completes; a held level at or above a need is not asked for again")
func levelChargedFromRequestToUpload() {
    var pool = Pool(capacity: 1000, bytes: bytes)
    let window = pool.open()
    let requests = pool.need([need(a, .large)], owner: window, from: 1)
    let key = Pool.Key(owner: window, image: a, level: .large)
    #expect(requests.start == [key])
    #expect(pool.charged == 384)
    // Asked for again while decoding: no second decode.
    let again = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(again.start == [])
    let taken = pool.made(key, from: 1, .pixels("large"))
    #expect(taken)
    #expect(pool.charged == 384)
    #expect(pool.best(owner: window, image: a) == nil)
    let frame = pool.beginFrame()
    let uploads = pool.takeUploads(owner: window) { _ in true }
    #expect(uploads.map(\.pixels) == ["large"])
    pool.uploaded(key, "texture large", in: frame)
    #expect(pool.best(owner: window, image: a)?.level == .large)
    #expect(pool.best(owner: window, image: a)?.texture == "texture large")
    #expect(pool.charged == 384)
    pool.completed(frame)
    #expect(pool.charged == 256)
    // A lower need is met by what is held.
    let lower = pool.need([need(a, .medium)], owner: window, from: 1)
    #expect(lower.start == [])
    #expect(pool.charged == 256)
}

@Test("Past the cap, the texture no window needs that was needed longest ago goes first, whichever window holds it; its bytes come back once the frames begun before it went complete, and the need waits for them rather than take a lower level")
func capReleasesTheLeastRecentlyNeeded() {
    var pool = Pool(capacity: 650, bytes: bytes)
    let first = pool.open()
    let second = pool.open()
    let largeA = Pool.Key(owner: first, image: a, level: .large)
    let largeB = Pool.Key(owner: first, image: b, level: .large)
    let largeC = Pool.Key(owner: second, image: c, level: .large)
    let opening = pool.need([need(a, .large)], owner: first, from: 1)
    #expect(opening.start == [largeA])
    load(largeA, into: &pool)
    let scrolled = pool.need([need(a, .large), need(b, .large)], owner: first, from: 1)
    #expect(scrolled.start == [largeB])
    load(largeB, into: &pool)
    // a then b scroll out of the first window.
    let onlyB = pool.need([need(b, .large)], owner: first, from: 1)
    #expect(onlyB == Pool.Requests())
    let none = pool.need([], owner: first, from: 1)
    #expect(none == Pool.Requests())
    #expect(pool.charged == 512)

    // A frame of the first window may still draw a or b. 512 + 384 for c passes 650: a goes, and its
    // 256 comes back when that frame completes. c at 512 x 512 would fit now (512 + 96), but waits.
    let frame = pool.beginFrame()
    let waiting = pool.need([need(c, .large)], owner: second, from: 1)
    #expect(waiting.start == [] && waiting.waits)
    #expect(pool.best(owner: first, image: a) == nil)
    #expect(pool.best(owner: first, image: b)?.level == .large)
    #expect(pool.charged == 512)
    pool.completed(frame)
    #expect(pool.charged == 256)
    let room = pool.need([need(c, .large)], owner: second, from: 1)
    #expect(room.start == [largeC])
    #expect(pool.charged == 640)
}

@Test("A need that fits once a running frame's staged pixels come back waits for them rather than take a lower level")
func needWaitsForStagedPixelsOfARunningFrame() {
    var pool = Pool(capacity: 650, bytes: bytes)
    let window = pool.open()
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let largeB = Pool.Key(owner: window, image: b, level: .large)
    let opening = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(opening.start == [largeA])
    let taken = pool.made(largeA, from: 1, .pixels("large a"))
    #expect(taken)
    let frame = pool.beginFrame()
    _ = pool.takeUploads(owner: window) { _ in true }
    pool.uploaded(largeA, "texture large a", in: frame)
    // a's 256 and its staged 128 while the frame runs: 384 + 384 for b passes 650, and 256 + 384 fits.
    let waiting = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(waiting.start == [] && waiting.waits)
    #expect(pool.charged == 384)
    pool.completed(frame)
    let room = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(room.start == [largeB] && !room.waits)
    #expect(pool.charged == 640)
}

@Test("When the levels needed pass the cap with nothing else to release, a need gets the largest lower level above what is held that fits, and is not asked for again while nothing larger fits")
func needOverTheCapTakesALowerLevel() {
    var pool = Pool(capacity: 500, bytes: bytes)
    let window = pool.open()
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let mediumB = Pool.Key(owner: window, image: b, level: .medium)
    let opening = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(opening.start == [largeA])
    load(largeA, into: &pool)
    // b at 1024 x 1024: 256 + 384 passes 500, and a is needed. At 512 x 512: 256 + 96.
    let both = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(both.start == [mediumB])
    load(mediumB, into: &pool)
    #expect(pool.charged == 320)
    let again = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(again == Pool.Requests())
    #expect(pool.best(owner: window, image: b)?.level == .medium)
}

@Test("A higher level needed is drawn from the lower one held until the frame that uploads it, which releases the lower one; its bytes come back when that frame completes")
func upgradeKeepsTheLowerLevelUntilUploaded() {
    var pool = Pool(capacity: 1000, bytes: bytes)
    let window = pool.open()
    let mediumA = Pool.Key(owner: window, image: a, level: .medium)
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let opening = pool.need([need(a, .medium)], owner: window, from: 1)
    #expect(opening.start == [mediumA])
    load(mediumA, into: &pool)
    let closer = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(closer.start == [largeA])
    #expect(pool.charged == 448)
    let taken = pool.made(largeA, from: 1, .pixels("large"))
    #expect(taken)
    #expect(pool.best(owner: window, image: a)?.level == .medium)
    let frame = pool.beginFrame()
    _ = pool.takeUploads(owner: window) { _ in true }
    pool.uploaded(largeA, "texture large", in: frame)
    #expect(pool.best(owner: window, image: a)?.level == .large)
    // 256 + 128 staged for large, and 64 for medium, which a frame begun before may draw.
    #expect(pool.charged == 448)
    pool.completed(frame)
    #expect(pool.charged == 256)
    let after = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(after == Pool.Requests())
}

@Test("A level no longer needed while its decode waits is stopped, and its bytes come back when the decode reports; needed again first, it is resumed rather than asked for twice; staged pixels no longer needed go at once")
func unneededDecodesStopAndGiveTheirBytesBack() {
    var pool = Pool(capacity: 1000, bytes: bytes)
    let window = pool.open()
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let largeB = Pool.Key(owner: window, image: b, level: .large)
    let opening = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(opening.start == [largeA, largeB])
    #expect(pool.charged == 768)
    let onlyB = pool.need([need(b, .large)], owner: window, from: 1)
    #expect(onlyB.stop == [largeA] && onlyB.start == [] && onlyB.resume == [])
    #expect(pool.charged == 768)
    let both = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(both.resume == [largeA] && both.start == [] && both.stop == [])
    // The decode had found it stopped before it was resumed.
    let skipped = pool.made(largeA, from: 1, .skipped)
    #expect(!skipped)
    #expect(pool.charged == 384)
    let askedAgain = pool.need([need(a, .large), need(b, .large)], owner: window, from: 1)
    #expect(askedAgain.start == [largeA])

    let madeB = pool.made(largeB, from: 1, .pixels("large b"))
    #expect(madeB)
    let onlyA = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(onlyA == Pool.Requests())
    #expect(pool.charged == 384)
    let uploads = pool.takeUploads(owner: window) { _ in true }
    #expect(uploads.isEmpty)
    // The decode had found a still needed before it was stopped.
    let none = pool.need([], owner: window, from: 1)
    #expect(none.stop == [largeA])
    let late = pool.made(largeA, from: 1, .pixels("large a"))
    #expect(!late)
    #expect(pool.charged == 0)
}

@Test("Pixels made from any folder are taken; a level that failed is listed and not asked for again from the same folder, and is asked for again from another; a failure from a folder the window has left is not listed")
func failuresBelongToTheirFolder() {
    var pool = Pool(capacity: 2000, bytes: bytes)
    let window = pool.open()
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let largeB = Pool.Key(owner: window, image: b, level: .large)
    let largeC = Pool.Key(owner: window, image: c, level: .large)
    let opening = pool.need([need(a, .large)], owner: window, from: 1)
    #expect(opening.start == [largeA])
    // The board is made again in another folder while a decodes.
    let rebuilt = pool.need([need(a, .large), need(b, .large)], owner: window, from: 2)
    #expect(rebuilt.start == [largeB])
    let madeA = pool.made(largeA, from: 1, .pixels("large a"))
    #expect(madeA)
    let missing = TackError.imageNotFound(path: "2/images/b.png")
    let failedB = pool.made(largeB, from: 2, .failed(missing))
    #expect(failedB)
    #expect(pool.failures(owner: window).map(\.image) == [b])
    #expect(pool.failures(owner: window).map(\.error) == [missing])
    #expect(pool.charged == 384)
    let again = pool.need([need(a, .large), need(b, .large)], owner: window, from: 2)
    #expect(again == Pool.Requests())

    let third = pool.need([need(a, .large), need(b, .large), need(c, .large)], owner: window, from: 3)
    #expect(third.start == [largeB, largeC])
    #expect(pool.failures(owner: window).isEmpty)
    let fourth = pool.need([need(a, .large), need(b, .large), need(c, .large)], owner: window, from: 4)
    #expect(fourth == Pool.Requests())
    let lateFailure = pool.made(largeC, from: 3, .failed(.imageNotFound(path: "3/images/c.png")))
    #expect(!lateFailure)
    #expect(pool.failures(owner: window).isEmpty)
    #expect(pool.charged == 768)
    let fifth = pool.need([need(a, .large), need(b, .large), need(c, .large)], owner: window, from: 4)
    #expect(fifth.start == [largeC])
}

@Test("A closed window's decodes waiting to start are stopped, its staged pixels go at once, and its textures and running decodes give their bytes back when their frames complete and the decodes report")
func closedWindowGivesItsBytesBack() {
    var pool = Pool(capacity: 2000, bytes: bytes)
    let window = pool.open()
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let largeB = Pool.Key(owner: window, image: b, level: .large)
    let largeC = Pool.Key(owner: window, image: c, level: .large)
    let opening = pool.need([need(a, .large), need(b, .large), need(c, .large)], owner: window, from: 1)
    #expect(opening.start == [largeA, largeB, largeC])
    load(largeA, into: &pool)
    let madeC = pool.made(largeC, from: 1, .pixels("large c"))
    #expect(madeC)
    let frame = pool.beginFrame()
    #expect(pool.charged == 1024)
    let stopped = pool.close(window)
    #expect(stopped == [largeB])
    #expect(pool.best(owner: window, image: a) == nil)
    // a's 256 until the frame completes, and b's 384 until its decode reports.
    #expect(pool.charged == 640)
    let late = pool.made(largeB, from: 1, .pixels("large b"))
    #expect(!late)
    #expect(pool.charged == 256)
    pool.completed(frame)
    #expect(pool.charged == 0)
}

@Test("The cap is a number of full levels of the densest image, each charged with its staged pixels; lowered, it releases the textures no window needs, least recently needed first, and keeps those a window needs until it no longer needs them")
func capCountsFullLevels() {
    // A 922 x 2054 full level costs 462 for its texture and 231 for its staged pixels, 693 in all.
    let d = image("d")
    var pool = Pool(capacity: 0, bytes: bytes)
    pool.setCapacity(fullLevels: 3)
    #expect(pool.capacity == 2079)
    let window = pool.open()
    func full(_ image: ImageRef) -> Pool.Need { Pool.Need(image: image, size: DetailCap.image, level: .full) }
    func key(_ image: ImageRef) -> Pool.Key { Pool.Key(owner: window, image: image, level: .full) }
    // Three full levels fill the cap; no level of a fourth fits.
    let opening = pool.need([full(a), full(b), full(c), full(d)], owner: window, from: 1)
    #expect(opening.start == [key(a), key(b), key(c)])
    for image in [a, b, c] {
        load(key(image), into: &pool)
    }
    #expect(pool.charged == 1386)
    pool.setCapacity(fullLevels: 4)
    let raised = pool.need([full(a), full(b), full(c), full(d)], owner: window, from: 1)
    #expect(raised.start == [key(d)])
    load(key(d), into: &pool)
    // a, then b, then c leave the view; d stays.
    for needs in [[full(b), full(c), full(d)], [full(c), full(d)], [full(d)]] {
        #expect(pool.need(needs, owner: window, from: 1) == Pool.Requests())
    }
    #expect(pool.charged == 1848)

    // Two levels, 1386: a goes.
    pool.setCapacity(fullLevels: 2)
    #expect(pool.charged == 1386)
    #expect(pool.best(owner: window, image: a) == nil)
    #expect(pool.best(owner: window, image: b)?.level == .full)
    // None: b and c go, and d, still needed, stays until it is not.
    pool.setCapacity(fullLevels: 0)
    #expect(pool.charged == 462)
    #expect(pool.best(owner: window, image: c) == nil)
    #expect(pool.best(owner: window, image: d)?.level == .full)
    #expect(pool.need([], owner: window, from: 1) == Pool.Requests())
    #expect(pool.charged == 0)
    #expect(pool.best(owner: window, image: d) == nil)
}

@Test("A window refused room for a level is woken once that level fits: when a closed window's decode reports, not before, and once")
func roomAClosedWindowGivesBackWakesAWindowRefusedIt() {
    var pool = Pool(capacity: 384, bytes: bytes)
    let first = pool.open()
    let second = pool.open()
    let largeA = Pool.Key(owner: first, image: a, level: .large)
    let largeB = Pool.Key(owner: second, image: b, level: .large)
    #expect(pool.need([need(a, .large)], owner: first, from: 1).start == [largeA])
    // a is needed: b at 1024 x 1024 (384 + 384) and at 512 x 512 (384 + 96) both pass 384.
    #expect(pool.need([need(b, .large)], owner: second, from: 1) == Pool.Requests())
    #expect(pool.woken() == [])
    #expect(pool.close(first) == [largeA])
    // a's 384 are charged until its decode reports.
    #expect(pool.woken() == [])
    let taken = pool.made(largeA, from: 1, .pixels("large a"))
    #expect(!taken)
    #expect(pool.charged == 0)
    #expect(pool.woken() == [second])
    #expect(pool.woken() == [])
    #expect(pool.need([need(b, .large)], owner: second, from: 1).start == [largeB])
}

@Test("While a decode no window wants any more runs, a need that fits once it reports waits for its bytes rather than take a lower level, and is woken when it reports")
func needWaitsForTheBytesOfAnUnwantedDecode() {
    var pool = Pool(capacity: 500, bytes: bytes)
    let first = pool.open()
    let second = pool.open()
    let largeA = Pool.Key(owner: first, image: a, level: .large)
    let largeB = Pool.Key(owner: second, image: b, level: .large)
    #expect(pool.need([need(a, .large)], owner: first, from: 1).start == [largeA])
    #expect(pool.close(first) == [largeA])
    // b at 1024 x 1024: 384 + 384 passes 500, and fits once a's decode gives its 384 back. At
    // 512 x 512 it would fit now (384 + 96), but waits, with no frame to ask again after.
    #expect(pool.need([need(b, .large)], owner: second, from: 1) == Pool.Requests())
    #expect(pool.charged == 384)
    #expect(pool.woken() == [])
    let taken = pool.made(largeA, from: 1, .skipped)
    #expect(!taken)
    #expect(pool.woken() == [second])
    #expect(pool.need([need(b, .large)], owner: second, from: 1).start == [largeB])
    #expect(pool.charged == 384)
}

@Test("An image whose levels all fail is listed once, with the error that came first")
func failedLevelsOfOneImageListOnce() {
    var pool = Pool(capacity: 2000, bytes: bytes)
    let window = pool.open()
    let mediumA = Pool.Key(owner: window, image: a, level: .medium)
    let fullA = Pool.Key(owner: window, image: a, level: .full)
    #expect(pool.need([need(a, .medium)], owner: window, from: 1).start == [mediumA])
    // Zoomed in before the medium decode reports: the full level is asked for beside it.
    #expect(pool.need([need(a, .full)], owner: window, from: 1).start == [fullA])
    let gone = TackError.imageNotFound(path: "1/images/a.png")
    let unreadable = TackError.imageUnreadable(path: "1/images/a.png", errno: EIO)
    let mediumFailed = pool.made(mediumA, from: 1, .failed(gone))
    let fullFailed = pool.made(fullA, from: 1, .failed(unreadable))
    #expect(mediumFailed && fullFailed)
    #expect(pool.failures(owner: window).map(\.image) == [a])
    #expect(pool.failures(owner: window).map(\.error) == [gone])
}

@Test("A window lists one line per image: its thumbnails' and labels' failures first, then each image whose larger level failed and whose thumbnail did not")
func windowFailuresListEachImageOnce() {
    let thumbnailA = TackError.imageNotFound(path: "1/images/a.png")
    let levelA = TackError.imageUnreadable(path: "1/images/a.png", errno: EIO)
    let levelB = TackError.imageNotFound(path: "1/images/b.png")
    #expect(windowFailures(thumbnails: [(.image(a), thumbnailA)], levels: [(a, levelA), (b, levelB)]) == [thumbnailA, levelB])
    #expect(windowFailures(thumbnails: [], levels: [(b, levelB)]) == [levelB])
}

@Test("A lower level whose pixels come after a higher level of its image was staged or uploaded is dropped, and its bytes come back at once")
func lateLowerLevelIsDropped() {
    var pool = Pool(capacity: 1000, bytes: bytes)
    let window = pool.open()
    let mediumA = Pool.Key(owner: window, image: a, level: .medium)
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let mediumB = Pool.Key(owner: window, image: b, level: .medium)
    let largeB = Pool.Key(owner: window, image: b, level: .large)
    #expect(pool.need([need(a, .medium)], owner: window, from: 1).start == [mediumA])
    #expect(pool.need([need(a, .large)], owner: window, from: 1).start == [largeA])
    // The large decode reports first and is uploaded; the medium one reports after.
    load(largeA, into: &pool)
    let lateMediumA = pool.made(mediumA, from: 1, .pixels("medium a"))
    #expect(!lateMediumA)
    #expect(pool.charged == 256)
    #expect(pool.best(owner: window, image: a)?.level == .large)

    #expect(pool.need([need(a, .large), need(b, .medium)], owner: window, from: 1).start == [mediumB])
    #expect(pool.need([need(a, .large), need(b, .large)], owner: window, from: 1).start == [largeB])
    // b's large pixels are staged, not yet uploaded, when its medium ones come.
    let stagedLargeB = pool.made(largeB, from: 1, .pixels("large b"))
    #expect(stagedLargeB)
    let lateMediumB = pool.made(mediumB, from: 1, .pixels("medium b"))
    #expect(!lateMediumB)
    #expect(pool.charged == 640)
    let frame = pool.beginFrame()
    #expect(pool.takeUploads(owner: window) { _ in true }.map(\.key) == [largeB])
    pool.uploaded(largeB, "texture large b", in: frame)
    pool.completed(frame)
    #expect(pool.charged == 512)
}

@Test("Levels uploaded by a frame the GPU did not finish fail with their line and are not asked for again from the same folder; their bytes come back once every frame begun before the failure was known completes, and the lower level they replaced stays released")
func levelsOfAFailedFrameFail() {
    var pool = Pool(capacity: 1000, bytes: bytes)
    let window = pool.open()
    let mediumA = Pool.Key(owner: window, image: a, level: .medium)
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    #expect(pool.need([need(a, .medium)], owner: window, from: 1).start == [mediumA])
    load(mediumA, into: &pool)
    #expect(pool.need([need(a, .large)], owner: window, from: 1).start == [largeA])
    let madeLarge = pool.made(largeA, from: 1, .pixels("large a"))
    #expect(madeLarge)
    let failing = pool.beginFrame()
    #expect(pool.takeUploads(owner: window) { _ in true }.map(\.key) == [largeA])
    pool.uploaded(largeA, "texture large a", in: failing)
    // Begun before the failure is known, this frame may draw the large texture.
    let next = pool.beginFrame()
    let lost = TackError.uploadFailed(texture: "1/images/a.png", reason: "page fault")
    let failedLarge = pool.uploadsFailed(in: failing) { _ in lost }
    #expect(failedLarge)
    #expect(pool.failures(owner: window).map(\.image) == [a])
    #expect(pool.failures(owner: window).map(\.error) == [lost])
    #expect(pool.best(owner: window, image: a) == nil)
    // The medium texture's 64 and the large level's 256 + 128, while frames may draw them.
    #expect(pool.charged == 448)
    pool.completed(failing)
    #expect(pool.charged == 384)
    pool.completed(next)
    #expect(pool.charged == 0)
    let failedAgain = pool.uploadsFailed(in: next) { _ in lost }
    #expect(!failedAgain)
    #expect(pool.need([need(a, .large)], owner: window, from: 1) == Pool.Requests())
    #expect(pool.need([need(a, .large)], owner: window, from: 2).start == [largeA])
}

@Test("A need waiting for the bytes of a decode no window wants is woken when that decode is wanted again, and then takes a lower level")
func needWaitingForADecodeWantedAgainTakesALowerLevel() {
    var pool = Pool(capacity: 500, bytes: bytes)
    let first = pool.open()
    let second = pool.open()
    let largeA = Pool.Key(owner: first, image: a, level: .large)
    let mediumB = Pool.Key(owner: second, image: b, level: .medium)
    #expect(pool.need([need(a, .large)], owner: first, from: 1).start == [largeA])
    #expect(pool.need([], owner: first, from: 1).stop == [largeA])
    // b at 1024 x 1024 fits once a's decode gives its 384 back.
    #expect(pool.need([need(b, .large)], owner: second, from: 1) == Pool.Requests())
    #expect(pool.need([need(a, .large)], owner: first, from: 1).resume == [largeA])
    #expect(pool.woken() == [second])
    // 384 + 96 fit 500.
    #expect(pool.need([need(b, .large)], owner: second, from: 1).start == [mediumB])
    #expect(pool.woken() == [])
}

@Test("A window refused levels is woken once the smallest of them fits, though a level it needs is larger than the cap")
func windowRefusedLevelsWakesWhenTheSmallestFits() {
    var pool = Pool(capacity: 600, bytes: bytes)
    let other = pool.open()
    let window = pool.open()
    let largeC = Pool.Key(owner: other, image: c, level: .large)
    let mediumA = Pool.Key(owner: window, image: a, level: .medium)
    let largeA = Pool.Key(owner: window, image: a, level: .large)
    let mediumB = Pool.Key(owner: window, image: b, level: .medium)
    #expect(pool.need([need(c, .large)], owner: other, from: 1).start == [largeC])
    load(largeC, into: &pool)
    // a at 2048 x 2048 costs 1536, past the cap; a and b at 1024 x 1024 pass 256 + 96 + 384.
    #expect(pool.need([need(a, .full), need(b, .large)], owner: window, from: 1).start == [mediumA, mediumB])
    #expect(pool.woken() == [])
    #expect(pool.close(other) == [])
    #expect(pool.charged == 192)
    #expect(pool.woken() == [window])
    #expect(pool.need([need(a, .full), need(b, .large)], owner: window, from: 1).start == [largeA])
}

@Test("Each window's best level of each image is the highest it holds as a texture, through uploads, an upgrade in flight, two windows holding one image, a failed frame, releases under a lowered cap and to make room, and a closed window")
func bestIsTheHighestLevelHeld() {
    var pool = Pool(capacity: 10_000, bytes: bytes)
    let first = pool.open()
    let second = pool.open()
    func key(_ owner: Pool.Owner, _ image: ImageRef, _ level: ImageLevel) -> Pool.Key {
        Pool.Key(owner: owner, image: image, level: level)
    }
    // The textures the steps so far leave held, by the pool's rules, worked by hand at each step.
    var held: [Pool.Key: String] = [:]
    func check(_ step: String) {
        for owner in [first, second] {
            for image in [a, b, c] {
                let highest = held.filter { $0.key.owner == owner && $0.key.image == image }.max { $0.key.level < $1.key.level }
                let best = pool.best(owner: owner, image: image)
                #expect(best?.level == highest?.key.level && best?.texture == highest?.value, "\(step): \(owner) \(image)")
            }
        }
    }
    func loadHeld(_ key: Pool.Key) {
        load(key, into: &pool)
        held[key] = "texture \(key.level)"
    }

    #expect(pool.need([need(a, .large), need(b, .medium)], owner: first, from: 1).start == [key(first, a, .large), key(first, b, .medium)])
    check("asked for")
    loadHeld(key(first, a, .large))
    loadHeld(key(first, b, .medium))
    check("uploaded")
    #expect(pool.need([need(a, .medium)], owner: second, from: 1).start == [key(second, a, .medium)])
    loadHeld(key(second, a, .medium))
    check("two windows hold a")

    // An upgrade in flight draws from the lower level until the frame that uploads it.
    #expect(pool.need([need(a, .full), need(b, .medium)], owner: first, from: 1).start == [key(first, a, .full)])
    let fullTaken = pool.made(key(first, a, .full), from: 1, .pixels("full"))
    #expect(fullTaken)
    check("full staged")
    let upgrade = pool.beginFrame()
    #expect(pool.takeUploads(owner: first) { _ in true }.map(\.key) == [key(first, a, .full)])
    pool.uploaded(key(first, a, .full), "texture full", in: upgrade)
    held[key(first, a, .large)] = nil
    held[key(first, a, .full)] = "texture full"
    check("full uploaded")
    pool.completed(upgrade)
    check("upgrade completed")

    // A frame the GPU did not finish fails what it uploaded; the level it replaced stays released.
    #expect(pool.need([need(a, .large)], owner: second, from: 1).start == [key(second, a, .large)])
    let largeTaken = pool.made(key(second, a, .large), from: 1, .pixels("large"))
    #expect(largeTaken)
    let failing = pool.beginFrame()
    #expect(pool.takeUploads(owner: second) { _ in true }.map(\.key) == [key(second, a, .large)])
    pool.uploaded(key(second, a, .large), "texture large", in: failing)
    held[key(second, a, .medium)] = nil
    held[key(second, a, .large)] = "texture large"
    check("large uploaded")
    let lost = TackError.uploadFailed(texture: "1/images/a.png", reason: "page fault")
    let failed = pool.uploadsFailed(in: failing) { _ in lost }
    #expect(failed)
    held[key(second, a, .large)] = nil
    check("frame failed")
    pool.completed(failing)
    check("failed frame completed")

    // a, then b, go unneeded; lowered to two full levels of 693, the cap releases a, needed longest
    // ago: 1024 + 64 + 1024 = 2112 held, 1088 once it goes.
    _ = pool.need([need(b, .medium)], owner: first, from: 1)
    #expect(pool.need([need(c, .full)], owner: first, from: 1).start == [key(first, c, .full)])
    loadHeld(key(first, c, .full))
    check("a and b unneeded")
    pool.setCapacity(fullLevels: 2)
    #expect(pool.charged == 1088)
    held[key(first, a, .full)] = nil
    check("cap lowered")

    // c goes unneeded; the second window's large c fits only once it goes: 1088 + 384 is over 1386.
    _ = pool.need([need(b, .medium)], owner: first, from: 1)
    #expect(pool.need([need(c, .large)], owner: second, from: 1).start == [key(second, c, .large)])
    held[key(first, c, .full)] = nil
    check("room made")
    loadHeld(key(second, c, .large))
    check("second holds c")

    _ = pool.close(second)
    held[key(second, c, .large)] = nil
    check("second closed")
}
