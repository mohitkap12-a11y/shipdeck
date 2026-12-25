import XCTest
@testable import ShipdeckCore

final class MergeTests: XCTestCase {
    private func merge(_ a: String, _ b: String?, _ c: String) -> [MergePart] { Merge.texts(ours: a, before: b, theirs: c) }

    func testKeepsChangesInDifferentPlaces() {
        XCTAssertEqual(Merge.agreed(merge("1\nA\n3\n4\n5", "1\n2\n3\n4\n5", "1\n2\n3\n4\nE\n6")), "1\nA\n3\n4\nE\n6")
        XCTAssertEqual(Merge.agreed(merge("same", "old", "same")), "same")
        XCTAssertEqual(Merge.agreed(merge("a\nb\n", "a\n", "a\n")), "a\nb\n")
    }

    func testOverlapsAreConflictsWithoutTheSharedEdges() {
        XCTAssertEqual(merge("1\nx\nours\ny\n5", "1\n2\n5", "1\nx\ntheirs\ny\n5"), [
            .same(["1", "x"]), .conflict(MergeConflict(ours: ["ours"], before: ["2"], theirs: ["theirs"])), .same(["y", "5"]),
        ])
        // Touching changes are a question too, as in git.
        XCTAssertNil(Merge.agreed(merge("A\nb\nc", "a\nb\nc", "a\nB\nc")))
    }

    func testAddedOnBothSides() {
        XCTAssertEqual(merge("a\nb\nc", nil, "a\nx\nc"), [.same(["a"]), .conflict(MergeConflict(ours: ["b"], before: [], theirs: ["x"])), .same(["c"])])
    }

    // MARK: Against git itself

    private struct Dice: RandomNumberGenerator { var n: UInt64; mutating func next() -> UInt64 { n = n &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return n ^ (n >> 31) } }

    private func edit(_ lines: [String], _ tag: String, _ dice: inout Dice) -> [String] {
        var out = lines
        for i in 0..<Int.random(in: 0...4, using: &dice) {
            guard !out.isEmpty else { break }
            let at = Int.random(in: 0..<out.count, using: &dice)
            switch Int.random(in: 0..<3, using: &dice) {
            case 0: out[at] = "\(tag) \(i) \(at)"
            case 1: out.remove(at: at)
            default: out.insert(contentsOf: ["\(tag) new \(i)", "}"], at: at)
            }
        }
        return out
    }

