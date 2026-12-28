import Foundation

/// GitHub comments, taken apart into blocks that the app draws natively.
///
/// `HTMLReader` makes these from GitHub's own rendering. This reader works from the Markdown source, for text that GitHub
/// has not rendered yet: the preview of what you are writing, and a comment in the moment after it was sent.
///
/// Covers what people and bots write in pull requests: headings, lists, tasks, quotes, code, tables and folded
/// `<details>`, plus the bits of HTML that GitHub allows. Unknown HTML tags stay as text, so `Array<Int>` survives.
/// Text inside a block is still Markdown (bold, code, links), ready for `AttributedString`.
public indirect enum MarkdownBlock: Hashable, Sendable {
    public struct Item: Hashable, Sendable {
        public enum Marker: Hashable, Sendable { case bullet, number(Int), task(done: Bool) }
        public var marker: Marker
        public var depth: Int
        public var text: Rich

        public init(marker: Marker, depth: Int, text: Rich) {
            self.marker = marker
            self.depth = depth
            self.text = text
        }
    }

    case heading(Int, Rich)
    case paragraph(Rich)
    case list([Item])
    case code(Rich)
    case quote([MarkdownBlock])
    /// The header is empty when the table has none.
    case table(header: [Rich], rows: [[Rich]])
    case details(summary: Rich, [MarkdownBlock])
    case pictures([WebPicture])
    case rule
}

public enum Markdown {
    public static func parse(_ source: String) -> [MarkdownBlock] {
        var lines = prepare(source)[...]
        return blocks(&lines, inDetails: false)
    }

    // MARK: Files

