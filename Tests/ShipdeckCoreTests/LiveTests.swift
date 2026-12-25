import XCTest
@testable import ShipdeckCore

/// Reads from the real GitHub, and never writes. Runs only with a token, which CI provides.
final class LiveTests: XCTestCase {
    private func client() throws -> GitHubClient {
        guard let token = ProcessInfo.processInfo.environment["SHIPDECK_LIVE_TOKEN"], !token.isEmpty else { throw XCTSkip("No token") }
        return GitHubClient(token: token)
    }
    private func repo(_ owner: String, _ name: String, _ branch: String) -> Repo {
        Repo(accountID: "ci@github.com", number: 1, owner: owner, name: name, defaultBranch: branch, webURL: URL(string: "https://github.com/\(owner)/\(name)")!)
    }

    func testPullRequestPages() async throws {
        let c = try client(), r = repo("cli", "cli", "trunk")
        var words = 0, lineTalks = 0
        for pull in try await c.pastPulls(r).value.prefix(8) {
            let detail = try await c.pull(r, pull.number).1
            XCTAssertEqual(detail.html?.isEmpty, (pull.body ?? "").isEmpty, "#\(pull.number)")
            let talk = try await c.conversation(r, pull.number, isPull: true, commitAuthor: pull.author)
            XCTAssertFalse(talk.items.isEmpty)
            for item in talk.items where item.kind == .comment {
                words += 1
                XCTAssertNotNil(item.html, "#\(pull.number) \(item.id)")
                XCTAssertFalse(HTMLReader.parse(item.html ?? "").isEmpty, item.html ?? "")
            }
            let files = try await c.files(r, pull: pull.number)
            XCTAssertEqual(files.count, min(detail.changedFiles, 1000))
            for file in files { if let patch = file.patch { XCTAssertEqual(Diff.parse(patch).filter { $0.kind == .added }.count, file.additions, file.path) } }
            let answer1 = try await c.commits(r, pull: pull.number)
            XCTAssertFalse(answer1.isEmpty)
            lineTalks += try await c.threads(r, pull: pull.number).count
        }
        print("LIVE \(words) comments, \(lineTalks) threads")
    }

    func testRepositoryPages() async throws {
        let c = try client(), r = repo("cli", "cli", "trunk")
        let issues = try await c.issues(r, open: true)
        XCTAssertFalse(issues.isEmpty)
        let one = try await c.issue(r, issues[0].number)
        XCTAssertFalse(one.isPull)
        _ = try await c.conversation(r, issues[0].number, isPull: false, commitAuthor: "")
        let tree = TreeIndex(try await c.tree(r, ref: "trunk"))
        XCTAssertEqual(tree.readme, "README.md")
        let readme = try await c.file(r, "README.md", ref: "trunk")
        XCTAssertFalse(HTMLReader.parse(readme.html ?? "").isEmpty)
        XCTAssertTrue(readme.text?.contains("GitHub CLI") ?? false)
        let commits = try await c.commits(r, ref: "trunk", path: "README.md")
        let answer2 = try await c.commit(r, commits[0].sha)
        XCTAssertFalse(answer2.files.isEmpty)
        let answer3 = try await c.branches(r)
        XCTAssertFalse(answer3.isEmpty)
        let answer4 = try await c.labels(r)
        XCTAssertFalse(answer4.isEmpty)
        let releases = try await c.releases(r)
        XCTAssertNotNil(releases.first?.html)
    }

    func testActionsPages() async throws {
        let c = try client(), r = repo("mohitkap12-a11y", "shipdeck", "main")
        let answer5 = try await c.workflows(r)
        XCTAssertTrue(answer5.contains { $0.name == "CI" })
        let done = try await c.runs(r, workflow: nil, page: 1).first { $0.state == .passed && $0.name == "CI" }
        let run = try XCTUnwrap(done)
        let read = try await c.run(r, run.number)
        XCTAssertEqual(read.number, run.number)
        let jobs = try await c.jobs(r, run: run.number).value
        let job = try XCTUnwrap(jobs.first { $0.state == .passed })
        let log = try await c.log(r, job: job.id)
        XCTAssertTrue(log.contains { $0.kind == .group })
        XCTAssertGreaterThan(log.count, 20)
        let answer6 = try await c.artifacts(r, run: run.number)
        XCTAssertFalse(answer6.isEmpty)
    }
}
