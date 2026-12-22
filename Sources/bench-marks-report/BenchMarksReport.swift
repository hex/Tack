import Foundation

// bench-marks-report RUN_DIR PID BASE POLICY
//
// Reads one run directory scripts/bench-marks archived: the exports of its recording (toc.xml,
// refresh.xml, time-info.xml, signposts.xml, footprint.xml), its bench log frames.json, footprint's
// output footprint-peak.txt, bench-report's report.txt and the runner's context.json. Prints one JSON
// object: the run's late updates, refreshes lost in motion, mark holes, peak beside budget, worst
// recovery and coarse use, the evidence behind each, and a status. Every limitation goes to stderr,
// the first as the cause. Exits 0 for PASS or MISS, 1 for INVALID or ERROR, 2 for usage.

@main
struct BenchMarksReport {
    static let usage = "usage: bench-marks-report RUN_DIR PID BASE POLICY"

    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.count == 4, arguments[0].hasPrefix("/"), let pid = Int32(arguments[1]), pid > 1,
            String(pid) == arguments[1], ["b", "c"].contains(arguments[2]), let policy = RunPolicy(rawValue: arguments[3])
        else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            exit(2)
        }
        let analysis = Analysis(runDirectory: arguments[0], pid: pid, base: arguments[2], policy: policy)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(analysis.json)
        } catch {
            preconditionFailure("an analysis always encodes: \(error)")
        }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
        for limitation in analysis.allLimitations {
            FileHandle.standardError.write(Data((limitation.description + "\n").utf8))
        }
        switch analysis.status {
        case .pass, .miss: exit(0)
        case .invalid, .error: exit(1)
        }
    }
}
