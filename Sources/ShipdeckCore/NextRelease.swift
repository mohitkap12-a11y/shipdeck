import Foundation

// MARK: - Versions

public struct Version: Hashable, Codable, Comparable, CustomStringConvertible, Sendable {
    public enum Bump: Int, Comparable, CaseIterable, Sendable { case patch, minor, major; public static func < (a: Bump, b: Bump) -> Bool { a.rawValue < b.rawValue } }
    public var numbers: [Int]
    /// `beta.1` in 2.0.0-beta.1
    public var extra: String?
    public var description: String { numbers.map(String.init).joined(separator: ".") + (extra.map { "-\($0)" } ?? "") }

    /// The version a beta leads to: 2.0.0 for 2.0.0-beta.1.
    public var finished: Version { Version(numbers) }
    public func beta(_ n: Int) -> Version { Version(numbers, extra: "beta.\(n)") }
    public var betaNumber: Int? { extra.flatMap { $0.hasPrefix("beta.") ? Int($0.dropFirst(5)) : nil } }

    public init(_ numbers: [Int], extra: String? = nil) { self.numbers = numbers; self.extra = extra }

    /// What someone typed. nil when it is not a version.
    public init?(_ text: String) {
        guard let hit = Self.split(text.trimmingCharacters(in: .whitespaces)), hit.prefix.isEmpty || hit.prefix == "v" else { return nil }
        self = hit.version
    }

    /// Takes `app-v1.2.0` apart into what stands before the number and the version.
    public static func split(_ tag: String) -> (prefix: String, version: Version)? {
        guard let hit = tag.matches(of: "^(.*?)(\\d+(?:\\.\\d+){1,3})(?:-([0-9A-Za-z.-]+))?$").first else { return nil }
        let numbers = hit[2].split(separator: ".").compactMap { Int($0) }
        guard numbers.count == hit[2].split(separator: ".").count else { return nil }
        return (hit[1], Version(numbers, extra: hit[3].isEmpty ? nil : hit[3]))
    }

    public static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.numbers.count, b.numbers.count) {
            let x = i < a.numbers.count ? a.numbers[i] : 0, y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        switch (a.extra, b.extra) {
        case (nil, nil), (nil, .some): return false
        case (.some, nil): return true
        case (let x?, let y?): return x.compare(y, options: .numeric) == .orderedAscending
        }
    }

    /// Before 1.0 a breaking change moves the middle number, as most projects do.
    public func next(_ bump: Bump) -> Version {
        if extra != nil { return Version(numbers) }
        var n = numbers
        while n.count < 3 { n.append(0) }
        switch bump {
        case .major where n[0] > 0: n = [n[0] + 1, 0, 0]
        case .major, .minor: n = [n[0], n[1] + 1, 0]
        case .patch: n = [n[0], n[1], n[2] + 1]
        }
        // 2.4 goes on as 2.5, not as 2.5.0.
        return Version(numbers.count == 2 && n[2] == 0 ? Array(n.prefix(2)) : n)
    }
}

// MARK: - What waits

/// A merged pull request, or a commit that went straight to the main branch.
public struct Change: Codable, Hashable, Identifiable, Sendable {
    public var title: String
    public var number: Int?
    public var sha: String
    public var author: String
    public var branch: String
    public var date: Date
    public var id: String { number.map { "#\($0)" } ?? sha }
    public var who: String { Agent.detect(login: author, branch: branch)?.name ?? author }
    public init(title: String, number: Int? = nil, sha: String = "", author: String, branch: String = "", date: Date) { self.title = title; self.number = number; self.sha = sha; self.author = author; self.branch = branch; self.date = date }
}

public struct Unshipped: Codable, Hashable, Sendable {
    /// The tag it is counted from. nil before the first release.
    public var since: String?
    /// The commit that would be released.
    public var head: String
    public var changes: [Change]
    /// GitHub names at most 100 commits. With more, the list is not complete.
    public var isPartial: Bool
    public init(since: String?, head: String, changes: [Change], isPartial: Bool = false) { self.since = since; self.head = head; self.changes = changes; self.isPartial = isPartial }

    public var words: String {
        let n = changes.count, many = isPartial ? "\(n)+" : "\(n)"
        return changes.allSatisfy { $0.number != nil } ? "\(many) merged" : n == 1 && !isPartial ? "1 change" : "\(many) changes"
    }
}

