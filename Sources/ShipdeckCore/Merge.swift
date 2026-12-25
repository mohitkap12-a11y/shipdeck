import Foundation

/// A stretch of a merged file: agreed text, or two versions that a person has to choose between.
public enum MergePart: Hashable, Sendable {
    case same([String])
    case conflict(MergeConflict)
}

public struct MergeConflict: Hashable, Sendable {
    /// The pull request's branch.
    public var ours: [String]
    /// Before either side changed it.
    public var before: [String]
    /// The branch it merges into.
    public var theirs: [String]
    public init(ours: [String], before: [String], theirs: [String]) { self.ours = ours; self.before = before; self.theirs = theirs }
}

/// Merges two versions of a text that started from the same one, by the rules git uses: changes in different places are
/// both kept, the same change on both sides counts once, and changes that overlap or touch are a conflict.
public enum Merge {
    public static func texts(ours: String, before: String?, theirs: String) -> [MergePart] {
        let a = ours.components(separatedBy: "\n"), b = theirs.components(separatedBy: "\n")
        // Added on both sides: whatever the two share is agreed, the rest is not.
        guard let before else { return split(a, b) }
        return lines(ours: a, before: before.components(separatedBy: "\n"), theirs: b)
    }

    static func lines(ours: [String], before: [String], theirs: [String]) -> [MergePart] {
        let left = changes(before, ours), right = changes(before, theirs)
        var out: [MergePart] = [], at = 0, l = 0, r = 0
        // How far each side has moved against the common text so far.
        var leftShift = 0, rightShift = 0

        func same(_ text: ArraySlice<String>) {
            guard !text.isEmpty else { return }
            if case .same(let last)? = out.last { out[out.count - 1] = .same(last + text) } else { out.append(.same(Array(text))) }
        }

        while l < left.count || r < right.count {
            let start = min(l < left.count ? left[l].old.lowerBound : .max, r < right.count ? right[r].old.lowerBound : .max)
            let firstL = l, firstR = r
            var end = start
            // Everything that overlaps or touches belongs to one decision.
            while true {
                if l < left.count, left[l].old.lowerBound <= end { end = max(end, left[l].old.upperBound); l += 1; continue }
                if r < right.count, right[r].old.lowerBound <= end { end = max(end, right[r].old.upperBound); r += 1; continue }
                break
            }
            same(before[at..<start])
            let leftEnd = left[firstL..<l].reduce(leftShift) { $0 + $1.new.count - $1.old.count }
            let rightEnd = right[firstR..<r].reduce(rightShift) { $0 + $1.new.count - $1.old.count }
            let a = ours[(start + leftShift)..<(end + leftEnd)], b = theirs[(start + rightShift)..<(end + rightEnd)]
            if firstR == r { same(a) } else if firstL == l { same(b) } else if a.elementsEqual(b) { same(a) } else {
                // Lines that both sides have at the edges are not in dispute.
                var head = 0, tail = 0
                while head < min(a.count, b.count), a[a.startIndex + head] == b[b.startIndex + head] { head += 1 }
                while tail < min(a.count, b.count) - head, a[a.endIndex - 1 - tail] == b[b.endIndex - 1 - tail] { tail += 1 }
                same(a.prefix(head))
                out.append(.conflict(MergeConflict(ours: Array(a.dropFirst(head).dropLast(tail)), before: Array(before[start..<end]), theirs: Array(b.dropFirst(head).dropLast(tail)))))
                same(a.suffix(tail))
            }
            leftShift = leftEnd
            rightShift = rightEnd
            at = end
        }
        same(before[at...])
        return out
    }

    private static func split(_ a: [String], _ b: [String]) -> [MergePart] {
        var out: [MergePart] = [], at = 0
        for c in changes(a, b) {
            if at < c.old.lowerBound { out.append(.same(Array(a[at..<c.old.lowerBound]))) }
            out.append(.conflict(MergeConflict(ours: Array(a[c.old]), before: [], theirs: Array(b[c.new]))))
            at = c.old.upperBound
        }
        if at < a.count { out.append(.same(Array(a[at...]))) }
        return out
    }

