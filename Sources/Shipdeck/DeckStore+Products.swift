import AppKit
import ShipdeckCore
import SwiftUI

/// Where a product stands, in one word for the list.
enum ProductState: Equatable {
    case new, checking, shipping(Int, Int), stopped, blocked(Int), ready, behind(String, Version?), out, quiet

    var rank: Int {
        switch self {
        case .stopped: 0
        case .shipping: 1
        case .ready: 2
        case .checking: 3
        case .blocked: 4
        case .behind: 5
        case .quiet, .out: 6
        case .new: 7
        }
    }
}

extension DeckStore {
    func showProducts() {
        showsLive = false
        overview = .products
        trail = []
        for account in accounts { dock.nextRound[account.id] = nil }
    }

    // MARK: What there is

    private var productRepos: [Repo] { repos.values.filter { isInScope($0) && dock.latest[$0.id] != nil && !dock.hidden.contains($0.id) } }

    var products: [Repo] {
        let all = productRepos, states = Dictionary(all.map { ($0.id, productState($0.id)) }) { a, _ in a }
        return all.sorted { a, b in
                let x = states[a.id] ?? .new, y = states[b.id] ?? .new
                if x.rank != y.rank { return x.rank < y.rank }
                let m = dock.waiting[a.id]?.changes.count ?? 0, n = dock.waiting[b.id]?.changes.count ?? 0
                return m != n ? m > n : (dock.latest[a.id]?.date ?? .distantPast, b.name) > (dock.latest[b.id]?.date ?? .distantPast, a.name)
            }
    }

    var readyCount: Int { productRepos.filter { productState($0.id) == .ready }.count }

    /// The next version, with what someone changed about it.
    func next(_ id: Repo.ID) -> NextRelease? {
        guard let waiting = dock.waiting[id] else { return nil }
        let from = Dock.Made(waiting: waiting, last: dock.latest[id]?.version, log: dock.logs[id])
        var next: NextRelease
        if let kept = dock.made[id], kept.from == from { next = kept.next } else {
            next = NextRelease.make(last: from.last, waiting: waiting, log: from.log)
            dock.made[id] = (from, next)
        }
        if let draft = dock.drafts[id], draft.since == waiting.since {
            if let version = draft.version { next.version = version; next.why = "You chose this version." }
            if let notes = draft.notes { next.written = notes }
        }
        return next
    }

    func notes(_ id: Repo.ID) -> String {
        guard let next = next(id) else { return "" }
        if let draft = dock.drafts[id], draft.since == dock.waiting[id]?.since, let mine = draft.notes { return mine }
        return next.text
    }

    /// nil while GitHub has not answered for this commit and version.
    private func facts(_ id: Repo.ID, _ version: Version) -> Dock.Facts? {
        guard let product = dock.products[id], let known = dock.facts[id], known.head == dock.waiting[id]?.head, known.tag == product.tagPrefix + version.description else { return nil }
        return known
    }

    func releaseChecks(_ id: Repo.ID) -> [ReleaseCheck]? {
        guard let repo = repos[id], let product = dock.products[id], let next = next(id), let known = facts(id, next.version) else { return nil }
        return ReleaseChecks.make(repo: repo, product: product, version: next.version, last: dock.latest[id]?.version, notes: notes(id), facts: known.facts, now: known.at)
    }

    /// The newest beta of the next version, and the one that would come now. nil while GitHub has not said which ones there are,
    /// and when the next version is a beta that someone typed.
    func betas(_ id: Repo.ID) -> (last: Version?, next: Version)? {
        guard let version = next(id)?.version, version.extra == nil, let known = facts(id, version) else { return nil }
        let last = known.facts.betas.max()
        return (last.map(version.beta), version.beta((last ?? 0) + 1))
    }

    func betaChecks(_ id: Repo.ID) -> [ReleaseCheck]? {
        guard let repo = repos[id], let product = dock.products[id], let version = next(id)?.version, let beta = betas(id)?.next, var facts = facts(id, version)?.facts else { return nil }
        // That was about the version itself. The beta's number is one that nobody used.
        facts.isTagTaken = false
        return ReleaseChecks.make(repo: repo, product: product, version: beta, last: dock.latest[id]?.version, notes: notes(id), facts: facts, now: now)
    }

