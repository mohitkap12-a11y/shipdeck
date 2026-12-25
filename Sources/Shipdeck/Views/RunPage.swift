import ShipdeckCore
import SwiftUI

/// A workflow run: its jobs on the left, the chosen job's steps and full log on the right.
struct RunPage: View {
    @Environment(DeckStore.self) private var store
    let id: WorkflowRun.ID
    @State private var picked: Int?

    var body: some View {
        if let run = store.run(id), let repo = store.repos[run.repoID] {
            let jobs = store.jobs[id] ?? []
            let job = jobs.first { $0.id == picked } ?? jobs.first { $0.state == .failed } ?? jobs.first { $0.state == .running } ?? jobs.first
            VStack(spacing: 0) {
                header(run)
                HStack(spacing: 0) {
                    side(run, repo, jobs, job).frame(width: 250)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    if let job { JobPage(job: job, run: run, repo: repo).id(job.id) } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .frame(maxHeight: .infinity)
            }
        } else { Waiting(key: "run|\(id)") { store.refresh() } }
    }

    private func header(_ run: WorkflowRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StateIcon(state: run.state, size: 20)
                Text(run.title.isEmpty ? run.name : run.title).font(.system(size: 18, weight: .semibold)).lineLimit(2).textSelection(.enabled)
                Spacer()
                let busy = store.isPending("rerun|\(run.id)")
                if run.state.isLive {
                    Button("Stop Run…") { store.askCancel(run) }.buttonStyle(DeckButton()).disabled(store.isPending("cancel|\(run.id)"))
                } else {
                    if run.state == .failed { Button(busy ? "Starting…" : "Re-run Failed Jobs") { store.rerunFailed(run) }.buttonStyle(DeckButton()).disabled(busy) }
                    Button(busy ? "Starting…" : "Re-run All") { store.rerunAll(run) }.buttonStyle(DeckButton()).disabled(busy)
                }
            }
            HStack(spacing: 8) {
                Text(run.name).fontWeight(.medium)
                Text("on \(run.branch), \(run.event.replacingOccurrences(of: "_", with: " "))").foregroundStyle(Theme.secondary).lineLimit(1)
                Button { store.push(.commit(run.repoID, run.headSHA)) } label: { Text(run.headSHA.prefix(7)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accent) }.buttonStyle(.plain).help("Show this commit")
                Spacer()
                Ticking(isLive: run.state.isLive) { now in Text(Clock.length(run.duration ?? now.timeIntervalSince(run.startedAt))).foregroundStyle(Theme.secondary).monospacedDigit() }
                Text(Clock.ago(run.startedAt, now: store.now) + " ago").foregroundStyle(Theme.secondary).monospacedDigit()
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14).hairline(.bottom)
    }

