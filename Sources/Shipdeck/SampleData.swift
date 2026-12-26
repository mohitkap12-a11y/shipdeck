import Foundation
import ShipdeckCore

/// An invented account, for looking around without signing in and for screenshots.
enum SampleData {
    private static let me = Account(login: "avery-lane", name: "Avery Lane")
    private static let studio = Account(login: "northpier", name: "North Pier")

    @MainActor static func fill(_ store: DeckStore, now: Date) {
        store.isDemo = true
        store.accounts = [me, studio]
        store.scope = me.id
        store.health = [me.id: .ok(now), studio.id: .ok(now)]
        store.readAt = now.addingTimeInterval(-330)

        var b = Builder(now: now)
        let tide = b.repo("tidewater", me), kiln = b.repo("kiln-cli", me), field = b.repo("fieldnotes", me)
        let press = b.repo("press-kit", me), lamp = b.repo("lamplight", me), atlas = b.repo("atlas-maps", me)
        let site = b.repo("pier-site", studio, org: true)

        // Two builds running at once.
        let wake = b.pull(tide, 218, "Reconnect after the laptop wakes from sleep", "claude/wake-reconnect", 3 * 3600, 412, 96, 14)
        b.run(tide, wake, "Build and test", [
            b.job("Lint", 262, 41), b.job("Unit tests", 221, nil, xcode, at: 4), b.job("Build arm64", 221, nil, archive, at: 3), b.job("UI tests"), b.job("Notarize"),
        ], usual: 362)
        b.timeline(wake, [
            .init(id: "c2", kind: .commit, actor: "Claude Code", date: b.ago(271), text: "Keep the backoff counter across short sleeps", sha: "a41c9e2"),
            .init(id: "r1", kind: .comment, actor: "Codex", date: b.ago(840), text: "Backoff resets on every wake, so a laptop that naps twice a minute never leaves the 1 s delay.", login: "chatgpt-codex-connector[bot]", commentID: 70),
            .init(id: "r3", kind: .reviewed, actor: "Codex", date: b.ago(835), login: "chatgpt-codex-connector[bot]", commentID: 71),
            .init(id: "r2", kind: .changesRequested, actor: "avery-lane", date: b.ago(2520), text: "Works with the lid open. Test lid close on battery too.", login: "avery-lane", commentID: 72),
            .init(id: "c1", kind: .commit, actor: "Claude Code", date: b.ago(4100), text: "Reopen the socket when the system wakes", sha: "7be02d1"),
        ])
        let logs = b.pull(tide, 215, "Stream logs over the existing socket", "claude/log-stream", 9 * 3600, 906, 344, 22)
        b.run(tide, logs, "Build and test", [b.job("Lint", 140, 38), b.job("Unit tests", 102, nil, xcode, at: 2), b.job("Build arm64", 102, nil, archive, at: 3)], usual: 330)
        let battery = b.pull(tide, 217, "Show battery and heat in the device list", "codex/device-battery", 5 * 3600, 188, 31, 6)
        b.run(tide, battery, "Build and test", [b.job("Lint", 700, 40), b.job("Unit tests", 660, 170), b.job("Build arm64", 660, 200)])
        b.timeline(battery, [.init(id: "a", kind: .approved, actor: "avery-lane", date: b.ago(300))])
        let poll = b.pull(tide, 211, "Remove the polling fallback", "cursor/drop-polling", 86_400, 40, 512, 9, .draft)
        b.run(tide, poll, "Build and test", [b.job("Lint", 18_000, 39), b.job("Unit tests", 17_961, 221)])
        b.past(tide, 214, "Pair a new device with a QR code", "claude/qr-pairing", 72_000, .merged)
        b.past(tide, 212, "Fix the crash on machines without a GPU", "codex/no-gpu", 130_000, .merged)
        b.past(tide, 209, "Try gRPC for the agent link", "cursor/grpc", 260_000, .closed)

        // One that has just failed.
        let resize = b.pull(kiln, 94, "Fix pane resize on high-DPI Windows", "codex/pane-resize", 2 * 3600, 77, 19, 4)
        b.run(kiln, resize, "Test on three platforms", [
            b.job("macOS 15", 222, 96), b.job("Ubuntu 24.04", 222, 71), b.job("Windows 2025", 222, 214, cargo, .failed),
        ])
        b.timeline(resize, [
            .init(id: "c", kind: .commit, actor: "Codex", date: b.ago(228), text: "Round columns after scaling, not before", sha: "e8810f4"),
            .init(id: "m", kind: .comment, actor: "Claude Code", date: b.ago(2900), text: SampleData.review, login: "claude[bot]", commentID: 73),
        ])
        b.logText = "pane.rs:214 resize_splits_on_dpi_change\nassertion failed: cols == 120\n  left: 119, right: 120\nProcess completed with exit code 101."
        let tabs = b.pull(kiln, 92, "Restore tabs after a restart", "claude/restore-tabs", 7 * 3600, 264, 12, 8)
        b.run(kiln, tabs, "Test on three platforms", [b.job("macOS 15", 10_800, 98), b.job("Ubuntu 24.04", 10_800, 70), b.job("Windows 2025", 10_800, 205)])

        let tone = b.pull(field, 31, "Shorten the writing checklist", "claude/shorter-checklist", 4 * 3600, 58, 141, 3)
        b.run(field, tone, "Validate", [b.job("Links", 420, 12), b.job("Spelling", 420, 48)])
        let video = b.pull(press, 63, "Serve the hero video as AV1", "cursor/av1-hero", 2 * 3600, 31, 12, 4)
        b.run(press, video, "Lighthouse", [b.job("Build", 360, 58), b.job("Audit", 302, 92)])
        let dim = b.past(lamp, 57, "Release 1.4", "release/1.4", 660, .merged)
        b.run(lamp, dim, "Release", [b.job("Archive", 600, 170), b.job("Notarize", 430, 120)])
        let layers = b.pull(atlas, 12, "Group layers by source", "claude/group-layers", 6 * 3600, 345, 71, 11)
        b.run(atlas, layers, "Build", [b.job("Restore", 530, 74), b.job("Build", 456, 251, cargo, .failed)])
        let price = b.pull(site, 40, "Add a berth filter to the booking page", "claude/berth-filter", 2 * 3600, 210, 34, 7)
        b.run(site, price, "Deploy preview", [b.job("Build", 78, 52), b.job("Deploy", 26, nil, cargo, at: 2)], usual: 96)

        b.finish(store)

        var facts = RepoFacts()
        func found(_ repo: Repo, _ change: (inout RepoFacts) -> Void) {
            facts = RepoFacts()
            change(&facts)
            store.insights[repo.id] = InsightRules.check(repo, facts, now: now)
            store.checkedAt[repo.id] = now
        }
        found(tide) { $0.branchProtected = false; $0.tokenCanWrite = true; $0.workflowsWithoutPermissions = ["nightly.yml"] }
        found(atlas) { $0.deployKeys = [.init(id: 1, title: "old-build-box", readOnly: false, lastUsed: b.ago(210 * 86_400))] }
        found(field) { $0.pushProtection = false; $0.secretScanning = false }
        found(kiln) { $0.actions = [.init(file: "ci.yml", action: "dtolnay/rust-toolchain", ref: "stable"), .init(file: "release.yml", action: "softprops/action-gh-release", ref: "v2")] }
        found(press) { $0.dependabotAlerts = false }
        found(lamp) { $0.files = ["readme.md"]; $0.deletesMergedBranches = false }
        found(site) { $0.orgRequiresTwoFactor = false }

        fillShelf(store, now: now, wake: wake, resize: resize, tide: tide, kiln: kiln)
        func known(_ pull: PullRequest, _ repo: Repo, _ change: (inout PullFacts) -> Void = { _ in }) -> PullFacts {
            var f = PullFacts(repo: repo.fullName, number: pull.number, title: pull.title, author: pull.authorLogin, branch: pull.branch, isDraft: pull.state == .draft, updatedAt: pull.updatedAt)
            change(&f)
            return f
        }
        store.needFacts = [
            me.id: [
                known(battery, tide) { $0.decision = "APPROVED" }, known(resize, kiln) { $0.checks = .failed }, known(tabs, kiln), known(tone, field),
                known(video, press) { $0.decision = "CHANGES_REQUESTED" }, known(layers, atlas) { $0.checks = .failed }, known(poll, tide), known(wake, tide), known(logs, tide),
            ],
            studio.id: [known(price, site) { $0.asksMe = true }],
        ]
        store.shelf.forms["forms|\(tide.id)|main"] = [WorkflowForm(workflow: Workflow(id: 9, name: "Release", path: ".github/workflows/release.yml"), inputs: [
            WorkflowInput(name: "version", about: "Version to release", isRequired: true, value: "2.4.0"),
            WorkflowInput(name: "channel", about: "Who gets it", kind: .choice(["beta", "everyone"]), value: "beta"),
            WorkflowInput(name: "dry-run", about: "Build and sign, but publish nothing", kind: .toggle, value: "true"),
            WorkflowInput(name: "notes", about: "Extra line for the release notes"),
        ])]
        store.shelf.licenses["licenses|\(me.id)"] = [License(key: "mit", name: "MIT License"), License(key: "apache-2.0", name: "Apache License 2.0"), License(key: "gpl-3.0", name: "GNU General Public License v3.0"), License(key: "mpl-2.0", name: "Mozilla Public License 2.0"), License(key: "unlicense", name: "The Unlicense")]
        store.shelf.license["license|\(me.id)|mit"] = License(
            key: "mit", name: "MIT License", description: "A short license that lets people do almost anything with the code, as long as they keep the copyright line.",
            permissions: ["commercial-use", "modifications", "distribution", "private-use"], conditions: ["include-copyright"], limitations: ["liability", "warranty"],
            body: "MIT License\n\nCopyright (c) [year] [fullname]\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software…\n"
        )
        store.shipped = [me.id: shipped([(tide, 1.5), (kiln, 0.95), (field, 0.6), (atlas, 0.5), (press, 0.4), (lamp, 0.35)], now: now), studio.id: ShippedData(readAt: now)]
        fillProducts(store, now: now, tide: tide, kiln: kiln, field: field, press: press, lamp: lamp, atlas: atlas)
        store.selectedRepo = tide.id
        store.selectedPull = wake.id
    }

