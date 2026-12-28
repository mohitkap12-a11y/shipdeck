import Foundation

/// One version in CHANGELOG.md, as people see it in the app.
public struct Release: Identifiable, Hashable, Sendable {
    public struct Group: Identifiable, Hashable, Sendable {
        public let title: String
        /// Points in Markdown, for bold text, code and links inside a line.
        public let points: [String]
        public var id: String { title }
    }

    public let version: String
    /// `2026-12-25`. Missing while the version is still being worked on.
    public let date: String?
    public let summary: String
    public let groups: [Group]
    public var id: String { version }

    public init(version: String, date: String?, summary: String, groups: [Group]) {
        self.version = version
        self.date = date
        self.summary = summary
        self.groups = groups
    }
}

public enum ReleaseNotes {
    /// Reads the versions out of the change log, in the order they are written. Anything before the first one is skipped.
    public static func parse(_ text: String) -> [Release] {
        var all: [Release] = []
        var heading: (version: String, date: String?)?
        var summary: [String] = [], groups: [Release.Group] = [], title: String?, points: [String] = []

        func endGroup() {
            if let title, !points.isEmpty { groups.append(.init(title: title, points: points)) }
            title = nil
            points = []
        }
        func endRelease() {
            endGroup()
            if let heading { all.append(Release(version: heading.version, date: heading.date, summary: summary.joined(separator: " "), groups: groups)) }
            summary = []
            groups = []
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                endRelease()
                let parts = line.dropFirst(3).components(separatedBy: " - ")
                let day = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                heading = (parts[0].trimmingCharacters(in: .whitespaces), day.first?.isNumber == true ? day : nil)
            } else if heading == nil || line.isEmpty {
                continue
            } else if line.hasPrefix("### ") {
                endGroup()
                title = String(line.dropFirst(4))
            } else if line.hasPrefix("- "), title != nil {
                points.append(String(line.dropFirst(2)))
            } else if title != nil, let last = points.popLast() {
                points.append(last + " " + line) // a long point that goes on in the next line
            } else {
                summary.append(line)
            }
        }
        endRelease()
        return all
    }

    /// What changed for someone who had `old` and now has `new`. Skipped versions are included.
    public static func between(_ old: String, and new: String, in all: [Release]) -> [Release] {
        all.filter { (isNewer($0.version, than: old) || finishes($0.version, old)) && !isNewer($0.version, than: new) }
    }

    /// Whether `new` is the full version that the beta `old` led to: 1.1.0 after 1.1.0-beta.2.
    public static func finishes(_ new: String, _ old: String) -> Bool { !new.contains("-") && old.hasPrefix(new + "-beta.") }

    /// Compares by number, so 1.10.0 comes after 1.9.0. A pre-release suffix is left out.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let x = numbers(a), y = numbers(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int] {
        (version.split(separator: "-").first ?? "").split(separator: ".").map { Int($0) ?? 0 }
    }
}
