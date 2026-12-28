import Foundation

/// What the main branch asks of a change before it takes it.
public struct MainRules: Hashable, Sendable {
    /// Nobody can push to it directly.
    public var needsPull: Bool
    public var approvals: Int
    /// The ways a pull request may be merged. nil when no rule names them.
    public var methods: [String]?
    public init(needsPull: Bool = false, approvals: Int = 0, methods: [String]? = nil) { self.needsPull = needsPull; self.approvals = approvals; self.methods = methods }
}

extension ShipPlan {
    /// The branch of its pull request. It holds the notes and the version number until they are merged.
    public var pullBranch: String { "ship/\(tag)" }
}

/// Notes and version numbers on a protected main branch: a small pull request that Shipdeck opens, waits for and merges.
extension GitHubClient {
    public func mainRules(_ repo: Repo) async throws -> MainRules {
        struct Rule: Decodable, Sendable {
            struct Parameters: Decodable, Sendable { var requiredApprovingReviewCount: Int?; var allowedMergeMethods: [String]? }
            var type: String
            var parameters: Parameters?
        }
        let rules: [Rule]
        do { rules = try await get("\(repo.path)/rules/branches/\(Self.escape(repo.defaultBranch))").value } catch GitHubError.notFound { return MainRules() } catch GitHubError.forbidden { return MainRules() }
        // A commit that goes straight to the branch has neither checks nor GitHub's signature. One that comes from a merge has both.
        let closing: Set = ["pull_request", "required_status_checks", "required_signatures", "workflows", "code_scanning"]
        let asked = rules.filter { $0.type == "pull_request" }.compactMap(\.parameters), lists = asked.compactMap(\.allowedMergeMethods)
        return MainRules(
            needsPull: rules.contains { closing.contains($0.type) }, approvals: asked.compactMap(\.requiredApprovingReviewCount).max() ?? 0,
            methods: lists.isEmpty ? nil : lists.dropFirst().reduce(lists[0]) { a, b in a.filter(b.contains) }
        )
    }

    /// Older branch protection does not show up as a rule. It only says no.
    static func isProtection(_ error: Error) -> Bool {
        switch error as? GitHubError {
        case .rejected(let why), .forbidden(let why): why.range(of: "protected branch|through a pull request|required status check|rule violations", options: [.regularExpression, .caseInsensitive]) != nil
        default: false
        }
    }

    /// Opens the pull request with `files`. One from an earlier try is used again.
    func openPull(_ plan: ShipPlan, _ repo: Repo, _ files: [String: String]) async throws -> ShipPlan {
        struct Open: Decodable, Sendable { var number: Int }
        var plan = plan
        let commit = try await commitFiles(repo, files, message: plan.message, on: plan.head), branch = plan.pullBranch
        do { try await send("POST", "\(repo.path)/git/refs", body: .object(["ref": .string("refs/heads/\(branch)"), "sha": .string(commit)])) } catch GitHubError.rejected(let why) where why.localizedCaseInsensitiveContains("already exists") {
            // Only Shipdeck uses this branch, and what it held is from a try that did not make it.
            try await send("PATCH", "\(repo.path)/git/refs/heads/\(Self.escape(branch))", body: .object(["sha": .string(commit), "force": .bool(true)]))
        }
        if let open = try await get("\(repo.path)/pulls", query: ["head": "\(repo.owner):\(branch)", "base": repo.defaultBranch, "state": "open"], as: [Open].self).value.first { plan.pull = open.number }
        else {
            let words = "The notes and the version number of \(plan.version). Shipdeck merges this and then ships that commit."
            plan.pull = try await createPull(repo, title: plan.message, text: plan.notes.isEmpty ? words : "\(words)\n\n\(plan.notes)", from: branch, into: repo.defaultBranch, draft: false)
        }
        plan.pullHead = commit
        plan.waits = nil
        return plan
    }

