import Foundation
import ShipdeckCore

extension SampleData {
    /// Six invented products in every state a product can be in.
    @MainActor static func fillProducts(_ store: DeckStore, now: Date, tide: Repo, kiln: Repo, field: Repo, press: Repo, lamp: Repo, atlas: Repo) {
        let dock = store.dock
        func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
        func add(_ repo: Repo, _ tag: String?, _ hours: Double, _ outlets: [Outlet], notesPath: String? = "CHANGELOG.md", versionFiles: [String] = [], secrets: [String] = [], releaseID: Int? = nil, has: [String: String] = [:], _ changes: [(String, Int, String)] = []) {
            let site = outlets + [Outlet(.github)]
            dock.latest[repo.id] = Latest(tag: tag, date: tag == nil ? nil : ago(hours * 3600), releaseID: releaseID, head: "\(repo.name)-head", hasReleaseWorkflow: true)
            dock.products[repo.id] = Product(
                outlets: tag == nil ? [] : site, workflow: ReleaseWorkflow(path: ".github/workflows/release.yml", name: "Release", secrets: secrets, publishes: "Create the GitHub release"), notesPath: notesPath, versionFiles: versionFiles, isConfirmed: tag != nil
            )
            dock.found[repo.id] = site.map { FoundOutlet($0, in: $0.kind == .feed ? "Info.plist" : $0.kind == .npm ? "package.json" : $0.kind == .github ? "" : "README.md") }
            if tag == nil { return }
            dock.waiting[repo.id] = Unshipped(since: tag, head: "\(repo.name)-head", changes: changes.enumerated().map { i, c in Change(title: c.0, number: c.1, author: "avery-lane", branch: c.2 + "x", date: ago(Double(i + 1) * 9000)) })
            let version = dock.latest[repo.id]!.version!
            dock.readings[repo.id] = Dictionary(uniqueKeysWithValues: site.map { o in
                let words = switch o.kind {
                case .website: "The file behind the button is the one from the release"
                case .feed: "Older copies are offered \(version)"
                case .npm: "What npm install gives"
                case .github: "The newest release"
                default: o.address
                }
                return (o.id, OutletReading(version: has[o.kind.rawValue].flatMap { Version($0) } ?? version, note: words, checkedAt: ago(70)))
            })
        }
        func facts(_ repo: Repo, _ tag: String, _ state: CheckState = .passed, secrets: Set<String> = [], issues: [Issue] = [], betas: [Int] = []) {
            var f = ReleaseFacts()
            f.runs = [WorkflowRun(repoID: repo.id, number: 1, workflowID: 1, name: repo.name == "kiln-cli" ? "Test on three platforms" : "Build and test", branch: "main", headSHA: "\(repo.name)-head", event: "push", state: state, startedAt: ago(900), updatedAt: ago(600), webURL: repo.webURL)]
            f.secrets = secrets
            f.variables = []
            f.issues = issues
            f.betas = betas
            f.mentionsBetas = true
            dock.facts[repo.id] = Dock.Facts(facts: f, head: "\(repo.name)-head", tag: tag, at: now)
        }
        func issue(_ repo: Repo, _ n: Int, _ title: String, _ labels: [RepoLabel] = []) -> Issue { Issue(repoID: repo.id, number: n, title: title, author: "avery-lane", labels: labels, createdAt: ago(90_000), updatedAt: ago(9000), webURL: repo.webURL) }

        let signing = ["DEVELOPER_ID_CERT_P12", "DEVELOPER_ID_CERT_PASSWORD", "NOTARY_KEY", "FEED_PRIVATE_KEY"]
        add(tide, "v1.3.0", 98, [Outlet(.website, "https://tidewater.example/Tidewater-{version}.dmg"), Outlet(.feed, "https://tidewater.example/appcast.xml"), Outlet(.homebrew, "avery-lane/tap/tidewater")], secrets: signing, releaseID: 2, [
            ("Reconnect by itself after the laptop sleeps", 212, "claude/"), ("Fix devices that disappear when the network changes", 210, "claude/"), ("Show battery and heat of every device in the list", 209, "codex/"), ("The first launch takes half the time", 207, "claude/"),
            ("Fix settings that were lost by an update", 206, "codex/"), ("Add a way to rename a device from its menu", 204, ""), ("Fix the menu bar icon on a second screen", 203, "cursor/"), ("Add a dark icon that follows your system", 201, "cursor/"),
            ("chore: bump swift-nio from 2.80 to 2.81", 208, "codex/"), ("ci: cache packages", 205, "claude/"), ("docs: explain pairing", 202, "claude/"),
        ])
        facts(tide, "v1.4.0", secrets: Set(signing), issues: [issue(tide, 198, "Remember the window size"), issue(tide, 190, "Pair over USB"), issue(tide, 171, "Sort devices by name")], betas: [1])
        add(press, "v3.0.0", 500, [Outlet(.website, "https://press-kit.example/version.json")], [("Add a page for every award", 62, "claude/"), ("Pictures load twice as fast", 61, "cursor/"), ("Fix the broken link in the footer", 60, "codex/")])
        facts(press, "v3.1.0")
        add(kiln, "v0.9.2", 50, [Outlet(.homebrew, "avery-lane/tap/kiln"), Outlet(.npm, "kiln-cli")], versionFiles: ["package.json"], secrets: ["NPM_TOKEN", "TAP_TOKEN"], [
            ("Restore panes after a restart", 91, "claude/"), ("Add colors for errors and warnings", 90, "codex/"), ("Fix a crash when the terminal is very narrow", 89, "codex/"), ("Show progress while modules build", 88, "claude/"), ("Copy a pane as text", 87, "cursor/"), ("Fix arrow keys on Windows", 86, "codex/"),
        ])
        facts(kiln, "v0.10.0", .failed, secrets: ["TAP_TOKEN"], issues: [issue(kiln, 85, "Panes flicker on Windows 11", [RepoLabel(name: "release blocker", color: "d73a4a")])])
        add(atlas, "v1.8.1", 27, [Outlet(.website, "https://atlas-maps.example/version.json"), Outlet(.docker, "averylane/atlas-maps")], has: ["docker": "1.8.0"], [("Add layers from a link", 11, "claude/"), ("Load tiles in the background", 10, "codex/"), ("Fix the scale at high zoom", 9, "claude/"), ("Copy a link to a layer", 8, "cursor/")])
        facts(atlas, "v1.9.0")
        add(lamp, "v1.4", 0.4, [Outlet(.website, "https://lamplight.example/Lamplight-{version}.zip"), Outlet(.homebrew, "lamplight")])
        add(field, nil, 0, [Outlet(.website, "https://fieldnotes.example/version.json")])
        dock.wasRead = [store.accounts[0].id]
    }
}

