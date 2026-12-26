import Foundation
import ShipdeckCore

/// A pull request that waits for you, with the reason.
struct Needed: Identifiable, Equatable {
    var repo: Repo
    var facts: PullFacts
    var need: Need
    var id: PullRequest.ID { "\(repo.id)#\(facts.number)" }
    /// Changes when anything happens on the pull request, so a hidden one comes back.
    var mark: String { "\(id)|\(need.rawValue)|\(Int(facts.updatedAt.timeIntervalSince1970))" }

    var reason: String {
        switch need {
        case .review: facts.asksMe ? "Review requested" : "New from \(facts.author)"
        case .failing: "Checks failed"
        case .conflicts: "Conflicts with \(facts.base)"
        case .changes: "Changes requested"
        case .ready: facts.decision == "APPROVED" ? "Approved, ready to merge" : "Ready to merge"
        }
    }
}

extension DeckStore {
    /// Everything that waits for you, most pressing reason first.
    var needed: [Needed] {
        var out: [Needed] = [], seen = Set<String>()
        for account in accounts where scope == nil || scope == account.id {
            for facts in needFacts[account.id] ?? [] {
                guard let repo = repos["\(account.id)/\(facts.repo)"], seen.insert("\(facts.repo)#\(facts.number)").inserted else { continue }
                let id = "\(repo.id)#\(facts.number)"
                // Merged or closed a moment ago. GitHub's search takes a little longer to notice.
                if pastPulls[repo.id]?.contains(where: { $0.id == id }) == true { continue }
                let live = openPulls[repo.id]?.first { $0.id == id }.flatMap { state(of: $0) }
                guard let need = Need.of(facts, me: account.login, canPush: repo.canPush, checks: live) else { continue }
                let item = Needed(repo: repo, facts: facts, need: need)
                if !hiddenNeeds.contains(item.mark) { out.append(item) }
            }
        }
        return out.sorted { ($0.need.rawValue, $1.facts.updatedAt) < ($1.need.rawValue, $0.facts.updatedAt) }
    }

    func showNeeds() {
        showsLive = false
        overview = .needs
        trail = []
        if let first = needed.first { select(need: first) }
    }

    /// Shows the pull request next to the list, without leaving the list.
    func select(need item: Needed) {
        trail = []
        if selectedPull != item.id { pullTab = .conversation }
        selectedRepo = item.repo.id
        section = .pulls
        tab = .open
        selectedPull = item.id
        refresh()
        guard pull(item.id) == nil, let client = clients[item.repo.accountID] else { return }
        Task {
            do {
                let (found, detail) = try await client.pull(item.repo, item.facts.number)
                shelf.pulls[item.id] = found
                details[item.id] = detail
                if selectedPull == item.id { refresh() }
            } catch { fail(error, item.repo) }
        }
    }

    func hide(_ item: Needed) {
        let list = needed
        Motion.run(Motion.enter) { _ = hiddenNeeds.insert(item.mark) }
        if selectedPull == item.id, let at = list.firstIndex(of: item) {
            if let next = list[(at + 1)...].first ?? list[..<at].last { select(need: next) }
        }
        save()
    }

    func refreshNeeds(_ account: Account, _ client: GitHubClient) async throws {
        guard (nextNeeds[account.id] ?? .distantPast) <= Date() else { return }
        nextNeeds[account.id] = Date().addingTimeInterval(isWindowVisible ? 60 : 300)
        do {
            let fresh = try await client.pullFacts(account.login)
            needsProblem = nil
            guard fresh != needFacts[account.id] else { return }
            Motion.run(Motion.enter) { needFacts[account.id] = fresh }
            // Marks of things that have moved on are of no more use.
            if hiddenNeeds.count > 500 { hiddenNeeds = [] }
            save()
        } catch let error as GitHubError where error != .signedOut {
            if case .rateLimited = error { throw error }
            needsProblem = error.localizedDescription
        }
    }

    // MARK: Search

    func openFound(_ item: FoundItem, in repo: Repo) {
        go(item.isPull ? .pulls : .issues, in: repo.id)
        open(item.number, in: repo)
    }
}
