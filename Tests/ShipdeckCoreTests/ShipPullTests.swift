import XCTest
@testable import ShipdeckCore

/// Releases from a protected main branch.
final class ShipPullTests: XCTestCase {
    private let base = "/repos/me/demo"
    private let rule = #"[{"type":"deletion"},{"type":"pull_request","parameters":{"required_approving_review_count":0,"allowed_merge_methods":["merge","squash"]}}]"#

    private func plan() -> ShipPlan { ShipPlan(repoID: repo().id, version: Version("1.3.0")!, notes: "- New", date: "2026-12-29", product: Product(notesPath: "CHANGELOG.md"), head: "abc", startedAt: t0) }

    private func hub(rules: String? = nil) -> FakeGitHub {
        let hub = FakeGitHub()
        hub.on("GET", "\(base)/contents/CHANGELOG.md", .init(body: "## 1.2.0 - 2026-01-01\n- Old\n"))
        hub.on("GET", "\(base)/rules/branches/main", .init(body: rules ?? rule))
        hub.on("GET", "\(base)/git/commits/abc", .init(body: #"{"sha":"abc","tree":{"sha":"tree0"},"parents":[]}"#))
        hub.on("GET", "\(base)/git/ref/heads/main", .init(body: #"{"object":{"sha":"abc","type":"commit"}}"#))
        hub.on("POST", "\(base)/git/trees", .init(status: 201, body: #"{"sha":"tree1"}"#))
        hub.on("POST", "\(base)/git/commits", .init(status: 201, body: #"{"sha":"notes"}"#))
        hub.on("GET", "\(base)/pulls", .init(body: "[]"))
        hub.on("POST", "\(base)/pulls", .init(status: 201, body: #"{"number":5}"#))
        hub.on("GET", base, .init(body: #"{"allow_squash_merge":true,"allow_merge_commit":true}"#))
        hub.on("DELETE", "\(base)/git/refs/heads/ship/v1.3.0", .init(status: 204, body: ""))
        return hub
    }
    private func pull(_ state: String, merged: Bool = false, isOpen: Bool = true, head: String = "notes") -> FakeGitHub.Answer {
        .init(body: #"{"number":5,"state":"\#(isOpen ? "open" : "closed")","merged":\#(merged),"mergeable_state":"\#(state)","merge_commit_sha":"done","head":{"sha":"\#(head)"}}"#)
    }
    private func body(_ hub: FakeGitHub, _ method: String, _ end: String) throws -> JSON {
        let request = try XCTUnwrap(hub.requests.last { $0.httpMethod == method && $0.url!.path.hasSuffix(end) }, "\(method) \(end)")
        return try JSONDecoder().decode(JSON.self, from: try XCTUnwrap(request.httpBody))
    }

    func testNotesGoThroughAPullRequest() async throws {
        let hub = hub(), client = GitHubClient(token: "t", transport: hub)
        hub.on("POST", "\(base)/git/refs", .init(status: 201))
        for state in ["unknown", "blocked", "clean"] { hub.on("GET", "\(base)/pulls/5", pull(state)) }
        hub.on("GET", "\(base)/actions/runs", .init(body: #"{"workflow_runs":[]}"#))
        hub.on("PUT", "\(base)/pulls/5/merge", .init(body: #"{"sha":"done","merged":true}"#))
        hub.on("GET", "\(base)/git/commits/done", .init(body: #"{"sha":"done","tree":{"sha":"tree1"},"parents":[{"sha":"abc"}]}"#))

        var next = try await client.advance(plan(), repo())
        XCTAssertEqual(next.pull, 5)
        XCTAssertNil(next.commit)
        XCTAssertEqual(try body(hub, "POST", "/git/refs")["ref"], .string("refs/heads/ship/v1.3.0"))
        XCTAssertFalse(hub.requests.contains { $0.httpMethod == "PATCH" }, "nothing is pushed to main")
        XCTAssertEqual(next.state(of: .notes, run: nil, jobs: []), .running)

        // It survives a restart of the app.
        next = try JSONDecoder().decode(ShipPlan.self, from: try JSONEncoder().encode(next))
        next = try await client.advance(next, repo())
        XCTAssertNotNil(next.waits)
        next = try await client.advance(next, repo())
        XCTAssertEqual(next.waits, "Waits until GitHub allows the merge")
        next = try await client.advance(next, repo())
        XCTAssertEqual(next.commit, "done", "what ships is the commit on main, not the one in the pull request")
        XCTAssertNil(next.waits)
        let merge = try body(hub, "PUT", "/merge")
        XCTAssertEqual([merge["merge_method"], merge["sha"], merge["commit_title"]], [.string("squash"), .string("notes"), .string("Release 1.3.0 (#5)")])
    }

    /// Branch protection from before rulesets is invisible until it refuses.
    func testARefusedPushTakesTheSameWay() async throws {
        for (status, why) in [(422, "Repository rule violations found\\n\\nChanges must be made through a pull request.\\n\\n"), (403, "Protected branch update failed for refs/heads/main.")] {
            let hub = hub(rules: "[]")
            hub.on("PATCH", "\(base)/git/refs/heads/main", .init(status: status, body: #"{"message":"\#(why)"}"#))
            hub.on("POST", "\(base)/git/refs", .init(status: 201))
            let next = try await GitHubClient(token: "t", transport: hub).advance(plan(), repo())
            XCTAssertEqual(next.pull, 5, why)
        }
    }

    func testUsesTheBranchAndPullRequestOfAnEarlierTry() async throws {
        let old = FakeGitHub.Answer(body: #"[{"number":4}]"#)
        let again = FakeGitHub()
        for path in ["/contents/CHANGELOG.md", "/rules/branches/main", "/git/commits/abc"] { again.on("GET", base + path, .init(body: path.hasSuffix("md") ? "" : path.hasSuffix("main") ? rule : #"{"sha":"abc","tree":{"sha":"tree0"}}"#)) }
        again.on("POST", "\(base)/git/trees", .init(status: 201, body: #"{"sha":"tree1"}"#))
        again.on("POST", "\(base)/git/commits", .init(status: 201, body: #"{"sha":"notes"}"#))
        again.on("POST", "\(base)/git/refs", .init(status: 422, body: #"{"message":"Reference already exists"}"#))
        again.on("PATCH", "\(base)/git/refs/heads/ship/v1.3.0", .init())
        again.on("GET", "\(base)/pulls", old)
        let next = try await GitHubClient(token: "t", transport: again).advance(plan(), repo())
        XCTAssertEqual(next.pull, 4)
        XCTAssertEqual(try body(again, "PATCH", "/ship/v1.3.0")["force"], .bool(true))
        XCTAssertFalse(again.requests.contains { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("/pulls") })
    }

    private func follow(_ hub: FakeGitHub) async throws -> ShipPlan {
        var plan = plan()
        plan.pull = 5
        plan.pullHead = "notes"
        return try await GitHubClient(token: "t", transport: hub).advance(plan, repo())
    }
    private func refusal(_ hub: FakeGitHub) async -> String { do { _ = try await follow(hub); return "went on" } catch { return error.localizedDescription } }

    func testStopsWhenItIsNotWhatSomeoneSaidYesTo() async throws {
        // Something else reached main meanwhile.
        var hub = FakeGitHub()
        hub.on("GET", "\(base)/pulls/5", pull("clean"))
        hub.on("GET", "\(base)/git/ref/heads/main", .init(body: #"{"object":{"sha":"newer","type":"commit"}}"#))
        hub.on("GET", "\(base)/git/commits/newer", .init(body: #"{"sha":"newer","tree":{"sha":"x"},"parents":[]}"#))
        var why = await refusal(hub)
        XCTAssertTrue(why.contains("something new"), why)
        XCTAssertFalse(hub.requests.contains { $0.httpMethod == "PUT" })

        // Someone pushed to the pull request.
        hub = self.hub()
        hub.on("GET", "\(base)/pulls/5", pull("clean", head: "other"))
        why = await refusal(hub)
        XCTAssertTrue(why.contains("Someone changed #5"), why)

        // A commit slipped in right before the merge.
        hub = self.hub()
        hub.on("GET", "\(base)/pulls/5", pull("clean", merged: true, isOpen: false))
        hub.on("GET", "\(base)/git/commits/done", .init(body: #"{"sha":"done","tree":{"sha":"x"},"parents":[{"sha":"newer"}]}"#))
        why = await refusal(hub)
        XCTAssertTrue(why.contains("just before the notes"), why)

        // Closed by hand: it waits for Continue, and that opens a new one.
        hub = self.hub()
        hub.on("GET", "\(base)/pulls/5", pull("clean", isOpen: false))
        let closed = try await follow(hub)
        XCTAssertNil(closed.pull)
        XCTAssertTrue(closed.needsHelp(run: nil))
    }

    func testSaysWhatItWaitsFor() async throws {
        let hub = hub(rules: rule.replacingOccurrences(of: #"count":0"#, with: #"count":1"#))
        hub.on("GET", "\(base)/pulls/5", pull("blocked"))
        hub.on("GET", "\(base)/actions/runs", .init(body: #"{"workflow_runs":[]}"#))
        let next = try await follow(hub)
        XCTAssertTrue(next.waits?.contains("an approval") ?? false)

        let failed = self.hub()
        failed.on("GET", "\(base)/pulls/5", pull("blocked"))
        failed.on("GET", "\(base)/actions/runs", .init(body: #"{"workflow_runs":[{"id":70,"workflow_id":6,"run_attempt":1,"name":"CI","head_branch":"x","head_sha":"notes","event":"pull_request","status":"completed","conclusion":"failure","created_at":"2026-12-27T10:00:00Z","updated_at":"2026-12-27T10:00:00Z","run_started_at":"2026-12-27T10:00:00Z","html_url":"https://github.com/x","pull_requests":[]}]}"#))
        let why = await refusal(failed)
        XCTAssertTrue(why.contains("“CI” failed on #5"), why)
    }

    func testTheRulesOfMain() async throws {
        let hub = FakeGitHub(), client = GitHubClient(token: "t", transport: hub)
        var rules = try await client.mainRules(repo())
        XCTAssertEqual(rules, MainRules(), "no answer means no rule")
        hub.on("GET", "\(base)/rules/branches/main", .init(body: #"[{"type":"pull_request","parameters":{"required_approving_review_count":2,"allowed_merge_methods":["squash","rebase"]}},{"type":"pull_request","parameters":{"required_approving_review_count":1,"allowed_merge_methods":["merge","rebase"]}}]"#))
        rules = try await client.mainRules(repo())
        XCTAssertEqual(rules, MainRules(needsPull: true, approvals: 2, methods: ["rebase"]))

        var facts = ReleaseFacts()
        facts.main = rules
        func checks(_ product: Product) -> [ReleaseCheck] { ReleaseChecks.make(repo: repo(), product: product, version: Version("1.3.0")!, last: nil, notes: "- New", facts: facts, now: t0) }
        XCTAssertEqual(checks(Product(notesPath: "CHANGELOG.md")).first { $0.id == "approval" }?.state, .unsure)
        XCTAssertNil(checks(Product()).first { $0.id == "approval" }, "nothing is written, so nobody has to approve")
    }

    func testDroppingTidiesUp() async throws {
        let hub = hub()
        hub.on("PATCH", "\(base)/pulls/5", .init())
        var plan = plan()
        plan.pull = 5
        try await GitHubClient(token: "t", transport: hub).dropPull(plan, repo())
        XCTAssertEqual(try body(hub, "PATCH", "/pulls/5")["state"], .string("closed"))
        XCTAssertTrue(hub.requests.contains { $0.httpMethod == "DELETE" })

        // Merged meanwhile, and the branch is gone: there is nothing left to tidy, so the try can still be dropped.
        let gone = FakeGitHub()
        gone.on("PATCH", "\(base)/pulls/5", .init(status: 422, body: #"{"message":"Validation Failed"}"#))
        gone.on("DELETE", "\(base)/git/refs/heads/ship/v1.3.0", .init(status: 422, body: #"{"message":"Reference does not exist"}"#))
        try await GitHubClient(token: "t", transport: gone).dropPull(plan, repo())
    }
}
