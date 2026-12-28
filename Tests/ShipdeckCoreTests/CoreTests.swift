import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ShipdeckCore

/// Answers from a list instead of the network, and remembers what was asked.
final class FakeGitHub: Transport, @unchecked Sendable {
    struct Answer { var status = 200; var body = "{}"; var headers: [String: String] = [:] }
    private let lock = NSLock()
    private var answers: [String: [Answer]] = [:]
    private var log: [URLRequest] = []

    func on(_ method: String, _ path: String, _ answer: Answer) { lock.withLock { answers["\(method) \(path)", default: []].append(answer) } }
    var requests: [URLRequest] { lock.withLock { log } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path)"
        let answer: Answer = lock.withLock {
            log.append(request)
            guard var list = answers[key], !list.isEmpty else { return Answer(status: 404, body: #"{"message":"Not Found"}"#) }
            let first = list.count > 1 ? list.removeFirst() : list[0]
            answers[key] = list
            return first
        }
        return (Data(answer.body.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!)
    }
}

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

func repo(_ name: String = "demo", isPrivate: Bool = false, org: Bool = false, admin: Bool = true) -> Repo {
    Repo(accountID: "me@github.com", number: 1, owner: "me", name: name, ownerIsOrg: org, isPrivate: isPrivate, webURL: URL(string: "https://github.com/me/\(name)")!, canAdmin: admin)
}
func wf(_ n: Int, _ state: CheckState, from: TimeInterval, to: TimeInterval, sha: String = "abc", workflow: Int = 7, attempt: Int = 1) -> WorkflowRun {
    WorkflowRun(repoID: repo().id, number: n, workflowID: workflow, attempt: attempt, name: "CI", branch: "x", headSHA: sha, state: state, startedAt: at(from), updatedAt: at(to), webURL: repo().webURL)
}
func pull(_ n: Int, _ state: PullState = .open, sha: String = "abc", branch: String = "claude/x", created: TimeInterval = 0) -> PullRequest {
    PullRequest(repoID: repo().id, number: n, title: "T\(n)", state: state, authorLogin: "me", branch: branch, headSHA: sha, createdAt: at(created), updatedAt: at(created), closedAt: state.isOpen ? nil : at(created + 5), webURL: repo().webURL)
}

final class ClientTests: XCTestCase {
    func testSecondReadSendsETagAndReusesAnswer() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/user", .init(body: #"{"login":"me","name":"Me Myself"}"#, headers: ["ETag": "\"v1\""]))
        hub.on("GET", "/user", .init(status: 304, body: ""))
        let client = GitHubClient(token: "t", transport: hub)
        let first = try await client.get("/user", as: UserDTO.self)
        let second = try await client.get("/user", as: UserDTO.self)
        XCTAssertTrue(first.changed)
        XCTAssertFalse(second.changed)
        XCTAssertEqual(second.value.login, "me")
        XCTAssertEqual(hub.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"v1\"")
    }

    func testErrorsBecomeWordsYouCanActOn() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/a", .init(status: 401, body: #"{"message":"Bad credentials"}"#))
        hub.on("PUT", "/b", .init(status: 422, body: #"{"message":"Validation Failed","errors":["Head sha changed"]}"#))
        let client = GitHubClient(token: "t", transport: hub)
        await assertThrows(GitHubError.signedOut) { _ = try await client.get("/a", as: UserDTO.self) }
        await assertThrows(GitHubError.rejected("Validation Failed. Head sha changed")) { try await client.send("PUT", "/b") }
        await assertThrows(GitHubError.notFound) { _ = try await client.get("/missing", as: UserDTO.self) }
    }

    func testStopsAskingWhenLimited() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/a", .init(status: 429, body: "{}", headers: ["Retry-After": "120"]))
        let client = GitHubClient(token: "t", transport: hub)
        _ = try? await client.get("/a", as: UserDTO.self)
        _ = try? await client.get("/a", as: UserDTO.self)
        XCTAssertEqual(hub.requests.count, 1, "The second call must not reach GitHub while it asked us to wait")
    }

    func testMergeSendsTheCommitYouLookedAt() async throws {
        let hub = FakeGitHub()
        hub.on("PUT", "/repos/me/demo/pulls/4/merge", .init())
        try await GitHubClient(token: "t", transport: hub).merge(repo(), pull(4, sha: "feed"), method: .squash)
        let body = String(decoding: hub.requests[0].httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("feed") && body.contains("squash"))
    }

    func testGraphQLErrorsAreNotSilent() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/graphql", .init(body: #"{"errors":[{"message":"Auto merge is not allowed for this repository"}]}"#))
        let client = GitHubClient(token: "t", transport: hub)
        await assertThrows(GitHubError.rejected("Auto merge is not allowed for this repository")) { try await client.setAutoMerge(pull(1), on: true, method: .squash) }
    }

    func testEnterpriseAddresses() {
        let c = GitHubClient(host: "git.example.com", token: "t")
        XCTAssertEqual(c.apiBase, "https://git.example.com/api/v3")
        XCTAssertEqual(c.graphQLURL, "https://git.example.com/api/graphql")
    }

    private func assertThrows(_ expected: GitHubError, _ work: () async throws -> Void) async {
        do { try await work(); XCTFail("Expected \(expected)") } catch { XCTAssertEqual(error as? GitHubError, expected) }
    }
}

