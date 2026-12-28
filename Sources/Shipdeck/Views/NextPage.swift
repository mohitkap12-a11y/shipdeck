import ShipdeckCore
import SwiftUI

/// The first row of the Releases tab.
struct NextRow: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let state = store.productState(repo.id), plan = store.plan(repo.id).flatMap { $0.finishedAt == nil ? $0 : nil }, waiting = store.dock.waiting[repo.id]
        let isQuiet = plan == nil && (waiting?.changes.isEmpty ?? true)
        RowButton(isSelected: isSelected, radius: 0, action: action) {
            HStack(alignment: .top, spacing: 10) {
                IconView(icon: .package).foregroundStyle(isQuiet ? Theme.secondary : state.look.color).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(plan.map { "Next: \($0.version)" } ?? (isQuiet ? "Next release" : "Next: \(store.next(repo.id)?.version.description ?? "")")).fontWeight(.semibold)
                    Text(plan != nil ? state.look.words : isQuiet ? (waiting == nil && state != .new ? "Counting what was merged" : "Nothing merged yet") : "\(waiting?.words ?? ""), \(state.look.words.prefix(1).lowercased() + state.look.words.dropFirst())")
                        .font(.system(size: 12)).foregroundStyle(isQuiet ? Theme.secondary : state.look.color).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .hairline(.bottom)
    }
}

