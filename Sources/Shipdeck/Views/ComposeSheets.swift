import ShipdeckCore
import SwiftUI

/// Writing something new: a pull request, an issue, a release, a review, or a change to existing text.
struct ComposeSheet: View {
    let compose: Compose

    var body: some View {
        Group {
            switch compose {
            case .pull: NewPull()
            case .issue: NewIssue()
            case .release: NewRelease()
            case .workflow: StartWorkflow()
            case .license(let repo): LicenseSheet(repo: repo)
            case .policy(let repo): PolicySheet(repo: repo)
            case .setup(let repo): SetupSheet(repo: repo)
            case .ship(let repo): ShipSheet(repo: repo)
            case .beta(let repo): ShipSheet(repo: repo, isBeta: true)
            case .version(let repo): VersionSheet(repo: repo)
            case .secret(let repo, let name): SecretSheet(repo: repo, name: name)
            case .recap(let period): RecapSheet(period: period)
            case .review(let pull): ReviewSheet(pull: pull)
            case .text(let title, let text, let button, let save): TextSheet(title: title, text: text, button: button, save: save)
            }
        }
        .background(Theme.solidMuted).foregroundStyle(Theme.text).font(.system(size: 13)).tint(Theme.accent)
    }
}

struct SheetFrame<Content: View, Extra: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let button: String
    let isReady: Bool
    var width: CGFloat = 640
    /// The button leads to the next step instead of closing the sheet.
    var staysOpen = false
    let send: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 16, weight: .semibold))
            content
            HStack(spacing: 8) {
                extra
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.cancelAction)
                Button(button) { if !staysOpen { dismiss() }; send() }.buttonStyle(DeckButton(kind: .go)).disabled(!isReady).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(24).frame(width: width)
    }
}

/// A one-line field in the app's look.
struct SheetLine: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(prompt, text: $text).textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 30)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
    }
}

/// Markdown with GitHub's preview.
private struct Words: View {
    @Environment(DeckStore.self) private var store
    @Binding var text: String
    var height: CGFloat = 220
    @State private var isPreview = false
    @State private var html: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Mode", selection: $isPreview) { Text("Write").tag(false); Text("Preview").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Group {
                if isPreview {
                    ScrollView { MarkdownView(text, html: html).padding(12) }.task { if let repo = store.currentRepo?.id { html = await store.preview(text, in: repo) } }
                } else {
                    TextEditor(text: $text).font(.system(size: 13)).scrollContentBackground(.hidden).padding(8)
                }
            }
            .frame(height: height).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
        }
    }
}

private struct TextSheet: View {
    let title: String
    @State var text: String
    let button: String
    let save: (String) -> Void

    var body: some View { SheetFrame(title: title, button: button, isReady: true, send: { save(text) }) { Words(text: $text, height: 340) } extra: { EmptyView() } }
}

private struct NewPull: View {
    @Environment(DeckStore.self) private var store
    @State private var title = ""
    @State private var text = ""
    @State private var head = ""
    @State private var base = ""
    @State private var isDraft = false

    var body: some View {
        if let repo = store.currentRepo {
            SheetFrame(title: "New pull request in \(repo.name)", button: isDraft ? "Create Draft" : "Create Pull Request", isReady: !title.isEmpty && !head.isEmpty && head != base, send: {
                store.createPull(title: title, text: text, from: head, into: base, draft: isDraft)
            }) {
                HStack(spacing: 10) {
                    BranchPicker(repo: repo.id, current: head.isEmpty ? "Choose a branch" : head) { name in
                        head = name
                        if title.isEmpty { title = (name.split(separator: "/").last ?? "").replacingOccurrences(of: "-", with: " ").capitalizedFirst }
                    }
                    Text("into").foregroundStyle(Theme.secondary)
                    BranchPicker(repo: repo.id, current: base) { base = $0 }
                }
                SheetLine(prompt: "Title", text: $title)
                Words(text: $text)
            } extra: { Toggle("Draft", isOn: $isDraft) }
            .onAppear { base = repo.defaultBranch; store.load(\.branches, "branches|\(repo.id)", repo) { try await $0.branches(repo) } }
        }
    }
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

private struct NewIssue: View {
    @Environment(DeckStore.self) private var store
    @State private var title = ""
    @State private var text = ""
    @State private var labels: [String] = []

