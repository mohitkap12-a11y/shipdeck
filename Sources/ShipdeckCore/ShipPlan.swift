import Foundation

// MARK: - Before

/// One thing that has to be right before a version goes out.
public struct ReleaseCheck: Hashable, Identifiable, Sendable {
    /// `unsure` is for what GitHub does not tell. It never holds a release up.
    public enum State: Sendable { case ok, running, unsure, bad }
    public enum Fix: Hashable, Sendable { case rerun(run: Int), secret(String), issue(Int), notes, version }
    public var id: String
    public var state: State
    public var title: String
    public var detail: String
    public var fix: Fix?
    public init(_ id: String, _ state: State, _ title: String, _ detail: String, fix: Fix? = nil) { self.id = id; self.state = state; self.title = title; self.detail = detail; self.fix = fix }
}

/// What GitHub said, for the checks.
public struct ReleaseFacts: Sendable {
    public var runs: [WorkflowRun] = []
    public var isTagTaken = false
    /// nil when this sign-in may not see them.
    public var secrets: Set<String>?
    public var variables: Set<String>?
    public var issues: [Issue] = []
    /// The numbers of the betas this version already has.
    public var betas: [Int] = []
    /// Whether the release workflow says anything about betas. nil when it could not be read.
    public var mentionsBetas: Bool?
    /// The release workflow as it is in the commit that ships. The product can hold an older reading of it.
    public var workflow: ReleaseWorkflow?
    public var main = MainRules()
    public init() {}
}

public enum ReleaseChecks {
    public static func make(repo: Repo, product: Product, version: Version, last: Version?, notes: String, facts: ReleaseFacts, now: Date) -> [ReleaseCheck] {
        var out: [ReleaseCheck] = []
        // A beta is there to find out what is wrong, so missing notes and open issues don't hold it up.
        let isBeta = version.extra != nil
        let branch = repo.defaultBranch, tag = product.tagPrefix + version.description

        // Only what a push to the main branch started. A nightly job says nothing about this version.
        let runs = Dictionary(grouping: facts.runs.filter { $0.event == "push" && $0.branch == branch }, by: \.workflowID).values.compactMap { $0.max { ($0.number, $0.attempt) < ($1.number, $1.attempt) } }.sorted { $0.name < $1.name }
        for run in runs where run.state == .failed || run.state == .cancelled {
            out.append(ReleaseCheck("run \(run.number)", .bad, run.state == .failed ? "“\(run.name)” fails on \(branch)" : "“\(run.name)” was stopped on \(branch)", "It has to pass for the commit that goes out", fix: .rerun(run: run.number)))
        }
        let live = runs.filter(\.state.isLive)
        if !live.isEmpty { out.append(ReleaseCheck("runs", .running, "Checks still run on \(branch)", live.map(\.name).joined(separator: ", "))) }
        else if runs.isEmpty { out.append(ReleaseCheck("runs", .unsure, "Nothing tests \(branch)", "No workflow ran for the newest commit")) }
        else if out.isEmpty { out.append(ReleaseCheck("runs", .ok, "All checks passed on \(branch)", runs.count == 1 ? runs[0].name : "\(runs.count) workflows")) }

        let lines = notes.split(separator: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("* ") }.count
        if isBeta { out.append(ReleaseCheck("notes", .ok, "The change log stays as it is", "The notes wait for \(version.finished)")) }
        else if notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(ReleaseCheck("notes", .bad, "The notes are empty", "People read them to decide whether to update", fix: .notes)) }
        else {
            let place = product.notesPath.map { "go to \($0) with today’s date" } ?? "go to the GitHub release"
            out.append(ReleaseCheck("notes", .ok, "The notes are written", (lines == 0 ? "They " : lines == 1 ? "1 line, " : "\(lines) lines, ") + place))
        }

