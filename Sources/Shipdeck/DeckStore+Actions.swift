import AppKit
import ShipdeckCore
import SwiftUI

/// Everything that changes something on GitHub.
/// Whatever is hard to take back goes through `confirmation` first.
extension DeckStore {

    var mergeMethod: MergeMethod {
        UserDefaults.standard.string(forKey: "mergeMethod").flatMap(MergeMethod.init) ?? .squash
    }

    func isPending(_ key: String) -> Bool { pending.contains(key) }

    /// Runs one change: blocks repeats, reports failure in words, then reads the truth back from GitHub.
    func perform(_ key: String, _ repo: Repo, _ work: @escaping (GitHubClient) async throws -> Void, demo: @escaping () -> Void = {}, after: (() async -> Void)? = nil) {
        guard pending.insert(key).inserted else { return }
        failure = nil
        Task {
            defer { pending.remove(key) }
            if isDemo {
                try? await Task.sleep(for: .milliseconds(700))
                Motion.run(Motion.enter, demo)
                return
            }
            guard let client = clients[repo.accountID] else { fail(GitHubError.signedOut, repo); return }
            do {
                try await work(client)
                await after?()
                nextCheck[repo.id] = .distantPast
                nextNeeds[repo.accountID] = nil
                nextShipped[repo.accountID] = nil
                dock.nextRound[repo.accountID] = nil
                try? await check(repo, client)
            } catch is CancellationError {
            } catch {
                fail(error, repo) { [weak self] in self?.perform(key, repo, work, demo: demo, after: after) }
            }
        }
    }

    // MARK: Pull requests

    func askMerge(_ pull: PullRequest) {
        guard let repo = repo(of: pull) else { return }
        let d = details[pull.id]
        let passed = parts(for: pull).filter { $0.state == .passed }.count
        var points = [passed == 1 ? "1 check passed" : "\(passed) checks passed"]
        if let d { points.append("\(d.changedFiles) \(d.changedFiles == 1 ? "file changes" : "files change") on \(pull.base): +\(d.additions) −\(d.deletions)") }
        points.append(mergeMethod.label)
        confirmation = Confirmation(
            title: "Merge #\(pull.number) into \(pull.base)?", message: pull.title, points: points,
            reversal: "To take it back you would revert it with a new pull request.", button: "Merge"
        ) { [weak self] in
            guard let self else { return }
            let method = mergeMethod
            perform("merge|\(pull.id)", repo, { try await $0.merge(repo, pull, method: method) }, demo: { [weak self] in self?.demoFinish(pull, .merged) })
        }
    }

    func askAutoMerge(_ pull: PullRequest) {
        guard let repo = repo(of: pull) else { return }
        let left = parts(for: pull).filter(\.state.isLive).count
        confirmation = Confirmation(
            title: "Merge #\(pull.number) when checks pass?", message: pull.title,
            points: [left == 1 ? "1 check still to pass" : "\(left) checks still to pass", "It then merges into \(pull.base) without asking again", mergeMethod.label],
            reversal: "You can cancel until the last check passes.", button: "Merge When Ready"
        ) { [weak self] in self?.setAutoMerge(pull, repo, on: true) }
    }

    func cancelAutoMerge(_ pull: PullRequest) {
        guard let repo = repo(of: pull) else { return }
        setAutoMerge(pull, repo, on: false)
    }

    private func setAutoMerge(_ pull: PullRequest, _ repo: Repo, on: Bool) {
        let method = mergeMethod
        perform("auto|\(pull.id)", repo, { try await $0.setAutoMerge(pull, on: on, method: method) }, demo: { [weak self] in self?.details[pull.id]?.autoMerge = on })
    }

    func markReady(_ pull: PullRequest) {
        guard let repo = repo(of: pull) else { return }
        perform("ready|\(pull.id)", repo, { try await $0.markReady(pull) })
    }

    func askClose(_ pull: PullRequest) {
        guard let repo = repo(of: pull) else { return }
        confirmation = Confirmation(
            title: "Close #\(pull.number) without merging?", message: pull.title, reversal: "You can reopen it as long as its branch exists.",
            button: "Close Pull Request", isRisky: true
        ) { [weak self] in
            self?.perform("close|\(pull.id)", repo, { try await $0.setPull(repo, pull.number, open: false) }, demo: { [weak self] in self?.demoFinish(pull, .closed) })
        }
    }

    func reopen(_ pull: PullRequest) {
        guard let repo = repo(of: pull) else { return }
        perform("reopen|\(pull.id)", repo, { try await $0.setPull(repo, pull.number, open: true) }, after: { [weak self] in await self?.loadPast(repo) })
    }

