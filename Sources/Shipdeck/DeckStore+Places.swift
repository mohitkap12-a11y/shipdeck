import AppKit
import ShipdeckCore
import SwiftUI

/// Moving between the parts of a repository, and reading what the open one needs.
extension DeckStore {

    // MARK: Where we are

    /// The page the current section shows by itself, before anything was opened from it.
    var root: Place? {
        guard !showsAllInsights, let repo = selectedRepo else { return nil }
        let pick = picked["\(repo)|\(section.rawValue)"]
        switch section {
        case .pulls: return selectedPull.map(Place.pull)
        case .issues: return (pick.flatMap(Int.init) ?? issueList(repo)?.first?.number).map { .issue(repo, $0) }
        case .code: return (pick ?? shelf.trees[treeKey(repo)]?.readme).map { .file(repo, ref: ref(repo), path: $0) }
        case .commits: return (pick ?? shelf.commits[commitsKey(repo)]?.first?.sha).map { .commit(repo, $0) }
        case .actions: return (pick ?? runList(repo).first?.id).map(Place.run)
        case .releases:
            // What comes next is on top, unless there is nothing to say about it.
            let isBusy = plan(repo) != nil || !(dock.waiting[repo]?.changes.isEmpty ?? true)
            if pick == "next" || (pick == nil && dock.latest[repo] != nil && isBusy) { return .next(repo) }
            return (pick.flatMap(Int.init) ?? shelf.releases["releases|\(repo)"]?.first?.id).map { .release(repo, $0) }
        case .insights: return nil
        }
    }

    var place: Place? { trail.last ?? root }

    func go(_ next: RepoSection, in repo: Repo.ID? = nil) {
        showsLive = false
        showsAllInsights = false
        trail = []
        if let repo, repo != selectedRepo {
            if let account = repos[repo]?.accountID, scope != nil, scope != account { scope = account }
            select(repo: repo)
        }
        section = next
        if next == .pulls { show(tab) }
        if next == .insights, let currentRepo { selectedInsight = nil; Task { await checkInsights(currentRepo) } }
        refresh()
    }

    /// Selects a row of the current section.
    func pick(_ value: String) {
        guard let selectedRepo else { return }
        trail = []
        picked["\(selectedRepo)|\(section.rawValue)"] = value
        refresh()
    }

    /// Opens a page on top of the current one. The back button returns.
    func push(_ place: Place) {
        guard self.place != place else { return }
        showsLive = false
        Motion.run(Motion.quick) { trail.append(place) }
        refresh()
    }

    func back() {
        guard !trail.isEmpty else { return }
        Motion.run(Motion.quick) { _ = trail.removeLast() }
        refresh()
    }

    // MARK: Addresses

    /// Follows a github.com address inside the app. False when it leads somewhere else.
    func follow(_ url: URL) -> Bool {
        let hosts = Set(accounts.map(\.host) + ["github.com"])
        guard let target = GitHubPlace(url, hosts: hosts) else { return false }
        func find(_ name: String) -> Repo? {
            let all = repos.values.filter { $0.fullName.lowercased() == name.lowercased() }
            return all.first { $0.id == selectedRepo } ?? all.first
        }
        let name: String = switch target {
        case .repo(let n), .number(let n, _), .commit(let n, _), .run(let n, _), .file(let n, _), .issues(let n), .pulls(let n), .actions(let n), .releases(let n), .commits(let n): n
        }
        guard let repo = find(name) else { return false }
        switch target {
        case .repo: go(.code, in: repo.id)
        case .number(_, let n): open(n, in: repo)
        case .commit(_, let sha): push(.commit(repo.id, sha))
        case .run(_, let n): open(run: n, in: repo)
        case .file(_, let path): push(.file(repo.id, ref: ref(repo.id), path: path))
        case .issues: go(.issues, in: repo.id)
        case .pulls: go(.pulls, in: repo.id)
        case .actions: go(.actions, in: repo.id)
        case .releases: go(.releases, in: repo.id)
        case .commits: go(.commits, in: repo.id)
        }
        return true
    }