/// The version that is not out yet: what is in it, what stands in its way, and the button. While it ships, its steps.
struct NextPage: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    @State private var showsLeft = false

    var body: some View {
        GeometryReader { g in
            ScrollView {
                Group {
                    if let plan = store.plan(repo.id), plan.finishedAt == nil { ShipProgress(repo: repo, plan: plan, isWide: g.size.width > 700) }
                    else if let next = store.next(repo.id), let waiting = store.dock.waiting[repo.id], !waiting.changes.isEmpty { page(next, waiting, isWide: g.size.width > 700) }
                    else { quiet }
                }
                .padding(24).frame(maxWidth: 1040, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Nothing waits

    @ViewBuilder private var quiet: some View {
        if store.dock.latest[repo.id]?.version != nil {
            VStack(alignment: .leading, spacing: 24) {
                OutTable(repo: repo)
                Text(store.dock.waiting[repo.id] == nil ? "Counting what was merged since…" : "Nothing was merged since. The next version shows up here with your next merge.").foregroundStyle(Theme.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("No release yet").font(.system(size: 22, weight: .semibold))
                Text("Tell Shipdeck where people get \(repo.name), and it prepares the first version here.").foregroundStyle(Theme.secondary)
                Button("Set Up…") { store.compose = .setup(repo) }.buttonStyle(DeckButton(kind: .go))
            }
        }
    }

    // MARK: Something waits

    private func page(_ next: NextRelease, _ waiting: Unshipped, isWide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(repo.name) \(next.version)").font(.system(size: 22, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).textSelection(.enabled)
                    HStack(spacing: 6) {
                        Text(next.why).foregroundStyle(Theme.secondary)
                        Button("Change version…") { store.compose = .version(repo) }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                    }
                }
                Spacer()
                Button("Set Up…") { store.compose = .setup(repo) }.buttonStyle(DeckButton()).help("Where this product goes and how a release starts")
            }
            banner(next)
            if let last = store.betas(repo.id)?.last {
                HStack(spacing: 8) {
                    IconView(icon: .tag, size: 14)
                    Text("\(last) is the newest beta").monospacedDigit()
                }
                .foregroundStyle(Theme.secondary)
            }
            if isWide {
                HStack(alignment: .top, spacing: 24) {
                    notes(next, waiting).frame(maxWidth: .infinity, alignment: .leading)
                    side(next).frame(width: 260)
                }
            } else { notes(next, waiting); side(next) }
        }
    }

    private func banner(_ next: NextRelease) -> some View {
        let checks = store.releaseChecks(repo.id), bad = checks?.filter { $0.state == .bad }.count ?? 0, runs = checks?.contains { $0.state == .running } ?? false, unsure = checks?.filter { $0.state == .unsure }.count ?? 0
        let isReady = checks != nil && bad == 0 && !runs
        let color = isReady ? Theme.green : bad > 0 ? Theme.red : Theme.amber, wash = isReady ? Theme.greenWash : bad > 0 ? Theme.redWash : Theme.amberWash
        let title = checks == nil ? "Asking GitHub" : bad > 0 ? (bad == 1 ? "One thing is in the way" : "\(bad) things are in the way") : runs ? "Almost" : "Ready to ship"
        let detail = checks == nil ? "Checks, secrets and open issues" : bad > 0 ? "The button works as soon as it is fixed" : runs ? "Checks still run" : unsure > 0 ? "\(unsure == 1 ? "One thing" : "\(unsure) things") Shipdeck can’t see, listed below" : "All \(checks?.count ?? 0) checks passed"
        return HStack(spacing: 10) {
            if checks == nil { ProgressView().controlSize(.small) } else { StateIcon(state: isReady ? .passed : bad > 0 ? .failed : .running) }
            (Text(title).fontWeight(.semibold) + Text("  \(detail)").foregroundStyle(Theme.secondary)).lineLimit(2)
            Spacer()
            if next.version.extra == nil {
                let hold = store.betaChecks(repo.id)?.first { $0.state == .bad || $0.state == .running }, beta = store.betas(repo.id)?.next
                Button("Ship a Beta…") { store.compose = .beta(repo) }.buttonStyle(DeckButton()).disabled(beta == nil || hold != nil).help(hold?.title ?? beta.map { "Ship \($0) first, for testing" } ?? "Asking GitHub")
            }
            Button("Ship \(next.version)…") { store.compose = .ship(repo) }.buttonStyle(DeckButton(kind: .go)).disabled(!isReady)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(wash, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.7)) }
    }

    // MARK: Notes

    private func notes(_ next: NextRelease, _ waiting: Unshipped) -> some View {
        let id = repo.id, isMine = store.hasOwnNotes(id), text = store.notes(id)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                HStack {
                    Text("What people will read").fontWeight(.semibold)
                    Spacer()
                    if isMine { Button("Start Over") { store.resetNotes(id) }.buttonStyle(DeckButton()).help("Back to the notes from the merged changes") }
                    Button("Edit…") { store.editNotes(repo) }.buttonStyle(DeckButton())
                }
                .padding(.leading, 14).padding(.trailing, 8).frame(height: 44).background(Theme.muted).hairline(.bottom)
                Group {
                    if text.isEmpty { Text("Nothing here that people would notice. Write a line yourself.").foregroundStyle(Theme.secondary) }
                    else if next.written != nil { MarkdownView(store.dock.products[id]?.notesPath == nil ? text : Markdown.unwrapped(text)) }
                    else {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(Note.Kind.allCases, id: \.self) { kind in
                                let mine = next.notes.filter { $0.kind == kind }
                                if !mine.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(kind.rawValue).fontWeight(.semibold)
                                        ForEach(mine, id: \.change.id) { line(Text($0.text), $0.change) }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }

            HStack(spacing: 4) {
                Text(isMine ? "You wrote these." : next.written != nil ? "From \(store.dock.products[id]?.notesPath ?? "your change log")." : "Written from \(waiting.changes.count)\(waiting.isPartial ? "+" : "") merged changes.").foregroundStyle(Theme.secondary)
                if !isMine, next.written == nil, !next.left.isEmpty {
                    Button(next.left.count == 1 ? "1 is left out" : "\(next.left.count) are left out") { Motion.run(Motion.enter) { showsLeft.toggle() } }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                    Text("because nobody would notice.").foregroundStyle(Theme.secondary)
                } else {
                    Button(showsLeft ? "Hide changes" : "Show all \(waiting.changes.count) changes") { Motion.run(Motion.enter) { showsLeft.toggle() } }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                }
            }
            .font(.system(size: 12))
            if showsLeft {
                VStack(alignment: .leading, spacing: 8) { ForEach(next.written == nil && !isMine ? next.left : waiting.changes) { line(Text($0.title).foregroundStyle(Theme.secondary), $0) } }.padding(.horizontal, 16)
            }
        }
    }

    private func line(_ words: Text, _ change: Change) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(Theme.secondary)
            words.fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button { if let n = change.number { store.open(n, in: repo) } else { store.push(.commit(repo.id, change.sha)) } } label: {
                (Text(change.number.map { "#\($0)" } ?? String(change.sha.prefix(7))).foregroundStyle(Theme.accent) + Text(" \(change.who)").foregroundStyle(Theme.secondary)).font(.system(size: 12)).monospacedDigit().lineLimit(1)
            }
            .buttonStyle(.plain).fixedSize()
        }
    }

    // MARK: Checks and places

    private func side(_ next: NextRelease) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Before you ship").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if store.dock.checking.contains(repo.id) { ProgressView().controlSize(.mini) } else { Button { store.lookAgain(repo) } label: { IconView(icon: .sync, size: 14).foregroundStyle(Theme.secondary) }.buttonStyle(.plain).help("Look again") }
                }
                ForEach(store.releaseChecks(repo.id) ?? []) { check($0) }
                if store.releaseChecks(repo.id) == nil { Text("Asking GitHub…").foregroundStyle(Theme.secondary) }
            }
            GoesTo(repo: repo)
        }
    }

    private func check(_ c: ReleaseCheck) -> some View {
        HStack(alignment: .top, spacing: 10) {
            switch c.state {
            case .ok: StateIcon(state: .passed)
            case .running: StateIcon(state: .running)
            case .bad: StateIcon(state: .failed)
            case .unsure: IconView(icon: .alert).foregroundStyle(Theme.amber)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                Text(c.detail).caption().fixedSize(horizontal: false, vertical: true)
                if let fix = c.fix, c.state == .bad {
                    let busy = store.isPending("release|\(repo.id)|\(c.id)")
                    Button(busy ? "Starting…" : words(fix)) { store.fix(c, repo) }.buttonStyle(DeckButton()).disabled(busy).padding(.top, 5)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func words(_ fix: ReleaseCheck.Fix) -> String {
        switch fix {
        case .rerun: "Run Again"
        case .secret: "Add Secret…"
        case .issue: "Open Issue"
        case .notes: "Write Notes…"
        case .version: "Change Version…"
        }
    }
}

/// The places a product goes to, with the version each one has.
struct GoesTo: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    /// The version on its way. Places that have it turn green.
    var version: Version?

    var body: some View {
        let outlets = store.dock.products[repo.id]?.outlets ?? []
        VStack(alignment: .leading, spacing: 10) {
            Text("Goes to").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            if outlets.isEmpty { Text("Nowhere yet.").foregroundStyle(Theme.secondary) }
            ForEach(outlets) { o in
                let has = store.dock.readings[repo.id]?[o.id]?.version
                HStack(spacing: 10) {
                    IconView(icon: o.kind.icon).foregroundStyle(Theme.secondary)
                    Text(o.kind.title)
                    Spacer()
                    Text(has?.description ?? "–").foregroundStyle(version != nil && has == version ? Theme.green : Theme.secondary).monospacedDigit()
                }
                .help(o.address)
            }
        }
    }
}

// MARK: - On its way

struct ShipSteps {
    let repo: Repo
    let plan: ShipPlan

    func title(_ step: ShipPlan.Step, isDone: Bool = false) -> String {
        switch step {
        case .notes: plan.notesPath == nil ? (isDone ? "Version number saved" : "Save the version number") : isDone ? "Notes saved" : "Save the notes"
        case .tag: isDone ? "Tagged" : "Tag the commit"
        case .release: plan.isBeta ? (isDone ? "Pre-release published" : "Publish a pre-release on GitHub") : isDone ? "GitHub release published" : "Publish the GitHub release"
        case .build: isDone ? "Built" : plan.opensAt == .publish ? "Build" : "Build and upload"
        case .publish: isDone ? "Published" : "Publish"
        }
    }

    func detail(_ step: ShipPlan.Step) -> String {
        let p = plan.product
        switch step {
        case .notes: return ([plan.notesPath] + p.versionFiles.map(Optional.some)).compactMap { $0 }.joined(separator: ", ") + " on \(repo.defaultBranch), " + (plan.viaPull == true || plan.pull != nil ? "through a pull request" : "in one commit")
        case .tag, .release: return "\(plan.tag) at \((plan.commit ?? (plan.writesFiles ? "" : plan.head)).prefix(7))".replacingOccurrences(of: " at $", with: " on that commit", options: .regularExpression)
        case .build: return "\(p.workflow?.file ?? "") on GitHub"
        case .publish: return plan.isBeta ? "\(p.workflow?.file ?? "") decides where a beta goes" : listed(p.outlets)
        }
    }
}

struct OpenLine: View {
    var isBeta = false

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.amber.opacity(0.5)).frame(height: 1)
            Text(isBeta ? "From here on, testers can get it" : "From here on, people can get it").font(.system(size: 12)).foregroundStyle(Theme.amber).fixedSize()
            Rectangle().fill(Theme.amber.opacity(0.5)).frame(height: 1)
        }
        .padding(.vertical, 4)
    }
}

