import XCTest
@testable import ShipdeckCore

/// Reads from the real GitHub. Runs only with a token, which CI provides. Only the merge test writes, on two branches of
/// this repository that it makes and deletes, and only when asked for.
final class LiveTests: XCTestCase {
    private func client() throws -> GitHubClient {
        guard let token = ProcessInfo.processInfo.environment["SHIPDECK_LIVE_TOKEN"], !token.isEmpty else { throw XCTSkip("No token") }
        return GitHubClient(token: token)
    }
    private func repo(_ owner: String, _ name: String, _ branch: String) -> Repo {
        Repo(accountID: "ci@github.com", number: 1, owner: owner, name: name, defaultBranch: branch, webURL: URL(string: "https://github.com/\(owner)/\(name)")!)
    }

    /// Reads this repository as a product, and a few others whose ways of shipping are well known.
    func testProducts() async throws {
        let c = try client(), mine = repo("mohitkap12-a11y", "shipdeck", "main")
        let latest = try await c.latest([mine, repo("sharkdp", "bat", "master"), repo("octocat", "Hello-World", "master")])
        print("LIVE latest:", latest.mapValues { "\($0.tag ?? "-") \($0.hasReleaseWorkflow)" })
        let out = try XCTUnwrap(latest[mine.id]), tag = try XCTUnwrap(out.tag)
        let (product, found) = try await c.discover(mine, tagPrefix: "v")
        print("LIVE shipdeck goes to:", found.map { "\($0.outlet.id) \($0.isSure) \($0.file)" }, product.workflow as Any, product.notesPath ?? "-", product.versionFiles)
        XCTAssertEqual(product.workflow?.publishes, "Create the GitHub release")
        XCTAssertEqual(product.workflow?.secrets.count, 6)
        XCTAssertEqual(product.outlets.map(\.kind), [.website, .feed, .github])
        let waiting = try await c.waiting(mine, since: tag)
        print("LIVE since \(tag):", waiting.words, waiting.changes.prefix(4).map(\.title))
        XCTAssertFalse(waiting.head.isEmpty)
        let facts = try await c.releaseFacts(mine, product, tag: tag, head: waiting.head)
        XCTAssertTrue(facts.isTagTaken)
        print("LIVE secrets visible:", facts.secrets as Any)
        let known = [KnownVersion(try XCTUnwrap(out.version), tag: tag)]
        for outlet in product.outlets where outlet.kind != .github {
            let r = await OutletReader().read(outlet, known: known)
            print("LIVE \(outlet.id): \(r.version.map(String.init(describing:)) ?? "-") \(r.note) \(r.problem ?? "")")
            XCTAssertEqual(r.version, out.version, outlet.id)
        }
        let first = try await c.waiting(repo("octocat", "Hello-World", "master"), since: nil)
        XCTAssertFalse(first.changes.isEmpty)
        let bat = repo("sharkdp", "bat", "master"), news = try await c.waiting(bat, since: try XCTUnwrap(latest[bat.id]?.tag))
        let next = NextRelease.make(last: latest[bat.id]?.version, waiting: news, log: try await c.words(bat, "CHANGELOG.md", ref: "master"))
        print("LIVE bat next: \(next.version), \(news.words), \(next.why), left out \(next.left.count)")
    }

    func testWellKnownPlacesAnswer() async throws {
        _ = try client()
        for outlet in [Outlet(.npm, "typescript"), Outlet(.npm, "@types/node"), Outlet(.pypi, "requests"), Outlet(.crates, "serde"), Outlet(.homebrew, "gh"), Outlet(.homebrew, "visual-studio-code"), Outlet(.homebrew, "hashicorp/tap/terraform"), Outlet(.docker, "alpine")] {
            let r = await OutletReader().read(outlet, known: [])
            print("LIVE \(outlet.id): \(r.version.map(String.init(describing:)) ?? "-") \(r.problem ?? "")")
            XCTAssertNotNil(r.version, outlet.id)
        }
    }

    /// Asks GitHub for a code with Shipdeck's own client ID. Fails when the ID is wrong or Device Flow is off.
    func testSignInIsSetUp() async throws {
        _ = try client()
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/github-client-id.txt")
        guard let id = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else { throw XCTSkip("No client ID yet") }
        let code = try await DeviceFlow(clientID: id).start()
        XCTAssertEqual(code.userCode.count, 9)
        XCTAssertEqual(code.verificationURL.absoluteString, "https://github.com/login/device")
        print("LIVE GitHub gives codes for \(id)")
    }

