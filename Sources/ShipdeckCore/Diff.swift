import Foundation

/// One line of a file's changes.
public struct DiffLine: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case hunk, same, added, removed, note }
    public var kind: Kind
    public var old: Int?
    public var new: Int?
    public var text: String
    /// Character offsets of the words that changed.
    public var marks: [Range<Int>] = []

    public init(_ kind: Kind, old: Int? = nil, new: Int? = nil, _ text: String) {
        self.kind = kind
        self.old = old
        self.new = new
        self.text = text
    }
}

public enum Diff {
    /// Reads the patch text GitHub sends for a file.
    public static func parse(_ patch: String) -> [DiffLine] {
        var out: [DiffLine] = [], old = 0, new = 0
        for line in patch.components(separatedBy: "\n") {
            if line.hasPrefix("@@") {
                if let m = line.firstMatch(of: #/^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/#) { old = Int(m.1) ?? 0; new = Int(m.2) ?? 0 }
                out.append(DiffLine(.hunk, line))
            } else if line.hasPrefix("+") {
                out.append(DiffLine(.added, new: new, String(line.dropFirst())))
                new += 1
            } else if line.hasPrefix("-") {
                out.append(DiffLine(.removed, old: old, String(line.dropFirst())))
                old += 1
            } else if line.hasPrefix("\\") {
                out.append(DiffLine(.note, String(line.dropFirst(2))))
            } else {
                out.append(DiffLine(.same, old: old, new: new, String(line.dropFirst())))
                old += 1
                new += 1
            }
        }
        mark(&out)
        return out
    }

    /// Where removed lines are followed by added ones, finds the words that changed.
    private static func mark(_ lines: inout [DiffLine]) {
        var i = 0
        while i < lines.count {
            guard lines[i].kind == .removed else { i += 1; continue }
            var removed: [Int] = [], added: [Int] = []
            while i < lines.count, lines[i].kind == .removed || lines[i].kind == .note { if lines[i].kind == .removed { removed.append(i) }; i += 1 }
            while i < lines.count, lines[i].kind == .added || lines[i].kind == .note { if lines[i].kind == .added { added.append(i) }; i += 1 }
            guard !added.isEmpty else { continue }
            var r = 0, a = 0
            for pair in Words.pairs(removed.map { lines[$0].text }, added.map { lines[$0].text }) {
                if let left = pair.left { lines[removed[r]].marks = left.marks; r += 1 }
                if let right = pair.right { lines[added[a]].marks = right.marks; a += 1 }
            }
        }
    }
}

/// A line of a job's log. A group's lines are folded under it.
public struct LogLine: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable { case plain, group, error, warning, command }
    public var id: Int
    public var kind: Kind
    public var text: String
    /// The number of the group line this one belongs to.
    public var group: Int?
}

public enum JobLog {
    public static func parse(_ log: String) -> [LogLine] {
        var out: [LogLine] = [], group: Int?
        for raw in log.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var line = raw
            if line.first == "\u{FEFF}" { line = line.dropFirst() }
            // Every line starts with the time it was written.
            if line.first?.isNumber == true, let space = line.firstIndex(of: " "), line[..<space].hasSuffix("Z") { line = line[line.index(after: space)...] }
            else if line.first?.isNumber == true, line.hasSuffix("Z"), line.contains("T"), line.count < 34 { line = "" }
            let text = LogExcerpt.stripColors(String(line))
            let id = out.count
            if text.hasPrefix("##[group]") {
                group = id
                out.append(LogLine(id: id, kind: .group, text: String(text.dropFirst(9))))
            } else if text.hasPrefix("##[endgroup]") {
                group = nil
            } else if text.hasPrefix("##[error]") {
                // An error must be visible even when it was written inside a group.
                out.append(LogLine(id: id, kind: .error, text: String(text.dropFirst(9))))
            } else if text.hasPrefix("##[warning]") {
                out.append(LogLine(id: id, kind: .warning, text: String(text.dropFirst(11)), group: group))
            } else if text.hasPrefix("[command]") {
                out.append(LogLine(id: id, kind: .command, text: String(text.dropFirst(9)), group: group))
            } else {
                out.append(LogLine(id: id, kind: .plain, text: text, group: group))
            }
        }
        while out.last?.text.isEmpty == true { out.removeLast() }
        return out
    }
}