/// One line people will read, and what it came from.
public struct Note: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case new = "New", improved = "Improved", fixed = "Fixed" }
    public var kind: Kind
    public var text: String
    public var breaks: Bool
    public var change: Change

    /// nil when nobody who uses the product would notice the change.
    public static func make(_ change: Change) -> Note? {
        var text = change.title.trimmingCharacters(in: .whitespaces), type = "", breaks = false
        if let hit = text.matches(of: "^([a-zA-Z]+)(\\([^)]*\\))?(!)?: +(.+)$").first, ["feat", "feature", "fix", "perf", "refactor", "chore", "ci", "build", "test", "tests", "docs", "doc", "style", "revert", "deps", "bump", "wip", "release"].contains(hit[1].lowercased()) {
            type = hit[1].lowercased()
            breaks = !hit[3].isEmpty
            text = hit[4]
        }
        if change.title.range(of: "BREAKING", options: []) != nil { breaks = true }
        text = text.replacingOccurrences(of: "( *\\(#\\d+\\)| *\\[[^\\]]*\\]|\\.)+$", with: "", options: .regularExpression)
        let low = text.lowercased(), first = low.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).first.map(String.init) ?? ""
        if !breaks {
            if ["chore", "ci", "build", "test", "tests", "docs", "doc", "style", "refactor", "deps", "bump", "wip", "release"].contains(type) { return nil }
            if ["dependabot[bot]", "renovate[bot]", "github-actions[bot]"].contains(change.author.lowercased()) { return nil }
            if type.isEmpty, low.range(of: "^(bump|update|upgrade) .*(dependenc|\\bfrom\\b.*\\bto\\b|lockfile)|^merge (branch|pull|remote)|^release |^v?\\d+\\.\\d+|^wip\\b|\\b(ci|lint|linter|typo|readme|read-me|changelog|unit tests?|workflow file|gitignore)\\b|^(add|fix|update|more)( [\\w-]+)? tests?\\b|^refactor", options: .regularExpression) != nil { return nil }
        }
        guard !text.isEmpty else { return nil }
        let kind: Kind = switch type {
        case "feat", "feature": .new
        case "fix", "revert": .fixed
        case "perf": .improved
        default:
            if ["fix", "fixes", "fixed", "stop", "prevent", "repair", "correct", "avoid", "don't", "don’t", "resolve", "handle", "revert"].contains(first) || low.hasPrefix("no longer") || low.contains(" crash") { .fixed }
            else if ["add", "adds", "added", "new", "show", "support", "introduce", "allow", "let", "create", "pair", "enable", "first"].contains(first) { .new }
            else { .improved }
        }
        return Note(kind: kind, text: text.prefix(1).uppercased() + text.dropFirst(), breaks: breaks, change: change)
    }
}

/// The next version of a product, before anyone said yes to it.
public struct NextRelease: Hashable, Sendable {
    public var version: Version
    public var notes: [Note]
    /// Changes that are not in the notes, because nobody would notice them.
    public var left: [Change]
    /// Notes the repository already has, under Unreleased or this version.
    public var written: String?
    public var why: String

    /// `written` is what the change log already says about the version that is not out yet.
    public static func make(last: Version?, waiting: Unshipped, log: String?) -> NextRelease {
        let made = waiting.changes.map { ($0, Note.make($0)) }, notes = made.compactMap(\.1), left = made.filter { $0.1 == nil }.map(\.0)
        let open = log.flatMap { Changelog.open(in: $0, after: last) }
        let bump: Version.Bump = notes.contains(where: \.breaks) ? .major : notes.contains { $0.kind == .new } ? .minor : .patch
        guard let last else { return NextRelease(version: open?.version ?? Version([1, 0, 0]), notes: notes, left: left, written: open?.text, why: "The first release.") }
        if let named = open?.version, named > last { return NextRelease(version: named, notes: notes, left: left, written: open?.text, why: "Your change log already calls it \(named).") }
        let why = switch bump {
        case .major: last.numbers[0] > 0 ? "Something breaks for people who update, so the first number goes up." : "Something breaks for people who update, so the middle number goes up."
        case .minor: "New features since \(last), so the middle number goes up."
        case .patch: "Fixes and small improvements since \(last), so the last number goes up."
        }
        return NextRelease(version: last.next(bump), notes: notes, left: left, written: open?.text, why: why)
    }

