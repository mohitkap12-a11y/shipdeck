import Foundation

/// A line, and the parts of it that differ from its counterpart.
public struct MarkedLine: Hashable, Sendable {
    public var text: String
    /// Character offsets. Empty when the line has no counterpart, or shares too little with it to point at single words.
    public var marks: [Range<Int>]
    public init(_ text: String, _ marks: [Range<Int>] = []) { self.text = text; self.marks = marks }
}

/// Two versions of a line next to each other. One side is nil when only the other has the line.
public struct LinePair: Hashable, Sendable {
    public var left: MarkedLine?
    public var right: MarkedLine?
    public var isSame: Bool { left != nil && left?.text == right?.text }
}

/// Finds exactly what differs between two versions of the same lines, down to the word.
public enum Words {
    static func split(_ line: String) -> [String] {
        func kind(_ c: Character) -> Int { c.isLetter || c.isNumber || c == "_" ? 0 : c.isWhitespace ? 1 : 2 }
        var out: [String] = [], last = 2
        for c in line {
            let k = kind(c)
            if k == last, k != 2, !out.isEmpty { out[out.count - 1].append(c) } else { out.append(String(c)) }
            last = k
        }
        return out
    }

    private static func isSpace(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }

    /// How much two lines share, from 0 to 1, whatever the order. Spaces do not count.
    static func likeness(_ a: [String], _ b: [String]) -> Double {
        let a = a.filter { !isSpace($0) }, b = b.filter { !isSpace($0) }
        if a.isEmpty || b.isEmpty { return a.isEmpty && b.isEmpty ? 1 : 0 }
        var left: [String: Int] = [:], shared = 0, all = 0
        for s in a { left[s, default: 0] += 1; all += s.count }
        for s in b { all += s.count; if let n = left[s], n > 0 { left[s] = n - 1; shared += s.count } }
        return Double(2 * shared) / Double(all)
    }

    /// What differs between two lines, on each of them.
    static func marks(_ a: [String], _ b: [String]) -> ([Range<Int>], [Range<Int>]) {
        func ranges(_ words: [String], _ changed: [Range<Int>]) -> [Range<Int>] {
            var starts = [0]
            for w in words { starts.append(starts[starts.count - 1] + w.count) }
            var out: [Range<Int>] = [], end = 0
            for r in changed where !r.isEmpty {
                // Two changed words with only a space between them read as one change.
                if !out.isEmpty, end < r.lowerBound, words[end..<r.lowerBound].allSatisfy(isSpace) { out[out.count - 1] = out[out.count - 1].lowerBound..<starts[r.upperBound] } else { out.append(starts[r.lowerBound]..<starts[r.upperBound]) }
                end = r.upperBound
            }
            return out
        }
        let changes = Merge.changes(a, b)
        return (ranges(a, changes.map(\.old)), ranges(b, changes.map(\.new)))
    }

    /// Lines the versions up: equal lines first, then the most similar ones, then whatever is left in order.
    public static func pairs(_ left: [String], _ right: [String]) -> [LinePair] {
        var out: [LinePair] = [], at = 0
        for change in Merge.changes(left, right) + [Merge.Change(old: left.count..<left.count, new: right.count..<right.count)] {
            while at < change.old.lowerBound { out.append(LinePair(left: MarkedLine(left[at]), right: MarkedLine(left[at]))); at += 1 }
            out += block(Array(left[change.old]), Array(right[change.new]))
            at = change.old.upperBound
        }
        return out
    }

    private static func block(_ a: [String], _ b: [String]) -> [LinePair] {
        // Long lines are data or generated code, where single words say little and cost a lot.
        func words(_ line: String) -> [String] { line.utf8.count > 2000 ? [line] : split(line) }
        let n = a.count, m = b.count, wa = a.map(words), wb = b.map(words), enough = 0.45
        var similar: [(Int, Int)] = []
        if n > 0, m > 0, n * m <= 1600 {
            var score = [[Double]](repeating: [Double](repeating: 0, count: m), count: n), best = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
            for i in 0..<n { for j in 0..<m { let s = likeness(wa[i], wb[j]); score[i][j] = s >= enough ? s : 0 } }
            for i in stride(from: n - 1, through: 0, by: -1) { for j in stride(from: m - 1, through: 0, by: -1) {
                best[i][j] = max(best[i + 1][j], best[i][j + 1], score[i][j] > 0 ? score[i][j] + best[i + 1][j + 1] : 0)
            } }
            var i = 0, j = 0
            while i < n, j < m {
                if score[i][j] > 0, best[i][j] == score[i][j] + best[i + 1][j + 1] { similar.append((i, j)); i += 1; j += 1 } else if best[i][j] == best[i + 1][j] { i += 1 } else { j += 1 }
            }
        }
        var out: [LinePair] = [], i = 0, j = 0
        for (x, y) in similar + [(n, m)] {
            while i < x || j < y {
                var pair = LinePair(left: i < x ? MarkedLine(a[i]) : nil, right: j < y ? MarkedLine(b[j]) : nil)
                if i < x, j < y, likeness(wa[i], wb[j]) >= enough { (pair.left!.marks, pair.right!.marks) = marks(wa[i], wb[j]) }
                out.append(pair)
                i = min(i + 1, x)
                j = min(j + 1, y)
            }
            guard x < n, y < m else { break }
            let (l, r) = marks(wa[x], wb[y])
            out.append(LinePair(left: MarkedLine(a[x], l), right: MarkedLine(b[y], r)))
            i = x + 1
            j = y + 1
        }
        return out
    }

    /// The original lines, with what each of the versions changed or removed. The Bool says whether a line was touched at all.
    public static func touched(_ before: [String], by versions: [[String]]) -> [(line: MarkedLine, isTouched: Bool)] {
        var out = before.map { (line: MarkedLine($0), isTouched: false) }, whole = Set<Int>()
        for version in versions {
            var at = 0
            for pair in pairs(before, version) {
                guard let line = pair.left else { continue }
                if !pair.isSame {
                    out[at].isTouched = true
                    if line.marks.isEmpty, pair.right?.marks.isEmpty ?? true { whole.insert(at) }
                    out[at].line.marks += line.marks
                }
                at += 1
            }
        }
        for i in out.indices { out[i].line.marks = whole.contains(i) ? [] : joined(out[i].line.marks) }
        return out
    }

    private static func joined(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for r in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, r.lowerBound <= last.upperBound { out[out.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound) } else { out.append(r) }
        }
        return out
    }
}
