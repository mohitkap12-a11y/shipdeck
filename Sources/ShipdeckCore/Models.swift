import Foundation

// MARK: - Accounts

public struct Account: Codable, Hashable, Identifiable, Sendable {
    public var login: String
    public var name: String?
    public var host: String
    public var avatarURL: URL?

    public var id: String { "\(login)@\(host)" }

    public init(login: String, name: String? = nil, host: String = "github.com", avatarURL: URL? = nil) {
        self.login = login
        self.name = name
        self.host = host
        self.avatarURL = avatarURL
    }

    /// Two letters for the round badge, taken from the name when there is one.
    public var initials: String {
        let words = (name ?? "").split(separator: " ").prefix(2).compactMap(\.first)
        if words.count == 2 { return String(words).uppercased() }
        return String(login.prefix(2)).uppercased()
    }
}

// MARK: - Repositories

public struct Repo: Codable, Hashable, Identifiable, Sendable {
    public var accountID: String
    public var number: Int
    public var owner: String
    public var name: String
    public var ownerIsOrg: Bool
    public var isPrivate: Bool
    public var isFork: Bool
    public var defaultBranch: String
    public var pushedAt: Date?
    public var webURL: URL
    public var canAdmin: Bool
    public var canPush: Bool

    public var id: String { "\(accountID)/\(owner)/\(name)" }
    public var fullName: String { "\(owner)/\(name)" }
    public var path: String { "/repos/\(owner)/\(name)" }

    public init(
        accountID: String, number: Int, owner: String, name: String, ownerIsOrg: Bool = false,
        isPrivate: Bool = false, isFork: Bool = false, defaultBranch: String = "main", pushedAt: Date? = nil,
        webURL: URL, canAdmin: Bool = true, canPush: Bool = true
    ) {
        self.accountID = accountID
        self.number = number
        self.owner = owner
        self.name = name
        self.ownerIsOrg = ownerIsOrg
        self.isPrivate = isPrivate
        self.isFork = isFork
        self.defaultBranch = defaultBranch
        self.pushedAt = pushedAt
        self.webURL = webURL
        self.canAdmin = canAdmin
        self.canPush = canPush
    }
}

// MARK: - Pull requests

public enum PullState: String, Codable, Hashable, Sendable {
    case open, draft, merged, closed

    public var isOpen: Bool { self == .open || self == .draft }
    public var label: String {
        switch self {
        case .open: "Open"
        case .draft: "Draft"
        case .merged: "Merged"
        case .closed: "Closed"
        }
    }
}

public struct PullRequest: Codable, Hashable, Identifiable, Sendable {
    public var repoID: String
    public var number: Int
    public var nodeID: String
    public var title: String
    public var body: String?
    public var state: PullState
    public var authorLogin: String
    public var branch: String
    public var base: String
    public var headSHA: String
    public var createdAt: Date
    public var updatedAt: Date
    public var closedAt: Date?
    public var webURL: URL

    public var id: String { "\(repoID)#\(number)" }

    /// The coding agent that made the change, or the person's login.
    public var author: String { Agent.detect(login: authorLogin, branch: branch)?.name ?? authorLogin }

    public init(
        repoID: String, number: Int, nodeID: String = "", title: String, body: String? = nil, state: PullState,
        authorLogin: String, branch: String, base: String = "main", headSHA: String, createdAt: Date,
        updatedAt: Date, closedAt: Date? = nil, webURL: URL
    ) {
        self.repoID = repoID
        self.number = number
        self.nodeID = nodeID
        self.title = title
        self.body = body
        self.state = state
        self.authorLogin = authorLogin
        self.branch = branch
        self.base = base
        self.headSHA = headSHA
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.webURL = webURL
    }
}

/// Facts that only the single pull request call returns.
public struct PullDetail: Hashable, Sendable {
    public var additions: Int
    public var deletions: Int
    public var changedFiles: Int
    /// GitHub works this out in the background, so it is nil for a moment after a push.
    public var mergeable: Bool?
    public var mergeableState: String?
    public var autoMerge: Bool
    public var html: String?
    public var labels: [RepoLabel] = []
    public var assignees: [String] = []
    public var requested: [String] = []
    public var reactions = Reactions()
    /// The repository the branch lives in. Different from the base for a fork.
    public var headRepo: String?

