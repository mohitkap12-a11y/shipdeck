import Foundation

/// Gathers the facts for the rules, and carries out fixes the person has confirmed.
extension GitHubClient {

    // MARK: Gathering

    public func facts(_ repo: Repo) async throws -> RepoFacts {
        var f = RepoFacts()
        guard repo.canAdmin else { return f }

        struct Full: Decodable, Sendable {
            struct Security: Decodable, Sendable {
                struct Status: Decodable, Sendable { var status: String? }
                var secretScanning: Status?
                var secretScanningPushProtection: Status?
            }
            var deleteBranchOnMerge: Bool?
            var securityAndAnalysis: Security?
        }
        // This call must work. If it fails, so would the rest.
        let full = try await get(repo.path, as: Full.self).value
        f.deletesMergedBranches = full.deleteBranchOnMerge
        f.secretScanning = full.securityAndAnalysis?.secretScanning?.status.map { $0 == "enabled" }
        f.pushProtection = full.securityAndAnalysis?.secretScanningPushProtection?.status.map { $0 == "enabled" }

        try await readBranchRules(repo, &f)

        struct Token: Decodable, Sendable { var defaultWorkflowPermissions: String? }
        f.tokenCanWrite = try await optional { try await self.get("\(repo.path)/actions/permissions/workflow", as: Token.self).value.defaultWorkflowPermissions.map { $0 == "write" } } ?? nil

        struct Key: Decodable, Sendable { var id: Int; var title: String; var readOnly: Bool; var createdAt: Date?; var lastUsed: Date? }
        f.deployKeys = try await optional {
            try await self.get("\(repo.path)/keys", query: ["per_page": "100"], as: [Key].self).value
                .map { .init(id: $0.id, title: $0.title, readOnly: $0.readOnly, createdAt: $0.createdAt, lastUsed: $0.lastUsed) }
        }

        f.dependabotAlerts = try await optional { try await self.exists("\(repo.path)/vulnerability-alerts") }
        if f.dependabotAlerts == true {
            struct Alert: Decodable, Sendable { var number: Int }
            f.seriousAlerts = try await optional {
                try await self.get("\(repo.path)/dependabot/alerts", query: ["state": "open", "severity": "critical,high", "per_page": "100"], as: [Alert].self).value.count
            }
        }

        try await readFiles(repo, &f)

        if repo.ownerIsOrg {
            struct Org: Decodable, Sendable { var twoFactorRequirementEnabled: Bool? }
            f.orgRequiresTwoFactor = try await optional { try await self.get("/orgs/\(repo.owner)", as: Org.self).value.twoFactorRequirementEnabled } ?? nil
            struct Person: Decodable, Sendable { var login: String; var permissions: RepoDTO.Permissions? }
            f.outsideAdmins = try await optional {
                try await self.get("\(repo.path)/collaborators", query: ["affiliation": "outside", "per_page": "100"], as: [Person].self).value
                    .filter { $0.permissions?.admin == true }.map(\.login)
            } ?? []
        }
        return f
    }

