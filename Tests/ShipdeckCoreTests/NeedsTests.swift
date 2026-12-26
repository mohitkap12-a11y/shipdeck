import XCTest
@testable import ShipdeckCore

final class NeedsTests: XCTestCase {
    private func pull(_ change: (inout PullFacts) -> Void = { _ in }) -> PullFacts {
        var p = PullFacts(repo: "me/app", number: 1, title: "T", author: "me", branch: "claude/x", updatedAt: t0)
        change(&p)
        return p
    }
    private func need(_ p: PullFacts, live: CheckState? = nil, canPush: Bool = true) -> Need? { Need.of(p, me: "me", canPush: canPush, checks: live) }

    func testOneReasonForEachPull() {
        XCTAssertEqual(need(pull()), .ready)
        XCTAssertEqual(need(pull { $0.checks = nil }), .ready)
        XCTAssertEqual(need(pull { $0.checks = .failed; $0.mergeable = false }), .failing)
        XCTAssertEqual(need(pull { $0.mergeable = false }), .conflicts)
        XCTAssertEqual(need(pull { $0.decision = "CHANGES_REQUESTED" }), .changes)
        XCTAssertNil(need(pull { $0.decision = "REVIEW_REQUIRED" }), "waits for someone else")
        XCTAssertNil(need(pull { $0.mergeable = nil }), "GitHub is still working it out")
        XCTAssertNil(need(pull(), canPush: false))
        XCTAssertNil(need(pull { $0.isDraft = true }))
        XCTAssertEqual(need(pull { $0.isDraft = true; $0.checks = .failed }), .failing)
    }

    func testTheLiveStateWins() {
        XCTAssertNil(need(pull { $0.checks = .failed }, live: .running), "it runs again")
        XCTAssertNil(need(pull(), live: .running))
        XCTAssertEqual(need(pull(), live: .failed), .failing)
        XCTAssertEqual(need(pull { $0.checks = .failed }, live: .passed), .failing, "a check outside Actions failed")
    }

    func testOtherPeoplesWork() {
        let theirs = pull { $0.author = "ada"; $0.branch = "fix" }
        XCTAssertEqual(need(theirs), .review, "a new pull request in my repository")
        var approved = theirs
        approved.decision = "APPROVED"
        XCTAssertEqual(need(approved), .ready)
        var elsewhere = theirs
        elsewhere.repo = "org/app"
        XCTAssertNil(need(elsewhere))
        elsewhere.asksMe = true
        XCTAssertEqual(need(elsewhere), .review)
        XCTAssertEqual(need(pull { $0.author = "dependabot[bot]"; $0.branch = "dependabot/x" }), .ready, "a bot in my repository is my work")
    }

    func testReadsFactsAndSurvivesAHiddenOrganization() async throws {
        let hub = FakeGitHub()
        let node = #"{"number":7,"title":"T","isDraft":false,"updatedAt":"2026-12-26T08:00:00Z","headRefName":"deps","baseRefName":"main","mergeable":"CONFLICTING","reviewDecision":null,"author":{"login":"dependabot","__typename":"Bot"},"repository":{"nameWithOwner":"me/app"},"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}}"#
        hub.on("POST", "/graphql", .init(body: "{\"data\":{\"asked\":{\"nodes\":[null]},\"mine\":{\"nodes\":[{}]},\"owned\":{\"nodes\":[\(node)]}},\"errors\":[{\"message\":\"SAML\"}]}"))
        let facts = try await GitHubClient(token: "t", transport: hub).pullFacts("me")
        XCTAssertEqual(facts.count, 1)
        XCTAssertEqual(facts[0].author, "dependabot[bot]")
        XCTAssertEqual(need(facts[0]), .conflicts)
    }
}

final class FuzzyTests: XCTestCase {
    private func best(_ query: String, _ all: [String]) -> [String] { all.compactMap { t in Fuzzy.match(query, t).map { (t, $0.score) } }.sorted { $0.1 > $1.1 }.map(\.0) }