    public init(additions: Int, deletions: Int, changedFiles: Int, mergeable: Bool?, mergeableState: String?, autoMerge: Bool) {
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.mergeable = mergeable
        self.mergeableState = mergeableState
        self.autoMerge = autoMerge
    }
}

/// Coding agents are recognised by the branch prefix or bot account they use.
public struct Agent: Hashable, Sendable {
    public var name: String

    public static func detect(login: String, branch: String) -> Agent? {
        let prefixes: [(String, String)] = [
            ("claude/", "Claude Code"), ("codex/", "Codex"), ("cursor/", "Cursor"), ("copilot/", "Copilot"),
            ("devin/", "Devin"), ("jules/", "Jules"), ("gemini/", "Gemini"),
        ]
        let b = branch.lowercased()
        if let hit = prefixes.first(where: { b.hasPrefix($0.0) }) { return Agent(name: hit.1) }

        let bots: [String: String] = [
            "copilot": "Copilot", "claude[bot]": "Claude Code", "cursor[bot]": "Cursor",
            "devin-ai-integration[bot]": "Devin", "google-labs-jules[bot]": "Jules",
            "chatgpt-codex-connector[bot]": "Codex", "dependabot[bot]": "Dependabot",
            "renovate[bot]": "Renovate", "github-actions[bot]": "GitHub Actions",
        ]
        return bots[login.lowercased()].map(Agent.init(name:))
    }
}

// MARK: - Actions

public enum CheckState: String, Codable, Hashable, Sendable {
    case waiting, running, passed, failed, skipped, cancelled

    public var isLive: Bool { self == .waiting || self == .running }

    /// Maps GitHub's `status` and `conclusion` pair to one state.
    public init(status: String?, conclusion: String?) {
        switch status {
        case "completed":
            switch conclusion {
            case "success", "neutral": self = .passed
            case "skipped": self = .skipped
            case "cancelled", "stale": self = .cancelled
            default: self = .failed // failure, timed_out, startup_failure, action_required
            }
        case "in_progress": self = .running
        default: self = .waiting // queued, requested, waiting, pending
        }
    }

    public var label: String {
        switch self {
        case .waiting: "Waiting"
        case .running: "Running"
        case .passed: "Passed"
        case .failed: "Failed"
        case .skipped: "Skipped"
        case .cancelled: "Cancelled"
        }
    }
}

public struct WorkflowRun: Codable, Hashable, Identifiable, Sendable {
    public var repoID: String
    public var number: Int
    public var workflowID: Int
    public var attempt: Int
    public var name: String
    public var title: String
    public var branch: String
    public var headSHA: String
    public var event: String
    public var pulls: [Int]
    public var state: CheckState
    public var startedAt: Date
    public var updatedAt: Date
    public var webURL: URL

    public var id: String { "\(repoID)/runs/\(number)" }
    public var finishedAt: Date? { state.isLive ? nil : updatedAt }
    public var duration: TimeInterval? { finishedAt.map { max(0, $0.timeIntervalSince(startedAt)) } }

    public init(
        repoID: String, number: Int, workflowID: Int, attempt: Int = 1, name: String, title: String = "", branch: String,
        headSHA: String, event: String = "pull_request", pulls: [Int] = [], state: CheckState, startedAt: Date,
        updatedAt: Date, webURL: URL
    ) {
        self.repoID = repoID
        self.number = number
        self.workflowID = workflowID
        self.attempt = attempt
        self.name = name
        self.title = title
        self.branch = branch
        self.headSHA = headSHA
        self.event = event
        self.pulls = pulls
        self.state = state
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.webURL = webURL
    }

    /// A run belongs to a pull request when GitHub says so, or when the commit or branch matches.
    public func belongs(to pull: PullRequest) -> Bool {
        guard repoID == pull.repoID else { return false }
        if headSHA == pull.headSHA { return true }
        return pulls.contains(pull.number)
    }
}

public struct Step: Codable, Hashable, Sendable {
    public var number: Int
    public var name: String
    public var state: CheckState

    public init(number: Int, name: String, state: CheckState) {
        self.number = number
        self.name = name
        self.state = state
    }
}