        // Said before, because it can take someone else.
        if facts.main.approvals > 0, (!isBeta && product.notesPath != nil) || !product.versionFiles.isEmpty {
            out.append(ReleaseCheck("approval", .unsure, "Someone has to approve the notes", "\(branch) takes only approved pull requests, and GitHub does not count your own approval"))
        }

        if facts.isTagTaken { out.append(ReleaseCheck("version", .bad, "\(tag) is taken", "That tag is already on GitHub", fix: .version)) }
        else if let last, !(version > last) { out.append(ReleaseCheck("version", .bad, "\(version) is not newer than \(last)", "People would not get it as an update", fix: .version)) }
        else { out.append(ReleaseCheck("version", .ok, "\(version) is free", last.map { "The last one is \($0)" } ?? "It is the first one")) }

        if let flow = product.workflow {
            if !flow.starts(on: tag) { out.append(ReleaseCheck("workflow", .bad, "\(flow.file) does not start on \(tag)", "It waits for \(flow.tags.joined(separator: ", "))", fix: .version)) }
            else { out.append(ReleaseCheck("workflow", .ok, "\(flow.file) builds it", flow.trigger == .tag ? "It starts when \(tag) is pushed" : "It starts when the release is published")) }

            if isBeta, flow.starts(on: tag) {
                out.append(facts.mentionsBetas == true ? ReleaseCheck("beta", .ok, "\(flow.file) knows betas", "It decides who gets this one") : ReleaseCheck("beta", .unsure, "\(flow.file) may send it to everyone", facts.mentionsBetas == nil ? "Shipdeck could not read it" : "It says nothing about betas"))
            }

            let flow = facts.workflow ?? flow
            let needed = flow.secrets.map { ($0, facts.secrets, "secret") } + flow.variables.map { ($0, facts.variables, "variable") }
            let missing = needed.filter { name, known, _ in known.map { !$0.contains(name) } ?? false }
            if !needed.isEmpty {
                if facts.secrets == nil || (facts.variables == nil && !flow.variables.isEmpty) {
                    out.append(ReleaseCheck("secrets", .unsure, "Can’t see the secrets", "This sign-in may not list them. \(flow.file) needs \(needed.count)"))
                } else if missing.isEmpty { out.append(ReleaseCheck("secrets", .ok, needed.count == 1 ? "Its secret is there" : "All \(needed.count) secrets are there", "GitHub shows names, not whether they still work")) }
                else if flow.usesEnvironment {
                    out.append(ReleaseCheck("secrets", .unsure, "Some secrets may be in an environment", missing.map(\.0).joined(separator: ", ")))
                }
                else { for (name, _, kind) in missing { out.append(ReleaseCheck("secret \(name)", .bad, "The \(kind) \(name) is missing", "\(flow.file) asks for it", fix: kind == "secret" ? .secret(name) : nil)) } }
            }
            if let secrets = facts.secrets, let variables = facts.variables, !flow.usesEnvironment {
                for name in flow.optional ?? [] where !secrets.contains(name) && !variables.contains(name) { out.append(ReleaseCheck("optional \(name)", .unsure, "\(name) is not set", "\(flow.file) asks whether it is there, so part of it may be skipped")) }
            }
        } else { out.append(ReleaseCheck("workflow", .unsure, "No workflow builds it", "Shipdeck tags the commit and writes the GitHub release")) }

        if isBeta { return out }
        let blocking = facts.issues.filter { issue in issue.isOpen && issue.labels.contains { $0.name.range(of: "block", options: .caseInsensitive) != nil } }
        for issue in blocking.prefix(5) { out.append(ReleaseCheck("issue \(issue.number)", .bad, "#\(issue.number) is marked as blocking", issue.title, fix: .issue(issue.number))) }
        if blocking.isEmpty { out.append(ReleaseCheck("issues", .ok, "No open issue blocks it", facts.issues.isEmpty ? "Nothing is open" : "\(facts.issues.count) open, none with a “blocker” label")) }
        return out
    }
}

// MARK: - The plan

