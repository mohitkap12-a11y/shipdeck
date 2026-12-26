import XCTest
@testable import ShipdeckCore

final class ShippedTests: XCTestCase {
    private var india: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }
    private func day(_ text: String) -> Date { GitHubDate.parse(text)! }
    private lazy var now = day("2026-12-26T10:30:00Z") // 16:00 in India

    private func pull(_ n: Int, _ merged: String, repo: String = "me/app", author: String = "me", branch: String = "x", hours: Double = 2, green: Bool? = true, secret: Bool = false) -> MergedPull {
        MergedPull(repo: repo, number: n, title: "P\(n)", author: author, branch: branch, additions: 10, deletions: 3, createdAt: day(merged).addingTimeInterval(-hours * 3600), mergedAt: day(merged), isGreen: green, isPrivate: secret)
    }
    private func report(_ pulls: [MergedPull], _ period: Period, releases: [ShippedRelease] = [], commits: [String: [Int]] = [:], hides: Bool = false) -> ShippedReport {
        ShippedReport.make([ShippedData(pulls: pulls, releases: releases, commits: commits, privateRepos: ["me/secret_plan", "me/hidden", "me/quiet"], readAt: now)], period: period, now: now, me: ["me"], hidesPrivate: hides, calendar: india)
    }

    func testDaysFollowTheClockOnTheWall() {
        // 19:00 in London is already the next day in India.
        let r = report([pull(1, "2026-12-25T19:00:00Z"), pull(2, "2026-12-25T18:00:00Z")], .today)
        XCTAssertEqual(r.pulls.map(\.number), [1])
        XCTAssertEqual(r.mergedBefore, 1)
        XCTAssertEqual(r.slots.count, 17, "from half past midnight, when the first one was merged, to 16:00")
        XCTAssertEqual(r.slots[0].total, 1)
        XCTAssertEqual(report([], .today).slots.count, 9, "from 8:00 to 16:00")
        XCTAssertEqual(report([], .week).slots.count, 7)
        XCTAssertEqual(report([], .month).slots.count, 30)
    }

    func testEverythingAddsUp() {
        var s: UInt64 = 5
        func dice(_ n: Int) -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int((s >> 33) % UInt64(n)) }
        let who = ["me", "ada", "bo", "cy", "di", "ed", "flo"], branches = ["claude/x", "codex/y", "fix", "cursor/z"]
        let pulls = (0..<400).map { i in
            pull(i, GitHubDate.text(now.addingTimeInterval(-Double(dice(61 * 86_400)))), repo: "me/r\(dice(8))", author: who[dice(7)], branch: branches[dice(4)], hours: Double(dice(90)), green: [true, false, nil][dice(3)])
        }
        for period in Period.allCases {
            let r = report(pulls + pulls, period)
            XCTAssertEqual(r.authors.reduce(0) { $0 + $1.merged }, r.pulls.count)
            XCTAssertEqual(r.slots.reduce(0) { $0 + $1.total }, r.pulls.count)
            XCTAssertEqual(r.rows.reduce(0) { $0 + $1.merged }, r.pulls.count)
            XCTAssertEqual(r.rows.map(\.merged), r.rows.map { $0.trend.suffix(period.days).reduce(0, +) })
            XCTAssertLessThanOrEqual(r.authors.count, 5)
            XCTAssertEqual(r.additions, r.pulls.count * 10)
        }
    }

    func testWhoAndHowFast() {
        let r = report([pull(1, "2026-12-26T06:00:00Z", branch: "claude/a", hours: 1), pull(2, "2026-12-25T06:00:00Z", branch: "claude/b", hours: 3), pull(3, "2026-12-24T06:00:00Z", hours: 9, green: false), pull(4, "2026-12-24T07:00:00Z", author: "ada", green: nil)], .week)
        XCTAssertEqual(r.authors.map(\.name), ["Claude Code", "You", "ada"])
        XCTAssertEqual(r.authors[0].median, 7200)
        XCTAssertEqual(r.medianToMerge, 9000)
        XCTAssertEqual(r.greenShare ?? 0, 2.0 / 3, accuracy: 0.001)
        XCTAssertEqual(r.headline, "You shipped 4 pull requests in 1 repository in the last 7 days")
        XCTAssertEqual(report([], .today).headline, "Nothing merged yet today")
    }

    func testRecapLeavesOutPrivateWork() {
        let pulls = [pull(1, "2026-12-26T06:00:00Z"), pull(2, "2026-12-26T05:00:00Z", repo: "me/secret_plan", secret: true)]
        let releases = [ShippedRelease(repo: "me/hidden", releaseID: 1, name: "1", tag: "v1", date: now, isPrivate: true), ShippedRelease(repo: "me/app", releaseID: 2, name: "App 2", tag: "v2", date: now)]
        let commits = ["me/secret_plan": [4, 5, 6], "me/app": [1, 2, 3], "me/hidden": [1, 1, 1], "me/quiet": [9, 9, 9]]
        let open = report(pulls, .week, releases: releases, commits: commits, hides: true)
        let text = open.recap(markdown: true, dates: "20 to 26 December")
        XCTAssertFalse(text.contains("secret") || text.contains("hidden"), text)
        XCTAssertEqual(open.commits, 2)
        XCTAssertEqual(text, "## Shipped, 20 to 26 December\n\n1 pull request and 1 release, in 1 repository.\n\n### app, released v2\n- P1\n")
        XCTAssertTrue(report(pulls, .week, releases: releases, commits: commits).recap(markdown: true, dates: "x").contains("### secret\\_plan\n"))
    }

    func testReadsPagesAndCounts() async throws {
        let hub = FakeGitHub()
        func answer(_ n: Int, more: Bool) -> FakeGitHub.Answer {
            .init(body: "{\"data\":{\"search\":{\"pageInfo\":{\"hasNextPage\":\(more),\"endCursor\":\"c\"},\"nodes\":[{\"number\":\(n),\"title\":\"T\",\"headRefName\":\"b\",\"additions\":1,\"deletions\":2,\"createdAt\":\"2026-12-25T00:00:00Z\",\"mergedAt\":\"2026-12-25T01:00:00Z\",\"author\":null,\"repository\":{\"nameWithOwner\":\"me/demo\",\"isPrivate\":true},\"commits\":{\"nodes\":[]}},{},null]}}}")
        }
        hub.on("POST", "/graphql", answer(1, more: true))
        hub.on("POST", "/graphql", answer(2, more: false))
        hub.on("POST", "/graphql", answer(3, more: false))
        hub.on("POST", "/graphql", .init(body: #"{"data":{"r0":{"defaultBranchRef":{"target":{"today":{"totalCount":1},"week":{"totalCount":2},"month":{"totalCount":3}}},"releases":{"nodes":[{"databaseId":9,"name":"","tagName":"v1","publishedAt":"2026-12-25T00:00:00Z","isDraft":false},{"databaseId":8,"name":"D","tagName":"v2","publishedAt":null,"isDraft":true}]}},"r1":null}}"#))
        var a = repo(), b = repo("gone")
        a.pushedAt = now
        b.pushedAt = now.addingTimeInterval(-60)
        let old = ShippedData(pulls: [pull(7, "2026-12-01T00:00:00Z"), pull(8, "2026-09-01T00:00:00Z")], readAt: now.addingTimeInterval(-3600))
        let data = try await GitHubClient(token: "t", transport: hub).shipped("me", repos: [a, b, repo("idle")], since: old, now: now, calendar: india)
        XCTAssertEqual(Set(data.pulls.map(\.number)), [1, 2, 3, 7], "new ones are added, and those older than 60 days go")
        XCTAssertEqual(data.commits, ["me/demo": [1, 2, 3]])
        XCTAssertEqual(data.releases.map(\.name), ["v1"])
        XCTAssertEqual(hub.requests.count, 4)
    }
}