    var body: some View {
        if let repo = store.currentRepo {
            let all = store.shelf.labels["labels|\(repo.id)"] ?? []
            SheetFrame(title: "New issue in \(repo.name)", button: "Create Issue", isReady: !title.trimmingCharacters(in: .whitespaces).isEmpty, send: { store.createIssue(title: title, text: text, labels: labels) }) {
                SheetLine(prompt: "Title", text: $title)
                Words(text: $text)
                if !labels.isEmpty { FlowRow { ForEach(all.filter { labels.contains($0.name) }) { LabelChip(label: $0) } } }
            } extra: {
                Menu("Labels") { ForEach(all) { l in Toggle(l.name, isOn: Binding { labels.contains(l.name) } set: { on in if on { labels.append(l.name) } else { labels.removeAll { $0 == l.name } } }) } }
                    .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize().disabled(all.isEmpty)
            }
            .onAppear { store.load(\.labels, "labels|\(repo.id)", repo) { try await $0.labels(repo) } }
        }
    }
}

private struct NewRelease: View {
    @Environment(DeckStore.self) private var store
    @State private var tag = ""
    @State private var target = ""
    @State private var name = ""
    @State private var text = ""
    @State private var writesNotes = true
    @State private var isDraft = true
    @State private var isPrerelease = false

    var body: some View {
        if let repo = store.currentRepo {
            SheetFrame(title: "New release in \(repo.name)", button: isDraft ? "Save Draft" : "Publish Release", isReady: !tag.trimmingCharacters(in: .whitespaces).isEmpty, send: {
                store.createRelease(tag: tag, target: target, name: name.isEmpty ? tag : name, text: text, writesNotes: writesNotes, draft: isDraft, prerelease: isPrerelease)
            }) {
                HStack(spacing: 10) { SheetLine(prompt: "Tag, such as v1.2.0", text: $tag); Text("on").foregroundStyle(Theme.secondary); BranchPicker(repo: repo.id, current: target) { target = $0 } }
                SheetLine(prompt: "Title", text: $name)
                Words(text: $text)
                Toggle("Add GitHub’s list of what changed since the last release", isOn: $writesNotes)
                if !isDraft { Text("Publishing makes the release and its tag visible to everyone who can see the repository.").foregroundStyle(Theme.secondary) }
            } extra: { Toggle("Draft", isOn: $isDraft); Toggle("Pre-release", isOn: $isPrerelease) }
            .onAppear { target = repo.defaultBranch; store.load(\.branches, "branches|\(repo.id)", repo) { try await $0.branches(repo) } }
        }
    }
}

private struct StartWorkflow: View {
    @Environment(DeckStore.self) private var store
    @State private var picked: Int?
    @State private var ref = ""
    /// What was typed, by workflow and input, so switching back and forth loses nothing.
    @State private var typed: [String: String] = [:]

