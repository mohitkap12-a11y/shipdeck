import Foundation
import Observation
import ShipdeckCore

/// What has been read from GitHub for the open repository. It fills as you look around, and is read again while visible.
@MainActor @Observable
final class Shelf {
    var pulls: [String: PullRequest] = [:]
    var issues: [String: [Issue]] = [:]
    var issue: [String: Issue] = [:]
    var reviewers: [String: [Reviewer]] = [:]
    var threads: [String: [ReviewThread]] = [:]
    var files: [String: [FileChange]] = [:]
    var commits: [String: [Commit]] = [:]
    var commit: [String: CommitDetail] = [:]
    var branches: [String: [Branch]] = [:]
    var trees: [String: TreeIndex] = [:]
    var bodies: [String: FileBody] = [:]
    var labels: [String: [RepoLabel]] = [:]
    var people: [String: [String]] = [:]
    var releases: [String: [PublishedRelease]] = [:]
    var workflows: [String: [Workflow]] = [:]
    var runs: [String: [WorkflowRun]] = [:]
    var logs: [String: [LogLine]] = [:]
    var artifacts: [String: [Artifact]] = [:]
    var forms: [String: [WorkflowForm]] = [:]
    var environments: [String: [String]] = [:]
    var licenses: [String: [License]] = [:]
    var license: [String: License] = [:]
    var plans: [String: MergePlan] = [:]
    /// Decisions on conflicts, by pull request.
    var merges: [String: MergeSession] = [:]

    /// Line comments that wait for "Submit Review", by pull request.
    var drafts: [String: [DraftComment]] = [:]
    /// How many pages of a long list are open.
    var pages: [String: Int] = [:]
    /// The branch shown in Code and Commits.
    var refs: [Repo.ID: String] = [:]

    var loading: Set<String> = []
    var problems: [String: String] = [:]
}

/// Something with a page of its own.
enum Place: Hashable {
    case pull(PullRequest.ID)
    case issue(Repo.ID, Int)
    case commit(Repo.ID, String)
    case run(WorkflowRun.ID)
    case file(Repo.ID, ref: String, path: String)
    case release(Repo.ID, Int)
    /// The version that is not out yet, or on its way.
    case next(Repo.ID)
    case conflicts(PullRequest.ID)
}

enum RepoSection: String, CaseIterable, Identifiable {
    case pulls, issues, code, commits, actions, releases, insights
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pulls: "Pull requests"
        case .issues: "Issues"
        case .code: "Code"
        case .commits: "Commits"
        case .actions: "Actions"
        case .releases: "Releases"
        case .insights: "Insights"
        }
    }
    var icon: Icon {
        switch self {
        case .pulls: .pull
        case .issues: .issue
        case .code: .code
        case .commits: .commit
        case .actions: .play
        case .releases: .tag
        case .insights: .shield
        }
    }
}

enum PullTab: String, CaseIterable, Identifiable {
    case conversation, commits, files
    var id: String { rawValue }
}

/// What a sheet is writing.
enum Compose: Identifiable {
    case pull, issue, release, workflow, review(PullRequest), license(Repo), policy(Repo), recap(Period), setup(Repo), ship(Repo), beta(Repo), version(Repo), secret(Repo, String)
    case text(title: String, text: String, button: String, save: (String) -> Void)
    var id: String {
        switch self {
        case .pull: "pull"
        case .issue: "issue"
        case .release: "release"
        case .workflow: "workflow"
        case .license(let repo): "license \(repo.id)"
        case .policy(let repo): "policy \(repo.id)"
        case .recap: "recap"
        case .setup(let repo): "setup \(repo.id)"
        case .ship(let repo): "ship \(repo.id)"
        case .beta(let repo): "beta \(repo.id)"
        case .version(let repo): "version \(repo.id)"
        case .secret(let repo, let name): "secret \(repo.id) \(name)"
        case .review(let p): "review \(p.id)"
        case .text(let title, _, _, _): "text \(title)"
        }
    }
}