    private static let xcode = ["Check out", "Select Xcode", "Restore cache", "swift build", "swift test", "Upload results"]
    private static let archive = ["Check out", "Restore cache", "Resolve packages", "xcodebuild archive", "Sign", "Upload artifact"]
    private static let cargo = ["Check out", "Install", "Build", "Test"]

    private struct Builder {
        let now: Date
        var logText = ""
        private var repos: [Repo] = []
        private var open: [String: [PullRequest]] = [:]
        private var closed: [String: [PullRequest]] = [:]
        private var runs: [String: [WorkflowRun]] = [:]
        private var jobs: [String: [Job]] = [:]
        private var details: [String: PullDetail] = [:]
        private var lines: [String: [TimelineItem]] = [:]
        private var next = 9000

        init(now: Date) { self.now = now }
        func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }

        mutating func repo(_ name: String, _ account: Account, org: Bool = false) -> Repo {
            let r = Repo(accountID: account.id, number: repos.count, owner: account.login, name: name, ownerIsOrg: org, pushedAt: ago(4 * 86_400), webURL: URL(string: "https://github.com/\(account.login)/\(name)")!)
            repos.append(r)
            return r
        }

        mutating func pull(_ repo: Repo, _ n: Int, _ title: String, _ branch: String, _ age: TimeInterval, _ add: Int, _ del: Int, _ files: Int, _ state: PullState = .open) -> PullRequest {
            let p = PullRequest(
                repoID: repo.id, number: n, title: title, state: state, authorLogin: "avery-lane", branch: branch, headSHA: "\(repo.name)-\(n)",
                createdAt: ago(age), updatedAt: ago(min(age, 900)), closedAt: nil, webURL: repo.webURL.appending(path: "pull/\(n)")
            )
            open[repo.id, default: []].append(p)
            details[p.id] = PullDetail(additions: add, deletions: del, changedFiles: files, mergeable: true, mergeableState: "clean", autoMerge: false)
            return p
        }