    /// The plan that is on its way, or just arrived.
    func plan(_ id: Repo.ID) -> ShipPlan? {
        guard let plan = dock.plans[id] else { return nil }
        // A finished one makes room as soon as something new waits.
        return plan.finishedAt != nil && !(dock.waiting[id]?.changes.isEmpty ?? true) && dock.waiting[id]?.since == plan.tag ? nil : plan
    }

    func shipJobs(_ id: Repo.ID) -> [Job] { dock.runs[id].flatMap { jobs[$0.id] } ?? [] }

    /// Places that do not have the newest version.
    func behind(_ id: Repo.ID) -> [(outlet: Outlet, version: Version?)] {
        guard let latest = dock.latest[id]?.version, let product = dock.products[id] else { return [] }
        return product.outlets.compactMap { outlet in dock.readings[id]?[outlet.id]?.version.flatMap { $0 < latest ? (outlet, $0) : nil } }
    }

    func isOutEverywhere(_ id: Repo.ID) -> Bool {
        guard let latest = dock.latest[id]?.version, let product = dock.products[id], !product.outlets.isEmpty else { return false }
        return product.outlets.allSatisfy { dock.readings[id]?[$0.id]?.version.map { $0 >= latest } ?? false }
    }

    func productState(_ id: Repo.ID) -> ProductState {
        if let plan = dock.plans[id], plan.finishedAt == nil {
            let run = dock.runs[id], jobs = shipJobs(id)
            if plan.needsHelp(run: run) { return .stopped }
            let at = plan.steps.firstIndex { plan.state(of: $0, run: run, jobs: jobs) != .passed } ?? plan.steps.count - 1
            return .shipping(at + 1, plan.steps.count)
        }
        guard let latest = dock.latest[id] else { return .new }
        if latest.tag == nil, dock.products[id]?.isConfirmed != true { return .new }
        if let first = behind(id).first { return .behind(first.outlet.kind.title, first.version) }
        guard let waiting = dock.waiting[id] else { return .checking }
        if waiting.changes.isEmpty { return isOutEverywhere(id) ? .out : .quiet }
        // Only things nobody would notice, so there is nothing to tell people.
        if notes(id).isEmpty { return .quiet }
        guard let checks = releaseChecks(id) else { return .checking }
        let bad = checks.filter { $0.state == .bad }.count
        return bad > 0 ? .blocked(bad) : checks.contains { $0.state == .running } ? .checking : .ready
    }

    // MARK: Reading

    /// Runs beside the sync loop, like the dashboard: one round reads every repository of the account that ships something.
    func refreshProducts(_ account: Account, _ client: GitHubClient) {
        guard (dock.nextRound[account.id] ?? .distantPast) <= Date(), !dock.reading.contains(account.id) else { return }
        let mine = repos.values.filter { $0.accountID == account.id && $0.canPush && !$0.isFork && ($0.pushedAt ?? .distantPast) > Date().addingTimeInterval(-400 * 86_400) }
            .sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        guard !mine.isEmpty else { return }
        dock.reading.insert(account.id)
        Task {
            defer { dock.reading.remove(account.id) }
            let isWatched = isWindowVisible && (overview == .products || (overview == nil && section == .releases))
            dock.nextRound[account.id] = Date().addingTimeInterval(isWatched ? 60 : 1200)
            do {
                let fresh = try await client.latest(Array(mine.prefix(120)))
                guard clients[account.id] === client else { return }
                dock.problem = nil
                for repo in mine {
                    let old = dock.latest[repo.id]
                    // GitHub's list can be a moment behind our own release.
                    if let new = fresh[repo.id], !(old?.version != nil && new.version.map { $0 < old!.version! } ?? false && dock.plans[repo.id]?.tag == old?.tag) { if old != new { Motion.run(Motion.move) { dock.latest[repo.id] = new } } }
                    else if fresh[repo.id] == nil, old != nil, dock.products[repo.id]?.isConfirmed != true { dock.latest[repo.id] = nil }
                }
                dock.wasRead.insert(account.id)
                for repo in mine where dock.latest[repo.id] != nil && !dock.hidden.contains(repo.id) { try await readProduct(repo, client, isWatched: isWatched && overview == nil && repo.id == selectedRepo) }
                dock.save()
            } catch is CancellationError {
            } catch { dock.problem = error.localizedDescription }
        }
    }

