import Foundation

// Raw shapes of GitHub's answers. They stay inside this file and turn into the
// types in Models.swift before anything else sees them.

struct UserDTO: Decodable, Sendable { var login: String; var name: String?; var avatarUrl: URL?; var type: String? }

struct RepoDTO: Decodable, Sendable {
    struct Permissions: Decodable, Sendable { var admin: Bool?; var push: Bool? }
    var id: Int
    var name: String
    var owner: UserDTO
    var `private`: Bool
    var fork: Bool
    var archived: Bool?
    var disabled: Bool?
    var defaultBranch: String
    var pushedAt: Date?
    var htmlUrl: URL
    var permissions: Permissions?

    func model(_ account: Account) -> Repo {
        Repo(
            accountID: account.id, number: id, owner: owner.login, name: name, ownerIsOrg: owner.type == "Organization",
            isPrivate: `private`, isFork: fork, defaultBranch: defaultBranch, pushedAt: pushedAt, webURL: htmlUrl,
            canAdmin: permissions?.admin ?? false, canPush: permissions?.push ?? false
        )
    }
}

struct PullDTO: Decodable, Sendable {
    struct Ref: Decodable, Sendable { var ref: String; var sha: String }
    struct AutoMerge: Decodable, Sendable { var mergeMethod: String? }
    var number: Int
    var nodeId: String
    var title: String
    var body: String?
    var state: String
    var draft: Bool?
    var user: UserDTO?
    var head: Ref
    var base: Ref
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?
    var mergedAt: Date?
    var htmlUrl: URL
    var additions: Int?
    var deletions: Int?
    var changedFiles: Int?
    var mergeable: Bool?
    var mergeableState: String?
    var autoMerge: AutoMerge?

    func model(_ repo: Repo) -> PullRequest {
        let s: PullState = mergedAt != nil ? .merged : state == "closed" ? .closed : draft == true ? .draft : .open
        return PullRequest(
            repoID: repo.id, number: number, nodeID: nodeId, title: title, body: body, state: s,
            authorLogin: user?.login ?? "ghost", branch: head.ref, base: base.ref, headSHA: head.sha,
            createdAt: createdAt, updatedAt: updatedAt, closedAt: mergedAt ?? closedAt, webURL: htmlUrl
        )
    }

    var detail: PullDetail {
        PullDetail(
            additions: additions ?? 0, deletions: deletions ?? 0, changedFiles: changedFiles ?? 0,
            mergeable: mergeable, mergeableState: mergeableState, autoMerge: autoMerge != nil
        )
    }
}

struct RunsDTO: Decodable, Sendable { var workflowRuns: [RunDTO] }

struct RunDTO: Decodable, Sendable {
    struct Pull: Decodable, Sendable { var number: Int }
    var id: Int
    var workflowId: Int
    var runAttempt: Int?
    var name: String?
    var displayTitle: String?
    var headBranch: String?
    var headSha: String
    var event: String
    var status: String?
    var conclusion: String?
    var pullRequests: [Pull]?
    var createdAt: Date
    var runStartedAt: Date?
    var updatedAt: Date
    var htmlUrl: URL

    func model(_ repo: Repo) -> WorkflowRun {
        WorkflowRun(
            repoID: repo.id, number: id, workflowID: workflowId, attempt: runAttempt ?? 1, name: name ?? "Workflow",
            title: displayTitle ?? "", branch: headBranch ?? "", headSHA: headSha, event: event,
            pulls: (pullRequests ?? []).map(\.number), state: CheckState(status: status, conclusion: conclusion),
            startedAt: runStartedAt ?? createdAt, updatedAt: updatedAt, webURL: htmlUrl
        )
    }
}

struct JobsDTO: Decodable, Sendable { var jobs: [JobDTO] }

struct JobDTO: Decodable, Sendable {
    struct StepDTO: Decodable, Sendable { var number: Int; var name: String; var status: String?; var conclusion: String? }
    var id: Int
    var name: String
    var status: String?
    var conclusion: String?
    var startedAt: Date?
    var completedAt: Date?
    var htmlUrl: URL?
    var steps: [StepDTO]?

    var model: Job {
        Job(
            id: id, name: name, state: CheckState(status: status, conclusion: conclusion), startedAt: startedAt, completedAt: completedAt,
            steps: (steps ?? []).map { Step(number: $0.number, name: $0.name, state: CheckState(status: $0.status, conclusion: $0.conclusion)) },
            webURL: htmlUrl
        )
    }
}

struct CheckRunsDTO: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        struct App: Decodable, Sendable { var slug: String?; var name: String? }
        var id: Int
        var name: String
        var status: String?
        var conclusion: String?
        var htmlUrl: URL?
        var app: App?
    }
    var checkRuns: [Item]
}

