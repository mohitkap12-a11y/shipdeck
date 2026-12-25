import Foundation

// Issues, code, commits, reviews, releases and workflows.

struct LabelDTO: Decodable, Sendable {
    var name: String
    var color: String?
    var description: String?
    var model: RepoLabel { RepoLabel(name: name, color: color ?? "888888", about: description) }
}

struct ReactionsDTO: Decodable, Sendable {
    var model: Reactions
    private struct Key: CodingKey { var stringValue: String; var intValue: Int? { nil }; init?(stringValue: String) { self.stringValue = stringValue }; init?(intValue: Int) { nil } }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        var counts: [String: Int] = [:]
        for key in box.allKeys where key.stringValue != "totalCount" { if let n = try? box.decode(Int.self, forKey: key), n > 0 { counts[key.stringValue] = n } }
        model = Reactions(counts)
    }
}

struct IssueDTO: Decodable, Sendable {
    struct Mark: Decodable, Sendable { var url: URL? }
    var number: Int
    var title: String
    var body: String?
    var bodyHtml: String?
    var state: String
    var stateReason: String?
    var user: UserDTO?
    var labels: [LabelDTO]?
    var assignees: [UserDTO]?
    var comments: Int?
    var reactions: ReactionsDTO?
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?
    var htmlUrl: URL
    var pullRequest: Mark?

    func model(_ repo: Repo) -> Issue {
        Issue(
            repoID: repo.id, number: number, title: title, body: body, html: bodyHtml, isOpen: state == "open", isNotPlanned: stateReason == "not_planned", author: user?.login ?? "ghost",
            labels: (labels ?? []).map(\.model), assignees: (assignees ?? []).map(\.login), comments: comments ?? 0, reactions: reactions?.model ?? .init(),
            createdAt: createdAt, updatedAt: updatedAt, closedAt: closedAt, webURL: htmlUrl
        )
    }
}

struct FileDTO: Decodable, Sendable {
    var filename: String
    var previousFilename: String?
    var status: String
    var additions: Int
    var deletions: Int
    var patch: String?
    var model: FileChange { FileChange(path: filename, oldPath: previousFilename, status: .init(rawValue: status) ?? .modified, additions: additions, deletions: deletions, patch: patch) }
}

struct CommitDTO: Decodable, Sendable {
    struct Person: Decodable, Sendable { var name: String?; var date: Date? }
    struct Check: Decodable, Sendable { var verified: Bool? }
    struct Inner: Decodable, Sendable { var message: String; var author: Person?; var committer: Person?; var verification: Check? }
    struct User: Decodable, Sendable { var login: String? }
    struct Parent: Decodable, Sendable { var sha: String }
    var sha: String
    var commit: Inner
    var author: User?
    var parents: [Parent]?
    var files: [FileDTO]?

    var model: Commit {
        Commit(
            sha: sha, message: commit.message, author: author?.login.map { Agent.detect(login: $0, branch: "")?.name ?? $0 } ?? commit.author?.name ?? "Someone",
            date: commit.committer?.date ?? commit.author?.date ?? .distantPast, parents: (parents ?? []).map(\.sha), isVerified: commit.verification?.verified ?? false
        )
    }
}

struct ReleaseDTO: Decodable, Sendable {
    struct Asset: Decodable, Sendable { var id: Int; var name: String; var size: Int; var downloadCount: Int? }
    var id: Int
    var tagName: String
    var name: String?
    var body: String?
    var bodyHtml: String?
    var draft: Bool
    var prerelease: Bool
    var author: UserDTO?
    var createdAt: Date
    var publishedAt: Date?
    var assets: [Asset]?

    var model: PublishedRelease {
        PublishedRelease(
            id: id, tag: tagName, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? tagName, text: body ?? "", html: bodyHtml, author: author?.login ?? "ghost", date: publishedAt ?? createdAt,
            isDraft: draft, isPrerelease: prerelease, assets: (assets ?? []).map { .init(id: $0.id, name: $0.name, size: $0.size, downloads: $0.downloadCount ?? 0) }
        )
    }
}

/// A folder or file name in an address: spaces and signs are escaped, slashes stay.
private func pathEscaped(_ path: String) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "?#%;+")
    return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
}

extension GitHubClient {
    static func escape(_ path: String) -> String { pathEscaped(path) }

    /// Asks GitHub to send its own rendering next to the Markdown source.
    static let rendered = "application/vnd.github.full+json"
    private static let raw = "application/vnd.github.raw+json"
    private static let page = "application/vnd.github.html+json"

