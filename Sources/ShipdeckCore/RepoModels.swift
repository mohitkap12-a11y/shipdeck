import Foundation

// What a repository holds besides pull requests and runs.

public struct RepoLabel: Hashable, Identifiable, Sendable {
    public var name: String
    /// Six hex digits, without a hash.
    public var color: String
    public var about: String?
    public var id: String { name }
    public init(name: String, color: String, about: String? = nil) { self.name = name; self.color = color; self.about = about }
}

public struct Issue: Hashable, Identifiable, Sendable {
    public var repoID: String
    public var number: Int
    public var title: String
    public var body: String?
    public var html: String?
    public var isOpen: Bool
    /// GitHub closes an issue as completed or as not planned.
    public var isNotPlanned: Bool
    public var author: String
    public var labels: [RepoLabel]
    public var assignees: [String]
    public var comments: Int
    public var reactions: Reactions
    public var createdAt: Date
    public var updatedAt: Date
    public var closedAt: Date?
    public var webURL: URL
    public var id: String { "\(repoID)#\(number)" }

    public init(
        repoID: String, number: Int, title: String, body: String? = nil, html: String? = nil, isOpen: Bool = true, isNotPlanned: Bool = false, author: String, labels: [RepoLabel] = [],
        assignees: [String] = [], comments: Int = 0, reactions: Reactions = .init(), createdAt: Date, updatedAt: Date, closedAt: Date? = nil, webURL: URL
    ) {
        self.repoID = repoID
        self.number = number
        self.title = title
        self.body = body
        self.html = html
        self.isOpen = isOpen
        self.isNotPlanned = isNotPlanned
        self.author = author
        self.labels = labels
        self.assignees = assignees
        self.comments = comments
        self.reactions = reactions
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.webURL = webURL
    }
}

/// How many people reacted, by GitHub's name for the emoji.
public struct Reactions: Codable, Hashable, Sendable {
    public var counts: [String: Int]
    public static let all: [(name: String, emoji: String)] = [
        ("+1", "👍"), ("-1", "👎"), ("laugh", "😄"), ("hooray", "🎉"), ("confused", "😕"), ("heart", "❤️"), ("rocket", "🚀"), ("eyes", "👀"),
    ]
    public var shown: [(name: String, emoji: String, count: Int)] { Self.all.compactMap { r in (counts[r.name] ?? 0) > 0 ? (r.name, r.emoji, counts[r.name]!) : nil } }
    public init(_ counts: [String: Int] = [:]) { self.counts = counts }
}

public struct Commit: Hashable, Identifiable, Sendable {
    public var sha: String
    public var message: String
    public var author: String
    public var date: Date
    public var parents: [String]
    public var isVerified: Bool
    public var id: String { sha }
    public var title: String { String(message.prefix { $0 != "\n" }) }
    public var text: String { message.drop { $0 != "\n" }.trimmingCharacters(in: .whitespacesAndNewlines) }

    public init(sha: String, message: String, author: String, date: Date, parents: [String] = [], isVerified: Bool = false) {
        self.sha = sha
        self.message = message
        self.author = author
        self.date = date
        self.parents = parents
        self.isVerified = isVerified
    }
}

public struct FileChange: Hashable, Identifiable, Sendable {
    public enum Status: String, Hashable, Sendable { case added, removed, modified, renamed, copied, changed, unchanged }
    public var path: String
    public var oldPath: String?
    public var status: Status
    public var additions: Int
    public var deletions: Int
    /// Missing for binary files and for very large changes.
    public var patch: String?
    public var id: String { path }

    public init(path: String, oldPath: String? = nil, status: Status = .modified, additions: Int, deletions: Int, patch: String?) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.patch = patch
    }
}

public struct CommitDetail: Hashable, Sendable {
    public var commit: Commit
    public var files: [FileChange]
    public init(commit: Commit, files: [FileChange]) { self.commit = commit; self.files = files }
}

