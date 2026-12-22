import Dispatch
import TackCore

/// The lanes one window's tiles of marks are painted on, off the main thread: each a serial queue with
/// the note lines it has set, so that a tile's lines are made, drawn and let go on one queue. Work goes
/// to a lane with none under way, so as many tiles are painted at once as there are lanes.
@MainActor
public final class MarkLanes {
    private let lanes: [NoteLayouts]
    /// The lanes with no work under way, by their place in `lanes`.
    private var free: [Int]
    /// The generations the lanes were last told are painted.
    private var live: Set<Int> = []
    private var isClosed = false

    /// `count` lanes, whose queues are named `label` and a number.
    public init(count: Int, label: String) {
        lanes = (0..<count).map { NoteLayouts(label: "\(label).\($0)") }
        free = Array(lanes.indices)
    }

    /// Runs `work` on a free lane, with that lane's layouts, and hands what it gives to `done` on the main
    /// thread, once the lane is free again. There must be a free lane, and the lanes not closed.
    public func run<Output: Sendable>(
        _ work: @escaping @Sendable (NoteLayouts) -> Output, done: @escaping @MainActor (Output) -> Void
    ) {
        precondition(!isClosed, "work for the lanes of a closed window")
        guard let index = free.popLast() else { preconditionFailure("more work at once than the \(lanes.count) lanes") }
        let lane = lanes[index]
        lane.queue.async {
            let output = work(lane)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.free.append(index)
                    done(output)
                }
            }
        }
    }

    /// Takes the numbers of the generations the window paints now. When they changed, every lane, also one
    /// with no work, lets go of the lines none of them used, after the work it already has.
    public func keep(live: Set<Int>) {
        guard !isClosed, live != self.live else { return }
        self.live = live
        for lane in lanes {
            lane.queue.async { lane.prune(live: live) }
        }
    }

    /// Ends the lanes of a closed window: each lets go of all its lines on its own queue, after the work
    /// it already has, without the main thread waiting.
    public func close() {
        isClosed = true
        for lane in lanes {
            lane.queue.async { lane.clear() }
        }
    }
}
