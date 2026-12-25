import XCTest
@testable import ShipdeckCore

final class WordsTests: XCTestCase {
    private func marked(_ line: MarkedLine?) -> [String] {
        guard let line else { return [] }
        let c = Array(line.text)
        return line.marks.map { String(c[$0]) }
    }

    func testMarksTheWordsThatDiffer() {
        let p = Words.pairs(["let every = 5"], ["let every = 15"])
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(marked(p[0].left), ["5"])
        XCTAssertEqual(marked(p[0].right), ["15"])
        let q = Words.pairs(["send(.status)"], ["send(.status, to: device)"])
        XCTAssertEqual(marked(q[0].left), [])
        XCTAssertEqual(marked(q[0].right), [", to: device"])
        let e = Words.pairs(["a = \"é👩‍👩‍👧 old\""], ["a = \"é👩‍👩‍👧 new\""])
        XCTAssertEqual(marked(e[0].right), ["new"])
    }

    func testLinesUpMatchingLines() {
        let p = Words.pairs(["func a() {", "    run(1)", "}"], ["// Starts it", "func a() {", "    log()", "    run(2)", "}"])
        XCTAssertEqual(p.map { $0.left?.text }, [nil, "func a() {", nil, "    run(1)", "}"])
        XCTAssertEqual(p.map(\.isSame), [false, true, false, false, true])
        XCTAssertEqual(marked(p[3].right), ["2"])
        // Lines with nothing in common are different as a whole.
        XCTAssertEqual(Words.pairs(["import Foundation"], ["return x + 1"]), [LinePair(left: MarkedLine("import Foundation"), right: MarkedLine("return x + 1"))])
        XCTAssertEqual(Words.pairs([], ["x"]), [LinePair(left: nil, right: MarkedLine("x"))])
    }

    /// Without the marked words, both sides of a line must read the same, and no line may be lost.
    func testRandomLines() {
        var dice = Dice(seed: 7)
        let words = ["let", "a", "b", "=", " ", " ", "(", ")", "foo", "x1", ",", "é", "\t"]
        func line() -> String { (0..<Int.random(in: 0...12, using: &dice)).map { _ in words.randomElement(using: &dice)! }.joined() }
        for _ in 0..<500 {
            let a = (0..<Int.random(in: 0...8, using: &dice)).map { _ in line() }
            var b = a
            for _ in 0..<Int.random(in: 0...4, using: &dice) { if b.isEmpty || Bool.random(using: &dice) { b.insert(line(), at: Int.random(in: 0...b.count, using: &dice)) } else { b[Int.random(in: 0..<b.count, using: &dice)] += line() } }
            let p = Words.pairs(a, b)
            XCTAssertEqual(p.compactMap { $0.left?.text }, a)
            XCTAssertEqual(p.compactMap { $0.right?.text }, b)
            for pair in p {
                guard let l = pair.left, let r = pair.right, !l.marks.isEmpty || !r.marks.isEmpty else { continue }
                func rest(_ m: MarkedLine) -> String { String(m.text.enumerated().filter { i, c in !m.marks.contains { $0.contains(i) } && !c.isWhitespace }.map(\.element)) }
                XCTAssertEqual(rest(l), rest(r), "\(l) \(r)")
            }
            XCTAssertEqual(Words.touched(a, by: [b, a]).map(\.line.text), a)
        }
    }

    func testOriginalShowsWhatEitherSideChanged() {
        let t = Words.touched(["wait(5, slow)", "stop()"], by: [["wait(9, slow)", "stop()"], ["wait(5, fast)", "stop()"]])
        XCTAssertEqual(marked(t[0].line), ["5", "slow"])
        XCTAssertEqual(t.map(\.isTouched), [true, false])
    }

    func testDiffMarksWords() {
        let lines = Diff.parse("@@ -1,2 +1,3 @@\n-let a = 1\n-let b = 2\n+let a = 3\n+let b = 2 + a\n+done()")
        XCTAssertEqual(lines.map { marked(MarkedLine($0.text, $0.marks)) }, [[], ["1"], [], ["3"], [" + a"], []])
    }

    func testLongConflictsStayFast() {
        let a = (0..<4000).map { "let value\($0) = make(\($0), of: thing)" }, b = a.map { $0.replacingOccurrences(of: "make", with: "build") }
        let start = Date()
        XCTAssertEqual(Words.pairs(a, b).count, 4000)
        print("WORDS 4000 changed lines in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }

    private struct Dice: RandomNumberGenerator {
        var seed: UInt64
        init(seed: UInt64) { self.seed = seed }
        mutating func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed ^ (seed >> 29) }
    }
}