    /// Reads one product as far as something about it changed.
    private func readProduct(_ repo: Repo, _ client: GitHubClient, isWatched: Bool) async throws {
        guard let latest = dock.latest[repo.id] else { return }
        let id = repo.id, pushed = repo.pushedAt ?? .distantPast
        // The files that say where it goes change seldom. A push may have changed them.
        if dock.products[id] == nil || (dock.products[id]?.isConfirmed != true && (dock.discovered[id] ?? .distantPast) < pushed) {
            if let (product, found) = try? await client.discover(repo, tagPrefix: latest.tag.flatMap { Version.split($0)?.prefix }) {
                dock.products[id] = product
                dock.found[id] = found
                dock.discovered[id] = Date()
            }
        }
        let isNew = dock.waiting[id]?.head != latest.head || dock.waiting[id]?.since != latest.tag
        if isNew, let waiting = try? await client.waiting(repo, since: latest.tag) {
            if let path = dock.products[id]?.notesPath { dock.logs[id] = try? await client.words(repo, path, ref: waiting.head) }
            Motion.run(Motion.enter) { dock.waiting[id] = waiting }
        }
        if (dock.waiting[id]?.changes.isEmpty ?? true) == false { await checkRelease(repo, client, isWatched: isWatched) }
        if (dock.nextReading[id] ?? .distantPast) <= Date() { await readOutlets(repo) }
    }

    func checkRelease(_ repo: Repo, _ client: GitHubClient, isWatched: Bool) async {
        guard let product = dock.products[repo.id], let next = next(repo.id), let head = dock.waiting[repo.id]?.head else { return }
        let tag = product.tagPrefix + next.version.description, known = dock.facts[repo.id]
        let isLive = known?.facts.runs.contains(where: \.state.isLive) ?? false
        if let known, known.head == head, known.tag == tag, Date().timeIntervalSince(known.at) < (isWatched ? (isLive ? 15 : 55) : isLive ? 90 : overview == .products ? 300 : 1000) { return }
        guard dock.checking.insert(repo.id).inserted else { return }
        defer { dock.checking.remove(repo.id) }
        guard let facts = try? await client.releaseFacts(repo, product, tag: tag, head: head) else { return }
        Motion.run(Motion.enter) { dock.facts[repo.id] = Dock.Facts(facts: facts, head: head, tag: tag, at: Date()) }
    }

    /// Asks every place which version people get there.
    func readOutlets(_ repo: Repo) async {
        guard !isDemo, let product = dock.products[repo.id], let latest = dock.latest[repo.id], let version = latest.version, let tag = latest.tag, dock.asking.insert(repo.id).inserted else { return }
        defer { dock.asking.remove(repo.id) }
        var known: [KnownVersion] = [], onGitHub: Version?
        if let client = clients[repo.accountID], let releases = try? await client.releases(repo) {
            let out = releases.filter { !$0.isDraft && !$0.isPrerelease }
            known = out.compactMap { r in Version.split(r.tag).map { KnownVersion($0.version, tag: r.tag, sizes: Set(r.assets.map(\.size))) } }.sorted { $0.version > $1.version }
            onGitHub = known.first?.version
        }
        if known.first?.version != version { known.insert(KnownVersion(version, tag: tag), at: 0) }

        let reader = OutletReader(), list = known
        var fresh: [Outlet.ID: OutletReading] = [:]
        await withTaskGroup(of: (Outlet.ID, OutletReading).self) { group in
            for outlet in product.outlets where outlet.kind != .github { group.addTask { (outlet.id, await reader.read(outlet, known: list)) } }
            for await (id, reading) in group { fresh[id] = reading }
        }
        if let outlet = product.outlets.first(where: { $0.kind == .github }) {
            fresh[outlet.id] = onGitHub.map { OutletReading(version: $0, note: "The newest release", checkedAt: Date()) } ?? OutletReading(problem: "No release yet, only a tag", checkedAt: Date())
        }
        guard dock.latest[repo.id]?.tag == tag else { return }
        Motion.run(Motion.enter) { dock.readings[repo.id] = fresh }

        // Right after a release, places follow one by one. Later on it is enough to look now and then.
        let age = Date().timeIntervalSince(latest.date ?? .distantPast), isOut = isOutEverywhere(repo.id)
        dock.nextReading[repo.id] = Date().addingTimeInterval(isOut ? 6 * 3600 : age < 1800 ? 25 : age < 86_400 ? 600 : 3 * 3600)
        if isOut, dock.plans[repo.id]?.tag == tag, dock.announced[repo.id] != tag {
            dock.announced[repo.id] = tag
            let places = product.outlets.count
            record([DeckEvent(kind: .shipped, date: Date(), repoID: repo.id, repoName: repo.name, pull: nil, title: "\(repo.name) \(version) is out", detail: places == 1 ? "People get it now." : "All \(places) places have it.")], announce: true)
        }
        dock.save()
    }