    private func readBranchRules(_ repo: Repo, _ f: inout RepoFacts) async throws {
        struct Rule: Decodable, Sendable { var type: String }
        struct Branch: Decodable, Sendable { var protected: Bool }
        let branch = escaped(repo.defaultBranch)
        // An empty repository has no branch yet, so there is nothing to protect.
        guard let state = try await optional({ try await self.get("\(repo.path)/branches/\(branch)", as: Branch.self).value }) else { return }
        do {
            let rules = try await get("\(repo.path)/rules/branches/\(branch)", as: [Rule].self).value
            f.branchProtected = state.protected || rules.contains { $0.type == "pull_request" }
        } catch GitHubError.forbidden(let why) {
            f.branchProtected = state.protected
            f.rulesNeedPaidPlan = why.localizedCaseInsensitiveContains("upgrade")
        } catch GitHubError.notFound {
            f.branchProtected = state.protected
        }
        // The rules list answers with an empty list even where the plan does not allow rules. Ask the rulesets page too.
        // It also tells whether our rule is there already and only asleep.
        if f.branchProtected == false, !f.rulesNeedPaidPlan {
            do {
                if let old = try await rulesets(repo).first(where: { $0.isProtection(of: repo.defaultBranch) }) {
                    let full = try await ruleset(repo, old.id), wanted = Self.protectionRuleset(for: repo.defaultBranch)
                    if repo.isPrivate, Self.completed(full, with: wanted, branch: repo.defaultBranch) == Self.writable(full) {
                        // Nothing is missing, and still nothing happens: GitHub keeps rules of private repositories without applying them.
                        f.rulesNeedPaidPlan = true
                    } else {
                        let ours = Self.types(wanted)
                        var others = Self.types(full).filter { !ours.contains($0) }.map { $0.replacingOccurrences(of: "_", with: " ") }
                        // Someone alone in a repository could not merge any more, so this has to be said before.
                        let pull = full["rules"]?.list.first { $0["type"]?.text == "pull_request" }
                        if case .int(let n)? = pull?["parameters"]?["required_approving_review_count"], n > 0 { others.insert(n == 1 ? "1 approval before merging" : "\(n) approvals before merging", at: 0) }
                        f.idleRule = .init(name: old.name, isOff: old.enforcement != "active", others: others)
                    }
                }
            }
            catch GitHubError.forbidden(let why) { f.rulesNeedPaidPlan = why.localizedCaseInsensitiveContains("upgrade") }
            catch GitHubError.notFound {}
        }
    }

    private func readFiles(_ repo: Repo, _ f: inout RepoFacts) async throws {
        struct Tree: Decodable, Sendable { struct Entry: Decodable, Sendable { var path: String; var type: String }; var tree: [Entry] }
        guard let tree = try await optional({ try await self.get("\(repo.path)/git/trees/\(self.escaped(repo.defaultBranch))", query: ["recursive": "1"], as: Tree.self).value }) else { return }
        let paths = tree.tree.filter { $0.type == "blob" }.map(\.path)
        f.files = Set(paths.map { $0.lowercased() })
        let workflows = paths.filter { $0.hasPrefix(".github/workflows/") && ($0.hasSuffix(".yml") || $0.hasSuffix(".yaml")) }
        for path in workflows.prefix(25) {
            guard let file = try await optional({ try await self.file(repo, path) }) else { continue }
            f.actions += WorkflowFile.actions(in: file.text, file: path)
            if !WorkflowFile.statesPermissions(file.text) { f.workflowsWithoutPermissions.append((path as NSString).lastPathComponent) }
        }
    }

    /// Turns "you may not see this" into nil. Being offline or signed out still counts as a failure.
    private func optional<T: Sendable>(_ work: () async throws -> T) async throws -> T? {
        do { return try await work() } catch let error as GitHubError {
            switch error {
            case .forbidden, .notFound, .rejected, .unreadable: return nil
            default: throw error
            }
        }
    }

    nonisolated func escaped(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#%"))) ?? part
    }

    struct RepoFile: Sendable { var text: String; var sha: String }

    func file(_ repo: Repo, _ path: String) async throws -> RepoFile {
        struct Body: Decodable, Sendable { var content: String?; var sha: String }
        let body = try await get("\(repo.path)/contents/\(escaped(path))", as: Body.self).value
        let raw = Data(base64Encoded: body.content ?? "", options: .ignoreUnknownCharacters) ?? Data()
        return RepoFile(text: String(decoding: raw, as: UTF8.self), sha: body.sha)
    }

    // MARK: Fixing

