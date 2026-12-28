#if canImport(CryptoKit)
import CryptoKit
#endif
import XCTest
@testable import ShipdeckCore

final class ReleaseTests: XCTestCase {
    private func v(_ t: String) -> Version { Version(t)! }
    private func change(_ title: String, _ n: Int? = 1, author: String = "me") -> Change { Change(title: title, number: n, sha: "s\(n ?? 0)\(title.count)", author: author, date: t0) }
    private func waiting(_ titles: [String]) -> Unshipped { Unshipped(since: "v1.2.0", head: "abc", changes: titles.enumerated().map { change($1, $0 + 1) }) }

    // MARK: Versions

    func testVersions() {
        XCTAssertEqual(Version.split("app-v1.2.0")?.prefix, "app-v")
        XCTAssertEqual(Version.split("v2.0.0-beta.1")?.version.extra, "beta.1")
        XCTAssertNil(Version.split("latest"))
        XCTAssertNil(Version("next"))
        XCTAssertEqual(v("v1.2.3"), Version([1, 2, 3]))
        XCTAssertLessThan(v("1.9.0"), v("1.10.0"))
        XCTAssertLessThan(v("2.0.0-beta.2"), v("2.0.0-beta.10"))
        XCTAssertLessThan(v("2.0.0-beta.2"), v("2.0.0"))
        XCTAssertFalse(v("1.2") < v("1.2.0") || v("1.2.0") < v("1.2"))
        XCTAssertEqual(v("1.2.3").next(.minor), v("1.3.0"))
        XCTAssertEqual(v("0.9.2").next(.major), v("0.10.0"))
        XCTAssertEqual("\(v("2.4").next(.minor)) \(v("2.4").next(.patch)) \(v("2.4").next(.major))", "2.5 2.4.1 3.0")
        XCTAssertEqual(v("2.0.0-beta.2").next(.patch), v("2.0.0"))
    }

    func testBetaVersions() {
        XCTAssertEqual(v("1.3.0").beta(2), v("1.3.0-beta.2"))
        XCTAssertEqual(v("1.3.0-beta.2").betaNumber, 2)
        XCTAssertNil(v("1.3.0-rc1").betaNumber)
        XCTAssertNil(v("1.3.0").betaNumber)
        XCTAssertEqual(v("1.3.0-beta.2").finished, v("1.3.0"))
    }

    // MARK: Notes

    func testNotesFromTitles() {
        func kind(_ t: String, _ who: String = "me") -> String { Note.make(change(t, author: who)).map { "\($0.kind.rawValue): \($0.text)" } ?? "–" }
        XCTAssertEqual(kind("Show battery and heat in the device list"), "New: Show battery and heat in the device list")
        XCTAssertEqual(kind("feat(ui): dark icon (#12)"), "New: Dark icon")
        XCTAssertEqual(kind("fix: tabs come back after a restart."), "Fixed: Tabs come back after a restart")
        XCTAssertEqual(kind("Fix the crash on machines without a GPU"), "Fixed: Fix the crash on machines without a GPU")
        XCTAssertEqual(kind("Reconnect after the laptop wakes from sleep"), "Improved: Reconnect after the laptop wakes from sleep")
        XCTAssertEqual(kind("perf: first launch takes half the time"), "Improved: First launch takes half the time")
        XCTAssertEqual(kind("Count what was shipped [core only]"), "Improved: Count what was shipped")
        for quiet in ["chore: tidy", "ci: cache", "docs: pairing", "Bump serde from 1.0.1 to 1.0.2", "Fix typo in the settings", "Add tests for the parser", "Update README", "Release 1.4", "Merge branch 'main' into x", "Refactor the socket"] { XCTAssertEqual(kind(quiet), "–", quiet) }
        XCTAssertEqual(kind("Update two packages", "dependabot[bot]"), "–")
        XCTAssertEqual(Note.make(change("chore!: drop the old settings format"))?.breaks, true)
    }

    func testTheVersionFollowsTheNotes() {
        XCTAssertEqual(NextRelease.make(last: v("1.2.0"), waiting: waiting(["Fix a", "Add b"]), log: nil).version, v("1.3.0"))
        XCTAssertEqual(NextRelease.make(last: v("1.2.0"), waiting: waiting(["Fix a", "docs: b"]), log: nil).version, v("1.2.1"))
        XCTAssertEqual(NextRelease.make(last: v("1.2.0"), waiting: waiting(["feat!: b"]), log: nil).version, v("2.0.0"))
        XCTAssertEqual(NextRelease.make(last: nil, waiting: waiting(["Add b"]), log: nil).version, v("1.0.0"))
        let next = NextRelease.make(last: v("1.2.0"), waiting: waiting(["Fix a", "Add b", "ci: c", "Faster start"]), log: nil)
        XCTAssertEqual(next.text, "### New\n- Add b\n\n### Improved\n- Faster start\n\n### Fixed\n- Fix a")
        XCTAssertEqual(next.left.map(\.title), ["ci: c"])
    }