    /// Looks again now, for a button.
    func lookAgain(_ repo: Repo) {
        guard !isDemo, let client = clients[repo.accountID] else { return }
        dock.facts[repo.id]?.at = .distantPast
        dock.nextReading[repo.id] = nil
        Task {
            if let new = try? await client.latest([repo])[repo.id] { dock.latest[repo.id] = new }
            try? await readProduct(repo, client, isWatched: true)
            dock.save()
        }
    }

    /// What the Releases tab needs while it is open.
    func refreshNext(_ repo: Repo) {
        guard !isDemo, let client = clients[repo.accountID] else { return }
        Task {
            if dock.latest[repo.id] == nil {
                guard repo.canPush, !repo.isFork else { return }
                // A repository that never released anything can have its first version here.
                dock.latest[repo.id] = try? await client.latest([repo])[repo.id]
            }
            guard dock.latest[repo.id] != nil else { return }
            try? await readProduct(repo, client, isWatched: true)
        }
    }

    // MARK: Changing what is planned

    func save(_ product: Product, for repo: Repo) {
        var product = product
        product.isConfirmed = true
        dock.products[repo.id] = product
        dock.hidden.remove(repo.id)
        dock.readings[repo.id] = nil
        if dock.latest[repo.id] == nil { dock.latest[repo.id] = Latest(tag: nil) }
        dock.save(now: true)
        lookAgain(repo)
    }

    func hideProduct(_ repo: Repo) {
        Motion.run(Motion.move) { _ = dock.hidden.insert(repo.id) }
        dock.save()
    }

    func setNotes(_ text: String, _ id: Repo.ID) {
        var draft = dock.drafts[id].flatMap { $0.since == dock.waiting[id]?.since ? $0 : nil } ?? Dock.Draft(since: dock.waiting[id]?.since)
        draft.notes = text.trimmingCharacters(in: .whitespacesAndNewlines)
        dock.drafts[id] = draft
        dock.save()
    }

    func setVersion(_ version: Version?, _ id: Repo.ID) {
        var draft = dock.drafts[id].flatMap { $0.since == dock.waiting[id]?.since ? $0 : nil } ?? Dock.Draft(since: dock.waiting[id]?.since)
        draft.version = version
        dock.drafts[id] = draft
        dock.save()
        if let repo = repos[id], let client = clients[repo.accountID], !isDemo { Task { await checkRelease(repo, client, isWatched: true) } }
    }

    func resetNotes(_ id: Repo.ID) {
        dock.drafts[id]?.notes = nil
        dock.save()
    }

    func editNotes(_ repo: Repo) {
        guard let next = next(repo.id) else { return }
        compose = .text(title: "What people read about \(repo.name) \(next.version)", text: notes(repo.id), button: "Keep") { [weak self] in self?.setNotes($0, repo.id) }
    }

    func fix(_ check: ReleaseCheck, _ repo: Repo) {
        switch check.fix {
        case .rerun(let number):
            perform("release|\(repo.id)|\(check.id)", repo, { try await $0.rerunFailed(repo, run: number) }, demo: { [weak self] in
                guard let at = self?.dock.facts[repo.id]?.facts.runs.firstIndex(where: { $0.number == number }) else { return }
                self?.dock.facts[repo.id]?.facts.runs[at].state = .passed
            }, after: { [weak self] in self?.lookAgain(repo) })
        case .secret(let name): compose = .secret(repo, name)
        case .issue(let number): push(.issue(repo.id, number))
        case .notes: editNotes(repo)
        case .version: compose = .version(repo)
        case nil: break
        }
    }