    // MARK: Differences

    struct Change: Equatable { var old: Range<Int>; var new: Range<Int> }

    /// The places where `new` differs from `old`, in order. Lines between them are equal.
    static func changes(_ old: [String], _ new: [String]) -> [Change] {
        var numbers: [String: Int] = [:]
        func number(_ s: String) -> Int { if let n = numbers[s] { return n }; let n = numbers.count; numbers[s] = n; return n }
        let a = old.map(number), b = new.map(number)
        var pairs: [(Int, Int)] = []
        match(a, 0..<a.count, b, 0..<b.count, &pairs)
        var out: [Change] = [], i = 0, j = 0
        for (x, y) in pairs + [(a.count, b.count)] {
            if i < x || j < y { out.append(Change(old: i..<x, new: j..<y)) }
            i = x + 1
            j = y + 1
        }
        return out
    }

    /// Finds equal lines, in order. Lines that occur once on both sides are the anchors; between them it looks closely.
    private static func match(_ a: [Int], _ ra: Range<Int>, _ b: [Int], _ rb: Range<Int>, _ out: inout [(Int, Int)]) {
        var lo = (ra.lowerBound, rb.lowerBound), hi = (ra.upperBound, rb.upperBound)
        while lo.0 < hi.0, lo.1 < hi.1, a[lo.0] == b[lo.1] { out.append(lo); lo = (lo.0 + 1, lo.1 + 1) }
        var tail: [(Int, Int)] = []
        while lo.0 < hi.0, lo.1 < hi.1, a[hi.0 - 1] == b[hi.1 - 1] { hi = (hi.0 - 1, hi.1 - 1); tail.append(hi) }
        defer { out += tail.reversed() }
        guard lo.0 < hi.0, lo.1 < hi.1 else { return }

        if let close = shortest(a, lo.0..<hi.0, b, lo.1..<hi.1) { out += close; return }

        var seen: [Int: (a: Int, na: Int, b: Int, nb: Int)] = [:]
        for i in lo.0..<hi.0 { let s = seen[a[i]] ?? (0, 0, 0, 0); seen[a[i]] = (i, s.na + 1, s.b, s.nb) }
        for j in lo.1..<hi.1 { let s = seen[b[j]] ?? (0, 0, 0, 0); seen[b[j]] = (s.a, s.na, j, s.nb + 1) }
        let once = seen.values.filter { $0.na == 1 && $0.nb == 1 }.map { ($0.a, $0.b) }.sorted { $0.0 < $1.0 }
        // The longest run of anchors that is in order on both sides.
        var piles: [Int] = [], back = [Int](repeating: -1, count: once.count)
        for (k, p) in once.enumerated() {
            var l = 0, h = piles.count
            while l < h { let m = (l + h) / 2; if once[piles[m]].1 < p.1 { l = m + 1 } else { h = m } }
            if l > 0 { back[k] = piles[l - 1] }
            if l == piles.count { piles.append(k) } else { piles[l] = k }
        }
        guard var k = piles.last else { return }
        var anchors: [(Int, Int)] = []
        while k >= 0 { anchors.append(once[k]); k = back[k] }
        var from = lo
        for p in anchors.reversed() {
            match(a, from.0..<p.0, b, from.1..<p.1, &out)
            out.append(p)
            from = (p.0 + 1, p.1 + 1)
        }
        match(a, from.0..<hi.0, b, from.1..<hi.1, &out)
    }