    // MARK: The change log

    func testTheChangeLogComesFirst() {
        let log = "# Changelog\n\nWords.\n\n## 1.3.0 - Unreleased\n\nBig one.\n\n### New\n- Mine\n\n## 1.2.0 - 2026-12-01\n- Old\n"
        let next = NextRelease.make(last: v("1.2.0"), waiting: waiting(["Fix a"]), log: log)
        XCTAssertEqual(next.version, v("1.3.0"))
        XCTAssertEqual(next.text, "Big one.\n\n### New\n- Mine")
        let done = Changelog.add(v("1.3.0"), date: "2026-12-27", notes: next.text, to: log)
        XCTAssertEqual(done, log.replacingOccurrences(of: "1.3.0 - Unreleased", with: "1.3.0 - 2026-12-27"))
        XCTAssertTrue(Changelog.isDated(v("1.3.0"), in: done))
        XCTAssertFalse(Changelog.isDated(v("1.3.0"), in: log))
        XCTAssertEqual(Changelog.notes(of: v("1.2.0"), in: done), "- Old")
        XCTAssertNil(Changelog.open(in: done, after: v("1.3.0")))
    }

    func testEveryChangeLogKeepsItsOwnStyle() {
        let keep = "# Changelog\n\n## [Unreleased]\n\n- Draft\n\n## [1.2.0] - 2026-01-02\n\n- Old\n"
        XCTAssertEqual(Changelog.open(in: keep, after: v("1.2.0"))?.text, "- Draft")
        XCTAssertEqual(Changelog.add(v("1.3.0"), date: "2026-12-27", notes: "- Draft", to: keep), "# Changelog\n\n## [Unreleased]\n\n## [1.3.0] - 2026-12-27\n\n- Draft\n\n## [1.2.0] - 2026-01-02\n\n- Old\n")
        XCTAssertEqual(Changelog.add(v("0.9.3"), date: "2026-12-27", notes: "- X", to: "# v0.9.2 (2026-01-02)\n\n### Fixed\n- 1.0 is near\n"), "# v0.9.3 (2026-12-27)\n\n- X\n\n# v0.9.2 (2026-01-02)\n\n### Fixed\n- 1.0 is near\n")
        XCTAssertEqual(Changelog.add(v("1.1.0"), date: "2026-12-27", notes: "- X", to: "## [1.0.0](https://x.y/compare/a...b) (2026-01-02)\n- Y\n"), "## [1.1.0] (2026-12-27)\n\n- X\n\n## [1.0.0](https://x.y/compare/a...b) (2026-01-02)\n- Y\n")
        XCTAssertEqual(Changelog.add(v("1.0.0"), date: "2026-12-27", notes: "- X", to: nil), "# Changelog\n\n## 1.0.0 - 2026-12-27\n\n- X\n")

        // What someone reviews is the same text that `add` writes, without the rest of the file.
        XCTAssertEqual(Changelog.entry(v("1.3.0"), date: "2026-12-27", notes: "Better.\n\n### New\n- Draft\n", in: keep), "## [1.3.0] - 2026-12-27\n\nBetter.\n\n### New\n- Draft")
        XCTAssertEqual(Changelog.entry(v("1.0.0"), date: "2026-12-27", notes: "- X", in: nil), "## 1.0.0 - 2026-12-27\n\n- X")
        for (version, text) in [("1.3.0", keep), ("0.9.3", "# v0.9.2 (2026-01-02)\n\n- Y\n"), ("1.1.0", "## 1.1.0 - Unreleased\n\n- Old draft\n\n## 1.0.0 - 2026-01-02\n- Y\n")] {
            let entry = Changelog.entry(v(version), date: "2026-12-27", notes: "- X", in: text)
            XCTAssertTrue(Changelog.add(v(version), date: "2026-12-27", notes: "- X", to: text).contains(entry + "\n"), entry)
        }
        XCTAssertEqual(Changelog.add(v("1.0.0"), date: "2026-12-27", notes: "- X", to: "# History\n\nHello.\n"), "# History\n\nHello.\n\n## 1.0.0 - 2026-12-27\n\n- X\n")
        XCTAssertNil(Changelog.open(in: "# Changelog\n\n## Unreleased\n\n## 1.0.0\n- a", after: v("1.0.0")))
    }

