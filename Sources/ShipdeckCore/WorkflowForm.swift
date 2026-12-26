import Foundation

/// One field of the form that starts a workflow by hand.
public struct WorkflowInput: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable { case text, number, toggle, choice([String]), environment }
    public var name: String
    public var about: String
    public var kind: Kind
    public var isRequired: Bool
    public var value: String
    public var id: String { name }

    public init(name: String, about: String = "", kind: Kind = .text, isRequired: Bool = false, value: String = "") {
        self.name = name
        self.about = about
        self.kind = kind
        self.isRequired = isRequired
        self.value = value
    }

    /// What is wrong with a value, in words. nil when GitHub will take it.
    public func problem(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return isRequired ? "Needed" : nil }
        if kind == .number, Double(text) == nil { return "Not a number" }
        return nil
    }
}

/// A workflow that can be started by hand, with what it asks for.
public struct WorkflowForm: Hashable, Identifiable, Sendable {
    public var workflow: Workflow
    public var inputs: [WorkflowInput]
    public var id: Int { workflow.id }
    public init(workflow: Workflow, inputs: [WorkflowInput]) { self.workflow = workflow; self.inputs = inputs }

    /// The inputs in a workflow file. nil when it has no `workflow_dispatch` trigger.
    public static func inputs(in text: String) -> [WorkflowInput]? {
        guard case .map(let file)? = YAML.parse(text), let on = file.last(where: { $0.0 == "on" || $0.0 == "true" })?.1 else { return nil }
        switch on {
        case .text(let one): return one == "workflow_dispatch" ? [] : nil
        case .list(let all): return all.contains(.text("workflow_dispatch")) ? [] : nil
        case .map(let triggers):
            guard let dispatch = triggers.first(where: { $0.0 == "workflow_dispatch" })?.1 else { return nil }
            guard case .map(let fields)? = dispatch["inputs"] else { return [] }
            return fields.map { name, body in
                let options: [String] = if case .list(let all)? = body["options"] { all.compactMap(\.string) } else { [] }
                let kind: WorkflowInput.Kind = switch body["type"]?.string {
                case "boolean": .toggle
                case "number": .number
                case "choice": .choice(options)
                case "environment": .environment
                default: .text
                }
                var value = body["default"]?.string ?? ""
                if kind == .toggle, value.isEmpty { value = "false" }
                if case .choice(let all) = kind, !all.contains(value) { value = all.first ?? "" }
                return WorkflowInput(name: name, about: body["description"]?.string ?? "", kind: kind, isRequired: body["required"]?.string == "true", value: value)
            }
        }
    }
}