    /// Makes the change. Returns the pull request when the fix is one.
    @discardableResult
    public func apply(_ fix: Fix, to repo: Repo) async throws -> URL? {
        switch fix {
        case .protectBranch:
            try await protectDefaultBranch(of: repo)
        case .readOnlyToken:
            try await send("PUT", "\(repo.path)/actions/permissions/workflow", body: .object(["default_workflow_permissions": .string("read")]))
        case .deleteDeployKey(let id, _):
            try await send("DELETE", "\(repo.path)/keys/\(id)")
        case .secretProtection:
            let on = JSON.object(["status": .string("enabled")])
            try await send("PATCH", repo.path, body: .object(["security_and_analysis": .object(["secret_scanning": on, "secret_scanning_push_protection": on])]))
        case .dependabotAlerts:
            try await send("PUT", "\(repo.path)/vulnerability-alerts")
        case .limitCollaborator(let login):
            try await send("PUT", "\(repo.path)/collaborators/\(escaped(login))", body: .object(["permission": .string("push")]))
        case .deleteMergedBranches:
            try await send("PATCH", repo.path, body: .object(["delete_branch_on_merge": .bool(true)]))
        case .pinActions(let uses):
            return try await openPinPull(repo, uses)
        case .addSecurityPolicy:
            return try await addPolicy(to: repo, text: Self.securityPolicy(for: repo), turnOnReports: false)
        case .addLicense:
            throw GitHubError.rejected("Choose a license first.")
        }
        return nil
    }

    // MARK: Branch rules

    struct Ruleset: Decodable, Sendable {
        var id: Int
        var name: String
        var target: String?
        var enforcement: String?
        func isProtection(of branch: String) -> Bool { (target ?? "branch") == "branch" && name.caseInsensitiveCompare(GitHubClient.protectionName(branch)) == .orderedSame }
    }

    static func protectionName(_ branch: String) -> String { "Protect \(branch)" }

    /// The repository's own rules. Those of its organization can't be changed here.
    private func rulesets(_ repo: Repo) async throws -> [Ruleset] {
        try await get("\(repo.path)/rulesets", query: ["includes_parents": "false", "per_page": "100"], as: [Ruleset].self).value
    }

    private func ruleset(_ repo: Repo, _ id: Int) async throws -> JSON {
        let (data, _) = try await getData("\(repo.path)/rulesets/\(id)")
        // Keys stay as GitHub writes them, because this goes back to GitHub.
        guard let full = try? JSONDecoder().decode(JSON.self, from: data) else { throw GitHubError.unreadable }
        return full
    }

    /// GitHub takes each name only once. A rule that is there already, for example switched off, is completed and switched on.
    func protectDefaultBranch(of repo: Repo, settling pause: Duration = .seconds(1)) async throws {
        let branch = repo.defaultBranch, all = try await rulesets(repo)
        var wanted = Self.protectionRuleset(for: branch), name = Self.protectionName(branch)
        if let old = all.first(where: { $0.isProtection(of: branch) }) {
            name = old.name
            try await send("PUT", "\(repo.path)/rulesets/\(old.id)", body: Self.completed(try await ruleset(repo, old.id), with: wanted, branch: branch))
        } else {
            // A rule for tags may have the name.
            let taken = Set(all.map { $0.name.lowercased() })
            var n = 2
            while taken.contains(name.lowercased()) { name = "\(Self.protectionName(branch)) \(n)"; n += 1 }
            if case .object(var fields) = wanted { fields["name"] = .string(name); wanted = .object(fields) }
            try await send("POST", "\(repo.path)/rulesets", body: wanted)
        }

        // Saved is not the same as working, so look. GitHub may need a moment.
        struct Rule: Decodable, Sendable { var type: String }
        for turn in 0..<4 {
            if turn > 0 { try await Task.sleep(for: pause) }
            guard let rules = try await optional({ try await self.get("\(repo.path)/rules/branches/\(self.escaped(branch))", as: [Rule].self).value }) else { return }
            if rules.contains(where: { $0.type == "pull_request" }) { return }
        }
        throw GitHubError.rejected("GitHub saved the rule “\(name)” but does not apply it to \(branch)." + (repo.isPrivate ? " Rules for private repositories need GitHub Pro or Team." : " Look at which branches it leaves out."))
    }