/// A conversation on a line of code.
public struct ReviewThread: Hashable, Identifiable, Sendable {
    public struct Comment: Hashable, Identifiable, Sendable {
        public var id: Int
        public var author: String
        public var login: String
        public var text: String
        public var html: String
        public var date: Date
        public init(id: Int, author: String, login: String, text: String, html: String, date: Date) {
            self.id = id; self.author = author; self.login = login; self.text = text; self.html = html; self.date = date
        }
    }
    public var id: String
    public var path: String
    public var line: Int?
    /// True when the line is on the old side, which means it was removed.
    public var isOldSide: Bool
    public var isResolved: Bool
    public var isOutdated: Bool
    /// The review these comments were sent with.
    public var reviewID: Int?
    public var hunk: String
    public var comments: [Comment]

    public init(id: String, path: String, line: Int?, isOldSide: Bool = false, isResolved: Bool = false, isOutdated: Bool = false, reviewID: Int? = nil, hunk: String = "", comments: [Comment]) {
        self.id = id
        self.path = path
        self.line = line
        self.isOldSide = isOldSide
        self.isResolved = isResolved
        self.isOutdated = isOutdated
        self.reviewID = reviewID
        self.hunk = hunk
        self.comments = comments
    }
}

/// A line comment that waits to be sent with a review.
public struct DraftComment: Hashable, Identifiable, Sendable {
    public var id: String { "\(path):\(isOldSide ? "L" : "R")\(line)" }
    public var path: String
    public var line: Int
    public var isOldSide: Bool
    public var text: String
    public init(path: String, line: Int, isOldSide: Bool, text: String) { self.path = path; self.line = line; self.isOldSide = isOldSide; self.text = text }
}

public enum Verdict: String, CaseIterable, Sendable {
    case comment = "COMMENT", approve = "APPROVE", requestChanges = "REQUEST_CHANGES"
}

public struct Reviewer: Hashable, Identifiable, Sendable {
    public enum State: Hashable, Sendable { case waiting, commented, approved, changesRequested }
    public var login: String
    public var state: State
    public var id: String { login }
    public init(login: String, state: State) { self.login = login; self.state = state }
}

public struct Conversation: Sendable {
    public var items: [TimelineItem]
    public var reviewers: [Reviewer]
}

public struct Branch: Hashable, Identifiable, Sendable {
    public var name: String
    public var sha: String
    public var isProtected: Bool
    public var id: String { name }
    public init(name: String, sha: String, isProtected: Bool = false) { self.name = name; self.sha = sha; self.isProtected = isProtected }
}

public struct TreeItem: Hashable, Identifiable, Sendable {
    public var path: String
    public var isFolder: Bool
    public var size: Int?
    public var id: String { path }
    public var name: String { String(path.split(separator: "/").last ?? "") }
    public init(path: String, isFolder: Bool, size: Int? = nil) { self.path = path; self.isFolder = isFolder; self.size = size }
}

public struct FileBody: Hashable, Sendable {
    public var path: String
    public var sha: String
    public var data: Data
    /// GitHub's rendering, for Markdown files.
    public var html: String?
    public init(path: String, sha: String, data: Data, html: String? = nil) { self.path = path; self.sha = sha; self.data = data; self.html = html }

    public var text: String? { data.contains(0) ? nil : String(data: data, encoding: .utf8) }
    public var isPicture: Bool { ["png", "jpg", "jpeg", "gif", "webp", "svg", "icns", "ico", "heic", "tiff", "bmp"].contains((path.split(separator: ".").last ?? "").lowercased()) }
}

public struct PublishedRelease: Hashable, Identifiable, Sendable {
    public struct Asset: Hashable, Identifiable, Sendable {
        public var id: Int
        public var name: String
        public var size: Int
        public var downloads: Int
        public init(id: Int, name: String, size: Int, downloads: Int) { self.id = id; self.name = name; self.size = size; self.downloads = downloads }
    }
    public var id: Int
    public var tag: String
    public var name: String
    public var text: String
    public var html: String?
    public var author: String
    public var date: Date
    public var isDraft: Bool
    public var isPrerelease: Bool
    public var assets: [Asset]
    public init(id: Int, tag: String, name: String, text: String, html: String? = nil, author: String, date: Date, isDraft: Bool = false, isPrerelease: Bool = false, assets: [Asset] = []) {
        self.id = id
        self.tag = tag
        self.name = name
        self.text = text
        self.html = html
        self.author = author
        self.date = date
        self.isDraft = isDraft
        self.isPrerelease = isPrerelease
        self.assets = assets
    }
}