    /// Myers' shortest edit. Gives up on texts that differ a lot, where it would need too much time.
    private static func shortest(_ a: [Int], _ ra: Range<Int>, _ b: [Int], _ rb: Range<Int>) -> [(Int, Int)]? {
        let n = ra.count, m = rb.count, limit = min(n + m, 1200)
        var v = [Int](repeating: 0, count: 2 * limit + 3), trace: [[Int]] = []
        let mid = limit + 1
        for d in 0...limit {
            trace.append(Array(v[(mid - d - 1)...(mid + d + 1)]))
            for k in stride(from: -d, through: d, by: 2) {
                var x = k == -d || (k != d && v[mid + k - 1] < v[mid + k + 1]) ? v[mid + k + 1] : v[mid + k - 1] + 1
                var y = x - k
                while x < n, y < m, x >= 0, y >= 0, a[ra.lowerBound + x] == b[rb.lowerBound + y] { x += 1; y += 1 }
                v[mid + k] = x
                guard x >= n, y >= m else { continue }
                var out: [(Int, Int)] = []
                (x, y) = (n, m)
                for e in stride(from: d, through: 0, by: -1) {
                    let w = trace[e], c = e + 1, k = x - y
                    let down = k == -e || (k != e && w[c + k - 1] < w[c + k + 1])
                    let px = e == 0 ? 0 : down ? w[c + k + 1] : w[c + k - 1], py = e == 0 ? 0 : px - (down ? k + 1 : k - 1)
                    while x > px, y > py { x -= 1; y -= 1; out.append((ra.lowerBound + x, rb.lowerBound + y)); if e > 0, x == (down ? px : px + 1) { break } }
                    x = px
                    y = py
                }
                return out.reversed()
            }
        }
        return nil
    }
}

// MARK: - Whole repositories

/// What git keeps for a path: a file's text by its hash, and whether it can be run.
public struct TreeEntry: Hashable, Sendable {
    public var mode: String
    public var kind: String
    public var sha: String
    public init(mode: String = "100644", kind: String = "blob", sha: String) { self.mode = mode; self.kind = kind; self.sha = sha }
}

/// What a path becomes in the merged version.
public enum MergeResult: Hashable, Sendable {
    case text(String, mode: String)
    case take(TreeEntry)
    case delete
}

/// A file that needs a person.
public struct ConflictFile: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        case text([MergePart], mode: String)
        /// One side changed the file, the other deleted it.
        case deleted(byOurs: Bool, kept: TreeEntry, text: String?)
        /// Not text, so only one side can win.
        case whole(ours: TreeEntry, theirs: TreeEntry)
    }
    public var path: String
    /// The name before one side renamed it.
    public var oldPath: String?
    /// Where the other side moved the same file.
    public var otherPath: String?
    public var kind: Kind
    public var id: String { path }
    public init(path: String, oldPath: String? = nil, otherPath: String? = nil, kind: Kind) { self.path = path; self.oldPath = oldPath; self.otherPath = otherPath; self.kind = kind }
}

public struct MergePlan: Hashable, Sendable {
    public var branch: String
    public var base: String
    public var branchSHA: String
    public var baseSHA: String
    public var branchTree: String
    /// Differences to the branch that need nobody.
    public var settled: [String: MergeResult]
    /// Files both sides changed and that still fit together.
    public var combined: [String]
    public var conflicts: [ConflictFile]

    public init(branch: String, base: String, branchSHA: String, baseSHA: String, branchTree: String, settled: [String: MergeResult], combined: [String], conflicts: [ConflictFile]) {
        self.branch = branch
        self.base = base
        self.branchSHA = branchSHA
        self.baseSHA = baseSHA
        self.branchTree = branchTree
        self.settled = settled
        self.combined = combined
        self.conflicts = conflicts
    }
}

extension Merge {
    public typealias Tree = [String: TreeEntry]

