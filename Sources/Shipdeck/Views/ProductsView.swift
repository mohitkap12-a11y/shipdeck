import ShipdeckCore
import SwiftUI

extension ProductState {
    var look: (icon: Icon, color: Color, words: String) {
        switch self {
        case .new: (.skipped, Theme.secondary, "Not set up")
        case .checking: (.sync, Theme.secondary, "Checking")
        case .shipping(let at, let all): (.sync, Theme.amber, "Shipping, step \(at) of \(all)")
        case .stopped: (.failed, Theme.red, "Stopped halfway")
        case .blocked(let n): (.failed, Theme.red, n == 1 ? "1 thing blocks it" : "\(n) things block it")
        case .ready: (.passed, Theme.green, "Ready")
        case .behind(let place, let version): (.alert, Theme.amber, "\(place) has \(version?.description ?? "an old one")")
        case .out: (.check, Theme.green, "Out everywhere")
        case .quiet: (.check, Theme.secondary, "Up to date")
        }
    }
    var isMoving: Bool { switch self { case .shipping, .checking: true; default: false } }
}

struct ProductMark: View {
    let state: ProductState
    var body: some View {
        if case .shipping = state { StateIcon(state: .running) } else if state == .checking { ProgressView().controlSize(.mini).frame(width: 16, height: 16) } else { IconView(icon: state.look.icon).foregroundStyle(state.look.color) }
    }
}

extension Outlet.Kind {
    var icon: Icon {
        switch self {
        case .website: .browser
        case .feed: .feed
        case .homebrew: .terminal
        case .npm, .pypi, .crates: .package
        case .docker: .container
        case .github: .tag
        }
    }
}

/// "Website, npm and Homebrew"
func listed(_ outlets: [Outlet]) -> String {
    let names = outlets.map { $0.kind == .feed ? "update feed" : $0.kind.title }, all = names.enumerated().map { $0 == 0 ? $1.prefix(1).uppercased() + $1.dropFirst() : $1 }
    return all.count < 2 ? all.first ?? "" : all.dropLast().joined(separator: ", ") + " and " + all.last!
}

