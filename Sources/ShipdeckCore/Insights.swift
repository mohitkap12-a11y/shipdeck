import Foundation

// MARK: - What the person sees

/// One thing worth fixing in a repository.
public struct Insight: Codable, Hashable, Identifiable, Sendable {
    public enum Severity: Int, Codable, Comparable, Sendable {
        case minor = 1, worth, urgent
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
        public var label: String {
            switch self {
            case .urgent: "Fix now"
            case .worth: "Worth fixing"
            case .minor: "Good to have"
            }
        }
    }

    public struct Change: Codable, Hashable, Sendable {
        public var what: String
        public var from: String
        public var to: String
        public init(_ what: String, _ from: String, _ to: String) {
            self.what = what
            self.from = from
            self.to = to
        }
    }

    public var rule: String
    public var repoID: String
    public var severity: Severity
    public var title: String
    public var why: String
    public var guide: Guide
    /// Set when Shipdeck can make the change itself.
    public var fix: Fix?
    public var changes: [Change]
    /// Set when only the person can do it.
    public var steps: [String]
    public var because: String?
    public var note: String?
    /// The page on GitHub where this lives.
    public var page: URL

    public var id: String { "\(repoID)|\(rule)" }

    public init(
        rule: String, repoID: String, severity: Severity, title: String, why: String, guide: Guide, fix: Fix? = nil,
        changes: [Change] = [], steps: [String] = [], because: String? = nil, note: String? = nil, page: URL
    ) {
        self.rule = rule
        self.repoID = repoID
        self.severity = severity
        self.title = title
        self.why = why
        self.guide = guide
        self.fix = fix
        self.changes = changes
        self.steps = steps
        self.because = because
        self.note = note
        self.page = page
    }
}

/// The GitHub documentation page a rule is based on.
public enum Guide: String, Codable, Sendable {
    case rulesets, secureUse, bestPractices, twoFactor, deployKeys, workflowToken, dependabot, access, branches

    public var title: String {
        switch self {
        case .rulesets: "About rulesets"
        case .secureUse: "Secure use of GitHub Actions"
        case .bestPractices: "Best practices for repositories"
        case .twoFactor: "Requiring two-factor authentication"
        case .deployKeys: "Managing deploy keys"
        case .workflowToken: "Managing GitHub Actions settings"
        case .dependabot: "About Dependabot alerts"
        case .access: "Managing outside collaborators"
        case .branches: "Deleting branches automatically"
        }
    }

    public var url: URL {
        let base = "https://docs.github.com/en/"
        let path: String
        switch self {
        case .rulesets: path = "repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/about-rulesets"
        case .secureUse: path = "actions/reference/security/secure-use"
        case .bestPractices: path = "repositories/creating-and-managing-repositories/best-practices-for-repositories"
        case .twoFactor: path = "organizations/keeping-your-organization-secure/managing-two-factor-authentication-for-your-organization/requiring-two-factor-authentication-in-your-organization"
        case .deployKeys: path = "authentication/connecting-to-github-with-ssh/managing-deploy-keys"
        case .workflowToken: path = "repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository"
        case .dependabot: path = "code-security/dependabot/dependabot-alerts/about-dependabot-alerts"
        case .access: path = "organizations/managing-user-access-to-your-organizations-repositories/managing-outside-collaborators"
        case .branches: path = "repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-the-automatic-deletion-of-branches"
        }
        return URL(string: base + path)!
    }
}

/// A change Shipdeck can make. Nothing runs before the person confirms it.
public enum Fix: Codable, Hashable, Sendable {
    case protectBranch
    case readOnlyToken
    case deleteDeployKey(id: Int, title: String)
    case secretProtection
    case dependabotAlerts
    case pinActions([ActionUse])
    case addSecurityPolicy
    case addLicense
    case limitCollaborator(login: String)
    case deleteMergedBranches

    /// The button and the title of the confirmation, always a verb.
    public var action: String {
        switch self {
        case .protectBranch: "Protect Branch"
        case .readOnlyToken: "Set to Read Only"
        case .deleteDeployKey: "Delete Deploy Key"
        case .secretProtection: "Turn On Protection"
        case .dependabotAlerts: "Turn On Alerts"
        case .pinActions: "Open Pull Request"
        case .addSecurityPolicy: "Add Security Policy"
        case .addLicense: "Choose License"
        case .limitCollaborator: "Change to Write"
        case .deleteMergedBranches: "Turn On"
        }
    }

