import ShipdeckCore
import SwiftUI

/// A comment or description in its box, the way GitHub frames it: who and when on top, then the words, then reactions.
struct CommentCard: View {
    @Environment(DeckStore.self) private var store
    let author: String
    var login: String?
    var action = "commented"
    let date: Date
    let text: String
    var html: String?
    var reactions: Reactions?
    var limit: CGFloat = 900
    /// Adds a reaction. Without it, the bar is hidden.
    var react: ((String) -> Void)?
    var edit: (() -> Void)?
    var delete: (() -> Void)?
    var quote: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Badge(text: String(author.prefix(2)).uppercased(), color: Theme.badge(for: author), size: 20)
                (Text(author).fontWeight(.semibold) + Text(" \(action)").foregroundStyle(Theme.secondary)).lineLimit(1)
                Text(Clock.ago(date, now: store.now)).caption().monospacedDigit().help(date.formatted(date: .long, time: .shortened))
                Spacer()
                if edit != nil || delete != nil || quote != nil {
                    Menu {
                        if let quote { Button("Quote Reply") { quote(text.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n") + "\n\n") } }
                        Button("Copy Text") { copy(text) }
                        if let edit { Button("Edit…", action: edit) }
                        if let delete { Divider(); Button("Delete…", role: .destructive, action: delete) }
                    } label: { IconView(icon: .more, size: 14).foregroundStyle(Theme.secondary) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Comment actions")
                }
            }
            .padding(.horizontal, 12).frame(height: 36).background(Theme.muted).hairline(.bottom)

            VStack(alignment: .leading, spacing: 12) {
                if text.isEmpty && (html ?? "").isEmpty { Text("No description provided.").italic().foregroundStyle(Theme.secondary) } else { FoldingText(text: text, html: html, limit: limit) }
                if let react { ReactionBar(reactions: reactions ?? .init(), react: react) }
            }
            .padding(12)
        }
        .background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
    }
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

private struct ReactionBar: View {
    let reactions: Reactions
    let react: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(Reactions.all, id: \.name) { r in Button("\(r.emoji)  \(r.name == "+1" ? "Thumbs up" : r.name == "-1" ? "Thumbs down" : r.name.capitalized)") { react(r.name) } }
            } label: { IconView(icon: .smiley, size: 14).foregroundStyle(Theme.secondary) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Add a reaction")
            ForEach(reactions.shown, id: \.name) { r in
                Button { react(r.name) } label: {
                    Text("\(r.emoji) \(r.count)").font(.system(size: 12)).monospacedDigit().padding(.horizontal, 8).frame(height: 24).overlay { Capsule().strokeBorder(Theme.border) }.contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Where you write. The preview is GitHub's own rendering.
struct Composer: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo.ID
    @Binding var text: String
    var prompt: String
    var button = "Comment"
    var isBusy = false
    var minHeight: CGFloat = 76
    var focused: FocusState<Bool>.Binding?
    var cancel: (() -> Void)?
    /// A second way to send, such as adding to a review.
    var other: (title: String, run: () -> Void)?
    let send: () -> Void
    @State private var isPreview = false
    @State private var html: String?

    var body: some View {
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                mode("Write", false)
                mode("Preview", true)
                Spacer()
            }
            .padding(.horizontal, 6).frame(height: 34).background(Theme.muted).hairline(.bottom)
            if isPreview {
                MarkdownView(text, html: html).padding(12).frame(minHeight: minHeight, alignment: .topLeading)
                    .task { html = await store.preview(text, in: repo) }
            } else {
                editor
            }
            HStack(spacing: 8) {
                Text("Markdown works here").caption()
                Spacer()
                if let cancel { Button("Cancel", action: cancel).buttonStyle(DeckButton()) }
                if let other { Button(other.title, action: other.run).buttonStyle(DeckButton()).disabled(isEmpty || isBusy) }
                Button(isBusy ? "Sending…" : button, action: send).buttonStyle(DeckButton(kind: .go)).disabled(isEmpty || isBusy).keyboardShortcut(.return, modifiers: .command).help("\(button) (⌘↩)")
            }
            .padding(.horizontal, 10).padding(.vertical, 8).hairline(.top)
        }
        .background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
    }

    @ViewBuilder private var editor: some View {
        let field = TextField(prompt, text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(3...16).lineSpacing(3)
            .padding(12).frame(minHeight: minHeight, alignment: .topLeading)
        if let focused { field.focused(focused) } else { field }
    }

    private func mode(_ title: String, _ value: Bool) -> some View {
        Button { isPreview = value } label: {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(isPreview == value ? Theme.text : Theme.secondary)
                .padding(.horizontal, 10).frame(height: 24).background(isPreview == value ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Everything on a pull request or issue in the order it happened, like the Conversation tab on GitHub.
struct ConversationView: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo.ID
    let number: Int
    var pull: PullRequest?
    let author: String
    let login: String
    let created: Date
    let text: String
    var html: String?
    var reactions: Reactions?
    @State private var draft = ""
    @FocusState private var isWriting: Bool

    private var id: String { "\(repo)#\(number)" }

    var body: some View {
        let items = store.timelines[id]
        let threads = store.shelf.threads["threads|\(id)"] ?? []
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CommentCard(
                        author: author, login: login, action: "opened this", date: created, text: text, html: html, reactions: reactions, limit: 2400,
                        react: { store.react($0, number, comment: nil, in: repo) },
                        edit: { store.editDescription(text, number, in: repo) }, quote: quote
                    )
                    line(16)
                    if let items {
                        ForEach(items) { item in
                            row(item, threads.filter { $0.reviewID != nil && $0.reviewID == item.commentID }).transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    } else {
                        ForEach(0..<3, id: \.self) { _ in Placeholder().frame(height: 44) }
                    }
                    if let pull { ForEach(store.runs(for: pull)) { run in runRow(run) } }
                    Composer(repo: repo, text: $draft, prompt: "Comment, or tell the agent what to change", isBusy: store.isPending("comment|\(id)"), focused: $isWriting) {
                        store.comment(draft, on: number, in: repo) { draft = "" }
                    }
                    .padding(.top, 6).id("composer")
                }
                .padding(24).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: store.prefill) { _, words in
                guard let words else { return }
                draft = words
                store.prefill = nil
                isWriting = true
                withAnimation(Motion.isReduced ? nil : Motion.move) { scroll.scrollTo("composer", anchor: .bottom) }
            }
        }
    }

    private func quote(_ words: String) { store.prefill = words }

    private func line(_ height: CGFloat) -> some View { Rectangle().fill(Theme.border).frame(width: 2, height: height).padding(.leading, 21) }

    @ViewBuilder private func row(_ item: TimelineItem, _ threads: [ReviewThread]) -> some View {
        switch item.kind {
        case .comment:
            CommentCard(
                author: item.actor, login: item.login, date: item.date, text: item.text ?? "", html: item.html, reactions: item.reactions,
                react: reaction(to: item), edit: editing(item), delete: deleting(item),
                quote: quote
            )
            line(16)
        case .approved, .changesRequested, .reviewed:
            // Replies to a line comment arrive as empty reviews. Their thread already shows them.
            if item.kind != .reviewed || item.text != nil || !threads.isEmpty {
                small(item)
                if item.text != nil {
                    CommentCard(author: item.actor, login: item.login, action: "wrote", date: item.date, text: item.text ?? "", html: item.html, quote: quote).padding(.leading, 34)
                    line(12)
                }
                if let pull {
                    ForEach(threads) { thread in
                        ThreadCard(thread: thread, pull: pull, showsCode: true).padding(.leading, 34)
                        line(12)
                    }
                }
            }
        default: small(item)
        }
    }

    private func reaction(to item: TimelineItem) -> ((String) -> Void)? {
        guard let id = item.commentID else { return nil }
        return { name in store.react(name, number, comment: id, in: repo) }
    }

    private func editing(_ item: TimelineItem) -> (() -> Void)? {
        guard let id = item.commentID, isMine(item) else { return nil }
        return { store.editComment(id, item.text ?? "", in: repo) }
    }

    private func deleting(_ item: TimelineItem) -> (() -> Void)? {
        guard let id = item.commentID, isMine(item) else { return nil }
        return { store.askDeleteComment(id, item.text ?? "", in: repo) }
    }

    private func isMine(_ item: TimelineItem) -> Bool { item.commentID != nil && (store.isMe(item.login, in: repo) || store.repos[repo]?.canPush == true) }

    private func small(_ item: TimelineItem) -> some View {
        let look = look(item.kind)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle().fill(look.wash)
                    IconView(icon: look.icon, size: 14).foregroundStyle(look.tint)
                }
                .frame(width: 28, height: 28).padding(.leading, 8)
                EventWords(item: item, repo: repo, isMe: store.isMe(item.login ?? item.actor, in: repo))
                Spacer(minLength: 8)
                Text(Clock.ago(item.date, now: store.now)).caption().monospacedDigit().help(item.date.formatted(date: .long, time: .shortened))
            }
            .frame(minHeight: 28)
            line(12)
        }
    }

    private func runRow(_ run: WorkflowRun) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack { Circle().fill(run.state.look.wash); StateIcon(state: run.state, size: 14) }.frame(width: 28, height: 28).padding(.leading, 8)
                Button { store.push(.run(run.id)) } label: {
                    (Text(run.name).fontWeight(.semibold) + Text(" \(words(run))").foregroundStyle(Theme.secondary)).lineLimit(1).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Show jobs and logs")
                Spacer(minLength: 8)
                Text(run.state.isLive ? "now" : Clock.ago(run.updatedAt, now: store.now)).caption().monospacedDigit()
            }
            .frame(minHeight: 28)
            line(12)
        }
    }

    private func words(_ run: WorkflowRun) -> String {
        let jobs = store.jobs[run.id] ?? []
        return switch run.state {
        case .waiting: "is waiting to start"
        case .running: "is running, \(jobs.filter { !$0.state.isLive }.count) of \(jobs.count) jobs done"
        case .passed: "passed in \(Clock.length(run.duration ?? 0))"
        case .failed: "failed after \(Clock.length(run.duration ?? 0))"
        case .skipped: "was skipped"
        case .cancelled: "was cancelled"
        }
    }

    private func look(_ kind: TimelineItem.Kind) -> (icon: Icon, tint: Color, wash: Color) {
        switch kind {
        case .approved: (.check, .white, Theme.greenFill)
        case .changesRequested: (.review, .white, Theme.redFill)
        case .merged: (.merged, .white, Theme.purpleFill)
        case .closed: pull == nil ? (.issueDone, .white, Theme.purpleFill) : (.closed, .white, Theme.redFill)
        case .reopened: (pull == nil ? .issue : .pull, .white, Theme.greenFill)
        case .commit, .forcePush: (.commit, Theme.secondary, Theme.control)
        case .labeled, .unlabeled: (.tag, Theme.secondary, Theme.control)
        case .assigned, .unassigned: (.person, Theme.secondary, Theme.control)
        case .reviewed, .reviewRequested, .dismissed: (.eye, Theme.secondary, Theme.control)
        case .renamed: (.pencil, Theme.secondary, Theme.control)
        case .branchDeleted, .branchRestored: (.branch, Theme.secondary, Theme.control)
        case .mentioned: (.reply, Theme.secondary, Theme.control)
        case .draft: (.draft, Theme.secondary, Theme.control)
        default: (.pull, Theme.secondary, Theme.control)
        }
    }
}