    @discardableResult
    private func git(_ args: [String], in folder: URL) throws -> (code: Int32, text: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "init.defaultBranch=main", "-c", "commit.gpgsign=false"] + args
        p.currentDirectoryURL = folder
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func folder() throws -> URL {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: f) }
        guard (try? git(["--version"], in: f).code) == 0 else { throw XCTSkip("No git") }
        return f
    }

    /// Hundreds of invented edits: whenever both find a clean merge it is the same one, and they almost always agree on whether there is one.
    func testAgreesWithGitOnTexts() throws {
        let f = try folder()
        var dice = Dice(n: 42), clean = 0, differ = 0
        for round in 0..<400 {
            let base = (0..<Int.random(in: 3...30, using: &dice)).map { Int.random(in: 0..<5, using: &dice) == 0 ? "}" : "line \($0)" }
            let a = edit(base, "a", &dice), b = edit(base, "b", &dice)
            for (name, lines) in [("a", a), ("o", base), ("b", b)] { try (lines.joined(separator: "\n") + "\n").write(to: f.appendingPathComponent(name), atomically: true, encoding: .utf8) }
            let theirs = try git(["merge-file", "-p", "a", "o", "b"], in: f)
            let mine = Merge.agreed(Merge.texts(ours: a.joined(separator: "\n") + "\n", before: base.joined(separator: "\n") + "\n", theirs: b.joined(separator: "\n") + "\n"))
            if (mine != nil) != (theirs.code == 0) { differ += 1; continue }
            if let mine { clean += 1; XCTAssertEqual(mine, theirs.text, "round \(round)") }
        }
        print("MERGE \(clean) clean, \(differ) judged differently")
        XCTAssertGreaterThan(clean, 80)
        XCTAssertLessThan(differ, 12)
    }

    /// Whole repositories, with files that were changed, added, deleted and renamed.
    func testAgreesWithGitOnRepositories() async throws {
        var dice = Dice(n: 7), clean = 0, dirty = 0
        for round in 0..<60 {
            let f = try folder()
            func write(_ files: [String: [String]]) throws {
                for name in try FileManager.default.contentsOfDirectory(atPath: f.path) where name != ".git" { try FileManager.default.removeItem(at: f.appendingPathComponent(name)) }
                for (path, lines) in files {
                    let url = f.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
                }
            }
            let base = Dictionary(uniqueKeysWithValues: (0..<8).map { n in ("dir\(n % 3)/file\(n).txt", (0..<20).map { "file \(n) line \($0)" }) })
            func change(_ tag: String) -> [String: [String]] {
                var files = base
                for path in base.keys.sorted() {
                    switch Int.random(in: 0..<9, using: &dice) {
                    case 0...2: files[path] = edit(files[path]!, tag, &dice)
                    case 3: files[path] = nil
                    case 4: files["moved/\(tag)-\(path.split(separator: "/").last!)"] = edit(files[path]!, tag, &dice).prefix(30).map { $0 }; files[path] = nil
                    default: break
                    }
                }
                files["new-\(tag).txt"] = ["only \(tag)"]
                return files
            }
            try git(["init", "-q"], in: f)
            try write(base); try git(["add", "-A"], in: f); try git(["commit", "-qm", "base"], in: f)
            try git(["checkout", "-qb", "ours"], in: f); try write(change("a")); try git(["add", "-A"], in: f); try git(["commit", "-qm", "a"], in: f)
            try git(["checkout", "-qb", "theirs", "main"], in: f); try write(change("b")); try git(["add", "-A"], in: f); try git(["commit", "-qm", "b"], in: f)

            func tree(_ ref: String) throws -> Merge.Tree {
                var t: Merge.Tree = [:]
                for line in try git(["ls-tree", "-r", ref], in: f).text.split(separator: "\n") {
                    let p = line.split(separator: "\t", maxSplits: 1), m = p[0].split(separator: " ")
                    t[String(p[1])] = TreeEntry(mode: String(m[0]), kind: String(m[1]), sha: String(m[2]))
                }
                return t
            }
            let ours = try tree("ours")
            let mine = try await Merge.trees(ours: ours, before: try tree("main"), theirs: try tree("theirs")) { sha in Data(try self.git(["cat-file", "blob", sha], in: f).text.utf8) }
            let theirs = try git(["merge-tree", "--write-tree", "--name-only", "ours", "theirs"], in: f)
            guard theirs.code == 0 || theirs.code == 1 else { throw XCTSkip("This git has no merge-tree --write-tree") }
            // Never call something clean that git does not.
            if mine.conflicts.isEmpty { XCTAssertEqual(theirs.code, 0, "round \(round): \(theirs.text.suffix(400))") }
            guard mine.conflicts.isEmpty, theirs.code == 0 else { dirty += 1; continue }
            clean += 1
            var result: [String: String] = [:]
            for (path, e) in ours { result[path] = try git(["cat-file", "blob", e.sha], in: f).text }
            for (path, r) in mine.settled {
                switch r {
                case .text(let t, _): result[path] = t
                case .take(let e): result[path] = try git(["cat-file", "blob", e.sha], in: f).text
                case .delete: result[path] = nil
                }
            }
            var expected: [String: String] = [:]
            let sha = String(theirs.text.split(separator: "\n")[0])
            for (path, e) in try tree(sha) { expected[path] = try git(["cat-file", "blob", e.sha], in: f).text }
            XCTAssertEqual(result, expected, "round \(round)")
        }
        print("MERGE repositories: \(clean) clean, \(dirty) with conflicts")
        XCTAssertGreaterThan(clean, 0)
    }

    // MARK: Writing

    func testWritesOneMergeCommitWithBothParents() async throws {
        let hub = FakeGitHub()
        hub.on("POST", "/repos/me/demo/git/blobs", .init(body: #"{"sha":"blob"}"#))
        hub.on("POST", "/repos/me/demo/git/trees", .init(body: #"{"sha":"tree"}"#))
        hub.on("POST", "/repos/me/demo/git/commits", .init(body: #"{"sha":"commit"}"#))
        hub.on("PATCH", "/repos/me/demo/git/refs/heads/claude/x", .init(status: 422, body: #"{"message":"Update is not a fast forward"}"#))
        let plan = MergePlan(branch: "claude/x", base: "main", branchSHA: "a", baseSHA: "b", branchTree: "t", settled: ["gone.txt": .delete], combined: [], conflicts: [
            ConflictFile(path: "x.txt", kind: .text([], mode: "100755")), ConflictFile(path: "y.txt", kind: .deleted(byOurs: true, kept: TreeEntry(sha: "k"), text: "")),
        ])
        let client = GitHubClient(token: "t", transport: hub)
        do { try await client.commitMerge(repo(), plan, choices: ["x.txt": .text("new", mode: "100755")], message: "m"); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("y.txt")) }
        XCTAssertTrue(hub.requests.isEmpty, "Nothing is written while a conflict is open")
        do {
            try await client.commitMerge(repo(), plan, choices: ["x.txt": .text("new", mode: "100755"), "y.txt": .delete], message: "m")
            XCTFail()
        } catch { XCTAssertTrue(error.localizedDescription.contains("Someone pushed"), error.localizedDescription) }

        func body(_ i: Int) throws -> [String: Any] { try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(hub.requests[i].httpBody)) as? [String: Any]) }
        let entries = try XCTUnwrap(try body(1)["tree"] as? [[String: Any]])
        XCTAssertEqual(entries.compactMap { $0["path"] as? String }, ["gone.txt", "x.txt"])
        XCTAssertTrue(entries[0]["sha"] is NSNull)
        XCTAssertEqual(entries[1]["mode"] as? String, "100755")
        XCTAssertEqual(try body(2)["parents"] as? [String], ["a", "b"])
        XCTAssertEqual(try body(3)["force"] as? Bool, false)
    }
}