    /// How the branches start that this fix puts its pull requests on.
    public var branch: String? {
        switch self {
        case .pinActions: "shipdeck/pin-actions"
        case .addSecurityPolicy: "shipdeck/security-policy"
        case .addLicense: "shipdeck/license"
        default: nil
        }
    }

    public func question(repo: String) -> String {
        switch self {
        case .protectBranch: "Protect the default branch of \(repo)?"
        case .readOnlyToken: "Set workflow tokens in \(repo) to read only?"
        case .deleteDeployKey(_, let title): "Delete the deploy key “\(title)” from \(repo)?"
        case .secretProtection: "Turn on secret protection in \(repo)?"
        case .dependabotAlerts: "Turn on Dependabot alerts in \(repo)?"
        case .pinActions: "Open a pull request that pins actions in \(repo)?"
        case .addSecurityPolicy: "Open a pull request that adds a security policy to \(repo)?"
        case .addLicense: "Open a pull request that adds a license to \(repo)?"
        case .limitCollaborator(let login): "Change \(login) from admin to write in \(repo)?"
        case .deleteMergedBranches: "Delete branches after merging in \(repo)?"
        }
    }

    /// Said in bold before the buttons, so nobody has to guess how final it is.
    public var reversal: String {
        switch self {
        case .protectBranch: "Direct pushes to the branch stop working, for you and for your agents. You can remove the rule at any time."
        case .readOnlyToken: "Workflows that write without asking for permission will fail until they do. You can switch it back at any time."
        case .deleteDeployKey: "This can’t be undone. A machine that still uses the key loses access."
        case .secretProtection, .dependabotAlerts, .deleteMergedBranches: "You can turn it off at any time."
        case .pinActions, .addSecurityPolicy, .addLicense: "Nothing changes on the default branch until you merge it."
        case .limitCollaborator: "They can still push code, but not change settings. You can switch it back at any time."
        }
    }

    public var isDestructive: Bool { if case .deleteDeployKey = self { true } else { false } }
}

/// One `uses:` line in a workflow file.
public struct ActionUse: Codable, Hashable, Sendable {
    public var file: String
    public var action: String
    public var ref: String

    public init(file: String, action: String, ref: String) {
        self.file = file
        self.action = action
        self.ref = ref
    }

    /// `owner/repo`, without a folder such as `/init`.
    public var repository: String { action.split(separator: "/").prefix(2).joined(separator: "/") }
}

// MARK: - What the rules look at

/// Everything the rules need. A nil field means GitHub would not say, so the rule stays silent.
public struct RepoFacts: Sendable {
    public struct DeployKey: Sendable {
        public var id: Int
        public var title: String
        public var readOnly: Bool
        public var createdAt: Date?
        public var lastUsed: Date?
        public init(id: Int, title: String, readOnly: Bool, createdAt: Date? = nil, lastUsed: Date? = nil) {
            self.id = id
            self.title = title
            self.readOnly = readOnly
            self.createdAt = createdAt
            self.lastUsed = lastUsed
        }
    }

    public var branchProtected: Bool?
    /// A rule with the name Shipdeck uses is already there, yet the branch is open.
    public struct IdleRule: Sendable, Equatable {
        public var name: String
        public var isOff: Bool
        /// What else the rule does, beyond what Shipdeck asks for.
        public var others: [String]
        public init(name: String, isOff: Bool, others: [String] = []) { self.name = name; self.isOff = isOff; self.others = others }
    }

    public var idleRule: IdleRule?
    /// GitHub's answer when the plan does not include rules for private repositories.
    public var rulesNeedPaidPlan = false
    public var tokenCanWrite: Bool?
    public var workflowsWithoutPermissions: [String] = []
    public var deployKeys: [DeployKey]?
    public var secretScanning: Bool?
    public var pushProtection: Bool?
    public var dependabotAlerts: Bool?
    public var seriousAlerts: Int?
    public var files: Set<String>?
    public var actions: [ActionUse] = []
    public var orgRequiresTwoFactor: Bool?
    public var outsideAdmins: [String] = []
    public var deletesMergedBranches: Bool?

