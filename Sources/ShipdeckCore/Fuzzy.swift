import Foundation

/// Finds what someone means from a few letters, such as "mpr" for "macpeek-remote".
public enum Fuzzy {
    public struct Match: Equatable, Sendable {
        public var score: Int
        /// Character offsets of the letters that matched.
        public var hits: [Int]
    }

    /// Every word of the query has to be in the text, in any order. nil when one is not.
    public static func match(_ query: String, _ text: String) -> Match? {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return Match(score: 0, hits: []) }
        let original = Array(text), lower = original.map { Character($0.lowercased().first.map(String.init) ?? String($0)) }
        var score = 0, hits = Set<Int>()
        for word in words {
            guard let hit = one(Array(word), lower, original) else { return nil }
            score += hit.score
            hits.formUnion(hit.hits)
        }
        // Of two texts that match equally well, the shorter one is meant more often.
        return Match(score: score * 100 - min(lower.count, 99), hits: hits.sorted())
    }

    private static func starts(_ i: Int, _ text: [Character]) -> Bool {
        guard i > 0 else { return true }
        let before = text[i - 1], here = text[i]
        return !(before.isLetter || before.isNumber) || (before.isLowercase && here.isUppercase) || (before.isLetter && here.isNumber)
    }

    private static func one(_ word: [Character], _ text: [Character], _ original: [Character]) -> Match? {
        guard !word.isEmpty, word.count <= text.count else { return nil }
        // The letters in a row are the best sign, above all at the start of a word.
        var best: Match?
        for i in 0...(text.count - word.count) where text[i] == word[0] && Array(text[i..<(i + word.count)]) == word {
            let score = 20 * word.count + (starts(i, original) ? 40 : 0) + (i == 0 ? 20 : 0) + (word.count == text.count ? 40 : 0)
            if score > best?.score ?? 0 { best = Match(score: score, hits: Array(i..<(i + word.count))) }
        }
        if let best { return best }
        // Else the letters may stand apart, but only from the start of one word to the start of another.
        var hits: [Int] = [], at = 0
        for c in word {
            let next = (at..<text.count).first { text[$0] == c && (starts($0, original) || $0 == (hits.last ?? -2) + 1) }
            guard let next else { return nil }
            hits.append(next)
            at = next + 1
        }
        return Match(score: 10 * word.count + (hits[0] == 0 ? 10 : 0), hits: hits)
    }
}