struct TimelineDTO: Decodable, Sendable {
    struct Person: Decodable, Sendable { var login: String?; var name: String? }
    var event: String?
    var id: Int?
    var sha: String?
    var message: String?
    var body: String?
    var state: String?
    var actor: Person?
    var user: Person?
    var author: Person?
    var committer: CommitDate?
    var createdAt: Date?
    var submittedAt: Date?
    var commitId: String?

    struct CommitDate: Decodable, Sendable { var date: Date? }

    func model(index: Int, commitAuthor: String) -> TimelineItem? {
        let who = actor?.login ?? user?.login ?? author?.login ?? author?.name ?? "Someone"
        func item(_ kind: TimelineItem.Kind, _ date: Date?, by name: String? = nil, text: String? = nil, sha: String? = nil) -> TimelineItem? {
            guard let date else { return nil }
            return TimelineItem(id: "\(event ?? "")-\(id.map(String.init) ?? sha ?? String(index))", kind: kind, actor: name ?? Agent.detect(login: who, branch: "")?.name ?? who, date: date, text: text, sha: sha)
        }
        let words = body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = words?.isEmpty == false ? words : nil

        switch event {
        case "committed":
            let title = message?.split(separator: "\n").first.map(String.init)
            return item(.commit, committer?.date, by: commitAuthor, text: title, sha: sha)
        case "commented": return item(.comment, createdAt, text: text)
        case "reviewed":
            switch state?.lowercased() {
            case "approved": return item(.approved, submittedAt, text: text)
            case "changes_requested": return item(.changesRequested, submittedAt, text: text)
            default: return text == nil ? nil : item(.reviewed, submittedAt, text: text)
            }
        case "merged": return item(.merged, createdAt)
        case "closed": return item(.closed, createdAt)
        case "reopened": return item(.reopened, createdAt)
        case "ready_for_review": return item(.ready, createdAt)
        case "head_ref_force_pushed": return item(.forcePush, createdAt)
        default: return nil
        }
    }
}

// MARK: - Calls

public enum MergeMethod: String, CaseIterable, Codable, Sendable {
    case squash, merge, rebase
    public var label: String {
        switch self {
        case .squash: "Squash and merge"
        case .merge: "Merge commit"
        case .rebase: "Rebase and merge"
        }
    }
}

extension GitHubClient {
    public func me() async throws -> Account {
        let user = try await get("/user", as: UserDTO.self).value
        return Account(login: user.login, name: user.name, host: host, avatarURL: user.avatarUrl)
    }

    public func repos(_ account: Account, page: Int = 1) async throws -> Fetched<[Repo]> {
        let f = try await get("/user/repos", query: [
            "sort": "pushed", "per_page": "100", "page": String(page), "affiliation": "owner,collaborator,organization_member",
        ], as: [RepoDTO].self)
        return Fetched(value: f.value.filter { $0.archived != true && $0.disabled != true }.map { $0.model(account) }, changed: f.changed)
    }

    public func openPulls(_ repo: Repo) async throws -> Fetched<[PullRequest]> {
        let f = try await get("\(repo.path)/pulls", query: ["state": "open", "per_page": "100", "sort": "updated", "direction": "desc"], as: [PullDTO].self)
        return Fetched(value: f.value.map { $0.model(repo) }, changed: f.changed)
    }

    public func pastPulls(_ repo: Repo) async throws -> Fetched<[PullRequest]> {
        let f = try await get("\(repo.path)/pulls", query: ["state": "closed", "per_page": "50", "sort": "updated", "direction": "desc"], as: [PullDTO].self)
        return Fetched(value: f.value.map { $0.model(repo) }, changed: f.changed)
    }

    public func pull(_ repo: Repo, _ number: Int) async throws -> (PullRequest, PullDetail) {
        let p = try await get("\(repo.path)/pulls/\(number)", as: PullDTO.self).value
        return (p.model(repo), p.detail)
    }

    public func runs(_ repo: Repo) async throws -> Fetched<[WorkflowRun]> {
        let f = try await get("\(repo.path)/actions/runs", query: ["per_page": "30"], as: RunsDTO.self)
        return Fetched(value: f.value.workflowRuns.map { $0.model(repo) }, changed: f.changed)
    }

    public func runs(_ repo: Repo, sha: String) async throws -> [WorkflowRun] {
        try await get("\(repo.path)/actions/runs", query: ["per_page": "30", "head_sha": sha], as: RunsDTO.self).value.workflowRuns.map { $0.model(repo) }
    }

    public func jobs(_ repo: Repo, run: Int) async throws -> Fetched<[Job]> {
        let f = try await get("\(repo.path)/actions/runs/\(run)/jobs", query: ["per_page": "100", "filter": "latest"], as: JobsDTO.self)
        return Fetched(value: f.value.jobs.map(\.model), changed: f.changed)
    }

