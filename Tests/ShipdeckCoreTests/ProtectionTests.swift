import XCTest
@testable import ShipdeckCore

final class ProtectionTests: XCTestCase {
    private let on = #"[{"type":"deletion"},{"type":"non_fast_forward"},{"type":"pull_request"}]"#
    private let asleep = #"""
    {"id":9,"name":"Protect main","target":"branch","source":"me/demo","enforcement":"disabled","node_id":"x",
     "bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}],
     "conditions":{"ref_name":{"include":["refs/heads/beta"],"exclude":["refs/heads/main","refs/heads/old"]}},
     "rules":[{"type":"deletion"},{"type":"required_signatures"},{"type":"pull_request","parameters":{"required_approving_review_count":1,"allowed_merge_methods":["squash"]}}]}
    """#

    private func sent(_ hub: FakeGitHub) throws -> (method: String, path: String, body: JSON) {
        let request = try XCTUnwrap(hub.requests.last { $0.httpMethod != "GET" })
        return (request.httpMethod!, request.url!.path, try JSONDecoder().decode(JSON.self, from: try XCTUnwrap(request.httpBody)))
    }

    func testMakesARuleWhenThereIsNone() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/rulesets", .init(body: "[]"))
        hub.on("POST", "/repos/me/demo/rulesets", .init(status: 201))
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(body: on))
        try await GitHubClient(token: "t", transport: hub).apply(.protectBranch, to: repo())
        let (method, path, body) = try sent(hub)
        XCTAssertEqual([method, path, body["name"]?.text], ["POST", "/repos/me/demo/rulesets", "Protect main"])
        XCTAssertEqual(GitHubClient.types(body), ["deletion", "non_fast_forward", "pull_request"])
    }

    /// What used to end in "Validation Failed. Name must be unique".
    func testSwitchesOnTheRuleThatIsThere() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/rulesets", .init(body: #"[{"id":4,"name":"Tags","target":"tag","enforcement":"active"},{"id":9,"name":"Protect main","target":"branch","enforcement":"disabled"}]"#))
        hub.on("GET", "/repos/me/demo/rulesets/9", .init(body: asleep))
        hub.on("PUT", "/repos/me/demo/rulesets/9", .init())
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(body: on))
        try await GitHubClient(token: "t", transport: hub).apply(.protectBranch, to: repo())
        XCTAssertFalse(hub.requests.contains { $0.httpMethod == "POST" })
        let (method, _, body) = try sent(hub)
        XCTAssertEqual(method, "PUT")
        XCTAssertEqual(body["enforcement"], .string("active"))
        XCTAssertEqual(body["conditions"]?["ref_name"]?["include"], .array([.string("refs/heads/beta"), .string("~DEFAULT_BRANCH")]))
        XCTAssertEqual(body["conditions"]?["ref_name"]?["exclude"], .array([.string("refs/heads/old")]))
        // What someone set up stays: who may bypass, one approval, signed commits.
        XCTAssertEqual(body["bypass_actors"]?.list.count, 1)
        XCTAssertEqual(GitHubClient.types(body), ["deletion", "required_signatures", "pull_request", "non_fast_forward"])
        XCTAssertEqual(body["rules"]?.list[2]["parameters"]?["required_approving_review_count"], .int(1))
        XCTAssertNil(body["node_id"])
        XCTAssertNil(body["id"])
    }

    func testTakesAnotherNameWhenATagRuleHasIt() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/rulesets", .init(body: #"[{"id":4,"name":"protect main","target":"tag","enforcement":"active"}]"#))
        hub.on("POST", "/repos/me/demo/rulesets", .init(status: 201))
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(body: on))
        try await GitHubClient(token: "t", transport: hub).apply(.protectBranch, to: repo())
        XCTAssertEqual(try sent(hub).body["name"], .string("Protect main 2"))
    }

    func testSaysSoWhenTheRuleDoesNothing() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo/rulesets", .init(body: "[]"))
        hub.on("POST", "/repos/me/demo/rulesets", .init(status: 201))
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(body: "[]"))
        do {
            try await GitHubClient(token: "t", transport: hub).protectDefaultBranch(of: repo(isPrivate: true), settling: .zero)
            XCTFail("Should have said that nothing changed")
        } catch { XCTAssertTrue("\(error.localizedDescription)".contains("does not apply it to main"), "\(error)") }
    }

    func testInsightNamesTheSleepingRule() async throws {
        let hub = FakeGitHub()
        hub.on("GET", "/repos/me/demo", .init())
        hub.on("GET", "/repos/me/demo/branches/main", .init(body: #"{"protected":false}"#))
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(body: "[]"))
        hub.on("GET", "/repos/me/demo/rulesets", .init(body: #"[{"id":9,"name":"Protect main","target":"branch","enforcement":"disabled"}]"#))
        hub.on("GET", "/repos/me/demo/rulesets/9", .init(body: asleep))
        let facts = try await GitHubClient(token: "t", transport: hub).facts(repo())
        XCTAssertEqual(facts.idleRule, .init(name: "Protect main", isOff: true, others: ["1 approval before merging", "required signatures"]))
        let found = try XCTUnwrap(InsightRules.branch(repo(), facts))
        XCTAssertEqual(found.fix, .protectBranch)
        XCTAssertEqual(found.changes.first?.from, "Switched off")
        XCTAssertTrue(found.why.contains("is switched off"))
        XCTAssertTrue(found.note?.contains("required signatures") ?? false)
    }

    /// A private repository on a free plan: the rule is complete and on, and GitHub still ignores it.
    func testCompleteRuleThatIsIgnoredMeansAPaidPlan() async throws {
        let hub = FakeGitHub(), whole = String(decoding: try JSONEncoder().encode(GitHubClient.protectionRuleset(for: "main")), as: UTF8.self)
        hub.on("GET", "/repos/me/demo", .init())
        hub.on("GET", "/repos/me/demo/branches/main", .init(body: #"{"protected":false}"#))
        hub.on("GET", "/repos/me/demo/rules/branches/main", .init(body: "[]"))
        hub.on("GET", "/repos/me/demo/rulesets", .init(body: #"[{"id":9,"name":"Protect main","target":"branch","enforcement":"active"}]"#))
        hub.on("GET", "/repos/me/demo/rulesets/9", .init(body: whole))
        let facts = try await GitHubClient(token: "t", transport: hub).facts(repo(isPrivate: true))
        XCTAssertTrue(facts.rulesNeedPaidPlan)
        XCTAssertNil(facts.idleRule)
    }
}