    var body: some View {
        if let repo = store.currentRepo {
            let key = "forms|\(repo.id)|\(ref)", forms = store.shelf.forms[key]
            let form = forms.flatMap { all in all.first { $0.id == picked } ?? all.first { $0.id == store.runsWorkflow } ?? all.first }
            let isReady = form.map { f in f.inputs.allSatisfy { $0.problem(value(f, $0)) == nil } } ?? false
            SheetFrame(title: "Run a workflow", button: "Run Workflow", isReady: isReady, send: {
                guard let form else { return }
                store.start(form.workflow, on: ref, inputs: Dictionary(form.inputs.map { ($0.name, value(form, $0)) }.filter { !$0.1.isEmpty }, uniquingKeysWith: { a, _ in a }))
            }) {
                HStack(spacing: 8) { Text("Branch").frame(width: 72, alignment: .leading); BranchPicker(repo: repo.id, current: ref) { ref = $0 } }
                if let forms, let form {
                    HStack(spacing: 8) {
                        Text("Workflow").frame(width: 72, alignment: .leading)
                        Picker("Workflow", selection: Binding { form.id } set: { picked = $0 }) { ForEach(forms) { Text($0.workflow.name).tag($0.id) } }.labelsHidden()
                    }
                    if form.inputs.isEmpty {
                        Text("This workflow asks for nothing.").foregroundStyle(Theme.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) { ForEach(form.inputs) { field($0, form, repo) } }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: min(CGFloat(form.inputs.count) * 68 + 14, 340)).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
                    }
                } else if forms != nil {
                    Text("No workflow on this branch can be run by hand. One can be once it has a workflow_dispatch trigger.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                } else { Waiting(key: key) { read(repo) }.frame(height: 80) }
            } extra: { EmptyView() }
            .onAppear { ref = repo.defaultBranch; store.load(\.branches, "branches|\(repo.id)", repo) { try await $0.branches(repo) } }
            .onChange(of: ref) { read(repo) }
        }
    }

    private func read(_ repo: Repo) {
        let ref = ref
        store.load(\.forms, "forms|\(repo.id)|\(ref)", repo) { try await $0.forms(repo, ref: ref) }
        store.load(\.environments, "environments|\(repo.id)", repo, once: true) { try await $0.environments(repo) }
    }

    private func value(_ form: WorkflowForm, _ input: WorkflowInput) -> String { typed["\(form.id)|\(input.name)"] ?? input.value }

    @ViewBuilder private func field(_ input: WorkflowInput, _ form: WorkflowForm, _ repo: Repo) -> some View {
        let text = Binding { value(form, input) } set: { typed["\(form.id)|\(input.name)"] = $0 }
        VStack(alignment: .leading, spacing: 5) {
            if input.kind == .toggle {
                Toggle(isOn: Binding { text.wrappedValue == "true" } set: { text.wrappedValue = $0 ? "true" : "false" }) { Text(input.about.isEmpty ? input.name : input.about).fixedSize(horizontal: false, vertical: true) }.toggleStyle(.checkbox).help(input.name)
            } else {
                HStack(spacing: 6) {
                    Text(input.about.isEmpty ? input.name : input.about).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                    if let problem = input.problem(text.wrappedValue) { Text(problem).font(.system(size: 12)).foregroundStyle(problem == "Needed" ? Theme.secondary : Theme.red) }
                }
                .help(input.name)
                switch input.kind {
                case .choice(let all): Picker(input.name, selection: text) { ForEach(all, id: \.self) { Text($0).tag($0) } }.labelsHidden().fixedSize()
                case .environment:
                    let all = store.shelf.environments["environments|\(repo.id)"] ?? []
                    if all.isEmpty { SheetLine(prompt: "Environment", text: text) } else { Picker(input.name, selection: text) { Text("None").tag(""); ForEach(all, id: \.self) { Text($0).tag($0) } }.labelsHidden().fixedSize() }
                default: SheetLine(prompt: input.name, text: text)
                }
            }
        }
    }
}

private struct ReviewSheet: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest
    @State private var verdict: Verdict = .comment
    @State private var text = ""

    var body: some View {
        let drafts = store.shelf.drafts[pull.id] ?? []
        // GitHub does not let people judge their own pull request.
        let mine = store.isMe(pull.authorLogin, in: pull.repoID)
        SheetFrame(title: "Review #\(pull.number)", button: "Submit Review", isReady: verdict == .approve || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!drafts.isEmpty && verdict == .comment), send: { store.submitReview(verdict, text: text, pull) }) {
            Words(text: $text, height: 160)
            Picker("Verdict", selection: $verdict) {
                Text("Comment").tag(Verdict.comment)
                if !mine {
                    Text("Approve").tag(Verdict.approve)
                    Text("Request changes").tag(Verdict.requestChanges)
                }
            }
            .pickerStyle(.radioGroup).labelsHidden()
            if mine { Text("This is your own pull request, so GitHub takes comments only.").foregroundStyle(Theme.secondary) }
            if !drafts.isEmpty { Text(drafts.count == 1 ? "1 line comment is sent with it." : "\(drafts.count) line comments are sent with it.").foregroundStyle(Theme.secondary) }
        } extra: { EmptyView() }
    }
}