/// The steps of one release. It is saved after every change, so a stopped release goes on where it was.
public struct ShipPlan: Codable, Hashable, Sendable {
    public enum Step: String, Codable, Sendable { case notes, tag, release, build, publish }

    public var repoID: String
    public var version: Version
    public var tag: String
    public var notes: String
    /// `2026-12-27`
    public var date: String
    public var product: Product
    /// The commit everyone looked at. Nothing newer goes along unseen.
    public var head: String
    public var startedAt: Date

    /// The main branch is protected, so the notes take the way through a pull request. nil in plans from before 1.1.
    public var viaPull: Bool?

    /// Set step by step.
    public var pull: Int?
    /// The commit in the pull request. Nothing else gets merged.
    public var pullHead: String?
    /// What the pull request still waits for.
    public var waits: String?
    public var commit: String?
    public var taggedAt: Date?
    public var workflowID: Int?
    public var run: Int?
    public var finishedAt: Date?
    /// Why it does not go on by itself.
    public var problem: String?
    public var isStopped = false

    public init(repoID: String, version: Version, notes: String, date: String, product: Product, head: String, startedAt: Date) {
        self.repoID = repoID; self.version = version; self.tag = product.tagPrefix + version.description; self.notes = notes; self.date = date; self.product = product; self.head = head; self.startedAt = startedAt
    }

    /// For testing, before the version itself.
    public var isBeta: Bool { version.extra != nil }
    /// The change log it writes to. A beta leaves it alone, so its notes are still there for the version itself.
    public var notesPath: String? { isBeta ? nil : product.notesPath }
    public var writesFiles: Bool { notesPath != nil || !product.versionFiles.isEmpty }
    public var message: String { "Release \(version)" }
    public var steps: [Step] {
        let first: [Step] = writesFiles ? [.notes] : []
        switch product.workflow?.trigger {
        case .tag: return first + [.tag, .build, .publish]
        case .release: return first + [.release, .build]
        case nil: return first + [.release]
        }
    }
    /// The first step after which people can get the version.
    public var opensAt: Step { product.workflow?.trigger == .tag ? .publish : .release }

    /// Whether the workflow has reached the step that publishes.
    public func isPublishing(_ jobs: [Job]) -> Bool {
        guard let name = product.workflow?.publishes else { return false }
        // Names with an expression in them are filled in by GitHub, so only the part before it can be compared.
        let known = name.components(separatedBy: "${{")[0].trimmingCharacters(in: .whitespaces)
        guard !known.isEmpty else { return false }
        return jobs.contains { $0.steps.contains { step in (step.name == name || (known.count > 5 && step.name.hasPrefix(known))) && ![.waiting, .skipped, .cancelled].contains(step.state) } }
    }

    /// People may already have the version.
    public func isOut(run: WorkflowRun?, jobs: [Job]) -> Bool {
        guard taggedAt != nil else { return false }
        return opensAt == .release || run?.state == .passed || isPublishing(jobs)
    }

    public func state(of step: Step, run: WorkflowRun?, jobs: [Job]) -> CheckState {
        let halted: CheckState = problem != nil ? .failed : isStopped ? .cancelled : .running
        switch step {
        case .notes: return commit != nil ? .passed : halted
        case .tag, .release: return taggedAt != nil ? .passed : commit != nil || !writesFiles ? halted : .waiting
        case .build:
            guard taggedAt != nil else { return .waiting }
            guard let run else { return halted }
            if opensAt == .publish, isPublishing(jobs) || run.state == .passed { return .passed }
            return run.state == .waiting ? .running : run.state
        case .publish:
            guard taggedAt != nil, let run else { return .waiting }
            if run.state == .passed { return .passed }
            guard isPublishing(jobs) else { return .waiting }
            return run.state == .waiting ? .running : run.state
        }
    }

    public func isDone(run: WorkflowRun?) -> Bool { taggedAt != nil && (product.workflow == nil || run?.state == .passed) }
    /// It waits for a person.
    public func needsHelp(run: WorkflowRun?) -> Bool { problem != nil || isStopped || run?.state == .failed || run?.state == .cancelled }
}