        @discardableResult
        mutating func past(_ repo: Repo, _ n: Int, _ title: String, _ branch: String, _ age: TimeInterval, _ state: PullState) -> PullRequest {
            let p = PullRequest(
                repoID: repo.id, number: n, title: title, state: state, authorLogin: "avery-lane", branch: branch, headSHA: "\(repo.name)-\(n)",
                createdAt: ago(age + 40_000), updatedAt: ago(age), closedAt: ago(age), webURL: repo.webURL.appending(path: "pull/\(n)")
            )
            closed[repo.id, default: []].append(p)
            lines[p.id] = [
                TimelineItem(id: "end", kind: state == .merged ? .merged : .closed, actor: "avery-lane", date: ago(age)),
            ]
            return p
        }

        mutating func timeline(_ pull: PullRequest, _ items: [TimelineItem]) {
            lines[pull.id] = (items + (lines[pull.id] ?? [])).sorted { $0.date < $1.date }
        }

        /// `start` is seconds ago. No length means it is still running; no start means it waits.
        mutating func job(_ name: String, _ start: TimeInterval? = nil, _ length: TimeInterval? = nil, _ steps: [String] = cargo, _ end: CheckState = .passed, at step: Int = 0) -> Job {
            next += 1
            let state: CheckState = start == nil ? .waiting : length == nil ? .running : end
            let list = steps.enumerated().map { i, s -> Step in
                let one: CheckState = switch state {
                case .waiting: .waiting
                case .running: i < step ? .passed : i == step ? .running : .waiting
                case .failed: i == steps.count - 1 ? .failed : .passed
                default: .passed
                }
                return Step(number: i + 1, name: s, state: one)
            }
            return Job(id: next, name: name, state: state, startedAt: start.map(ago), completedAt: start.flatMap { s in length.map { ago(s - $0) } }, steps: list, webURL: URL(string: "https://github.com"))
        }