extension DeckStore {
    /// Plays a release with the sample data. Nothing leaves this Mac.
    func demoShip(_ repo: Repo, stopsAt: Int? = nil) {
        let id = repo.id
        dock.drives[id]?.cancel()
        let publish = ["Collect the files", "Create the GitHub release"] + (dock.plans[id]?.isBeta == true ? [] : ["Update the website", "Update Homebrew"])
        let names: [(String, [String])] = [("Unit tests", ["Check out", "Build", "Test"]), ("Build and sign", ["Check out", "Build", "Sign", "Ask Apple to check it", "Pack"]), ("Publish", publish)]
        let total = names.reduce(0) { $0 + $1.1.count }
        dock.drives[id] = Task {
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(stopsAt == nil ? s : 0.01)) }
            await wait(1.2)
            guard !Task.isCancelled, dock.plans[id] != nil else { return }
            if dock.plans[id]?.commit == nil { Motion.run(Motion.enter) { dock.plans[id]?.commit = "7be02d1c44" }; await wait(1.2) }
            guard !Task.isCancelled else { return }
            if dock.plans[id]?.taggedAt == nil { Motion.run(Motion.enter) { dock.plans[id]?.taggedAt = now; dock.plans[id]?.run = 7001 }; await wait(0.8) }
            let began = dock.runs[id]?.startedAt ?? now
            for at in 0...total {
                guard !Task.isCancelled, let plan = dock.plans[id], !plan.isStopped else { return }
                var before = 0
                let list = names.enumerated().map { i, job -> Job in
                    defer { before += job.1.count }
                    let steps = job.1.enumerated().map { n, name in Step(number: n + 1, name: name, state: before + n < at ? .passed : before + n == at ? .running : .waiting) }
                    let state: CheckState = steps.allSatisfy { $0.state == .passed } ? .passed : steps.contains { $0.state != .waiting } ? .running : .waiting
                    return Job(id: 7100 + i, name: job.0, state: state, startedAt: state == .waiting ? nil : began.addingTimeInterval(Double(before)), completedAt: state == .passed ? began.addingTimeInterval(Double(before + job.1.count) * 1.3) : nil, steps: steps)
                }
                let run = WorkflowRun(repoID: id, number: 7001, workflowID: 2, name: "Release", title: "Release \(plan.version)", branch: plan.tag, headSHA: plan.commit ?? "", event: "push", state: at == total ? .passed : .running, startedAt: began, updatedAt: now, webURL: repo.webURL)
                Motion.run(Motion.enter) { dock.runs[id] = run; jobs[run.id] = list }
                if at == stopsAt { return }
                await wait(1.1)
            }
            guard !Task.isCancelled, let plan = dock.plans[id] else { return }
            if plan.isBeta { endBeta(plan); return }
            Motion.run(Motion.enter) {
                dock.plans[id]?.finishedAt = now
                dock.latest[id] = Latest(tag: plan.tag, date: now, head: plan.commit ?? "", hasReleaseWorkflow: true)
                dock.waiting[id] = Unshipped(since: plan.tag, head: plan.commit ?? "", changes: [])
            }
            // One place after the other gets it.
            for outlet in plan.product.outlets.reversed() {
                await wait(1.6)
                guard !Task.isCancelled else { return }
                Motion.run(Motion.enter) { dock.readings[id, default: [:]][outlet.id]?.version = plan.version; dock.readings[id]?[outlet.id]?.checkedAt = now }
            }
        }
    }
}
