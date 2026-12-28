import AppKit
import ShipdeckCore
import SwiftUI
import UniformTypeIdentifiers

/// First the notes, the way people will see them. Then everything that will happen, in order, before the one yes.
struct ShipSheet: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    /// The next version's beta, instead of the version itself.
    var isBeta = false
    /// The words someone read and agreed to. When they change after that, the review comes back.
    @State private var reviewed: String?

    var body: some View {
        if let next = store.next(repo.id), let product = store.dock.products[repo.id], let head = store.dock.waiting[repo.id]?.head {
            let version = isBeta ? store.betas(repo.id)?.next ?? next.version.beta(1) : next.version
            let plan = {
                var plan = ShipPlan(repoID: repo.id, version: version, notes: store.notes(repo.id), date: "", product: product, head: head, startedAt: store.now)
                plan.viaPull = store.dock.facts[repo.id]?.facts.main.needsPull
                return plan
            }()
            let words = ShipSteps(repo: repo, plan: plan), steps = plan.steps, opens = (steps.firstIndex(of: plan.opensAt) ?? 0) + 1
            let checks = isBeta ? store.betaChecks(repo.id) : store.releaseChecks(repo.id), isReady = checks.map { !$0.contains { $0.state == .bad || $0.state == .running } } ?? false
            // A beta leaves the change log alone, but its GitHub release can show the notes. It may also go without any.
            if !plan.isBeta || !plan.notes.isEmpty, reviewed != plan.notes {
                NotesReview(repo: repo, plan: plan) { reviewed = $0 }
            } else {
                ShipFrame(title: "Ship \(repo.name) \(version)?", button: "Ship \(version)", isReady: isReady, canGoBack: reviewed != nil, back: { reviewed = nil }, send: { store.startShip(repo, version) }) {
                    if plan.isBeta { Text("A beta, to test before everyone gets \(version.finished). That stays the next release, with its notes and change log.").fixedSize(horizontal: false, vertical: true) }
                    if let open = checks?.first(where: { $0.id == "beta" && $0.state == .unsure }) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            IconView(icon: .alert, size: 14).foregroundStyle(Theme.amber)
                            (Text(open.title).fontWeight(.semibold) + Text(". \(open.detail), so look at it before you ship.").foregroundStyle(Theme.secondary)).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text(opens == 1 ? "People can get it as soon as you say yes." : "This happens in this order. Nobody has it before step \(opens), and you can stop until then.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(steps.enumerated()), id: \.element) { i, step in
                            if step == plan.opensAt { OpenLine(isBeta: plan.isBeta) }
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(i + 1)").font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(width: 22, height: 22).overlay { Circle().strokeBorder(Theme.border) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(words.title(step)).fontWeight(.semibold)
                                    Text(words.detail(step)).caption().fixedSize(horizontal: false, vertical: true)
                                    if step == .notes, plan.viaPull == true { Text("\(repo.defaultBranch) is protected. Shipdeck opens the pull request, waits for what the rules ask, and merges it.").caption().fixedSize(horizontal: false, vertical: true) }
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.vertical, 4)
                    if !isReady { Text("Something changed since you opened this. Close it and look at the checks.").foregroundStyle(Theme.red) }
                }
            }
        }
    }
}

/// The last step. Its button waits a moment, because the one before it was at the same place and this one can't be taken back.
private struct ShipFrame<Content: View>: View {
    let title: String
    let button: String
    let isReady: Bool
    let canGoBack: Bool
    let back: () -> Void
    let send: () -> Void
    @ViewBuilder let content: Content
    @State private var isAwake = false

    var body: some View {
        SheetFrame(title: title, button: button, isReady: isReady && (isAwake || !canGoBack), width: 600, send: send) { content } extra: {
            if canGoBack { Button("Back to the Notes", action: back).buttonStyle(DeckButton()) }
        }
        .task { try? await Task.sleep(for: .seconds(0.8)); isAwake = true }
    }
}