    // MARK: Issues

    /// GitHub lists pull requests as issues too. They are left out here.
    public func issues(_ repo: Repo, open: Bool) async throws -> [Issue] {
        var all: [Issue] = []
        for page in 1...3 {
            let part = try await get("\(repo.path)/issues", query: ["state": open ? "open" : "closed", "per_page": "100", "sort": "updated", "page": String(page)], as: [IssueDTO].self).value
            all += part.filter { $0.pullRequest == nil }.map { $0.model(repo) }
            if part.count < 100 || all.count >= 100 { break }
        }
        return all
    }

    public func issue(_ repo: Repo, _ number: Int) async throws -> (issue: Issue, isPull: Bool) {
        let i = try await get("\(repo.path)/issues/\(number)", accept: Self.rendered, as: IssueDTO.self).value
        return (i.model(repo), i.pullRequest != nil)
    }

    public func createIssue(_ repo: Repo, title: String, text: String, labels: [String]) async throws -> Int {
        try await number(of: send("POST", "\(repo.path)/issues", body: .object(["title": .string(title), "body": .string(text), "labels": .array(labels.map(JSON.string))])))
    }

    public func setIssue(_ repo: Repo, _ number: Int, open: Bool, notPlanned: Bool = false) async throws {
        try await send("PATCH", "\(repo.path)/issues/\(number)", body: .object(open ? ["state": .string("open")] : ["state": .string("closed"), "state_reason": .string(notPlanned ? "not_planned" : "completed")]))
    }

    /// Works for issues and pull requests, which share their numbers.
    public func edit(_ repo: Repo, _ number: Int, title: String? = nil, text: String? = nil) async throws {
        var change: [String: JSON] = [:]
        if let title { change["title"] = .string(title) }
        if let text { change["body"] = .string(text) }
        try await send("PATCH", "\(repo.path)/issues/\(number)", body: .object(change))
    }

    public func setLabels(_ repo: Repo, _ number: Int, _ names: [String]) async throws {
        try await send("PUT", "\(repo.path)/issues/\(number)/labels", body: .object(["labels": .array(names.map(JSON.string))]))
    }

    public func assign(_ repo: Repo, _ number: Int, _ login: String, on: Bool) async throws {
        try await send(on ? "POST" : "DELETE", "\(repo.path)/issues/\(number)/assignees", body: .object(["assignees": .array([.string(login)])]))
    }

    public func labels(_ repo: Repo) async throws -> [RepoLabel] { try await get("\(repo.path)/labels", query: ["per_page": "100"], as: [LabelDTO].self).value.map(\.model) }
    public func people(_ repo: Repo) async throws -> [String] { try await get("\(repo.path)/assignees", query: ["per_page": "100"], as: [UserDTO].self).value.map(\.login) }

    // MARK: Comments

    private func place(_ repo: Repo, _ id: Int, onLine: Bool) -> String { "\(repo.path)/\(onLine ? "pulls" : "issues")/comments/\(id)" }

    public func editComment(_ repo: Repo, _ id: Int, onLine: Bool = false, text: String) async throws { try await send("PATCH", place(repo, id, onLine: onLine), body: .object(["body": .string(text)])) }
    public func deleteComment(_ repo: Repo, _ id: Int, onLine: Bool = false) async throws { try await send("DELETE", place(repo, id, onLine: onLine)) }

    /// Without a comment, the reaction goes to the description.
    public func react(_ repo: Repo, _ number: Int, comment: Int?, _ name: String) async throws {
        try await send("POST", comment.map { "\(repo.path)/issues/comments/\($0)/reactions" } ?? "\(repo.path)/issues/\(number)/reactions", body: .object(["content": .string(name)]))
    }

    // MARK: Reviews

    public func files(_ repo: Repo, pull: Int) async throws -> [FileChange] {
        var all: [FileChange] = []
        for page in 1...10 {
            let part = try await get("\(repo.path)/pulls/\(pull)/files", query: ["per_page": "100", "page": String(page)], as: [FileDTO].self).value
            all += part.map(\.model)
            if part.count < 100 { break }
        }
        return all
    }

    public func commits(_ repo: Repo, pull: Int) async throws -> [Commit] { try await get("\(repo.path)/pulls/\(pull)/commits", query: ["per_page": "100"], as: [CommitDTO].self).value.map(\.model) }