// MARK: - GitHub

extension GitHubClient {
    private struct Named: Decodable, Sendable { var sha: String }
    private struct Ref: Decodable, Sendable { struct Target: Decodable, Sendable { var sha: String; var type: String }; var object: Target }

    /// The text of a file, or nil when there is none.
    public func words(_ repo: Repo, _ path: String, ref: String) async throws -> String? {
        do { return String(decoding: try await getData("\(repo.path)/contents/\(Self.escape(path))", query: ["ref": ref], accept: "application/vnd.github.raw+json").0, as: UTF8.self) } catch GitHubError.notFound { return nil }
    }

    /// The commit a tag points to. nil when nobody made that tag.
    public func commit(ofTag tag: String, _ repo: Repo) async throws -> String? {
        do {
            let ref: Ref = try await get("\(repo.path)/git/ref/tags/\(Self.escape(tag))").value
            guard ref.object.type == "tag" else { return ref.object.sha }
            return try await get("\(repo.path)/git/tags/\(ref.object.sha)", as: Ref.self).value.object.sha
        } catch GitHubError.notFound { return nil }
    }

    private struct Commit: Decodable, Sendable { struct Tree: Decodable, Sendable { var sha: String }; var tree: Tree; var parents: [Named]?; var message: String? }

    /// Makes one commit with several files on top of `head`. No branch points to it yet.
    func commitFiles(_ repo: Repo, _ files: [String: String], message: String, on head: String) async throws -> String {
        let base = try await get("\(repo.path)/git/commits/\(head)", as: Commit.self).value.tree.sha
        func sha(_ data: Data) throws -> String {
            guard let made = try? JSONDecoder().decode(Named.self, from: data) else { throw GitHubError.unreadable }
            return made.sha
        }
        let entries = files.sorted { $0.key < $1.key }.map { JSON.object(["path": .string($0.key), "mode": .string("100644"), "type": .string("blob"), "content": .string($0.value)]) }
        let tree = try sha(await send("POST", "\(repo.path)/git/trees", body: .object(["base_tree": .string(base), "tree": .array(entries)])))
        return try sha(await send("POST", "\(repo.path)/git/commits", body: .object(["message": .string(message), "tree": .string(tree), "parents": .array([.string(head)])])))
    }

    /// Writes several files in one commit on top of `head`. Fails when the branch has moved on.
    public func write(_ repo: Repo, _ files: [String: String], message: String, branch: String, on head: String) async throws -> String {
        let commit = try await commitFiles(repo, files, message: message, on: head)
        do { try await send("PATCH", "\(repo.path)/git/refs/heads/\(Self.escape(branch))", body: .object(["sha": .string(commit), "force": .bool(false)])) } catch GitHubError.rejected(let why) where why.localizedCaseInsensitiveContains("fast forward") {
            // The app may have been closed right after its own commit. That one counts.
            let now = try await self.head(repo, branch).sha, last = try await get("\(repo.path)/git/commits/\(now)", as: Commit.self).value
            if last.message == message, last.parents?.first?.sha == head { return now }
            throw GitHubError.rejected("Someone pushed to \(branch) after you looked at this release. Nothing was changed. Start again to see what is new.")
        }
        return commit
    }