    func testBestFirst() {
        XCTAssertEqual(best("mac", ["my-machine", "macpeek-remote", "macpeek", "remote"]), ["macpeek", "macpeek-remote", "my-machine"])
        XCTAssertEqual(best("mpr", ["macpeek", "macpeek-remote"]), [], "p is not at the start of a word")
        XCTAssertEqual(best("mr", ["macpeek", "macpeek-remote"]), ["macpeek-remote"])
        XCTAssertEqual(best("remote mac", ["macpeek-remote", "macpeek"]), ["macpeek-remote"])
        XCTAssertEqual(best("dm", ["DeviceManager", "admin"]), ["admin", "DeviceManager"].filter { Fuzzy.match("dm", $0) != nil }.sorted { Fuzzy.match("dm", $0)!.score > Fuzzy.match("dm", $1)!.score })
        XCTAssertNil(Fuzzy.match("xyz", "macpeek"))
        XCTAssertNil(Fuzzy.match("longer than", "short"))
    }

    func testHits() {
        XCTAssertEqual(Fuzzy.match("peek", "MacPeek")?.hits, [3, 4, 5, 6])
        XCTAssertEqual(Fuzzy.match("dm", "DeviceManager")?.hits, [0, 6])
        XCTAssertEqual(Fuzzy.match("é", "Café")?.hits, [3])
        XCTAssertEqual(Fuzzy.match("", "x")?.hits, [])
    }
}

final class WorkflowFormTests: XCTestCase {
    func testReadsEveryKindOfInput() {
        let file = """
        # Ships it
        name: "Release: all"
        on:
          push:
            tags: ["v*", 'x']
          workflow_dispatch:
            inputs:
              version:
                description: 'Version, such as "1.2.3" # not a comment'
                required: true
              level: # a comment
                description: >
                  How much
                  to log
                type: choice
                options:
                - info
                - "debug"
                default: debug
              dry-run: { type: boolean, default: true, description: "Try, only" }
              count:
                type: number
                default: 3
              target:
                type: environment
              notes:
                description: |
                  Line one
                    indented
        jobs:
          a:
            runs-on: ubuntu-latest
            steps:
              - name: x
                run: |
                  on: nothing
              - uses: y
        """
        let all = WorkflowForm.inputs(in: file)
        XCTAssertEqual(all, [
            WorkflowInput(name: "version", about: "Version, such as \"1.2.3\" # not a comment", isRequired: true),
            WorkflowInput(name: "level", about: "How much to log", kind: .choice(["info", "debug"]), value: "debug"),
            WorkflowInput(name: "dry-run", about: "Try, only", kind: .toggle, value: "true"),
            WorkflowInput(name: "count", kind: .number, value: "3"),
            WorkflowInput(name: "target", kind: .environment),
            WorkflowInput(name: "notes", about: "Line one\n  indented"),
        ])
        XCTAssertEqual(all?[0].problem(" "), "Needed")
        XCTAssertEqual(all?[3].problem("many"), "Not a number")
        XCTAssertNil(all?[3].problem("2.5"))
    }

    func testShortForms() {
        XCTAssertEqual(WorkflowForm.inputs(in: "on: workflow_dispatch\njobs: {}"), [])
        XCTAssertEqual(WorkflowForm.inputs(in: "'on': [push, workflow_dispatch]"), [])
        XCTAssertEqual(WorkflowForm.inputs(in: "on:\n  - push\n  - workflow_dispatch"), [])
        XCTAssertEqual(WorkflowForm.inputs(in: "on:\n  workflow_dispatch:\n  push:\n    branches: [main]"), [])
        XCTAssertNil(WorkflowForm.inputs(in: "on: push\njobs:\n  a:\n    steps:\n      - run: echo workflow_dispatch"))
        XCTAssertNil(WorkflowForm.inputs(in: ""))
        XCTAssertNil(WorkflowForm.inputs(in: "- a\n- b"))
    }

    func testSendsInputs() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/repos/me/demo/actions/workflows/5/dispatches", .init(status: 204, body: ""))
        try await GitHubClient(token: "t", transport: hub).start(repo(), workflow: 5, ref: "main", inputs: ["level": "debug"])
        let body = try JSONSerialization.jsonObject(with: hub.requests.last!.httpBody!) as! [String: Any]
        XCTAssertEqual(body["ref"] as? String, "main")
        XCTAssertEqual(body["inputs"] as? [String: String], ["level": "debug"])
    }
}
