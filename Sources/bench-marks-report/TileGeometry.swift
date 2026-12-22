import Foundation
import TackBench

/// The tiles window 1 drew while it was measured, as frames.json's `tileGeometry` logs them: the window
/// and path they belong to, each tile's width and height in device pixels and the render scales the tiles
/// were drawn at. Nothing stands in for them: not the drawable, the backing scale or a constant.
struct TileGeometry: Equatable, Sendable {
    let tileWidth: Int
    let tileHeight: Int
    let renderScales: [Double]

    /// What frames.json logs: every field optional, so the first one missing can be named.
    private struct Logged: Decodable {
        struct Fields: Decodable {
            let window: Int?
            let path: PathSpan?
            let tileWidth: Int?
            let tileHeight: Int?
            let renderScales: [Double]?
        }

        let tileGeometry: Fields?
    }

    /// The geometry `data`, a frames.json, logs for `log`'s measured window and path; the limitation that
    /// names the first field missing, out of range or not this launch's when it logs none that holds.
    static func read(_ data: Data, of log: BenchLog, path: PathSpan) -> Result<TileGeometry, Limitation> {
        guard let logged = try? JSONDecoder().decode(Logged.self, from: data) else {
            return .failure(.benchLogRange(field: "tileGeometry"))
        }
        guard let fields = logged.tileGeometry else { return .failure(.missingBenchEvidence(field: "tileGeometry")) }
        guard let tileWidth = fields.tileWidth else { return .failure(.missingBenchEvidence(field: "tileGeometry.tileWidth")) }
        guard let tileHeight = fields.tileHeight else { return .failure(.missingBenchEvidence(field: "tileGeometry.tileHeight")) }
        guard let renderScales = fields.renderScales else {
            return .failure(.missingBenchEvidence(field: "tileGeometry.renderScales"))
        }
        guard let window = fields.window else { return .failure(.missingBenchEvidence(field: "tileGeometry.window")) }
        guard let loggedPath = fields.path else { return .failure(.missingBenchEvidence(field: "tileGeometry.path")) }
        guard tileWidth > 0 else { return .failure(.benchLogRange(field: "tileGeometry.tileWidth")) }
        guard tileHeight > 0 else { return .failure(.benchLogRange(field: "tileGeometry.tileHeight")) }
        guard !renderScales.isEmpty, renderScales.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            return .failure(.benchLogRange(field: "tileGeometry.renderScales"))
        }
        guard window == log.measuredWindow else { return .failure(.tileGeometryMismatch(field: "window")) }
        guard loggedPath == path else { return .failure(.tileGeometryMismatch(field: "path")) }
        return .success(TileGeometry(tileWidth: tileWidth, tileHeight: tileHeight, renderScales: renderScales))
    }
}