    func testLicenses() async throws {
        let c = try client(), all = try await c.licenses()
        XCTAssertEqual(all.prefix(3).map(\.key), ["mit", "apache-2.0", "gpl-3.0"])
        for item in all {
            let full = try await c.license(item.key), text = full.text(year: "2026", holder: "Ada")
            XCTAssertNotNil(text)
            let tags = ((full.permissions ?? []) + (full.conditions ?? []) + (full.limitations ?? [])).filter { License.words($0).first?.isUppercase != true }
            print("LIVE license \(item.key) names holder: \(full.namesHolder), unknown tags: \(tags), left open: \(Set((text ?? "").components(separatedBy: "[").dropFirst().map { $0.components(separatedBy: "]")[0] }.filter { $0.count < 30 }))")
        }
    }

    func testShipped() async throws {
        let c = try client(), start = Date()
        var r = repo("sharkdp", "bat", "master")
        r.pushedAt = Date()
        let data = try await c.shipped("sharkdp", repos: [r], since: nil)
        let report = ShippedReport.make([data], period: .month, now: Date(), me: ["sharkdp"])
        print("LIVE shipped in \(Int(Date().timeIntervalSince(start)))s: \(data.pulls.count) in 60 days, \(report.headline). \(report.comparison) commits \(data.commits), releases \(data.releases.count), authors \(report.authors.map { "\($0.name) \($0.merged)" })")
        XCTAssertFalse(data.commits.isEmpty)
    }

    func testNeedsAndSearch() async throws {
        let c = try client(), facts = try await c.pullFacts("apple")
        print("LIVE facts \(facts.count), with checks \(facts.filter { $0.checks != nil }.count), conflicts \(facts.filter { $0.mergeable == false }.count), needs \(Dictionary(grouping: facts.compactMap { Need.of($0, me: "apple", canPush: true) }, by: { $0 }).mapValues(\.count))")
        XCTAssertFalse(facts.isEmpty)
        let found = try await c.find("concurrency", owners: ["apple"])
        print("LIVE found \(found.count): \(found.prefix(2).map(\.id))")
        XCTAssertFalse(found.isEmpty)
    }

    func testFormsOfRealWorkflows() async throws {
        let c = try client()
        for (owner, name, branch) in [("swiftlang", "swift-format", "main"), ("cli", "cli", "trunk"), ("home-assistant", "core", "dev")] {
            let forms = try await c.forms(repo(owner, name, branch), ref: branch)
            for f in forms { print("LIVE form \(name) \(f.workflow.path.split(separator: "/").last ?? ""): \(f.inputs.map { "\($0.name)=\($0.kind)\($0.isRequired ? "!" : "")" })") }
        }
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
        _ = try await c.artifacts(r, run: run.number) // a run without files is fine
    }

    /// Plans a merge that exists, to compare with git by hand: SHIPDECK_PLAN="owner/name branch base".
    func testPlanOfARealMerge() async throws {
        let c = try client()
        let words = (ProcessInfo.processInfo.environment["SHIPDECK_PLAN"] ?? "").split(separator: " ").map(String.init)
        guard words.count == 3 else { throw XCTSkip("No merge named") }
        let name = words[0].split(separator: "/").map(String.init), r = repo(name[0], name[1], words[2]), start = Date()
        let plan = try await c.planMerge(r, branch: words[1], base: words[2])
        print("LIVE plan \(plan.branchSHA.prefix(7)) and \(plan.baseSHA.prefix(7)) in \(Int(Date().timeIntervalSince(start)))s: \(plan.settled.count) settled, \(plan.combined.count) combined, \(plan.conflicts.count) conflicts")
        for file in plan.conflicts {
            if case .text(let parts, _) = file.kind { print("LIVE plan \(file.path) \(parts.filter { if case .conflict = $0 { true } else { false } }.count)") } else { print("LIVE plan \(file.path) whole") }
        }
    }

