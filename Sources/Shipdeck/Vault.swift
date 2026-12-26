import Foundation
import Security
import ShipdeckCore

/// Tokens live in the Mac's Keychain and nowhere else.
enum Vault {
    private static let service = "app.shipdeck.token"

    static func save(_ token: String, for account: Account) throws {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account.id]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        item[kSecAttrLabel] = "Shipdeck: \(account.login)"
        var status = SecItemAdd(item as CFDictionary, nil)
        // An item that another build of Shipdeck made may refuse to be deleted, but still take a new value.
        if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, [kSecValueData: Data(token.utf8)] as CFDictionary) }
        guard status == errSecSuccess else { throw GitHubError.rejected("The Keychain would not save this sign-in (\(status)).") }
    }

    static func token(for account: Account) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account.id,
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Whether the account came in through GitHub's sign-in page, not with a token someone made.
    static func isSignIn(_ account: Account) -> Bool { account.host == "github.com" && token(for: account)?.hasPrefix("gho_") == true }

    static func remove(_ account: Account) {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account.id] as CFDictionary)
    }
}

/// What the app remembers between launches, so the window opens full instead of empty.
struct Saved: Codable {
    var accounts: [Account] = []
    var scope: String?
    var repos: [Repo] = []
    var openPulls: [String: [PullRequest]] = [:]
    var pastPulls: [String: [PullRequest]] = [:]
    var runs: [String: [WorkflowRun]] = [:]
    var jobs: [String: [Job]] = [:]
    var insights: [String: [Insight]] = [:]
    var checkedAt: [String: Date] = [:]
    var ignored: Set<String> = []
    /// Optional, because files from before pins existed do not have it.
    var pinned: [String]?
    var needFacts: [String: [PullFacts]]?
    var hiddenNeeds: Set<String>?
    var events: [DeckEvent] = []
    var readAt: Date = .distantPast
    var selectedRepo: String?
    var selectedPull: String?

    private static var file: URL {
        let folder = URL.applicationSupportDirectory.appending(path: "Shipdeck", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "state.json")
    }

    static func load() -> Saved {
        guard let data = try? Data(contentsOf: file) else { return Saved() }
        return (try? JSONDecoder().decode(Saved.self, from: data)) ?? Saved()
    }

    func write() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}
