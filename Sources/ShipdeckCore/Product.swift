import Foundation

/// A place where people get a version: a website, a store or a package list.
public struct Outlet: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case website, feed, homebrew, npm, pypi, crates, docker, github

        public var title: String {
            switch self {
            case .website: "Website"
            case .feed: "Update feed"
            case .homebrew: "Homebrew"
            case .npm: "npm"
            case .pypi: "PyPI"
            case .crates: "crates.io"
            case .docker: "Docker Hub"
            case .github: "GitHub release"
            }
        }
        /// What the address looks like.
        public var example: String {
            switch self {
            case .website: "https://example.com/App-{version}.dmg"
            case .feed: "https://example.com/appcast.xml"
            case .homebrew: "owner/tap/name"
            case .npm, .pypi, .crates: "package-name"
            case .docker: "owner/name"
            case .github: ""
            }
        }
    }

    public var kind: Kind
    /// An address or a package name. `{version}` stands for the version number.
    public var address: String
    public var id: String { "\(kind.rawValue)|\(address)" }
    public init(_ kind: Kind, _ address: String = "") { self.kind = kind; self.address = address }

    /// What is wrong with the address, in words. nil when it can be asked.
    public var problem: String? {
        let a = address.trimmingCharacters(in: .whitespaces)
        func fits(_ pattern: String) -> Bool { a.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil }
        switch kind {
        case .github: return nil
        case .website, .feed:
            guard let url = URL(string: a.replacingOccurrences(of: "{version}", with: "1.0")), url.scheme == "https", url.host?.contains(".") == true else { return "Needs an address that starts with https://" }
            return nil
        case .homebrew: return fits("[\\w.@+-]+(/[\\w.-]+/[\\w.@+-]+)?") ? nil : "Needs a name, or owner/tap/name"
        case .npm: return fits("(@[\\w.-]+/)?[\\w.-]+") ? nil : "Needs the name of the package"
        case .pypi, .crates: return fits("[\\w.-]+") ? nil : "Needs the name of the package"
        case .docker: return fits("[\\w.-]+(/[\\w.-]+)?") ? nil : "Needs owner/name"
        }
    }
}

/// The workflow that turns a tag into a release.
public struct ReleaseWorkflow: Codable, Hashable, Sendable {
    public enum Trigger: String, Codable, Sendable { case tag, release }
    public var path: String
    public var name: String
    public var trigger: Trigger
    /// Tag patterns such as `v*`.
    public var tags: [String]
    /// The names it can't do without.
    public var secrets: [String]
    public var variables: [String]
    /// Names it uses, but only after asking whether they are there. nil in products saved before 1.1.
    public var optional: [String]?
    /// Its jobs run in a protected environment, whose secrets are kept apart.
    public var usesEnvironment: Bool
    /// The first step after which people can get the new version.
    public var publishes: String?
    public var file: String { String(path.split(separator: "/").last ?? "") }

    public init(path: String, name: String = "", trigger: Trigger = .tag, tags: [String] = ["v*"], secrets: [String] = [], variables: [String] = [], usesEnvironment: Bool = false, publishes: String? = nil) {
        self.path = path; self.name = name; self.trigger = trigger; self.tags = tags; self.secrets = secrets; self.variables = variables; self.usesEnvironment = usesEnvironment; self.publishes = publishes
    }

    static let publishing = "gh release (create|upload|edit)|(npm|pnpm|yarn|bun)[^\\n]* publish|cargo publish|twine upload|(uv|poetry|flit) publish|pypi-publish|action-gh-release|create-release|goreleaser|docker push|build-push-action|deploy-pages|homebrew|gh workflow run|git push|wrangler|vercel|firebase deploy|aws s3|rsync|altool"

