import TackCore

/// The keys 1 to 8, which with Command go to the sheets in the order of their tabs. 9 and 0 are for the zoom.
public enum SheetKeys {
    public static let numbers = 1...8

    /// `tabs`, those of all the board's sheets, with the number of its key on each that has one. One sheet alone has none.
    public static func number(_ tabs: [SheetTab]) -> [SheetTab] {
        guard tabs.count > 1 else { return tabs }
        return tabs.enumerated().map { index, tab in
            var tab = tab
            tab.number = numbers.contains(index + 1) ? index + 1 : nil
            return tab
        }
    }

    /// The sheet that the key `number` goes to among `tabs`; nil when there is none, and on a board with one sheet.
    public static func sheet(_ number: Int, among tabs: [SheetTab]) -> SheetID? {
        guard tabs.count > 1, numbers.contains(number), tabs.indices.contains(number - 1) else { return nil }
        return tabs[number - 1].id
    }
}