public struct Workflow: Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var path: String
    public var isActive: Bool
    public init(id: Int, name: String, path: String, isActive: Bool = true) { self.id = id; self.name = name; self.path = path; self.isActive = isActive }
}

public struct Artifact: Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var size: Int
    public var isExpired: Bool
    public init(id: Int, name: String, size: Int, isExpired: Bool = false) { self.id = id; self.name = name; self.size = size; self.isExpired = isExpired }
}

/// Where a github.com address leads inside the app.
public enum GitHubPlace: Hashable, Sendable {
    case repo(String), number(String, Int), commit(String, String), run(String, Int), file(String, String), issues(String), pulls(String), actions(String), releases(String), commits(String)

    public init?(_ url: URL, hosts: Set<String>) {
        guard let host = url.host?.lowercased(), hosts.contains(host.replacingOccurrences(of: "www.", with: "")) else { return nil }
        let p = url.path.split(separator: "/").map(String.init)
        guard p.count >= 2 else { return nil }
        let repo = "\(p[0])/\(p[1])"
        guard p.count > 2 else { self = .repo(repo); return }
        switch (p[2], p.count > 3 ? p[3] : nil) {
        case ("pull", let n?), ("issues", let n?): if let n = Int(n) { self = p.count > 5 && p[4] == "commits" ? .commit(repo, p[5]) : .number(repo, n) } else { return nil }
        case ("commit", let sha?): self = .commit(repo, sha)
        case ("actions", "runs"?) where p.count > 4: if let n = Int(p[4]) { self = .run(repo, n) } else { return nil }
        case ("blob", _?) where p.count > 4: self = .file(repo, p[4...].joined(separator: "/"))
        case ("issues", nil): self = .issues(repo)
        case ("pulls", nil): self = .pulls(repo)
        case ("actions", _): self = .actions(repo)
        case ("releases", _): self = .releases(repo)
        case ("commits", _): self = .commits(repo)
        case ("tree", _): self = .repo(repo)
        default: return nil
        }
    }
}

/// A repository's files by folder, folders first.
public struct TreeIndex: Hashable, Sendable {
    public var children: [String: [TreeItem]] = [:]
    public var files: [String] = []

    public init(_ items: [TreeItem]) {
        for item in items {
            children[item.path.split(separator: "/").dropLast().joined(separator: "/"), default: []].append(item)
            if !item.isFolder { files.append(item.path) }
        }
        for key in children.keys { children[key]?.sort { $0.isFolder != $1.isFolder ? $0.isFolder : $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    public var readme: String? { children[""]?.first { !$0.isFolder && $0.name.lowercased().hasPrefix("readme") }?.path }

    /// Files whose path contains the letters in order. Hits in the name come first.
    public func find(_ words: String, limit: Int = 200) -> [String] {
        let want = Array(words.lowercased().filter { !$0.isWhitespace })
        guard !want.isEmpty else { return [] }
        var hits: [(String, Int)] = []
        for path in files {
            let lower = path.lowercased(), name = lower.split(separator: "/").last ?? ""
            if name.contains(String(want)) { hits.append((path, name.hasPrefix(String(want)) ? 0 : 1)); continue }
            if lower.contains(String(want)) { hits.append((path, 2)); continue }
            var i = 0
            for c in lower where i < want.count && c == want[i] { i += 1 }
            if i == want.count { hits.append((path, 3)) }
        }
        return hits.sorted { ($0.1, $0.0.count, $0.0) < ($1.1, $1.0.count, $1.0) }.prefix(limit).map(\.0)
    }
}