    public func threads(_ repo: Repo, pull: Int) async throws -> [ReviewThread] {
        struct Answer: Decodable, Sendable {
            struct Author: Decodable, Sendable { var login: String; var __typename: String? }
            struct Review: Decodable, Sendable { var databaseId: Int? }
            struct Words: Decodable, Sendable { var databaseId: Int?; var body: String; var bodyHTML: String; var createdAt: Date; var author: Author?; var diffHunk: String; var pullRequestReview: Review? }
            struct WordList: Decodable, Sendable { var nodes: [Words] }
            struct Thread: Decodable, Sendable { var id: String; var path: String; var line: Int?; var originalLine: Int?; var diffSide: String; var isResolved: Bool; var isOutdated: Bool; var comments: WordList }
            struct ThreadList: Decodable, Sendable { var nodes: [Thread] }
            struct Pull: Decodable, Sendable { var reviewThreads: ThreadList }
            struct Repository: Decodable, Sendable { var pullRequest: Pull? }
            var repository: Repository?
        }
        let answer = try await ask("""
        query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { reviewThreads(first: 100) { nodes {
          id path line originalLine diffSide isResolved isOutdated
          comments(first: 50) { nodes { databaseId body bodyHTML createdAt author { login __typename } diffHunk pullRequestReview { databaseId } } }
        } } } } }
        """, variables: ["owner": .string(repo.owner), "name": .string(repo.name), "number": .int(pull)], as: Answer.self)
        return (answer.repository?.pullRequest?.reviewThreads.nodes ?? []).map { t in
            ReviewThread(
                id: t.id, path: t.path, line: t.line ?? t.originalLine, isOldSide: t.diffSide == "LEFT", isResolved: t.isResolved, isOutdated: t.isOutdated,
                reviewID: t.comments.nodes.first?.pullRequestReview?.databaseId, hunk: t.comments.nodes.first?.diffHunk ?? "",
                comments: t.comments.nodes.map { c in
                    // GraphQL leaves "[bot]" off the name of an app.
                    let login = c.author.map { $0.__typename == "Bot" ? $0.login + "[bot]" : $0.login } ?? "ghost"
                    return .init(id: c.databaseId ?? 0, author: Agent.detect(login: login, branch: "")?.name ?? login, login: login, text: c.body, html: c.bodyHTML, date: c.createdAt)
                }
            )
        }
    }

    public func reply(_ repo: Repo, pull: Int, to comment: Int, text: String) async throws {
        try await send("POST", "\(repo.path)/pulls/\(pull)/comments/\(comment)/replies", body: .object(["body": .string(text)]))
    }

    public func resolve(_ thread: String, _ on: Bool) async throws {
        try await graphQL("mutation($id: ID!) { \(on ? "resolve" : "unresolve")ReviewThread(input: {threadId: $id}) { clientMutationId } }", variables: ["id": .string(thread)])
    }

    public func review(_ repo: Repo, _ pull: PullRequest, _ verdict: Verdict, text: String, comments: [DraftComment]) async throws {
        var body: [String: JSON] = ["event": .string(verdict.rawValue), "commit_id": .string(pull.headSHA), "comments": .array(comments.map(Self.json))]
        if !text.isEmpty { body["body"] = .string(text) }
        try await send("POST", "\(repo.path)/pulls/\(pull.number)/reviews", body: .object(body))
    }

    public func commentOnLine(_ repo: Repo, _ pull: PullRequest, _ draft: DraftComment) async throws {
        guard case .object(var body) = Self.json(draft) else { return }
        body["commit_id"] = .string(pull.headSHA)
        try await send("POST", "\(repo.path)/pulls/\(pull.number)/comments", body: .object(body))
    }

    private static func json(_ d: DraftComment) -> JSON { .object(["path": .string(d.path), "line": .int(d.line), "side": .string(d.isOldSide ? "LEFT" : "RIGHT"), "body": .string(d.text)]) }

    public func requestReview(_ repo: Repo, _ pull: Int, _ login: String, on: Bool) async throws {
        try await send(on ? "POST" : "DELETE", "\(repo.path)/pulls/\(pull)/requested_reviewers", body: .object(["reviewers": .array([.string(login)])]))
    }

    // MARK: Pull requests

    public func createPull(_ repo: Repo, title: String, text: String, from head: String, into base: String, draft: Bool) async throws -> Int {
        try await number(of: send("POST", "\(repo.path)/pulls", body: .object(["title": .string(title), "body": .string(text), "head": .string(head), "base": .string(base), "draft": .bool(draft)])))
    }