    /// nil when neither a tag nor a release starts the workflow.
    public static func read(path: String, text: String) -> ReleaseWorkflow? {
        guard let file = YAML.parse(text), let on = file["on"] ?? file["true"] else { return nil }
        var trigger: Trigger?, tags: [String] = []
        switch on {
        case .text(let one): if one == "release" { trigger = .release }
        case .list(let all): if all.contains(.text("release")) { trigger = .release }
        case .map(let events):
            if let found = events.first(where: { $0.0 == "push" })?.1["tags"] {
                if case .list(let all) = found { tags = all.compactMap(\.string) } else if let one = found.string { tags = [one] }
                tags = tags.filter { !$0.isEmpty }
                if !tags.isEmpty { trigger = .tag }
            }
            if trigger == nil, events.contains(where: { $0.0 == "release" }) { trigger = .release }
        }
        guard let trigger else { return nil }

        var publishes: String?, protected = false
        if case .map(let jobs)? = file["jobs"] {
            for (_, job) in jobs {
                if job["environment"] != nil { protected = true }
                guard case .list(let steps)? = job["steps"] else { continue }
                for step in steps where publishes == nil {
                    let what = [step["uses"]?.string, step["run"]?.string].compactMap { $0 }.joined(separator: "\n")
                    guard what.range(of: Self.publishing, options: .regularExpression) != nil else { continue }
                    publishes = step["name"]?.string ?? step["uses"]?.string.map { "Run \($0)" } ?? "Run " + String(what.split(separator: "\n").first ?? "")
                }
            }
        }
        let secrets = names("secrets", in: text), variables = names("vars", in: text)
        var flow = ReleaseWorkflow(path: path, name: file["name"]?.string ?? "", trigger: trigger, tags: tags, secrets: secrets.must, variables: variables.must, usesEnvironment: protected, publishes: publishes)
        flow.optional = secrets.may + variables.may
        return flow
    }

    /// The names a workflow takes from `secrets` or `vars`. `must` are the ones whose value it uses as it is. A name that only has a
    /// fallback (`vars.MODE || 'push'`) or is only compared (`vars.RUNNER == 'mine'`) works without a value, so it is in neither list.
    /// `may` are used as they are too, but the file also asks whether they are empty.
    static func names(_ kind: String, in text: String) -> (must: [String], may: [String]) {
        // GitHub fills in expressions only, so a name in a comment or in plain text means nothing.
        var expressions: [String] = [], conditions: [String] = [], rest: [String] = []
        for line in text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            if let hit = line.matches(of: "^\\s*(?:-\\s+)?if:\\s*(.+)$").first { conditions.append(hit[1]) } else { rest.append(line) }
        }
        expressions = rest.joined(separator: "\n").matches(of: "\\$\\{\\{([\\s\\S]*?)\\}\\}").map { $0[1] }

