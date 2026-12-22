import CoreGraphics
import Foundation
import Synchronization
import TackCore
import Testing

@Test("A stored image whose file is replaced while it opens comes from a file that passed the check, or fails as the file that did not")
func storedImageOpensTheFileItChecked() throws {
    let folder = try TemporaryFolder()
    let path = folder.path("stored.png")
    let spare = folder.path("spare.png")
    try writeImage(path, width: 64, height: 32)
    // An image of another shape that lacks its last byte: it fails the check, and ImageIO still decodes it.
    try writeImage(spare, width: 32, height: 64)
    try fileBytes(spare).dropLast().write(to: URL(fileURLWithPath: spare))
    #expect(throws: TackError.imageTruncated(path: spare)) { try openImage(atPath: spare, longestSide: 16).get() }

    // Each swap puts the other file at `path` in one step, as a rename over a stored image does.
    let swapping = Atomic(true)
    let swaps = Atomic(0)
    let refusedSwaps = Atomic(0)
    let swapperDone = DispatchSemaphore(value: 0)
    var outcomes: [String: Int] = [:]
    func count(_ result: Result<CGImage, TackError>) {
        let outcome = switch result {
        case .success(let image): "\(image.width)x\(image.height)"
        case .failure(let error): "\(error.code): \(error.message)"
        }
        outcomes[outcome, default: 0] += 1
    }
    do {
        // A thread of its own: the queues the other tests share can keep a block waiting past the last call.
        Thread.detachNewThread {
            while swapping.load(ordering: .relaxed) {
                if renamex_np(path, spare, UInt32(RENAME_SWAP)) == 0 {
                    swaps.add(1, ordering: .relaxed)
                } else {
                    refusedSwaps.add(1, ordering: .relaxed)
                }
            }
            swapperDone.signal()
        }
        defer {
            swapping.store(false, ordering: .relaxed)
            swapperDone.wait()
        }
        while swaps.load(ordering: .relaxed) + refusedSwaps.load(ordering: .relaxed) == 0 { usleep(100) }
        let size = try #require(PixelSize(width: 64, height: 32))
        for _ in 0..<2_000 {
            count(openImage(atPath: path, size: size))
            count(openImage(atPath: path, longestSide: 16).map { reduced in
                // Draws it, which reads the file's pixels.
                var pixels = [UInt8](repeating: 0, count: reduced.width * reduced.height * 4)
                pixels.withUnsafeMutableBytes { flattenOntoCanvas(reduced, into: $0) }
                return reduced
            })
        }
    }

    #expect(refusedSwaps.load(ordering: .relaxed) == 0)
    let truncated = "image-truncated: \(TackError.imageTruncated(path: path).message)"
    let unchecked = outcomes.filter { !["64x32", "16x8", truncated].contains($0.key) }
    #expect(unchecked.isEmpty, "over \(swaps.load(ordering: .relaxed)) swaps")
    for outcome in ["64x32", "16x8", truncated] {
        #expect(outcomes[outcome, default: 0] > 0, "\(outcome) in \(outcomes)")
    }
}
