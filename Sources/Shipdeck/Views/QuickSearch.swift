import AppKit
import ShipdeckCore
import SwiftUI

/// ⌘K: jumps to anything by a few letters of its name.
struct QuickSearch: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.openSettings) private var openSettings
    @State private var words = AppInfo.isSnapshot ? "re" : ""
    @State private var at = 0
    @State private var found: [(repo: Repo, item: FoundItem)] = []
    @State private var isAsking = false
    @State private var keys: Any?
    @FocusState private var focused: Bool

    private struct Hit: Identifiable {
        var id: String
        var icon: Icon
        var color: Color = Theme.secondary
        var title: String
        var detail = ""
        var marks: [Int] = []
        var score = 0
        var run: @MainActor () -> Void
    }

    var body: some View {
        let local = localHits, remote = remoteHits(without: Set(local.map(\.id))), all = local + remote
        ZStack(alignment: .top) {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { close() }.accessibilityLabel("Close search").accessibilityAddTraits(.isButton)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    IconView(icon: .search).foregroundStyle(Theme.secondary)
                    TextField("Search repositories, pull requests, issues, files and actions", text: $words).textFieldStyle(.plain).font(.system(size: 15)).focused($focused)
                        .onSubmit { if all.indices.contains(at) { choose(all[at]) } }
                    if isAsking { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, 16).frame(height: 48).hairline(.bottom)
                if all.isEmpty {
                    Text(isAsking ? "Searching on GitHub." : words.isEmpty ? "Type to search." : "Nothing found for “\(words)”.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(28)
                } else {
                    ScrollViewReader { scroll in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(all.enumerated()), id: \.element.id) { i, hit in
                                    if i == local.count { Text("On GitHub").caption().padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4) }
                                    row(hit, isOn: i == at).id(i).onTapGesture { choose(hit) }.onHover { if $0 { at = i } }
                                }
                            }
                            .padding(6)
                        }
                        .frame(maxHeight: 400).fixedSize(horizontal: false, vertical: true)
                        .onChange(of: at) { _, new in scroll.scrollTo(new) }
                    }
                }
                HStack(spacing: 14) { Text("↑↓ to move"); Text("↩ to open"); Text("esc to close"); Spacer(); Text("Paste a GitHub link to open it here") }
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.horizontal, 16).frame(height: 30).background(Theme.solidMuted).hairline(.top)
            }
            .frame(width: 640).background(Theme.solidCanvas).clipShape(RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border) }
            .shadow(color: .black.opacity(0.35), radius: 32, y: 16).padding(.top, 72)
        }
        .onChange(of: words) { at = 0 }
        .onAppear {
            focused = true
            // The text field would take the arrow keys to move its cursor.
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                switch event.keyCode {
                case 125: at += 1; return nil
                case 126: at = max(at - 1, 0); return nil
                case 53: close(); return nil
                default: return event
                }
            }
        }
        .onDisappear { if let keys { NSEvent.removeMonitor(keys) } }
        .onChange(of: at) { _, new in if new >= all.count { at = max(all.count - 1, 0) } }
        .task(id: words) { await ask() }
    }

    private func row(_ hit: Hit, isOn: Bool) -> some View {
        HStack(spacing: 10) {
            IconView(icon: hit.icon).foregroundStyle(hit.color)
            Text(title(hit)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 12)
            Text(hit.detail).caption().lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 10).frame(height: 34).frame(maxWidth: .infinity).background(isOn ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private func title(_ hit: Hit) -> AttributedString {
        var out = AttributedString(hit.title)
        for i in hit.marks where i < hit.title.count {
            let from = out.index(out.startIndex, offsetByCharacters: i)
            out[from..<out.index(from, offsetByCharacters: 1)].font = .system(size: 13, weight: .bold)
        }
        return out
    }

    private func close() { Motion.run(Motion.quick) { store.isSearching = false } }

    private func choose(_ hit: Hit) {
        close()
        hit.run()
    }

    // MARK: What there is

    private var localHits: [Hit] {
        let text = words.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: text), url.scheme == "https", GitHubPlace(url, hosts: Set(store.accounts.map(\.host) + ["github.com"])) != nil {
            return [Hit(id: "link", icon: .external, title: "Open this link in Shipdeck", detail: url.path) { if !store.follow(url) { NSWorkspace.shared.open(url) } }]
        }
        if text.isEmpty { return Array(places.prefix(5)) + store.visibleRepos.prefix(7).map(hit) }

        var out: [Hit] = []
        func add(_ hit: Hit, _ more: String = "", bonus: Int = 0) {
            guard let match = Fuzzy.match(text, more.isEmpty ? hit.title : "\(hit.title) \(more)") else { return }
            var hit = hit
            hit.marks = match.hits
            hit.score = match.score + bonus
            out.append(hit)
        }
        for repo in store.repos.values where store.isInScope(repo) { add(hit(repo), repo.owner, bonus: 1500) }
        for place in places { add(place, bonus: 500) }
        for (repoID, pulls) in store.openPulls { if let repo = store.repos[repoID], store.isInScope(repo) { for p in pulls { add(hit(p, repo), "#\(p.number) \(repo.name) \(p.author)", bonus: 200) } } }
        for (repoID, pulls) in store.pastPulls { if let repo = store.repos[repoID], store.isInScope(repo) { for p in pulls { add(hit(p, repo), "#\(p.number) \(repo.name)") } } }
        var seen = Set<String>()
        for issue in store.shelf.issues.values.joined() where seen.insert(issue.id).inserted {
            guard let repo = store.repos[issue.repoID], store.isInScope(repo) else { continue }
            add(Hit(id: "\(repo.fullName)#\(issue.number)", icon: issue.isOpen ? .issue : .issueDone, color: issue.isOpen ? Theme.green : Theme.purple, title: issue.title, detail: "\(repo.name) #\(issue.number)") { store.go(.issues, in: repo.id); store.push(.issue(repo.id, issue.number)) }, "#\(issue.number) \(repo.name)")
        }
        if text.count > 1, let repo = store.currentRepo, let tree = store.shelf.trees[store.treeKey(repo.id)] {
            for path in tree.find(text, limit: 8) {
                add(Hit(id: "file|\(path)", icon: .file, title: String(path.split(separator: "/").last ?? ""), detail: path) { store.go(.code, in: repo.id); store.pick(path) }, path, bonus: -500)
            }
        }
        return Array(out.sorted { ($0.score, $1.title) > ($1.score, $0.title) }.prefix(14))
    }

    private func hit(_ repo: Repo) -> Hit { Hit(id: repo.id, icon: repo.isPrivate ? .lock : .repo, title: repo.name, detail: repo.owner) { store.go(.pulls, in: repo.id); store.select(repo: repo.id) } }
    private func hit(_ p: PullRequest, _ repo: Repo) -> Hit { Hit(id: "\(repo.fullName)#\(p.number)", icon: p.state.icon, color: p.state.color, title: p.title, detail: "\(repo.name) #\(p.number)") { store.open(p) } }

    private var places: [Hit] {
        var out = [
            Hit(id: "products", icon: .package, title: "Products", detail: "What is ready to ship") { store.showProducts() },
            Hit(id: "shipped", icon: .rocket, title: "Shipped", detail: "Your dashboard") { store.showShipped() },
            Hit(id: "needs", icon: .inbox, title: "Needs You", detail: "\(store.needed.count) waiting") { store.showNeeds() },
            Hit(id: "insights", icon: .shield, title: "Insights", detail: "Every repository") { store.showAllInsights() },
            Hit(id: "live", icon: .expand, title: "Live View", detail: "⌘L") { Motion.run(Motion.enter) { store.showsLive = true } },
        ]
        if let repo = store.currentRepo {
            for s in RepoSection.allCases { out.append(Hit(id: "go|\(s.rawValue)", icon: s.icon, title: "Go to \(s.title)", detail: repo.name) { store.go(s, in: repo.id) }) }
            if repo.canPush {
                out += [
                    Hit(id: "new-pull", icon: .pull, title: "New Pull Request…", detail: repo.name) { store.go(.pulls, in: repo.id); store.compose = .pull },
                    Hit(id: "run", icon: .play, title: "Run Workflow…", detail: repo.name) { store.go(.actions, in: repo.id); store.compose = .workflow },
                    Hit(id: "new-release", icon: .tag, title: "New Release…", detail: repo.name) { store.go(.releases, in: repo.id); store.compose = .release },
                ]
            }
            out.append(Hit(id: "new-issue", icon: .issue, title: "New Issue…", detail: repo.name) { store.go(.issues, in: repo.id); store.compose = .issue })
            out.append(Hit(id: "pin", icon: .pin, title: store.isPinned(repo.id) ? "Unpin Repository" : "Pin Repository", detail: repo.name) { store.togglePin(repo.id) })
        }
        if store.accounts.count > 1 {
            out.append(Hit(id: "all", icon: .people, title: "Show All Accounts", detail: "⌘1") { store.switchScope(to: nil) })
            for a in store.accounts { out.append(Hit(id: "account|\(a.id)", icon: .person, title: "Switch to \(a.login)", detail: a.host) { store.switchScope(to: a.id) }) }
        }
        let dark = AppInfo.isDark, theme = Paint.shared.coat.theme
        if !theme.isDarkOnly { out.append(Hit(id: "mode", icon: dark ? .sun : .moon, title: "Switch to \(dark ? "Light" : "Dark")", detail: "⇧⌘D") { AppInfo.setAppearance(dark ? "light" : "dark") }) }
        for t in ColorTheme.allCases where t != theme { out.append(Hit(id: "theme|\(t.id)", icon: t.isDarkOnly ? .moon : .sun, title: "Theme: \(t.title)", detail: t.caption) { Paint.shared.set(t) }) }
        return out + [
            Hit(id: "sync", icon: .sync, title: "Sync Now", detail: "⌘R") { store.syncNow() },
            Hit(id: "add", icon: .plus, title: "Add Account…", detail: "⌘N") { store.isAddingAccount = true },
            Hit(id: "settings", icon: .gear, title: "Settings…", detail: "⌘,") { openSettings() },
        ]
    }

    // MARK: On GitHub

    private func remoteHits(without known: Set<String>) -> [Hit] {
        found.filter { !known.contains($0.item.id) }.map { repo, item in
            let isOpen = item.state == "OPEN"
            return Hit(
                id: item.id, icon: item.isPull ? (item.state == "MERGED" ? .merged : isOpen ? .pull : .closed) : isOpen ? .issue : .issueDone,
                color: isOpen ? Theme.green : item.state == "CLOSED" && item.isPull ? Theme.red : Theme.purple, title: item.title, detail: "\(repo.name) #\(item.number)"
            ) { store.openFound(item, in: repo) }
        }
    }

    private func ask() async {
        let text = words.trimmingCharacters(in: .whitespaces)
        guard text.count > 2, !store.isDemo, !text.hasPrefix("https:") else { found = []; isAsking = false; return }
        // Wait for a pause in the typing.
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        isAsking = true
        var out: [(repo: Repo, item: FoundItem)] = []
        for account in store.accounts where store.scope == nil || store.scope == account.id {
            guard let client = store.clients[account.id] else { continue }
            let mine = store.repos.values.filter { $0.accountID == account.id }
            let owners = Dictionary(grouping: mine, by: \.owner).sorted { $0.value.count > $1.value.count }.map(\.key)
            for item in (try? await client.find(text, owners: owners)) ?? [] {
                if let repo = store.repos["\(account.id)/\(item.repo)"], !out.contains(where: { $0.item.id == item.id }) { out.append((repo, item)) }
            }
        }
        guard !Task.isCancelled else { return }
        found = Array(out.prefix(20))
        isAsking = false
    }
}
