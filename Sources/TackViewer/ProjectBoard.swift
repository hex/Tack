import Foundation
import TackCore

extension BoardProject {
    /// Include enough of the parent path to tell apart projects whose parents also share a name.
    fileprivate func heading(among projects: [BoardProject]) -> String {
        guard projects.count > 1 else { return name }
        let parents = folder.filePath.split(separator: "/").dropLast()
        let others = projects.filter { $0 != self }.map { $0.folder.filePath.split(separator: "/").dropLast() }
        var count = 1
        while count < parents.count && others.contains(where: { $0.suffix(count) == parents.suffix(count) }) {
            count += 1
        }
        let detail = parents.isEmpty ? "/" : parents.suffix(count).joined(separator: "/")
        return "\(name) (\(detail))"
    }

    /// The dot beside the name, in eight-bit sRGB.
    public struct Color: Equatable, Sendable {
        public let red: UInt8
        public let green: UInt8
        public let blue: UInt8
    }

    /// The order gives each name its colour. The dots differ in lightness and in blue and yellow
    /// as well as red and green, so they can be told apart on a dark strip.
    private static let colors = [
        Color(red: 84, green: 193, blue: 255),
        Color(red: 255, green: 179, blue: 71),
        Color(red: 84, green: 223, blue: 178),
        Color(red: 236, green: 133, blue: 199),
        Color(red: 255, green: 241, blue: 116),
        Color(red: 255, green: 120, blue: 94),
        Color(red: 145, green: 128, blue: 255),
        Color(red: 213, green: 246, blue: 255),
    ]

    /// Fold the two halves of the 32-bit FNV-1a hash of the name's UTF-8 bytes together.
    public var color: Color {
        var hash: UInt32 = 2_166_136_261
        for byte in name.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return Self.colors[Int((hash ^ (hash >> 16)) & 7)]
    }
}

/// One open board in the Dock menu. Its title is the window's own.
public struct ProjectBoard: Equatable, Sendable {
    public let window: WindowID
    public let title: String
    public let project: BoardProject?

    public init(window: WindowID, title: String, project: BoardProject?) {
        self.window = window
        self.title = title
        self.project = project
    }

    /// The boards of one project, or those without a project under no heading.
    public struct Section: Equatable, Sendable {
        public let name: String?
        public let boards: [ProjectBoard]
    }

    /// Takes boards in window order, which breaks ties between titles. Only projects of the
    /// same name need their parents' names beside them.
    public static func sections(_ boards: [ProjectBoard]) -> [Section] {
        let groups = Dictionary(grouping: boards, by: \.project)
        let projects = groups.keys.compactMap { $0 }
        let names = Dictionary(grouping: projects, by: \.name)
        let headings = Dictionary(uniqueKeysWithValues: projects.map { ($0, $0.heading(among: names[$0.name] ?? [])) })
        let ordered = headings.sorted { left, right in
            let name = left.key.name.localizedStandardCompare(right.key.name)
            if name != .orderedSame { return name == .orderedAscending }
            let heading = left.value.localizedStandardCompare(right.value)
            if heading != .orderedSame { return heading == .orderedAscending }
            return left.key.folder.filePath.utf8.lexicographicallyPrecedes(right.key.folder.filePath.utf8)
        }
        func sorted(_ members: [ProjectBoard]) -> [ProjectBoard] {
            members.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        var sections = ordered.map { project, heading in Section(name: heading, boards: sorted(groups[project] ?? [])) }
        if let others = groups[nil] { sections.append(Section(name: nil, boards: sorted(others))) }
        return sections
    }
}
