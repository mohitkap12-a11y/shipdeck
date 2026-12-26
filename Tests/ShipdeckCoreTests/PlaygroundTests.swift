import XCTest
@testable import ShipdeckCore

/// Every change the app can make, made for real. Runs only in a throwaway repository: SHIPDECK_PLAYGROUND="owner/name".
/// Each step reports by itself, so one refusal does not hide the others.
final class PlaygroundTests: XCTestCase {
    private var failures: [String] = []

    private func step(_ name: String, _ work: () async throws -> Void) async {
        do { try await work(); print("PLAY ok    \(name)") } catch {
            print("PLAY FAIL  \(name): \(error.localizedDescription)")
            failures.append(name)
        }
    }

    private struct Wrong: LocalizedError { var errorDescription: String? }
    private func expect(_ fact: Bool, _ words: String) throws { if !fact { throw Wrong(errorDescription: words) } }

    /// GitHub does some work in the background. Asks again until it is done.
    private func soon(_ words: String, _ ready: () async throws -> Bool) async throws {
        for _ in 0..<30 { if try await ready() { return }; try await Task.sleep(for: .seconds(2)) }
        throw Wrong(errorDescription: "Still not so after a minute: \(words)")
    }

    func testEveryChange() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let token = env["SHIPDECK_LIVE_TOKEN"], !token.isEmpty, let place = env["SHIPDECK_PLAYGROUND"]?.split(separator: "/").map(String.init), place.count == 2 else { throw XCTSkip("No playground") }
        let c = GitHubClient(token: token)
        let r = Repo(accountID: "me@github.com", number: 1, owner: place[0], name: place[1], webURL: URL(string: "https://github.com/\(place[0])/\(place[1])")!)
        let run = env["GITHUB_RUN_ID"] ?? "0", branch = "play/\(run)"
        struct Ref: Decodable, Sendable { struct Object: Decodable, Sendable { var sha: String }; var object: Object }
        func pull(_ n: Int) async throws -> (PullRequest, PullDetail) { try await c.pull(r, n) }
        var number = 0

        await step("edit a file on a branch") {
            let head = try await c.get("\(r.path)/git/ref/heads/main", as: Ref.self).value.object.sha
            try await c.send("POST", "\(r.path)/git/refs", body: .object(["ref": .string("refs/heads/\(branch)"), "sha": .string(head)]))
            let file = try await c.file(r, "README.md", ref: branch)
            try await c.save(r, file, text: "# Playground\n\nRun \(run), é.\n", message: "Edit", branch: branch)
            let after = try await c.file(r, "README.md", ref: branch).text
            try self.expect(after?.contains("Run \(run), é.") == true, "the text is not there")
        }
        await step("refuse to save over a newer version") {
            let old = FileBody(path: "README.md", sha: "0000000000000000000000000000000000000000", data: Data())
            do { try await c.save(r, old, text: "lost", message: "Must fail", branch: branch) } catch is GitHubError { return }
            throw Wrong(errorDescription: "it was overwritten")
        }
        await step("open a pull request") {
            number = try await c.createPull(r, title: "Play \(run)", text: "First", from: branch, into: "main", draft: false)
            let text = try await pull(number).0.title
            try self.expect(text == "Play \(run)", "wrong title")
        }
        guard number > 0 else { XCTFail("No pull request to go on with"); return }