    public init() {}
}

// MARK: - Rules

public enum InsightRules {
    public static func check(_ repo: Repo, _ facts: RepoFacts, now: Date = Date()) -> [Insight] {
        // Most rules are about settings, which only an admin can change.
        guard repo.canAdmin else { return [] }
        let found = [
            branch(repo, facts), token(repo, facts), secrets(repo, facts), alerts(repo, facts), seriousAlerts(repo, facts),
            pins(repo, facts), twoFactor(repo, facts), policy(repo, facts), license(repo, facts), readme(repo, facts), mergedBranches(repo, facts),
        ].compactMap { $0 } + deployKeys(repo, facts, now) + outsideAdmins(repo, facts)
        return found.sorted { ($0.severity, $1.rule) > ($1.severity, $0.rule) }
    }

    static func page(_ repo: Repo, _ path: String) -> URL { repo.webURL.appendingPathComponent(path) }

    static func branch(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard f.branchProtected == false else { return nil }
        let title = "Anyone with write access can push straight to \(repo.defaultBranch)"
        let why = "Agents push with your account. Without a rule, one bad push reaches \(repo.defaultBranch) with no pull request in between."
        if f.rulesNeedPaidPlan {
            return Insight(
                rule: "branch", repoID: repo.id, severity: .worth, title: title, why: why, guide: .rulesets,
                steps: ["Upgrade the account to GitHub Pro or Team, or make the repository public.", "Come back and press Check Again. Shipdeck can add the rule after that."],
                because: "GitHub does not offer branch rules for private repositories on this plan.", page: page(repo, "settings/rules")
            )
        }
        let old = f.idleRule, first: [Insight.Change] = old.map { [.init("Rule “\($0.name)”", $0.isOff ? "Switched off" : "Incomplete", $0.isOff ? "On" : "Complete")] } ?? []
        let reason = old.map { "GitHub already has the rule “\($0.name)”, but it \($0.isOff ? "is switched off" : "does not keep pushes away from \(repo.defaultBranch)"). " } ?? ""
        let others = old.map(\.others) ?? []
        return Insight(
            rule: "branch", repoID: repo.id, severity: .urgent, title: title, why: reason + why, guide: .rulesets, fix: .protectBranch,
            changes: first + [
                .init("Pull request before merging", "Not required", "Required"),
                .init("Force pushes", "Allowed", "Blocked"),
                .init("Deleting \(repo.defaultBranch)", "Allowed", "Blocked"),
            ],
            note: (others.isEmpty ? "No approval is required, so you can still merge your own pull requests."
                : "The rule keeps everything else it already says: \(others.joined(separator: ", "))."), page: page(repo, "settings/rules")
        )
    }

    static func token(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard f.tokenCanWrite == true else { return nil }
        let names = f.workflowsWithoutPermissions.sorted()
        return Insight(
            rule: "token", repoID: repo.id, severity: .worth, title: "Workflows get a write token by default",
            why: "Every workflow here can change code, releases and packages, including ones that only run tests.",
            guide: .workflowToken, fix: .readOnlyToken,
            changes: [.init("Default GITHUB_TOKEN access", "Read and write", "Read only")],
            note: names.isEmpty
                ? "Every workflow already states the access it needs, so nothing should break."
                : "These do not state the access they need. If they push, release or comment, add a permissions block first: \(names.joined(separator: ", ")).",
            page: page(repo, "settings/actions")
        )
    }

    static func deployKeys(_ repo: Repo, _ f: RepoFacts, _ now: Date) -> [Insight] {
        (f.deployKeys ?? []).compactMap { key in
            guard !key.readOnly, let seen = key.lastUsed ?? key.createdAt else { return nil }
            let days = Int(now.timeIntervalSince(seen) / 86_400)
            guard days >= 90 else { return nil }
            let used = key.lastUsed == nil ? "has never been used" : "was last used \(days) days ago"
            return Insight(
                rule: "deploy-key-\(key.id)", repoID: repo.id, severity: .urgent, title: "An unused deploy key can still write",
                why: "The key “\(key.title)” can push code and \(used).", guide: .deployKeys,
                fix: .deleteDeployKey(id: key.id, title: key.title),
                changes: [.init("Deploy key \(key.title)", "Read and write", "Deleted")], page: page(repo, "settings/keys")
            )
        }
    }