    /// Issues and pull requests share their numbers, so GitHub has to say which one it is.
    func open(_ number: Int, in repo: Repo) {
        let id = "\(repo.id)#\(number)"
        if pull(id) != nil { push(.pull(id)); return }
        if shelf.issue[id] != nil || (shelf.issues.values.contains { $0.contains { $0.id == id } }) { push(.issue(repo.id, number)); return }
        guard let client = clients[repo.accountID] else { return }
        Task {
            do {
                let hit = try await client.issue(repo, number)
                if hit.isPull {
                    let (found, detail) = try await client.pull(repo, number)
                    shelf.pulls[id] = found
                    details[id] = detail
                    push(.pull(id))
                } else {
                    shelf.issue[id] = hit.issue
                    push(.issue(repo.id, number))
                }
            } catch { fail(error, repo) }
        }
    }

    func open(run number: Int, in repo: Repo) {
        let id = "\(repo.id)/runs/\(number)"
        if run(id) != nil { push(.run(id)); return }
        guard let client = clients[repo.accountID] else { return }
        Task {
            do {
                let hit = try await client.run(repo, number)
                shelf.runs["run|\(id)"] = [hit]
                push(.run(id))
            } catch { fail(error, repo) }
        }
    }

    // MARK: Lists

    func ref(_ repo: Repo.ID) -> String { shelf.refs[repo] ?? repos[repo]?.defaultBranch ?? "main" }
    func treeKey(_ repo: Repo.ID) -> String { "tree|\(repo)|\(ref(repo))" }
    func commitsKey(_ repo: Repo.ID) -> String { "commits|\(repo)|\(ref(repo))|\(commitsPath ?? "")" }
    func issuesKey(_ repo: Repo.ID) -> String { "issues|\(repo)|\(issuesOpen)" }
    func runsKey(_ repo: Repo.ID) -> String { "runs|\(repo)|\(runsWorkflow ?? 0)" }
    func issueList(_ repo: Repo.ID) -> [Issue]? { shelf.issues[issuesKey(repo)] }