    func testVersionFiles() {
        let package = "{\n  \"name\": \"kiln\",\n  \"version\": \"0.9.2\",\n  \"dependencies\": { \"a\": \"1.0.0\" }\n}\n"
        XCTAssertEqual(VersionFile.set(v("0.10.0"), in: "package.json", package), package.replacingOccurrences(of: "0.9.2", with: "0.10.0"))
        let lock = "{\n  \"name\": \"kiln\",\n  \"version\": \"0.9.2\",\n  \"packages\": {\n    \"\": { \"name\": \"kiln\", \"version\": \"0.9.2\" },\n    \"node_modules/a\": { \"version\": \"0.9.2\" }\n  }\n}\n"
        XCTAssertEqual(VersionFile.set(v("0.10.0"), in: "package-lock.json", lock)?.components(separatedBy: "0.10.0").count, 3)
        let cargo = "[workspace]\nmembers = [\"a\"]\n\n[package]\nname = \"kiln\"\nversion = \"0.9.2\"\n\n[dependencies]\nversion = \"9\"\n"
        XCTAssertEqual(VersionFile.set(v("0.10.0"), in: "Cargo.toml", cargo), cargo.replacingOccurrences(of: "0.9.2", with: "0.10.0"))
        let locked = "[[package]]\nname = \"a\"\nversion = \"0.9.2\"\n\n[[package]]\nname = \"kiln\"\nversion = \"0.9.2\"\n"
        XCTAssertEqual(VersionFile.set(v("0.10.0"), in: "Cargo.lock", locked, package: "kiln"), "[[package]]\nname = \"a\"\nversion = \"0.9.2\"\n\n[[package]]\nname = \"kiln\"\nversion = \"0.10.0\"\n")
        XCTAssertNil(VersionFile.version(in: "Cargo.toml", "[package]\nversion.workspace = true\n"))
        XCTAssertEqual(VersionFile.version(in: "pyproject.toml", "[project]\nname = \"x\"\nversion = \"2.0\"\n"), "2.0")
    }

    // MARK: Finding out where it goes

    private let flow = """
    name: Release
    on:
      push:
        tags: ["v*"]
      workflow_dispatch:
    jobs:
      build:
        runs-on: macos-15
        steps:
          - uses: actions/checkout@v7
          - name: Sign
            run: ./sign "${{ secrets.CERT }}" ${{ secrets.CERT_PASSWORD }} ${{ vars.PUBLIC_KEY }}
          - name: Feed
            run: scripts/feed "https://me.github.io/tidewater/Tidewater-$VERSION.dmg" > appcast.xml
          - name: Create the release
            run: |
              gh release create "$GITHUB_REF_NAME" --notes "${{ secrets.GITHUB_TOKEN }}"
      tap:
        runs-on: ubuntu-latest
        env:
          SITE: https://me.github.io/tidewater
        steps:
          - run: curl -f "$SITE/appcast.xml?$RANDOM"
          - run: git clone https://x@github.com/me/homebrew-tap
    """