    static func secrets(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard f.secretScanning == false || f.pushProtection == false else { return nil }
        var changes: [Insight.Change] = []
        if f.secretScanning == false { changes.append(.init("Secret scanning", "Off", "On")) }
        if f.pushProtection == false { changes.append(.init("Push protection", "Off", "On")) }
        return Insight(
            rule: "secrets", repoID: repo.id, severity: repo.isPrivate ? .worth : .urgent, title: "Secrets can be pushed without a warning",
            why: "Push protection stops a commit that holds an API key before it reaches GitHub.", guide: .bestPractices,
            fix: .secretProtection, changes: changes, page: page(repo, "settings/security_analysis")
        )
    }

    static func alerts(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard f.dependabotAlerts == false else { return nil }
        return Insight(
            rule: "dependabot", repoID: repo.id, severity: .worth, title: "Dependabot alerts are off",
            why: "You will not hear about a known security hole in a package this project uses.", guide: .dependabot,
            fix: .dependabotAlerts, changes: [.init("Dependabot alerts", "Off", "On")], page: page(repo, "settings/security_analysis")
        )
    }

    static func seriousAlerts(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard let n = f.seriousAlerts, n > 0 else { return nil }
        return Insight(
            rule: "open-alerts", repoID: repo.id, severity: .urgent, title: n == 1 ? "1 serious package alert is open" : "\(n) serious package alerts are open",
            why: "GitHub rates them high or critical. Each one names the package and the version that fixes it.", guide: .dependabot,
            steps: ["Open the alerts on GitHub.", "Start with the critical ones and press “Create Dependabot security update” where it is offered.", "Merge the pull request once its checks pass. It shows up here."],
            because: "Updating a package can break the build, so this needs your judgement.", page: page(repo, "security/dependabot")
        )
    }

    static func pins(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        let loose = f.actions.filter { !isPinned($0.ref) && !["actions", "github"].contains($0.action.split(separator: "/").first.map(String.init) ?? "") }
        guard !loose.isEmpty else { return nil }
        let unique = Dictionary(grouping: loose, by: { "\($0.action)@\($0.ref)" }).values.compactMap(\.first).sorted { $0.action < $1.action }
        return Insight(
            rule: "pins", repoID: repo.id, severity: .worth,
            title: unique.count == 1 ? "1 third-party action follows a tag, not a commit" : "\(unique.count) third-party actions follow a tag, not a commit",
            why: "A tag can be moved. If one of these projects is taken over, its new code runs in your build with your token.",
            guide: .secureUse, fix: .pinActions(loose), changes: unique.map { .init($0.action, $0.ref, "Pinned commit") },
            note: "The change arrives as a pull request, so your checks run on it first.", page: page(repo, "actions")
        )
    }

    static func isPinned(_ ref: String) -> Bool { ref.count == 40 && ref.allSatisfy(\.isHexDigit) }

    static func twoFactor(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard repo.ownerIsOrg, f.orgRequiresTwoFactor == false else { return nil }
        let host = repo.webURL.deletingLastPathComponent().deletingLastPathComponent()
        return Insight(
            rule: "two-factor", repoID: repo.id, severity: .urgent, title: "\(repo.owner) does not require two-factor sign-in",
            why: "One stolen password is enough to reach every repository in the organization.", guide: .twoFactor,
            steps: ["Open the organization’s Settings, then Authentication security.", "Select “Require two-factor authentication”.", "Save, then come back and press Check Again."],
            because: "GitHub lets an organization owner change this only on the website.",
            note: "Check your members first. GitHub restricts anyone who has not set it up.",
            page: host.appendingPathComponent("organizations/\(repo.owner)/settings/security")
        )
    }

    static func outsideAdmins(_ repo: Repo, _ f: RepoFacts) -> [Insight] {
        f.outsideAdmins.map { login in
            Insight(
                rule: "admin-\(login)", repoID: repo.id, severity: .worth, title: "\(login) is an outside admin",
                why: "\(login) is not a member of \(repo.owner) but can change settings, add people and delete this repository.",
                guide: .access, fix: .limitCollaborator(login: login), changes: [.init("Access for \(login)", "Admin", "Write")],
                page: page(repo, "settings/access")
            )
        }
    }

