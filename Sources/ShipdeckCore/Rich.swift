import Foundation

/// A piece of text with one look.
public struct Span: Hashable, Sendable {
    public enum Tone: Hashable, Sendable { case keyword, string, comment, constant, name }

    public var text: String
    public var bold = false
    public var italic = false
    public var code = false
    public var strike = false
    public var link: URL?
    public var tone: Tone?
    public var picture: WebPicture?

    public init(_ text: String, bold: Bool = false, code: Bool = false, link: URL? = nil, tone: Tone? = nil) {
        self.text = text
        self.bold = bold
        self.code = code
        self.link = link
        self.tone = tone
    }
}

public struct WebPicture: Hashable, Sendable {
    public var url: URL
    public var words: String
    public var link: URL?
    public var width: Double?
}

/// The text of a block: ready-made pieces from GitHub's own rendering, or Markdown that is still to be read.
public enum Rich: Hashable, Sendable, ExpressibleByStringLiteral {
    case markdown(String)
    case spans([Span])

    public init(stringLiteral value: String) { self = .markdown(value) }

    public var plain: String {
        switch self {
        case .markdown(let text): text
        case .spans(let spans): spans.map(\.text).joined()
        }
    }

    public var isEmpty: Bool { plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Reads the HTML that GitHub makes from Markdown, so that comments, descriptions and files look the way they do on
/// github.com: mentions, emoji, tables, alerts, checkboxes and colored code included. GitHub has cleaned that HTML
/// already, and nothing in it is ever run. Only text, links and pictures come out.
public enum HTMLReader {
    public static func parse(_ html: String) -> [MarkdownBlock] { blocks(tree(html)) }

    // MARK: Tags to a tree

    final class Element {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        init(_ name: String, _ attributes: [String: String]) { self.name = name; self.attributes = attributes }
        func has(_ name: String) -> Bool { attributes["class"]?.split(separator: " ").contains { $0 == name } ?? false }
    }

    enum Node { case text(String), element(Element) }

    private static let empty: Set<String> = ["br", "hr", "img", "input", "source", "meta", "link", "wbr", "col", "path", "circle"]

    static func tree(_ html: String) -> [Node] {
        let root = Element("", [:])
        var open = [root], rest = html[...]

        while let start = rest.firstIndex(of: "<") {
            if start > rest.startIndex { open.last!.children.append(.text(decode(rest[..<start]))) }
            let after = rest[start...]
            if after.hasPrefix("<!--") {
                rest = after.range(of: "-->").map { after[$0.upperBound...] } ?? ""
                continue
            }
            let next = after.dropFirst().first
            guard let next, next.isLetter || next == "/" || next == "!", let end = tagEnd(after) else {
                open.last!.children.append(.text("<"))
                rest = after.dropFirst()
                continue
            }
            let tag = after[after.index(after: start)..<end]
            rest = after[after.index(after: end)...]
            if tag.hasPrefix("!") { continue }
            if tag.hasPrefix("/") {
                let name = tag.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
                // A closing tag without its opening one is ignored.
                if let at = open.lastIndex(where: { $0.name == name }), at > 0 { open.removeSubrange(at...) }
                continue
            }
            let element = read(tag)
            open.last!.children.append(.element(element))
            if !empty.contains(element.name), !tag.hasSuffix("/") { open.append(element) }
        }
        if !rest.isEmpty { open.last!.children.append(.text(decode(rest))) }
        return root.children
    }

    /// The `>` that ends a tag. One inside quotes does not count.
    private static func tagEnd(_ text: Substring) -> Substring.Index? {
        var quote: Character?
        for i in text.indices {
            let c = text[i]
            if let q = quote { if c == q { quote = nil } }
            else if c == "\"" || c == "'" { quote = c }
            else if c == ">" { return i }
        }
        return nil
    }

    private static func read(_ tag: Substring) -> Element {
        let name = tag.prefix { !$0.isWhitespace && $0 != "/" }
        var attributes: [String: String] = [:], rest = tag[name.endIndex...]
        while true {
            rest = rest.drop { $0.isWhitespace || $0 == "/" }
            guard !rest.isEmpty else { break }
            let key = rest.prefix { !$0.isWhitespace && $0 != "=" && $0 != "/" }
            guard !key.isEmpty else { rest = rest.dropFirst(); continue }
            rest = rest[key.endIndex...].drop(while: \.isWhitespace)
            guard rest.first == "=" else { attributes[key.lowercased()] = ""; continue }
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            if let q = rest.first, q == "\"" || q == "'" {
                rest = rest.dropFirst()
                let value = rest.prefix { $0 != q }
                attributes[key.lowercased()] = decode(value)
                rest = rest[value.endIndex...].dropFirst()
            } else {
                let value = rest.prefix { !$0.isWhitespace }
                attributes[key.lowercased()] = decode(value)
                rest = rest[value.endIndex...]
            }
        }
        return Element(name.lowercased(), attributes)
    }

    private static let names: [Substring: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "hellip": "…", "mdash": "—", "ndash": "–",
        "copy": "©", "reg": "®", "trade": "™", "rarr": "→", "larr": "←", "bull": "•", "middot": "·", "times": "×",
    ]

    static func decode(_ text: Substring) -> String {
        guard text.contains("&") else { return String(text) }
        var out = "", rest = text
        while let at = rest.firstIndex(of: "&") {
            out += rest[..<at]
            rest = rest[at...].dropFirst()
            guard let end = rest.prefix(10).firstIndex(of: ";") else { out += "&"; continue }
            let name = rest[..<end]
            if let known = names[name] { out += known }
            else if name.hasPrefix("#x") || name.hasPrefix("#X"), let code = UInt32(name.dropFirst(2), radix: 16), let c = Unicode.Scalar(code) { out.unicodeScalars.append(c) }
            else if name.hasPrefix("#"), let code = UInt32(name.dropFirst()), let c = Unicode.Scalar(code) { out.unicodeScalars.append(c) }
            else { out += "&"; continue }
            rest = rest[rest.index(after: end)...]
        }
        return out + rest
    }

    // MARK: The tree to blocks

    private static let skipped: Set<String> = ["svg", "style", "script", "template", "head", "title", "button", "clipboard-copy", "include-fragment"]
    private static let inline: Set<String> = [
        "a", "abbr", "b", "bdi", "bdo", "br", "cite", "code", "del", "dfn", "em", "font", "g-emoji", "i", "img", "input", "ins", "kbd", "label", "mark", "picture",
        "q", "relative-time", "time-ago", "local-time", "time", "s", "samp", "small", "big", "span", "strike", "strong", "sub", "sup", "tt", "u", "var", "wbr", "source",
    ]

    private static func isSkipped(_ e: Element) -> Bool {
        skipped.contains(e.name) || e.has("anchor") || e.has("js-render-enrichment-loader") || e.has("sr-only") || e.has("zeroclipboard-container")
    }

    static func blocks(_ nodes: [Node]) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = [], line: [Span] = []

        func flush() {
            let spans = tidy(line)
            line = []
            let pictures = spans.compactMap(\.picture), words = tidy(spans.filter { $0.picture == nil })
            if !words.isEmpty { out.append(.paragraph(.spans(words))) }
            if !pictures.isEmpty { out.append(.pictures(pictures)) }
        }

        for node in nodes {
            guard case .element(let e) = node else {
                if case .text(let text) = node { line.append(Span(squeeze(text))) }
                continue
            }
            if isSkipped(e) { continue }
            // A link can wrap a whole block. Its text matters more than the wrapping.
            if inline.contains(e.name), !holdsBlocks(e) { line += spans([node], Span("")); continue }
            flush()
            out += block(e)
        }
        flush()
        return out
    }

    private static func holdsBlocks(_ e: Element) -> Bool {
        e.children.contains { if case .element(let c) = $0 { return !isSkipped(c) && (!inline.contains(c.name) || holdsBlocks(c)) } else { return false } }
    }

    private static func block(_ e: Element) -> [MarkdownBlock] {
        switch e.name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let words = tidy(spans(e.children, Span("")).filter { $0.picture == nil })
            let pictures = spans(e.children, Span("")).compactMap(\.picture)
            return (words.isEmpty ? [] : [.heading(Int(e.name.dropFirst()) ?? 3, .spans(words))]) + (pictures.isEmpty ? [] : [.pictures(pictures)])
        case "ul", "ol": return list(e, depth: 0)
        case "pre": return [.code(.spans(trimCode(code(e.children, nil))))]
        case "blockquote": return [.quote(blocks(e.children))]
        case "hr": return [.rule]
        case "table": return table(e)
        case "details":
            var summary: [Span] = [], rest: [Node] = []
            for child in e.children {
                if case .element(let c) = child, c.name == "summary" { summary = tidy(allText(c)) } else { rest.append(child) }
            }
            return [.details(summary: .spans(summary.isEmpty ? [Span("Details")] : summary), blocks(rest))]
        case "video": return e.attributes["src"].flatMap(address).map { [.paragraph(.spans([Span("Video", link: $0)]))] } ?? []
        case "div" where e.has("markdown-alert"):
            return [.quote(blocks(e.children).enumerated().map { i, b in
                guard i == 0, case .paragraph(.spans(let title)) = b else { return b }
                return .paragraph(.spans(title.map { var s = $0; s.bold = true; return s }))
            })]
        default: return blocks(e.children)
        }
    }

