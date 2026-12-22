import Darwin
import Foundation
import Testing

/// An image on the sealed system volume, which is a different volume from the temporary folder.
private let systemImage = "/System/Library/Photos/Resources/Media/MemoriesCard.png"

@Test("An image clonefile cannot clone is copied instead, under the same digest a clone gets")
func crossVolumeImageIsCopied() throws {
    let folder = try TemporaryFolder()
    #expect(FileManager.default.fileExists(atPath: systemImage), "the cross-volume fixture \(systemImage) is missing")
    let probe = folder.path("clone-probe.png")
    #expect(clonefile(systemImage, probe, 0) == -1 && errno == EXDEV, "clonefile from the system volume must fail with EXDEV")
    try FileManager.default.copyItem(atPath: systemImage, toPath: folder.path("same-volume.png"))

    let shasum = try RunningCommand("/usr/bin/shasum", ["-a", "256", systemImage], in: folder).finish()
    #expect(shasum.status == 0)
    let digest = try #require(shasum.stdout.split(separator: " ").first.map(String.init))
    #expect(digest.count == 64)

    #expect(try tack("new", "b.tack", in: folder).status == 0)
    let result = try tack("add", "b.tack", "\(systemImage)=Other volume", "same-volume.png=Same volume", in: folder)
    #expect(result.status == 0)
    #expect(result.stderr == "")
    let stored = folder.path("b.tack/images/\(digest).png")
    #expect(try result.output(AddOutput.self).panels.map(\.image) == [stored, stored])
    #expect(try listing(folder.path("b.tack/images")) == ["\(digest).png"])
    #expect(try fileBytes(stored) == fileBytes(systemImage))
}
