import AppKit
import Observation
import ShipdeckCore
import SwiftUI

/// Everything the windows show, and every action they can take.
/// The network work lives in DeckStore+Sync and DeckStore+Actions.
@MainActor @Observable
final class DeckStore {
    enum Tab: Hashable { case open, past }

    enum Health: Equatable {
        case starting, ok(Date), offline, limited(Date?), signedOut, locked, problem(String)
        /// `signedOut` is GitHub saying no. `locked` is the Keychain not handing over the sign-in.
        var needsSignIn: Bool { self == .signedOut || self == .locked }
    }

    struct Confirmation: Identifiable {
        let id = UUID()
        var title: String
        var message: String
        var points: [String] = []
        var reversal: String
        var button: String
        var isRisky = false
        var run: () -> Void
    }

    struct Failure: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var retry: (() -> Void)?
        /// Set when only a new sign-in helps.
        var signIn: Account?
        static func == (a: Failure, b: Failure) -> Bool { a.id == b.id }
    }

    // MARK: Data from GitHub

    var accounts: [Account] = []
    var health: [Account.ID: Health] = [:]
    var rates: [Account.ID: RateLimit] = [:]
    var repos: [Repo.ID: Repo] = [:]
    var openPulls: [Repo.ID: [PullRequest]] = [:]
    var pastPulls: [Repo.ID: [PullRequest]] = [:]
    var runs: [Repo.ID: [WorkflowRun]] = [:]
    var jobs: [WorkflowRun.ID: [Job]] = [:]
    var external: [PullRequest.ID: [ExternalCheck]] = [:]
    var details: [PullRequest.ID: PullDetail] = [:]
    var timelines: [PullRequest.ID: [TimelineItem]] = [:]
    var logs: [Int: String] = [:]
    var insights: [Repo.ID: [Insight]] = [:]
    var checkedAt: [Repo.ID: Date] = [:]
    var checking: Set<Repo.ID> = []
    var ignored: Set<Insight.ID> = []
    /// Repositories kept at the top of the list, in this order.
    var pinned: [Repo.ID] = []
    /// Open pull requests of each account, as GitHub's search sees them.
    var needFacts: [Account.ID: [PullFacts]] = [:]
    var hiddenNeeds: Set<String> = []
    var shipped: [Account.ID: ShippedData] = [:]
    var shippedProblem: String?
    var readingShipped: Set<Account.ID> = []
    var needsProblem: String?
    var events: [DeckEvent] = []
    var readAt: Date = .distantPast

    // MARK: What is on screen

    /// nil means all accounts.
    var scope: Account.ID?
    var selectedRepo: Repo.ID?
    var selectedPull: PullRequest.ID?
    var selectedInsight: Insight.ID?
    var tab: Tab = .open
    var section: RepoSection = .pulls
    /// Pages opened from the current one, such as a commit from a pull request.
    var trail: [Place] = []
    /// The chosen row by repository and section.
    var picked: [String: String] = [:]
    var pullTab: PullTab = .conversation
    var issuesOpen = true
    var runsWorkflow: Int?
    /// Commits of one file only.
    var commitsPath: String?
    var compose: Compose?
    /// Words to put into the comment box, such as a quote.
    var prefill: String?
    private(set) var shelf = Shelf()
    private(set) var dock = Dock()
    /// A page about all repositories at once, in place of a single one.
    enum Overview { case products, shipped, needs, insights }
    var overview: Overview?
    var showsAllInsights: Bool {
        get { overview == .insights }
        set { overview = newValue ? .insights : nil }
    }
    var isSearching = false
    var showsLive = false
    var filter = ""
    let updates = Updates()
    var isAddingAccount = false
    /// The account that the sign-in window is open for. nil adds a new one.
    var signingIn: Account?
    var confirmation: Confirmation?
    var failure: Failure?
    var banner: DeckEvent?
    /// Actions waiting for GitHub, so their buttons can say so and not fire twice.
    var pending: Set<String> = []
    var laneRows: [WorkflowRun.ID: Int] = [:]
    /// While the pointer is over the list, rows stay where they are.
    var heldOrder: [Repo.ID]?
    var isWindowVisible = true

    /// Sample data for a look around, for screenshots and for the website.
    var isDemo = false
    var frozenNow: Date?

    @ObservationIgnored var clients: [Account.ID: GitHubClient] = [:]
    @ObservationIgnored var loops: [Account.ID: Task<Void, Never>] = [:]
    @ObservationIgnored var nextCheck: [Repo.ID: Date] = [:]
    @ObservationIgnored var nextShipped: [Account.ID: Date] = [:]
    @ObservationIgnored var nextNeeds: [Account.ID: Date] = [:]
    @ObservationIgnored var askedSHAs: Set<String> = []
    @ObservationIgnored var saveTask: Task<Void, Never>?
    @ObservationIgnored var bannerTask: Task<Void, Never>?
    @ObservationIgnored let notifier = Notifier()

    var now: Date { frozenNow ?? Date() }

    // MARK: Signed out

    var signedOut: Account? { accounts.first { health[$0.id]?.needsSignIn == true } }

    func signedOut(_ repo: Repo?) -> Account? { repo.flatMap { repo in accounts.first { $0.id == repo.accountID && health[$0.id]?.needsSignIn == true } } }

    func signIn(_ account: Account) {
        failure = nil
        signingIn = account
        isAddingAccount = true
    }

    static func why(_ health: Health?) -> String {
        health == .locked ? "Shipdeck can’t read this sign-in from your Mac’s Keychain. Sign in again to go on." : GitHubError.signedOut.localizedDescription
    }

    /// Says what went wrong. When the sign-in is the problem, trying again can't help, so it offers to sign in.
    func fail(_ error: Error, _ repo: Repo, retry: (() -> Void)? = nil) {
        if error as? GitHubError == .signedOut, health[repo.accountID]?.needsSignIn != true { health[repo.accountID] = .signedOut }
        if error as? GitHubError == .signedOut, let account = signedOut(repo) {
            failure = Failure(text: "\(account.login): \(Self.why(health[account.id]))", signIn: account)
        } else { failure = Failure(text: error.localizedDescription, retry: retry) }
    }

    /// Sample data goes as soon as a real account comes in.
    func leaveDemo() {
        guard isDemo else { return }
        isDemo = false
        accounts = []
        health = [:]
        rates = [:]
        repos = [:]
        openPulls = [:]
        pastPulls = [:]
        runs = [:]
        jobs = [:]
        external = [:]
        details = [:]
        timelines = [:]
        logs = [:]
        insights = [:]
        checkedAt = [:]
        ignored = []
        pinned = []
        needFacts = [:]
        hiddenNeeds = []
        shipped = [:]
        overview = nil
        events = []
        readAt = .distantPast
        scope = nil
        selectedRepo = nil
        selectedPull = nil
        selectedInsight = nil
        trail = []
        picked = [:]
        runsWorkflow = nil
        commitsPath = nil
        prefill = nil
        pending = []
        laneRows = [:]
        heldOrder = nil
        banner = nil
        shelf = Shelf()
        dock = Dock()
    }

    // MARK: Repositories

    func isInScope(_ repo: Repo) -> Bool { scope == nil || repo.accountID == scope }

    func liveRuns(in repo: Repo.ID) -> [WorkflowRun] { (runs[repo] ?? []).filter(\.state.isLive) }

    var allLiveRuns: [WorkflowRun] { runs.values.flatMap { $0 }.filter(\.state.isLive).sorted { $0.startedAt < $1.startedAt } }

    func lastActivity(_ repo: Repo) -> Date {
        let run = (runs[repo.id] ?? []).first.map { max($0.updatedAt, $0.startedAt) }
        let pull = (openPulls[repo.id] ?? []).first?.updatedAt
        return [repo.pushedAt, run, pull].compactMap { $0 }.max() ?? .distantPast
    }

    private struct Ranked { var repo: Repo; var isLive: Bool; var last: Date }

    private func sortedRepos() -> [Repo] {
        var list: [Ranked] = repos.values.filter(isInScope).map { repo in
            Ranked(repo: repo, isLive: !liveRuns(in: repo.id).isEmpty, last: lastActivity(repo))
        }
        list.sort { a, b in
            if a.isLive != b.isLive { return a.isLive }
            if a.last != b.last { return a.last > b.last }
            return a.repo.name < b.repo.name
        }
        return list.map(\.repo)
    }

    var visibleRepos: [Repo] {
        var list = sortedRepos()
        if let heldOrder {
            let place = Dictionary(uniqueKeysWithValues: heldOrder.enumerated().map { ($1, $0) })
            list.sort { (place[$0.id] ?? -1) < (place[$1.id] ?? -1) }
        }
        if !pinned.isEmpty {
            let place = Dictionary(pinned.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let top = list.filter { place[$0.id] != nil }.sorted { place[$0.id]! < place[$1.id]! }
            list = top + list.filter { place[$0.id] == nil }
        }
        let words = filter.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? list : list.filter { $0.fullName.localizedCaseInsensitiveContains(words) }
    }

    func isPinned(_ repo: Repo.ID) -> Bool { pinned.contains(repo) }

    func togglePin(_ repo: Repo.ID) {
        Motion.run(Motion.move) { if let at = pinned.firstIndex(of: repo) { pinned.remove(at: at) } else { pinned.append(repo) } }
        save()
    }

    /// Swaps a pin with the one above or below it, skipping pins of accounts that are not shown.
    func movePin(_ repo: Repo.ID, by step: Int) {
        guard let other = pinNeighbour(repo, by: step), let a = pinned.firstIndex(of: repo), let b = pinned.firstIndex(of: other) else { return }
        Motion.run(Motion.move) { pinned.swapAt(a, b) }
        save()
    }

    func pinNeighbour(_ repo: Repo.ID, by step: Int) -> Repo.ID? {
        let shown = pinned.filter { repos[$0].map(isInScope) ?? false }
        guard let at = shown.firstIndex(of: repo), shown.indices.contains(at + step) else { return nil }
        return shown[at + step]
    }

    func holdOrder(_ hold: Bool) {
        if hold { heldOrder = sortedRepos().map(\.id) } else { Motion.run(Motion.move) { heldOrder = nil } }
    }

    /// The one state that sums up a repository's row.
    func summary(_ repo: Repo) -> CheckState? {
        if !liveRuns(in: repo.id).isEmpty { return .running }
        let open = openPulls[repo.id] ?? []
        if open.contains(where: { state(of: $0) == .failed }) { return .failed }
        return open.isEmpty ? nil : .passed
    }

    // MARK: Pull requests

    func repo(of pull: PullRequest) -> Repo? { repos[pull.repoID] }

    func pull(_ id: PullRequest.ID?) -> PullRequest? {
        guard let id else { return nil }
        for list in [openPulls, pastPulls] {
            for pulls in list.values { if let hit = pulls.first(where: { $0.id == id }) { return hit } }
        }
        return shelf.pulls[id]
    }

    var currentRepo: Repo? { selectedRepo.flatMap { repos[$0] } }
    var currentPull: PullRequest? {
        guard case .pull(let id)? = place else { return nil }
        return pull(id)
    }

    var visiblePulls: [PullRequest] {
        guard let selectedRepo, !showsAllInsights else { return [] }
        switch tab {
        case .open: return openPulls[selectedRepo] ?? []
        case .past: return pastPulls[selectedRepo] ?? []
        }
    }

    /// The newest run of each workflow for the pull request's latest commit.
    func runs(for pull: PullRequest) -> [WorkflowRun] {
        let mine = (runs[pull.repoID] ?? []).filter { $0.headSHA == pull.headSHA }
        let newest = Dictionary(grouping: mine) { "\($0.workflowID)|\($0.event)" }.values.compactMap { $0.max { $0.number < $1.number } }
        return newest.sorted { ($0.startedAt, $0.name) < ($1.startedAt, $1.name) }
    }

    func parts(for pull: PullRequest) -> [SegmentBar.Part] {
        let actions = runs(for: pull).flatMap { run -> [SegmentBar.Part] in
            guard let jobs = jobs[run.id], !jobs.isEmpty else { return [.init(progress: run.state == .waiting ? 0 : run.state == .running ? 0.1 : 1, state: run.state)] }
            return jobs.map { .init(progress: $0.progress, state: $0.state) }
        }
        return actions + (external[pull.id] ?? []).map { .init(progress: $0.state.isLive ? 0.1 : 1, state: $0.state) }
    }

    func state(of pull: PullRequest) -> CheckState? {
        let states = parts(for: pull).map(\.state)
        if states.contains(where: \.isLive) { return .running }
        if states.contains(.failed) { return .failed }
        return states.isEmpty ? nil : .passed
    }

    func readiness(_ pull: PullRequest) -> Readiness { .of(pull, detail: details[pull.id], checks: parts(for: pull).map(\.state)) }

    func remaining(_ run: WorkflowRun, at now: Date) -> TimeInterval? { Estimate.remaining(run, in: runs[run.repoID] ?? [], now: now) }

    // MARK: Insights

    var visibleInsights: [Insight] {
        let list = showsAllInsights
            ? repos.values.filter(isInScope).flatMap { insights[$0.id] ?? [] }
            : selectedRepo.flatMap { insights[$0] } ?? []
        return list.filter { !ignored.contains($0.id) }.sorted { ($0.severity, $1.repoID, $1.rule) > ($1.severity, $0.repoID, $0.rule) }
    }

    func insightCount(_ repo: Repo.ID) -> Int { (insights[repo] ?? []).filter { !ignored.contains($0.id) }.count }
    var insightTotal: Int { repos.values.filter(isInScope).reduce(0) { $0 + insightCount($1.id) } }

    var currentInsight: Insight? {
        guard (section == .insights && trail.isEmpty) || showsAllInsights else { return nil }
        let list = visibleInsights
        return list.first { $0.id == selectedInsight } ?? list.first
    }

    // MARK: Events

    var notableEvents: [DeckEvent] { events.filter(\.isNotable) }
    var unread: Int { notableEvents.filter { $0.date > readAt }.count }

    // MARK: Moving around

    func select(repo: Repo.ID) {
        showsAllInsights = false
        showsLive = false
        trail = []
        commitsPath = nil
        runsWorkflow = nil
        if tab == .past { tab = .open }
        selectedRepo = repo
        selectedPull = openPulls[repo]?.first?.id
        selectedInsight = nil
        nextCheck[repo] = .distantPast
        if section == .insights, let home = repos[repo] { Task { await checkInsights(home) } }
        refresh()
    }

    func select(pull id: PullRequest.ID) {
        trail = []
        if selectedPull != id { pullTab = .conversation }
        selectedPull = id
        refresh()
    }

    func open(_ pull: PullRequest) {
        if let account = repos[pull.repoID]?.accountID, scope != nil, scope != account { scope = account }
        showsLive = false
        showsAllInsights = false
        filter = ""
        selectedRepo = pull.repoID
        section = .pulls
        tab = pull.state.isOpen ? .open : .past
        select(pull: pull.id)
    }

    func open(_ event: DeckEvent) {
        if event.kind == .shipped || event.kind == .shipStopped, repos[event.repoID] != nil { return showNext(event.repoID) }
        if let n = event.pull, let hit = pull("\(event.repoID)#\(n)") { return open(hit) }
        guard repos[event.repoID] != nil else { return }
        if let run = event.runID, let hit = runs[event.repoID]?.first(where: { $0.id == run }) { return open(hit) }
        select(repo: event.repoID)
    }

    func open(_ run: WorkflowRun) {
        let pulls = (openPulls[run.repoID] ?? []) + (pastPulls[run.repoID] ?? [])
        if let hit = pulls.first(where: { run.belongs(to: $0) }) { return open(hit) }
        // A run on a branch without a pull request has its page in Actions.
        go(.actions, in: run.repoID)
        pick(run.id)
    }

    func show(_ tab: Tab) {
        self.tab = tab
        section = .pulls
        trail = []
        showsAllInsights = false
        switch tab {
        case .open: selectedPull = selectedRepo.flatMap { openPulls[$0]?.first?.id }
        case .past:
            selectedPull = selectedRepo.flatMap { pastPulls[$0]?.first?.id }
            if let currentRepo { Task { await loadPast(currentRepo) } }
        }
        refresh()
    }

    func showAllInsights() {
        showsLive = false
        showsAllInsights = true
        trail = []
        selectedInsight = nil
    }

    func switchScope(to account: Account.ID?) {
        scope = account
        selectedInsight = nil
        if let current = currentRepo, isInScope(current) { return }
        if let first = sortedRepos().first { select(repo: first.id) } else { selectedRepo = nil; selectedPull = nil }
    }

    /// Moves the selection with the arrow keys.
    func step(_ by: Int) {
        if overview == .needs {
            let list = needed
            if let next = neighbour(of: selectedPull, in: list.map(\.id), by), let item = list.first(where: { $0.id == next }) { select(need: item) }
        } else if showsAllInsights || section == .insights {
            let ids = visibleInsights.map(\.id)
            if let next = neighbour(of: currentInsight?.id, in: ids, by) { selectedInsight = next }
        } else if section != .pulls, let repo = selectedRepo {
            let ids: [String] = switch section {
            case .issues: (issueList(repo) ?? []).map { String($0.number) }
            case .commits: (shelf.commits[commitsKey(repo)] ?? []).map(\.sha)
            case .actions: runList(repo).map(\.id)
            case .releases: (dock.latest[repo] == nil ? [] : ["next"]) + (shelf.releases["releases|\(repo)"] ?? []).map { String($0.id) }
            default: []
            }
            if let next = neighbour(of: picked["\(repo)|\(section.rawValue)"] ?? ids.first, in: ids, by) { pick(next) }
        } else if let next = neighbour(of: selectedPull, in: visiblePulls.map(\.id), by) {
            select(pull: next)
        }
    }

    private func neighbour(of id: String?, in ids: [String], _ by: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let id, let at = ids.firstIndex(of: id) else { return ids.first }
        return ids[min(max(at + by, 0), ids.count - 1)]
    }
}
