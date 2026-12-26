import Foundation
import Observation
import ShipdeckCore

/// Everything about products and their releases: what waits, where it goes, and what is on its way out.
@MainActor @Observable
final class Dock {
    /// What someone changed about the next version.
    struct Draft: Codable, Hashable { var version: Version?; var notes: String?; var since: String? }

    struct Facts { var facts: ReleaseFacts; var head: String; var tag: String; var at: Date }

    var latest: [Repo.ID: Latest] = [:]
    var products: [Repo.ID: Product] = [:]
    var found: [Repo.ID: [FoundOutlet]] = [:]
    var waiting: [Repo.ID: Unshipped] = [:]
    var logs: [Repo.ID: String] = [:]
    var drafts: [Repo.ID: Draft] = [:]
    var plans: [Repo.ID: ShipPlan] = [:]
    var readings: [Repo.ID: [Outlet.ID: OutletReading]] = [:]
    var hidden: Set<Repo.ID> = []
    /// Tags for which everyone was told that they are out everywhere.
    var announced: [Repo.ID: String] = [:]

    var facts: [Repo.ID: Facts] = [:]
    /// The run that builds a release, by repository.
    var runs: [Repo.ID: WorkflowRun] = [:]
    var excerpts: [Int: String] = [:]
    var reading: Set<Account.ID> = []
    var checking: Set<Repo.ID> = []
    var asking: Set<Repo.ID> = []
    var wasRead: Set<Account.ID> = []
    var problem: String?

    /// When a repository was last read as a product, and at which push.
    @ObservationIgnored var discovered: [Repo.ID: Date] = [:]
    @ObservationIgnored var nextRound: [Account.ID: Date] = [:]
    @ObservationIgnored var nextReading: [Repo.ID: Date] = [:]
    @ObservationIgnored var drives: [Repo.ID: Task<Void, Never>] = [:]
    /// The attempt that failed before someone pressed Continue. GitHub shows it for a moment longer.
    @ObservationIgnored var retried: [Repo.ID: Int] = [:]
    /// Reading a change log for every redraw would be slow, so the result stays until something it depends on changes.
    @ObservationIgnored var made: [Repo.ID: (from: Made, next: NextRelease)] = [:]
    struct Made: Equatable { var waiting: Unshipped; var last: Version?; var log: String? }
    @ObservationIgnored private var saving: Task<Void, Never>?

    // MARK: On this Mac

    private struct File: Codable {
        var latest: [String: Latest]?
        var products: [String: Product]?
        var found: [String: [FoundOutlet]]?
        var waiting: [String: Unshipped]?
        var logs: [String: String]?
        var drafts: [String: Draft]?
        var plans: [String: ShipPlan]?
        var readings: [String: [String: OutletReading]]?
        var hidden: Set<String>?
        var announced: [String: String]?
        var discovered: [String: Date]?
    }

    private static var place: URL { Saved.file.deletingLastPathComponent().appending(path: "products.json") }

    func load() {
        guard let data = try? Data(contentsOf: Self.place), let f = try? JSONDecoder().decode(File.self, from: data) else { return }
        latest = f.latest ?? [:]; products = f.products ?? [:]; found = f.found ?? [:]; waiting = f.waiting ?? [:]; logs = f.logs ?? [:]; drafts = f.drafts ?? [:]
        plans = f.plans ?? [:]; readings = f.readings ?? [:]; hidden = f.hidden ?? []; announced = f.announced ?? [:]; discovered = f.discovered ?? [:]
    }

    /// `now` is for the plan of a release: it has to be on disk before the next step changes something on GitHub.
    func save(now: Bool = false) {
        saving?.cancel()
        let file = File(latest: latest, products: products, found: found, waiting: waiting, logs: logs, drafts: drafts, plans: plans, readings: readings, hidden: hidden, announced: announced, discovered: discovered), place = Self.place
        let write: @Sendable () -> Void = { if let data = try? JSONEncoder().encode(file) { try? data.write(to: place, options: [.atomic, .completeFileProtectionUnlessOpen]) } }
        if now { write(); return }
        saving = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await Task.detached(priority: .utility, operation: write).value }
        }
    }

    func forget(_ gone: Set<Repo.ID>) {
        for id in gone {
            latest[id] = nil; products[id] = nil; found[id] = nil; waiting[id] = nil; logs[id] = nil; drafts[id] = nil; plans[id] = nil; readings[id] = nil
            announced[id] = nil; facts[id] = nil; made[id] = nil; retried[id] = nil; runs[id] = nil; discovered[id] = nil
            hidden.remove(id)
            drives[id]?.cancel()
            drives[id] = nil
        }
    }
}