/// Every repository that ships something: what people have, what waits for them, and one button to send it.
struct ProductsView: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        let all = store.products
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(headline(all)).font(.system(size: 28, weight: .semibold)).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText())
                        Text(subline(all)).font(.system(size: 15)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 20)
                    if !store.dock.reading.isEmpty { ProgressView().controlSize(.small).padding(.top, 6).help("Asking GitHub") }
                    addMenu
                }
                if all.isEmpty, let account = store.signedOut { Button("Sign In…") { store.signIn(account) }.buttonStyle(DeckButton(kind: .go)) }
                else if let problem = store.dock.problem, all.isEmpty { Text(problem).foregroundStyle(Theme.secondary) }
                if !all.isEmpty {
                    table(all)
                    lately(all)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: 1320, alignment: .leading).frame(maxWidth: .infinity)
            .animation(Motion.isReduced ? nil : Motion.move, value: all.map(\.id))
        }
        .background(Theme.canvas)
    }

    private func headline(_ all: [Repo]) -> String {
        let states = all.map { store.productState($0.id) }
        if states.contains(.stopped) { return "A release stopped halfway" }
        let ready = states.filter { $0 == .ready }.count
        if ready > 0 { return ready == 1 ? "1 product is ready to ship" : "\(ready) products are ready to ship" }
        if all.isEmpty, store.signedOut != nil { return "Sign in to see your products" }
        if all.isEmpty { return store.dock.wasRead.isEmpty && store.dock.problem == nil && !store.isDemo ? "Looking for your products" : "No products yet" }
        let blocked = states.filter { if case .blocked = $0 { true } else { false } }.count
        return blocked > 0 ? (blocked == 1 ? "1 product has something in its way" : "\(blocked) products have something in their way") : "Everything has shipped"
    }

    private func subline(_ all: [Repo]) -> String {
        if all.isEmpty, let account = store.signedOut { return "\(account.login): \(DeckStore.why(store.health[account.id]))" }
        if all.isEmpty { return "Repositories with a release, a version tag or a release workflow appear here by themselves." }
        let merged = all.reduce(0) { $0 + (store.dock.waiting[$1.id]?.changes.count ?? 0) }, behind = all.filter { !store.behind($0.id).isEmpty }.count
        let first = merged == 0 ? "People have everything you merged." : merged == 1 ? "1 change has not reached anyone yet." : "\(merged) changes have not reached anyone yet."
        return first + (behind == 0 ? "" : behind == 1 ? " One release is not out everywhere." : " \(behind) releases are not out everywhere.")
    }

    @ViewBuilder private var addMenu: some View {
        let shown = Set(store.products.map(\.id)), others = store.repos.values.filter { store.isInScope($0) && $0.canPush && !$0.isFork && !shown.contains($0.id) }.sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        if !others.isEmpty {
            Menu("Add Product…") { ForEach(others.prefix(40)) { r in Button(r.fullName) { store.compose = .setup(r) } } }
                .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize()
        }
    }

    // MARK: Table

    private enum Wide { static let live: CGFloat = 104, waiting: CGFloat = 176, state: CGFloat = 176, button: CGFloat = 116 }

    private func table(_ all: [Repo]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text("Product").frame(maxWidth: .infinity, alignment: .leading)
                Text("Live now").frame(width: Wide.live, alignment: .leading)
                Text("Waiting to ship").frame(width: Wide.waiting, alignment: .leading)
                Text("Goes to").frame(maxWidth: .infinity, alignment: .leading)
                Text("State").frame(width: Wide.state, alignment: .leading)
                Color.clear.frame(width: Wide.button, height: 1)
            }
            .font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.horizontal, 16).frame(height: 36).background(Theme.muted).hairline(.bottom)
            ForEach(all) { repo in
                row(repo).overlay(alignment: .bottom) { if repo.id != all.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border) }
    }

    private func row(_ repo: Repo) -> some View {
        let id = repo.id, state = store.productState(id), latest = store.dock.latest[id], waiting = store.dock.waiting[id], next = store.next(id)
        return RowButton(radius: 0) { store.showNext(id) } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.name).fontWeight(.semibold).lineLimit(1)
                    if store.scope == nil { Text(repo.owner).caption().lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(latest?.version?.description ?? "None").fontWeight(.medium).foregroundStyle(latest?.version == nil ? Theme.secondary : Theme.text).lineLimit(1)
                    if let date = latest?.date { Text(Clock.ago(date, now: store.now) + " ago").caption() }
                }
                .monospacedDigit().frame(width: Wide.live, alignment: .leading)
                Group {
                    if let waiting, let next, !waiting.changes.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            (Text(waiting.words).fontWeight(.semibold) + Text(state == .quiet ? "" : "  \(next.version)").foregroundStyle(Theme.secondary)).lineLimit(1)
                            HStack(spacing: 2) { ForEach(0..<min(waiting.changes.count, 24), id: \.self) { _ in RoundedRectangle(cornerRadius: 1).fill(Theme.accent).frame(width: 5, height: 5) } }.accessibilityHidden(true)
                        }
                    } else { Text(waiting == nil && state != .new ? "Counting…" : "Nothing").foregroundStyle(Theme.secondary) }
                }
                .monospacedDigit().frame(width: Wide.waiting, alignment: .leading)
                Text(listed(store.dock.products[id]?.outlets ?? [])).foregroundStyle(Theme.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    ProductMark(state: state)
                    Text(state.look.words).foregroundStyle(state.look.color).lineLimit(1)
                }
                .frame(width: Wide.state, alignment: .leading)
                button(repo, state, next).frame(width: Wide.button, alignment: .trailing)
            }
            .padding(.horizontal, 16).frame(height: 56)
        }
        .contextMenu {
            Button("Set Up…") { store.compose = .setup(repo) }
            Button("Look Again") { store.lookAgain(repo) }
            Divider()
            Button("Hide from Products") { store.hideProduct(repo) }
        }
    }

    @ViewBuilder private func button(_ repo: Repo, _ state: ProductState, _ next: NextRelease?) -> some View {
        switch state {
        case .ready: Button("Ship \(next?.version.description ?? "")…") { store.showNext(repo.id); store.compose = .ship(repo) }.buttonStyle(DeckButton(kind: .go))
        case .blocked: Button("Fix…") { store.showNext(repo.id) }.buttonStyle(DeckButton())
        case .new: Button("Set Up…") { store.compose = .setup(repo) }.buttonStyle(DeckButton())
        default: Button("Open") { store.showNext(repo.id) }.buttonStyle(DeckButton())
        }
    }

    // MARK: Lately

    @ViewBuilder private func lately(_ all: [Repo]) -> some View {
        let out = all.filter { store.dock.latest[$0.id]?.date != nil }.sorted { store.dock.latest[$0.id]!.date! > store.dock.latest[$1.id]!.date! }.prefix(6)
        if !out.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Went out lately").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(out)) { repo in
                    let latest = store.dock.latest[repo.id]!, behind = store.behind(repo.id)
                    RowButton(radius: 0) { store.go(.releases, in: repo.id); store.pick(latest.releaseID.map(String.init) ?? "next") } label: {
                        HStack(spacing: 10) {
                            IconView(icon: .tag).foregroundStyle(behind.isEmpty ? Theme.green : Theme.amber)
                            Text("\(repo.name) \(latest.version?.description ?? "")").fontWeight(.semibold)
                            Text(behind.isEmpty ? listed(store.dock.products[repo.id]?.outlets ?? []) : "Not yet on \(listed(behind.map(\.outlet)))").foregroundStyle(Theme.secondary).lineLimit(1)
                            Spacer()
                            Text(Clock.ago(latest.date!, now: store.now) + " ago").caption().monospacedDigit()
                        }
                        .frame(height: 38)
                    }
                    .hairline(.bottom)
                }
            }
        }
    }
}
