import ShipdeckCore
import SwiftUI

/// Where moments sit on the timeline: 12 minutes back, 2 minutes ahead.
struct TimeScale {
    static let back: TimeInterval = 720
    static let ahead: TimeInterval = 120
    let now: Date
    let width: CGFloat

    var start: Date { now.addingTimeInterval(-Self.back) }
    func x(_ date: Date) -> CGFloat {
        let t = date.timeIntervalSince(start) / (Self.back + Self.ahead)
        return width * min(max(t, 0), 1)
    }
}

/// The strip under the panes. Running work grows toward the line that marks now.
struct LiveStrip: View {
    @Environment(DeckStore.self) private var store
    @AppStorage("liveOpen") private var isOpen = true
    private let rows = 5, rowHeight: CGFloat = 27

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { Motion.run(Motion.enter) { isOpen.toggle() } } label: {
                    HStack(spacing: 10) {
                        IconView(icon: .chevron, size: 14).foregroundStyle(Theme.secondary).rotationEffect(.degrees(isOpen ? 0 : -90))
                        Text("Live").fontWeight(.semibold)
                        LiveSummary()
                        Spacer()
                    }
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(isOpen ? "Collapse (⇧⌘L)" : "Expand (⇧⌘L)").accessibilityLabel(isOpen ? "Collapse live panel" : "Expand live panel")
                IconButton(icon: .expand, help: "Open the full live view (⌘L)") { Motion.run(Motion.enter) { store.showsLive = true } }
            }
            .padding(.leading, 20).padding(.trailing, 12).frame(height: 36)

            if isOpen { Ticking(isLive: !store.allLiveRuns.isEmpty) { now in
                GeometryReader { g in
                    let scale = TimeScale(now: now, width: g.size.width)
                    ZStack(alignment: .topLeading) {
                        Ticks(scale: scale, labelsBelow: true)
                        ForEach(lanes(now), id: \.run.id) { lane in
                            Bar(run: lane.run, scale: scale, left: store.remaining(lane.run, at: now)).offset(y: CGFloat(lane.row) * rowHeight)
                        }
                        NowLine(scale: scale).padding(.bottom, 16)
                        if isEmpty(now) {
                            Text("Runs from every repository appear here while they work.").foregroundStyle(Theme.secondary)
                                .frame(width: g.size.width, height: CGFloat(rows) * rowHeight)
                        }
                    }
                }
            }
            .frame(height: CGFloat(rows) * rowHeight + 18).padding(.horizontal, 20).padding(.bottom, 10).transition(.opacity) }
        }
        .clipped().background(Theme.muted).hairline(.top)
    }

    private func isEmpty(_ now: Date) -> Bool { recent(now).isEmpty }

    private func recent(_ now: Date) -> [WorkflowRun] {
        let start = now.addingTimeInterval(-TimeScale.back)
        return store.runs.values.flatMap { $0 }.filter { ($0.finishedAt ?? now) > start && $0.state != .skipped && $0.state != .cancelled }
    }

    private func lanes(_ now: Date) -> [Lane] {
        let lanes = Lanes.place(recent(now), previous: store.laneRows, from: now.addingTimeInterval(-TimeScale.back), now: now, rows: rows)
        let next = Dictionary(uniqueKeysWithValues: lanes.map { ($0.run.id, $0.row) })
        // Remembered for the next pass, so a bar keeps its row for as long as it is on screen.
        if next != store.laneRows { DispatchQueue.main.async { store.laneRows = next } }
        return lanes
    }
}

struct LiveSummary: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        let live = store.allLiveRuns
        let waiting = live.filter { $0.state == .waiting }.count, running = live.count - waiting
        Text((running == 0 && waiting == 0 ? "Nothing running" : "\(running) running" + (waiting > 0 ? ", \(waiting) waiting" : "")) + (store.accounts.count > 1 ? " across all accounts" : ""))
            .foregroundStyle(Theme.secondary).monospacedDigit().contentTransition(.numericText())
    }
}

private struct Ticks: View {
    let scale: TimeScale
    let labelsBelow: Bool

