import Foundation
import TackCore

func number(_ text: String) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    guard trimmed.utf8.allSatisfy({ (48...57).contains($0) || [43, 45, 46, 44].contains($0) }),
          let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
    return value
}

/// The shortest round-trip digits of a Double, with the decimal point written out even for a small fraction.
func decimal(_ value: Double) -> String {
    if value == 0 { return "0" }
    if value < 0 { return "-" + decimal(-value) }
    let text = String(value)
    guard let e = text.firstIndex(of: "e"), let power = Int(text[text.index(after: e)...]) else {
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
    let digits = String(text[..<e].filter { $0 != "." })
    let place = power + 1
    if place <= 0 { return "0." + String(repeating: "0", count: -place) + digits }
    if place >= digits.count { return digits + String(repeating: "0", count: place - digits.count) }
    return String(digits.prefix(place)) + "." + String(digits.dropFirst(place))
}

func typedColour(_ text: String) -> MarkColor? {
    MarkColor(text.hasPrefix("#") ? text : "#" + text)
}
