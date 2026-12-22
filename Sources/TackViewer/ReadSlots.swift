/// Room for the thumbnails one window reads ahead of its uploads, `capacity` reads at once. A read
/// takes a slot before it allocates its pixels and gives it back once they are gone: when the read
/// gives none, when its window drops them, or when the frame that uploaded them has completed. A read
/// without a slot waits, and is not started.
public struct ReadSlots<Key: Hashable> {
    /// One read's hold on a slot, from its grant until `release`.
    public struct Slot: Hashable, Sendable {
        fileprivate let number: UInt64
    }

    public struct Grant {
        public let key: Key
        public let slot: Slot
    }

    public let capacity: Int
    private var holding: Set<Slot> = []
    /// The reads waiting for a slot, oldest first, and whether each has counted as having waited.
    private var waiting: [(key: Key, counted: Bool)] = []
    /// Each key's read granted a slot and not finished, while the window still wants it.
    private var running: [Key: Slot] = [:]
    private var grants: UInt64 = 0
    /// The reads that did not get a slot when they asked.
    public private(set) var waited = 0

    public init(capacity: Int) {
        precondition(capacity > 0, "reads need at least one slot, not \(capacity)")
        self.capacity = capacity
    }

    /// The slots held now.
    public var held: Int { holding.count }

    /// Asks for a slot for each of `keys`, in order.
    public mutating func request(_ keys: [Key]) {
        waiting += keys.map { (key: $0, counted: false) }
    }

    /// Withdraws the reads of the keys `keep` turns down: one waiting is never granted, and one granted
    /// and not finished finishes as not wanted.
    public mutating func withdraw(keeping keep: (Key) -> Bool) {
        waiting.removeAll { !keep($0.key) }
        running = running.filter { keep($0.key) }
    }

    /// Grants slots to the waiting reads, oldest first, while room remains. A read still waiting
    /// afterwards counts as having waited.
    public mutating func grant() -> [Grant] {
        var granted: [Grant] = []
        while holding.count < capacity, !waiting.isEmpty {
            let read = waiting.removeFirst()
            grants += 1
            let slot = Slot(number: grants)
            holding.insert(slot)
            running[read.key] = slot
            granted.append(Grant(key: read.key, slot: slot))
        }
        // Reads asked for since the last grant are at the back.
        for index in waiting.indices.reversed() {
            guard !waiting[index].counted else { break }
            waiting[index].counted = true
            waited += 1
        }
        return granted
    }

    /// Finishes `grant`'s read: true when the window still wants it, false when a withdrawal turned its
    /// key down after the grant. Its slot stays held either way.
    public mutating func finish(_ grant: Grant) -> Bool {
        guard running[grant.key] == grant.slot else { return false }
        running[grant.key] = nil
        return true
    }

    /// Gives back `slot`, which must be held: a slot given back twice would let one more read in.
    public mutating func release(_ slot: Slot) {
        guard holding.remove(slot) != nil else { preconditionFailure("slot \(slot.number) is not held") }
    }
}

extension ReadSlots.Grant: Sendable where Key: Sendable {}