    /// The whole way on the real GitHub: two branches that disagree, a decision for each question, one merge commit.
    func testMergeIsWritten() async throws {
        let c = try client(), env = ProcessInfo.processInfo.environment
        guard let place = env["SHIPDECK_WRITE_REPO"]?.split(separator: "/").map(String.init), place.count == 2, let run = env["GITHUB_RUN_ID"] else { throw XCTSkip("Writing is not asked for") }
        let r = repo(place[0], place[1], "main"), ours = "merge-test/\(run)/ours", theirs = "merge-test/\(run)/theirs"
        struct Made: Decodable { var sha: String }
        struct Commit: Decodable, Sendable { struct Parent: Decodable, Sendable { var sha: String }; var parents: [Parent] }

        func commit(_ files: [String: String], _ parents: [String]) async throws -> String {
            let items = files.sorted { $0.key < $1.key }.map { JSON.object(["path": .string($0.key), "mode": .string("100644"), "type": .string("blob"), "content": .string($0.value)]) }
            let tree = try JSONDecoder().decode(Made.self, from: try await c.send("POST", "\(r.path)/git/trees", body: .object(["tree": .array(items)]))).sha
            return try JSONDecoder().decode(Made.self, from: try await c.send("POST", "\(r.path)/git/commits", body: .object(["message": .string("Merge test"), "tree": .string(tree), "parents": .array(parents.map { .string($0) })]))).sha
        }
        func branch(_ name: String, _ sha: String) async throws { try await c.send("POST", "\(r.path)/git/refs", body: .object(["ref": .string("refs/heads/\(name)"), "sha": .string(sha)])) }
        func tidy() async { for name in [ours, theirs] { _ = try? await c.send("DELETE", "\(r.path)/git/refs/heads/\(name)") } }

        do {
            let start = try await commit(["a.txt": "one\ntwo\nthree\nfour\nfive\nsix\nseven\n", "gone.txt": "old\n", "keep.txt": "same\n"], [])
            let left = try await commit(["a.txt": "ONE\ntwo\nthree\nfour\nfive\nsix\nleft é\n", "keep.txt": "same\n", "left.txt": "l\n"], [start])
            let right = try await commit(["a.txt": "one\ntwo\nTHREE\nfour\nfive\nsix\nright\n", "gone.txt": "new\n", "keep.txt": "same\n", "right.txt": "r\n"], [start])
            try await branch(ours, left)
            try await branch(theirs, right)

            let plan = try await c.planMerge(r, branch: ours, base: theirs)
            XCTAssertEqual(plan.conflicts.map(\.path).sorted(), ["a.txt", "gone.txt"])
            let text = "ONE\ntwo\nTHREE\nfour\nfive\nsix\nleft é\nright\n"
            let made = try await c.commitMerge(r, plan, choices: ["a.txt": .text(text, mode: "100644"), "gone.txt": .delete], message: "Merge test")

            let after = try await c.planMerge(r, branch: ours, base: theirs)
            XCTAssertEqual(after.branchSHA, made)
            XCTAssertEqual(after.baseSHA, right, "the base must not move")
            XCTAssertTrue(after.conflicts.isEmpty && after.settled.isEmpty, "everything of the base is in the branch")
            let parents = try await c.get("\(r.path)/git/commits/\(made)", as: Commit.self).value.parents.map(\.sha)
            XCTAssertEqual(parents, [left, right])
            struct Tree: Decodable, Sendable { struct Item: Decodable, Sendable { var path: String; var sha: String }; var tree: [Item] }
            let items = try await c.get("\(r.path)/git/trees/\(made)", as: Tree.self).value.tree
            XCTAssertEqual(items.map(\.path).sorted(), ["a.txt", "keep.txt", "left.txt", "right.txt"])
            let written = try await c.blob(r, items.first { $0.path == "a.txt" }?.sha ?? "")
            XCTAssertEqual(String(decoding: written, as: UTF8.self), text)

            // The first plan is out of date now, so it must not overwrite anything.
            do {
                try await c.commitMerge(r, plan, choices: ["a.txt": .text("lost\n", mode: "100644"), "gone.txt": .delete], message: "Merge test")
                XCTFail("an old plan was written")
            } catch GitHubError.rejected(let why) { print("LIVE refused: \(why)") }
            let still = try await c.planMerge(r, branch: ours, base: theirs).branchSHA
            XCTAssertEqual(still, made)
            print("LIVE merge written and checked")
        } catch {
            await tidy()
            throw error
        }
        await tidy()
    }
}