    /// Compares the three versions of a repository path by path, and reads only the files that both sides changed.
    public static func trees(
        ours: Tree, before: Tree, theirs: Tree, read: @escaping @Sendable (String) async throws -> Data
    ) async throws -> (settled: [String: MergeResult], combined: [String], conflicts: [ConflictFile]) {
        var settled: [String: MergeResult] = [:], both: [String] = [], halves: [String] = []
        for path in Set(ours.keys).union(theirs.keys).union(before.keys) {
            let o = ours[path], b = before[path], t = theirs[path]
            if o == t || t == b { continue }
            if o == b { settled[path] = t.map(MergeResult.take) ?? .delete } else if o != nil, t != nil { both.append(path) } else { halves.append(path) }
        }

        let blobs = Blobs(read)
        @Sendable func text(_ sha: String) async throws -> String? {
            let data = try await blobs.data(sha)
            return data.contains(0) ? nil : String(data: data, encoding: .utf8)
        }
        struct Outcome: Sendable { var path: String; var kind: ConflictFile.Kind?; var clean: MergeResult? }
        @Sendable func combine(_ path: String, _ o: TreeEntry, _ b: TreeEntry?, _ t: TreeEntry) async throws -> Outcome {
            let mode = o.mode == b?.mode ? t.mode : o.mode
            if o.sha == t.sha || t.sha == b?.sha { return Outcome(path: path, clean: .take(TreeEntry(mode: mode, kind: o.kind, sha: o.sha))) }
            if o.sha == b?.sha { return Outcome(path: path, clean: .take(TreeEntry(mode: mode, kind: t.kind, sha: t.sha))) }
            // Links and submodules hold an address, which can't be mixed.
            guard o.kind == "blob", t.kind == "blob", o.mode != "120000", t.mode != "120000" else { return Outcome(path: path, kind: .whole(ours: o, theirs: t)) }
            async let first = text(o.sha)
            async let second = text(t.sha)
            async let third = b?.kind == "blob" ? text(b!.sha) : nil
            guard let x = try await first, let y = try await second else { _ = try await third; return Outcome(path: path, kind: .whole(ours: o, theirs: t)) }
            let z = try await third
            if let b, b.kind == "blob", z == nil { return Outcome(path: path, kind: .whole(ours: o, theirs: t)) }
            let parts = texts(ours: x, before: z, theirs: y)
            if let whole = agreed(parts) { return Outcome(path: path, clean: .text(whole, mode: mode)) }
            return Outcome(path: path, kind: .text(parts, mode: mode))
        }

        var conflicts: [ConflictFile] = [], combined: [String] = []
        func keep(_ x: Outcome, oldPath: String? = nil) {
            if let kind = x.kind { conflicts.append(ConflictFile(path: x.path, oldPath: oldPath, kind: kind)) }
            if let clean = x.clean {
                if case .text = clean { combined.append(x.path) }
                // Equal to the branch already: nothing to write.
                if case .take(let e) = clean, e == ours[x.path] { settled[x.path] = nil } else { settled[x.path] = clean }
            }
        }

        // Gone on both sides: each may have moved the file somewhere.
        var gone = before.keys.filter { ours[$0] == nil && theirs[$0] == nil && before[$0]?.kind == "blob" }.sorted()
        var origins: [String: TreeEntry] = [:]
        let twins = both.filter { before[$0] == nil }
        if !twins.isEmpty {
            for path in gone {
                guard let b = before[path], let target = try await renamed(path, b, twins.filter { origins[$0] == nil }, ours, read: text) else { continue }
                origins[target] = b
                gone.removeAll { $0 == path }
            }
        }

        // A few at a time, so that many files don't run into GitHub's limits.
        var rest = both.sorted()[...]
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            func add() { if let p = rest.popFirst(), let o = ours[p], let t = theirs[p] { let b = before[p] ?? origins[p]; group.addTask { try await combine(p, o, b, t) } } }
            for _ in 0..<5 { add() }
            while let x = try await group.next() { keep(x); add() }
        }

