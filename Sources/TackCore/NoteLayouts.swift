import CoreGraphics
import CoreText
import Dispatch
import Foundation

extension Note {
    /// The height of the painted lines with the padding above and below them, in pixels.
    public var measuredHeight: Double { NoteLines(self).height }
}

/// A note's text set in lines, in scene pixels: the same at every scale and wherever the note lies.
struct NoteLines {
    /// Top to bottom, a blank line included as an empty one.
    let lines: [CTLine]
    /// Between the box's edges and the text, on all four sides.
    let padding: Double
    /// From one line's top to the next one's.
    let advance: Double
    /// From a line's top to its baseline, which centres the font's ascent and descent in the line.
    let baseline: Double

    /// Height in scene pixels, shared by mark validation and drawing.
    var height: Double {
        Self.boxHeight(lineCount: lines.count, padding: padding, advance: advance)
    }

    static func boxHeight(lineCount: Int, padding: Double, advance: Double) -> Double {
        2 * padding + Double(lineCount) * advance
    }

    static func padding(of note: Note) -> Double {
        min(note.size.value / 2, note.width.value / 4)
    }

    static func advance(of note: Note) -> Double {
        1.4 * note.size.value
    }

    /// Sets the text in the system UI font at the note's size, its lines split at each LF, as Unicode
    /// scalars count it, and wrapped at words to the box's width less its padding, or between characters
    /// for a word wider than that. A line takes at least one character, however narrow the box.
    init(_ note: Note) {
        padding = Self.padding(of: note)
        advance = Self.advance(of: note)
        let font = textFont(size: note.size.value)
        baseline = (advance - CTFontGetAscent(font) - CTFontGetDescent(font)) / 2 + CTFontGetAscent(font)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor(note.color),
        ]
        let column = note.width.value - 2 * padding
        var lines: [CTLine] = []
        // Split by Unicode scalar, as mark counts lines: a CR LF is one Character, and a split by Character
        // would keep it in its line.
        for paragraph in note.text.rawValue.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = NSAttributedString(string: String(Substring(paragraph)), attributes: attributes)
            guard text.length > 0 else {
                lines.append(CTLineCreateWithAttributedString(text))
                continue
            }
            let typesetter = CTTypesetterCreateWithAttributedString(text)
            var start = 0
            while start < text.length {
                // Core Text breaks between characters when no word fits, and gives at least one character.
                let count = CTTypesetterSuggestLineBreak(typesetter, start, column)
                precondition(count > 0, "Core Text gave an empty line at \(start) of a \(text.length)-unit paragraph")
                lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
                start += count
            }
        }
        self.lines = lines
    }
}

/// All that decides a note's lines: its text byte for byte, since strings that compare equal can spell a
/// letter with other code points, and the size, the box's width and the colour the text is set with. The
/// font is the system UI font at the size, so the lines hold while the system's fonts stay as they are.
struct NoteLinesKey: Hashable {
    let text: [UInt8]
    let size: Double
    let width: Double
    let color: MarkColor

    init(_ note: Note) {
        text = Array(note.text.rawValue.utf8)
        size = note.size.value
        width = note.width.value
        color = note.color
    }
}

/// The note lines one lane of a window's painters has set, kept for the tiles that follow while a
/// generation of marks that used them is still painted. Everything here runs on the lane's own queue,
/// which also draws the lines and lets them go.
// Safe to share: every method checks that it runs on `queue`, which is serial.
public final class NoteLayouts: @unchecked Sendable {
    private struct Entry {
        let lines: NoteLines
        /// The numbers of the generations whose tiles used the lines.
        var users: Set<Int>
    }

    /// The lane's work runs here, one piece at a time.
    public let queue: DispatchQueue
    private var entries: [NoteLinesKey: Entry] = [:]

    public init(label: String) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    /// The lines of `note` for a tile of the generation numbered `generation`, while the generations
    /// numbered `live` are painted. Counts the note in `work` when it sets it.
    func lines(of note: Note, usedBy generation: Int, live: Set<Int>, work: inout MarkWork) -> NoteLines {
        dispatchPrecondition(condition: .onQueue(queue))
        let key = NoteLinesKey(note)
        if var entry = entries[key] {
            // Only generations still painted are kept, so the numbers do not pile up over a window's life.
            entry.users = entry.users.intersection(live).union([generation])
            entries[key] = entry
            return entry.lines
        }
        let lines = NoteLines(note)
        work.layouts += 1
        entries[key] = Entry(lines: lines, users: [generation])
        return lines
    }

    /// Lets go of the lines that none of the generations numbered `live` used.
    public func prune(live: Set<Int>) {
        dispatchPrecondition(condition: .onQueue(queue))
        entries = entries.filter { !$0.value.users.isDisjoint(with: live) }
    }

    /// Lets go of every line.
    public func clear() {
        dispatchPrecondition(condition: .onQueue(queue))
        entries = [:]
    }

    /// How many texts the lane holds lines for, how many lines, and the bytes of the texts they are kept by.
    var held: (notes: Int, lines: Int, textBytes: Int) {
        dispatchPrecondition(condition: .onQueue(queue))
        return (entries.count, entries.values.reduce(0) { $0 + $1.lines.lines.count }, entries.keys.reduce(0) { $0 + $1.text.count })
    }
}