    /// The parts of a rule that GitHub takes back.
    static func writable(_ ruleset: JSON) -> JSON {
        guard case .object(let fields) = ruleset else { return ruleset }
        return .object(fields.filter { ["name", "target", "enforcement", "bypass_actors", "conditions", "rules"].contains($0.key) })
    }

    static func types(_ ruleset: JSON) -> [String] { ruleset["rules"]?.list.compactMap { $0["type"]?.text } ?? [] }

    /// Adds what is missing and switches the rule on. Whatever someone set up there stays as it is.
    static func completed(_ old: JSON, with wanted: JSON, branch: String) -> JSON {
        guard case .object(var fields) = writable(old) else { return wanted }
        fields["enforcement"] = .string("active")

        let has = types(old)
        fields["rules"] = .array((old["rules"]?.list ?? []) + (wanted["rules"]?.list ?? []).filter { $0["type"]?.text.map { !has.contains($0) } ?? false })

        let same = ["~DEFAULT_BRANCH", "refs/heads/\(branch)"]
        var names: [String: JSON] = [:], conditions: [String: JSON] = [:]
        if case .object(let kept)? = old["conditions"] { conditions = kept }
        if case .object(let kept)? = conditions["ref_name"] { names = kept }
        let include = names["include"]?.list ?? []
        names["include"] = .array(include.contains { $0.text.map { $0 == "~ALL" || same.contains($0) } ?? false } ? include : include + [.string("~DEFAULT_BRANCH")])
        names["exclude"] = .array((names["exclude"]?.list ?? []).filter { !same.contains($0.text ?? "") })
        conditions["ref_name"] = .object(names)
        fields["conditions"] = .object(conditions)
        return .object(fields)
    }

    static func protectionRuleset(for branch: String) -> JSON {
        .object([
            "name": .string(protectionName(branch)), "target": .string("branch"), "enforcement": .string("active"),
            "conditions": .object(["ref_name": .object(["include": .array([.string("~DEFAULT_BRANCH")]), "exclude": .array([])])]),
            "rules": .array([
                .object(["type": .string("deletion")]),
                .object(["type": .string("non_fast_forward")]),
                .object(["type": .string("pull_request"), "parameters": .object([
                    "required_approving_review_count": .int(0), "dismiss_stale_reviews_on_push": .bool(false),
                    "require_code_owner_review": .bool(false), "require_last_push_approval": .bool(false),
                    "required_review_thread_resolution": .bool(false),
                ])]),
            ]),
        ])
    }

    /// Opens a pull request with SECURITY.md, and turns on the private reports it points to.
    public func addPolicy(to repo: Repo, text: String, turnOnReports: Bool) async throws -> URL? {
        var isOn = false
        if turnOnReports {
            // An organization or an older GitHub server may not allow it. The policy is still worth having.
            isOn = try await optional { try await self.send("PUT", "\(repo.path)/private-vulnerability-reporting") } != nil
        }
        return try await openPull(
            repo, branch: Fix.addSecurityPolicy.branch!, title: "Add a security policy",
            body: "Tells people how to report a problem in private.\n\n" + (isOn ? "Private vulnerability reporting is on, so reports reach you through the Security tab." : "Turn on private vulnerability reporting under Settings, then Advanced Security, so the link works."),
            files: ["SECURITY.md": (text, nil)]
        )
    }

    public func licenses() async throws -> [License] { License.sorted(try await get("/licenses", query: ["per_page": "100"], as: [License].self).value) }
    public func license(_ key: String) async throws -> License { try await get("/licenses/\(escaped(key))", as: License.self).value }