        var order: [String] = [], used = Set<String>(), asked = Set<String>()
        let before = "((?:!|[=!]=|(?:contains|startsWith|endsWith)\\()\\s*)?", after = "(\\s*(?:\\|\\||&&|[=!]=))?(\\s*(?:''|\"\"))?"
        for (list, isCondition) in [(expressions, false), (conditions, true)] {
            for part in list {
                for hit in part.matches(of: before + "(?<![A-Za-z0-9_.-])\(kind)\\.([A-Za-z_][A-Za-z0-9_-]*)" + after) {
                    let name = hit[2].uppercased()
                    if !order.contains(name) { order.append(name) }
                    if hit[1].isEmpty, hit[3].isEmpty, !isCondition { used.insert(name) }
                    if hit[3].hasSuffix("="), !hit[4].isEmpty { asked.insert(name) }
                }
            }
        }
        let needed = order.filter { used.contains($0) && $0 != "GITHUB_TOKEN" }
        return (needed.filter { !asked.contains($0) }, needed.filter(asked.contains))
    }

    /// Whether the file says anything about betas. One that does not may send a beta to everyone.
    public static func mentionsBetas(_ text: String) -> Bool {
        text.split(separator: "\n").contains { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.range(of: "pre-?release|beta", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Whether this tag starts the workflow. GitHub reads the patterns in order, and a later one with ! takes a tag out again.
    public func starts(on tag: String) -> Bool {
        guard trigger == .tag else { return true }
        var hit = false
        for pattern in tags {
            let out = pattern.hasPrefix("!"), glob = out ? String(pattern.dropFirst()) : pattern
            var rule = ""
            var rest = Substring(glob)
            while let c = rest.first {
                if rest.hasPrefix("**") { rule += ".*"; rest = rest.dropFirst(2); continue }
                switch c {
                case "*": rule += "[^/]*"
                case "?", "+", "[", "]": rule.append(c)
                default: rule += NSRegularExpression.escapedPattern(for: String(c))
                }
                rest = rest.dropFirst()
            }
            if tag.range(of: "^(?:\(rule))$", options: .regularExpression) != nil { hit = !out }
        }
        return hit
    }
}

/// What ships from a repository, and where it goes.
public struct Product: Codable, Hashable, Sendable {
    public var outlets: [Outlet]
    public var workflow: ReleaseWorkflow?
    /// The change log people read. nil when the repository has none.
    public var notesPath: String?
    /// Files that hold the version number, such as package.json.
    public var versionFiles: [String]
    /// What stands before the number in a tag.
    public var tagPrefix: String
    /// Someone looked at it and saved it. Until then Shipdeck keeps its own findings up to date.
    public var isConfirmed: Bool

    public init(outlets: [Outlet] = [Outlet(.github)], workflow: ReleaseWorkflow? = nil, notesPath: String? = nil, versionFiles: [String] = [], tagPrefix: String = "v", isConfirmed: Bool = false) {
        self.outlets = outlets; self.workflow = workflow; self.notesPath = notesPath; self.versionFiles = versionFiles; self.tagPrefix = tagPrefix; self.isConfirmed = isConfirmed
    }
}

/// A place that was found by reading the repository.
public struct FoundOutlet: Codable, Hashable, Identifiable, Sendable {
    public var outlet: Outlet
    public var file: String
    /// Clear enough to use without asking.
    public var isSure: Bool
    public var id: String { outlet.id }
    public init(_ outlet: Outlet, in file: String, isSure: Bool = true) { self.outlet = outlet; self.file = file; self.isSure = isSure }
}

public enum ProductFinder {
    public static let versionFiles = ["package.json", "package-lock.json", "Cargo.toml", "Cargo.lock", "pyproject.toml"]

    /// The files worth reading, from everything in the repository.
    public static func interesting(_ paths: [String]) -> [String] {
        func low(_ p: String) -> String { p.lowercased() }
        func some(_ n: Int, _ fits: (String) -> Bool) -> [String] { Array(paths.filter(fits).sorted { ($0.count, $0) < ($1.count, $1) }.prefix(n)) }
        let vendored = { (p: String) in ["node_modules/", "vendor/", "pods/", "third_party/", "carthage/", "test"].contains { low(p).contains($0) } }
        return some(12) { $0.hasPrefix(".github/workflows/") && ($0.hasSuffix(".yml") || $0.hasSuffix(".yaml")) }
            + ["package.json", "Cargo.toml", "pyproject.toml", "README.md", "readme.md"].filter(paths.contains)
            + some(2) { $0.hasSuffix("Info.plist") && !vendored($0) }
            + some(4) { low($0).range(of: "^scripts?/[^/]*(app|build|release|bundle|package)[^/]*$", options: .regularExpression) != nil }
            + some(3) { $0.hasSuffix(".rb") && ($0.contains("Formula/") || $0.contains("Casks/")) }
    }

    public static func notesPath(_ paths: [String]) -> String? {
        for name in ["changelog.md", "changes.md", "history.md", "release_notes.md", "releases.md"] { if let hit = paths.first(where: { $0.lowercased() == name }) { return hit } }
        return paths.first { $0.lowercased() == "docs/changelog.md" }
    }

    public static func outlets(owner: String, name: String, homepage: String?, files: [String: String]) -> [FoundOutlet] {
        var out: [FoundOutlet] = [FoundOutlet(Outlet(.github), in: "")]
        func add(_ kind: Outlet.Kind, _ address: String, _ file: String, sure: Bool = true) {
            let new = Outlet(kind, address)
            guard new.problem == nil else { return }
            if let at = out.firstIndex(where: { $0.outlet == new }) { if sure { out[at].isSure = true } } else { out.append(FoundOutlet(new, in: file, isSure: sure)) }
        }
        let plain = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let workflows = files.filter { $0.key.hasPrefix(".github/workflows/") }
        let own = Set([homepage.flatMap { URL(string: $0)?.host }, "\(owner.lowercased()).github.io"].compactMap { $0 })

        for (path, raw) in files.sorted(by: { $0.key < $1.key }) {
            let file = String(path.split(separator: "/").last ?? "")
            var text = raw.replacingOccurrences(of: "\\$\\{\\{[^}]*(version|VERSION|ref_name|tag)[^}]*\\}\\}", with: "{version}", options: .regularExpression)
            for hit in text.matches(of: "\\b([A-Z_][A-Z0-9_]*)[:=] *[\"']?(https://[^\\s\"'$]+)") {
                text = text.replacingOccurrences(of: "${\(hit[1])}", with: hit[2]).replacingOccurrences(of: "$\(hit[1])/", with: hit[2] + "/")
            }
            text = text.replacingOccurrences(of: "\\$\\{?[A-Za-z_]*(VERSION|version|TAG)[A-Za-z_]*(#v)?\\}?", with: "{version}", options: .regularExpression)

            for hit in text.matches(of: "https://[^\\s\"'<>()\\\\`,;]+") {
                let address = String(hit[0].split(separator: "?")[0])
                guard !address.contains("$") else { continue }
                guard let url = URL(string: address.replacingOccurrences(of: "{version}", with: "0")), let host = url.host?.lowercased(), !host.hasSuffix("github.com"), !host.hasSuffix("githubusercontent.com") else { continue }
                let last = url.lastPathComponent.lowercased()
                if last.contains("appcast"), last.hasSuffix(".xml") { add(.feed, address, file) }
                else if last.range(of: "\\.(dmg|pkg|zip|exe|msi|msix|appimage|deb|rpm|tar\\.gz|tgz)$", options: .regularExpression) != nil, own.contains(host) || plain(last).contains(plain(name)) { add(.website, address, file) }
            }
            if path.lowercased() == "readme.md" {
                for hit in raw.matches(of: "brew install (?:--cask )?([\\w.@+-]+(?:/[\\w.-]+/[\\w.@+-]+)?)") where plain(hit[1]).contains(plain(name)) { add(.homebrew, hit[1], file) }
            }
        }

        // One download for each page is enough. An address with the version in it says more than one without.
        let sites = out.filter { $0.outlet.kind == .website }
        if sites.contains(where: { $0.outlet.address.contains("{version}") }) { out.removeAll { $0.outlet.kind == .website && !$0.outlet.address.contains("{version}") } }

        for (path, text) in workflows.sorted(by: { $0.key < $1.key }) {
            let file = String(path.split(separator: "/").last ?? "")
            if !out.contains(where: { $0.outlet.kind == .homebrew }) {
                for hit in text.matches(of: "([\\w.-]+)/homebrew-([\\w-]+)") where !["homebrew", "actions"].contains(hit[1].lowercased()) { add(.homebrew, "\(hit[1])/\(hit[2])/\(name.lowercased())", file) }
            }
            if text.range(of: "build-push-action|docker push", options: .regularExpression) != nil {
                for hit in text.matches(of: "(?m)^\\s*(?:-\\s*)?(?:images|tags|image):?\\s*\\|?\\s*(?:docker\\.io/)?([a-z0-9][\\w.-]*/[\\w.-]+)(?::|\\s|$)") where !hit[1].contains(".io/") && !hit[1].hasPrefix("ghcr") { add(.docker, hit[1], file) }
            }
        }
        let all = workflows.values.joined(separator: "\n")
        if let text = files["package.json"], let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let package = json["name"] as? String, json["private"] as? Bool != true {
            add(.npm, package, "package.json", sure: all.range(of: "(npm|pnpm|yarn|bun)[^\\n]* publish|changesets/action", options: .regularExpression) != nil)
        }
        if let text = files["pyproject.toml"], let package = VersionFile.field("name", in: ["project", "tool.poetry"], text) { add(.pypi, package, "pyproject.toml", sure: all.range(of: "pypi|twine|uv publish|poetry publish", options: .regularExpression) != nil) }
        if let text = files["Cargo.toml"], let package = VersionFile.field("name", in: ["package"], text) { add(.crates, package, "Cargo.toml", sure: all.contains("cargo publish")) }
        for (path, _) in files where path.hasSuffix(".rb") && path.contains("/") == true && (path.contains("Formula/") || path.contains("Casks/")) {
            if let tap = name.lowercased().hasPrefix("homebrew-") ? String(name.dropFirst(9)) : nil { add(.homebrew, "\(owner)/\(tap)/\(String(path.split(separator: "/").last ?? "").dropLast(3))", path) }
        }
        if let homepage, !homepage.isEmpty, !out.contains(where: { $0.outlet.kind == .website }) { add(.website, homepage, "the repository’s website", sure: false) }
        return out.sorted { a, b in
            let order = Outlet.Kind.allCases
            return (a.isSure ? 0 : 1, order.firstIndex(of: a.outlet.kind)!, a.outlet.address) < (b.isSure ? 0 : 1, order.firstIndex(of: b.outlet.kind)!, b.outlet.address)
        }
    }
}

extension String {
    /// All matches, each with its groups. A group that took no part is empty.
    func matches(of pattern: String) -> [[String]] {
        guard let rule = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = self as NSString
        return rule.matches(in: self, range: NSRange(location: 0, length: text.length)).map { hit in
            (0..<hit.numberOfRanges).map { hit.range(at: $0).location == NSNotFound ? "" : text.substring(with: hit.range(at: $0)) }
        }
    }
}