    func setSecret(_ name: String, _ value: String, in repo: Repo) {
        perform("secret|\(repo.id)|\(name)", repo, { try await $0.setSecret(name, value, in: repo) }, demo: { [weak self] in self?.dock.facts[repo.id]?.facts.secrets?.insert(name) }, after: { [weak self] in self?.lookAgain(repo) })
    }

    // MARK: Shipping

    /// The way change logs write it.
    var today: String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return day.string(from: now)
    }

    /// Whether the notes are someone's own words instead of the ones from the change log or the merged changes.
    func hasOwnNotes(_ id: Repo.ID) -> Bool { dock.drafts[id]?.notes != nil && dock.drafts[id]?.since == dock.waiting[id]?.since }

    /// Ships the next version, or another one such as its beta.
    func startShip(_ repo: Repo, _ version: Version? = nil) {
        guard let version = version ?? next(repo.id)?.version, let product = dock.products[repo.id], let head = dock.waiting[repo.id]?.head, dock.plans[repo.id].map({ $0.finishedAt != nil }) ?? true else { return }
        dock.runs[repo.id] = nil
        dock.announced[repo.id] = nil
        var plan = ShipPlan(repoID: repo.id, version: version, notes: notes(repo.id), date: today, product: product, head: head, startedAt: now)
        plan.viaPull = dock.facts[repo.id]?.facts.main.needsPull
        dock.plans[repo.id] = plan
        dock.save(now: true)
        showNext(repo.id)
        if isDemo { demoShip(repo) } else { drive(repo) }
    }

    func showNext(_ id: Repo.ID) {
        go(.releases, in: id)
        pick("next")
    }

    /// Goes on with releases that were under way when the app was closed.
    func resumeShips(_ account: Account) {
        for (id, plan) in dock.plans where plan.finishedAt == nil && !plan.isStopped && plan.problem == nil { if let repo = repos[id], repo.accountID == account.id { drive(repo) } }
    }

    /// Takes a release from step to step. Each finished step is saved before the next one begins.
    func drive(_ repo: Repo) {
        let id = repo.id
        dock.drives[id]?.cancel()
        dock.drives[id] = Task {
            var misses = 0
            while !Task.isCancelled, let plan = dock.plans[id], plan.finishedAt == nil, !plan.isStopped, plan.problem == nil {
                guard let client = clients[repo.accountID] else { return }
                do {
                    let next = try await client.advance(plan, repo)
                    guard !Task.isCancelled, dock.plans[id]?.startedAt == plan.startedAt else { return }
                    // Someone may have pressed Stop while GitHub was answering. What is done stays written down.
                    var kept = next
                    kept.isStopped = dock.plans[id]?.isStopped ?? false
                    if kept != dock.plans[id] { Motion.run(Motion.enter) { dock.plans[id] = kept }; dock.save(now: true) }
                    misses = 0
                    if kept != plan { continue }

                    if let number = kept.run {
                        let run = try await client.run(repo, number), jobs = try await client.jobs(repo, run: number).value
                        // Right after Continue, GitHub may still show the attempt that failed.
                        if !run.state.isLive, run.state != .passed, run.attempt <= dock.retried[id] ?? 0 { try await Task.sleep(for: .seconds(4)); continue }
                        if dock.runs[id] != run { Motion.run(Motion.enter) { dock.runs[id] = run } }
                        shelf.runs["run|\(run.id)"] = [run]
                        if self.jobs[run.id] != jobs { self.jobs[run.id] = jobs }
                        if run.state == .failed || run.state == .cancelled {
                            for job in jobs where job.state == .failed && dock.excerpts[job.id] == nil { dock.excerpts[job.id] = (try? await client.failureExcerpt(repo, job: job.id)) ?? "" }
                            if run.state == .failed { tellStopped(repo, kept, run, jobs) }
                            return
                        }
                    } else if kept.product.workflow != nil, let tagged = kept.taggedAt, Date().timeIntervalSince(tagged) > 180 {
                        throw GitHubError.rejected("GitHub did not start \(kept.product.workflow?.file ?? "the workflow") for \(kept.tag). Look at its triggers in Actions.")
                    }
                    if kept.isDone(run: dock.runs[id]) { await finishShip(repo, client); return }
                    // An approval can take hours. Checks take minutes.
                    try await Task.sleep(for: .seconds(kept.waits == nil ? 4 : 10))
                } catch is CancellationError { return } catch {
                    // Losing the connection is no reason to stop. It tries again on its own.
                    let isPassing = error as? GitHubError == .offline || { if case .rateLimited? = error as? GitHubError { true } else if case .unexpected(let code)? = error as? GitHubError { code >= 500 && misses < 20 } else { false } }()
                    if isPassing { misses += 1; try? await Task.sleep(for: .seconds(10)); continue }
                    dock.plans[id]?.problem = error.localizedDescription
                    dock.save(now: true)
                    if let plan = dock.plans[id] { tellStopped(repo, plan, dock.runs[id], shipJobs(id)) }
                    return
                }
            }
        }
    }

    private func tellStopped(_ repo: Repo, _ plan: ShipPlan, _ run: WorkflowRun?, _ jobs: [Job]) {
        // Once for each try, also when the app starts again in between.
        let mark = "\(plan.tag) stopped \(run?.attempt ?? 0)"
        guard dock.announced[repo.id] != mark else { return }
        dock.announced[repo.id] = mark
        dock.save()
        record([DeckEvent(
            kind: .shipStopped, date: Date(), repoID: repo.id, repoName: repo.name, pull: nil, runID: run?.id, title: "\(repo.name) \(plan.version) stopped",
            detail: plan.isOut(run: run, jobs: jobs) ? "Some places may already have it." : "Nobody has it yet."
        )], announce: true)
    }

    private func finishShip(_ repo: Repo, _ client: GitHubClient) async {
        guard var plan = dock.plans[repo.id] else { return }
        try? await client.fillNotes(plan, repo)
        if plan.isBeta {
            endBeta(plan)
            record([DeckEvent(kind: .shipped, date: Date(), repoID: repo.id, repoName: repo.name, pull: nil, title: "\(repo.name) \(plan.version) is ready to test", detail: "\(plan.version.finished) is still the next release.")], announce: true)
            lookAgain(repo)
            refresh()
            return
        }
        plan.finishedAt = Date()
        Motion.run(Motion.enter) {
            dock.plans[repo.id] = plan
            dock.latest[repo.id] = Latest(tag: plan.tag, name: nil, date: Date(), releaseID: nil, head: plan.commit ?? plan.head, hasReleaseWorkflow: plan.product.workflow != nil)
            dock.waiting[repo.id] = nil
            dock.readings[repo.id] = nil
            dock.drafts[repo.id] = nil
        }
        dock.nextReading[repo.id] = nil
        dock.save(now: true)
        nextShipped[repo.accountID] = nil
        lookAgain(repo)
        refresh()
        watchOutlets(repo)
    }

    /// A beta does not count as the newest version. What was merged still waits for the version itself.
    func endBeta(_ plan: ShipPlan) {
        let id = plan.repoID
        Motion.run(Motion.enter) {
            dock.plans[id] = nil
            dock.runs[id] = nil
            if let n = plan.version.betaNumber { dock.facts[id]?.facts.betas.append(n) }
            if dock.drafts[id]?.version == plan.version { dock.drafts[id]?.version = plan.version.finished }
        }
        dock.save(now: true)
    }

    /// Looks often in the first half hour, so "out everywhere" comes when it is true.
    func watchOutlets(_ repo: Repo) {
        let tag = dock.latest[repo.id]?.tag
        Task {
            for _ in 0..<72 {
                try? await Task.sleep(for: .seconds(25))
                guard dock.latest[repo.id]?.tag == tag, repos[repo.id] != nil else { return }
                await readOutlets(repo)
                if isOutEverywhere(repo.id) { return }
            }
        }
    }

    func askStop(_ repo: Repo) {
        guard let plan = dock.plans[repo.id] else { return }
        let isOut = plan.isOut(run: dock.runs[repo.id], jobs: shipJobs(repo.id))
        confirmation = Confirmation(
            title: "Stop shipping \(repo.name) \(plan.version)?", message: isOut ? "People may already get it from some places." : "Nobody has it yet.",
            points: plan.taggedAt == nil ? [] : ["The tag \(plan.tag) stays until you take it back"], reversal: "You can go on from the same step.", button: "Stop", isRisky: true
        ) { [weak self] in
            guard let self else { return }
            dock.plans[repo.id]?.isStopped = true
            dock.save(now: true)
            if isDemo { dock.drives[repo.id]?.cancel(); dock.runs[repo.id]?.state = .cancelled } else { cancelRun(repo) }
        }
    }

    /// Stops the workflow as well. GitHub may need a while to start it, so this waits for it.
    private func cancelRun(_ repo: Repo) {
        Task {
            for _ in 0..<40 {
                guard var plan = dock.plans[repo.id], plan.isStopped, plan.product.workflow != nil, let client = clients[repo.accountID] else { return }
                // The tag can still be on its way when someone presses Stop.
                if plan.taggedAt == nil { try? await Task.sleep(for: .seconds(3)); if dock.plans[repo.id]?.taggedAt == nil { return }; continue }
                if plan.run == nil, let seen = try? await client.advance(plan, repo) { plan = seen; dock.plans[repo.id]?.run = seen.run; dock.plans[repo.id]?.workflowID = seen.workflowID }
                if let number = plan.run {
                    do { try await client.cancel(repo, run: number) } catch { if (try? await client.run(repo, number))?.state.isLive ?? true { fail(error, repo) } }
                    try? await Task.sleep(for: .seconds(4))
                    if let now = try? await client.run(repo, number) { dock.runs[repo.id] = now }
                    dock.save()
                    return
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    /// Goes on from the step that stopped. What worked is not done again.
    func continueShip(_ repo: Repo) {
        guard let plan = dock.plans[repo.id] else { return }
        let run = dock.runs[repo.id]
        func goOn() {
            dock.plans[repo.id]?.problem = nil
            dock.plans[repo.id]?.isStopped = false
            dock.save(now: true)
            if isDemo { demoShip(repo) } else { drive(repo) }
        }
        guard let run, run.state == .failed || run.state == .cancelled, plan.taggedAt != nil else { goOn(); return }
        perform("continue|\(repo.id)", repo, { try await $0.rerunFailed(repo, run: run.number) }, after: { [weak self] in
            // GitHub needs a moment before the run counts as running again.
            self?.dock.retried[repo.id] = run.attempt
            self?.dock.runs[repo.id]?.state = .waiting
            try? await Task.sleep(for: .seconds(3))
            goOn()
        })
        if isDemo { goOn() }
    }

    /// Gives up this try, so the version can be used again after a fix.
    func askTakeBack(_ repo: Repo) {
        guard let plan = dock.plans[repo.id] else { return }
        if let number = plan.pull, plan.commit == nil {
            confirmation = Confirmation(
                title: "Drop this try?", message: "Nobody has \(plan.version) yet.", points: ["Shipdeck closes #\(number) and deletes its branch \(plan.pullBranch)"],
                reversal: "Your notes stay in the draft, and you can ship \(plan.version) again.", button: "Drop", isRisky: true
            ) { [weak self] in
                self?.dock.drives[repo.id]?.cancel()
                self?.perform("takeback|\(repo.id)", repo, { try await $0.dropPull(plan, repo) }, demo: { [weak self] in self?.endPlan(repo) }, after: { [weak self] in self?.endPlan(repo) })
            }
            return
        }
        guard plan.taggedAt != nil else { endPlan(repo); return }
        confirmation = Confirmation(
            title: "Take \(plan.tag) back?", message: "Shipdeck deletes the tag, and nobody has this version yet.", points: ["Notes and version numbers that are already on \(repo.defaultBranch) stay there"],
            reversal: "You can ship \(plan.version) again after the fix.", button: "Take Back", isRisky: true
        ) { [weak self] in
            self?.perform("takeback|\(repo.id)", repo, { try await $0.deleteTag(plan.tag, repo) }, demo: { [weak self] in self?.endPlan(repo) }, after: { [weak self] in self?.endPlan(repo) })
        }
    }

    func endPlan(_ repo: Repo) {
        dock.drives[repo.id]?.cancel()
        Motion.run(Motion.enter) {
            dock.plans[repo.id] = nil
            dock.runs[repo.id] = nil
        }
        dock.save(now: true)
        lookAgain(repo)
    }
}