/// Reads the part of YAML that workflow files use: maps, lists, quotes, comments and text blocks.
indirect enum YAML: Equatable {
    case text(String), list([YAML]), map([(String, YAML)])

    static func == (a: YAML, b: YAML) -> Bool {
        switch (a, b) {
        case (.text(let x), .text(let y)): x == y
        case (.list(let x), .list(let y)): x == y
        case (.map(let x), .map(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: false
        }
    }

    var string: String? { if case .text(let t) = self { t } else { nil } }
    subscript(key: String) -> YAML? { if case .map(let all) = self { all.first { $0.0 == key }?.1 } else { nil } }

    static func parse(_ text: String) -> YAML? {
        var reader = Reader(text)
        return reader.block(atLeast: 0)
    }

    private struct Reader {
        var lines: [(indent: Int, text: String, raw: String)]
        var at = 0

        init(_ text: String) {
            lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { raw in
                let clean = Reader.withoutComment(raw)
                return (raw.prefix { $0 == " " }.count, clean.trimmingCharacters(in: .whitespaces), raw)
            }
        }

        static func withoutComment(_ line: String) -> String {
            var quote: Character?, last: Character = " ", out = ""
            for c in line {
                if let q = quote { if c == q, !(q == "\"" && last == "\\") { quote = nil } }
                else if c == "#", last.isWhitespace { break }
                else if c == "\"" || c == "'", " [{,:-".contains(last) { quote = c }
                out.append(c)
                last = c
            }
            return out
        }

        mutating func skipBlank() { while at < lines.count, lines[at].text.isEmpty || lines[at].text == "---" { at += 1 } }

        /// The map, list or text that starts on the next line, if it is indented enough to belong here.
        mutating func block(atLeast least: Int) -> YAML? {
            skipBlank()
            guard at < lines.count, lines[at].indent >= least else { return nil }
            let indent = lines[at].indent
            if lines[at].text == "-" || lines[at].text.hasPrefix("- ") { return list(indent) }
            if Reader.key(lines[at].text) != nil { return map(indent) }
            var words: [String] = []
            while at < lines.count, !lines[at].text.isEmpty, lines[at].indent >= indent { words.append(lines[at].text); at += 1 }
            return Reader.value(words.joined(separator: " "))
        }

        mutating func list(_ indent: Int) -> YAML {
            var out: [YAML] = []
            while true {
                skipBlank()
                guard at < lines.count, lines[at].indent == indent, lines[at].text == "-" || lines[at].text.hasPrefix("- ") else { break }
                let rest = String(lines[at].text.dropFirst()).trimmingCharacters(in: .whitespaces)
                if rest.isEmpty { at += 1; out.append(block(atLeast: indent + 1) ?? .text("")) }
                else if !"\"'[{".contains(rest.first!), Reader.key(rest) != nil {
                    // "- name: x" starts a map whose other keys line up under "name".
                    let inner = indent + lines[at].text.count - rest.count
                    lines[at] = (inner, rest, lines[at].raw)
                    out.append(map(inner))
                } else { at += 1; out.append(Reader.value(rest)) }
            }
            return .list(out)
        }

        mutating func map(_ indent: Int) -> YAML {
            var out: [(String, YAML)] = []
            while true {
                skipBlank()
                guard at < lines.count, lines[at].indent == indent, let (key, rest) = Reader.key(lines[at].text) else { break }
                at += 1
                if let mark = rest.first, mark == "|" || mark == ">" { out.append((key, .text(textBlock(indent, folds: mark == ">")))); continue }
                if rest.isEmpty {
                    skipBlank()
                    // A list may stand right under its key, without more indent.
                    let sameLevel = at < lines.count && lines[at].indent == indent && lines[at].text.hasPrefix("-")
                    out.append((key, block(atLeast: sameLevel ? indent : indent + 1) ?? .text("")))
                } else {
                    var whole = rest
                    while at < lines.count, !lines[at].text.isEmpty, lines[at].indent > indent { whole += " " + lines[at].text; at += 1 }
                    out.append((key, Reader.value(whole)))
                }
            }
            return .map(out)
        }

        mutating func textBlock(_ indent: Int, folds: Bool) -> String {
            var rows: [String] = [], inner: Int?
            while at < lines.count {
                let raw = lines[at].raw, blank = raw.allSatisfy(\.isWhitespace)
                if !blank, lines[at].indent <= indent { break }
                if !blank, inner == nil { inner = lines[at].indent }
                rows.append(blank ? "" : String(raw.dropFirst(inner ?? 0)))
                at += 1
            }
            return rows.joined(separator: folds ? " " : "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Splits "key: value". nil when the line is not one.
        static func key(_ line: String) -> (String, String)? {
            var quote: Character?, depth = 0
            let all = Array(line)
            for (i, c) in all.enumerated() {
                if let q = quote { if c == q { quote = nil }; continue }
                if c == "\"" || c == "'", i == 0 { quote = c; continue }
                if c == "[" || c == "{" { depth += 1 } else if c == "]" || c == "}" { depth -= 1 }
                if c == ":", depth == 0, i + 1 == all.count || all[i + 1] == " " {
                    let name = String(all[..<i]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    return name.isEmpty ? nil : (name, String(all[(i + 1)...]).trimmingCharacters(in: .whitespaces))
                }
            }
            return nil
        }

        static func value(_ text: String) -> YAML {
            guard let first = text.first, let last = text.last, text.count > 1 else { return .text(text == "~" ? "" : text) }
            if first == "[", last == "]" { return .list(parts(text).map(value)) }
            if first == "{", last == "}" { return .map(parts(text).compactMap { key($0).map { ($0.0, value($0.1)) } }) }
            if first == "'", last == "'" { return .text(text.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")) }
            if first == "\"", last == "\"" { return .text(text.dropFirst().dropLast().replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")) }
            return .text(text == "null" ? "" : text)
        }

        /// The items between brackets, split at the commas that are not inside something else.
        static func parts(_ text: String) -> [String] {
            var out: [String] = [], now = "", depth = 0, quote: Character?
            for c in text.dropFirst().dropLast() {
                if let q = quote { if c == q { quote = nil } }
                else if c == "\"" || c == "'" { quote = c }
                else if c == "[" || c == "{" { depth += 1 }
                else if c == "]" || c == "}" { depth -= 1 }
                else if c == ",", depth == 0 { out.append(now); now = ""; continue }
                now.append(c)
            }
            out.append(now)
            return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }
}

extension GitHubClient {
    /// The workflows of a repository that can be started by hand on this branch.
    public func forms(_ repo: Repo, ref: String) async throws -> [WorkflowForm] {
        var out: [WorkflowForm] = []
        for workflow in try await workflows(repo).filter(\.isActive).prefix(40) where workflow.path.hasPrefix(".github/") {
            guard let text = try? await file(repo, workflow.path, ref: ref).text, let inputs = WorkflowForm.inputs(in: text) else { continue }
            out.append(WorkflowForm(workflow: workflow, inputs: inputs))
        }
        return out
    }

    public func environments(_ repo: Repo) async throws -> [String] {
        struct Answer: Decodable, Sendable { struct Item: Decodable, Sendable { var name: String }; var environments: [Item]? }
        return try await get("\(repo.path)/environments", query: ["per_page": "100"], as: Answer.self).value.environments?.map(\.name) ?? []
    }

    public func start(_ repo: Repo, workflow: Int, ref: String, inputs: [String: String] = [:]) async throws {
        var body: [String: JSON] = ["ref": .string(ref)]
        if !inputs.isEmpty { body["inputs"] = .object(inputs.mapValues { .string($0) }) }
        try await send("POST", "\(repo.path)/actions/workflows/\(workflow)/dispatches", body: .object(body))
    }
}
