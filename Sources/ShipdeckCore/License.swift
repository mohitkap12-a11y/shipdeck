import Foundation

/// A license from GitHub's templates. The list has names only; the rest comes with a single one.
public struct License: Codable, Hashable, Identifiable, Sendable {
    public var key: String
    public var name: String
    public var description: String?
    public var permissions: [String]?
    public var conditions: [String]?
    public var limitations: [String]?
    public var body: String?
    public var id: String { key }

    public init(key: String, name: String, description: String? = nil, permissions: [String]? = nil, conditions: [String]? = nil, limitations: [String]? = nil, body: String? = nil) {
        self.key = key
        self.name = name
        self.description = description
        self.permissions = permissions
        self.conditions = conditions
        self.limitations = limitations
        self.body = body
    }

    /// Whether the text names the person who holds the copyright.
    public var namesHolder: Bool { body?.contains("[fullname]") == true || body?.contains("[year]") == true }

    public func text(year: String, holder: String) -> String? {
        guard let body, !body.isEmpty else { return nil }
        let text = body.replacingOccurrences(of: "[year]", with: year).replacingOccurrences(of: "[fullname]", with: holder)
        return text.hasSuffix("\n") ? text : text + "\n"
    }

    /// The three most used first, then by name.
    static func sorted(_ all: [License]) -> [License] {
        let first = ["mit", "apache-2.0", "gpl-3.0"]
        return all.sorted { a, b in
            let x = first.firstIndex(of: a.key) ?? 9, y = first.firstIndex(of: b.key) ?? 9
            return x == y ? a.name < b.name : x < y
        }
    }

    /// GitHub's short names for what a license allows and asks for, in words.
    public static func words(_ tag: String) -> String {
        switch tag {
        case "commercial-use": "Use it commercially"
        case "modifications": "Change it"
        case "distribution": "Share it"
        case "private-use": "Use it in private"
        case "patent-use": "Patent rights"
        case "include-copyright": "Keep the copyright and license text"
        case "include-copyright--source": "Keep the license text with the source"
        case "document-changes": "Say what they changed"
        case "disclose-source": "Share the source when they share it"
        case "network-use-disclose": "Share the source when they run it as a service"
        case "same-license": "Use the same license"
        case "same-license--file": "Use the same license for changed files"
        case "same-license--library": "Use the same license for changes to the library"
        case "liability": "Liability"
        case "warranty": "Warranty"
        case "trademark-use": "Trademark rights"
        default: tag.replacingOccurrences(of: "--", with: ", ").replacingOccurrences(of: "-", with: " ")
        }
    }
}
