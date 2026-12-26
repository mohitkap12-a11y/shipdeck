import Foundation
import ShipdeckCore

/// The rest of the invented repositories: words, code, issues and logs, so every page has something to show.
extension SampleData {
    @MainActor static func fillShelf(_ store: DeckStore, now: Date, wake: PullRequest, resize: PullRequest, tide: Repo, kiln: Repo) {
        let shelf = store.shelf
        func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
        let labels = [RepoLabel(name: "bug", color: "d73a4a"), RepoLabel(name: "networking", color: "1d76db"), RepoLabel(name: "good first issue", color: "7057ff"), RepoLabel(name: "docs", color: "0e8a16")]

        for repo in [tide, kiln] {
            shelf.labels["labels|\(repo.id)"] = labels
            shelf.people["people|\(repo.id)"] = ["avery-lane", "northpier"]
            shelf.branches["branches|\(repo.id)"] = [Branch(name: "main", sha: "f00d", isProtected: repo.id == kiln.id), Branch(name: wake.branch, sha: "a41c9e2"), Branch(name: "claude/log-stream", sha: "bead")]
        }

        store.details[wake.id]?.html = """
        <p>When a laptop sleeps, the socket dies without an error. The app now watches for the wake event and reconnects with a growing delay.</p>
        <h3>What changed</h3><ul><li><code>Link</code> listens for sleep and wake</li><li>The delay starts at <strong>1 s</strong> and stops growing at 30 s</li><li>Closes <a class="issue-link" href="https://github.com/avery-lane/tidewater/issues/203">#203</a></li></ul>
        <div class="highlight"><pre><span class="pl-k">let</span> delay <span class="pl-k">=</span> min(<span class="pl-c1">30</span>, pow(<span class="pl-c1">2</span>, tries))</pre></div>
        <ul><li class="task-list-item"><input type="checkbox" checked=""> Lid open</li><li class="task-list-item"><input type="checkbox"> Lid closed on battery</li></ul>
        """
        store.details[wake.id]?.labels = [labels[0], labels[1]]
        store.details[wake.id]?.assignees = ["avery-lane"]
        store.details[wake.id]?.requested = ["northpier"]
        store.details[wake.id]?.reactions = Reactions(["+1": 2, "rocket": 1])
        shelf.reviewers[wake.id] = [Reviewer(login: "avery-lane", state: .changesRequested), Reviewer(login: "chatgpt-codex-connector[bot]", state: .commented)]

        let patch = """
        @@ -12,9 +12,17 @@ final class Link {
             private var tries = 0
         
             func open() {
        -        connect()
        +        connect()
        +        center.addObserver(forName: .didWake) { [weak self] in
        +            self?.reconnect()
        +        }
             }
         
        -    private func retry() { sleep(1); connect() }
        +    /// Waits a little longer after every failure, up to 30 seconds.
        +    private func reconnect() {
        +        let delay = min(30, pow(2, Double(tries)))
        +        tries += 1
        +        queue.asyncAfter(deadline: .now() + delay) { self.connect() }
        +    }
         }
        """
        let test = "@@ -0,0 +1,7 @@\n+final class WakeTests: XCTestCase {\n+    func testDelayGrows() {\n+        let link = Link(clock: .fake)\n+        link.fail(times: 3)\n+        XCTAssertEqual(link.delay, 8)\n+    }\n+}"
        let files = [
            FileChange(path: "Sources/Link/Link.swift", additions: 10, deletions: 2, patch: patch),
            FileChange(path: "Tests/LinkTests/WakeTests.swift", status: .added, additions: 7, deletions: 0, patch: test),
            FileChange(path: "docs/reconnect.png", status: .added, additions: 0, deletions: 0, patch: nil),
        ]
        shelf.files["files|\(wake.id)"] = files
        shelf.threads["threads|\(wake.id)"] = [
            ReviewThread(id: "t1", path: "Sources/Link/Link.swift", line: 25, reviewID: 71, hunk: patch.components(separatedBy: "\n").prefix(15).joined(separator: "\n"), comments: [
                .init(id: 1, author: "Codex", login: "chatgpt-codex-connector[bot]", text: "`tries` never goes back to 0.", html: "<p><code>tries</code> never goes back to 0 after a good connection, so the next sleep starts with the longest wait.</p>", date: ago(840)),
                .init(id: 2, author: "Claude Code", login: "claude[bot]", text: "Fixed in a41c9e2.", html: "<p>Right. It resets in <code>connected()</code> now.</p>", date: ago(300)),
            ]),
        ]
        let commits = [
            Commit(sha: "7be02d1", message: "Reopen the socket when the system wakes", author: "Claude Code", date: ago(4100), parents: ["c0ffee1"], isVerified: true),
            Commit(sha: "a41c9e2", message: "Keep the backoff counter across short sleeps\n\nA laptop that naps twice a minute never left the first delay.", author: "Claude Code", date: ago(271), parents: ["7be02d1"], isVerified: true),
        ]
        shelf.commits["commits|\(wake.id)"] = commits
        for c in commits { shelf.commit["commit|\(tide.id)|\(c.sha)"] = CommitDetail(commit: c, files: files) }
        shelf.commits["commits|\(tide.id)|main|"] = [
            Commit(sha: "c0ffee1", message: "Pair a new device with a QR code (#214)", author: "avery-lane", date: ago(72_000), isVerified: true),
            Commit(sha: "5ea51de", message: "Fix the crash on machines without a GPU (#212)", author: "avery-lane", date: ago(130_000), isVerified: true),
            Commit(sha: "0ddba11", message: "Write down how pairing works", author: "avery-lane", date: ago(210_000)),
        ]
        shelf.commit["commit|\(tide.id)|c0ffee1"] = CommitDetail(commit: shelf.commits["commits|\(tide.id)|main|"]![0], files: files)

        func issue(_ n: Int, _ title: String, _ html: String, _ l: [RepoLabel], _ age: TimeInterval, _ comments: Int) -> Issue {
            Issue(repoID: tide.id, number: n, title: title, body: title, html: html, author: "northpier", labels: l, assignees: n == 203 ? ["avery-lane"] : [], comments: comments, createdAt: ago(age), updatedAt: ago(age / 3), webURL: tide.webURL.appending(path: "issues/\(n)"))
        }
        shelf.issues["issues|\(tide.id)|true"] = [
            issue(203, "Connection stays dead after the lid was closed", "<p>Close the lid for a minute and open it again. The list still says <strong>Connected</strong>, but nothing updates.</p><ol><li>Pair a device</li><li>Close the lid for 60 seconds</li><li>Open it</li></ol>", [labels[0], labels[1]], 3 * 86_400, 2),
            issue(198, "Explain pairing in the read-me", "<p>New people ask how it works.</p>", [labels[3], labels[2]], 9 * 86_400, 0),
            issue(187, "Show the battery level of each device", "<p>Would help in the field.</p>", [], 20 * 86_400, 5),
        ]
        store.timelines["\(tide.id)#203"] = [
            TimelineItem(id: "l", kind: .labeled, actor: "avery-lane", date: ago(2.5 * 86_400), text: "bug", login: "avery-lane"),
            TimelineItem(id: "c", kind: .comment, actor: "avery-lane", date: ago(2 * 86_400), text: "I can repeat this.", html: "<p>I can repeat this. The socket never reports that it died.</p>", login: "avery-lane", commentID: 9, reactions: Reactions(["+1": 1])),
            TimelineItem(id: "x", kind: .mentioned, actor: "avery-lane", date: ago(3 * 3600), text: "#218 \(wake.title)", sha: wake.webURL.absoluteString, login: "avery-lane"),
        ]

        let paths: [(String, Bool)] = [
            ("Sources", true), ("Sources/Link", true), ("Sources/Link/Link.swift", false), ("Sources/Link/Clock.swift", false), ("Tests", true), ("Tests/LinkTests", true),
            ("Tests/LinkTests/WakeTests.swift", false), ("docs", true), ("docs/pairing.md", false), ("Package.swift", false), ("README.md", false), ("LICENSE", false),
        ]
        shelf.trees["tree|\(tide.id)|main"] = TreeIndex(paths.map { TreeItem(path: $0.0, isFolder: $0.1) })
        shelf.bodies["file|\(tide.id)|main|README.md"] = FileBody(path: "README.md", sha: "1", data: Data("# tidewater".utf8), html: """
        <h1>tidewater</h1><p>Keeps a fleet of small machines in sync over one socket.</p><h2>Install</h2><div class="highlight"><pre>brew install avery-lane/tap/tidewater</pre></div>
        <h2>Pair a device</h2><ol><li>Run <code>tidewater pair</code></li><li>Scan the code with the other machine</li></ol>
        <table><thead><tr><th>Platform</th><th>Since</th></tr></thead><tbody><tr><td>macOS 14</td><td>1.0</td></tr><tr><td>Linux</td><td>1.2</td></tr></tbody></table>
        """)
        shelf.bodies["file|\(tide.id)|main|Sources/Link/Link.swift"] = FileBody(path: "Sources/Link/Link.swift", sha: "2", data: Data(patch.components(separatedBy: "\n").dropFirst().filter { !$0.hasPrefix("-") }.map { String($0.dropFirst()) }.joined(separator: "\n").utf8))
        shelf.workflows["workflows|\(tide.id)"] = [Workflow(id: 1, name: "Build and test", path: ".github/workflows/ci.yml"), Workflow(id: 2, name: "Release", path: ".github/workflows/release.yml")]
        shelf.releases["releases|\(tide.id)"] = [
            PublishedRelease(id: 2, tag: "v1.3.0", name: "1.3: Pairing by QR code", text: "x", html: "<h3>New</h3><ul><li>Pair a device by scanning a code</li></ul><h3>Fixed</h3><ul><li>No more crash on machines without a GPU</li></ul>", author: "avery-lane", date: ago(98 * 3600), assets: [.init(id: 1, name: "tidewater-1.3.0.dmg", size: 18_400_000, downloads: 212), .init(id: 2, name: "SHA256SUMS", size: 98, downloads: 31)]),
            PublishedRelease(id: 1, tag: "v1.2.0", name: "1.2: Linux", text: "x", html: "<p>The agent now runs on Linux.</p>", author: "avery-lane", date: ago(40 * 86_400)),
        ]

        let log = """
        2026-12-25T06:00:00.1Z ##[group]Run actions/checkout@v7
        2026-12-25T06:00:00.2Z Syncing repository: avery-lane/kiln-cli
        2026-12-25T06:00:00.3Z ##[endgroup]
        2026-12-25T06:00:04.1Z ##[group]Run cargo test --workspace
        2026-12-25T06:00:04.2Z cargo test --workspace
        2026-12-25T06:00:04.3Z ##[endgroup]
        2026-12-25T06:01:10.0Z    Compiling kiln-pane v0.9.2
        2026-12-25T06:02:41.0Z running 48 tests
        2026-12-25T06:02:41.2Z test pane::resize_splits ... ok
        2026-12-25T06:02:41.4Z test pane::resize_splits_on_dpi_change ... FAILED
        2026-12-25T06:02:41.6Z pane.rs:214 assertion failed: cols == 120
        2026-12-25T06:02:41.7Z   left: 119, right: 120
        2026-12-25T06:02:41.8Z test result: FAILED. 47 passed; 1 failed
        2026-12-25T06:02:42.0Z ##[error]Process completed with exit code 101.
        """
        for run in store.runs[kiln.id] ?? [] { for job in store.jobs[run.id] ?? [] where !job.state.isLive { shelf.logs["log|\(job.id)"] = JobLog.parse(log) } }
    
        // #211 and main both changed the same lines.
        if let poll = store.openPulls[tide.id]?.first(where: { $0.number == 211 }) {
            store.details[poll.id]?.mergeable = false
            store.details[poll.id]?.mergeableState = "dirty"
            let before = "import Foundation\n\nfinal class Sync {\n    private let every: TimeInterval = 5\n    private var timer: Timer?\n\n    func start() {\n        timer = .scheduledTimer(withTimeInterval: every, repeats: true) { _ in self.ask() }\n    }\n\n    func stop() {\n        timer?.invalidate()\n    }\n\n    private func ask() {\n        link.send(.status)\n    }\n}\n"
            let ours = before.replacingOccurrences(of: "    private let every: TimeInterval = 5\n    private var timer: Timer?\n", with: "").replacingOccurrences(of: "        timer = .scheduledTimer(withTimeInterval: every, repeats: true) { _ in self.ask() }", with: "        link.onMessage = { [weak self] in self?.read($0) }").replacingOccurrences(of: "        timer?.invalidate()", with: "        link.onMessage = nil").replacingOccurrences(of: "link.send(.status)", with: "link.send(.status, to: device)\n        log.debug(\"asked \\(device.name)\")")
            let theirs = before.replacingOccurrences(of: "TimeInterval = 5", with: "TimeInterval = 15").replacingOccurrences(of: "{ _ in self.ask() }", with: "{ [weak self] _ in self?.ask() }").replacingOccurrences(of: "link.send(.status)", with: "link.send(.battery, retry: true)\n        log.info(\"asked \\(device.name)\")")
            let plan = MergePlan(branch: poll.branch, base: "main", branchSHA: poll.headSHA, baseSHA: "c0ffee1", branchTree: "", settled: [:], combined: ["Sources/Link/Link.swift", "README.md"], conflicts: [
                ConflictFile(path: "Sources/Link/Sync.swift", kind: .text(Merge.texts(ours: ours, before: before, theirs: theirs), mode: "100644")),
                ConflictFile(path: "docs/polling.md", kind: .deleted(byOurs: true, kept: TreeEntry(sha: "1"), text: "# Polling\n\nEvery device is asked for its status every 15 seconds.\n")),
            ])
            shelf.merges[poll.id] = MergeSession(plan)
        }
    }
}