struct ShipProgress: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    let plan: ShipPlan
    let isWide: Bool

    var body: some View {
        let run = store.dock.runs[repo.id], jobs = store.shipJobs(repo.id), steps = plan.steps
        let isStuck = plan.needsHelp(run: run), isOut = plan.isOut(run: run, jobs: jobs)
        let at = steps.firstIndex { plan.state(of: $0, run: run, jobs: jobs) != .passed } ?? steps.count - 1
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isStuck ? "\(repo.name) \(plan.version) stopped halfway" : "Shipping \(repo.name) \(plan.version)").font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    Ticking(isLive: !isStuck) { now in Text("Step \(at + 1) of \(steps.count), \(isStuck ? "" : "for ")\(Clock.length(now.timeIntervalSince(plan.startedAt)))\(isStuck ? " after it began" : "")").foregroundStyle(Theme.secondary).monospacedDigit() }
                }
                Spacer()
                if !isStuck { Button("Stop…") { store.askStop(repo) }.buttonStyle(DeckButton()) }
            }
            if isStuck { stuck(steps[at], isOut: isOut) }
            if isWide {
                HStack(alignment: .top, spacing: 24) {
                    list(steps, run, jobs).frame(maxWidth: .infinity)
                    side(isStuck, isOut).frame(width: 260)
                }
            } else { list(steps, run, jobs); side(isStuck, isOut) }
        }
    }

    private func stuck(_ step: ShipPlan.Step, isOut: Bool) -> some View {
        let busy = store.isPending("continue|\(repo.id)")
        return HStack(spacing: 10) {
            StateIcon(state: plan.isStopped ? .cancelled : .failed)
            (Text(isOut ? "Some places may already have \(plan.version)." : "Nobody has \(plan.version) yet.").fontWeight(.semibold) + Text("  \(plan.problem.map { $0.split(whereSeparator: \.isNewline).joined(separator: ". ") } ?? (plan.isStopped ? "You stopped it." : "The workflow failed."))").foregroundStyle(Theme.secondary)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 12)
            Button(busy ? "Starting…" : "Continue from “\(ShipSteps(repo: repo, plan: plan).title(step))”") { store.continueShip(repo) }.buttonStyle(DeckButton(kind: .go)).disabled(busy)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(Theme.redWash, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.red.opacity(0.7)) }
    }

    private func list(_ steps: [ShipPlan.Step], _ run: WorkflowRun?, _ jobs: [Job]) -> some View {
        let words = ShipSteps(repo: repo, plan: plan)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element) { i, step in
                let state = plan.state(of: step, run: run, jobs: jobs)
                if step == plan.opensAt { OpenLine(isBeta: plan.isBeta).padding(.bottom, 12) }
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 4) {
                        StateIcon(state: state)
                        if i < steps.count - 1, steps[i + 1] != plan.opensAt { Rectangle().fill(state == .passed ? Theme.green.opacity(0.6) : Theme.border).frame(width: 2).frame(maxHeight: .infinity) }
                    }
                    .frame(width: 16)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(words.title(step, isDone: state == .passed)).fontWeight(.semibold).foregroundStyle(state == .waiting ? Theme.secondary : Theme.text)
                            Spacer()
                            if step == .build, let run { Ticking(isLive: run.state.isLive) { now in Text(Clock.length(run.duration ?? now.timeIntervalSince(run.startedAt))).caption().monospacedDigit() } }
                        }
                        if step == .notes, let commit = plan.commit, commit != plan.head {
                            Button { store.push(.commit(repo.id, commit)) } label: { (Text(words.detail(step) + ", ") + Text(commit.prefix(7)).foregroundStyle(Theme.accent)).caption() }.buttonStyle(.plain)
                        } else { Text(words.detail(step)).caption() }
                        if step == .notes, plan.commit == nil, let number = plan.pull {
                            Button { store.open(number, in: repo) } label: { (Text("#\(number)").foregroundStyle(Theme.accent) + Text("  \(plan.waits ?? "Opened")").foregroundStyle(Theme.secondary)).font(.system(size: 12)).monospacedDigit().contentShape(Rectangle()) }
                                .buttonStyle(.plain).help("Open the pull request").padding(.top, 2)
                        }
                        if step == (steps.contains(.publish) && state != .waiting && plan.state(of: .publish, run: run, jobs: jobs) != .waiting ? .publish : .build), let run, state != .waiting { box(run, jobs).padding(.top, 8) }
                    }
                    .padding(.bottom, 18)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func box(_ run: WorkflowRun, _ jobs: [Job]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(jobs) { job in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        StateIcon(state: job.state)
                        Text(job.name).fontWeight(job.state == .failed ? .semibold : .regular).lineLimit(1)
                        Spacer()
                        Ticking(isLive: job.state == .running) { now in Text(job.duration(at: now).map(Clock.length) ?? "").caption().monospacedDigit() }
                    }
                    if job.state == .running, !job.steps.isEmpty {
                        SegmentBar(parts: job.steps.map { .init(progress: $0.state == .waiting ? 0 : $0.state == .running ? 0.5 : 1, state: $0.state) })
                        Text(job.currentStep?.name ?? "").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    if job.state == .failed, let words = store.dock.excerpts[job.id], !words.isEmpty {
                        Text(words).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.red).textSelection(.enabled).lineLimit(12).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.redWash, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            HStack(spacing: 8) {
                if jobs.isEmpty { Text("GitHub is starting the workflow…").foregroundStyle(Theme.secondary) }
                Spacer()
                if run.state == .failed, let secrets = plan.product.workflow?.secrets, !secrets.isEmpty {
                    Menu("Replace a Secret…") { ForEach(secrets, id: \.self) { name in Button(name) { store.compose = .secret(repo, name) } } }.menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize()
                }
                Button("Show Log") { store.push(.run(run.id)) }.buttonStyle(DeckButton())
            }
        }
        .padding(14).background(Theme.muted, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(run.state == .failed ? Theme.red.opacity(0.6) : Theme.border) }
    }

    private func side(_ isStuck: Bool, _ isOut: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if plan.isBeta { Text("A beta. \(plan.version.finished) is still the next release.").fixedSize(horizontal: false, vertical: true) } else { GoesTo(repo: repo, version: plan.version) }
            if !isStuck { Text("You can close the window. Shipdeck goes on in the menu bar and tells you when it is out, or when it stops.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            else if isOut {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Or fix it with a new version. What is out stays out.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Leave It and Plan the Next") { store.endPlan(repo) }.buttonStyle(DeckButton())
                }
            } else {
                let busy = store.isPending("takeback|\(repo.id)")
                VStack(alignment: .leading, spacing: 10) {
                    Text(plan.taggedAt == nil ? plan.pull != nil && plan.commit == nil ? "Or drop this try. Its pull request is closed then." : "Or drop this try and start again later." : "Or take the tag back, fix the code and ship \(plan.version) again.").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(busy ? "Taking back…" : plan.taggedAt == nil ? plan.pull != nil && plan.commit == nil ? "Drop This Try…" : "Drop This Try" : "Take \(plan.tag) Back…") { store.askTakeBack(repo) }.buttonStyle(DeckButton()).disabled(busy)
                }
            }
        }
    }
}