        // Changed on one side and gone on the other. A renamed file takes the change along; a deleted one is a question.
        var taken: Set<String> = []
        for path in halves.sorted() {
            guard let b = before[path] else { continue }
            let byOurs = ours[path] == nil
            guard let kept = ours[path] ?? theirs[path] else { continue }
            let side = byOurs ? ours : theirs, other = byOurs ? theirs : ours
            if let target = try await renamed(path, b, fresh(side, other, taken), side, read: text), let moved = side[target] {
                taken.insert(target)
                let x = byOurs ? try await combine(target, moved, b, kept) : try await combine(target, kept, b, moved)
                keep(x, oldPath: path)
                if !byOurs { settled[path] = .delete; if x.kind != nil { settled[target] = nil } }
                continue
            }
            let words = kept.kind == "blob" ? try await text(kept.sha) : nil
            conflicts.append(ConflictFile(path: path, kind: .deleted(byOurs: byOurs, kept: kept, text: words)))
        }
        for path in gone {
            guard let b = before[path] else { continue }
            let p = try await renamed(path, b, fresh(ours, theirs, taken), ours, read: text), q = try await renamed(path, b, fresh(theirs, ours, taken), theirs, read: text)
            if let p, let kept = ours[p] {
                taken.insert(p)
                conflicts.append(ConflictFile(path: p, oldPath: path, otherPath: q, kind: .deleted(byOurs: false, kept: kept, text: try await text(kept.sha))))
            }
            if let q, let kept = theirs[q] {
                taken.insert(q)
                settled[q] = nil
                conflicts.append(ConflictFile(path: q, oldPath: path, otherPath: p, kind: .deleted(byOurs: true, kept: kept, text: try await text(kept.sha))))
            }
        }
        return (settled, combined.sorted(), conflicts.sorted { $0.path < $1.path })

        /// Files only one side has, and that are not accounted for yet.
        func fresh(_ side: Tree, _ other: Tree, _ taken: Set<String>) -> [String] { side.keys.filter { before[$0] == nil && other[$0] == nil && !taken.contains($0) && side[$0]?.kind == "blob" } }
    }

    /// Reads every file once, however often it is compared.
    private actor Blobs {
        private let read: @Sendable (String) async throws -> Data
        private var known: [String: Data] = [:]
        init(_ read: @escaping @Sendable (String) async throws -> Data) { self.read = read }
        func data(_ sha: String) async throws -> Data {
            if let hit = known[sha] { return hit }
            let data = try await read(sha)
            known[sha] = data
            return data
        }
    }

    /// The new name of a file that is gone: the same content, or at least half of its lines, somewhere new.
    private static func renamed(_ path: String, _ before: TreeEntry, _ new: [String], _ tree: Tree, read: (String) async throws -> String?) async throws -> String? {
        func name(_ p: String) -> Substring { p.split(separator: "/").last ?? "" }
        func ending(_ p: String) -> Substring { name(p).split(separator: ".").last ?? "" }
        if let exact = new.filter({ tree[$0]?.sha == before.sha }).min(by: { (name($0) == name(path) ? 0 : 1, $0) < (name($1) == name(path) ? 0 : 1, $1) }) { return exact }
        let near = new.filter { name($0) == name(path) || ending($0) == ending(path) }.sorted { (name($0) == name(path) ? 0 : 1, $0) < (name($1) == name(path) ? 0 : 1, $1) }.prefix(12)
        guard !near.isEmpty, let old = try await read(before.sha) else { return nil }
        var best: (String, Double)?
        for p in near {
            guard let sha = tree[p]?.sha, let text = try await read(sha) else { continue }
            let score = likeness(old, text)
            if score >= 0.5, score > best?.1 ?? 0 { best = (p, score) }
        }
        return best?.0
    }

    static func likeness(_ a: String, _ b: String) -> Double {
        let x = a.split(separator: "\n"), y = b.split(separator: "\n")
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var counts: [Substring: Int] = [:]
        for l in x { counts[l, default: 0] += 1 }
        var shared = 0
        for l in y { if let n = counts[l], n > 0 { shared += 1; counts[l] = n - 1 } }
        return Double(shared) / Double(max(x.count, y.count))
    }

    /// The whole text, when nothing is in dispute.
    public static func agreed(_ parts: [MergePart]) -> String? {
        var all: [String] = []
        for part in parts { if case .same(let lines) = part { all += lines } else { return nil } }
        return all.joined(separator: "\n")
    }
}