    /// All the words in an element, also those inside headings and paragraphs.
    private static func allText(_ e: Element) -> [Span] {
        blocks(e.children).flatMap { block -> [Span] in
            switch block {
            case .heading(_, .spans(let s)): s.map { var b = $0; b.bold = true; return b }
            case .paragraph(.spans(let s)): s
            case .pictures(let all): all.map { Span($0.words, link: $0.link) }
            default: []
            }
        }
    }

    private static func list(_ e: Element, depth: Int) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = [], items: [MarkdownBlock.Item] = [], number = Int(e.attributes["start"] ?? "") ?? 1
        func flush() { if !items.isEmpty { out.append(.list(items)); items = [] } }

        for child in e.children {
            guard case .element(let li) = child, li.name == "li" else { continue }
            var marker: MarkdownBlock.Item.Marker = e.name == "ol" ? .number(number) : .bullet
            number += 1
            if let box = first(li, where: { $0.name == "input" && $0.attributes["type"] == "checkbox" }) { marker = .task(done: box.attributes["checked"] != nil) }

            var hasText = false
            func add(_ text: Rich) {
                if hasText, !items.isEmpty, case .spans(let before) = items[items.count - 1].text, case .spans(let more) = text {
                    items[items.count - 1].text = .spans(before + [Span("\n")] + more)
                } else {
                    items.append(.init(marker: marker, depth: depth, text: text))
                }
                hasText = true
            }
            // Text and nested lists in the order they come. Anything bigger stands on its own between the points.
            var loose: [Node] = []
            func endLoose() {
                for block in blocks(loose) {
                    if case .paragraph(let text) = block { add(text) } else { if !hasText { add(.spans([])) }; flush(); out.append(block) }
                }
                loose = []
            }
            for part in li.children {
                if case .element(let inner) = part, inner.name == "ul" || inner.name == "ol" {
                    endLoose()
                    for block in list(inner, depth: depth + 1) {
                        if case .list(let nested) = block { items += nested } else { flush(); out.append(block) }
                    }
                } else { loose.append(part) }
            }
            endLoose()
        }
        flush()
        return out
    }

    private static func first(_ e: Element, where test: (Element) -> Bool) -> Element? {
        for case .element(let c) in e.children where !["ul", "ol"].contains(c.name) {
            if test(c) { return c }
            if let hit = first(c, where: test) { return hit }
        }
        return nil
    }

    private static func table(_ e: Element) -> [MarkdownBlock] {
        var rows: [(cells: [Rich], isHeader: Bool)] = []
        func walk(_ e: Element) {
            for case .element(let c) in e.children {
                if c.name == "tr" {
                    var cells: [Rich] = [], heads = 0
                    for case .element(let cell) in c.children where cell.name == "td" || cell.name == "th" {
                        if cell.name == "th" { heads += 1 }
                        cells.append(.spans(tidy(cellText(cell))))
                    }
                    if !cells.isEmpty { rows.append((cells, heads == cells.count)) }
                } else if c.name != "table" { walk(c) }
            }
        }
        walk(e)
        let width = rows.map(\.cells.count).max() ?? 0
        guard width > 0 else { return [] }
        let full = rows.map { (cells: $0.cells + Array(repeating: Rich.spans([]), count: width - $0.cells.count), isHeader: $0.isHeader) }
        // An empty header row only takes up room.
        if let head = full.first, head.isHeader { return [.table(header: head.cells.allSatisfy(\.isEmpty) ? [] : head.cells, rows: full.dropFirst().map(\.cells))] }
        return [.table(header: [], rows: full.map(\.cells))]
    }

    private static func cellText(_ cell: Element) -> [Span] {
        var out: [Span] = []
        for block in blocks(cell.children) {
            var part: [Span] = []
            switch block {
            case .paragraph(.spans(let s)), .code(.spans(let s)): part = s
            case .heading(_, .spans(let s)): part = s.map { var b = $0; b.bold = true; return b }
            case .pictures(let all): part = all.map { Span($0.words.isEmpty ? "Image" : $0.words, link: $0.link ?? $0.url) }
            case .list(let items): part = items.enumerated().flatMap { i, item -> [Span] in
                let dot = Span((i > 0 ? "\n" : "") + "• ")
                if case .spans(let s) = item.text { return [dot] + s }
                return [dot, Span(item.text.plain)]
            }
            case .details(let summary, _): part = [Span(summary.plain)]
            default: break
            }
            if !out.isEmpty, !part.isEmpty { out.append(Span("\n")) }
            out += part
        }
        return out
    }

    // MARK: Inside a line

    private static func spans(_ nodes: [Node], _ look: Span) -> [Span] {
        var out: [Span] = []
        for node in nodes {
            switch node {
            case .text(let text):
                var s = look
                s.text = squeeze(text)
                out.append(s)
            case .element(let e):
                if isSkipped(e) { continue }
                var s = look
                switch e.name {
                case "br": s = Span("\n")
                    out.append(s)
                    continue
                case "input", "source", "wbr": continue
                case "img":
                    guard let url = e.attributes["src"].flatMap(address) else { continue }
                    s.text = ""
                    s.picture = WebPicture(url: url, words: e.attributes["alt"] ?? "", link: look.link, width: e.attributes["width"].flatMap { Double($0.filter { $0.isNumber || $0 == "." }) })
                    out.append(s)
                    continue
                case "relative-time", "time-ago", "local-time", "time":
                    s.text = e.attributes["datetime"].flatMap(Markdown.day) ?? text(e)
                    out.append(s)
                    continue
                case "b", "strong": s.bold = true
                case "i", "em", "cite", "var": s.italic = true
                case "code", "tt", "kbd", "samp": s.code = true
                case "del", "s", "strike": s.strike = true
                case "a":
                    if e.has("user-mention") || e.has("team-mention") { s.bold = true } else { s.link = e.attributes["href"].flatMap(address) ?? look.link }
                default: break
                }
                out += spans(e.children, s)
            }
        }
        return out
    }

    private static func text(_ e: Element) -> String {
        e.children.map { switch $0 { case .text(let t): t; case .element(let c): c.name == "br" ? "\n" : text(c) } }.joined()
    }

    /// Everything in a code block, with the colors GitHub gave it.
    private static func code(_ nodes: [Node], _ tone: Span.Tone?) -> [Span] {
        nodes.flatMap { node -> [Span] in
            switch node {
            case .text(let text): return [Span(text, tone: tone)]
            case .element(let e):
                if e.name == "br" { return [Span("\n")] }
                let name = (e.attributes["class"] ?? "").split(separator: " ").first.map(String.init) ?? ""
                let own: Span.Tone? = switch name {
                case "pl-k": .keyword
                case "pl-s", "pl-pds", "pl-sr": .string
                case "pl-c": .comment
                case "pl-c1", "pl-v", "pl-cce": .constant
                case "pl-en", "pl-e", "pl-ent": .name
                default: tone
                }
                return code(e.children, own)
            }
        }
    }

    private static func trimCode(_ spans: [Span]) -> [Span] {
        var s = merge(spans)
        while let last = s.last, last.text.hasSuffix("\n") { s[s.count - 1].text.removeLast(); if s[s.count - 1].text.isEmpty { s.removeLast() } }
        return s
    }

    /// Joins neighbours with the same look and removes the space at both ends of the text and of each line.
    static func tidy(_ spans: [Span]) -> [Span] {
        var out: [Span] = [], atStart = true
        for var s in spans {
            if s.picture != nil { out.append(s); atStart = false; continue }
            if atStart { s.text = String(s.text.drop { $0 == " " || (out.isEmpty && $0 == "\n") }) }
            guard !s.text.isEmpty else { continue }
            if s.text.hasPrefix("\n"), let last = out.indices.last, out[last].picture == nil {
                while out[last].text.hasSuffix(" ") { out[last].text.removeLast() }
            }
            out.append(s)
            atStart = s.text.last == " " || s.text.last == "\n"
        }
        while let last = out.last, last.picture == nil {
            let cut = String(last.text.reversed().drop(while: \.isWhitespace).reversed())
            if cut.isEmpty { out.removeLast() } else { out[out.count - 1].text = cut; break }
        }
        return merge(out)
    }

    private static func merge(_ spans: [Span]) -> [Span] {
        var out: [Span] = []
        for s in spans where !s.text.isEmpty || s.picture != nil {
            if s.picture == nil, var last = out.last, last.picture == nil {
                let words = last.text
                last.text = s.text
                if last == s { out[out.count - 1].text = words + s.text; continue }
            }
            out.append(s)
        }
        return out
    }

    /// In HTML, any run of spaces and line breaks is one space.
    private static func squeeze(_ text: String) -> String {
        var out = "", wasSpace = false
        for c in text {
            let isSpace = c == " " || c == "\n" || c == "\t" || c == "\r\n" || c == "\r"
            if isSpace { if !wasSpace { out.append(" ") } } else { out.append(c) }
            wasSpace = isSpace
        }
        return out
    }

    private static func address(_ text: String) -> URL? {
        if text.hasPrefix("//") { return URL(string: "https:" + text) }
        if text.hasPrefix("/") { return URL(string: "https://github.com" + text) }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else { return nil }
        return url
    }
}