// MARK: - Is it out?

/// What each place should have and what it has, for the newest version.
struct OutTable: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo

    var body: some View {
        let outlets = store.dock.products[repo.id]?.outlets ?? [], readings = store.dock.readings[repo.id] ?? [:], latest = store.dock.latest[repo.id]
        if let version = latest?.version, !outlets.isEmpty {
            let live = outlets.filter { readings[$0.id]?.version.map { $0 >= version } ?? false }.count
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(readings.isEmpty ? "Is \(version) out?" : live == outlets.count ? "\(version) is out everywhere" : "\(version) is out in \(live) of \(outlets.count) places").font(.system(size: 22, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                        if let date = latest?.date { Text("Shipped \(Clock.ago(date, now: store.now)) ago").foregroundStyle(Theme.secondary).monospacedDigit() }
                    }
                    Spacer()
                    Button("Set Up…") { store.compose = .setup(repo) }.buttonStyle(DeckButton())
                    let busy = store.dock.asking.contains(repo.id)
                    Button(busy ? "Checking…" : "Check Now") { store.lookAgain(repo) }.buttonStyle(DeckButton()).disabled(busy)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("Place").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Should have").frame(width: 84, alignment: .leading)
                        Text("Has now").frame(width: 74, alignment: .leading)
                        Text("State").frame(width: 126, alignment: .leading)
                        Text("Checked").frame(width: 58, alignment: .trailing)
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.horizontal, 14).frame(height: 34).background(Theme.muted).hairline(.bottom)
                    ForEach(outlets) { o in
                        row(o, readings[o.id], version, latest?.date).overlay(alignment: .bottom) { if o.id != outlets.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
            }
        }
    }

    private func row(_ o: Outlet, _ r: OutletReading?, _ version: Version, _ date: Date?) -> some View {
        let isLive = r?.version.map { $0 >= version } ?? false, isFresh = date.map { store.now.timeIntervalSince($0) < 2 * 3600 } ?? false
        let (icon, color, words): (Icon, Color, String) = r == nil ? (.waiting, Theme.secondary, "Not asked yet") : isLive ? (.passed, Theme.green, "Live") : r?.version != nil ? (isFresh ? (.waiting, Theme.amber, "On its way") : (.alert, Theme.amber, "Still the old one")) : (.skipped, Theme.secondary, "Can’t tell")
        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                IconView(icon: o.kind.icon).foregroundStyle(Theme.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(o.kind.title).fontWeight(.medium)
                    Text(r?.problem ?? (r?.note).flatMap { $0.isEmpty ? nil : $0 } ?? o.address).caption().lineLimit(1).truncationMode(.middle).help(o.address)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(version.description).frame(width: 84, alignment: .leading)
            Text(r?.version?.description ?? "–").foregroundStyle(isLive ? Theme.green : r?.version == nil ? Theme.secondary : Theme.amber).frame(width: 74, alignment: .leading)
            HStack(spacing: 8) { IconView(icon: icon).foregroundStyle(color); Text(words).foregroundStyle(color).lineLimit(1) }.frame(width: 126, alignment: .leading)
            Text(r.map { Clock.ago($0.checkedAt, now: store.now) } ?? "").caption().frame(width: 58, alignment: .trailing)
        }
        .monospacedDigit().padding(.horizontal, 14).frame(height: 54)
    }
}
