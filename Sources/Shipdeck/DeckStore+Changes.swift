import AppKit
import ShipdeckCore
import SwiftUI

/// Changes to conversations, reviews, issues, files and releases. As everywhere, what is hard to take back asks first.
extension DeckStore {

    private func home(_ repo: Repo.ID) -> Repo? { repos[repo] }
    func isMe(_ login: String?, in repo: Repo.ID) -> Bool { accounts.first { $0.id == repos[repo]?.accountID }?.login == login }

    // MARK: Words

    func comment(_ text: String, on number: Int, in repo: Repo.ID, sent: @escaping () -> Void) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let home = home(repo) else { return }
        perform("comment|\(repo)#\(number)", home, { client in
            try await client.comment(home, number, text: words)
            await MainActor.run { sent() }
        }, demo: { [weak self] in
            guard let self else { return }
            timelines["\(repo)#\(number)", default: []].append(TimelineItem(id: UUID().uuidString, kind: .comment, actor: accounts.first?.login ?? "", date: now, text: words, login: accounts.first?.login, commentID: 1))
            sent()
        })
    }

    func editText(_ old: String, title: String, _ save: @escaping (String) -> Void) { compose = .text(title: title, text: old, button: "Save", save: save) }

    func editDescription(_ text: String, _ number: Int, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        editText(text, title: "Edit description") { [weak self] new in self?.perform("edit|\(repo)#\(number)", home, { try await $0.edit(home, number, text: new) }) }
    }

    func rename(_ title: String, _ number: Int, in repo: Repo.ID) {
        let words = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let home = home(repo) else { return }
        perform("edit|\(repo)#\(number)", home, { try await $0.edit(home, number, title: words) }, after: { [weak self] in
            guard let self, var pull = shelf.pulls["\(repo)#\(number)"] else { return }
            pull.title = words
            shelf.pulls[pull.id] = pull
        })
    }

    func editComment(_ id: Int, _ text: String, onLine: Bool = false, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        editText(text, title: "Edit comment") { [weak self] new in self?.perform("comment|\(id)", home, { try await $0.editComment(home, id, onLine: onLine, text: new) }) }
    }

    func askDeleteComment(_ id: Int, _ text: String, onLine: Bool = false, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        confirmation = Confirmation(title: "Delete this comment?", message: String(text.prefix(140)), reversal: "This can’t be undone.", button: "Delete Comment", isRisky: true) { [weak self] in
            self?.perform("comment|\(id)", home, { try await $0.deleteComment(home, id, onLine: onLine) })
        }
    }

    func react(_ name: String, _ number: Int, comment: Int?, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        perform("react|\(number)|\(comment ?? 0)|\(name)", home, { try await $0.react(home, number, comment: comment, name) })
    }

    // MARK: Labels and people

    func toggle(label: String, _ current: [String], _ number: Int, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        let next = current.contains(label) ? current.filter { $0 != label } : current + [label]
        perform("labels|\(repo)#\(number)", home, { try await $0.setLabels(home, number, next) })
    }

    func toggle(assignee: String, _ current: [String], _ number: Int, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        perform("people|\(repo)#\(number)", home, { try await $0.assign(home, number, assignee, on: !current.contains(assignee)) })
    }

    func toggle(reviewer: String, _ current: [String], _ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        perform("people|\(pull.id)", home, { try await $0.requestReview(home, pull.number, reviewer, on: !current.contains(reviewer)) })
    }

    // MARK: Reviews

    func addDraft(_ draft: DraftComment, _ pull: PullRequest) {
        shelf.drafts[pull.id, default: []].removeAll { $0.id == draft.id }
        shelf.drafts[pull.id, default: []].append(draft)
    }

    func removeDraft(_ draft: DraftComment, _ pull: PullRequest) { shelf.drafts[pull.id]?.removeAll { $0.id == draft.id } }

    func comment(_ draft: DraftComment, _ pull: PullRequest, sent: @escaping () -> Void) {
        guard let home = home(pull.repoID) else { return }
        perform("line|\(pull.id)", home, { client in
            try await client.commentOnLine(home, pull, draft)
            await MainActor.run { sent() }
        }, demo: sent)
    }

    func submitReview(_ verdict: Verdict, text: String, _ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        let drafts = shelf.drafts[pull.id] ?? []
        perform("review|\(pull.id)", home, { client in
            try await client.review(home, pull, verdict, text: text, comments: drafts)
            await MainActor.run { [weak self] in self?.shelf.drafts[pull.id] = nil }
        }, demo: { [weak self] in self?.shelf.drafts[pull.id] = nil })
    }

    func reply(_ text: String, to thread: ReviewThread, _ pull: PullRequest, sent: @escaping () -> Void) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let first = thread.comments.first, let home = home(pull.repoID) else { return }
        perform("reply|\(thread.id)", home, { client in
            try await client.reply(home, pull: pull.number, to: first.id, text: words)
            await MainActor.run { sent() }
        }, demo: sent)
    }

    func resolve(_ thread: ReviewThread, _ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        perform("resolve|\(thread.id)", home, { try await $0.resolve(thread.id, !thread.isResolved) }, demo: { [weak self] in
            guard let self, let at = shelf.threads["threads|\(pull.id)"]?.firstIndex(where: { $0.id == thread.id }) else { return }
            shelf.threads["threads|\(pull.id)"]?[at].isResolved.toggle()
        })
    }

    // MARK: Pull requests

    func updateBranch(_ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        perform("update|\(pull.id)", home, { try await $0.updateBranch(home, pull) })
    }

    func convertToDraft(_ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        perform("ready|\(pull.id)", home, { try await $0.convertToDraft(pull) })
    }

    func askRevert(_ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        confirmation = Confirmation(title: "Revert #\(pull.number)?", message: pull.title, points: ["Opens a new pull request that takes these changes back"], reversal: "Nothing changes on \(pull.base) until you merge it.", button: "Create Revert") { [weak self] in
            self?.perform("revert|\(pull.id)", home, { client in
                let number = try await client.revert(pull)
                await MainActor.run { [weak self] in self?.open(number, in: home) }
            })
        }
    }

    func askDeleteBranch(_ pull: PullRequest) {
        guard let home = home(pull.repoID) else { return }
        confirmation = Confirmation(
            title: "Delete the branch \(pull.branch)?", message: "\(home.name), #\(pull.number)", points: pull.state == .merged ? [] : ["This pull request was not merged, so its commits exist only on this branch"],
            reversal: "You can restore it on GitHub from this pull request.", button: "Delete Branch", isRisky: true
        ) { [weak self] in self?.perform("branch|\(pull.id)", home, { try await $0.deleteBranch(home, pull.branch) }) }
    }

    func createPull(title: String, text: String, from head: String, into base: String, draft: Bool) {
        guard let home = currentRepo else { return }
        perform("create|\(home.id)", home, { client in
            let number = try await client.createPull(home, title: title, text: text, from: head, into: base, draft: draft)
            let (pull, detail) = try await client.pull(home, number)
            await MainActor.run { [weak self] in
                self?.shelf.pulls[pull.id] = pull
                self?.details[pull.id] = detail
                self?.open(pull)
            }
        })
    }

    // MARK: Issues

    func createIssue(title: String, text: String, labels: [String]) {
        guard let home = currentRepo else { return }
        perform("create|\(home.id)", home, { client in
            let number = try await client.createIssue(home, title: title, text: text, labels: labels)
            let issue = try await client.issue(home, number).issue
            await MainActor.run { [weak self] in
                guard let self else { return }
                shelf.issue[issue.id] = issue
                issuesOpen = true
                go(.issues, in: home.id)
                pick(String(number))
            }
        })
    }

    func askClose(_ issue: Issue, notPlanned: Bool) {
        guard let home = home(issue.repoID) else { return }
        confirmation = Confirmation(title: "Close #\(issue.number) as \(notPlanned ? "not planned" : "completed")?", message: issue.title, reversal: "You can reopen it at any time.", button: "Close Issue") { [weak self] in
            self?.perform("issue|\(issue.id)", home, { try await $0.setIssue(home, issue.number, open: false, notPlanned: notPlanned) }, demo: { [weak self] in self?.shelf.issue[issue.id] = { var i = issue; i.isOpen = false; return i }() })
        }
    }

    func reopen(_ issue: Issue) {
        guard let home = home(issue.repoID) else { return }
        perform("issue|\(issue.id)", home, { try await $0.setIssue(home, issue.number, open: true) }, demo: { [weak self] in self?.shelf.issue[issue.id] = { var i = issue; i.isOpen = true; return i }() })
    }

    // MARK: Code

    func askCommit(_ file: FileBody, text: String, message: String, to branch: String, in repo: Repo.ID, done: @escaping () -> Void) {
        guard let home = home(repo) else { return }
        confirmation = Confirmation(title: "Commit to \(branch)?", message: message, points: ["\(file.path) changes on GitHub right away", "Workflows that listen to \(branch) start"], reversal: "To take it back, commit the old text again.", button: "Commit") { [weak self] in
            self?.perform("commit|\(repo)|\(file.path)", home, { client in
                try await client.save(home, file, text: text, message: message, branch: branch)
                await MainActor.run { done() }
            }, demo: done)
        }
    }

    // MARK: Actions

    func rerunAll(_ run: WorkflowRun) {
        guard let home = home(run.repoID) else { return }
        perform("rerun|\(run.id)", home, { try await $0.rerunAll(home, run: run.number) })
    }

    func start(_ workflow: Workflow, on ref: String, inputs: [String: String]) {
        guard let home = currentRepo else { return }
        perform("start|\(home.id)", home, { client in
            try await client.start(home, workflow: workflow.id, ref: ref, inputs: inputs)
            // GitHub needs a moment before the run shows up in its list.
            try? await Task.sleep(for: .seconds(3))
        })
    }

    // MARK: Releases

    func createRelease(tag: String, target: String, name: String, text: String, writesNotes: Bool, draft: Bool, prerelease: Bool) {
        guard let home = currentRepo else { return }
        perform("create|\(home.id)", home, { try await $0.createRelease(home, tag: tag, target: target, name: name, text: text, writesNotes: writesNotes, draft: draft, prerelease: prerelease) })
    }

    func askPublish(_ release: PublishedRelease, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        confirmation = Confirmation(title: "Publish \(release.name)?", message: "\(home.name), \(release.tag)", points: ["Everyone who can see the repository can see the release", "People who watch it get a notification"], reversal: "You can delete the release later, but not the notification.", button: "Publish") { [weak self] in
            self?.perform("release|\(release.id)", home, { try await $0.publish(home, release.id) })
        }
    }

    func askDelete(_ release: PublishedRelease, in repo: Repo.ID) {
        guard let home = home(repo) else { return }
        confirmation = Confirmation(title: "Delete the release \(release.name)?", message: "\(home.name), \(release.tag)", points: release.assets.isEmpty ? [] : ["Its \(release.assets.count == 1 ? "file is" : "\(release.assets.count) files are") deleted too"], reversal: "This can’t be undone. The tag stays.", button: "Delete Release", isRisky: true) { [weak self] in
            self?.picked["\(repo)|releases"] = nil
            self?.perform("release|\(release.id)", home, { try await $0.deleteRelease(home, release.id) })
        }
    }

    // MARK: Files for this Mac

    func download(_ name: String, key: String, in repo: Repo.ID, _ read: @escaping (GitHubClient, Repo) async throws -> Data) {
        guard let home = home(repo) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = .downloadsDirectory
        guard panel.runModal() == .OK, let place = panel.url else { return }
        perform(key, home, { client in
            let data = try await read(client, home)
            do { try data.write(to: place, options: .atomic) } catch { throw GitHubError.rejected("The file could not be saved: \(error.localizedDescription)") }
            await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([place]) }
        })
    }

    /// GitHub's rendering of what is being written.
    func preview(_ text: String, in repo: Repo.ID) async -> String? {
        guard !isDemo, let home = repos[repo], let client = clients[home.accountID] else { return nil }
        return try? await client.preview(home, text)
    }
}