    private func side(_ run: WorkflowRun, _ repo: Repo, _ jobs: [Job], _ current: Job?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Jobs").fontWeight(.semibold).padding(.horizontal, 10).padding(.bottom, 6)
                ForEach(jobs) { job in
                    RowButton(isSelected: job.id == current?.id) { picked = job.id } label: {
                        HStack(spacing: 8) {
                            StateIcon(state: job.state)
                            Text(job.name).lineLimit(2)
                            Spacer(minLength: 4)
                            Ticking(isLive: job.state == .running) { now in Text(job.duration(at: now).map(Clock.length) ?? "").caption().monospacedDigit() }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                    }
                }
                let files = store.shelf.artifacts["artifacts|\(id)"] ?? []
                if !files.isEmpty {
                    Text("Artifacts").fontWeight(.semibold).padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 6)
                    ForEach(files) { file in
                        let key = "artifact|\(file.id)", busy = store.isPending(key)
                        RowButton { store.download("\(file.name).zip", key: key, in: repo.id) { try await $0.artifact($1, file.id) } } label: {
                            HStack(spacing: 8) {
                                IconView(icon: .package).foregroundStyle(Theme.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    Text(file.isExpired ? "Expired" : busy ? "Downloading…" : file.size.formatted(.byteCount(style: .file))).caption()
                                }
                                Spacer()
                                if !file.isExpired { IconView(icon: .download, size: 14).foregroundStyle(Theme.secondary) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                        }
                        .disabled(file.isExpired || busy)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 14)
        }
    }
}

private struct JobPage: View {
    @Environment(DeckStore.self) private var store
    let job: Job
    let run: WorkflowRun
    let repo: Repo
    @State private var opened: Set<Int> = []
    @State private var find = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                StateIcon(state: job.state)
                Text(job.name).fontWeight(.semibold).lineLimit(1)
                Spacer()
                if !job.state.isLive {
                    HStack(spacing: 6) {
                        IconView(icon: .search, size: 12).foregroundStyle(Theme.secondary)
                        TextField("Search the log", text: $find).textFieldStyle(.plain).frame(width: 160)
                    }
                    .padding(.horizontal, 8).frame(height: 28).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
                    Button("Copy Log") { copy((store.shelf.logs[key] ?? []).map(\.text).joined(separator: "\n")) }.buttonStyle(DeckButton()).disabled(store.shelf.logs[key] == nil)
                    let busy = store.isPending("rerun|\(run.id)")
                    Button(busy ? "Starting…" : "Re-run Job") { store.rerun(job, in: run) }.buttonStyle(DeckButton()).disabled(busy)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10).hairline(.bottom)
            if job.state.isLive || job.state == .skipped || store.shelf.logs[key] == nil { steps } else { log(store.shelf.logs[key] ?? []) }
        }
        .task(id: "\(job.id)\(job.state)") { store.loadFullLog(job, repo) }
    }

    private var key: String { "log|\(job.id)" }

    private var steps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(job.steps, id: \.number) { step in
                    HStack(spacing: 10) { StateIcon(state: step.state); Text(step.name).foregroundStyle(step.state == .waiting ? Theme.secondary : Theme.text) }
                }
                if job.state.isLive { Text("GitHub shares the log when the job ends.").foregroundStyle(Theme.secondary).padding(.top, 8) }
                else if let problem = store.shelf.problems[key] { Text(problem).foregroundStyle(Theme.secondary).padding(.top, 8) }
                else if job.state != .skipped { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the log…").foregroundStyle(Theme.secondary) }.padding(.top, 8) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func log(_ lines: [LogLine]) -> some View {
        let words = find.trimmingCharacters(in: .whitespaces)
        let shown = lines.filter { line in
            if !words.isEmpty { return line.text.localizedCaseInsensitiveContains(words) }
            return line.group.map(opened.contains) ?? true
        }
        let firstError = lines.first { $0.kind == .error }?.id
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { row($0) }
                    if shown.isEmpty { Text(words.isEmpty ? "The log is empty." : "Nothing in the log matches “\(words)”.").foregroundStyle(Theme.secondary).padding(16) }
                }
                .padding(.vertical, 8)
            }
            .onAppear { if let firstError { scroll.scrollTo(firstError, anchor: .center) } }
        }
        .background(Theme.canvas)
    }

    private func row(_ line: LogLine) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(line.id + 1)").foregroundStyle(Theme.secondary).frame(width: 46, alignment: .trailing)
            if line.kind == .group {
                Button { if !opened.insert(line.id).inserted { opened.remove(line.id) } } label: {
                    HStack(alignment: .top, spacing: 6) { IconView(icon: .chevron, size: 11).rotationEffect(.degrees(opened.contains(line.id) ? 0 : -90)).padding(.top, 2); Text(line.text).multilineTextAlignment(.leading) }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text(line.text.isEmpty ? " " : line.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(line.kind == .error ? Theme.red : line.kind == .warning ? Theme.amber : line.kind == .command ? Theme.accent : Theme.text)
                    .padding(.leading, line.group == nil ? 0 : 17)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, design: .monospaced)).padding(.horizontal, 12).padding(.vertical, 1.5)
        .background(line.kind == .error ? Theme.redWash : .clear)
    }
}