    /// The notes in Markdown.
    public var text: String {
        if let written, !written.isEmpty { return written }
        return Note.Kind.allCases.compactMap { kind in
            let mine = notes.filter { $0.kind == kind }
            return mine.isEmpty ? nil : "### \(kind.rawValue)\n" + mine.map { "- \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

// MARK: - The change log

public enum Changelog {
    private struct Heading { var line: Int; var level: Int; var version: Version?; var isOpen: Bool }

    private static func headings(_ lines: [String]) -> [Heading] {
        var out: [Heading] = [], inCode = false
        for (i, line) in lines.enumerated() {
            if line.hasPrefix("```") { inCode.toggle() }
            guard !inCode, let hit = line.matches(of: "^(#{1,3})\\s+(.+)$").first else { continue }
            let words = hit[2], open = words.range(of: "unreleased", options: .caseInsensitive) != nil
            let version = words.matches(of: "^\\[?(?:[Vv]ersion )?[vV]?(\\d+\\.\\d+(?:\\.\\d+)*(?:-[0-9A-Za-z.-]*[0-9A-Za-z])?)\\]?(?=[\\s(:\\[]|$)").first.flatMap { Version($0[1]) }
            if version != nil || (open && words.range(of: "^\\[?unreleased\\]?", options: [.regularExpression, .caseInsensitive]) != nil) { out.append(Heading(line: i, level: hit[1].count, version: version, isOpen: open)) }
        }
        // Sections of a version can have headings of their own. The first level that names a version counts.
        guard let level = out.map(\.level).min() else { return [] }
        return out.filter { $0.level == level }
    }

    private static func body(_ lines: [String], _ all: [Heading], _ at: Int) -> String {
        let end = at + 1 < all.count ? all[at + 1].line : lines.count
        return lines[(all[at].line + 1)..<end].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The part about the version that is not out yet: marked as unreleased, or newer than the last release.
    public static func open(in text: String, after last: Version?) -> (version: Version?, text: String)? {
        let lines = text.components(separatedBy: "\n"), all = headings(lines)
        guard let first = all.first else { return nil }
        let isNext = first.isOpen || (first.version.map { v in last.map { v > $0 } ?? true } ?? false)
        guard isNext else { return nil }
        let words = body(lines, all, 0)
        // An empty Unreleased part is only a place to write.
        return first.version == nil && words.isEmpty ? nil : (first.version, words)
    }

    /// The notes of one version.
    public static func notes(of version: Version, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n"), all = headings(lines)
        return all.firstIndex { $0.version == version }.map { body(lines, all, $0) }
    }

    /// Whether the version has its place with a date, or without the word Unreleased.
    public static func isDated(_ version: Version, in text: String) -> Bool {
        headings(text.components(separatedBy: "\n")).contains { $0.version == version && !$0.isOpen }
    }

    /// Only the part about this version, exactly as `add` writes it.
    public static func entry(_ version: Version, date: String, notes: String, in text: String?) -> String {
        let lines = add(version, date: date, notes: notes, to: text).components(separatedBy: "\n"), all = headings(lines)
        guard let at = all.firstIndex(where: { $0.version == version }) else { return notes }
        return lines[all[at].line] + "\n\n" + body(lines, all, at)
    }

    /// Writes the version with its date and notes on top, the way the file writes its other versions.
    public static func add(_ version: Version, date: String, notes: String, to text: String?) -> String {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "# Changelog\n\n## \(version) - \(date)\n\n\(notes)\n" }
        var lines = text.components(separatedBy: "\n")
        let all = headings(lines)
        // The newest version that is out shows how a heading looks here.
        var heading = "## \(version) - \(date)"
        if let model = all.first(where: { $0.version != nil && !$0.isOpen && $0.version != version }), let old = model.version {
            heading = lines[model.line].replacingOccurrences(of: String(describing: old), with: String(describing: version))
            if let day = heading.range(of: "\\d{4}-\\d{2}-\\d{2}", options: .regularExpression) { heading.replaceSubrange(day, with: date) }
            // A link after the version leads to the old one.
            heading = heading.replacingOccurrences(of: "\\]\\([^)]*\\)", with: "]", options: .regularExpression)
        } else if let first = all.first { heading = String(repeating: "#", count: first.level) + " \(version) - \(date)" }

        let words = [heading, "", notes.trimmingCharacters(in: .whitespacesAndNewlines), ""]
        guard let first = all.first else {
            // No version yet. It goes under the title and the words that belong to it.
            while lines.last?.isEmpty == true { lines.removeLast() }
            return (lines + [""] + words).joined(separator: "\n")
        }
        if first.isOpen || first.version == version {
            let end = all.count > 1 ? all[1].line : lines.count
            let place = first.version == nil ? [lines[first.line], ""] : []
            lines.replaceSubrange(first.line..<end, with: place + words)
        } else { lines.insert(contentsOf: words, at: first.line) }
        let out = lines.joined(separator: "\n")
        return out.hasSuffix("\n") ? out : out + "\n"
    }
}

// MARK: - Files with the version in them

public enum VersionFile {
    /// `key = "value"` in one of these sections of a TOML file.
    static func field(_ key: String, in sections: [String], _ text: String) -> String? { spot(key, in: sections, text).map { String(text[$0]) } }

    private static func spot(_ key: String, in sections: [String], _ text: String) -> Range<String.Index>? {
        var section = "", at = text.startIndex
        while at < text.endIndex {
            let end = text[at...].firstIndex(of: "\n") ?? text.endIndex, line = text[at..<end]
            let words = line.trimmingCharacters(in: .whitespaces)
            if words.hasPrefix("["), let close = words.firstIndex(of: "]") { section = words[words.index(after: words.startIndex)..<close].trimmingCharacters(in: CharacterSet(charactersIn: "[ ")) }
            else if sections.contains(section), let hit = String(line).matches(of: "^\\s*\(key)\\s*=\\s*\"([^\"]*)\"").first, let open = line.firstIndex(of: "\"") {
                let start = text.index(after: open)
                return start..<text.index(start, offsetBy: hit[1].count)
            }
            at = end < text.endIndex ? text.index(after: end) : end
        }
        return nil
    }

    private static func jsonSpots(_ text: String, count: Int) -> [Range<String.Index>] {
        guard let rule = try? NSRegularExpression(pattern: "\"version\"\\s*:\\s*\"([^\"]*)\"") else { return [] }
        return rule.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(count).compactMap { Range($0.range(at: 1), in: text) }
    }

    private static func lockSpot(_ name: String, _ text: String) -> Range<String.Index>? {
        guard let rule = try? NSRegularExpression(pattern: "\\[\\[package\\]\\]\\s*\\nname = \"\(NSRegularExpression.escapedPattern(for: name))\"\\s*\\nversion = \"([^\"]*)\""), let hit = rule.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Range(hit.range(at: 1), in: text)
    }

    /// The version a file carries now. nil when it leaves that to something else.
    public static func version(in path: String, _ text: String) -> String? {
        switch path {
        case "package.json", "package-lock.json":
            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
            return json["version"] as? String
        case "Cargo.toml": return field("version", in: ["package", "workspace.package"], text)
        case "pyproject.toml": return field("version", in: ["project", "tool.poetry"], text)
        default: return nil
        }
    }

    /// The file with the new version. nil when there is nothing to change in it.
    public static func set(_ version: Version, in path: String, _ text: String, package: String? = nil) -> String? {
        let new = version.description
        var out = text, spots: [Range<String.Index>] = []
        switch path {
        case "package.json": if Self.version(in: path, text) != nil { spots = jsonSpots(text, count: 1) }
        case "package-lock.json":
            guard let old = Self.version(in: path, text) else { return nil }
            // The package itself is named twice at the top of the file. Everything after that belongs to others.
            spots = jsonSpots(text, count: 2).filter { text[$0] == old }
        case "Cargo.toml": spots = [spot("version", in: ["package", "workspace.package"], text)].compactMap { $0 }
        case "Cargo.lock": spots = [package.flatMap { lockSpot($0, text) }].compactMap { $0 }
        case "pyproject.toml": spots = [spot("version", in: ["project", "tool.poetry"], text)].compactMap { $0 }
        default: return nil
        }
        for spot in spots.reversed() { out.replaceSubrange(spot, with: new) }
        return out == text ? nil : out
    }
}