    public func updateBranch(_ repo: Repo, _ pull: PullRequest) async throws {
        try await send("PUT", "\(repo.path)/pulls/\(pull.number)/update-branch", body: .object(["expected_head_sha": .string(pull.headSHA)]))
    }

    public func convertToDraft(_ pull: PullRequest) async throws {
        try await graphQL("mutation($id: ID!) { convertPullRequestToDraft(input: {pullRequestId: $id}) { clientMutationId } }", variables: ["id": .string(pull.nodeID)])
    }

    /// Opens a new pull request that takes this one back. Returns its number.
    public func revert(_ pull: PullRequest) async throws -> Int {
        struct Answer: Decodable, Sendable { struct Box: Decodable, Sendable { struct Pull: Decodable, Sendable { var number: Int }; var revertPullRequest: Pull? }; var revertPullRequest: Box? }
        let a = try await ask("mutation($id: ID!) { revertPullRequest(input: {pullRequestId: $id}) { revertPullRequest { number } } }", variables: ["id": .string(pull.nodeID)], as: Answer.self)
        guard let number = a.revertPullRequest?.revertPullRequest?.number else { throw GitHubError.unreadable }
        return number
    }

    public func deleteBranch(_ repo: Repo, _ name: String) async throws { try await send("DELETE", "\(repo.path)/git/refs/heads/\(pathEscaped(name))") }