    public func addLicense(_ license: License, to repo: Repo, year: String, holder: String) async throws -> URL? {
        guard let text = license.text(year: year, holder: holder) else { throw GitHubError.unreadable }
        return try await openPull(
            repo, branch: Fix.addLicense.branch!, title: "Add the \(license.name)", body: "Says what other people may do with this code. Text from GitHub’s license templates.", files: ["LICENSE": (text, nil)]
        )
    }

    public static func securityPolicy(for repo: Repo) -> String {
        """
        # Security policy

        Found a security problem in \(repo.name)? Please report it in private.

        1. Open \(repo.webURL.absoluteString)/security/advisories/new
        2. Say what you found, how to reproduce it, and which version you used.

        Please don't open a public issue for it.

        """
    }

    private func openPinPull(_ repo: Repo, _ uses: [ActionUse]) async throws -> URL? {
        struct Commit: Decodable, Sendable { var sha: String }
        var commits: [String: String] = [:]
        for use in uses {
            let key = "\(use.action)@\(use.ref)"
            if commits[key] != nil { continue }
            commits[key] = try await get("/repos/\(use.repository)/commits/\(escaped(use.ref))", as: Commit.self).value.sha
        }
        var files: [String: (String, String?)] = [:]
        for path in Set(uses.map(\.file)) {
            let old = try await file(repo, path)
            let new = WorkflowFile.pin(old.text, commits: commits)
            if new != old.text { files[path] = (new, old.sha) }
        }
        guard !files.isEmpty else { throw GitHubError.rejected("These actions are already pinned. Check again.") }
        let list = commits.sorted { $0.key < $1.key }.map { "- `\($0.key)` → `\($0.value.prefix(12))`" }.joined(separator: "\n")
        return try await openPull(
            repo, branch: "shipdeck/pin-actions", title: "Pin third-party actions to commits",
            body: "A tag can be moved to different code. A commit can't.\n\n\(list)\n\nThe old tag stays as a comment. Dependabot can keep these up to date.", files: files
        )
    }

    private func openPull(_ repo: Repo, branch: String, title: String, body: String, files: [String: (String, String?)]) async throws -> URL? {
        struct Ref: Decodable, Sendable { struct Object: Decodable, Sendable { var sha: String }; var object: Object }
        let head = try await get("\(repo.path)/git/ref/heads/\(escaped(repo.defaultBranch))", as: Ref.self).value.object.sha
        var name = "\(branch)-\(head.prefix(7))"
        func start() async throws { try await send("POST", "\(repo.path)/git/refs", body: .object(["ref": .string("refs/heads/\(name)"), "sha": .string(head)])) }
        do { try await start() } catch GitHubError.rejected {
            // The branch is there from an earlier try. Show its pull request, or start on a fresh branch.
            struct Open: Decodable, Sendable { var htmlUrl: URL }
            if let open = try await get("\(repo.path)/pulls", query: ["head": "\(repo.owner):\(name)", "state": "open"], as: [Open].self).value.first { return open.htmlUrl }
            name += "-\(Int.random(in: 1000...9999))"
            try await start()
        }
        do {
            for (path, content) in files.sorted(by: { $0.key < $1.key }) {
                var fields: [String: JSON] = [
                    "message": .string(title), "branch": .string(name), "content": .string(Data(content.0.utf8).base64EncodedString()),
                ]
                if let sha = content.1 { fields["sha"] = .string(sha) }
                try await send("PUT", "\(repo.path)/contents/\(escaped(path))", body: .object(fields))
            }
            let data = try await send("POST", "\(repo.path)/pulls", body: .object([
                "title": .string(title), "head": .string(name), "base": .string(repo.defaultBranch), "body": .string(body),
            ]))
            struct Made: Decodable { var htmlUrl: URL }
            return try? Self.decoder.decode(Made.self, from: data).htmlUrl
        } catch {
            // Leave nothing half-done behind.
            try? await send("DELETE", "\(repo.path)/git/refs/heads/\(name)")
            throw error
        }
    }
}