/// The notes as they will look, to read once and to change.
private struct NotesReview: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    let plan: ShipPlan
    let agree: (String) -> Void
    @State private var text = ""
    @State private var isEditing = false
    @State private var html: String?
    @FocusState private var isWriting: Bool

    var body: some View {
        let isMissing = !plan.isBeta && plan.notes.isEmpty, isLog = plan.notesPath != nil
        // A file is shown with its wrapped lines joined, a release with every line break. GitHub does the same.
        let shown = isLog ? Markdown.unwrapped(Changelog.entry(plan.version, date: store.today, notes: plan.notes, in: store.dock.logs[repo.id])) : plan.notes
        SheetFrame(title: "Review what people will read about \(repo.name) \(plan.version)", button: isEditing ? "Show Preview" : "Looks Good, Continue", isReady: isEditing || !isMissing, width: 600, staysOpen: true, send: {
            // What gets the yes is always what was on screen as people see it, never the raw text.
            if isEditing { isEditing = false } else { agree(plan.notes) }
        }) {
            Text(isLog ? "This goes into \(plan.notesPath ?? "") when you ship. Read it once, and change what is not right." : plan.isBeta ? "Testers read this on the GitHub release, unless your workflow writes its own notes there. \(plan.version.finished) starts with the same notes." : "This goes on the GitHub release when you ship. Read it once, and change what is not right.")
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Picker("Mode", selection: $isEditing) { Text("Preview").tag(false); Text("Edit").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if store.hasOwnNotes(repo.id) {
                    Text("You changed these.").caption()
                    Button("Start Over") { store.resetNotes(repo.id) }.buttonStyle(DeckButton()).help(isLog ? "Back to what \(plan.notesPath ?? "the change log") says, or to the merged changes" : "Back to the notes from the merged changes")
                }
            }
            Group {
                if isEditing {
                    TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).lineSpacing(3).scrollContentBackground(.hidden).padding(8).focused($isWriting).accessibilityLabel("Notes in Markdown")
                } else if isMissing {
                    VStack(spacing: 10) {
                        Text("Nothing here yet. People should learn what is new.").foregroundStyle(Theme.secondary)
                        Button("Write Notes") { isEditing = true }.buttonStyle(DeckButton())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView { MarkdownView(shown, html: html).textSelection(.enabled).padding(16) }
                        .task(id: shown) { html = nil; html = await store.preview(shown, in: repo.id) }
                }
            }
            .frame(height: 380).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
            Text(isEditing ? "Markdown works here. Shipdeck keeps what you type, also when you cancel." : isLog ? "Nothing is written to \(repo.name) before you ship." : "Nothing is published before you ship.").caption()
        } extra: { EmptyView() }
        .onAppear { text = plan.notes }
        .onChange(of: isEditing) { if isEditing { isWriting = true } }
        .onChange(of: text) { if trimmed(text) != plan.notes { store.setNotes(text, repo.id) } }
        // Start Over, or something new was merged.
        .onChange(of: plan.notes) { if trimmed(text) != plan.notes { text = plan.notes } }
    }

    private func trimmed(_ words: String) -> String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct VersionSheet: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    @State private var typed = ""

    var body: some View {
        let last = store.dock.latest[repo.id]?.version, picked = Version(typed), isNewer = picked.map { v in last.map { v > $0 } ?? true } ?? false
        SheetFrame(title: "Which version is next?", button: "Use \(picked?.description ?? "It")", isReady: isNewer, width: 460, send: { store.setVersion(picked, repo.id) }) {
            if let last {
                VStack(spacing: 6) {
                    choice(last.next(.patch), "Only fixes")
                    choice(last.next(.minor), "Something new")
                    choice(last.next(.major), last.numbers[0] > 0 ? "Something works differently now" : "Something works differently now, before 1.0")
                    if last.numbers[0] == 0 { choice(Version([1, 0, 0]), "Ready for everyone") }
                }
            }
            HStack(spacing: 10) { Text("Or type it"); SheetLine(prompt: "1.4.0", text: $typed).frame(width: 140); Spacer() }
            if !typed.isEmpty, !isNewer { Text(picked == nil ? "A version looks like 1.4.0 or 2.0.0-beta.1." : "It has to be newer than \(last?.description ?? "").").foregroundStyle(Theme.red) }
        } extra: {
            if store.dock.drafts[repo.id]?.version != nil { ResetButton { store.setVersion(nil, repo.id) } }
        }
        .onAppear { typed = store.next(repo.id)?.version.description ?? "" }
    }

    private struct ResetButton: View {
        @Environment(\.dismiss) private var dismiss
        let action: () -> Void
        var body: some View { Button("Let Shipdeck Choose") { dismiss(); action() }.buttonStyle(DeckButton()) }
    }

    private func choice(_ v: Version, _ words: String) -> some View {
        RowButton(isSelected: typed == v.description) { typed = v.description } label: {
            HStack { Text(v.description).fontWeight(.semibold).monospacedDigit().frame(width: 80, alignment: .leading); Text(words).foregroundStyle(Theme.secondary); Spacer() }.padding(.horizontal, 12).frame(height: 36)
        }
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(typed == v.description ? Theme.accent : Theme.border) }
    }
}