    private func number(of data: Data) throws -> Int {
        struct Answer: Decodable { var number: Int }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw GitHubError.unreadable }
        return answer.number
    }

    // MARK: Commits and code

    public func commits(_ repo: Repo, ref: String, path: String? = nil, page: Int = 1) async throws -> [Commit] {
        var query = ["sha": ref, "per_page": "50", "page": String(page)]
        if let path { query["path"] = path }
        return try await get("\(repo.path)/commits", query: query, as: [CommitDTO].self).value.map(\.model)
    }

    public func commit(_ repo: Repo, _ sha: String) async throws -> CommitDetail {
        let c = try await get("\(repo.path)/commits/\(sha)", query: ["per_page": "300"], as: CommitDTO.self).value
        return CommitDetail(commit: c.model, files: (c.files ?? []).map(\.model))
    }

    public func branches(_ repo: Repo) async throws -> [Branch] {
        struct Item: Decodable, Sendable { struct C: Decodable, Sendable { var sha: String }; var name: String; var commit: C; var protected: Bool? }
        var all: [Branch] = []
        for page in 1...3 {
            let part = try await get("\(repo.path)/branches", query: ["per_page": "100", "page": String(page)], as: [Item].self).value
            all += part.map { Branch(name: $0.name, sha: $0.commit.sha, isProtected: $0.protected ?? false) }
            if part.count < 100 { break }
        }
        return all
    }

    /// Every file and folder at once, which makes opening folders and finding a file instant.
    public func tree(_ repo: Repo, ref: String) async throws -> [TreeItem] {
        struct Answer: Decodable, Sendable { struct Item: Decodable, Sendable { var path: String; var type: String; var size: Int? }; var tree: [Item] }
        return try await get("\(repo.path)/git/trees/\(pathEscaped(ref).replacingOccurrences(of: "/", with: "%2F"))", query: ["recursive": "1"], as: Answer.self).value.tree
            .filter { $0.type != "commit" }.map { TreeItem(path: $0.path, isFolder: $0.type == "tree", size: $0.size) }
    }

    public func file(_ repo: Repo, _ path: String, ref: String) async throws -> FileBody {
        struct Answer: Decodable, Sendable { var sha: String; var content: String?; var encoding: String? }
        let place = "\(repo.path)/contents/\(pathEscaped(path))"
        let info = try await get(place, query: ["ref": ref], as: Answer.self).value
        var data = info.encoding == "base64" ? Data(base64Encoded: info.content ?? "", options: .ignoreUnknownCharacters) : nil
        // From 1 MB on, the content has to be asked for on its own.
        if data == nil || info.encoding == "none" { data = try await getData(place, query: ["ref": ref], accept: Self.raw).0 }
        var html: String?
        if ["md", "markdown", "mdx", "rst", "adoc"].contains((path.split(separator: ".").last ?? "").lowercased()) {
            html = (try? await getData(place, query: ["ref": ref], accept: Self.page).0).map { String(decoding: $0, as: UTF8.self) }
        }
        return FileBody(path: path, sha: info.sha, data: data ?? Data(), html: html)
    }

    public func save(_ repo: Repo, _ file: FileBody, text: String, message: String, branch: String) async throws {
        try await send("PUT", "\(repo.path)/contents/\(pathEscaped(file.path))", body: .object([
            "message": .string(message), "content": .string(Data(text.utf8).base64EncodedString()), "sha": .string(file.sha), "branch": .string(branch),
        ]))
    }

    // MARK: Releases

    public func releases(_ repo: Repo) async throws -> [PublishedRelease] { try await get("\(repo.path)/releases", query: ["per_page": "50"], accept: Self.rendered, as: [ReleaseDTO].self).value.map(\.model) }

    public func createRelease(_ repo: Repo, tag: String, target: String, name: String, text: String, writesNotes: Bool, draft: Bool, prerelease: Bool) async throws {
        try await send("POST", "\(repo.path)/releases", body: .object([
            "tag_name": .string(tag), "target_commitish": .string(target), "name": .string(name), "body": .string(text),
            "generate_release_notes": .bool(writesNotes), "draft": .bool(draft), "prerelease": .bool(prerelease),
        ]))
    }

    public func publish(_ repo: Repo, _ release: Int) async throws { try await send("PATCH", "\(repo.path)/releases/\(release)", body: .object(["draft": .bool(false)])) }
    public func deleteRelease(_ repo: Repo, _ release: Int) async throws { try await send("DELETE", "\(repo.path)/releases/\(release)") }
    public func asset(_ repo: Repo, _ id: Int) async throws -> Data { try await getData("\(repo.path)/releases/assets/\(id)", accept: "application/octet-stream").0 }

    // MARK: Actions

    public func workflows(_ repo: Repo) async throws -> [Workflow] {
        struct Answer: Decodable, Sendable { struct Item: Decodable, Sendable { var id: Int; var name: String; var path: String; var state: String }; var workflows: [Item] }
        return try await get("\(repo.path)/actions/workflows", query: ["per_page": "100"], as: Answer.self).value.workflows.map { Workflow(id: $0.id, name: $0.name, path: $0.path, isActive: $0.state == "active") }
    }

    public func runs(_ repo: Repo, workflow: Int?, page: Int) async throws -> [WorkflowRun] {
        let path = workflow.map { "\(repo.path)/actions/workflows/\($0)/runs" } ?? "\(repo.path)/actions/runs"
        return try await get(path, query: ["per_page": "50", "page": String(page)], as: RunsDTO.self).value.workflowRuns.map { $0.model(repo) }
    }

    public func run(_ repo: Repo, _ number: Int) async throws -> WorkflowRun { try await get("\(repo.path)/actions/runs/\(number)", as: RunDTO.self).value.model(repo) }
    public func log(_ repo: Repo, job: Int) async throws -> [LogLine] { JobLog.parse(try await text("\(repo.path)/actions/jobs/\(job)/logs")) }
    public func start(_ repo: Repo, workflow: Int, ref: String) async throws { try await send("POST", "\(repo.path)/actions/workflows/\(workflow)/dispatches", body: .object(["ref": .string(ref)])) }
    public func rerunAll(_ repo: Repo, run: Int) async throws { try await send("POST", "\(repo.path)/actions/runs/\(run)/rerun") }

    public func artifacts(_ repo: Repo, run: Int) async throws -> [Artifact] {
        struct Answer: Decodable, Sendable { struct Item: Decodable, Sendable { var id: Int; var name: String; var sizeInBytes: Int; var expired: Bool }; var artifacts: [Item] }
        return try await get("\(repo.path)/actions/runs/\(run)/artifacts", query: ["per_page": "100"], as: Answer.self).value.artifacts.map { Artifact(id: $0.id, name: $0.name, size: $0.sizeInBytes, isExpired: $0.expired) }
    }

    public func artifact(_ repo: Repo, _ id: Int) async throws -> Data { try await getData("\(repo.path)/actions/artifacts/\(id)/zip").0 }

    /// Renders Markdown the way GitHub will show it, with this repository's issue numbers and names.
    public func preview(_ repo: Repo, _ text: String) async throws -> String {
        String(decoding: try await send("POST", "/markdown", body: .object(["text": .string(text), "mode": .string("gfm"), "context": .string(repo.fullName)])), as: UTF8.self)
    }
}