    // MARK: Actions

    func rerunFailed(_ run: WorkflowRun) {
        guard let repo = repos[run.repoID] else { return }
        perform("rerun|\(run.id)", repo, { try await $0.rerunFailed(repo, run: run.number) }, demo: { [weak self] in self?.demoRerun(run) })
    }

    func rerun(_ job: Job, in run: WorkflowRun) {
        guard let repo = repos[run.repoID] else { return }
        perform("rerun|\(run.id)", repo, { try await $0.rerunJob(repo, job: job.id) }, demo: { [weak self] in self?.demoRerun(run) })
    }

    func askCancel(_ run: WorkflowRun) {
        guard let repo = repos[run.repoID] else { return }
        confirmation = Confirmation(
            title: "Stop “\(run.name)”?", message: "\(repo.name), \(run.branch)", reversal: "Finished jobs keep their result. You can run it again.",
            button: "Stop Run", isRisky: true
        ) { [weak self] in self?.perform("cancel|\(run.id)", repo, { try await $0.cancel(repo, run: run.number) }) }
    }

    // MARK: Insights

    func askFix(_ insight: Insight) {
        guard let fix = insight.fix, let repo = repos[insight.repoID] else { return }
        if fix == .addLicense { compose = .license(repo); return }
        if fix == .addSecurityPolicy { compose = .policy(repo); return }
        confirmation = Confirmation(
            title: fix.question(repo: repo.name), message: "Shipdeck will change this on GitHub:",
            points: insight.changes.map { $0.to == "Deleted" ? "\($0.what) will be deleted" : "\($0.what): \($0.from) → \($0.to)" },
            reversal: fix.reversal, button: fix.action, isRisky: fix.isDestructive
        ) { [weak self] in
            guard let self else { return }
            perform("fix|\(insight.id)", repo, { client in
                if let url = try await client.apply(fix, to: repo) { await MainActor.run { [weak self] in _ = self?.follow(url) } }
            }, demo: { [weak self] in self?.insights[repo.id]?.removeAll { $0.id == insight.id } }, after: { [weak self] in await self?.checkInsights(repo) })
        }
    }

    /// The pull request that already carries this fix.
    func pull(for insight: Insight) -> PullRequest? {
        guard let branch = insight.fix?.branch else { return nil }
        return openPulls[insight.repoID]?.first { $0.branch.hasPrefix(branch) }
    }

    func addLicense(_ license: License, to repo: Repo, year: String, holder: String) {
        addFile("license", repo) { try await $0.addLicense(license, to: repo, year: year, holder: holder) }
    }

    func addPolicy(_ text: String, to repo: Repo, turnOnReports: Bool) {
        addFile("policy", repo) { try await $0.addPolicy(to: repo, text: text, turnOnReports: turnOnReports) }
    }

    private func addFile(_ rule: String, _ repo: Repo, _ work: @escaping (GitHubClient) async throws -> URL?) {
        perform("fix|\(repo.id)|\(rule)", repo, { client in
            if let url = try await work(client) { await MainActor.run { [weak self] in _ = self?.follow(url) } }
        }, demo: { [weak self] in self?.insights[repo.id]?.removeAll { $0.rule == rule } }, after: { [weak self] in await self?.checkInsights(repo) })
    }

    func ignore(_ insight: Insight) {
        Motion.run(Motion.enter) { _ = ignored.insert(insight.id) }
        save()
    }

    func recheck(_ insight: Insight) {
        guard let repo = repos[insight.repoID] else { return }
        Task { await checkInsights(repo) }
    }

    // MARK: Sample data

    private func demoFinish(_ pull: PullRequest, _ state: PullState) {
        var done = pull
        done.state = state
        done.closedAt = now
        openPulls[pull.repoID]?.removeAll { $0.id == pull.id }
        pastPulls[pull.repoID, default: []].insert(done, at: 0)
        tab = .past
        selectedPull = done.id
        shelf.pulls[done.id] = done
    }

    private func demoRerun(_ run: WorkflowRun) {
        guard let at = runs[run.repoID]?.firstIndex(where: { $0.id == run.id }) else { return }
        runs[run.repoID]?[at].state = .running
        runs[run.repoID]?[at].startedAt = now
        jobs[run.id] = jobs[run.id]?.map { job in
            guard job.state == .failed else { return job }
            var j = job
            j.state = .running
            j.startedAt = now
            j.completedAt = nil
            j.steps = j.steps.enumerated().map { i, s in Step(number: s.number, name: s.name, state: i == 0 ? .running : .waiting) }
            return j
        }
    }
}
