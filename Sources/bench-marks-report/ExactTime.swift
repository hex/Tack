import Foundation

/// An exact number of trace nanoseconds: a fraction with a positive denominator. Trace times in an
/// export are whole nanoseconds; a media time mapped onto the trace's clock is a fraction of one.
struct TraceTime: Hashable, Sendable, CustomStringConvertible {
    let numerator: Int128
    let denominator: Int128

    /// Kept in lowest terms, so equal times are equal values.
    init(numerator: Int128, denominator: Int128) {
        precondition(denominator > 0, "a trace time's denominator is positive, got \(denominator)")
        var (a, b) = (numerator.magnitude, denominator.magnitude)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        let divisor = Int128(a)
        self.numerator = a > 1 ? numerator / divisor : numerator
        self.denominator = a > 1 ? denominator / divisor : denominator
    }

    init(nanoseconds: Int64) {
        self.init(numerator: Int128(nanoseconds), denominator: 1)
    }

    /// `other` minus it, exactly; nil when the arithmetic overflows.
    func distance(to other: TraceTime) -> TraceTime? {
        guard let left = other.numerator.times(denominator), let right = numerator.times(other.denominator),
            let difference = left.minus(right), let denominator = denominator.times(other.denominator)
        else { return nil }
        return TraceTime(numerator: difference, denominator: denominator)
    }

    /// -1, 0 or 1 as it is before, at or after `other`; nil when the arithmetic overflows.
    func compare(_ other: TraceTime) -> Int? {
        distance(to: other).map { $0.numerator > 0 ? -1 : $0.numerator < 0 ? 1 : 0 }
    }

    /// Whether its distance from `other` is at most `limit` nanoseconds; nil when the arithmetic overflows.
    func isWithin(_ limit: Int64, of other: TraceTime) -> Bool? {
        guard let distance = distance(to: other), let bound = distance.denominator.times(Int128(limit)) else { return nil }
        return distance.numerator.magnitude <= bound.magnitude
    }

    /// The nearest Double, for a reader: never compared.
    var approximate: Double {
        Double(numerator) / Double(denominator)
    }

    /// "N" for a whole number, else "N/D".
    var description: String {
        denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)"
    }
}

/// A time in media-clock seconds read from its decimal token, exactly: `mantissa` / `scale`, the
/// scale a power of ten. The token is the text a signpost's message holds, or a decimal frames.json
/// writes.
struct MediaSeconds: Hashable, Sendable {
    let mantissa: Int128
    let scale: Int128

    /// nil for anything but digits with at most one point, then an optional exponent.
    init?(_ token: String) {
        var digits = Substring(token)
        var exponent = 0
        if let marker = digits.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            guard let power = Int(digits[digits.index(after: marker)...]), (-30...30).contains(power) else { return nil }
            exponent = power
            digits = digits[..<marker]
        }
        var negative = false
        if digits.first == "-" {
            negative = true
            digits = digits.dropFirst()
        }
        let parts = digits.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let whole = parts[0]
        let fraction = parts.count == 2 ? parts[1] : ""
        guard !whole.isEmpty || !fraction.isEmpty, (whole + fraction).allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        var mantissa: Int128 = 0
        for digit in whole + fraction {
            guard let shifted = mantissa.times(10), let next = shifted.plus(Int128(digit.wholeNumberValue!)) else { return nil }
            mantissa = next
        }
        var places = fraction.count - exponent
        var scale: Int128 = 1
        while places < 0 {
            guard let shifted = mantissa.times(10) else { return nil }
            mantissa = shifted
            places += 1
        }
        for _ in 0..<places {
            guard let shifted = scale.times(10) else { return nil }
            scale = shifted
        }
        self.mantissa = negative ? -mantissa : mantissa
        self.scale = scale
    }

    /// The exact value of `decimal`, the digits frames.json wrote.
    init?(_ decimal: Decimal) {
        guard decimal.isFinite else { return nil }
        self.init(decimal.description)
    }

    /// -1, 0 or 1 as it is before, at or after `other`; nil when the arithmetic overflows.
    func compare(_ other: MediaSeconds) -> Int? {
        guard let left = mantissa.times(other.scale), let right = other.mantissa.times(scale) else { return nil }
        return left < right ? -1 : left > right ? 1 : 0
    }
}

/// The media times of a bench log at the decimals frames.json writes: JSONDecoder reads a Double through
/// binary rounding, which can move a time across an inclusive nanosecond bound. `frames` follows the log's
/// frames one for one.
struct LoggedMediaTimes: Decodable, Sendable {
    struct Frame: Decodable, Sendable {
        let presentation: Decimal
        let presented: Decimal?
    }
    struct Clock: Decodable, Sendable {
        let media: Decimal
    }
    struct Path: Decodable, Sendable {
        let start: Decimal
        let end: Decimal
    }
    let frames: [Frame]
    let clock: Clock
    let path: Path?
}

/// The trace's clock as time-info gives it: the mach absolute time at the trace's start, in ticks, and
/// the timebase, nanoseconds per tick as numer / denom.
struct TraceClock: Hashable, Sendable {
    let epoch: Int128
    let numer: Int128
    let denom: Int128

    /// `media` on the trace's clock: (M × 10⁹ × q − E × p × S) / (S × q) for media M / S, epoch E and
    /// timebase p / q, every step checked; nil when one overflows.
    func trace(_ media: MediaSeconds) -> TraceTime? {
        guard let scaled = media.mantissa.times(1_000_000_000), let left = scaled.times(denom),
            let ticks = epoch.times(numer), let right = ticks.times(media.scale), let numerator = left.minus(right),
            let denominator = media.scale.times(denom)
        else { return nil }
        return TraceTime(numerator: numerator, denominator: denominator)
    }

    /// Reads the one row of an export of time-info: its mabs-epoch and the numer and denom nested in its
    /// timebase-info. Throws the row count when there is not exactly one.
    static func read(_ data: Data) throws(Limitation) -> TraceClock {
        let table = "time-info"
        var clocks: [TraceClock] = []
        var rows = 0
        try TraceExport(file: "time-info.xml", table: table, columns: ["mabs-epoch", "timebase-info"]).read(data) {
            row throws(Limitation) in
            rows += 1
            let epoch = try row.integer("mabs-epoch")
            let fields = try row.require("timebase-info").nested
            guard fields.count == 2, let numer = Int64(fields[0].text), let denom = Int64(fields[1].text), numer > 0,
                denom > 0
            else { throw .invalidValue(table: table, column: "timebase-info", row: row.number) }
            clocks.append(TraceClock(epoch: Int128(epoch), numer: Int128(numer), denom: Int128(denom)))
        }
        guard rows == 1, let clock = clocks.first else { throw .clockRows(count: rows) }
        return clock
    }
}

extension Int128 {
    func times(_ other: Int128) -> Int128? {
        let (result, overflow) = multipliedReportingOverflow(by: other)
        return overflow ? nil : result
    }

    func plus(_ other: Int128) -> Int128? {
        let (result, overflow) = addingReportingOverflow(other)
        return overflow ? nil : result
    }

    func minus(_ other: Int128) -> Int128? {
        let (result, overflow) = subtractingReportingOverflow(other)
        return overflow ? nil : result
    }
}