        await step("edit its title and text") {
            try await c.edit(r, number, title: "Play \(run), edited", text: "Second **text**")
            let (p, d) = try await pull(number)
            try self.expect(p.title.hasSuffix("edited") && d.html?.contains("<strong>text</strong>") == true, "not changed")
        }
        await step("set and clear labels") {
            try await c.setLabels(r, number, ["bug"])
            let on = try await pull(number).1.labels.map(\.name)
            try await c.setLabels(r, number, [])
            let off = try await pull(number).1.labels
            try self.expect(on == ["bug"] && off.isEmpty, "\(on), \(off)")
        }
        await step("assign and unassign") {
            try await c.assign(r, number, r.owner, on: true)
            let on = try await pull(number).1.assignees
            try await c.assign(r, number, r.owner, on: false)
            try self.expect(on == [r.owner], "\(on)")
        }
        await step("comment, edit, react and delete") {
            try await c.comment(r, number, text: "One")
            func mine() async throws -> TimelineItem? { try await c.conversation(r, number, isPull: true, commitAuthor: "").items.last { $0.kind == .comment } }
            guard let id = try await mine()?.commentID else { throw Wrong(errorDescription: "no comment") }
            try await c.editComment(r, id, text: "Two")
            try await c.react(r, number, comment: id, "rocket")
            let edited = try await mine()
            try self.expect(edited?.text?.contains("Two") == true || edited?.html?.contains("Two") == true, "not edited")
            try await c.deleteComment(r, id)
            let gone = try await mine()
            try self.expect(gone?.commentID != id, "still there")
        }
        await step("review with a comment on a line") {
            let p = try await pull(number).0
            try await c.review(r, p, .comment, text: "Looks fine", comments: [DraftComment(path: "README.md", line: 1, isOldSide: false, text: "Here")])
            let threads = try await c.threads(r, pull: number)
            try self.expect(threads.count == 1 && threads[0].comments.first?.text.contains("Here") == true, "\(threads.count) threads")
        }
        await step("comment on a line, reply and resolve") {
            let p = try await pull(number).0
            try await c.commentOnLine(r, p, DraftComment(path: "README.md", line: 3, isOldSide: false, text: "And here"))
            guard let thread = try await c.threads(r, pull: number).last, let first = thread.comments.first else { throw Wrong(errorDescription: "no thread") }
            try await c.reply(r, pull: number, to: first.id, text: "Reply")
            try await c.resolve(thread.id, true)
            let after = try await c.threads(r, pull: number).first { $0.id == thread.id }
            try self.expect(after?.comments.count == 2 && after?.isResolved == true, "\(after?.comments.count ?? 0) comments")
            try await c.resolve(thread.id, false)
        }
        await step("turn into a draft and back") {
            try await c.convertToDraft(try await pull(number).0)
            let draft = try await pull(number).0.state
            try await c.markReady(try await pull(number).0)
            let open = try await pull(number).0.state
            try self.expect(draft == .draft && open == .open, "\(draft), \(open)")
        }
        await step("bring the branch up to date") {
            try await c.send("PUT", "\(r.path)/contents/play/\(run).txt", body: .object(["message": .string("Main moves on"), "content": .string(Data("x".utf8).base64EncodedString()), "branch": .string("main")]))
            let before = try await pull(number).0
            try await c.updateBranch(r, before)
            try await self.soon("the branch has a merge commit") { try await pull(number).0.headSHA != before.headSHA }
        }
        await step("close and reopen") {
            try await c.setPull(r, number, open: false)
            let closed = try await pull(number).0.state
            try await c.setPull(r, number, open: true)
            let open = try await pull(number).0.state
            try self.expect(closed == .closed && open == .open, "\(closed), \(open)")
        }
        await step("merge and delete the branch") {
            try await self.soon("GitHub knows it can be merged") { try await pull(number).1.mergeable == true }
            try await c.merge(r, try await pull(number).0, method: .squash)
            let state = try await pull(number).0.state
            try self.expect(state == .merged, "\(state)")
            try await c.deleteBranch(r, branch)
            let left = try await c.branches(r).map(\.name)
            try self.expect(!left.contains(branch), "the branch is still there")
        }
        await step("open a pull request that reverts it") {
            let n = try await c.revert(try await pull(number).0)
            let p = try await pull(n).0
            try await c.setPull(r, n, open: false)
            try await c.deleteBranch(r, p.branch)
        }
        await step("open, edit, close and reopen an issue") {
            let n = try await c.createIssue(r, title: "Play \(run)", text: "Text", labels: ["bug"])
            try await c.edit(r, n, title: "Play \(run), edited")
            try await c.setIssue(r, n, open: false, notPlanned: true)
            let closed = try await c.issue(r, n).issue
            try await c.setIssue(r, n, open: true)
            let open = try await c.issue(r, n).issue
            try await c.setIssue(r, n, open: false)
            try self.expect(!closed.isOpen && closed.isNotPlanned && open.isOpen && open.title.hasSuffix("edited"), "wrong state")
        }
        await step("draft, publish and delete a release") {
            let tag = "v0.0.\(run)"
            try await c.createRelease(r, tag: tag, target: "main", name: "Play", text: "Text", writesNotes: true, draft: true, prerelease: true)
            guard let draft = try await c.releases(r).first(where: { $0.tag == tag }), draft.isDraft else { throw Wrong(errorDescription: "no draft") }
            try await c.publish(r, draft.id)
            let live = try await c.releases(r).first { $0.tag == tag }
            try await c.deleteRelease(r, draft.id)
            _ = try? await c.send("DELETE", "\(r.path)/git/refs/tags/\(tag)")
            try self.expect(live?.isDraft == false, "not published")
        }
        await step("run a workflow with inputs, then run it again") {
            guard let form = try await c.forms(r, ref: "main").first(where: { $0.workflow.path.hasSuffix("echo.yml") }) else { throw Wrong(errorDescription: "no echo.yml") }
            try self.expect(form.inputs.map(\.name) == ["word", "level", "loud"], "\(form.inputs.map(\.name))")
            try await c.start(r, workflow: form.id, ref: "main", inputs: ["word": "w\(run)", "level": "high", "loud": "true"])
            var made: WorkflowRun?
            try await self.soon("the run is done") {
                made = try await c.runs(r, workflow: form.id, page: 1).first
                return made.map { !$0.state.isLive } ?? false
            }
            guard let made else { return }
            let job = try await c.jobs(r, run: made.number).value.first
            let log = try await c.log(r, job: job?.id ?? 0).map(\.text).joined(separator: "\n")
            try self.expect(log.contains("w\(run) high true"), "the inputs did not arrive")
            try await c.rerunAll(r, run: made.number)
            try await self.soon("it runs again") { try await c.run(r, made.number).attempt == 2 }
            try? await c.cancel(r, run: made.number)
        }
        await step("offer a security policy and a license") {
            let mit = try await c.license("mit")
            for url in [try await c.addPolicy(to: r, text: "# Security\n", turnOnReports: false), try await c.addLicense(mit, to: r, year: "2026", holder: "Play")] {
                guard let n = url.flatMap({ Int($0.lastPathComponent) }) else { throw Wrong(errorDescription: "no pull request") }
                let files = try await c.files(r, pull: n).map(\.path), p = try await pull(n).0
                try await c.setPull(r, n, open: false)
                try await c.deleteBranch(r, p.branch)
                try self.expect(files == ["SECURITY.md"] || files == ["LICENSE"], "\(files)")
            }
        }
        XCTAssertEqual(failures, [])
    }
}