final class ModelTests: XCTestCase {
    func testStatusPairs() {
        XCTAssertEqual(CheckState(status: "completed", conclusion: "success"), .passed)
        XCTAssertEqual(CheckState(status: "completed", conclusion: "timed_out"), .failed)
        XCTAssertEqual(CheckState(status: "completed", conclusion: "skipped"), .skipped)
        XCTAssertEqual(CheckState(status: "in_progress", conclusion: nil), .running)
        XCTAssertEqual(CheckState(status: "queued", conclusion: nil), .waiting)
    }

    func testAgents() {
        XCTAssertEqual(pull(1, branch: "claude/fix").author, "Claude Code")
        XCTAssertEqual(pull(1, branch: "codex/fix").author, "Codex")
        XCTAssertEqual(pull(1, branch: "fix").author, "me")
        XCTAssertEqual(Agent.detect(login: "Copilot", branch: "feature")?.name, "Copilot")
    }

    func testDates() {
        XCTAssertNotNil(GitHubDate.parse("2026-12-25T06:00:00Z"))
        XCTAssertNotNil(GitHubDate.parse("2026-12-25T06:00:00.123Z"))
        XCTAssertNil(GitHubDate.parse("yesterday"))
    }

    func testConversationReadsOldestFirstWithGitHubsRendering() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/issues/2/timeline", .init(body: """
        [{"event":"committed","sha":"aaa111","message":"First\\n\\nMore","author":{"name":"x"},"committer":{"date":"2027-01-15T08:10:00Z"}},
         {"event":"commented","id":4,"body":"**hi**","user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2027-01-15T08:15:00Z","reactions":{"url":"x","total_count":2,"+1":2,"eyes":0}},
         {"event":"reviewed","id":5,"state":"approved","body":"","user":{"login":"me"},"submitted_at":"2027-01-15T08:20:00Z"},
         {"event":"labeled","id":6,"label":{"name":"bug"},"actor":{"login":"me"},"created_at":"2027-01-15T08:21:00Z"},
         {"event":"merged","id":7,"actor":{"login":"me"},"created_at":"2027-01-15T08:30:00Z"},
         {"event":"closed","id":8,"actor":{"login":"me"},"created_at":"2027-01-15T08:30:00Z"}]
        """))
        hub.on("GET", "/repos/me/demo/issues/2/comments", .init(body: #"[{"id":4,"body_html":"<p><strong>hi</strong></p>"}]"#))
        hub.on("GET", "/repos/me/demo/pulls/2/reviews", .init(body: #"[{"id":5,"state":"APPROVED","user":{"login":"me"},"body_html":""}]"#))
        let talk = try await GitHubClient(token: "t", transport: hub).conversation(repo(), 2, isPull: true, commitAuthor: "Claude Code")
        XCTAssertEqual(talk.items.map(\.kind), [.commit, .comment, .approved, .labeled, .merged])
        XCTAssertEqual(talk.items[0].text, "First")
        XCTAssertEqual(talk.items[0].actor, "Claude Code")
        XCTAssertEqual(talk.items[1].actor, "Codex")
        XCTAssertEqual(talk.items[1].html, "<p><strong>hi</strong></p>")
        XCTAssertEqual(talk.items[1].reactions?.counts, ["+1": 2])
        XCTAssertEqual(talk.items[3].text, "bug")
        XCTAssertEqual(talk.reviewers, [Reviewer(login: "me", state: .approved)])
    }

    func testLogExcerpt() {
        let log = """
        2026-12-25T06:00:00.1Z ##[group]Run cargo test
        2026-12-25T06:00:01.1Z test resize ... FAILED
        2026-12-25T06:00:01.2Z \u{1B}[31massertion failed\u{1B}[0m: cols == 120
        2026-12-25T06:00:02.1Z ##[error]Process completed with exit code 101.
        2026-12-25T06:00:03.1Z Cleaning up
        """
        XCTAssertEqual(LogExcerpt.make(from: log), "test resize ... FAILED\nassertion failed: cols == 120\nProcess completed with exit code 101.")
    }
}

final class DeckTests: XCTestCase {
    func testReportsOnlyWhatChanged() {
        let old = [wf(1, .running, from: 0, to: 0)], new = [wf(1, .failed, from: 0, to: 60), wf(2, .running, from: 50, to: 50)]
        let events = Changes.events(repo: repo(), oldPulls: [], newPulls: [pull(9)], oldRuns: old, newRuns: new, now: at(61))
        XCTAssertEqual(Set(events.map(\.kind)), [.pullOpened, .runFailed, .runStarted])
        XCTAssertEqual(events.first { $0.kind == .runFailed }?.pull, 9)
        let quiet = Changes.events(repo: repo(), oldPulls: [pull(9)], newPulls: [pull(9)], oldRuns: new, newRuns: new, now: at(62))
        XCTAssertTrue(quiet.isEmpty)
    }

    func testRerunIsNews() {
        let events = Changes.events(repo: repo(), oldPulls: [], newPulls: [], oldRuns: [wf(1, .failed, from: 0, to: 60)], newRuns: [wf(1, .running, from: 90, to: 90, attempt: 2)], now: at(91))
        XCTAssertEqual(events.map(\.kind), [.runStarted])
    }

    func testOldPullsAreNotAnnounced() {
        let events = Changes.events(repo: repo(), oldPulls: [], newPulls: [pull(9, created: -90_000)], oldRuns: [], newRuns: [], now: t0)
        XCTAssertTrue(events.isEmpty, "Reopening the app must not announce yesterday's work as new")
    }

    func testPaceFollowsHeatAndBudget() {
        XCTAssertEqual(Pace.heat(hasLiveRun: true, isSelected: false, lastActivity: nil, now: t0), .hot)
        XCTAssertEqual(Pace.heat(hasLiveRun: false, isSelected: false, lastActivity: at(-3 * 86_400), now: t0), .warm)
        XCTAssertEqual(Pace.heat(hasLiveRun: false, isSelected: false, lastActivity: at(-30 * 86_400), now: t0), .cold)
        let low = RateLimit(remaining: 100, limit: 5000, reset: at(100))
        XCTAssertGreaterThan(Pace.interval(.hot, windowVisible: true, rate: low), Pace.interval(.hot, windowVisible: true, rate: nil))
    }

    func testEstimateUsesTheMiddleOfPastRuns() {
        let past = [wf(1, .passed, from: 0, to: 100), wf(2, .passed, from: 0, to: 120), wf(3, .passed, from: 0, to: 900), wf(4, .failed, from: 0, to: 5)]
        XCTAssertEqual(Estimate.duration(of: wf(9, .running, from: 1000, to: 1000), in: past), 120)
        XCTAssertEqual(Estimate.remaining(wf(9, .running, from: 1000, to: 1000), in: past, now: at(1050)), 70)
    }

    func testReadiness() {
        XCTAssertEqual(Readiness.of(pull(1), detail: nil, checks: [.passed, .failed]), .failing(1, passed: 1))
        XCTAssertEqual(Readiness.of(pull(1), detail: nil, checks: [.failed, .running]), .running(left: 1))
        XCTAssertEqual(Readiness.of(pull(1), detail: nil, checks: [.passed, .skipped]), .ready(checks: 1))
        XCTAssertEqual(Readiness.of(pull(1, .draft), detail: nil, checks: []), .draft)
        let conflict = PullDetail(additions: 0, deletions: 0, changedFiles: 0, mergeable: false, mergeableState: "dirty", autoMerge: false)
        XCTAssertEqual(Readiness.of(pull(1), detail: conflict, checks: [.passed]), .conflicts)
    }

    func testLanesNeverOverlapAndStayPut() {
        let a = wf(1, .passed, from: 0, to: 100), b = wf(2, .running, from: 50, to: 50), c = wf(3, .passed, from: 130, to: 150)
        let first = Lanes.place([a, b, c], previous: [:], from: at(-10), now: at(200), rows: 3)
        let rows = Dictionary(uniqueKeysWithValues: first.map { ($0.run.number, $0.row) })
        XCTAssertNotEqual(rows[1], rows[2])
        XCTAssertEqual(first.count, 3)
        let kept = Lanes.place([b, c, wf(4, .running, from: 190, to: 190)], previous: Dictionary(uniqueKeysWithValues: first.map { ($0.run.id, $0.row) }), from: at(110), now: at(200), rows: 3)
        XCTAssertEqual(kept.first { $0.run.number == 2 }?.row, rows[2])
        XCTAssertEqual(kept.first { $0.run.number == 3 }?.row, rows[3])
    }

    func testClock() {
        XCTAssertEqual(Clock.length(214), "3m 34s")
        XCTAssertEqual(Clock.length(9), "9s")
        XCTAssertEqual(Clock.ago(at(-7300), now: t0), "2h")
    }
}

final class InsightTests: XCTestCase {
    func testFindsWhatIsMissing() {
        var f = RepoFacts()
        f.branchProtected = false
        f.tokenCanWrite = true
        f.pushProtection = false
        f.dependabotAlerts = false
        f.files = ["readme.md", "src/main.swift"]
        f.deletesMergedBranches = true
        f.deployKeys = [.init(id: 3, title: "old box", readOnly: false, lastUsed: at(-200 * 86_400)), .init(id: 4, title: "fresh", readOnly: false, lastUsed: at(-86_400))]
        let found = InsightRules.check(repo(), f, now: t0)
        XCTAssertEqual(Set(found.map(\.rule)), ["branch", "token", "secrets", "dependabot", "policy", "license", "deploy-key-3"])
        XCTAssertEqual(found.first?.severity, .urgent)
        XCTAssertTrue(found.first { $0.rule == "deploy-key-3" }?.fix?.isDestructive ?? false)
        for i in found { XCTAssertTrue(i.fix != nil || !i.steps.isEmpty, "\(i.rule) leaves the person with nothing to do") }
    }

    func testStaysSilentWhenGitHubWouldNotSay() {
        XCTAssertTrue(InsightRules.check(repo(), RepoFacts(), now: t0).isEmpty)
        var f = RepoFacts()
        f.branchProtected = false
        XCTAssertTrue(InsightRules.check(repo(admin: false), f, now: t0).isEmpty)
    }

    func testFreePlanGetsStepsNotAButtonThatFails() {
        var f = RepoFacts()
        f.branchProtected = false
        f.rulesNeedPaidPlan = true
        let i = InsightRules.check(repo(isPrivate: true), f, now: t0).first
        XCTAssertNil(i?.fix)
        XCTAssertFalse(i?.steps.isEmpty ?? true)
    }

    func testWorkflowReadingAndPinning() {
        let yaml = """
        jobs:
          a:
            steps:
              - uses: actions/checkout@v5
              - name: Rust
                uses: "dtolnay/rust-toolchain@stable" # toolchain
              - uses: ./local
              - uses: docker://alpine:3
              - uses: softprops/action-gh-release@0123456789012345678901234567890123456789 # v2
        """
        let uses = WorkflowFile.actions(in: yaml, file: "ci.yml")
        XCTAssertEqual(uses.map(\.action), ["actions/checkout", "dtolnay/rust-toolchain", "softprops/action-gh-release"])
        XCTAssertFalse(WorkflowFile.statesPermissions(yaml))

        var f = RepoFacts()
        f.actions = uses
        let i = InsightRules.check(repo(), f, now: t0).first { $0.rule == "pins" }
        XCTAssertEqual(i?.changes.map(\.what), ["dtolnay/rust-toolchain"], "GitHub's own actions and pinned ones are fine")

        let sha = String(repeating: "a", count: 40)
        let pinned = WorkflowFile.pin(yaml, commits: ["dtolnay/rust-toolchain@stable": sha])
        XCTAssertTrue(pinned.contains("uses: \"dtolnay/rust-toolchain@\(sha)\" # stable"))
        XCTAssertTrue(pinned.contains("- uses: actions/checkout@v5"))
        XCTAssertEqual(pinned.components(separatedBy: "\n").count, yaml.components(separatedBy: "\n").count)
    }

    func testFactsSurviveMissingPermission() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo", .init(body: #"{"delete_branch_on_merge":false,"security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"disabled"}}}"#))
        hub.on("GET", "/repos/me/demo/branches/main", .init(body: #"{"protected":false}"#))
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(status: 403, body: #"{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature."}"#))
        hub.on("GET", "/repos/me/demo/keys", .init(status: 403, body: #"{"message":"Resource not accessible"}"#))
        let f = try await GitHubClient(token: "t", transport: hub).facts(repo(isPrivate: true))
        XCTAssertEqual(f.branchProtected, false)
        XCTAssertTrue(f.rulesNeedPaidPlan)
        XCTAssertNil(f.deployKeys)
        XCTAssertEqual(f.secretScanning, true)
        XCTAssertEqual(f.pushProtection, false)
        XCTAssertEqual(f.deletesMergedBranches, false)
        XCTAssertEqual(f.dependabotAlerts, false)
    }

    func testFailedFixLeavesNoBranchBehind() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/git/ref/heads/main", .init(body: #"{"object":{"sha":"1234567890"}}"#))
        hub.on("POST", "/repos/me/demo/git/refs", .init(status: 201))
        hub.on("PUT", "/repos/me/demo/contents/SECURITY.md", .init(status: 422, body: #"{"message":"No"}"#))
        hub.on("DELETE", "/repos/me/demo/git/refs/heads/shipdeck/security-policy-1234567", .init(status: 204, body: ""))
        do {
            try await GitHubClient(token: "t", transport: hub).apply(.addSecurityPolicy, to: repo())
            XCTFail("Should have failed")
        } catch { XCTAssertEqual(error as? GitHubError, .rejected("No")) }
        XCTAssertEqual(hub.requests.last?.httpMethod, "DELETE")
    }
}

final class MissingFilesTests: XCTestCase {
    private func hub() -> FakeGitHub {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/git/ref/heads/main", .init(body: #"{"object":{"sha":"1234567890"}}"#))
        hub.on("POST", "/repos/me/demo/git/refs", .init(status: 201))
        hub.on("PUT", "/repos/me/demo/contents/LICENSE", .init(status: 201))
        hub.on("PUT", "/repos/me/demo/contents/SECURITY.md", .init(status: 201))
        hub.on("POST", "/repos/me/demo/pulls", .init(status: 201, body: #"{"html_url":"https://github.com/me/demo/pull/7"}"#))
        return hub
    }

    private func sent(_ hub: FakeGitHub, _ path: String) throws -> [String: Any] {
        let request = try XCTUnwrap(hub.requests.last { $0.url!.path == path && $0.httpMethod != "GET" })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testLicenseCarriesYearAndName() async throws {
        let hub = hub(), client = GitHubClient(token: "t", transport: hub)
        let mit = License(key: "mit", name: "MIT License", body: "MIT License\n\nCopyright (c) [year] [fullname]")
        let url = try await client.addLicense(mit, to: repo(), year: "2026", holder: "Zoë Ray")
        XCTAssertEqual(url?.absoluteString, "https://github.com/me/demo/pull/7")
        let file = try sent(hub, "/repos/me/demo/contents/LICENSE")
        XCTAssertEqual(String(decoding: Data(base64Encoded: file["content"] as! String)!, as: UTF8.self), "MIT License\n\nCopyright (c) 2026 Zoë Ray\n")
        XCTAssertEqual(file["branch"] as? String, "shipdeck/license-1234567")
        XCTAssertEqual(try sent(hub, "/repos/me/demo/pulls")["title"] as? String, "Add the MIT License")
    }

    func testPolicyTurnsOnReportsAndSurvivesARefusal() async throws {
        for (status, words) in [(204, "is on"), (403, "Turn on private")] {
            let hub = hub(), client = GitHubClient(token: "t", transport: hub)
            hub.on("PUT", "/repos/me/demo/private-vulnerability-reporting", .init(status: status, body: status == 204 ? "" : #"{"message":"No"}"#))
            _ = try await client.addPolicy(to: repo(), text: "Mine\n", turnOnReports: true)
            XCTAssertTrue((try sent(hub, "/repos/me/demo/pulls")["body"] as! String).contains(words))
        }
        let hub = hub(), client = GitHubClient(token: "t", transport: hub)
        _ = try await client.addPolicy(to: repo(), text: "Mine\n", turnOnReports: false)
        XCTAssertFalse(hub.requests.contains { $0.url!.path.hasSuffix("private-vulnerability-reporting") })
    }

    func testASecondTryFindsThePullRequest() async throws {
        let hub = FakeGitHub(), client = GitHubClient(token: "t", transport: hub)
        hub.on("GET", "/repos/me/demo/git/ref/heads/main", .init(body: #"{"object":{"sha":"1234567890"}}"#))
        hub.on("POST", "/repos/me/demo/git/refs", .init(status: 422, body: #"{"message":"Reference already exists"}"#))
        hub.on("GET", "/repos/me/demo/pulls", .init(body: #"[{"html_url":"https://github.com/me/demo/pull/3"}]"#))
        let url = try await client.addPolicy(to: repo(), text: "Mine\n", turnOnReports: false)
        XCTAssertEqual(url?.absoluteString, "https://github.com/me/demo/pull/3")
        XCTAssertFalse(hub.requests.contains { $0.httpMethod == "DELETE" })
    }

    func testOneRefusalIsNotSignedOut() async throws {
        let hub = FakeGitHub(), client = GitHubClient(token: "t", transport: hub)
        hub.on("GET", "/repos/me/demo", .init(status: 401, body: #"{"message":"Requires authentication"}"#))
        hub.on("GET", "/user", .init(body: #"{"login":"me"}"#))
        do { _ = try await client.text("/repos/me/demo"); XCTFail("Should have failed") } catch GitHubError.rejected {}
        hub.on("GET", "/user", .init(status: 401))
        _ = try? await client.text("/repos/me/demo")
        do { _ = try await client.text("/repos/me/demo"); XCTFail("Should have failed") } catch GitHubError.signedOut {}
    }
}

final class DeviceFlowTests: XCTestCase {
    func testWaitsUntilApproved() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/login/device/code", .init(body: #"{"device_code":"d","user_code":"WDJB-MJHT","verification_uri":"https://github.com/login/device","expires_in":900,"interval":0}"#))
        hub.on("POST", "/login/oauth/access_token", .init(body: #"{"error":"authorization_pending"}"#))
        hub.on("POST", "/login/oauth/access_token", .init(body: #"{"access_token":"gho_x"}"#))
        let flow = DeviceFlow(clientID: "id", transport: hub)
        let code = try await flow.start()
        XCTAssertEqual(code.userCode, "WDJB-MJHT")
        let token = try await flow.wait(for: code)
        XCTAssertEqual(token, "gho_x")
    }

    func testAnOutageDoesNotEndTheSignIn() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/login/oauth/access_token", .init(status: 502, body: "<html>Unicorn!</html>"))
        hub.on("POST", "/login/oauth/access_token", .init(body: "<html>"))
        hub.on("POST", "/login/oauth/access_token", .init(body: #"{"error":"slow_down","interval":0}"#))
        hub.on("POST", "/login/oauth/access_token", .init(body: #"{"access_token":"gho_x"}"#))
        let code = DeviceFlow.Code(userCode: "", verificationURL: URL(string: "https://github.com")!, deviceCode: "d", interval: 0, expiresAt: .distantFuture)
        let token = try await DeviceFlow(clientID: "id", transport: hub).wait(for: code)
        XCTAssertEqual(token, "gho_x")
    }

    func testSaysWhyThereIsNoCode() async throws {
        for (answer, why) in [(FakeGitHub.Answer(body: #"{"error":"device_flow_disabled"}"#), DeviceFlow.Failure.notSetUp), (.init(status: 404, body: #"{"error":"Not Found"}"#), .notSetUp), (.init(status: 503, body: "busy"), .busy)] {
            let hub = FakeGitHub()
            hub.on("POST", "/login/device/code", answer)
            do { _ = try await DeviceFlow(clientID: "id", transport: hub).start(); XCTFail("Should have failed") } catch { XCTAssertEqual(error as? DeviceFlow.Failure, why) }
        }
    }

    func testDenied() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/login/oauth/access_token", .init(body: #"{"error":"access_denied"}"#))
        let code = DeviceFlow.Code(userCode: "", verificationURL: URL(string: "https://github.com")!, deviceCode: "d", interval: 0, expiresAt: .distantFuture)
        do { _ = try await DeviceFlow(clientID: "id", transport: hub).wait(for: code); XCTFail("Should have failed") } catch { XCTAssertEqual(error as? DeviceFlow.Failure, .denied) }
    }
}

final class ReleaseNotesTests: XCTestCase {
    private let log = """
    # What's new
    Notes for whoever edits this file.

    ## 1.10.0 - Unreleased
    Coming.

    ## 1.9.0 - 2027-02-01

    Two things
    got better.

    ### New
    - **Tabs.** Open two repositories
      side by side.
    - Second
    ### Fixed
    - A crash

    ## 1.0.0 - 2027-01-01
    First.
    """

    func testReadsVersionsGroupsAndLongPoints() {
        let all = ReleaseNotes.parse(log)
        XCTAssertEqual(all.map(\.version), ["1.10.0", "1.9.0", "1.0.0"])
        XCTAssertNil(all[0].date)
        XCTAssertEqual(all[1].date, "2027-02-01")
        XCTAssertEqual(all[1].summary, "Two things got better.")
        XCTAssertEqual(all[1].groups.map(\.title), ["New", "Fixed"])
        XCTAssertEqual(all[1].groups[0].points, ["**Tabs.** Open two repositories side by side.", "Second"])
    }

    func testShowsEveryVersionThatWasSkipped() {
        let all = ReleaseNotes.parse(log)
        XCTAssertEqual(ReleaseNotes.between("1.0.0", and: "1.10.0", in: all).map(\.version), ["1.10.0", "1.9.0"])
        XCTAssertEqual(ReleaseNotes.between("1.0.0", and: "1.9.0", in: all).map(\.version), ["1.9.0"])
        XCTAssertTrue(ReleaseNotes.between("1.10.0", and: "1.10.0", in: all).isEmpty)
        // From the last beta to the full version: there is something to celebrate. From beta to beta there is not.
        XCTAssertEqual(ReleaseNotes.between("1.10.0-beta.2", and: "1.10.0", in: all).map(\.version), ["1.10.0"])
        XCTAssertTrue(ReleaseNotes.finishes("1.10.0", "1.10.0-beta.2"))
        XCTAssertFalse(ReleaseNotes.finishes("1.10.0-beta.3", "1.10.0-beta.2"))
        XCTAssertFalse(ReleaseNotes.finishes("1.1.0", "1.10.0-beta.2"))
    }

    func testComparesByNumber() {
        XCTAssertTrue(ReleaseNotes.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertFalse(ReleaseNotes.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(ReleaseNotes.isNewer("1.0.0-rc1", than: "1.0.0"))
    }

    /// The real file has to stay readable for the app.
    func testTheRealChangeLogReads() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("CHANGELOG.md")
        let all = ReleaseNotes.parse(try String(contentsOf: file, encoding: .utf8))
        XCTAssertFalse(all.isEmpty)
        for release in all {
            XCTAssertFalse(release.summary.isEmpty, release.version)
            XCTAssertTrue(release.groups.allSatisfy { ["New", "Improved", "Fixed"].contains($0.title) }, release.version)
        }
    }
}

final class MarkdownTests: XCTestCase {
    /// Written by Codex on a real pull request.
    func testReadsAReviewBotsComment() {
        let blocks = Markdown.parse("""
        <!-- codex-pull-request-review-summary -->
        <!-- codex-review-state:v1 {"code_review":{"status":"failed"}} -->

        <details>
        <summary><strong>Codex Review Summary</strong>: ❌ Failed</summary>

        This comment shows the latest activity.

        | Review | Status | Commit |
        | --- | --- | --- |
        | 📝 **Code Review** | ❌ **Failed** <relative-time datetime="2026-12-08T20:28:30.272593Z">2026-12-08T20:28:30.272593Z</relative-time><br/>Comment `@codex review` to try again. | `cb657fd` |

        <details> <summary>ℹ️ About Codex in GitHub</summary>
        <br/>

        [Settings](https://example.com/settings)
        </details>
        </details>
        """)
        XCTAssertEqual(blocks.count, 1)
        guard case .details(let summary, let inside)? = blocks.first else { return XCTFail("\(blocks)") }
        XCTAssertEqual(summary, "**Codex Review Summary**: ❌ Failed")
        XCTAssertEqual(inside.count, 3)
        guard inside.count == 3, case .table(let header, let rows) = inside[1], case .details(let about, let rest) = inside[2] else { return XCTFail("\(inside)") }
        XCTAssertEqual(header, ["Review", "Status", "Commit"])
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0][1].plain.hasPrefix("❌ **Failed** "), rows[0][1].plain)
        XCTAssertTrue(rows[0][1].plain.contains("Dec 2026"), rows[0][1].plain)
        XCTAssertTrue(rows[0][1].plain.hasSuffix("\nComment `@codex review` to try again."), rows[0][1].plain)
        XCTAssertEqual(about, "ℹ️ About Codex in GitHub")
        XCTAssertEqual(rest, [.paragraph("[Settings](https://example.com/settings)")])
    }

    func testListsTasksAndCode() {
        let blocks = Markdown.parse("## Title ##\nText\nmore\n- one\n  - two\n  goes on\n\n- [x] done\n\n1. first\n```swift\n<!-- stays --> <b>\n```\n---\n> [!NOTE]\n> Careful")
        XCTAssertEqual(blocks, [
            .heading(2, "Title"),
            .paragraph("Text\nmore"),
            .list([
                .init(marker: .bullet, depth: 0, text: "one"), .init(marker: .bullet, depth: 1, text: "two\ngoes on"),
                .init(marker: .task(done: true), depth: 0, text: "done"), .init(marker: .number(1), depth: 0, text: "first"),
            ]),
            .code(.spans([Span("<!-- stays --> <b>")])),
            .rule,
            .quote([.paragraph("**Note**"), .paragraph("Careful")]),
        ])
    }

    func testInlineHTMLAndLinks() {
        XCTAssertEqual(Markdown.inline("Use Array<Int>, not `<b>x</b>`"), "Use Array<Int>, not `<b>x</b>`")
        XCTAssertEqual(Markdown.inline("<b>Bold</b> and <code>code</code>"), "**Bold** and `code`")
        XCTAssertEqual(Markdown.inline("See https://example.com/a_b?x=1."), "See <https://example.com/a_b?x=1>.")
        XCTAssertEqual(Markdown.inline("[docs](https://example.com)"), "[docs](https://example.com)")
        XCTAssertEqual(Markdown.inline("![shot](https://example.com/a.png)"), "[shot](https://example.com/a.png)")
        XCTAssertEqual(Markdown.inline("<a href=\"https://example.com\"><img alt=\"Badge\" src=\"https://example.com/b.svg\"></a>"), "[Badge](https://example.com)")
    }

    func testBrokenInputStillEnds() {
        for text in ["<details>", "</details>", "```\nopen", "|a|b|\n|-|-|", "<summary>x</summary>", "- ", ">", "`", "<!-- open"] { _ = Markdown.parse(text) }
        XCTAssertEqual(Markdown.parse("| a | b \\| c |\n|---|---|\n| 1 |"), [.table(header: ["a", "b | c"], rows: [["1", ""]])])
    }

    func testBotsGetTheirName() {
        XCTAssertEqual(Agent.detect(login: "chatgpt-codex-connector[bot]", branch: "")?.name, "Codex")
    }
}

final class HTMLReaderTests: XCTestCase {
    /// The comment Cloudflare leaves on pull requests: a hidden definition and a table written as HTML.
    func testReadsCloudflaresComment() {
        let blocks = Markdown.parse("""
        [cloudflare-bot-data]: #eyJ2ZXJzaW9uIjoy
        ## Deploying with Cloudflare

        Cloudflare builds and deploys previews for this pull request. [Learn more](https://developers.cloudflare.com).

        <table>
        <tr><th>Worker</th><th>Status</th><th>Commit</th></tr>
        <tr>
        <td><a href="https://dash.cloudflare.com/x">pier-web</a></td>
        <td>✅ Deployed<br><a href="https://preview.example.com">Preview</a></td>
        <td><code>8866778</code></td>
        </tr>
        </table>
        """)
        XCTAssertEqual(blocks.count, 3, "\(blocks)")
        guard blocks.count == 3, case .table(let header, let rows) = blocks[2] else { return XCTFail("\(blocks)") }
        XCTAssertEqual(header.map(\.plain), ["Worker", "Status", "Commit"])
        XCTAssertEqual(rows.map { $0.map(\.plain) }, [["pier-web", "✅ Deployed\nPreview", "8866778"]])
        XCTAssertEqual(rows[0][0], .spans([Span("pier-web", link: URL(string: "https://dash.cloudflare.com/x"))]))
        XCTAssertEqual(rows[0][2], .spans([Span("8866778", code: true)]))
    }

    func testReadsGitHubsOwnRendering() {
        let blocks = HTMLReader.parse("""
        <div class="markdown-heading" dir="auto"><h2 class="heading-element" dir="auto">Fix &amp; test</h2><a class="anchor" href="#x"><svg><path d="m0"></path></svg></a></div>
        <p dir="auto">Thanks <a class="user-mention notranslate" href="https://github.com/avery">@avery</a>, see
        <a class="issue-link" href="https://github.com/a/b/issues/12">#12</a>.</p>
        <ul class="contains-task-list">
        <li class="task-list-item"><input type="checkbox" class="task-list-item-checkbox" checked=""> One</li>
        <li class="task-list-item"><input type="checkbox"> Two
        <ul dir="auto"><li>deeper</li></ul>
        </li>
        </ul>
        <div class="highlight highlight-source-rust"><pre class="notranslate"><span class="pl-k">let</span> a <span class="pl-c1">=</span> 1;
        </pre></div>
        <markdown-accessiblity-table><table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td></tr></tbody></table></markdown-accessiblity-table>
        <p><a href="https://ci.example.com"><img src="https://camo.githubusercontent.com/x" alt="Build" width="90"></a></p>
        """)
        XCTAssertEqual(blocks, [
            .heading(2, .spans([Span("Fix & test")])),
            .paragraph(.spans([Span("Thanks "), Span("@avery", bold: true), Span(", see "), Span("#12", link: URL(string: "https://github.com/a/b/issues/12")), Span(".")])),
            .list([
                .init(marker: .task(done: true), depth: 0, text: .spans([Span("One")])),
                .init(marker: .task(done: false), depth: 0, text: .spans([Span("Two")])),
                .init(marker: .bullet, depth: 1, text: .spans([Span("deeper")])),
            ]),
            .code(.spans([Span("let", tone: .keyword), Span(" a "), Span("=", tone: .constant), Span(" 1;")])),
            .table(header: [.spans([Span("A")]), .spans([Span("B")])], rows: [[.spans([Span("1")]), .spans([])]]),
            .pictures([WebPicture(url: URL(string: "https://camo.githubusercontent.com/x")!, words: "Build", link: URL(string: "https://ci.example.com"), width: 90)]),
        ])
    }

    func testFoldedPartsAndDamage() {
        guard case .details(let summary, let inside)? = HTMLReader.parse("<details><summary><h3>More</h3></summary><p>a<br>b</p></details>").first else { return XCTFail() }
        XCTAssertEqual(summary.plain, "More")
        XCTAssertEqual(inside, [.paragraph(.spans([Span("a\nb")]))])
        for text in ["<", "<p", "a < b", "</p>", "<a href=\"x", "<table></table>", "<li>x", "&#x110000;", "&amp"] { _ = HTMLReader.parse(text) }
        XCTAssertEqual(HTMLReader.parse("<a href=\"javascript:x()\">no</a>"), [.paragraph(.spans([Span("no")]))])
    }
}

final class CodeTests: XCTestCase {
    func testDiffNumbersBothSides() {
        let lines = Diff.parse("@@ -3,3 +3,4 @@ func a()\n same\n-old\n+new\n+more\n tail\n\\ No newline at end of file")
        XCTAssertEqual(lines.map(\.kind), [.hunk, .same, .removed, .added, .added, .same, .note])
        XCTAssertEqual(lines.map(\.old), [nil, 3, 4, nil, nil, 5, nil])
        XCTAssertEqual(lines.map(\.new), [nil, 3, nil, 4, 5, 6, nil])
        XCTAssertEqual(lines[3].text, "new")
    }

    func testLogFoldsGroupsAndKeepsErrorsVisible() {
        let log = JobLog.parse("2026-12-25T06:00:00.1Z ##[group]Run tests\r\n2026-12-25T06:00:00.2Z a\n2026-12-25T06:00:00.3Z ##[error]Bad\n2026-12-25T06:00:00.4Z ##[endgroup]\n2026-12-25T06:00:00.5Z \u{1B}[31mdone\u{1B}[0m\n")
        XCTAssertEqual(log.map(\.kind), [.group, .plain, .error, .plain])
        XCTAssertEqual(log.map(\.text), ["Run tests", "a", "Bad", "done"])
        XCTAssertEqual(log.map(\.group), [nil, 0, nil, nil])
    }

    func testSyntaxNeverLosesText() {
        for (line, path) in [("let a = \"x // y\" // note", "a.swift"), ("# it's", "a.py"), ("don't stop", "a.js"), ("key: 'v' # c", "a.yml"), ("plain", "a.txt"), ("\"open", "a.ts"), ("a /* b */ c", "a.c")] {
            XCTAssertEqual(Syntax.spans(line, path: path).map(\.text).joined(), line)
        }
        XCTAssertEqual(Syntax.spans("let a = 1", path: "a.swift").first, Span("let", tone: .keyword))
        XCTAssertEqual(Syntax.spans("a = \"x // y\"", path: "a.swift").last?.tone, .string)
    }

    func testGitHubAddressesLeadIntoTheApp() {
        func place(_ s: String) -> GitHubPlace? { GitHubPlace(URL(string: s)!, hosts: ["github.com"]) }
        XCTAssertEqual(place("https://github.com/a/b/pull/12"), .number("a/b", 12))
        XCTAssertEqual(place("https://github.com/a/b/pull/12/files#x"), .number("a/b", 12))
        XCTAssertEqual(place("https://github.com/a/b/commit/abc"), .commit("a/b", "abc"))
        XCTAssertEqual(place("https://github.com/a/b/actions/runs/7/job/8"), .run("a/b", 7))
        XCTAssertEqual(place("https://github.com/a/b/blob/main/src/x.rs"), .file("a/b", "src/x.rs"))
        XCTAssertNil(place("https://example.com/a/b"))
        XCTAssertNil(place("https://github.com/avery"))
    }

    func testThreadsComeFromGraphQL() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/graphql", .init(body: """
        {"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"id":"T","path":"a.rs","line":null,"originalLine":9,"diffSide":"RIGHT","isResolved":true,"isOutdated":true,
        "comments":{"nodes":[{"databaseId":3,"body":"x","bodyHTML":"<p>x</p>","createdAt":"2027-01-15T08:10:00Z","author":{"login":"chatgpt-codex-connector","__typename":"Bot"},"diffHunk":"@@","pullRequestReview":{"databaseId":5}}]}}]}}}}}
        """))
        let threads = try await GitHubClient(token: "t", transport: hub).threads(repo(), pull: 2)
        XCTAssertEqual(threads.first?.line, 9)
        XCTAssertEqual(threads.first?.reviewID, 5)
        XCTAssertEqual(threads.first?.comments.first?.author, "Codex")
    }
}
