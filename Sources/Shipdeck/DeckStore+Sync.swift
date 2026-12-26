import AppKit
import ShipdeckCore
import SwiftUI

/// Keeps the picture live. One loop for each account asks GitHub about the
/// repositories that matter most right now, and leaves the quiet ones alone.
extension DeckStore {

    // MARK: Start and stop

    func start() {
        let saved = Saved.load()
        accounts = saved.accounts
        scope = saved.scope
        repos = Dictionary(saved.repos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        openPulls = saved.openPulls
        pastPulls = saved.pastPulls
        runs = saved.runs
        jobs = saved.jobs
        insights = saved.insights
        checkedAt = saved.checkedAt
        ignored = saved.ignored
        pinned = saved.pinned ?? []
        needFacts = saved.needFacts ?? [:]
        hiddenNeeds = saved.hiddenNeeds ?? []
        shipped = Saved.loadShipped()
        dock.load()
        // Shipdeck can add a license itself now. Look at these repositories again.
        for (id, found) in insights where found.contains(where: { $0.rule == "license" && $0.fix == nil }) { checkedAt[id] = nil }
        events = saved.events
        readAt = saved.readAt
        selectedRepo = saved.selectedRepo
        selectedPull = saved.selectedPull
        for account in accounts { connect(account) }
    }

    func connect(_ account: Account) {
        loops[account.id]?.cancel()
        guard let token = Vault.token(for: account) else { clients[account.id] = nil; health[account.id] = .locked; return }
        let client = GitHubClient(host: account.host, token: token)
        clients[account.id] = client
        health[account.id] = .starting
        loops[account.id] = Task { [weak self] in await self?.loop(account, client) }
    }

    /// Signs an account in with a token from GitHub, after checking that it works. Says whether it was already signed in.
    @discardableResult
    func add(token: String, host: String) async throws -> (account: Account, wasHere: Bool) {
        let account = try await GitHubClient(host: host, token: token).me()
        try Vault.save(token, for: account)
        leaveDemo()
        let wasHere = accounts.contains { $0.id == account.id } && health[account.id]?.needsSignIn != true
        if let at = accounts.firstIndex(where: { $0.id == account.id }) { accounts[at] = account } else { accounts.append(account) }
        connect(account)
        if accounts.count > 1 { scope = account.id }
        save()
        // What failed for want of a sign-in loads now.
        failure = nil
        shelf.problems = [:]
        refresh()
        if section == .insights, let repo = currentRepo { Task { await checkInsights(repo) } }
        notifier.askIfNeeded()
        return (account, wasHere)
    }

    static let removing = "Its sign-in is deleted from this Mac. Nothing changes on GitHub, where you can also end Shipdeck’s access under Settings, Applications."

    func askRemove(_ account: Account) {
        let count = repos.values.filter { $0.accountID == account.id }.count
        confirmation = Confirmation(
            title: "Remove \(account.login) from Shipdeck?", message: Self.removing,
            points: count == 0 ? [] : [count == 1 ? "1 repository leaves the list" : "\(count) repositories leave the list"],
            reversal: "You can add the account again at any time.", button: "Remove"
        ) { [weak self] in Motion.run(Motion.enter) { self?.remove(account) } }
    }

    func remove(_ account: Account) {
        loops[account.id]?.cancel()
        loops[account.id] = nil
        clients[account.id] = nil
        health[account.id] = nil
        rates[account.id] = nil
        needFacts[account.id] = nil
        nextNeeds[account.id] = nil
        shipped[account.id] = nil
        nextShipped[account.id] = nil
        if !isDemo { Saved.write(shipped) }
        Vault.remove(account)
        accounts.removeAll { $0.id == account.id }
        let gone = Set(repos.values.filter { $0.accountID == account.id }.map(\.id))
        for id in gone {
            repos[id] = nil
            openPulls[id] = nil
            pastPulls[id] = nil
            runs[id] = nil
            insights[id] = nil
            checkedAt[id] = nil
        }
        dock.forget(gone)
        if !isDemo { dock.save() }
        jobs = jobs.filter { key, _ in !gone.contains { key.hasPrefix($0 + "/runs/") } }
        pinned.removeAll { gone.contains($0) }
        events.removeAll { gone.contains($0.repoID) }
        if let selectedRepo, gone.contains(selectedRepo) { self.selectedRepo = nil; selectedPull = nil }
        if scope == account.id { scope = nil }
        save()
    }

    /// Asks about everything again now, for ⌘R.
    func syncNow() {
        nextCheck.removeAll()
        nextNeeds.removeAll()
        nextShipped.removeAll()
        dock.nextRound.removeAll()
        dock.nextReading.removeAll()
        for account in accounts { connect(account) }
    }

    // MARK: The loop

    private func loop(_ account: Account, _ client: GitHubClient) async {
        var nextList = Date.distantPast
        resumeShips(account)
        while !Task.isCancelled {
            do {
                if nextList <= Date() {
                    try await refreshRepos(account, client)
                    nextList = Date().addingTimeInterval(isWindowVisible ? 30 : 120)
                }
                try await refreshDue(account, client)
                try await refreshNeeds(account, client)
                refreshShipped(account, client)
                refreshProducts(account, client)
                await note(.ok(Date()), account, client)
                try await checkStaleInsights(account)
                try await Task.sleep(for: .seconds(1))
            } catch is CancellationError {
                return
            } catch let error as GitHubError {
                switch error {
                case .signedOut:
                    await note(.signedOut, account, client)
                    return
                case .rateLimited(let until):
                    await note(.limited(until), account, client)
                    try? await Task.sleep(for: .seconds(min(max(until?.timeIntervalSinceNow ?? 60, 5), 900)))
                case .offline:
                    await note(.offline, account, client)
                    try? await Task.sleep(for: .seconds(8))
                default:
                    await note(.problem(error.localizedDescription), account, client)
                    try? await Task.sleep(for: .seconds(20))
                }
            } catch {
                await note(.problem(error.localizedDescription), account, client)
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private func note(_ state: Health, _ account: Account, _ client: GitHubClient) async {
        // Writing the date every second would redraw the toolbar for nothing.
        if case .ok(let new) = state, case .ok(let old)? = health[account.id], new.timeIntervalSince(old) < 3 { return }
        health[account.id] = state
        let rate = await client.rate
        if rates[account.id] != rate { rates[account.id] = rate }
    }

    private func refreshRepos(_ account: Account, _ client: GitHubClient) async throws {
        var list: [Repo] = []
        var changed = false
        for page in 1...3 {
            let answer = try await client.repos(account, page: page)
            list += answer.value
            changed = changed || answer.changed
            if answer.value.count < 90 { break }
        }
        guard changed || repos.values.allSatisfy({ $0.accountID != account.id }) else { return }
        let fresh = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var next = repos.filter { $0.value.accountID != account.id }
        next.merge(fresh) { _, b in b }
        for (id, repo) in fresh where repos[id]?.pushedAt != repo.pushedAt { nextCheck[id] = .distantPast }
        if next != repos { Motion.run(Motion.move) { repos = next } }
        if selectedRepo == nil, let first = visibleRepos.first { select(repo: first.id) }
        save()
    }

    private func refreshDue(_ account: Account, _ client: GitHubClient) async throws {
        let now = Date()
        let rate = rates[account.id]
        let due = repos.values
            .filter { $0.accountID == account.id && (nextCheck[$0.id] ?? .distantPast) <= now }
            .map { (repo: $0, heat: heat(of: $0, now)) }
            .sorted { $0.heat != $1.heat ? $0.heat > $1.heat : (lastActivity($0.repo) > lastActivity($1.repo)) }
            .prefix(8)
        guard !due.isEmpty else { return }

        // Four at a time: quick, but gentle enough for GitHub's limits.
        try await withThrowingTaskGroup(of: Void.self) { group in
            var waiting = Array(due)[...]
            for _ in 0..<4 { if let next = waiting.popFirst() { group.addTask { try await self.check(next.repo, client) } } }
            while try await group.next() != nil {
                if let next = waiting.popFirst() { group.addTask { try await self.check(next.repo, client) } }
            }
        }
        for item in due {
            nextCheck[item.repo.id] = Date().addingTimeInterval(Pace.interval(heat(of: item.repo, Date()), windowVisible: isWindowVisible, rate: rate))
        }
    }

    private func heat(of repo: Repo, _ now: Date) -> Pace.Heat {
        Pace.heat(hasLiveRun: !liveRuns(in: repo.id).isEmpty, isSelected: repo.id == selectedRepo && isWindowVisible, lastActivity: lastActivity(repo), now: now)
    }

    // MARK: One repository

    func check(_ repo: Repo, _ client: GitHubClient) async throws {
        let oldPulls = openPulls[repo.id], oldRuns = runs[repo.id]
        let pulls: Fetched<[PullRequest]>
        do { pulls = try await client.openPulls(repo) } catch GitHubError.notFound { return } catch GitHubError.forbidden { return }

        // Actions can be switched off for a repository. That is not a failure.
        var newRuns = oldRuns ?? []
        var runsChanged = false
        do {
            let answer = try await client.runs(repo)
            runsChanged = answer.changed || oldRuns == nil
            if runsChanged {
                let ids = Set(answer.value.map(\.id))
                let wanted = Set(pulls.value.map(\.headSHA))
                newRuns = answer.value + newRuns.filter { !ids.contains($0.id) && wanted.contains($0.headSHA) }
            }
        } catch GitHubError.notFound {} catch GitHubError.forbidden {}

        // Older pull requests may not be among the last 30 runs. Ask about each commit once.
        for pull in pulls.value.prefix(20) where !newRuns.contains(where: { $0.headSHA == pull.headSHA }) {
            guard askedSHAs.insert(repo.id + pull.headSHA).inserted else { continue }
            if let extra = try? await client.runs(repo, sha: pull.headSHA), !extra.isEmpty { newRuns += extra; runsChanged = true }
        }

        if pulls.changed || runsChanged || oldPulls == nil {
            let found = Changes.events(repo: repo, oldPulls: oldPulls, newPulls: pulls.value, oldRuns: oldRuns, newRuns: newRuns, now: Date())
            Motion.run(Motion.enter) {
                if openPulls[repo.id] != pulls.value { openPulls[repo.id] = pulls.value }
                if runs[repo.id] != newRuns { runs[repo.id] = newRuns }
            }
            record(found, announce: oldRuns != nil)
        }

        if let oldPulls {
            let still = Set(pulls.value.map(\.number))
            for gone in oldPulls where !still.contains(gone.number) { try? await settle(gone, repo, client) }
        }
        try await refreshJobs(repo, client)
        if repo.id == selectedRepo, isWindowVisible { refresh() }
        save()
    }

    private func settle(_ pull: PullRequest, _ repo: Repo, _ client: GitHubClient) async throws {
        let (done, detail) = try await client.pull(repo, pull.number)
        guard !done.state.isOpen else { return }
        details[done.id] = detail
        Motion.run(Motion.enter) {
            var past = pastPulls[repo.id] ?? []
            past.removeAll { $0.id == done.id }
            past.insert(done, at: 0)
            pastPulls[repo.id] = past
        }
        if let event = Changes.finished(repo: repo, done) { record([event], announce: true) }
    }

    private func refreshJobs(_ repo: Repo, _ client: GitHubClient) async throws {
        let shas = Set((openPulls[repo.id] ?? []).map(\.headSHA)).union([currentPull?.headSHA].compactMap { $0 })
        let wanted = (runs[repo.id] ?? []).filter { run in
            if run.state.isLive { return true }
            guard let known = jobs[run.id] else { return shas.contains(run.headSHA) }
            // Finished just now: read the jobs one last time.
            return known.contains { $0.state.isLive }
        }
        for run in wanted.prefix(10) {
            guard let answer = try? await client.jobs(repo, run: run.number) else { continue }
            if jobs[run.id] != answer.value { jobs[run.id] = answer.value }
            for job in answer.value where job.state == .failed && logs[job.id] == nil && run.headSHA == currentPull?.headSHA {
                await loadLog(job, repo, client)
            }
        }
    }

    // MARK: The open pull request

    func refreshSelection() {
        guard !isDemo, let currentPull, let repo = repos[currentPull.repoID], let client = clients[repo.accountID] else { return }
        Task {
            await loadDetail(currentPull, repo, client)
            try? await refreshJobs(repo, client)
        }
    }

    func loadDetail(_ pull: PullRequest, _ repo: Repo, _ client: GitHubClient) async {
        if let answer = try? await client.pull(repo, pull.number), details[pull.id] != answer.1 { details[pull.id] = answer.1 }
        if let talk = try? await client.conversation(repo, pull.number, isPull: true, commitAuthor: pull.author) {
            if timelines[pull.id] != talk.items { Motion.run(Motion.enter) { timelines[pull.id] = talk.items } }
            if shelf.reviewers[pull.id] != talk.reviewers { shelf.reviewers[pull.id] = talk.reviewers }
        }
        if let checks = try? await client.externalChecks(repo, sha: pull.headSHA), external[pull.id] != checks { external[pull.id] = checks }
        for run in runs(for: pull) {
            for job in jobs[run.id] ?? [] where job.state == .failed && logs[job.id] == nil { await loadLog(job, repo, client) }
        }
    }

    private func loadLog(_ job: Job, _ repo: Repo, _ client: GitHubClient) async {
        logs[job.id] = "" // Marks it as asked, so two refreshes don't both download it.
        logs[job.id] = (try? await client.failureExcerpt(repo, job: job.id)) ?? "The log is not available any more."
    }

    func loadPast(_ repo: Repo) async {
        guard !isDemo, let client = clients[repo.accountID], let answer = try? await client.pastPulls(repo) else { return }
        guard answer.changed || pastPulls[repo.id] == nil else { return }
        pastPulls[repo.id] = answer.value
        if tab == .past, selectedRepo == repo.id, pull(selectedPull) == nil { selectedPull = answer.value.first?.id; refresh() }
    }

    // MARK: Insights

    func checkInsights(_ repo: Repo) async {
        guard !isDemo else { return }
        let isShown = selectedRepo == repo.id && section == .insights
        guard let client = clients[repo.accountID] else { if isShown, signedOut(repo) != nil { fail(GitHubError.signedOut, repo) }; return }
        guard checking.insert(repo.id).inserted else { return }
        defer { checking.remove(repo.id) }
        do {
            let found = InsightRules.check(repo, try await client.facts(repo))
            Motion.run(Motion.enter) { insights[repo.id] = found }
            checkedAt[repo.id] = Date()
            save()
        } catch let error as GitHubError {
            if selectedRepo == repo.id, section == .insights { fail(error, repo) { [weak self] in Task { await self?.checkInsights(repo) } } }
        } catch {}
    }

    /// Looks at one repository per round, so checking all of them never crowds out live updates.
    private func checkStaleInsights(_ account: Account) async throws {
        if let rate = rates[account.id], rate.remaining < rate.limit / 3 { return }
        let old = Date().addingTimeInterval(-6 * 3600)
        let next = repos.values
            .filter { $0.accountID == account.id && $0.canAdmin && !$0.isFork && (checkedAt[$0.id] ?? .distantPast) < old && !checking.contains($0.id) }
            .max { lastActivity($0) < lastActivity($1) }
        guard let next else { return }
        await checkInsights(next)
        // Don't get stuck on a repository GitHub won't talk about.
        if checkedAt[next.id].map({ $0 < old }) ?? true { checkedAt[next.id] = Date() }
    }

    // MARK: Events

    func record(_ found: [DeckEvent], announce: Bool) {
        let known = Set(events.map(\.id))
        let new = found.filter { !known.contains($0.id) }
        guard !new.isEmpty else { return }
        Motion.run(Motion.enter) { events = Array((new + events).sorted { $0.date > $1.date }.prefix(200)) }
        guard announce else { return }
        for event in new {
            notifier.post(event, isAppActive: NSApp.isActive)
            if event.kind == .runFailed, currentPull.map({ $0.id != "\(event.repoID)#\(event.pull ?? 0)" }) ?? true { showBanner(event) }
        }
    }

    func showBanner(_ event: DeckEvent) {
        Motion.run(Motion.enter) { banner = event }
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { Motion.run(Motion.enter) { banner = nil } }
        }
    }

    func markRead() { readAt = now; save() }

    // MARK: Saving

    /// Waits a moment, so a burst of changes becomes one write.
    func save() {
        guard !isDemo else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            let live = Set(runs.values.flatMap { $0 }.map(\.id))
            let kept = jobs.filter { live.contains($0.key) }
            if jobs.count > kept.count + 60 { jobs = kept }
            let copy = Saved(
                accounts: accounts, scope: scope, repos: Array(repos.values), openPulls: openPulls, pastPulls: pastPulls, runs: runs, jobs: kept,
                insights: insights, checkedAt: checkedAt, ignored: ignored, pinned: pinned, needFacts: needFacts, hiddenNeeds: hiddenNeeds, events: events, readAt: readAt, selectedRepo: selectedRepo, selectedPull: selectedPull
            )
            await Task.detached(priority: .utility) { copy.write() }.value
        }
    }
}