/// One event in a line of words. Commits, labels and other numbers in it can be pressed.
private struct EventWords: View {
    @Environment(DeckStore.self) private var store
    let item: TimelineItem
    let repo: Repo.ID
    let isMe: Bool

    var body: some View {
        HStack(spacing: 6) {
            (Text(isMe ? "You" : item.actor).fontWeight(.semibold) + Text(item.kind == .commit ? "" : " \(item.action)").foregroundStyle(Theme.secondary)).lineLimit(1).fixedSize()
            switch item.kind {
            case .commit:
                Button { if let sha = item.sha { store.push(.commit(repo, sha)) } } label: {
                    HStack(spacing: 8) {
                        Text(item.text ?? "").lineLimit(1)
                        Text((item.sha ?? "").prefix(7)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Show what this commit changed")
                .contextMenu { Button("Copy Commit ID") { copy(item.sha ?? "") } }
            case .labeled, .unlabeled:
                LabelChip(label: store.shelf.labels["labels|\(repo)"]?.first { $0.name == item.text } ?? RepoLabel(name: item.text ?? "", color: "888888"))
            case .mentioned:
                Button { if let url = item.sha.flatMap(URL.init(string:)) { NSWorkspace.shared.openInside(url, store) } } label: { Text(item.text ?? "").foregroundStyle(Theme.accent).lineLimit(1) }.buttonStyle(.plain)
            case .assigned, .unassigned, .reviewRequested, .renamed: Text(item.text ?? "").fontWeight(.medium).lineLimit(1)
            default: EmptyView()
            }
        }
    }
}

extension NSWorkspace {
    /// GitHub pages open in Shipdeck. Everything else, such as a deployment's own dashboard, opens in the browser.
    @MainActor func openInside(_ url: URL, _ store: DeckStore) {
        guard ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        if !store.follow(url) { open(url) }
    }
}

struct LabelChip: View {
    let label: RepoLabel

    var body: some View {
        let color = Color(hex: label.color)
        Text(label.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).padding(.horizontal, 8).frame(height: 20)
            .background(color.opacity(0.22), in: Capsule()).overlay { Capsule().strokeBorder(color.opacity(0.7)) }
            .help(label.about ?? label.name)
    }
}

extension Color {
    init(hex: String) {
        let n = Int(hex, radix: 16) ?? 0x888888
        self.init(.sRGB, red: Double(n >> 16 & 0xFF) / 255, green: Double(n >> 8 & 0xFF) / 255, blue: Double(n & 0xFF) / 255)
    }
}

// MARK: - Line comments

/// A conversation about a line of code. Shown under the line in Files, and with a few lines of code in the conversation.
struct ThreadCard: View {
    @Environment(DeckStore.self) private var store
    let thread: ReviewThread
    let pull: PullRequest
    var showsCode = false
    @State private var isOpen: Bool?
    @State private var isReplying = false
    @State private var draft = ""

    var body: some View {
        let open = isOpen ?? !thread.isResolved
        VStack(alignment: .leading, spacing: 0) {
            Button { Motion.run(Motion.quick) { isOpen = !open } } label: {
                HStack(spacing: 8) {
                    IconView(icon: .chevron, size: 12).foregroundStyle(Theme.secondary).rotationEffect(.degrees(open ? 0 : -90))
                    Text(thread.path + (thread.line.map { ":\($0)" } ?? "")).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    if thread.isOutdated { tag("Outdated", Theme.amber) }
                    if thread.isResolved { tag("Resolved", Theme.purple) }
                    Spacer()
                    Text(thread.comments.count == 1 ? "1 comment" : "\(thread.comments.count) comments").caption()
                }
                .padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).background(Theme.muted)
            if open {
                if showsCode, !thread.hunk.isEmpty {
                    VStack(spacing: 0) { ForEach(Array(Diff.parse(thread.hunk).suffix(4).enumerated()), id: \.offset) { _, line in DiffRow(line: line, path: thread.path) } }.hairline(.top)
                }
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(thread.comments) { comment in entry(comment) }
                    if isReplying {
                        Composer(repo: pull.repoID, text: $draft, prompt: "Reply", button: "Reply", isBusy: store.isPending("reply|\(thread.id)"), minHeight: 56, cancel: { isReplying = false }) {
                            store.reply(draft, to: thread, pull) { draft = ""; isReplying = false }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Button("Reply") { isReplying = true }.buttonStyle(DeckButton())
                            let busy = store.isPending("resolve|\(thread.id)")
                            Button(busy ? "Saving…" : thread.isResolved ? "Reopen Conversation" : "Resolve Conversation") { store.resolve(thread, pull) }.buttonStyle(DeckButton()).disabled(busy)
                        }
                    }
                }
                .padding(12).hairline(.top)
            }
        }
        .background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
    }

    private func entry(_ c: ReviewThread.Comment) -> some View {
        let mine = store.isMe(c.login, in: pull.repoID)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Badge(text: String(c.author.prefix(2)).uppercased(), color: Theme.badge(for: c.author), size: 20)
                Text(c.author).fontWeight(.semibold)
                Text(Clock.ago(c.date, now: store.now)).caption().monospacedDigit()
                Spacer()
                if mine {
                    Menu {
                        Button("Edit…") { store.editComment(c.id, c.text, onLine: true, in: pull.repoID) }
                        Button("Delete…", role: .destructive) { store.askDeleteComment(c.id, c.text, onLine: true, in: pull.repoID) }
                    } label: { IconView(icon: .more, size: 14).foregroundStyle(Theme.secondary) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
            }
            FoldingText(text: c.text, html: c.html).padding(.leading, 28)
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(color).padding(.horizontal, 7).frame(height: 18).overlay { Capsule().strokeBorder(color.opacity(0.6)) }
    }
}

// MARK: - The column beside a conversation

struct SideColumn<Extra: View>: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo.ID
    let number: Int
    var pull: PullRequest?
    let labels: [RepoLabel]
    let assignees: [String]
    @ViewBuilder let extra: Extra

    var body: some View {
        let people = store.shelf.people["people|\(repo)"] ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                extra
                if let pull { reviewers(pull, people) }
                part("Assignees", help: "Assign someone") {
                    ForEach(people, id: \.self) { p in Toggle(p, isOn: Binding { assignees.contains(p) } set: { _ in store.toggle(assignee: p, assignees, number, in: repo) }) }
                } content: {
                    if assignees.isEmpty { Text("No one").foregroundStyle(Theme.secondary) }
                    ForEach(assignees, id: \.self) { person($0) }
                }
                part("Labels", help: "Choose labels") {
                    let names = labels.map(\.name)
                    ForEach(store.shelf.labels["labels|\(repo)"] ?? []) { l in Toggle(l.name, isOn: Binding { names.contains(l.name) } set: { _ in store.toggle(label: l.name, names, number, in: repo) }) }
                } content: {
                    if labels.isEmpty { Text("None yet").foregroundStyle(Theme.secondary) } else { FlowRow { ForEach(labels) { LabelChip(label: $0) } } }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reviewers(_ pull: PullRequest, _ people: [String]) -> some View {
        let done = store.shelf.reviewers[pull.id] ?? []
        let requested = store.details[pull.id]?.requested ?? []
        return part("Reviewers", help: "Ask for a review") {
            ForEach(people.filter { $0 != pull.authorLogin }, id: \.self) { p in Toggle(p, isOn: Binding { requested.contains(p) } set: { _ in store.toggle(reviewer: p, requested, pull) }) }
        } content: {
            if done.isEmpty && requested.isEmpty { Text("No reviews").foregroundStyle(Theme.secondary) }
            ForEach(requested, id: \.self) { person($0, .waiting, Theme.amber, "Review asked for") }
            ForEach(done.filter { !requested.contains($0.login) }) { r in
                switch r.state {
                case .approved: person(r.login, .check, Theme.green, "Approved")
                case .changesRequested: person(r.login, .review, Theme.red, "Asked for changes")
                default: person(r.login, .comment, Theme.secondary, "Commented")
                }
            }
        }
    }

    private func person(_ login: String, _ icon: Icon? = nil, _ color: Color = .clear, _ help: String = "") -> some View {
        let name = Agent.detect(login: login, branch: "")?.name ?? login
        return HStack(spacing: 8) {
            Badge(text: String(name.prefix(2)).uppercased(), color: Theme.badge(for: name), size: 20)
            Text(name).fontWeight(.medium).lineLimit(1)
            Spacer()
            if let icon { IconView(icon: icon, size: 14).foregroundStyle(color).help(help) }
        }
    }

    private func part<Choices: View, Content: View>(_ title: String, help: String, @ViewBuilder choices: () -> Choices, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).fontWeight(.semibold)
                Spacer()
                Menu { choices() } label: { IconView(icon: .gear, size: 14).foregroundStyle(Theme.secondary) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(help)
            }
            content()
        }
        .padding(.top, 14).hairline(.top)
    }
}
