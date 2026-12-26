import ShipdeckCore
import SwiftUI

// MARK: - Issue

struct IssuePage: View {
    @Environment(DeckStore.self) private var store
    let issue: Issue
    @State private var newTitle: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    if let newTitle {
                        TextField("Title", text: Binding { newTitle } set: { self.newTitle = $0 }).textFieldStyle(.plain).font(.system(size: 18, weight: .semibold))
                            .padding(.horizontal, 8).frame(height: 30).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent) }
                            .onSubmit(save).onExitCommand { self.newTitle = nil }
                        Button("Save", action: save).buttonStyle(DeckButton(kind: .go))
                        Button("Cancel") { self.newTitle = nil }.buttonStyle(DeckButton())
                    } else {
                        (Text(issue.title) + Text(" #\(String(issue.number))").foregroundStyle(Theme.secondary).fontWeight(.regular))
                            .font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        IconButton(icon: .pencil, help: "Edit title") { newTitle = issue.title }
                        let busy = store.isPending("issue|\(issue.id)")
                        if issue.isOpen {
                            Menu(busy ? "Closing…" : "Close Issue") {
                                Button("Close as Completed…") { store.askClose(issue, notPlanned: false) }
                                Button("Close as Not Planned…") { store.askClose(issue, notPlanned: true) }
                            }
                            .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize().disabled(busy)
                        } else { Button(busy ? "Reopening…" : "Reopen") { store.reopen(issue) }.buttonStyle(DeckButton()).disabled(busy) }
                        Menu {
                            Button("Copy Link") { copy(issue.webURL.absoluteString) }
                            Button("Open on GitHub") { NSWorkspace.shared.open(issue.webURL) }
                        } label: { IconView(icon: .more) }.menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize()
                    }
                }
                HStack(spacing: 10) {
                    HStack(spacing: 6) { IconView(icon: issue.isOpen ? .issue : issue.isNotPlanned ? .skipped : .issueDone, size: 14); Text(issue.isOpen ? "Open" : issue.isNotPlanned ? "Not planned" : "Completed").fontWeight(.medium) }
                        .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26).background(issue.isOpen ? Theme.greenFill : issue.isNotPlanned ? Theme.grayFill : Theme.purpleFill, in: Capsule())
                    Text("\(issue.author) opened this \(Clock.ago(issue.createdAt, now: store.now)) ago").foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16).hairline(.bottom)
            HStack(spacing: 0) {
                ConversationView(repo: issue.repoID, number: issue.number, author: issue.author, login: issue.author, created: issue.createdAt, text: issue.body ?? "", html: issue.html, reactions: issue.reactions).frame(maxWidth: .infinity)
                Rectangle().fill(Theme.hairline).frame(width: 1)
                SideColumn(repo: issue.repoID, number: issue.number, labels: issue.labels, assignees: issue.assignees) { EmptyView() }.frame(width: 260)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func save() {
        if let newTitle, newTitle != issue.title { store.rename(newTitle, issue.number, in: issue.repoID) }
        newTitle = nil
    }
}

// MARK: - File