/// Light coloring for files and diffs: comments, strings, numbers and the words most languages share.
public enum Syntax {
    private static let hash: Set<String> = ["py", "rb", "sh", "bash", "zsh", "yml", "yaml", "toml", "r", "pl", "makefile", "dockerfile", "gitignore", "conf", "cfg", "ini", "env", "ps1"]
    private static let slash: Set<String> = [
        "swift", "js", "jsx", "ts", "tsx", "mjs", "cjs", "c", "h", "cc", "cpp", "hpp", "m", "mm", "cs", "java", "kt", "kts", "go", "rs", "php", "scala", "dart", "css", "scss", "json", "jsonc", "astro", "vue", "svelte", "gradle",
    ]
    private static let words: Set<String> = [
        "abstract", "actor", "and", "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "crate", "def", "default", "defer", "del", "do", "elif", "else", "enum", "except", "export",
        "extends", "extension", "extern", "final", "finally", "fn", "for", "foreach", "from", "func", "function", "global", "guard", "if", "impl", "implements", "import", "in", "init", "inline", "interface", "internal",
        "is", "lambda", "let", "loop", "match", "mod", "mut", "namespace", "new", "not", "operator", "or", "override", "package", "pass", "private", "protected", "protocol", "pub", "public", "raise", "readonly", "ref", "return",
        "self", "static", "struct", "super", "switch", "template", "this", "throw", "throws", "trait", "try", "type", "typedef", "typename", "typeof", "union", "unsafe", "use", "using", "var", "virtual", "void", "where", "while", "with", "yield",
        "then", "fi", "done", "esac", "echo", "local", "set",
    ]
    private static let constants: Set<String> = ["true", "false", "nil", "null", "None", "True", "False", "undefined", "NULL"]

    public static func spans(_ line: String, path: String) -> [Span] {
        let name = (path.split(separator: "/").last ?? "").lowercased()
        let kind = name.contains(".") ? String(name.split(separator: ".").last ?? "") : name
        let isHash = hash.contains(kind), isSlash = slash.contains(kind)
        guard isHash || isSlash || kind == "sql" || kind == "lua", line.count < 600 else { return [Span(line)] }

        var out: [Span] = [], plain = "", rest = line[...]
        func flush() { if !plain.isEmpty { out.append(Span(plain)); plain = "" } }

        while let c = rest.first {
            if (isHash && c == "#") || (isSlash && (rest.hasPrefix("//") || rest.hasPrefix("/*"))) || (!isHash && !isSlash && rest.hasPrefix("--")),
               plain.isEmpty && out.isEmpty || plain.last?.isWhitespace ?? true || rest.hasPrefix("/*") {
                flush()
                out.append(Span(String(rest), tone: .comment))
                return out
            }
            if c == "\"" || c == "'" || c == "`" {
                var end = rest.index(after: rest.startIndex), isEscaped = false
                while end < rest.endIndex { let d = rest[end]; end = rest.index(after: end); if d == c, !isEscaped { break }; isEscaped = d == "\\" && !isEscaped }
                // An apostrophe in a sentence opens nothing.
                if c == "'", rest[..<end].last != "'" || rest[..<end].count < 2 { plain.append(c); rest = rest.dropFirst(); continue }
                flush()
                out.append(Span(String(rest[..<end]), tone: .string))
                rest = rest[end...]
            } else if c.isLetter || c == "_" || c == "@" {
                let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "@" }
                rest = rest[word.endIndex...]
                let tone: Span.Tone? = words.contains(String(word)) ? .keyword : constants.contains(String(word)) ? .constant : rest.first == "(" ? .name : nil
                if let tone, plain.last != "." || tone == .name { flush(); out.append(Span(String(word), tone: tone)) } else { plain += word }
            } else if c.isNumber, !(plain.last?.isLetter ?? false) {
                let number = rest.prefix { $0.isHexDigit || $0 == "." || $0 == "x" || $0 == "_" }
                flush()
                out.append(Span(String(number), tone: .constant))
                rest = rest[number.endIndex...]
            } else {
                plain.append(c)
                rest = rest.dropFirst()
            }
        }
        flush()
        return out
    }
}