    /// Does the next thing that is still open. The run itself is followed by whoever shows it.
    public func advance(_ plan: ShipPlan, _ repo: Repo) async throws -> ShipPlan {
        var plan = plan
        if plan.commit == nil, let number = plan.pull { return try await followPull(plan, repo, number) }
        if plan.commit == nil {
            var files: [String: String] = [:]
            if let path = plan.notesPath {
                let old = try await words(repo, path, ref: plan.head), new = Changelog.add(plan.version, date: plan.date, notes: plan.notes, to: old)
                if new != old { files[path] = new }
            }
            var package: String?
            if plan.product.versionFiles.contains("Cargo.toml"), let text = try await words(repo, "Cargo.toml", ref: plan.head) { package = VersionFile.field("name", in: ["package"], text) }
            for path in plan.product.versionFiles { if let text = try await words(repo, path, ref: plan.head), let new = VersionFile.set(plan.version, in: path, text, package: package) { files[path] = new } }
            if files.isEmpty { plan.commit = plan.head; return plan }
            if try await mainRules(repo).needsPull { return try await openPull(plan, repo, files) }
            do { plan.commit = try await write(repo, files, message: plan.message, branch: repo.defaultBranch, on: plan.head) } catch where Self.isProtection(error) { return try await openPull(plan, repo, files) }
            return plan
        }
        guard let commit = plan.commit else { return plan }
        if plan.taggedAt == nil {
            if let there = try await self.commit(ofTag: plan.tag, repo) {
                guard there == commit else { throw GitHubError.rejected("The tag \(plan.tag) is already on another commit.") }
            } else if plan.opensAt == .release {
                try await createRelease(repo, tag: plan.tag, target: commit, name: plan.version.description, text: plan.notes, writesNotes: false, draft: false, prerelease: plan.version.extra != nil)
            } else {
                try await send("POST", "\(repo.path)/git/refs", body: .object(["ref": .string("refs/tags/\(plan.tag)"), "sha": .string(commit)]))
            }
            plan.taggedAt = Date()
            return plan
        }
        if let flow = plan.product.workflow, plan.run == nil {
            if plan.workflowID == nil { plan.workflowID = try await workflows(repo).first { $0.path == flow.path }?.id }
            let event = flow.trigger == .tag ? "push" : "release", tag = plan.tag, id = plan.workflowID
            plan.run = try await runs(repo, sha: commit).filter { $0.event == event && $0.branch == tag && (id == nil || $0.workflowID == id) }.max { $0.number < $1.number }?.number
        }
        return plan
    }

    public func deleteTag(_ tag: String, _ repo: Repo) async throws { try await send("DELETE", "\(repo.path)/git/refs/tags/\(Self.escape(tag))") }