        mutating func run(_ repo: Repo, _ pull: PullRequest, _ name: String, _ list: [Job], usual: TimeInterval? = nil) {
            next += 1
            let start = list.compactMap(\.startedAt).min() ?? now, end = list.compactMap(\.completedAt).max() ?? now
            let state: CheckState = list.contains { $0.state.isLive } ? .running : list.contains { $0.state == .failed } ? .failed : .passed
            let workflow = abs((repo.name + name).unicodeScalars.reduce(7) { $0 &* 31 &+ Int($1.value) } % 100_000)
            let r = WorkflowRun(
                repoID: repo.id, number: next, workflowID: workflow, name: name, title: pull.title, branch: pull.branch, headSHA: pull.headSHA,
                pulls: [pull.number], state: state, startedAt: start, updatedAt: state == .running ? now : end, webURL: pull.webURL
            )
            runs[repo.id, default: []].append(r)
            jobs[r.id] = list
            if let usual {
                // A past run gives the estimate something to go by.
                next += 1
                let was = ago(200_000)
                runs[repo.id]?.append(WorkflowRun(repoID: repo.id, number: next, workflowID: workflow, name: name, branch: "main", headSHA: "past", event: "push", state: .passed, startedAt: was, updatedAt: was.addingTimeInterval(usual), webURL: repo.webURL))
            }
        }

        @MainActor func finish(_ store: DeckStore) {
            store.repos = Dictionary(uniqueKeysWithValues: repos.map { ($0.id, $0) })
            store.openPulls = open
            store.pastPulls = closed
            store.runs = runs.mapValues { $0.sorted { $0.startedAt > $1.startedAt } }
            store.jobs = jobs
            store.details = details
            store.timelines = lines
            for job in jobs.values.flatMap({ $0 }) where job.state == .failed { store.logs[job.id] = logText }
            var all: [DeckEvent] = []
            for repo in repos {
                all += Changes.events(repo: repo, oldPulls: nil, newPulls: (open[repo.id] ?? []) + (closed[repo.id] ?? []), oldRuns: nil, newRuns: (runs[repo.id] ?? []).filter { $0.headSHA != "past" }, now: now)
                all += (closed[repo.id] ?? []).compactMap { Changes.finished(repo: repo, $0) }
            }
            store.events = all.sorted { $0.date > $1.date }
        }
    }
}

extension SampleData {
    /// What review bots really write: hidden comments, folded parts, tables and HTML.
    static let review = """
    <!-- review-summary -->
    ### Review of `pane.rs`
    Rounding **after** scaling is right. The tab bar uses the same sum, so share the helper.

    - [x] Column width rounds once
    - [ ] Tab bar still rounds twice
      - see `tabs.rs`, line 88

    | Check | Status | Commit |
    | --- | --- | --- |
    | Code review | <strong>Passed</strong><br/>1 suggestion | `e8810f4` |
    | Security | Passed | `e8810f4` |

    ```rust
    let cols = (width / cell).round() as u16;
    ```

    <details>
    <summary><strong>How this was tested</strong></summary>

    > Windows 11 at 150% and 175%.

    </details>
    """
}