    /// Looks at the pull request and merges it as soon as GitHub allows it.
    func followPull(_ plan: ShipPlan, _ repo: Repo, _ number: Int) async throws -> ShipPlan {
        struct Pull: Decodable, Sendable { struct Head: Decodable, Sendable { var sha: String }; var state: String; var merged: Bool?; var mergeableState: String?; var mergeCommitSha: String?; var head: Head }
        var plan = plan
        let pull = try await get("\(repo.path)/pulls/\(number)", as: Pull.self).value
        // Someone may have merged it by hand, or the app was closed right after it did.
        if pull.merged == true, let commit = pull.mergeCommitSha { return try await merged(plan, repo, commit) }
        guard pull.state == "open" else {
            plan.pull = nil
            plan.pullHead = nil
            plan.waits = nil
            plan.problem = "#\(number) was closed without a merge. Continue opens a new one."
            return plan
        }
        guard try await head(repo, repo.defaultBranch).sha == plan.head else {
            throw GitHubError.rejected("\(repo.defaultBranch) has something new since you looked at this release. Drop this try and start again to see what is new.")
        }
        guard pull.head.sha == plan.pullHead else { throw GitHubError.rejected("Someone changed #\(number) after Shipdeck opened it. Look at it and merge it yourself, then press Continue.") }

        switch pull.mergeableState ?? "unknown" {
        case "clean", "unstable", "has_hooks":
            return try await merged(plan, repo, try await mergePull(plan, repo, number))
        case "dirty": throw GitHubError.rejected("#\(number) has conflicts with \(repo.defaultBranch).")
        case "blocked":
            let rules = try await mainRules(repo), runs = try await runs(repo, sha: pull.head.sha)
            let newest = Dictionary(grouping: runs, by: \.workflowID).values.compactMap { $0.max { ($0.number, $0.attempt) < ($1.number, $1.attempt) } }
            if !newest.contains(where: \.state.isLive), let bad = newest.first(where: { $0.state == .failed || $0.state == .cancelled }) {
                throw GitHubError.rejected("“\(bad.name)” \(bad.state == .failed ? "failed" : "was stopped") on #\(number), and \(repo.defaultBranch) asks for it. Run it again there, then press Continue.")
            }
            plan.waits = rules.approvals > 0 ? "Waits for \(rules.approvals == 1 ? "an approval" : "\(rules.approvals) approvals"). GitHub does not count your own" : newest.contains(where: \.state.isLive) ? "Waits for its checks" : "Waits until GitHub allows the merge"
        default: plan.waits = "GitHub looks whether it can be merged"
        }
        return plan
    }

    private func mergePull(_ plan: ShipPlan, _ repo: Repo, _ number: Int) async throws -> String {
        struct Allowed: Decodable, Sendable { var allowSquashMerge: Bool?; var allowMergeCommit: Bool?; var allowRebaseMerge: Bool? }
        struct Merged: Decodable, Sendable { var sha: String }
        let may = try await get(repo.path, as: Allowed.self).value, rule = try await mainRules(repo).methods
        let ways = [("squash", may.allowSquashMerge), ("merge", may.allowMergeCommit), ("rebase", may.allowRebaseMerge)].filter { $0.1 != false && rule?.contains($0.0) != false }.map(\.0)
        guard let way = ways.first else { throw GitHubError.rejected("\(repo.fullName) allows no way to merge #\(number). Look at its settings.") }
        var body: [String: JSON] = ["merge_method": .string(way), "sha": .string(plan.pullHead ?? "")]
        if way != "rebase" { body["commit_title"] = .string("\(plan.message) (#\(number))") }
        let data = try await send("PUT", "\(repo.path)/pulls/\(number)/merge", body: .object(body))
        guard let made = try? JSONDecoder().decode(Merged.self, from: data) else { throw GitHubError.unreadable }
        return made.sha
    }

    /// The merge commit is what ships, if nothing slipped in between.
    private func merged(_ plan: ShipPlan, _ repo: Repo, _ commit: String) async throws -> ShipPlan {
        struct Commit: Decodable, Sendable { struct Parent: Decodable, Sendable { var sha: String }; var parents: [Parent] }
        guard try await get("\(repo.path)/git/commits/\(commit)", as: Commit.self).value.parents.first?.sha == plan.head else {
            throw GitHubError.rejected("Something else reached \(repo.defaultBranch) just before the notes did. The notes are saved and nobody has \(plan.version) yet. Drop this try and start again to see what is new.")
        }
        // Many repositories delete merged branches by themselves.
        try? await deleteBranch(repo, plan.pullBranch)
        var plan = plan
        plan.commit = commit
        plan.waits = nil
        return plan
    }

    /// Closes the pull request of a release that is not going out, and deletes its branch.
    public func dropPull(_ plan: ShipPlan, _ repo: Repo) async throws {
        guard let number = plan.pull, plan.commit == nil else { return }
        // One that is merged or gone already must not keep the try alive.
        do { try await send("PATCH", "\(repo.path)/pulls/\(number)", body: .object(["state": .string("closed")])) } catch GitHubError.notFound {} catch GitHubError.rejected {}
        do { try await deleteBranch(repo, plan.pullBranch) } catch GitHubError.notFound {} catch GitHubError.rejected {}
    }
}
