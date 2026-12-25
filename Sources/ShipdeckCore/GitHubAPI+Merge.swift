import Foundation

// Merges the base into a pull request's branch without a copy of the repository: reads both sides, and writes one merge
// commit. This is what "Resolve conflicts" does on github.com.

extension GitHubClient {
    private struct Head: Sendable { var sha: String; var tree: String }

    private func head(_ repo: Repo, _ branch: String) async throws -> Head {
        struct Ref: Decodable, Sendable { struct Object: Decodable, Sendable { var sha: String }; var object: Object }
        struct Commit: Decodable, Sendable { struct Tree: Decodable, Sendable { var sha: String }; var tree: Tree }
        let sha = try await get("\(repo.path)/git/ref/heads/\(Self.escape(branch))", as: Ref.self).value.object.sha
        return Head(sha: sha, tree: try await get("\(repo.path)/git/commits/\(sha)", as: Commit.self).value.tree.sha)
    }

    private func tree(_ repo: Repo, _ sha: String) async throws -> Merge.Tree {
        struct Answer: Decodable, Sendable { struct Item: Decodable, Sendable { var path: String; var mode: String; var type: String; var sha: String }; var tree: [Item]; var truncated: Bool? }
        let answer = try await get("\(repo.path)/git/trees/\(sha)", query: ["recursive": "1"], as: Answer.self).value
        // Half a list would look like deleted files.
        if answer.truncated == true { throw GitHubError.rejected("This repository has too many files to merge here. Merge \(repo.name) with git instead.") }
        return Dictionary(answer.tree.filter { $0.type != "tree" }.map { ($0.path, TreeEntry(mode: $0.mode, kind: $0.type, sha: $0.sha)) }, uniquingKeysWith: { a, _ in a })
    }

    public func planMerge(_ repo: Repo, branch: String, base: String) async throws -> MergePlan {
        struct Compare: Decodable, Sendable {
            struct Commit: Decodable, Sendable { struct Inner: Decodable, Sendable { struct Tree: Decodable, Sendable { var sha: String }; var tree: Tree }; var commit: Inner }
            var mergeBaseCommit: Commit
        }
        let ours = try await head(repo, branch), theirs = try await head(repo, base)
        let start = try await get("\(repo.path)/compare/\(theirs.sha)...\(ours.sha)", query: ["per_page": "1"], as: Compare.self).value.mergeBaseCommit.commit.tree.sha
        async let a = tree(repo, ours.tree)
        async let b = tree(repo, start)
        async let c = tree(repo, theirs.tree)
        let found = try await Merge.trees(ours: a, before: b, theirs: c) { sha in try await self.blob(repo, sha) }
        return MergePlan(branch: branch, base: base, branchSHA: ours.sha, baseSHA: theirs.sha, branchTree: ours.tree, settled: found.settled, combined: found.combined, conflicts: found.conflicts)
    }

    public func blob(_ repo: Repo, _ sha: String) async throws -> Data { try await getData("\(repo.path)/git/blobs/\(sha)", accept: "application/vnd.github.raw+json").0 }

    /// Writes the merge commit and moves the branch to it. Refuses when someone pushed in the meantime.
    @discardableResult
    public func commitMerge(_ repo: Repo, _ plan: MergePlan, choices: [String: MergeResult], message: String) async throws -> String {
        if let open = plan.conflicts.first(where: { choices[$0.path] == nil }) { throw GitHubError.rejected("\(open.path) still has a conflict.") }
        var results = plan.settled.merging(choices) { _, mine in mine }
        for file in plan.conflicts {
            // Already gone on the branch, so there is nothing to delete.
            if case .deleted(byOurs: true, _, _) = file.kind, results[file.path] == .delete { results[file.path] = nil }
        }
        struct Made: Decodable { var sha: String }
        func sha(_ data: Data) throws -> String {
            guard let made = try? JSONDecoder().decode(Made.self, from: data) else { throw GitHubError.unreadable }
            return made.sha
        }

        var entries: [JSON] = []
        for (path, result) in results.sorted(by: { $0.key < $1.key }) {
            var item: [String: JSON] = ["path": .string(path)]
            switch result {
            case .text(let text, let mode):
                let blob = try sha(await send("POST", "\(repo.path)/git/blobs", body: .object(["content": .string(Data(text.utf8).base64EncodedString()), "encoding": .string("base64")])))
                item["mode"] = .string(mode)
                item["type"] = .string("blob")
                item["sha"] = .string(blob)
            case .take(let e):
                item["mode"] = .string(e.mode)
                item["type"] = .string(e.kind)
                item["sha"] = .string(e.sha)
            case .delete:
                item["mode"] = .string("100644")
                item["type"] = .string("blob")
                item["sha"] = .null
            }
            entries.append(.object(item))
        }
        // With nothing to change, for example when every choice was the branch's own version, the tree stays as it is.
        let tree = entries.isEmpty ? plan.branchTree : try sha(await send("POST", "\(repo.path)/git/trees", body: .object(["base_tree": .string(plan.branchTree), "tree": .array(entries)])))
        let commit = try sha(await send("POST", "\(repo.path)/git/commits", body: .object([
            "message": .string(message), "tree": .string(tree), "parents": .array([.string(plan.branchSHA), .string(plan.baseSHA)]),
        ])))
        do {
            try await send("PATCH", "\(repo.path)/git/refs/heads/\(Self.escape(plan.branch))", body: .object(["sha": .string(commit), "force": .bool(false)]))
        } catch GitHubError.rejected(let why) where why.localizedCaseInsensitiveContains("fast forward") {
            throw GitHubError.rejected("Someone pushed to \(plan.branch) while you were resolving. Nothing was changed. Start again to include it.")
        }
        return commit
    }
}