    /// Joins lines that are only wrapped, the way GitHub shows a file. In comments GitHub keeps every line break instead,
    /// and so do `parse` and GitHub's preview.
    public static func unwrapped(_ source: String) -> String {
        var out: [String] = [], fence: String?, canGrow = false, isTable = false
        for line in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                out.append(line)
                if bare.hasPrefix(open), bare.allSatisfy({ $0 == open.first }) { fence = nil }
                continue
            }
            if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                fence = String(bare.prefix { $0 == bare.first })
                out.append(line)
                canGrow = false
                continue
            }
            if bare.isEmpty { isTable = false }
            if bare.contains("|"), bare.contains("-"), bare.allSatisfy({ "|-: \t".contains($0) }) { isTable = true }
            let isItem = item(line) != nil
            // Lines that start something of their own: a heading, a quote, HTML, a table, a rule or underline, the address of a link.
            let isOwn = bare.isEmpty || isTable || bare.first.map { "#>|<".contains($0) } == true || bare.wholeMatch(of: #/[-=*_ ]+/#) != nil || bare.wholeMatch(of: #/\[[^\]]+\]:\s.*/#) != nil
            if canGrow, !isOwn, !isItem, let last = out.last { out[out.count - 1] = last.replacing(#/\s+$/#, with: "") + " " + bare } else { out.append(line) }
            // Four spaces after an empty line are code, unless they belong to a list.
            let isCode = !isItem && line.hasPrefix("    ") && !canGrow && !out.dropLast().reversed().prefix(while: { $0.isEmpty || $0.first == " " || item($0) != nil }).contains { item($0) != nil }
            canGrow = !isOwn && !isCode && !line.hasSuffix("  ") && !line.hasSuffix("\\") && bare.range(of: "<br\\s*/?>$", options: [.regularExpression, .caseInsensitive]) == nil
        }
        return out.joined(separator: "\n")
    }

    // MARK: Before the blocks

    /// Removes comments and puts every block-level HTML tag on a line of its own. Code fences are left alone.
    private static func prepare(_ source: String) -> [String] {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = [], prose: [String] = [], tables: [String] = [], fence: String?

        func flush() {
            guard !prose.isEmpty else { return }
            var t = prose.joined(separator: "\n")
            prose = []
            t = t.replacing(#/<!--[\s\S]*?-->/#, with: "")
            // An HTML table goes to the HTML reader in one piece.
            t = t.replacing(#/(?i)<table\b[\s\S]*?</table>/#) { tables.append(String($0.0)); return "\n\n\u{1}\(tables.count - 1)\n\n" }
            // Definitions such as "[name]: address" are never shown.
            t = t.replacing(#/(?m)^ {0,3}\[[^\]\n]+\]:\s*\S.*$/#, with: "")
            t = t.replacing(#/(?i)<summary\b[^>]*>([\s\S]*?)</summary>/#) { "\n<summary>" + $0.1.replacing(#/\s+/#, with: " ") + "</summary>\n" }
            t = t.replacing(#/(?i)<details\b[^>]*>/#, with: "\n<details>\n").replacing(#/(?i)</details>/#, with: "\n</details>\n")
            t = t.replacing(#/(?i)<h([1-6])\b[^>]*>([\s\S]*?)</h[1-6]>/#) { "\n" + String(repeating: "#", count: Int($0.1) ?? 3) + " " + $0.2.replacing(#/\s+/#, with: " ") + "\n" }
            t = t.replacing(#/(?i)<hr\s*/?>/#, with: "\n\n---\n\n").replacing(#/(?i)<li\b[^>]*>\s*/#, with: "\n- ")
            t = t.replacing(#/(?i)</?(?:p|div|ul|ol|table|thead|tbody|center|picture)\b[^>]*>/#, with: "\n").replacing(#/(?i)</(?:li|tr)>/#, with: "\n")
            out += t.components(separatedBy: "\n").map { line in
                guard line.hasPrefix("\u{1}"), let i = Int(line.dropFirst()), tables.indices.contains(i) else { return line }
                return "\u{1}" + tables[i]
            }
        }

        for line in text.components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                out.append(line)
                if bare.hasPrefix(open), bare.allSatisfy({ $0 == open.first }) { fence = nil }
            } else if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                flush()
                fence = String(bare.prefix { $0 == bare.first })
                out.append(line)
            } else {
                prose.append(line)
            }
        }
        flush()
        return out
    }

    // MARK: Blocks

    private static func blocks(_ lines: inout ArraySlice<String>, inDetails: Bool) -> [MarkdownBlock] {
        var all: [MarkdownBlock] = [], words: [String] = []

        func endParagraph() {
            let text = inline(words.joined(separator: "\n"))
            if !text.isEmpty { all.append(.paragraph(.markdown(text))) }
            words = []
        }

        while let line = lines.first {
            let bare = line.trimmingCharacters(in: .whitespaces)

            if bare.hasPrefix("\u{1}") {
                endParagraph()
                all += HTMLReader.parse(String(bare.dropFirst()))
                lines.removeFirst()
            } else if bare == "</details>" {
                lines.removeFirst()
                if inDetails { endParagraph(); return all }
            } else if bare == "<details>" {
                endParagraph()
                lines.removeFirst()
                while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
                var summary = "Details"
                if let first = lines.first, let match = first.firstMatch(of: #/<summary>(.*)</summary>/#) {
                    summary = inline(String(match.1))
                    lines.removeFirst()
                }
                let inside = blocks(&lines, inDetails: true)
                all.append(.details(summary: .markdown(summary.isEmpty ? "Details" : summary), inside))
            } else if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                endParagraph()
                let mark = String(bare.prefix { $0 == bare.first }), indent = line.prefix { $0 == " " }.count
                lines.removeFirst()
                var code: [String] = []
                while let next = lines.first {
                    lines.removeFirst()
                    let end = next.trimmingCharacters(in: .whitespaces)
                    if end.hasPrefix(mark), end.allSatisfy({ $0 == mark.first }) { break }
                    code.append(String(next.dropFirst(min(indent, next.prefix { $0 == " " }.count))))
                }
                all.append(.code(.spans([Span(code.joined(separator: "\n"))])))
            } else if bare.isEmpty {
                endParagraph()
                lines.removeFirst()
            } else if let match = bare.wholeMatch(of: #/([#]{1,6})\s+(.*?)\s*[#]*/#) {
                endParagraph()
                all.append(.heading(match.1.count, .markdown(inline(String(match.2)))))
                lines.removeFirst()
            } else if bare.wholeMatch(of: #/(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,}/#) != nil {
                endParagraph()
                all.append(.rule)
                lines.removeFirst()
            } else if bare.hasPrefix(">") {
                endParagraph()
                var quoted: [String] = []
                while let next = lines.first?.trimmingCharacters(in: .whitespaces), next.hasPrefix(">") {
                    quoted.append(String(next.dropFirst(next.hasPrefix("> ") ? 2 : 1)))
                    lines.removeFirst()
                }
                // GitHub's alerts start with a line such as [!NOTE].
                if let first = quoted.first, let match = first.wholeMatch(of: #/\s*\[!(\w+)\]\s*/#) { quoted.replaceSubrange(0..<1, with: ["**\(match.1.capitalized)**", ""]) }
                var inside = quoted[...]
                all.append(.quote(blocks(&inside, inDetails: false)))
            } else if isTable(lines) {
                endParagraph()
                all.append(table(&lines))
            } else if item(line) != nil {
                endParagraph()
                all.append(list(&lines))
            } else {
                words.append(bare)
                lines.removeFirst()
            }
        }
        endParagraph()
        return all
    }

    private static func item(_ line: String) -> (indent: Int, marker: MarkdownBlock.Item.Marker, text: String)? {
        guard let match = line.wholeMatch(of: #/(\s*)(?:[-*+]|(\d{1,9})[.)])\s+(.*)/#) else { return nil }
        let indent = match.1.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let text = String(match.3)
        if let task = text.wholeMatch(of: #/\[([ xX])\]\s+(.*)/#) { return (indent, .task(done: task.1 != " "), String(task.2)) }
        return (indent, match.2.flatMap { Int($0) }.map { .number($0) } ?? .bullet, text)
    }

    private static func list(_ lines: inout ArraySlice<String>) -> MarkdownBlock {
        var items: [(marker: MarkdownBlock.Item.Marker, depth: Int, text: String)] = [], levels: [Int] = []
        while let line = lines.first {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if let next = item(line) {
                while let last = levels.last, next.indent < last { levels.removeLast() }
                if levels.isEmpty || next.indent > (levels.last ?? 0) + 1 { levels.append(next.indent) }
                items.append((next.marker, max(0, levels.count - 1), next.text))
            } else if bare.isEmpty {
                // A blank line inside a list only ends it when no item or indented text follows.
                guard let after = lines.dropFirst().first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), item(after) != nil else { break }
            } else if bare.hasPrefix("<") && (bare == "<details>" || bare == "</details>") || bare.hasPrefix("```") || bare.hasPrefix("~~~") || bare.hasPrefix("#") || bare.hasPrefix(">") {
                break
            } else {
                items[items.count - 1].text += "\n" + bare
            }
            lines.removeFirst()
        }
        return .list(items.map { .init(marker: $0.marker, depth: $0.depth, text: .markdown(inline($0.text))) })
    }

    private static func isTable(_ lines: ArraySlice<String>) -> Bool {
        guard let head = lines.first, head.contains("|"), let rule = lines.dropFirst().first?.trimmingCharacters(in: .whitespaces) else { return false }
        return rule.contains("-") && rule.contains("|") && rule.allSatisfy { "|-: \t".contains($0) }
    }

    private static func table(_ lines: inout ArraySlice<String>) -> MarkdownBlock {
        let header = cells(lines.removeFirst())
        lines.removeFirst()
        var rows: [[String]] = []
        while let line = lines.first, line.contains("|") {
            var row = Array(cells(line).prefix(header.count))
            while row.count < header.count { row.append("") }
            rows.append(row)
            lines.removeFirst()
        }
        return .table(header: header.map(Rich.markdown), rows: rows.map { $0.map(Rich.markdown) })
    }

    private static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|"), !row.hasSuffix("\\|") { row.removeLast() }
        var out: [String] = [], cell = "", isEscaped = false, isCode = false
        for c in row {
            if c == "|", !isEscaped, !isCode { out.append(cell); cell = ""; continue }
            if c == "|", isEscaped { cell.removeLast() }
            if c == "`", !isEscaped { isCode.toggle() }
            isEscaped = c == "\\" && !isEscaped
            cell.append(c)
        }
        out.append(cell)
        return out.map { inline($0.trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: Inside a line

    /// Turns inline HTML into Markdown and links bare addresses. Code spans stay as they are.
    static func inline(_ text: String) -> String {
        var out = "", rest = text[...]
        while let start = rest.firstIndex(of: "`") {
            let mark = rest[start...].prefix { $0 == "`" }
            guard let end = rest[mark.endIndex...].range(of: String(mark)) else { break }
            out += plain(String(rest[..<start])) + rest[start..<end.upperBound]
            rest = rest[end.upperBound...]
        }
        return (out + plain(String(rest))).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func plain(_ text: String) -> String {
        guard text.contains("<") || text.contains("![") || text.contains("http") else { return text }
        var t = text
        t = t.replacing(#/(?i)<img\b[^>]*>/#) { picture(String($0.0)) }
        t = t.replacing(#/!\[([^\]]*)\]\(\s*([^)\s]+)[^)]*\)/#) { "[\($0.1.isEmpty ? "Image" : String($0.1))](\($0.2))" }
        t = t.replacing(#/(?i)<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>/#) { match in
            // A picture inside a link became a link itself. Keep only its words.
            let words = match.2.replacing(#/\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }
            return words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "[\(words)](\(match.1))"
        }
        t = t.replacing(#/(?i)<relative-time\b[^>]*?datetime\s*=\s*["']([^"']+)["'][^>]*>[\s\S]*?</relative-time>/#) { day(String($0.1)) ?? String($0.1) }
        t = t.replacing(#/(?i)<br\s*/?>/#, with: "\n")
        t = t.replacing(#/(?i)<(?:strong|b)>\s*([\s\S]*?)\s*</(?:strong|b)>/#) { $0.1.isEmpty ? "" : "**\($0.1)**" }
        t = t.replacing(#/(?i)<(?:em|i)>\s*([\s\S]*?)\s*</(?:em|i)>/#) { $0.1.isEmpty ? "" : "*\($0.1)*" }
        t = t.replacing(#/(?i)<(?:code|kbd|tt|samp)>([\s\S]*?)</(?:code|kbd|tt|samp)>/#) { "`\($0.1)`" }
        t = t.replacing(#/(?i)<(?:del|s|strike)>([\s\S]*?)</(?:del|s|strike)>/#) { "~~\($0.1)~~" }
        t = t.replacing(#/(?i)</?(?:a|b|i|em|strong|sub|sup|span|font|small|big|u|ins|mark|summary|details|blockquote|pre|tr|td|th|source|g-emoji|relative-time|video|dl|dt|dd|q|abbr)(?:\s[^>]*)?/?>/#, with: "")
        return t.replacing(#/(^|[\s(*_])(https?://[^\s<>()\[\]*`]*[^\s<>()\[\]*`.,;:!?'"])/#) { match in
            // Part of a link such as [words](https://…) already.
            match.1 == "(" ? String(match.0) : "\(match.1)<\(match.2)>"
        }
    }

    private static func picture(_ tag: String) -> String {
        func value(_ name: String) -> String? {
            guard let r = tag.range(of: name + "\\s*=\\s*[\"'][^\"']*[\"']", options: [.regularExpression, .caseInsensitive]) else { return nil }
            return tag[r].split(whereSeparator: { "\"'".contains($0) }).dropFirst().first.map(String.init)
        }
        guard let source = value("src") else { return "" }
        return "[\(value("alt") ?? "Image")](\(source))"
    }

    static func day(_ iso: String) -> String? {
        let reader = ISO8601DateFormatter()
        reader.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // Six digits after the seconds are more than some systems read.
        let short = iso.replacing(#/\.(\d{3})\d*/#) { ".\($0.1)" }
        guard let date = reader.date(from: short) ?? { reader.formatOptions = [.withInternetDateTime]; return reader.date(from: short) }() else { return nil }
        let writer = DateFormatter()
        writer.locale = Locale(identifier: "en_GB")
        writer.dateFormat = "d MMM yyyy, HH:mm"
        return writer.string(from: date)
    }
}