    func testReadsAReleaseWorkflow() {
        let w = ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: flow)
        XCTAssertEqual(w?.trigger, .tag)
        XCTAssertEqual(w?.tags, ["v*"])
        XCTAssertEqual(w?.secrets, ["CERT", "CERT_PASSWORD"])
        XCTAssertEqual(w?.variables, ["PUBLIC_KEY"])
        XCTAssertEqual(w?.publishes, "Create the release")
        XCTAssertNil(ReleaseWorkflow.read(path: "x", text: "on: [push, pull_request]\njobs: {}"))
        XCTAssertEqual(ReleaseWorkflow.read(path: "x", text: "on:\n  release:\n    types: [published]\njobs:\n  a:\n    environment: prod\n    steps:\n      - uses: pypa/gh-action-pypi-publish@v1\n")?.usesEnvironment, true)
        func starts(_ tags: [String], _ tag: String) -> Bool { ReleaseWorkflow(path: "x", tags: tags).starts(on: tag) }
        XCTAssertTrue(starts(["v*"], "v1.2.0"))
        XCTAssertFalse(starts(["v*"], "1.2.0"))
        XCTAssertTrue(starts(["v[0-9]+.[0-9]+.[0-9]+"], "v1.20.0"))
        XCTAssertFalse(starts(["v[0-9]+.[0-9]+.[0-9]+"], "v1.2.0-beta"))
        XCTAssertFalse(starts(["v*", "!v*-beta"], "v1.2.0-beta"))
        XCTAssertFalse(starts(["*"], "app/v1"))
        XCTAssertTrue(starts(["**"], "app/v1"))
    }

    func testFindsWhereItGoes() {
        func found(_ files: [String: String], home: String? = nil, name: String = "tidewater") -> [String] { ProductFinder.outlets(owner: "me", name: name, homepage: home, files: files).map { ($0.isSure ? "" : "?") + $0.outlet.id } }
        XCTAssertEqual(found([".github/workflows/release.yml": flow]), [
            "website|https://me.github.io/tidewater/Tidewater-{version}.dmg", "feed|https://me.github.io/tidewater/appcast.xml", "homebrew|me/tap/tidewater", "github|",
        ])
        XCTAssertEqual(found([:], home: "https://tide.water"), ["github|", "?website|https://tide.water"])
        XCTAssertEqual(found(["package.json": #"{"name":"@me/kiln","version":"1.0.0"}"#, ".github/workflows/p.yml": "jobs:\n  a:\n    steps:\n      - run: npm publish --access public"], name: "kiln"), ["npm|@me/kiln", "github|"])
        XCTAssertEqual(found(["package.json": #"{"name":"site","private":true}"#], name: "site"), ["github|"])
        XCTAssertEqual(found(["README.md": "Run `brew install --cask me/tap/kiln` or brew install jq"], name: "kiln"), ["homebrew|me/tap/kiln", "github|"])
        XCTAssertEqual(found([".github/workflows/d.yml": "steps:\n  - uses: docker/build-push-action@v6\n    with:\n      tags: me/atlas:latest\n"], name: "atlas"), ["docker|me/atlas", "github|"])
        XCTAssertEqual(found([".github/workflows/d.yml": "      - run: curl -LO https://tools.example.com/zig-1.2.zip"], name: "kiln"), ["github|"], "a tool that the build downloads is not the product")
        XCTAssertNotNil(Outlet(.website, "http://x.y").problem)
        XCTAssertNil(Outlet(.website, "https://x.y/App-{version}.dmg").problem)
        XCTAssertNotNil(Outlet(.homebrew, "me/tap").problem)
    }

    // MARK: Checks

    private func run(_ n: Int, _ state: CheckState, event: String = "push", branch: String = "main", workflow: Int = 1, name: String = "CI") -> WorkflowRun {
        WorkflowRun(repoID: repo().id, number: n, workflowID: workflow, name: name, branch: branch, headSHA: "abc", event: event, state: state, startedAt: t0, updatedAt: t0, webURL: repo().webURL)
    }

    func testChecks() {
        var facts = ReleaseFacts()
        facts.runs = [run(1, .failed), run(2, .passed), run(3, .failed, event: "schedule", workflow: 2)]
        facts.secrets = ["CERT", "CERT_PASSWORD"]
        facts.variables = ["PUBLIC_KEY"]
        let product = Product(workflow: ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: flow), notesPath: "CHANGELOG.md")
        func checks(_ version: String = "1.3.0", notes: String = "- a") -> [ReleaseCheck] { ReleaseChecks.make(repo: repo(), product: product, version: v(version), last: v("1.2.0"), notes: notes, facts: facts, now: t0) }
        XCTAssertEqual(checks().map(\.state), Array(repeating: .ok, count: 6), "a later run of the same workflow counts, and a nightly one does not")

        facts.runs = [run(4, .failed)]
        facts.secrets = ["CERT"]
        facts.issues = [Issue(repoID: repo().id, number: 9, title: "Data loss", body: "", html: nil, author: "x", labels: [RepoLabel(name: "Blocker", color: "f00")], assignees: [], comments: 0, createdAt: t0, updatedAt: t0, webURL: repo().webURL)]
        facts.isTagTaken = true
        XCTAssertEqual(checks(notes: " ").filter { $0.state == .bad }.compactMap(\.fix), [.rerun(run: 4), .notes, .version, .secret("CERT_PASSWORD"), .issue(9)])

        facts = ReleaseFacts()
        facts.runs = [run(5, .running)]
        XCTAssertEqual(checks("1.1.0").map(\.state), [.running, .ok, .bad, .ok, .unsure, .ok])
    }

    func testABetaIsNotHeldUpByWhatItIsFor() {
        var facts = ReleaseFacts()
        facts.runs = [run(1, .passed)]
        facts.secrets = ["CERT", "CERT_PASSWORD"]
        facts.variables = ["PUBLIC_KEY"]
        facts.issues = [Issue(repoID: repo().id, number: 9, title: "Data loss", body: "", html: nil, author: "x", labels: [RepoLabel(name: "Blocker", color: "f00")], assignees: [], comments: 0, createdAt: t0, updatedAt: t0, webURL: repo().webURL)]
        let product = Product(workflow: ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: flow), notesPath: "CHANGELOG.md")
        func checks() -> [ReleaseCheck] { ReleaseChecks.make(repo: repo(), product: product, version: v("1.3.0-beta.1"), last: v("1.2.0"), notes: "", facts: facts, now: t0) }
        XCTAssertFalse(checks().contains { $0.state == .bad })
        XCTAssertEqual(checks().first { $0.id == "beta" }?.state, .unsure, "a workflow that says nothing about betas may send it to everyone")
        facts.mentionsBetas = true
        XCTAssertEqual(checks().first { $0.id == "beta" }?.state, .ok)
        facts.runs = [run(2, .failed)]
        XCTAssertEqual(checks().filter { $0.state == .bad }.compactMap(\.fix), [.rerun(run: 2)], "broken code is no beta")
        XCTAssertFalse(ReleaseWorkflow.mentionsBetas(flow + "\n# no beta yet"))
        XCTAssertTrue(ReleaseWorkflow.mentionsBetas("run: gh release create x --prerelease"))
    }

    func testOnlyNamesItCantDoWithoutHoldARelease() {
        let text = """
        # Optional: variable COMMENTED, ${{ vars.COMMENTED }}
        on: { push: { tags: ["v*"] } }
        jobs:
          release:
            runs-on: ${{ vars.RUNNER == 'self-hosted' && fromJSON('["mine"]') || 'macos-15' }}
            env:
              KEY: ${{ secrets.KEY }}
              BUCKET: https://${{ vars.BUCKET }}.example.com
              MODE: ${{ vars.MODE || 'push' }}
              TOKEN: ${{ secrets.PAT || secrets.GITHUB_TOKEN }}
              HAS_SITE: ${{ secrets.SITE_TOKEN != '' }}
              BOTH: ${{ vars.BOTH || 'x' }} ${{ vars.BOTH }}
            steps:
              - if: vars.SWITCH
                run: echo "vars.PLAIN" ${{ secrets.SITE_TOKEN }}
              - if: ${{ contains(vars.LIST, 'a') }}
                run: gh release create x
        """
        let flow = ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: text)
        XCTAssertEqual(flow?.secrets, ["KEY"])
        XCTAssertEqual(flow?.variables, ["BUCKET", "BOTH"])
        XCTAssertEqual(flow?.optional, ["SITE_TOKEN"])

        var facts = ReleaseFacts()
        facts.secrets = ["KEY"]
        facts.variables = ["BUCKET", "BOTH"]
        facts.workflow = flow
        // The product was saved when every name counted.
        let product = Product(workflow: ReleaseWorkflow(path: ".github/workflows/release.yml", secrets: ["KEY"], variables: ["MODE", "RUNNER"]), notesPath: "CHANGELOG.md")
        func checks() -> [ReleaseCheck] { ReleaseChecks.make(repo: repo(), product: product, version: v("1.3.0"), last: v("1.2.0"), notes: "- New", facts: facts, now: t0) }
        XCTAssertFalse(checks().contains { $0.state == .bad }, "\(checks().filter { $0.state == .bad })")
        XCTAssertEqual(checks().first { $0.id == "optional SITE_TOKEN" }?.state, .unsure)
        facts.variables = ["BOTH"]
        XCTAssertEqual(checks().filter { $0.state == .bad }.map(\.id), ["secret BUCKET"])
    }

    func testWrappedLinesOfAFileAreJoined() {
        let source = """
        ## 1.1.0 - 2026-12-29
        Two plain
        sentences.

        ### Added
        - **Lists.** Return opens
          one and Esc clears.
          - Below
            it
        - Next

          More about
          it
        1. One
        2. Two

        Kept  \nbreak\\
        here

        | a | b |
        |---|---|
        | 1 | 2 |

        ```
        code
        stays
        ```

            old code
            stays

        > quote
        > stays
        [1.1.0]: https://x.y
        [1.0.0]: https://x.y
        """
        XCTAssertEqual(Markdown.unwrapped(source), """
        ## 1.1.0 - 2026-12-29
        Two plain sentences.

        ### Added
        - **Lists.** Return opens one and Esc clears.
          - Below it
        - Next

          More about it
        1. One
        2. Two

        Kept  \nbreak\\
        here

        | a | b |
        |---|---|
        | 1 | 2 |

        ```
        code
        stays
        ```

            old code
            stays

        > quote
        > stays
        [1.1.0]: https://x.y
        [1.0.0]: https://x.y
        """)
        XCTAssertEqual(Markdown.unwrapped(Markdown.unwrapped(source)), Markdown.unwrapped(source))
    }

    // MARK: The plan

    func testABetaLeavesTheChangeLogAlone() async throws {
        let github = FakeGitHub(), client = GitHubClient(token: "t", transport: github)
        let flows = Product(workflow: ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: flow), notesPath: "CHANGELOG.md")
        func plan(_ product: Product) -> ShipPlan { ShipPlan(repoID: repo().id, version: v("1.3.0-beta.1"), notes: "- New", date: "2026-12-28", product: product, head: "abc", startedAt: t0) }
        XCTAssertEqual(plan(flows).steps, [.tag, .build, .publish])
        var next = try await client.advance(plan(flows), repo())
        XCTAssertEqual(next.commit, "abc", "nothing is written to the main branch")
        XCTAssertTrue(github.requests.isEmpty)
        github.on("POST", "/repos/me/demo/git/refs", .init(status: 201, body: "{}"))
        next = try await client.advance(next, repo())
        XCTAssertTrue(String(decoding: github.requests.last!.httpBody!, as: UTF8.self).contains("v1.3.0-beta.1"))

        // Without a workflow, GitHub has to be told that it is a pre-release. Otherwise it becomes the newest version.
        var simple = plan(Product(notesPath: "CHANGELOG.md"))
        XCTAssertEqual(simple.steps, [.release])
        github.on("POST", "/repos/me/demo/releases", .init(status: 201, body: "{}"))
        simple = try await client.advance(try await client.advance(simple, repo()), repo())
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: github.requests.last!.httpBody!) as? [String: Any])
        XCTAssertEqual(sent["prerelease"] as? Bool, true)
        XCTAssertNotNil(simple.taggedAt)

        // A package keeps its version in a file, so that one changes.
        XCTAssertEqual(plan(Product(notesPath: "CHANGELOG.md", versionFiles: ["package.json"])).steps, [.notes, .release])
    }

    func testCountsTheBetasOfAVersion() async throws {
        let github = FakeGitHub(), client = GitHubClient(token: "t", transport: github)
        var got = try await client.betas(of: "v1.3.0", repo())
        XCTAssertEqual(got, [])
        github.on("GET", "/repos/me/demo/git/matching-refs/tags/v1.3.0-beta.", .init(body: #"[{"ref":"refs/tags/v1.3.0-beta.10"},{"ref":"refs/tags/v1.3.0-beta.2"},{"ref":"refs/tags/v1.3.0-beta.2-old"}]"#))
        got = try await client.betas(of: "v1.3.0", repo())
        XCTAssertEqual(got, [2, 10])
    }

    func testAPlanGoesOnWhereItWas() async throws {
        let github = FakeGitHub(), client = GitHubClient(token: "t", transport: github)
        let product = Product(workflow: ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: flow), notesPath: "CHANGELOG.md", versionFiles: ["package.json"])
        var plan = ShipPlan(repoID: repo().id, version: v("1.3.0"), notes: "- New", date: "2026-12-27", product: product, head: "abc", startedAt: t0)
        XCTAssertEqual(plan.steps, [.notes, .tag, .build, .publish])
        XCTAssertEqual(plan.state(of: .notes, run: nil, jobs: []), .running)

        github.on("GET", "/repos/me/demo/contents/CHANGELOG.md", .init(body: "## 1.2.0 - 2026-01-01\n- Old\n"))
        github.on("GET", "/repos/me/demo/contents/package.json", .init(body: "{\"version\": \"1.2.0\"}"))
        github.on("GET", "/repos/me/demo/git/commits/abc", .init(body: #"{"sha":"abc","tree":{"sha":"tree0"}}"#))
        github.on("POST", "/repos/me/demo/git/trees", .init(status: 201, body: #"{"sha":"tree1"}"#))
        github.on("POST", "/repos/me/demo/git/commits", .init(status: 201, body: #"{"sha":"new"}"#))
        github.on("PATCH", "/repos/me/demo/git/refs/heads/main", .init(body: "{}"))
        plan = try await client.advance(plan, repo())
        XCTAssertEqual(plan.commit, "new")
        let tree = String(decoding: github.requests.first { $0.url!.path.hasSuffix("/git/trees") }!.httpBody!, as: UTF8.self)
        XCTAssertTrue(tree.contains("## 1.3.0 - 2026-12-27") && tree.contains("1.3.0"), tree)
        XCTAssertFalse(plan.isOut(run: nil, jobs: []))

        // Someone else's tag with this name stops it.
        github.on("GET", "/repos/me/demo/git/ref/tags/v1.3.0", .init(body: #"{"object":{"sha":"other","type":"commit"}}"#))
        do { _ = try await client.advance(plan, repo()); XCTFail("went on") } catch GitHubError.rejected(let why) { XCTAssertTrue(why.contains("already on another commit")) }

        let second = FakeGitHub(), again = GitHubClient(token: "t", transport: second)
        second.on("POST", "/repos/me/demo/git/refs", .init(status: 201, body: "{}"))
        second.on("GET", "/repos/me/demo/actions/workflows", .init(body: #"{"workflows":[{"id":5,"name":"Release","path":".github/workflows/release.yml","state":"active"}]}"#))
        func answer(_ n: Int, _ workflow: Int, _ branch: String) -> String { #"{"id":\#(n),"workflow_id":\#(workflow),"run_attempt":1,"name":"Release","head_branch":"\#(branch)","head_sha":"new","event":"push","status":"in_progress","conclusion":null,"created_at":"2026-12-27T10:00:00Z","updated_at":"2026-12-27T10:00:00Z","run_started_at":"2026-12-27T10:00:00Z","html_url":"https://github.com/x","pull_requests":[]}"# }
        second.on("GET", "/repos/me/demo/actions/runs", .init(body: #"{"workflow_runs":[\#(answer(70, 6, "v1.3.0")),\#(answer(71, 5, "v1.3.0")),\#(answer(72, 5, "main"))]}"#))
        plan = try await again.advance(plan, repo())
        XCTAssertNotNil(plan.taggedAt)
        let ref = String(decoding: second.requests.last!.httpBody!, as: UTF8.self)
        XCTAssertTrue(ref.contains("v1.3.0") && ref.contains("new"))
        plan = try await again.advance(plan, repo())
        XCTAssertEqual(plan.run, 71, "the run of the release workflow for this tag, not another one")
    }

    func testStepsFollowTheRun() {
        let product = Product(workflow: ReleaseWorkflow.read(path: ".github/workflows/release.yml", text: flow))
        var plan = ShipPlan(repoID: "r", version: v("1.3.0"), notes: "", date: "", product: product, head: "abc", startedAt: t0)
        XCTAssertEqual(plan.steps, [.tag, .build, .publish])
        plan.commit = "abc"
        plan.taggedAt = t0
        func jobs(_ sign: CheckState, _ create: CheckState) -> [Job] { [Job(id: 1, name: "build", state: .running, steps: [Step(number: 1, name: "Sign", state: sign), Step(number: 2, name: "Create the release", state: create)])] }
        func states(_ r: CheckState, _ j: [Job]) -> [CheckState] { plan.steps.map { plan.state(of: $0, run: run(1, r), jobs: j) } }
        XCTAssertEqual(states(.running, jobs(.running, .waiting)), [.passed, .running, .waiting])
        XCTAssertFalse(plan.isOut(run: run(1, .running), jobs: jobs(.running, .waiting)))
        XCTAssertEqual(states(.failed, jobs(.failed, .skipped)), [.passed, .failed, .waiting])
        XCTAssertFalse(plan.isOut(run: run(1, .failed), jobs: jobs(.failed, .skipped)), "nobody has it, so it can be taken back")
        XCTAssertEqual(states(.running, jobs(.passed, .running)), [.passed, .passed, .running])
        XCTAssertEqual(states(.failed, jobs(.passed, .failed)), [.passed, .passed, .failed])
        XCTAssertTrue(plan.isOut(run: run(1, .failed), jobs: jobs(.passed, .failed)))
        XCTAssertEqual(states(.passed, []), [.passed, .passed, .passed])
        XCTAssertTrue(plan.isDone(run: run(1, .passed)))

        let simple = ShipPlan(repoID: "r", version: v("1.3.0"), notes: "", date: "", product: Product(notesPath: "CHANGELOG.md"), head: "abc", startedAt: t0)
        XCTAssertEqual(simple.steps, [.notes, .release])
        XCTAssertEqual(simple.opensAt, .release)
        XCTAssertEqual(try JSONDecoder().decode(ShipPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    // MARK: What people get

    func testReadsEveryPlace() async {
        let web = FakeGitHub(), reader = OutletReader(transport: web)
        let known = [KnownVersion(v("1.3.0"), tag: "v1.3.0", sizes: [500]), KnownVersion(v("1.2.0"), tag: "v1.2.0", sizes: [400])]
        func read(_ kind: Outlet.Kind, _ address: String) async -> String { let r = await reader.read(Outlet(kind, address), known: known, now: t0); return r.version.map(String.init(describing:)) ?? r.problem ?? "" }

        web.on("HEAD", "/App-1.2.0.dmg", .init(headers: ["Content-Length": "400"]))
        var got = await read(.website, "https://x.y/App-{version}.dmg")
        XCTAssertEqual(got, "1.2.0", "the new one is not there yet")
        web.on("HEAD", "/App.dmg", .init(headers: ["Content-Length": "500"]))
        got = await read(.website, "https://x.y/App.dmg")
        XCTAssertEqual(got, "1.3.0")
        web.on("GET", "/", .init(body: "<p>Version 1.3.0, for macOS 14</p>"))
        got = await read(.website, "https://x.y/")
        XCTAssertEqual(got, "1.3.0")
        web.on("GET", "/old", .init(body: "11.3.0 and 1.3.0.1 but 1.2.0."))
        got = await read(.website, "https://x.y/old")
        XCTAssertEqual(got, "1.2.0")
        web.on("GET", "/appcast.xml", .init(body: "<item><sparkle:shortVersionString>1.2.0</sparkle:shortVersionString></item><item><sparkle:shortVersionString>1.10.0</sparkle:shortVersionString></item>"))
        got = await read(.feed, "https://x.y/appcast.xml")
        XCTAssertEqual(got, "1.10.0")
        web.on("GET", "/betas.xml", .init(body: "<item>\n<sparkle:shortVersionString>1.2.0</sparkle:shortVersionString>\n</item>\n<item>\n<sparkle:channel>beta</sparkle:channel>\n<sparkle:shortVersionString>1.3.0-beta.2</sparkle:shortVersionString>\n</item>\n<item>\n<sparkle:shortVersionString>1.1.0</sparkle:shortVersionString>\n</item>"))
        got = await read(.feed, "https://x.y/betas.xml")
        XCTAssertEqual(got, "1.2.0", "a beta in the feed is not what people get")
        web.on("GET", "/latest-mac.yml", .init(body: "version: 1.3.0\nfiles: []"))
        got = await read(.feed, "https://x.y/latest-mac.yml")
        XCTAssertEqual(got, "1.3.0")
        web.on("GET", "/me/homebrew-tap/HEAD/Formula/kiln.rb", .init(body: "class Kiln < Formula\n  url \"https://github.com/me/kiln/archive/refs/tags/v0.9.2.tar.gz\"\nend"))
        got = await read(.homebrew, "me/tap/kiln")
        XCTAssertEqual(got, "0.9.2")
        for path in ["/@me/kiln/latest", "/@me%2Fkiln/latest"] { web.on("GET", path, .init(body: #"{"version":"1.3.0"}"#)) }
        got = await read(.npm, "@me/kiln")
        XCTAssertEqual(got, "1.3.0")
        web.on("GET", "/v2/repositories/me/atlas/tags", .init(body: #"{"results":[{"name":"latest"},{"name":"v1.8.0"},{"name":"1.9.0-rc1"}]}"#))
        got = await read(.docker, "me/atlas")
        XCTAssertEqual(got, "1.8.0")
        got = await read(.pypi, "nothing")
        XCTAssertEqual(got, "Nothing is there yet")
        XCTAssertTrue(web.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil }, "no sign-in goes to other sites")
    }

    // MARK: Locking a secret

    func testLocksLikeLibsodium() {
        func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
        func bytes(_ s: String) -> [UInt8] { stride(from: 0, to: s.count, by: 2).map { UInt8(s.dropFirst($0).prefix(2), radix: 16)! } }
        XCTAssertEqual(hex(SealedBox.blake2b([], length: 24)), "ab3b5331a7135ed50d0f182d026e60abdb3646fd51bcf8a3")
        XCTAssertEqual(hex(SealedBox.blake2b(Array("abc".utf8), length: 24)), "56a17e38cc371a46b12c32f18e0c61de2a84e9c2555b114e")
        XCTAssertEqual(hex(SealedBox.blake2b((0..<200).map { UInt8($0) }, length: 24)), "e9183c766451ac26ddd03b280b4b6000802b4b7230c78bb3")
        XCTAssertEqual(hex(SealedBox.blake2b([UInt8](repeating: 0, count: 128), length: 24)), "9ff4abe3fc3c8006f8a2922a9ded93c51fcf063f0eccf365")
        let key = (0..<32).map { UInt8($0) }, nonce = (100..<124).map { UInt8($0) }
        XCTAssertEqual(hex(SealedBox.box(Array("x".utf8), key: key, nonce: nonce)), "89c1b1c92ca13897f75cd0f307069d617a")
        XCTAssertEqual(hex(SealedBox.box(Array("attack at dawn, but bring coffee and a very long note so it spans more than one block of sixty-four".utf8), key: key, nonce: nonce)), "2b254baacaa7096c74ba6aa73b4fadf763cdeda859ddee88c4dd47f540ea8f385cdf4c8786d42275c12c21fb6cedaced880e9a7c6f56bb9290646e426c7cb302e1fec16c77a64a3023882724a8c2ff0a30ab2102ba5968fed1ee71d22fad88b336fbe264ccdf1464b2e8e05f0c9fc8a095bc9b")
        XCTAssertEqual(hex(SealedBox.hsalsa(bytes("2ffe325b2a26611bf1911325d4a62b33749b8f350d0e88ba91e316acaae66554"), [UInt8](repeating: 0, count: 16))), "39f1877b744c437661c4ae43211a18f46ea1f91a6866ee3472cad64130ea63ef")
    }

    #if canImport(CryptoKit)
    func testOnlyTheOwnerOpensASecret() throws {
        let owner = Curve25519.KeyAgreement.PrivateKey(), locked = [UInt8](try SealedBox.seal(Data("hunter2".utf8), for: owner.publicKey.rawRepresentation))
        XCTAssertEqual(locked.count, 7 + 48)
        let sender = Array(locked[0..<32]), shared = try owner.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(sender))).withUnsafeBytes { [UInt8]($0) }
        let nonce = SealedBox.blake2b(sender + [UInt8](owner.publicKey.rawRepresentation), length: 24)
        let pad = SealedBox.stream(SealedBox.hsalsa(shared, [UInt8](repeating: 0, count: 16)), nonce, count: 39)
        XCTAssertEqual(String(decoding: zip(locked[48...], pad[32...]).map { $0 ^ $1 }, as: UTF8.self), "hunter2")
    }
    #endif
}
