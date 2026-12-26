import Foundation

/// What GitHub knows about an open pull request, for every repository of an account in one question.
public struct PullFacts: Codable, Hashable, Sendable {
    public var repo: String
    public var number: Int
    public var title: String
    public var author: String
    public var branch: String
    public var base: String
    public var isDraft: Bool
    /// nil while GitHub is still working it out.
    public var mergeable: Bool?
    /// APPROVED, CHANGES_REQUESTED or REVIEW_REQUIRED. nil when the repository asks for no review.
    public var decision: String?
    public var checks: CheckState?
    public var asksMe: Bool
    public var updatedAt: Date

    public init(
        repo: String, number: Int, title: String, author: String, branch: String, base: String = "main", isDraft: Bool = false, mergeable: Bool? = true,
        decision: String? = nil, checks: CheckState? = .passed, asksMe: Bool = false, updatedAt: Date
    ) {
        self.repo = repo
        self.number = number
        self.title = title
        self.author = author
        self.branch = branch
        self.base = base
        self.isDraft = isDraft
        self.mergeable = mergeable
        self.decision = decision
        self.checks = checks
        self.asksMe = asksMe
        self.updatedAt = updatedAt
    }

    public var agent: String { Agent.detect(login: author, branch: branch)?.name ?? author }
}

/// Why a pull request waits for you. The order is the order on screen.
public enum Need: Int, CaseIterable, Codable, Sendable {
    case review, failing, conflicts, changes, ready

    public var title: String {
        switch self {
        case .review: "Waiting for your review"
        case .failing: "Checks failed"
        case .conflicts: "Conflicts"
        case .changes: "Changes requested"
        case .ready: "Ready to merge"
        }
    }

    /// The first reason that fits, or nil when nobody waits for `me`.
    /// `checks` is what the live sync knows, which can be newer than the answer from GitHub's search.
    public static func of(_ p: PullFacts, me: String, canPush: Bool, checks live: CheckState? = nil) -> Need? {
        let ownsRepo = p.repo.split(separator: "/").first?.lowercased() == me.lowercased()
        let wroteIt = p.author.lowercased() == me.lowercased() || Agent.detect(login: p.author, branch: p.branch) != nil && ownsRepo
        if p.asksMe { return .review }
        // Someone else's work in your repository, and nobody has looked at it yet.
        if ownsRepo, !wroteIt { return p.decision == nil || p.decision == "REVIEW_REQUIRED" ? (p.isDraft ? nil : .review) : p.decision == "APPROVED" && p.mergeable == true && !p.isDraft ? .ready : nil }
        guard wroteIt else { return nil }

        let checks = live == .failed || live?.isLive == true ? live : p.checks
        if checks == .failed { return .failing }
        if p.isDraft { return nil }
        if p.mergeable == false { return .conflicts }
        if p.decision == "CHANGES_REQUESTED" { return .changes }
        if checks?.isLive == true || p.mergeable == nil || p.decision == "REVIEW_REQUIRED" || !canPush { return nil }
        return .ready
    }
}

/// A pull request or issue that GitHub's search found.
public struct FoundItem: Hashable, Identifiable, Sendable {
    public var repo: String
    public var number: Int
    public var title: String
    public var isPull: Bool
    public var state: String
    public var id: String { "\(repo)#\(number)" }
    public init(repo: String, number: Int, title: String, isPull: Bool, state: String) { self.repo = repo; self.number = number; self.title = title; self.isPull = isPull; self.state = state }
}

extension GitHubClient {
    private struct Hits<T: Decodable & Sendable>: Decodable, Sendable { var nodes: [T?]? }