    /// Puts the notes on the GitHub release that the workflow made, when it left them out.
    public func fillNotes(_ plan: ShipPlan, _ repo: Repo) async throws {
        struct Made: Decodable, Sendable { var id: Int; var body: String? }
        guard !plan.notes.isEmpty, let made = try? await get("\(repo.path)/releases/tags/\(Self.escape(plan.tag))", as: Made.self).value, (made.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try await send("PATCH", "\(repo.path)/releases/\(made.id)", body: .object(["body": .string(plan.notes)]))
    }

    /// The names of the secrets and variables a workflow can use. nil when this sign-in may not see them.
    public func secretNames(_ repo: Repo) async throws -> Set<String>? { try await names(repo, "secrets", inOrganization: repo.ownerIsOrg) }
    public func variableNames(_ repo: Repo) async throws -> Set<String>? { try await names(repo, "variables", inOrganization: repo.ownerIsOrg) }

    private func names(_ repo: Repo, _ kind: String, inOrganization: Bool) async throws -> Set<String>? {
        struct Item: Decodable, Sendable { var name: String }
        struct Answer: Decodable, Sendable { var secrets: [Item]?; var variables: [Item]? }
        func read(_ path: String) async throws -> Set<String>? {
            do {
                let answer = try await get("\(repo.path)/actions/\(path)", query: ["per_page": kind == "variables" ? "30" : "100"], as: Answer.self).value
                return Set((answer.secrets ?? answer.variables ?? []).map { $0.name.uppercased() })
            } catch GitHubError.notFound { return nil } catch GitHubError.forbidden { return nil }
        }
        guard let mine = try await read(kind) else { return nil }
        guard inOrganization else { return mine }
        return mine.union(try await read("organization-\(kind)") ?? [])
    }

    /// The numbers of the tags like `v1.2.0-beta.3`.
    public func betas(of tag: String, _ repo: Repo) async throws -> [Int] {
        struct Ref: Decodable, Sendable { var ref: String }
        let start = "\(tag)-beta."
        do { return try await get("\(repo.path)/git/matching-refs/tags/\(Self.escape(start))", as: [Ref].self).value.compactMap { Int($0.ref.replacingOccurrences(of: "refs/tags/\(start)", with: "")) }.sorted() } catch GitHubError.notFound { return [] }
    }

    public func releaseFacts(_ repo: Repo, _ product: Product, tag: String, head: String) async throws -> ReleaseFacts {
        var f = ReleaseFacts()
        do { f.runs = try await runs(repo, sha: head) } catch GitHubError.notFound {} catch GitHubError.forbidden {}
        f.isTagTaken = try await commit(ofTag: tag, repo) != nil
        f.main = (try? await mainRules(repo)) ?? MainRules()
        if Version.split(tag)?.version.extra == nil { f.betas = try await betas(of: tag, repo) }
        if let flow = product.workflow {
            let text = try? await words(repo, flow.path, ref: head)
            f.mentionsBetas = text.map(ReleaseWorkflow.mentionsBetas)
            f.workflow = text.flatMap { ReleaseWorkflow.read(path: flow.path, text: $0) }
            let now = f.workflow ?? flow, hasOptional = now.optional?.isEmpty == false
            f.secrets = now.secrets.isEmpty && !hasOptional ? [] : try await secretNames(repo)
            f.variables = now.variables.isEmpty && !hasOptional ? [] : try await variableNames(repo)
        }
        do { f.issues = try await issues(repo, open: true) } catch GitHubError.notFound {} catch GitHubError.rejected {}
        return f
    }

    // MARK: Reading what a product is

    /// Reads the repository and says what ships from it. `kept` keeps what someone saved.
    public func discover(_ repo: Repo, tagPrefix: String?) async throws -> (product: Product, found: [FoundOutlet]) {
        struct Home: Decodable, Sendable { var homepage: String? }
        let paths = try await tree(repo, ref: repo.defaultBranch).filter { !$0.isFolder }.map(\.path)
        var files: [String: String] = [:]
        for path in ProductFinder.interesting(paths) { files[path] = try await words(repo, path, ref: repo.defaultBranch) }
        let homepage = try await get(repo.path, as: Home.self).value.homepage
        let found = ProductFinder.outlets(owner: repo.owner, name: repo.name, homepage: homepage, files: files)
        let flows = files.filter { $0.key.hasPrefix(".github/workflows/") }.compactMap { ReleaseWorkflow.read(path: $0.key, text: $0.value) }
        // A tag says more than a release, and a file called release more than one called docs.
        let flow = flows.filter { $0.secrets.count > 0 || $0.publishes != nil || $0.file.contains("release") || $0.file.contains("publish") }.min { a, b in
            func rank(_ w: ReleaseWorkflow) -> (Int, Int, String) { (w.trigger == .tag ? 0 : 1, w.file.contains("release") ? 0 : 1, w.path) }
            return rank(a) < rank(b)
        }
        let versions = ProductFinder.versionFiles.filter { path in
            guard paths.contains(path) else { return false }
            if path == "package-lock.json" { return files["package.json"].flatMap { VersionFile.version(in: "package.json", $0) } != nil }
            if path == "Cargo.lock" { return files["Cargo.toml"].flatMap { VersionFile.version(in: "Cargo.toml", $0) } != nil }
            return files[path].flatMap { VersionFile.version(in: path, $0) } != nil
        }
        let fromPattern = flow?.tags.first { !$0.hasPrefix("!") }.map { $0.prefix { $0.isLetter || $0 == "-" || $0 == "/" || $0 == "_" || $0 == "@" } }.map(String.init)
        return (Product(outlets: found.filter(\.isSure).map(\.outlet), workflow: flow, notesPath: ProductFinder.notesPath(paths), versionFiles: versions, tagPrefix: tagPrefix ?? fromPattern ?? "v"), found)
    }
}

// MARK: - All repositories at once

/// The newest version of a repository, for the list of products.
public struct Latest: Codable, Hashable, Sendable {
    public var tag: String?
    public var name: String?
    public var date: Date?
    public var releaseID: Int?
    public var head: String
    public var hasReleaseWorkflow: Bool
    public init(tag: String?, name: String? = nil, date: Date? = nil, releaseID: Int? = nil, head: String = "", hasReleaseWorkflow: Bool = false) { self.tag = tag; self.name = name; self.date = date; self.releaseID = releaseID; self.head = head; self.hasReleaseWorkflow = hasReleaseWorkflow }
    public var version: Version? { tag.flatMap { Version.split($0)?.version } }
}

extension GitHubClient {
    /// The newest version of each repository. Those without anything to release are left out.
    public func latest(_ repos: [Repo]) async throws -> [Repo.ID: Latest] {
        struct Item: Decodable, Sendable {
            struct Out: Decodable, Sendable { var databaseId: Int?; var name: String?; var tagName: String; var publishedAt: Date? }
            struct Branch: Decodable, Sendable { struct Target: Decodable, Sendable { var oid: String }; var target: Target? }
            struct Folder: Decodable, Sendable { struct Entry: Decodable, Sendable { var name: String }; var entries: [Entry]? }
            struct Tags: Decodable, Sendable { struct Tag: Decodable, Sendable { struct Target: Decodable, Sendable { struct Person: Decodable, Sendable { var date: Date? }; var committedDate: Date?; var tagger: Person? }; var name: String; var target: Target? }; var nodes: [Tag?]? }
            var latestRelease: Out?; var defaultBranchRef: Branch?; var flows: Folder?; var refs: Tags?
        }
        var out: [Repo.ID: Latest] = [:]
        for start in stride(from: 0, to: repos.count, by: 25) {
            let part = Array(repos[start..<min(start + 25, repos.count)])
            var variables: [String: JSON] = [:], names: [String] = [], body: [String] = []
            for (i, repo) in part.enumerated() {
                variables["o\(i)"] = .string(repo.owner)
                variables["n\(i)"] = .string(repo.name)
                names.append("$o\(i): String!, $n\(i): String!")
                body.append("r\(i): repository(owner: $o\(i), name: $n\(i)) { ...f }")
            }
            let answer: [String: Item?] = try await ask("""
            query(\(names.joined(separator: ", "))) { \(body.joined(separator: " ")) }
            fragment f on Repository {
              latestRelease { databaseId name tagName publishedAt }
              defaultBranchRef { target { oid } }
              flows: object(expression: "HEAD:.github/workflows") { ... on Tree { entries { name } } }
              refs(refPrefix: "refs/tags/", first: 5, orderBy: {field: TAG_COMMIT_DATE, direction: DESC}) { nodes { name target { ... on Commit { committedDate } ... on Tag { tagger { date } } } } }
            }
            """, variables: variables, allowsGaps: true)
            for (i, repo) in part.enumerated() {
                guard case let item?? = answer["r\(i)"], let head = item.defaultBranchRef?.target?.oid else { continue }
                let hasFlow = item.flows?.entries?.contains { $0.name.range(of: "release|publish", options: [.regularExpression, .caseInsensitive]) != nil } ?? false
                // A tag that is newer than the newest release may be one that GitHub does not list as a release.
                let tag = (item.refs?.nodes ?? []).compactMap { $0 }.first { Version.split($0.name).map { $0.version.extra == nil } ?? false }
                if let r = item.latestRelease, Version.split(r.tagName) != nil {
                    out[repo.id] = Latest(tag: r.tagName, name: r.name, date: r.publishedAt, releaseID: r.databaseId, head: head, hasReleaseWorkflow: hasFlow)
                } else if let tag { out[repo.id] = Latest(tag: tag.name, date: tag.target?.committedDate ?? tag.target?.tagger?.date, head: head, hasReleaseWorkflow: hasFlow) }
                else if hasFlow { out[repo.id] = Latest(tag: nil, head: head, hasReleaseWorkflow: true) }
            }
        }
        return out
    }