/// Sends a secret to GitHub. It is encrypted here, for this repository, and Shipdeck keeps no copy.
struct SecretSheet: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    let name: String
    @State private var value = ""
    @State private var file: String?
    @State private var problem: String?

    var body: some View {
        SheetFrame(title: "Set \(name)", button: "Save Secret", isReady: !value.isEmpty, width: 500, send: { store.setSecret(name, value, in: repo) }) {
            Text("Shipdeck encrypts it on this Mac with the key of \(repo.fullName) and sends it to GitHub. It keeps no copy, and GitHub never shows it again.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let file {
                    HStack { IconView(icon: .file).foregroundStyle(Theme.secondary); Text(file).lineLimit(1).truncationMode(.middle); Spacer(); Button { self.file = nil; value = "" } label: { IconView(icon: .close, size: 12).foregroundStyle(Theme.secondary) }.buttonStyle(.plain).help("Remove the file") }
                        .padding(.horizontal, 10).frame(height: 30).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
                } else {
                    SecureField("Value", text: $value).textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 30).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
                }
                Button("From File…") { pick() }.buttonStyle(DeckButton())
            }
            Text(problem ?? "Choose the file for a key with several lines. A file that is not text, such as a .p12, is saved as Base64.").font(.system(size: 12)).foregroundStyle(problem == nil ? Theme.secondary : Theme.red).fixedSize(horizontal: false, vertical: true)
        } extra: { EmptyView() }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.message = "Choose the file for \(name)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { problem = "This file is empty or can’t be read."; return }
        // GitHub takes at most 48 KB.
        let text = String(data: data, encoding: .utf8) ?? data.base64EncodedString()
        guard text.utf8.count <= 48_000 else { problem = "GitHub takes at most 48 KB for a secret."; return }
        problem = nil
        file = url.lastPathComponent
        value = text
    }
}