    // The next rules matter when other people can see the project.

    static func policy(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard !repo.isPrivate, !repo.isFork, let files = f.files else { return nil }
        guard !["security.md", ".github/security.md", "docs/security.md"].contains(where: files.contains) else { return nil }
        return Insight(
            rule: "policy", repoID: repo.id, severity: .minor, title: "No security policy", why: "People who find a problem have no private way to tell you.",
            guide: .bestPractices, fix: .addSecurityPolicy, changes: [.init("SECURITY.md", "Missing", "Added")],
            note: "It tells people how to report a problem in private. You can edit the text first.", page: page(repo, "security/policy")
        )
    }

    static func license(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard !repo.isPrivate, !repo.isFork, let files = f.files else { return nil }
        guard !files.contains(where: { !$0.contains("/") && ($0.hasPrefix("license") || $0.hasPrefix("licence") || $0.hasPrefix("copying")) }) else { return nil }
        return Insight(
            rule: "license", repoID: repo.id, severity: .minor, title: "No license file",
            why: "Without one, other people have no right to use or change the code.", guide: .bestPractices,
            fix: .addLicense, changes: [.init("LICENSE", "Missing", "Added")],
            note: "Which license to use is your decision. Shipdeck shows what each one allows, then opens the pull request.", page: repo.webURL
        )
    }

    static func readme(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard !repo.isPrivate, let files = f.files else { return nil }
        guard !files.contains(where: { $0.hasPrefix("readme") || $0.hasPrefix(".github/readme") || $0.hasPrefix("docs/readme") }) else { return nil }
        return Insight(
            rule: "readme", repoID: repo.id, severity: .minor, title: "No README",
            why: "It is the first thing visitors read: what this is, and how to run it.", guide: .bestPractices,
            steps: ["Ask your coding agent for a README that says what the project does, how to install it and how to run it.", "Read it, then merge the pull request."],
            because: "Only you know what the project is for.", page: repo.webURL
        )
    }

    static func mergedBranches(_ repo: Repo, _ f: RepoFacts) -> Insight? {
        guard f.deletesMergedBranches == false else { return nil }
        return Insight(
            rule: "merged-branches", repoID: repo.id, severity: .minor, title: "Merged branches pile up",
            why: "Agents open a branch for each task. GitHub can delete each one once it is merged.", guide: .branches,
            fix: .deleteMergedBranches, changes: [.init("Delete branch after merge", "Off", "On")],
            note: "Branches that are already merged stay. A deleted branch can be restored from its pull request.", page: page(repo, "settings")
        )
    }
}

// MARK: - Reading workflow files

public enum WorkflowFile {
    /// Finds every `uses: owner/repo@ref`, skipping local actions and containers.
    public static func actions(in text: String, file: String) -> [ActionUse] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let value = usesValue(String(line)) else { return nil }
            guard !value.hasPrefix("."), !value.hasPrefix("docker://"), let at = value.lastIndex(of: "@") else { return nil }
            return ActionUse(file: file, action: String(value[..<at]), ref: String(value[value.index(after: at)...]))
        }
    }

    public static func statesPermissions(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("permissions:") }
    }

    /// Swaps each tag for its commit and keeps the tag as a comment, the way Dependabot writes it.
    public static func pin(_ text: String, commits: [String: String]) -> String {
        text.components(separatedBy: "\n").map { line in
            guard let value = usesValue(line), let sha = commits[value], let at = value.lastIndex(of: "@") else { return line }
            let ref = value[value.index(after: at)...]
            guard let range = line.range(of: value) else { return line }
            // Anything after the value is a closing quote or an old comment.
            let quote = line[range.upperBound...].first.flatMap { $0 == "\"" || $0 == "'" ? String($0) : nil } ?? ""
            return line[..<range.lowerBound] + value[..<at] + "@\(sha)\(quote) # \(ref)"
        }.joined(separator: "\n")
    }

    private static func usesValue(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("- ") { text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        guard text.hasPrefix("uses:") else { return nil }
        text = String(text.dropFirst(5))
        if let hash = text.range(of: " #") { text = String(text[..<hash.lowerBound]) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'\r"))
        return text.isEmpty ? nil : text
    }
}