    var body: some View {
        ForEach([10, 8, 6, 4, 2, 0], id: \.self) { minutes in
            let x = scale.x(scale.now.addingTimeInterval(Double(-minutes) * 60))
            let label = Text(minutes == 0 ? "Now" : "\(minutes) min").font(.system(size: 11)).foregroundStyle(Theme.secondary).frame(width: 60)
            VStack(spacing: 3) {
                if !labelsBelow { label }
                Rectangle().fill(Theme.hairline).frame(width: 1)
                if labelsBelow { label }
            }
            .offset(x: x - 30)
        }
        .allowsHitTesting(false)
    }
}

private struct NowLine: View {
    let scale: TimeScale
    var body: some View { Rectangle().fill(Theme.text).frame(width: 1).offset(x: scale.x(scale.now)).allowsHitTesting(false).accessibilityHidden(true) }
}

/// The bright edge of a bar that is still growing.
private struct GrowingEdge: View {
    @State private var dim = false
    var body: some View {
        Rectangle().fill(Theme.amber).frame(width: 3).opacity(dim ? 0.35 : 1)
            .onAppear { if !Motion.isReduced { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { dim = true } } }
    }
}

private struct Bar: View {
    @Environment(DeckStore.self) private var store
    let run: WorkflowRun
    let scale: TimeScale
    let left: TimeInterval?

    var body: some View {
        let from = scale.x(run.startedAt), to = scale.x(run.finishedAt ?? scale.now)
        let width = max(to - from, 6)
        let live = run.state.isLive
        HStack(spacing: 0) {
            Button { store.open(run) } label: {
                HStack(spacing: 6) {
                    if width > 26 { StateIcon(state: run.state, size: 12) }
                    if width > 78 {
                        (Text(name).fontWeight(.semibold) + Text(number)).font(.system(size: 12)).monospacedDigit().lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, width > 26 ? 6 : 0)
                .frame(width: width, height: 22)
                .background(run.state.look.wash)
                .overlay(alignment: .trailing) { if live { GrowingEdge() } }
                .clipShape(shape(live)).overlay { shape(live).stroke(run.state.look.color, lineWidth: 1) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if live, let left, left > 0 {
                let end = min(scale.x(scale.now.addingTimeInterval(left)), scale.width)
                Rest().stroke(Theme.amber.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: max(end - to, 0), height: 22)
            }
        }
        .help("\(name)\(number), \(run.name), \(run.state.label.lowercased())\(left.map { $0 > 0 ? ", about \(Clock.length($0)) left" : "" } ?? "")")
        .offset(x: from)
        .animation(Motion.isReduced ? nil : .easeInOut(duration: 0.4), value: run.state)
    }

    private var name: String { store.repos[run.repoID]?.name ?? "" }
    private var number: String { run.pulls.first.map { " #\($0)" } ?? " \(run.branch)" }
    private func shape(_ live: Bool) -> UnevenRoundedRectangle {
        .init(topLeadingRadius: 6, bottomLeadingRadius: 6, bottomTrailingRadius: live ? 0 : 6, topTrailingRadius: live ? 0 : 6)
    }
}

/// The dashed outline of the time that is probably left. Open where it meets the bar.
private struct Rest: Shape {
    func path(in r: CGRect) -> Path {
        let c = min(6, r.width)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + 0.5))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY + 0.5))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + c), control: CGPoint(x: r.maxX, y: r.minY + 0.5))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY - 0.5), control: CGPoint(x: r.maxX, y: r.maxY - 0.5))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 0.5))
        return p
    }
}

// MARK: - Full view