struct FilePage: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo.ID
    let ref: String
    let path: String
    @State private var showsSource = false
    @State private var draft: String?
    @State private var message = ""

    var body: some View {
        let key = "file|\(repo)|\(ref)|\(path)"
        VStack(spacing: 0) {
            if let file = store.shelf.bodies[key] {
                header(file)
                if draft != nil { editor(file) } else { content(file) }
            } else { Waiting(key: key) { store.refresh() } }
        }
    }

    private func header(_ file: FileBody) -> some View {
        HStack(spacing: 8) {
            IconView(icon: .file).foregroundStyle(Theme.secondary)
            Text(path).font(.system(size: 13, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.head).textSelection(.enabled)
            Text(file.data.count.formatted(.byteCount(style: .file))).caption()
            Spacer()
            if draft == nil {
                if file.html != nil {
                    Picker("View", selection: $showsSource) { Text("Preview").tag(false); Text("Source").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Button("History") { store.commitsPath = path; store.go(.commits) }.buttonStyle(DeckButton()).help("Commits that changed this file")
                if let text = file.text {
                    Button("Copy") { copy(text) }.buttonStyle(DeckButton())
                    if store.repos[repo]?.canPush == true { Button("Edit") { draft = text; message = "Update \(path.split(separator: "/").last ?? "file")" }.buttonStyle(DeckButton()) }
                }
                Button("Save As…") { store.download(String(path.split(separator: "/").last ?? "file"), key: "save|\(path)", in: repo) { _, _ in file.data } }.buttonStyle(DeckButton())
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 10).hairline(.bottom)
    }

    @ViewBuilder private func content(_ file: FileBody) -> some View {
        if file.isPicture, let image = NSImage(data: file.data) {
            ScrollView([.horizontal, .vertical]) { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: max(image.size.width, 64), maxHeight: 900).padding(24) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let html = file.html, !showsSource {
            ScrollView { MarkdownView("", html: html).padding(24).frame(maxWidth: 920, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading) }
        } else if let text = file.text {
            let lines = text.components(separatedBy: "\n")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        HStack(alignment: .top, spacing: 16) {
                            Text("\(i + 1)").foregroundStyle(Theme.secondary).frame(width: 48, alignment: .trailing)
                            Text(line.isEmpty ? AttributedString(" ") : Diffs.colored(line, path)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 1.5)
                    }
                }
                .font(.system(size: 12, design: .monospaced)).padding(.vertical, 12).padding(.trailing, 24)
            }
        } else {
            Text("This file is not text, so there is nothing to show. You can save it.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func editor(_ file: FileBody) -> some View {
        VStack(spacing: 0) {
            TextEditor(text: Binding { draft ?? "" } set: { draft = $0 }).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).padding(.horizontal, 20).padding(.vertical, 10)
            HStack(spacing: 8) {
                TextField("What changed", text: $message).textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 28).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
                Button("Cancel") { draft = nil }.buttonStyle(DeckButton())
                let busy = store.isPending("commit|\(repo)|\(path)")
                Button(busy ? "Committing…" : "Commit to \(ref)…") { store.askCommit(file, text: draft ?? "", message: message, to: ref, in: repo) { draft = nil } }
                    .buttonStyle(DeckButton(kind: .go)).disabled(busy || draft == file.text || message.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 24).padding(.vertical, 10).hairline(.top)
        }
    }
}

// MARK: - Release

struct ReleasePage: View {
    @Environment(DeckStore.self) private var store
    let release: PublishedRelease
    let repo: Repo.ID

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(release.name).font(.system(size: 22, weight: .semibold)).textSelection(.enabled)
                        HStack(spacing: 8) {
                            IconView(icon: .tag, size: 14)
                            Text(release.tag).font(.system(size: 12, design: .monospaced))
                            Text("\(release.author), \(release.date.formatted(date: .abbreviated, time: .omitted))")
                            if release.isDraft { chip("Draft", Theme.amber) }
                            if release.isPrerelease { chip("Pre-release", Theme.amber) }
                        }
                        .foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    let busy = store.isPending("release|\(release.id)")
                    if release.isDraft { Button(busy ? "Publishing…" : "Publish…") { store.askPublish(release, in: repo) }.buttonStyle(DeckButton(kind: .go)).disabled(busy) }
                    Button("Delete…") { store.askDelete(release, in: repo) }.buttonStyle(DeckButton()).disabled(busy)
                }
                Rectangle().fill(Theme.hairline).frame(height: 1)
                if let product = store.repos[repo], release.tag == store.dock.latest[repo]?.tag, store.dock.products[repo] != nil { OutTable(repo: product).padding(.bottom, 8) }
                if release.text.isEmpty { Text("No release notes.").foregroundStyle(Theme.secondary) } else { MarkdownView(release.text, html: release.html) }
                if !release.assets.isEmpty {
                    Text("Files").font(.system(size: 15, weight: .semibold)).padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(release.assets) { a in
                            let key = "asset|\(a.id)", busy = store.isPending(key)
                            RowButton(radius: 0) { store.download(a.name, key: key, in: repo) { try await $0.asset($1, a.id) } } label: {
                                HStack(spacing: 10) {
                                    IconView(icon: .package).foregroundStyle(Theme.secondary)
                                    Text(a.name).fontWeight(.medium)
                                    Spacer()
                                    Text(busy ? "Downloading…" : "\(a.size.formatted(.byteCount(style: .file))), \(a.downloads) downloads").caption().monospacedDigit()
                                    IconView(icon: .download, size: 14).foregroundStyle(Theme.secondary)
                                }
                                .padding(.horizontal, 14).frame(height: 40)
                            }
                            .disabled(busy)
                            .overlay(alignment: .bottom) { if a.id != release.assets.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
                }
            }
            .padding(24).frame(maxWidth: 920, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(color).padding(.horizontal, 7).frame(height: 18).overlay { Capsule().strokeBorder(color.opacity(0.6)) }
    }
}