    /// Checks from anything that isn't GitHub Actions, whose jobs are already covered by `jobs`.
    public func externalChecks(_ repo: Repo, sha: String) async throws -> [ExternalCheck] {
        try await get("\(repo.path)/commits/\(sha)/check-runs", query: ["per_page": "100", "filter": "latest"], as: CheckRunsDTO.self).value.checkRuns
            .filter { $0.app?.slug != "github-actions" }
            .map { ExternalCheck(id: $0.id, name: $0.name, app: $0.app?.name ?? "", state: CheckState(status: $0.status, conclusion: $0.conclusion), webURL: $0.htmlUrl) }
    }

    /// Newest first, ending with the moment the pull request was opened.
    public func timeline(_ repo: Repo, _ pull: PullRequest) async throws -> [TimelineItem] {
        let raw = try await get("\(repo.path)/issues/\(pull.number)/timeline", query: ["per_page": "100"], as: [TimelineDTO].self).value
        let agent = Agent.detect(login: pull.authorLogin, branch: pull.branch)?.name
        var items = raw.enumerated().compactMap { i, e in e.model(index: i, commitAuthor: agent ?? e.author?.name ?? pull.authorLogin) }
        // A merge also reports "closed" in the same second. One line is enough.
        if items.contains(where: { $0.kind == .merged }) { items.removeAll { $0.kind == .closed } }
        items.append(TimelineItem(id: "opened", kind: .opened, actor: pull.author, date: pull.createdAt))
        return items.sorted { $0.date > $1.date }
    }

    /// The last lines before the error in a job's log.
    public func failureExcerpt(_ repo: Repo, job: Int) async throws -> String {
        LogExcerpt.make(from: try await text("\(repo.path)/actions/jobs/\(job)/logs"))
    }

    // MARK: Changes. The app asks before every one that can't simply be repeated.

    public func merge(_ repo: Repo, _ pull: PullRequest, method: MergeMethod) async throws {
        // Sending the commit makes GitHub refuse if someone pushed after you looked.
        try await send("PUT", "\(repo.path)/pulls/\(pull.number)/merge", body: .object([
            "merge_method": .string(method.rawValue), "sha": .string(pull.headSHA),
        ]))
    }

    public func setAutoMerge(_ pull: PullRequest, on: Bool, method: MergeMethod) async throws {
        if on {
            try await graphQL(
                "mutation($id: ID!, $method: PullRequestMergeMethod!) { enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: $method}) { clientMutationId } }",
                variables: ["id": .string(pull.nodeID), "method": .string(method.rawValue.uppercased())]
            )
        } else {
            try await graphQL(
                "mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id}) { clientMutationId } }",
                variables: ["id": .string(pull.nodeID)]
            )
        }
    }

    public func markReady(_ pull: PullRequest) async throws {
        try await graphQL(
            "mutation($id: ID!) { markPullRequestReadyForReview(input: {pullRequestId: $id}) { clientMutationId } }",
            variables: ["id": .string(pull.nodeID)]
        )
    }

    public func setPull(_ repo: Repo, _ number: Int, open: Bool) async throws {
        try await send("PATCH", "\(repo.path)/pulls/\(number)", body: .object(["state": .string(open ? "open" : "closed")]))
    }

    public func approve(_ repo: Repo, _ pull: PullRequest) async throws {
        try await send("POST", "\(repo.path)/pulls/\(pull.number)/reviews", body: .object([
            "event": .string("APPROVE"), "commit_id": .string(pull.headSHA),
        ]))
    }

    public func comment(_ repo: Repo, _ number: Int, text: String) async throws {
        try await send("POST", "\(repo.path)/issues/\(number)/comments", body: .object(["body": .string(text)]))
    }

    public func rerunFailed(_ repo: Repo, run: Int) async throws {
        try await send("POST", "\(repo.path)/actions/runs/\(run)/rerun-failed-jobs")
    }

    public func rerunJob(_ repo: Repo, job: Int) async throws {
        try await send("POST", "\(repo.path)/actions/jobs/\(job)/rerun")
    }

    public func cancel(_ repo: Repo, run: Int) async throws {
        try await send("POST", "\(repo.path)/actions/runs/\(run)/cancel")
    }
}

public enum LogExcerpt {
    /// Each log line starts with a timestamp. Drops it, finds the first error, and keeps the lines around it.
    public static func make(from log: String, lines count: Int = 6) -> String {
        let lines = log.split(whereSeparator: \.isNewline).map { line -> String in
            var text = Substring(line)
            if let space = text.firstIndex(of: " "), text[..<space].hasSuffix("Z"), text.first?.isNumber == true {
                text = text[text.index(after: space)...]
            }
            return stripColors(String(text))
        }
        guard let hit = lines.firstIndex(where: { $0.hasPrefix("##[error]") }) else {
            return lines.suffix(count).joined(separator: "\n")
        }
        let isNoise: (String) -> Bool = { $0.hasPrefix("##[") && !$0.hasPrefix("##[error]") }
        let before = lines[..<hit].filter { !isNoise($0) && !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(count - 1)
        return (before + [lines[hit].replacingOccurrences(of: "##[error]", with: "")]).joined(separator: "\n")
    }

    static func stripColors(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    }
}