/// Every recent run, with the jobs of the ones that are still going, and the feed beside it.
struct LiveView: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Live").font(.system(size: 16, weight: .semibold))
                    LiveSummary()
                    Spacer()
                    Button { Motion.run(Motion.enter) { store.showsLive = false } } label: { HStack(spacing: 6) { IconView(icon: .collapse, size: 14); Text("Back to Repositories") } }
                        .buttonStyle(DeckButton()).keyboardShortcut(.cancelAction)
                }
                .padding(.leading, 24).padding(.trailing, 16).frame(height: 52)

                Ticking(isLive: !store.allLiveRuns.isEmpty) { now in
                    let list = runs(now)
                    if list.isEmpty {
                        Text("Nothing ran in the last 12 minutes. New runs appear here on their own.").foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        GeometryReader { g in
                            let gutter: CGFloat = 236
                            let scale = TimeScale(now: now, width: max(g.size.width - gutter - 48, 100))
                            ZStack(alignment: .topLeading) {
                                ZStack(alignment: .topLeading) { Ticks(scale: scale, labelsBelow: false); NowLine(scale: scale).padding(.top, 17) }
                                    .padding(.leading, gutter + 24)
                                ScrollView {
                                    VStack(spacing: 0) {
                                        ForEach(list) { run in
                                            row(run, scale: scale, gutter: gutter, now: now).transition(.opacity)
                                        }
                                    }
                                    .padding(.horizontal, 24).animation(Motion.isReduced ? nil : Motion.move, value: list.map(\.id))
                                }
                                .padding(.top, 20)
                            }
                        }
                    }
                }
            }
            Rectangle().fill(Theme.hairline).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text("Latest events").fontWeight(.semibold).padding(.horizontal, 20).frame(height: 52)
                if store.events.isEmpty { Text("Runs and pull requests show up here as they happen.").foregroundStyle(Theme.secondary).padding(.horizontal, 20) }
                ScrollView { EventList(events: Array(store.events.prefix(60))).padding(.horizontal, 10) }
            }
            .frame(width: 330).frame(maxHeight: .infinity, alignment: .top).background(Theme.muted)
        }
        .background(Theme.canvas)
    }

    private func runs(_ now: Date) -> [WorkflowRun] {
        let start = now.addingTimeInterval(-TimeScale.back)
        return store.runs.values.flatMap { $0 }.filter { ($0.finishedAt ?? now) > start && $0.state != .skipped }
            .sorted { $0.state.isLive != $1.state.isLive ? $0.state.isLive : $0.state.isLive ? $0.startedAt < $1.startedAt : $0.updatedAt > $1.updatedAt }
    }

    private func row(_ run: WorkflowRun, scale: TimeScale, gutter: CGFloat, now: Date) -> some View {
        let jobs = (store.jobs[run.id] ?? []).filter { $0.startedAt != nil && $0.state != .waiting }
        let detailed = run.state.isLive && !jobs.isEmpty
        return HStack(alignment: .top, spacing: 0) {
            RowButton { store.open(run) } label: {
                HStack(alignment: .top, spacing: 8) {
                    StateIcon(state: run.state).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 1) {
                        (Text(store.repos[run.repoID]?.name ?? "").fontWeight(.semibold) + Text(run.pulls.first.map { " #\($0)" } ?? " \(run.branch)").foregroundStyle(Theme.secondary)).monospacedDigit().lineLimit(1)
                        if run.state.isLive {
                            Text(run.name).caption().lineLimit(1)
                            Text(store.remaining(run, at: now).map { $0 > 0 ? "about \(Clock.length($0)) left" : "longer than usual" } ?? Clock.length(now.timeIntervalSince(run.startedAt))).caption().monospacedDigit()
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
            }
            .frame(width: gutter - 8).padding(.leading, -8).padding(.trailing, 16)

            VStack(alignment: .leading, spacing: 4) {
                if detailed {
                    ForEach(jobs) { job in JobBar(name: job.name, state: job.state, from: job.startedAt ?? now, to: job.completedAt, scale: scale) }
                } else {
                    JobBar(name: run.name, state: run.state, from: run.startedAt, to: run.finishedAt, scale: scale)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
        }
        .padding(.vertical, 6).frame(minHeight: run.state.isLive ? 66 : 36, alignment: .top).hairline(.top)
    }
}

private struct JobBar: View {
    let name: String
    let state: CheckState
    let from: Date
    let to: Date?
    let scale: TimeScale

    var body: some View {
        let a = scale.x(from), b = scale.x(to ?? scale.now), width = max(b - a, 5)
        let inside = width > CGFloat(name.count) * 6.2 + 14
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5).fill(state.look.wash)
                if inside { Text(name).font(.system(size: 11)).lineLimit(1).padding(.horizontal, 6) }
            }
            .frame(width: width, height: 18)
            .overlay(alignment: .trailing) { if state == .running { GrowingEdge() } }
            .clipShape(RoundedRectangle(cornerRadius: 5)).overlay { RoundedRectangle(cornerRadius: 5).stroke(state.look.color, lineWidth: 1) }
            if !inside, a < scale.width - 90 { Text(name).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).fixedSize() }
        }
        .offset(x: a).help(name)
    }
}