// MARK: - Files a repository should have

private struct LicenseSheet: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    @State private var picked: String? = AppInfo.isSnapshot ? "mit" : nil
    @State private var holder = ""
    @State private var year = String(Calendar.current.component(.year, from: Date()))

    private var account: Account? { store.accounts.first { $0.id == repo.accountID } }
    private var listKey: String { "licenses|\(repo.accountID)" }
    private func key(_ license: String) -> String { "license|\(repo.accountID)|\(license)" }

    var body: some View {
        let license = picked.flatMap { store.shelf.license[key($0)] }
        let named = license?.namesHolder == true
        SheetFrame(title: "Add a license to \(repo.name)", button: "Open Pull Request", isReady: license?.body != nil && (!named || !holder.trimmingCharacters(in: .whitespaces).isEmpty)) {
            if let license { store.addLicense(license, to: repo, year: year, holder: holder.trimmingCharacters(in: .whitespaces)) }
        } content: {
            HStack(spacing: 0) {
                list.frame(width: 220)
                Rectangle().fill(Theme.border).frame(width: 1)
                Group {
                    if let license { detail(license) } else if let picked { Waiting(key: key(picked)) { read(picked) } } else {
                        Text("Pick a license to see what it allows.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: 400).background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
        } extra: {
            Text("Nothing changes on \(repo.defaultBranch) until you merge it.").foregroundStyle(Theme.secondary)
        }
        .onAppear {
            holder = repo.ownerIsOrg ? repo.owner : account?.name ?? repo.owner
            store.load(\.licenses, listKey, repo, once: true) { try await $0.licenses() }
        }
        .onChange(of: picked) { _, key in if let key { read(key) } }
    }

    private func read(_ license: String) { store.load(\.license, key(license), repo, once: true) { try await $0.license(license) } }

    @ViewBuilder private var list: some View {
        if let all = store.shelf.licenses[listKey] {
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(all) { item in
                        RowButton(isSelected: picked == item.key) { picked = item.key } label: {
                            Text(item.name).lineLimit(2).multilineTextAlignment(.leading).padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(6)
            }
        } else { Waiting(key: listKey) { store.load(\.licenses, listKey, repo) { try await $0.licenses() } } }
    }

    private func detail(_ license: License) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let about = license.description { Text(about.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)).fixedSize(horizontal: false, vertical: true) }
                HStack(alignment: .top, spacing: 14) {
                    tags("People may", license.permissions)
                    tags("They must", license.conditions)
                    tags("Not included", license.limitations)
                }
                if license.namesHolder {
                    HStack(spacing: 8) {
                        Text("Copyright").foregroundStyle(Theme.secondary)
                        SheetLine(prompt: "Year", text: $year).frame(width: 64)
                        SheetLine(prompt: "Your name or company", text: $holder)
                    }
                }
                Text(license.text(year: year, holder: holder) ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tags(_ title: String, _ all: [String]?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).fontWeight(.medium)
            ForEach(all ?? [], id: \.self) { Text(License.words($0)).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            if all?.isEmpty != false { Text("Nothing").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PolicySheet: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    @State private var text = ""
    @State private var turnsOn = true

    var body: some View {
        SheetFrame(title: "Add a security policy to \(repo.name)", button: "Open Pull Request", isReady: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            store.addPolicy(text.hasSuffix("\n") ? text : text + "\n", to: repo, turnOnReports: turnsOn)
        } content: {
            TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).padding(8).frame(height: 240)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
            Toggle(isOn: $turnsOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Turn on private vulnerability reporting")
                    Text("Changes a repository setting right away, so the link in the policy works. You can turn it off in the repository’s settings.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
        } extra: {
            Text("The file waits in the pull request until you merge it.").foregroundStyle(Theme.secondary)
        }
        .onAppear { if text.isEmpty { text = GitHubClient.securityPolicy(for: repo) } }
    }
}
