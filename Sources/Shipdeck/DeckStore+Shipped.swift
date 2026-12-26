import Foundation
import ShipdeckCore

extension DeckStore {
    /// The dashboard's numbers for the accounts on screen.
    func report(_ period: Period, hidesPrivate: Bool = false) -> ShippedReport {
        let shown = accounts.filter { scope == nil || scope == $0.id }
        return ShippedReport.make(shown.compactMap { shipped[$0.id] }, period: period, now: now, me: Set(shown.map { $0.login.lowercased() }), hidesPrivate: hidesPrivate)
    }

    var hasShipped: Bool { accounts.contains { (scope == nil || scope == $0.id) && shipped[$0.id] != nil } }

    func showShipped() {
        showsLive = false
        overview = .shipped
        trail = []
        for account in accounts where (shipped[account.id]?.readAt ?? .distantPast) < Date().addingTimeInterval(-60) { nextShipped[account.id] = nil }
    }

    /// Runs beside the sync loop: the first read takes a while, and live builds must not wait for it.
    func refreshShipped(_ account: Account, _ client: GitHubClient) {
        guard (nextShipped[account.id] ?? .distantPast) <= Date(), !readingShipped.contains(account.id), repos.values.contains(where: { $0.accountID == account.id }) else { return }
        readingShipped.insert(account.id)
        Task {
            defer { readingShipped.remove(account.id) }
            do {
                let fresh = try await client.shipped(account.login, repos: repos.values.filter { $0.accountID == account.id }, since: shipped[account.id])
                guard clients[account.id] === client else { return }
                shippedProblem = nil
                Motion.run(Motion.move) { shipped[account.id] = fresh }
                Saved.write(shipped)
            } catch is CancellationError {
            } catch { shippedProblem = error.localizedDescription }
            nextShipped[account.id] = Date().addingTimeInterval(overview == .shipped && isWindowVisible ? 120 : 1800)
        }
    }

    private func home(_ name: String) -> Repo? { accounts.lazy.filter { self.scope == nil || self.scope == $0.id }.compactMap { self.repos["\($0.id)/\(name)"] }.first }

    func open(_ merged: MergedPull) {
        guard let repo = home(merged.repo) else { return }
        openFound(FoundItem(repo: merged.repo, number: merged.number, title: merged.title, isPull: true, state: "MERGED"), in: repo)
    }

    func open(_ release: ShippedRelease) {
        guard let repo = home(release.repo) else { return }
        go(.releases, in: repo.id)
        pick(String(release.releaseID))
    }

    func open(shippedRepo name: String) { if let repo = home(name) { go(.pulls, in: repo.id); select(repo: repo.id) } }
}

extension Saved {
    private static var shippedFile: URL { file.deletingLastPathComponent().appending(path: "shipped.json") }

    static func loadShipped() -> [String: ShippedData] { (try? Data(contentsOf: shippedFile)).flatMap { try? JSONDecoder().decode([String: ShippedData].self, from: $0) } ?? [:] }

    /// In a file of its own. It is large and changes seldom, while the other one is written every few seconds.
    static func write(_ shipped: [String: ShippedData]) {
        let place = shippedFile
        Task.detached(priority: .utility) { if let data = try? JSONEncoder().encode(shipped) { try? data.write(to: place, options: [.atomic, .completeFileProtectionUnlessOpen]) } }
    }
}