    /// Every open pull request that could need `login`: theirs, those that ask them, and all in repositories they own.
    public func pullFacts(_ login: String) async throws -> [PullFacts] {
        struct Node: Decodable, Sendable {
            struct Name: Decodable, Sendable { var nameWithOwner: String }
            struct Person: Decodable, Sendable { var login: String; var __typename: String? }
            struct Commits: Decodable, Sendable { struct Item: Decodable, Sendable { struct Commit: Decodable, Sendable { struct Roll: Decodable, Sendable { var state: String }; var statusCheckRollup: Roll? }; var commit: Commit }; var nodes: [Item?]? }
            var number: Int?
            var title: String?
            var isDraft: Bool?
            var updatedAt: Date?
            var headRefName: String?
            var baseRefName: String?
            var mergeable: String?
            var reviewDecision: String?
            var author: Person?
            var repository: Name?
            var commits: Commits?
        }
        struct Answer: Decodable, Sendable { var asked: Hits<Node>; var mine: Hits<Node>; var owned: Hits<Node> }
        let query = """
        query($asked: String!, $mine: String!, $owned: String!) {
          asked: search(type: ISSUE, first: 50, query: $asked) { nodes { ...f } }
          mine: search(type: ISSUE, first: 60, query: $mine) { nodes { ...f } }
          owned: search(type: ISSUE, first: 100, query: $owned) { nodes { ...f } }
        }
        fragment f on PullRequest {
          number title isDraft updatedAt headRefName baseRefName mergeable reviewDecision author { login __typename } repository { nameWithOwner }
          commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
        }
        """
        let open = "is:pr is:open archived:false sort:updated-desc"
        let answer: Answer = try await ask(query, variables: [
            "asked": .string("\(open) review-requested:\(login)"), "mine": .string("\(open) author:\(login)"), "owned": .string("\(open) user:\(login)"),
        ], allowsGaps: true)

        var out: [String: PullFacts] = [:]
        for (hits, asks) in [(answer.owned, false), (answer.mine, false), (answer.asked, true)] {
            for case let n? in hits.nodes ?? [] {
                guard let repo = n.repository?.nameWithOwner, let number = n.number, let updated = n.updatedAt else { continue }
                let state: CheckState? = switch n.commits?.nodes?.first??.commit.statusCheckRollup?.state {
                case "SUCCESS": .passed
                case "FAILURE", "ERROR": .failed
                case "PENDING", "EXPECTED": .running
                default: nil
                }
                // GraphQL leaves "[bot]" off the names of apps.
                let author = (n.author?.login ?? "ghost") + (n.author?.__typename == "Bot" ? "[bot]" : "")
                out["\(repo)#\(number)"] = PullFacts(
                    repo: repo, number: number, title: n.title ?? "", author: author, branch: n.headRefName ?? "", base: n.baseRefName ?? "main", isDraft: n.isDraft ?? false,
                    mergeable: n.mergeable == "MERGEABLE" ? true : n.mergeable == "CONFLICTING" ? false : nil, decision: n.reviewDecision, checks: state, asksMe: asks, updatedAt: updated
                )
            }
        }
        return out.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Looks for words in the titles and texts of issues and pull requests of these owners.
    public func find(_ words: String, owners: [String]) async throws -> [FoundItem] {
        struct Node: Decodable, Sendable { struct Name: Decodable, Sendable { var nameWithOwner: String }; var __typename: String?; var number: Int?; var title: String?; var state: String?; var repository: Name? }
        struct Answer: Decodable, Sendable { var search: Hits<Node> }
        guard !owners.isEmpty else { return [] }
        let fields = "number title state repository { nameWithOwner }"
        // Quotes and colons would turn plain words into search commands.
        let plain = words.replacingOccurrences(of: "[\":]", with: " ", options: .regularExpression)
        let answer: Answer = try await ask(
            "query($q: String!) { search(type: ISSUE, first: 20, query: $q) { nodes { __typename ... on Issue { \(fields) } ... on PullRequest { \(fields) } } } }",
            variables: ["q": .string("\(plain) archived:false " + owners.prefix(12).map { "user:\($0)" }.joined(separator: " "))], allowsGaps: true
        )
        return (answer.search.nodes ?? []).compactMap { n in
            guard let n, let repo = n.repository?.nameWithOwner, let number = n.number else { return nil }
            return FoundItem(repo: repo, number: number, title: n.title ?? "", isPull: n.__typename == "PullRequest", state: n.state ?? "")
        }
    }
}