    /// Everything on the default branch that came after the tag.
    public func waiting(_ repo: Repo, since tag: String?) async throws -> Unshipped {
        struct Person: Decodable, Sendable { var login: String; var __typename: String? }
        struct Commit: Decodable, Sendable {
            struct Author: Decodable, Sendable { struct User: Decodable, Sendable { var login: String }; var name: String?; var user: User? }
            struct Parents: Decodable, Sendable { var totalCount: Int }
            struct Pulls: Decodable, Sendable { struct Pull: Decodable, Sendable { var number: Int; var title: String; var headRefName: String; var baseRefName: String; var mergedAt: Date?; var author: Person? }; var nodes: [Pull?]? }
            var oid: String; var message: String; var committedDate: Date; var author: Author?; var parents: Parents; var associatedPullRequests: Pulls?
        }
        struct List: Decodable, Sendable { var totalCount: Int; var nodes: [Commit?]? }
        struct Answer: Decodable, Sendable {
            struct Repository: Decodable, Sendable {
                struct Ref: Decodable, Sendable { struct Compare: Decodable, Sendable { var aheadBy: Int; var commits: List }; var compare: Compare? }
                struct Branch: Decodable, Sendable { struct Target: Decodable, Sendable { var oid: String; var history: List? }; var target: Target? }
                var ref: Ref?; var defaultBranchRef: Branch?
            }
            var repository: Repository?
        }
        let fields = "totalCount nodes { oid message committedDate author { name user { login } } parents { totalCount } associatedPullRequests(first: 3) { nodes { number title headRefName baseRefName mergedAt author { login __typename } } } }"
        let compare = "ref(qualifiedName: $tag) { compare(headRef: $head) { aheadBy commits(last: 100) { \(fields) } } }"
        var variables: [String: JSON] = ["o": .string(repo.owner), "n": .string(repo.name)]
        if let tag { variables["tag"] = .string("refs/tags/\(tag)"); variables["head"] = .string(repo.defaultBranch) }
        let answer: Answer = try await ask("""
        query($o: String!, $n: String!\(tag == nil ? "" : ", $tag: String!, $head: String!")) { repository(owner: $o, name: $n) {
          defaultBranchRef { target { oid ... on Commit { \(tag == nil ? "history(first: 60) { \(fields) }" : "oid") } } }
          \(tag == nil ? "" : compare)
        } }
        """, variables: variables)
        guard let r = answer.repository, let head = r.defaultBranchRef?.target else { throw GitHubError.notFound }
        guard let list = tag == nil ? head.history : r.ref?.compare?.commits else { return Unshipped(since: tag, head: head.oid, changes: []) }

        var seen = Set<Int>(), changes: [Change] = []
        for c in (list.nodes ?? []).compactMap({ $0 }) {
            if let pull = c.associatedPullRequests?.nodes?.compactMap({ $0 }).first(where: { $0.mergedAt != nil && $0.baseRefName == repo.defaultBranch }) {
                guard seen.insert(pull.number).inserted else { continue }
                changes.append(Change(title: pull.title, number: pull.number, sha: c.oid, author: (pull.author?.login ?? "ghost") + (pull.author?.__typename == "Bot" ? "[bot]" : ""), branch: pull.headRefName, date: pull.mergedAt ?? c.committedDate))
            } else if c.parents.totalCount < 2 { changes.append(Change(title: String(c.message.split(separator: "\n").first ?? ""), sha: c.oid, author: c.author?.user?.login ?? c.author?.name ?? "", date: c.committedDate)) }
        }
        return Unshipped(since: tag, head: head.oid, changes: changes.sorted { $0.date > $1.date }, isPartial: list.totalCount > (list.nodes?.count ?? 0))
    }
}
