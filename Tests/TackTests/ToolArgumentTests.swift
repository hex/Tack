import Foundation
import Testing

@Test("bench-report's --opened rejects an empty field, nan and an infinity with status 2, before it reads the log")
func openedTimesAreFiniteSeconds() throws {
    let folder = try TemporaryFolder()
    for (times, field) in [("1000,,1001", ""), ("1000,", ""), ("nan", "nan"), ("1000,inf", "inf"), ("-inf", "-inf")] {
        let result = try runProduct("bench-report", ["--opened", times, "missing.json"], in: folder)
        #expect(result == CommandResult(
            status: 2, stdout: "", stderr: "bench-report: --opened takes finite wall-clock seconds, got \"\(field)\"\n"))
    }
}

@Test("make-fixture rejects a count under 1 or past 10,000, with status 2, and writes nothing")
func fixtureCountsHaveALargest() throws {
    let folder = try TemporaryFolder()
    for count in ["0", "10001", "9223372036854775807"] {
        let result = try runProduct("make-fixture", ["--count", count, folder.path("out")], in: folder)
        #expect(result == CommandResult(
            status: 2, stdout: "",
            stderr: "make-fixture: --count takes a whole number from 1 to 10000, got \"\(count)\"\n"))
        #expect(!FileManager.default.fileExists(atPath: folder.path("out")))
    }
}