/// Where a product goes and how a release starts. Shipdeck fills it in from the repository.
struct SetupSheet: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    @State private var product: Product?
    @State private var found: [FoundOutlet] = []
    @State private var own: [Outlet] = []
    @State private var on: Set<Outlet.ID> = []
    @State private var kind = Outlet.Kind.website
    @State private var address = ""
    @State private var problem: String?

    var body: some View {
        let all = found.map(\.outlet) + own
        SheetFrame(title: "Set up \(repo.name)", button: "Save", isReady: product != nil, width: 580, send: {
            guard var product else { return }
            product.outlets = all.filter { on.contains($0.id) }
            store.save(product, for: repo)
        }) {
            if let product {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Where people get it").fontWeight(.semibold)
                    VStack(spacing: 0) {
                        ForEach(all) { o in
                            let file = found.first { $0.id == o.id }?.file ?? ""
                            let isOn = Binding { on.contains(o.id) } set: { if $0 { on.insert(o.id) } else { on.remove(o.id) } }
                                HStack(spacing: 10) {
                                    Toggle(o.kind.title, isOn: isOn).toggleStyle(.checkbox).labelsHidden()
                                    IconView(icon: o.kind.icon).foregroundStyle(Theme.secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(o.kind.title).fontWeight(.medium)
                                        if !o.address.isEmpty { Text(o.address).caption().lineLimit(1).truncationMode(.middle).help(o.address) }
                                    }
                                    Spacer()
                                    if !file.isEmpty { Text("from \(file.split(separator: "/").last ?? "")").caption().lineLimit(1) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(height: 44).contentShape(Rectangle()).onTapGesture { isOn.wrappedValue.toggle() }
                            .overlay(alignment: .bottom) { if o.id != all.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                        }
                    }
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
                    HStack(spacing: 8) {
                        Picker("Place", selection: $kind) { ForEach(Outlet.Kind.allCases.filter { $0 != .github }, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 130)
                        SheetLine(prompt: kind.example, text: $address)
                        Button("Add") { add() }.buttonStyle(DeckButton()).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let problem { Text(problem).foregroundStyle(Theme.red) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("How a release starts").fontWeight(.semibold)
                    fact(.tag, "Shipdeck pushes a tag such as \(product.tagPrefix)\(store.next(repo.id)?.version.description ?? "1.0.0")")
                    if let flow = product.workflow {
                        fact(.play, "\(flow.file) \(flow.trigger == .tag ? "starts on \(flow.tags.joined(separator: ", "))" : "starts when the release is published")" + (flow.publishes.map { " and publishes in “\($0)”" } ?? ""))
                        if !flow.secrets.isEmpty { fact(.lock, flow.secrets.count == 1 ? "It needs the secret \(flow.secrets[0])" : "It needs \(flow.secrets.count) secrets: \(flow.secrets.joined(separator: ", "))") }
                    } else { fact(.play, "No workflow waits for a tag or a release, so Shipdeck publishes the GitHub release itself") }
                    fact(.file, product.notesPath.map { "Notes go to \($0)" } ?? "There is no change log, so the notes go to the GitHub release")
                    if !product.versionFiles.isEmpty { fact(.pencil, "The new number is written to \(product.versionFiles.joined(separator: ", "))") }
                }
            } else if let problem { Text(problem).foregroundStyle(Theme.red) } else {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading \(repo.name) to see where it goes…").foregroundStyle(Theme.secondary) }.frame(height: 120).frame(maxWidth: .infinity)
            }
        } extra: { EmptyView() }
        .task { await read() }
    }

    private func fact(_ icon: Icon, _ words: String) -> some View {
        HStack(alignment: .top, spacing: 10) { IconView(icon: icon, size: 14).foregroundStyle(Theme.secondary).padding(.top, 1); Text(words).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    private func add() {
        let new = Outlet(kind, address.trimmingCharacters(in: .whitespaces))
        if let why = new.problem { problem = why; return }
        problem = nil
        if !(found.map(\.outlet) + own).contains(where: { $0.id == new.id }) { own.append(new) }
        on.insert(new.id)
        address = ""
    }

    private func read() async {
        guard product == nil else { return }
        var made = store.dock.products[repo.id], hits = store.dock.found[repo.id] ?? []
        if made == nil, let client = store.clients[repo.accountID] {
            do { (made, hits) = try await client.discover(repo, tagPrefix: store.dock.latest[repo.id]?.tag.flatMap { Version.split($0)?.prefix }) } catch { problem = "\(repo.name) can’t be read: \(error.localizedDescription)"; return }
        }
        let ready = made ?? Product()
        found = hits.isEmpty ? [FoundOutlet(Outlet(.github), in: "")] : hits
        own = ready.outlets.filter { o in !found.contains { $0.id == o.id } }
        on = Set(ready.outlets.map(\.id))
        product = ready
    }
}
