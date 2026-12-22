import Foundation

/// The first contradiction in the log of a b or c run with marks: a fact such a run always writes that
/// the log lacks, or facts that cannot all be true.
public struct MarkedLogFault: Hashable, Sendable, CustomStringConvertible {
    /// The measured window.
    public let window: Int
    /// The update the fault is found at: the frame's own, the path's last for a tail that stops before
    /// it, and for any other fact about the whole run the first update from the path's start on; nil
    /// when the log has no frame from there on.
    public let update: Int?
    /// The field at fault, by its path in the log.
    public let field: String
    public let reason: String

    public var description: String {
        "window \(window) update \(update.map(String.init) ?? "unavailable") \(field): \(reason)"
    }
}

extension MarkedBoard {
    /// The side of its view no drawable can have, by its field, the width first: one that is not a
    /// finite number above zero and at most `largestDrawable`. Nil when a drawable can have both.
    var undrawableSide: String? {
        let sides = [("deviceWidth", deviceWidth), ("deviceHeight", deviceHeight)]
        return sides.first { !($0.1 > 0 && $0.1 <= Self.largestDrawable) }?.0
    }
}

extension FrameRecord {
    /// The first fact about its marks the frame lacks, by its field; nil when it has them all. A frame
    /// that drew no marks, did not move or drew no tile says so, and lacks nothing.
    var missingMarkField: String? {
        guard moving != nil else { return "moving" }
        guard let overlay else { return "overlay" }
        guard overlay.displayedRevision != nil else { return "overlay.displayedRevision" }
        guard overlay.completion != nil else { return "overlay.completion" }
        guard let regions = overlay.regions else { return "overlay.regions" }
        return regions.firstIndex { $0.sourceScale == nil }.map { "overlay.regions[\($0)].sourceScale" }
    }
}

extension FrameRecord {
    /// The GPU time that contradicts the GPU's verdict in the frame's record of its marks, the start
    /// first: a pending frame has neither time, and one the GPU finished or failed has both, zero or
    /// not. Nil when they agree, and when the record gives no verdict.
    var gpuTimeFault: (field: String, reason: String)? {
        guard let completion = overlay?.completion else { return nil }
        let times = [("gpuStart", gpuStart), ("gpuEnd", gpuEnd)]
        switch completion {
        case .pending:
            return times.first { $0.1 != nil }.map { ($0.0, "present for pending") }
        case .succeeded, .failed:
            return times.first { $0.1 == nil }.map { ($0.0, "missing for \(completion.rawValue)") }
        }
    }
}

extension BenchLog {
    /// What a fault says of a fact the log lacks.
    static let missingFact = "mark evidence incomplete"

    /// The measured window's frames whose presentation is due from the path's start on, in update
    /// order, whatever the log says of its tail; none when the path never started.
    var measuredFrames: [FrameRecord] {
        guard let path else { return [] }
        return frames.filter { $0.window == measuredWindow && path.start <= $0.presentation }.sorted { $0.update < $1.update }
    }

    /// The first fault in the log of a b or c run with marks whose path started; nil when it has none,
    /// and for every other log: another scenario, a control, and a log that shows no marks at all, by a
    /// policy of full or coarse, a board, a tail of marks or a frame's record of its marks. Facts about
    /// the whole run come first.
    public func markedLogFault() -> MarkedLogFault? {
        guard scenario == "b" || scenario == "c", path != nil else { return nil }
        let measured = measuredFrames
        let tailOfMarks = switch markRecovery {
        case .complete?, .timeout?: true
        case .unmarked?, nil: false
        }
        guard markPolicy == .full || markPolicy == .coarse || markedBoard != nil || tailOfMarks
            || measured.contains(where: { $0.overlay != nil })
        else { return nil }
        let entry = measured.first?.update
        func fault(_ update: Int?, _ field: String, _ reason: String) -> MarkedLogFault {
            MarkedLogFault(window: measuredWindow, update: update, field: field, reason: reason)
        }
        // A run measures window 1 alone.
        guard measuredWindow == 1 else { return fault(entry, "measuredWindow", "expected 1, got \(measuredWindow)") }
        switch markPolicy {
        case nil: return fault(entry, "markPolicy", Self.missingFact)
        case .controlFull?: return fault(entry, "markPolicy", "controlFull, which a run with marks never plays")
        case .full?, .coarse?: break
        }
        guard let markedBoard else { return fault(entry, "markedBoard", Self.missingFact) }
        if let side = markedBoard.undrawableSide {
            return fault(entry, "markedBoard.\(side)", "outside (0, \(Int(MarkedBoard.largestDrawable))]")
        }
        switch markRecovery {
        case nil: return fault(entry, "markRecovery", Self.missingFact)
        case .unmarked?: return fault(entry, "markRecovery", "unmarked, which a run with marks never is")
        case .complete?, .timeout?: break
        }
        for (frame, next) in zip(measured, measured.dropFirst()) where frame.update == next.update {
            let count = measured.count { $0.update == frame.update }
            return fault(frame.update, "update", "recorded \(count) times")
        }
        for frame in measured {
            if let field = frame.missingMarkField {
                return fault(frame.update, field, Self.missingFact)
            }
            if let times = frame.gpuTimeFault {
                return fault(frame.update, times.field, times.reason)
            }
        }
        guard case .complete(let lastUpdate)? = markRecovery else { return nil }
        guard measured.contains(where: { $0.update == lastUpdate }) else {
            return fault(entry, "markRecovery.complete.lastUpdate", "\(lastUpdate) is no update of the run")
        }
        // The tail keeps every frame of the path: its last update is never before the path's last.
        if let endpoint = pathFrames.map(\.update).max(), lastUpdate < endpoint {
            return fault(endpoint, "markRecovery.complete.lastUpdate", "\(lastUpdate) excludes path endpoint \(endpoint)")
        }
        // A tail is complete once every frame through its last update ran both handlers.
        for frame in measured where frame.update <= lastUpdate {
            if frame.presented == nil {
                return fault(frame.update, "presented", "missing in a tail complete through \(lastUpdate)")
            }
            if frame.overlay?.completion == .pending {
                return fault(frame.update, "overlay.completion", "pending in a tail complete through \(lastUpdate)")
            }
        }
        return nil
    }
}