public struct Job: Codable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var state: CheckState
    public var startedAt: Date?
    public var completedAt: Date?
    public var steps: [Step]
    public var webURL: URL?

    public init(id: Int, name: String, state: CheckState, startedAt: Date? = nil, completedAt: Date? = nil, steps: [Step] = [], webURL: URL? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.steps = steps
        self.webURL = webURL
    }

    public var currentStep: Step? { steps.first { $0.state == .running } ?? steps.last { !$0.state.isLive } }

    /// How far along the steps are, from 0 to 1.
    public var progress: Double {
        switch state {
        case .waiting: return 0
        case .running:
            guard !steps.isEmpty else { return 0.05 }
            return Double(steps.filter { !$0.state.isLive }.count) / Double(steps.count)
        default: return 1
        }
    }

    public func duration(at now: Date) -> TimeInterval? {
        guard let startedAt, state != .waiting else { return nil }
        return max(0, (completedAt ?? now).timeIntervalSince(startedAt))
    }
}

/// A check reported by an app other than GitHub Actions, such as Vercel.
public struct ExternalCheck: Codable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var app: String
    public var state: CheckState
    public var webURL: URL?
    public var title: String?
    /// What the app reports, in Markdown.
    public var summary: String?

    public init(id: Int, name: String, app: String, state: CheckState, webURL: URL? = nil, title: String? = nil, summary: String? = nil) {
        self.title = title
        self.summary = summary
        self.id = id
        self.name = name
        self.app = app
        self.state = state
        self.webURL = webURL
    }
}

// MARK: - Activity

public struct TimelineItem: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case opened, commit, comment, approved, changesRequested, reviewed, merged, closed, reopened, ready, forcePush
        case draft, labeled, unlabeled, assigned, unassigned, reviewRequested, renamed, mentioned, branchDeleted, branchRestored, dismissed, autoMerge, other
    }

    public var id: String
    public var kind: Kind
    public var actor: String
    public var date: Date
    public var text: String?
    public var sha: String?
    /// GitHub's own rendering of `text`.
    public var html: String?
    /// The account behind `actor`, which can be the name of a coding agent.
    public var login: String?
    /// The number of the comment or review, for editing, reacting and line comments.
    public var commentID: Int?
    public var reactions: Reactions?

    public init(id: String, kind: Kind, actor: String, date: Date, text: String? = nil, sha: String? = nil, html: String? = nil, login: String? = nil, commentID: Int? = nil, reactions: Reactions? = nil) {
        self.html = html
        self.login = login
        self.commentID = commentID
        self.reactions = reactions
        self.id = id
        self.kind = kind
        self.actor = actor
        self.date = date
        self.text = text
        self.sha = sha
    }

    public var action: String {
        switch kind {
        case .opened: "opened this"
        case .commit: "pushed a commit"
        case .comment: "commented"
        case .approved: "approved these changes"
        case .changesRequested: "requested changes"
        case .reviewed: "left a review"
        case .merged: "merged this"
        case .closed: "closed this"
        case .reopened: "reopened this"
        case .ready: "marked this ready for review"
        case .forcePush: "force-pushed the branch"
        case .draft: "turned this back into a draft"
        case .labeled: "added the label"
        case .unlabeled: "removed the label"
        case .assigned: "assigned"
        case .unassigned: "unassigned"
        case .reviewRequested: "asked for a review from"
        case .renamed: "changed the title to"
        case .mentioned: "mentioned this in"
        case .branchDeleted: "deleted the branch"
        case .branchRestored: "restored the branch"
        case .dismissed: "dismissed a review"
        case .autoMerge: "turned on auto-merge"
        case .other: "updated this"
        }
    }
}

/// Something that changed between two syncs, shown in the live feed and as notifications.
public struct DeckEvent: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case pullOpened, pullMerged, pullClosed, runStarted, runPassed, runFailed, runCancelled, shipped, shipStopped
    }

    public var kind: Kind
    public var date: Date
    public var repoID: String
    public var repoName: String
    public var pull: Int?
    public var runID: String?
    public var title: String
    public var detail: String

    public var id: String { "\(kind.rawValue)|\(repoID)|\(pull ?? 0)|\(runID ?? "")|\(Int(date.timeIntervalSince1970))" }
    /// Run starts show in the live view but would be noise as notifications.
    public var isNotable: Bool { kind != .runStarted && kind != .runCancelled }

    public init(kind: Kind, date: Date, repoID: String, repoName: String, pull: Int?, runID: String? = nil, title: String, detail: String) {
        self.kind = kind
        self.date = date
        self.repoID = repoID
        self.repoName = repoName
        self.pull = pull
        self.runID = runID
        self.title = title
        self.detail = detail
    }
}