    /// The page from GitHub, with the newer state that the live sync already knows.
    func runList(_ repo: Repo.ID) -> [WorkflowRun] {
        let live = (runs[repo] ?? []).filter { runsWorkflow == nil || $0.workflowID == runsWorkflow }
        var all = Dictionary((shelf.runs[runsKey(repo)] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for run in live { all[run.id] = run }
        return all.values.sorted { $0.startedAt > $1.startedAt }
    }

    func run(_ id: WorkflowRun.ID) -> WorkflowRun? {
        for list in runs.values { if let hit = list.first(where: { $0.id == id }) { return hit } }
        for list in shelf.runs.values { if let hit = list.first(where: { $0.id == id }) { return hit } }
        return nil
    }

    func issue(_ repo: Repo.ID, _ number: Int) -> Issue? {
        let id = "\(repo)#\(number)"
        return shelf.issue[id] ?? shelf.issues.values.lazy.flatMap { $0 }.first { $0.id == id }
    }

    func show(branch: String, of repo: Repo.ID) {
        shelf.refs[repo] = branch
        picked["\(repo)|commits"] = nil
        trail = []
        refresh()
    }

    func more(_ key: String) {
        shelf.pages[key, default: 1] += 1
        refresh()
    }

    // MARK: Reading

    /// Reads one thing into the shelf. A second call while the first is on its way does nothing.
    func load<T: Equatable & Sendable>(
        _ slot: ReferenceWritableKeyPath<Shelf, [String: T]>, _ key: String, _ repo: Repo, once: Bool = false, _ work: @escaping @Sendable (GitHubClient) async throws -> T
    ) {
        guard !isDemo else { return }
        guard let client = clients[repo.accountID] else {
            if signedOut(repo) != nil, shelf[keyPath: slot][key] == nil { shelf.problems[key] = Self.why(health[repo.accountID]) }
            return
        }
        if once, shelf[keyPath: slot][key] != nil { return }
        guard shelf.loading.insert(key).inserted else { return }
        Task {
            defer { shelf.loading.remove(key) }
            do {
                let value = try await work(client)
                shelf.problems[key] = nil
                if shelf[keyPath: slot][key] != value { shelf[keyPath: slot][key] = value }
            } catch is CancellationError {
            } catch {
                if error as? GitHubError == .signedOut { health[repo.accountID] = .signedOut }
                shelf.problems[key] = error.localizedDescription
            }
        }
    }

    /// Reads what is on screen. Called on every move and again with each sync; unchanged answers cost nothing.
    func refresh() {
        guard !isDemo, !showsAllInsights else { return }
        if let repo = currentRepo {
            let id = repo.id, ref = ref(repo.id)
            switch section {
            case .issues:
                let open = issuesOpen
                load(\.issues, issuesKey(id), repo) { try await $0.issues(repo, open: open) }
            case .code:
                load(\.branches, "branches|\(id)", repo) { try await $0.branches(repo) }
                load(\.trees, treeKey(id), repo) { TreeIndex(try await $0.tree(repo, ref: ref)) }
            case .commits:
                let key = commitsKey(id), path = commitsPath, pages = shelf.pages[commitsKey(id)] ?? 1
                load(\.branches, "branches|\(id)", repo) { try await $0.branches(repo) }
                load(\.commits, key, repo) { client in
                    var all: [Commit] = []
                    for page in 1...pages { all += try await client.commits(repo, ref: ref, path: path, page: page) }
                    return all
                }
            case .actions:
                let key = runsKey(id), workflow = runsWorkflow, pages = shelf.pages[runsKey(id)] ?? 1
                load(\.workflows, "workflows|\(id)", repo) { try await $0.workflows(repo) }
                load(\.runs, key, repo) { client in
                    var all: [WorkflowRun] = []
                    for page in 1...pages { all += try await client.runs(repo, workflow: workflow, page: page) }
                    return all
                }
            case .releases:
                load(\.releases, "releases|\(id)", repo) { try await $0.releases(repo) }
                refreshNext(repo)
            case .pulls, .insights: break
            }
        }
        refreshPlace()
    }

    private func refreshPlace() {
        switch place {
        case .pull(let id):
            guard let pull = pull(id), let repo = repos[pull.repoID] else { return }
            refreshSelection()
            let n = pull.number
            load(\.threads, "threads|\(id)", repo) { try await $0.threads(repo, pull: n) }
            load(\.commits, "commits|\(id)", repo) { try await $0.commits(repo, pull: n) }
            if pullTab == .files { load(\.files, "files|\(id)", repo) { try await $0.files(repo, pull: n) } }
            loadPickers(repo)
        case .issue(let repoID, let n):
            guard let repo = repos[repoID] else { return }
            load(\.issue, "\(repoID)#\(n)", repo) { try await $0.issue(repo, n).issue }
            if let client = clients[repo.accountID] {
                Task {
                    if let talk = try? await client.conversation(repo, n, isPull: false, commitAuthor: ""), timelines["\(repoID)#\(n)"] != talk.items { timelines["\(repoID)#\(n)"] = talk.items }
                }
            }
            loadPickers(repo)
        case .commit(let repoID, let sha):
            guard let repo = repos[repoID] else { return }
            load(\.commit, "commit|\(repoID)|\(sha)", repo, once: true) { try await $0.commit(repo, sha) }
        case .run(let id):
            guard let run = run(id), let repo = repos[run.repoID], let client = clients[repo.accountID] else { return }
            if run.state.isLive || jobs[id] == nil || (jobs[id] ?? []).contains(where: \.state.isLive) {
                Task { if let answer = try? await client.jobs(repo, run: run.number).value, jobs[id] != answer { jobs[id] = answer } }
            }
            if !run.state.isLive { load(\.artifacts, "artifacts|\(id)", repo, once: true) { try await $0.artifacts(repo, run: run.number) } }
        case .file(let repoID, let ref, let path):
            guard let repo = repos[repoID] else { return }
            load(\.bodies, "file|\(repoID)|\(ref)|\(path)", repo) { try await $0.file(repo, path, ref: ref) }
        case .conflicts(let id):
            // Someone may push while you decide, so keep an eye on the branch.
            if let pull = pull(id), let repo = repos[pull.repoID], let client = clients[repo.accountID] {
                Task { if let (fresh, detail) = try? await client.pull(repo, pull.number) { details[id] = detail; if fresh.headSHA != pull.headSHA, shelf.pulls[id] != nil { shelf.pulls[id] = fresh } } }
            }
        case .release, .next, nil: break
        }
    }

    private func loadPickers(_ repo: Repo) {
        load(\.labels, "labels|\(repo.id)", repo, once: true) { try await $0.labels(repo) }
        load(\.people, "people|\(repo.id)", repo, once: true) { try await $0.people(repo) }
    }

    func loadFullLog(_ job: Job, _ repo: Repo) {
        guard !job.state.isLive else { return }
        load(\.logs, "log|\(job.id)", repo, once: true) { try await $0.log(repo, job: job.id) }
    }
}
