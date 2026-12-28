import ShipdeckCore
import SwiftUI
import UniformTypeIdentifiers

/// What went out today, this week or this month, over every repository.
struct ShippedView: View {
    @Environment(DeckStore.self) private var store
    @AppStorage("shippedPeriod") private var period = Period.week
    @State private var hovered: Date?

    static var colors: [Color] { [Theme.accent, Theme.amber, Theme.purple, Theme.teal, Theme.secondary] }

    var body: some View {
        if store.hasShipped {
            let report = store.report(period)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    bar(report)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(report.headline).font(.system(size: 28, weight: .semibold)).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText()).textSelection(.enabled)
                        Text(report.comparison).font(.system(size: 15)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    numbers(report)
                    HStack(alignment: .top, spacing: 40) {
                        chart(report).frame(maxWidth: .infinity)
                        authors(report).frame(width: 300)
                    }
                    HStack(alignment: .top, spacing: 40) {
                        latest(report).frame(maxWidth: .infinity)
                        waiting.frame(width: 300)
                    }
                    table(report)
                }
                .padding(.horizontal, 28).padding(.vertical, 20).frame(maxWidth: 1320, alignment: .leading).frame(maxWidth: .infinity)
                .animation(Motion.isReduced ? nil : Motion.move, value: period)
            }
            .background(Theme.canvas)
        } else {
            VStack(spacing: 12) {
                if let problem = store.shippedProblem {
                    Text(problem).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    if let account = store.signedOut { Button("Sign In…") { store.signIn(account) }.buttonStyle(DeckButton(kind: .go)) } else { Button("Try Again") { store.nextShipped = [:]; store.shippedProblem = nil }.buttonStyle(DeckButton()) }
                } else {
                    ProgressView().controlSize(.small)
                    Text("Reading the last 60 days from GitHub. The first time can take a minute.").foregroundStyle(Theme.secondary)
                }
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
        }
    }

    // MARK: Top

    private func bar(_ report: ShippedReport) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(Period.allCases, id: \.self) { p in
                    Button { period = p } label: {
                        Text(p.title).font(.system(size: 12, weight: .medium)).foregroundStyle(p == period ? Theme.text : Theme.secondary).frame(width: 72, height: 26)
                            .background { if p == period { RoundedRectangle(cornerRadius: 5).fill(Theme.canvas).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border) } } }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(p == period ? .isSelected : [])
                }
            }
            .padding(2).background(Theme.hover, in: RoundedRectangle(cornerRadius: 7))
            Text(Self.dates(report)).foregroundStyle(Theme.secondary)
            if !store.readingShipped.isEmpty { ProgressView().controlSize(.mini).help("Looking for new merges") }
            Spacer()
            Button("Share…") { store.compose = .recap(period) }.buttonStyle(DeckButton()).disabled(report.pulls.isEmpty && report.releases.isEmpty)
        }
    }

    static func dates(_ r: ShippedReport) -> String {
        r.period == .today ? r.to.formatted(.dateTime.weekday(.wide).day().month(.wide)) : (r.from..<r.to).formatted(.interval.day().month(.wide))
    }

    private func numbers(_ r: ShippedReport) -> some View {
        let diff = r.pulls.count - r.mergedBefore
        let all: [(String, String, String, Color)] = [
            ("Merged", r.pulls.count.formatted(), r.period == .today ? "\(r.mergedBefore) yesterday" : diff == 0 ? "same as before" : "\(diff > 0 ? "+" : "−")\(abs(diff)) on the \(r.period.days) days before", r.period != .today && diff > 0 ? Theme.green : Theme.secondary),
            ("Releases", r.releases.count.formatted(), r.releases.first.map { "last: \($0.tag)" } ?? "none in this time", Theme.secondary),
            ("Commits", r.commits.formatted(), "on default branches", Theme.secondary),
            ("Lines", "+\(r.additions.formatted())", "−\(r.deletions.formatted()) removed", Theme.secondary),
            ("Time to merge", r.medianToMerge.map(Self.length) ?? "–", "half were faster", Theme.secondary),
            ("Checks passed", r.greenShare.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–", "when merged", Theme.secondary),
        ]
        return HStack(spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0).caption()
                    Text(item.1).font(.system(size: 23, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                    Text(item.2).font(.system(size: 12)).foregroundStyle(item.3).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(Theme.hairline).frame(width: 1) } }
                .accessibilityElement(children: .combine)
            }
        }
        .background(Theme.muted, in: RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline) }
    }

    static func length(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        return m < 60 ? "\(max(m, 1))m" : m < 1440 ? "\(m / 60)h \(m % 60)m" : "\(m / 1440)d \(m % 1440 / 60)h"
    }

    private func title(_ words: String) -> some View { Text(words).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader) }

    // MARK: Chart

    private func chart(_ r: ShippedReport) -> some View {
        let top = max(r.slots.map(\.total).max() ?? 0, 1), height: CGFloat = 168
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                title(r.period == .today ? "Merged each hour" : "Merged each day")
                Spacer()
                if let slot = r.slots.first(where: { $0.start == hovered }) { Text(words(slot, r)).foregroundStyle(Theme.secondary).monospacedDigit() }
            }
            HStack(alignment: .bottom, spacing: r.period == .month ? 4 : 12) {
                ForEach(Array(r.slots.enumerated()), id: \.element.id) { i, slot in
                    VStack(spacing: 5) {
                        VStack(spacing: 2) {
                            if slot.total > 0, r.period != .month { Text("\(slot.total)").font(.system(size: 12, weight: .semibold)).monospacedDigit() }
                            ForEach(Array(slot.parts.enumerated().reversed()), id: \.offset) { a, n in
                                if n > 0 { RoundedRectangle(cornerRadius: 2).fill(Self.colors[a % 5]).frame(maxWidth: 52).frame(height: max(CGFloat(n) / CGFloat(top) * (height - 24) - 2, 2)) }
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: height, alignment: .bottom)
                        .background(hovered == slot.start ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 4)).hairline(.bottom)
                        Text(label(slot, i, r)).font(.system(size: 11)).foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1).fixedSize().frame(maxWidth: .infinity).frame(height: 14)
                    }
                    .contentShape(Rectangle()).onHover { inside in if inside { hovered = slot.start } else if hovered == slot.start { hovered = nil } }
                    .accessibilityElement().accessibilityLabel(words(slot, r))
                }
            }
        }
    }

    private func label(_ slot: ShippedReport.Slot, _ i: Int, _ r: ShippedReport) -> String {
        switch r.period {
        case .today: r.slots.count > 14 && i % 2 == 1 ? "" : slot.start.formatted(.dateTime.hour())
        case .week: slot.start.formatted(.dateTime.weekday(.abbreviated).day())
        case .month: (r.slots.count - 1 - i) % 4 == 0 ? slot.start.formatted(.dateTime.day()) : ""
        }
    }

    private func words(_ slot: ShippedReport.Slot, _ r: ShippedReport) -> String {
        let when = r.period == .today ? slot.start.formatted(.dateTime.hour()) : slot.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let who = zip(r.authors, slot.parts).filter { $0.1 > 0 }.map { "\($0.name) \($1)" }
        return "\(when): " + (who.isEmpty ? "nothing merged" : who.joined(separator: ", "))
    }

    private func authors(_ r: ShippedReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Who wrote it")
            if r.authors.isEmpty { Text("Nobody yet.").foregroundStyle(Theme.secondary) }
            ForEach(Array(r.authors.enumerated()), id: \.element.id) { i, a in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(Self.colors[i % 5]).frame(width: 10, height: 10)
                        Text(a.name).lineLimit(1)
                        Spacer(minLength: 4)
                        (Text("\(a.merged)").fontWeight(.semibold) + Text(a.median.map { ", merged in \(Self.length($0))" } ?? "").foregroundStyle(Theme.secondary)).monospacedDigit().lineLimit(1)
                    }
                    GeometryReader { g in
                        Capsule().fill(Theme.selection)
                        Capsule().fill(Self.colors[i % 5]).frame(width: g.size.width * CGFloat(a.merged) / CGFloat(max(r.authors.map(\.merged).max() ?? 1, 1)))
                    }
                    .frame(height: 5)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Lists

    private enum Went: Identifiable {
        case release(ShippedRelease), pull(MergedPull)
        var id: String { switch self { case .release(let r): r.id; case .pull(let p): p.id } }
        var date: Date { switch self { case .release(let r): r.date; case .pull(let p): p.mergedAt } }
    }

    private func latest(_ r: ShippedReport) -> some View {
        // Every release, then the newest merges until the list is full.
        let releases = r.releases.prefix(4).map(Went.release), all = (releases + r.pulls.prefix(max(3, 8 - releases.count)).map(Went.pull)).sorted { $0.date > $1.date }
        return VStack(alignment: .leading, spacing: 6) {
            title("What went out")
            if all.isEmpty { Text("Merged pull requests and releases show up here.").foregroundStyle(Theme.secondary).padding(.vertical, 8) }
            ForEach(all) { item in
                RowButton(radius: 0) { switch item { case .release(let x): store.open(x); case .pull(let x): store.open(x) } } label: {
                    HStack(spacing: 10) {
                        switch item {
                        case .release(let x):
                            IconView(icon: .tag).foregroundStyle(Theme.green)
                            (Text(x.name).fontWeight(.semibold) + Text("  \(short(x.repo)) released").foregroundStyle(Theme.secondary)).lineLimit(1)
                        case .pull(let x):
                            IconView(icon: .merged).foregroundStyle(Theme.purple)
                            (Text(x.title).fontWeight(.medium) + Text("  \(short(x.repo)) #\(String(x.number))").foregroundStyle(Theme.secondary)).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text("\(Clock.ago(item.date, now: store.now)) ago").caption().monospacedDigit()
                    }
                    .padding(.horizontal, 6).frame(height: 36)
                }
                .hairline(.bottom)
            }
        }
    }

    private func short(_ repo: String) -> String { String(repo.split(separator: "/").last ?? "") }

    private var waiting: some View {
        let old = store.openPulls.values.flatMap { $0 }.filter { p in p.state == .open && store.repos[p.repoID].map(store.isInScope) == true }.sorted { $0.createdAt < $1.createdAt }.prefix(4)
        let needs = Dictionary(store.needed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 6) {
            title("Open the longest")
            if old.isEmpty { Text("Nothing is open.").foregroundStyle(Theme.secondary).padding(.vertical, 8) }
            ForEach(old) { p in
                RowButton(radius: 0) { store.open(p) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.title).fontWeight(.medium).lineLimit(1)
                        (Text("\(store.repos[p.repoID]?.name ?? "") #\(String(p.number)), \(Clock.ago(p.createdAt, now: store.now))").foregroundStyle(Theme.secondary) + Text(needs[p.id].map { "  \($0.reason)" } ?? "").foregroundStyle(needs[p.id]?.need.color ?? Theme.secondary)).font(.system(size: 12)).lineLimit(1)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 7)
                }
                .hairline(.bottom)
            }
        }
    }

    private func table(_ r: ShippedReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            title("Every repository")
            VStack(spacing: 0) {
                line(["Merged", "Commits", "Releases"], lines: Text("Lines"), trend: nil) { Text("Repository") }.foregroundStyle(Theme.secondary).font(.system(size: 12)).frame(height: 32).hairline(.bottom)
                ForEach(r.rows) { row in
                    RowButton(radius: 0) { store.open(shippedRepo: row.repo) } label: {
                        line(["\(row.merged)", "\(row.commits)", "\(row.releases)"], lines: Text("+\(row.additions.formatted())").foregroundStyle(Theme.green) + Text("  −\(row.deletions.formatted())").foregroundStyle(Theme.red), trend: row.trend) { Text(row.name).fontWeight(.semibold) }.frame(height: 40)
                    }
                    .overlay(alignment: .bottom) { if row.id != r.rows.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                }
                if r.rows.isEmpty { Text("Nothing happened in this time.").foregroundStyle(Theme.secondary).padding(20) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline) }
        }
    }

    private func line(_ numbers: [String], lines: Text, trend: [Int]?, @ViewBuilder name: () -> some View) -> some View {
        HStack(spacing: 12) {
            name().lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Group { if let trend { Trend(values: trend).stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)).accessibilityHidden(true) } else { Text("Merges").frame(maxWidth: .infinity, alignment: .leading) } }.frame(width: 150, height: 18)
            ForEach(Array(numbers.enumerated()), id: \.offset) { Text($0.element).monospacedDigit().frame(width: 72, alignment: .trailing) }
            lines.monospacedDigit().frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 16)
    }
}

private struct Trend: Shape {
    let values: [Int]
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = CGFloat(max(values.max() ?? 1, 1))
        for (i, v) in values.enumerated() {
            let at = CGPoint(x: r.minX + r.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)), y: r.maxY - 1 - (r.height - 2) * CGFloat(v) / top)
            if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
        }
        return p
    }
}

// MARK: - Share

/// The same numbers as text or as a picture. Private repositories stay out unless someone lets them in.
struct RecapSheet: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var period: Period
    @State private var hidesPrivate = true
    @State private var done: String?

    var body: some View {
        let report = store.report(period, hidesPrivate: hidesPrivate), isEmpty = report.pulls.isEmpty && report.releases.isEmpty
        let card = ShareCard(report: report, who: who, dates: ShippedView.dates(report)), text = report.recap(markdown: true, dates: ShippedView.dates(report))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Share what you shipped").font(.system(size: 16, weight: .semibold))
                Spacer()
                Picker("Period", selection: $period) { ForEach(Period.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(alignment: .top, spacing: 16) {
                card.scaleEffect(0.36, anchor: .topLeading).frame(width: 432, height: 226.8, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border) }
                ScrollView { Text(isEmpty ? "Nothing to share in this time." : text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                    .frame(width: 300, height: 226.8).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border) }
            }
            Toggle(isOn: $hidesPrivate) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Leave out private repositories")
                    Text("Their names and pull requests, and their part of the numbers.").foregroundStyle(Theme.secondary)
                }
            }
            .toggleStyle(.checkbox)
            HStack(spacing: 8) {
                Text(done ?? "Nothing is posted anywhere. You paste it where you want it.").foregroundStyle(done == nil ? Theme.secondary : Theme.green)
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.cancelAction)
                Button("Save Picture…") { save(card) }.buttonStyle(DeckButton()).disabled(isEmpty)
                Menu("Copy") {
                    Button("As Markdown") { put { $0.setString(text, forType: .string) }; done = "Copied as Markdown" }
                    Button("As Plain Text") { put { $0.setString(report.recap(markdown: false, dates: ShippedView.dates(report)), forType: .string) }; done = "Copied as text" }
                    Button("As Picture") { if let png = png(card) { put { $0.setData(png, forType: .png) }; done = "Picture copied" } }
                }
                .menuStyle(.button).buttonStyle(DeckButton(kind: .go)).fixedSize().disabled(isEmpty)
            }
        }
        .padding(24).frame(width: 796)
        .onChange(of: period) { done = nil }.onChange(of: hidesPrivate) { done = nil }
    }

    private var who: String { store.accounts.filter { store.scope == nil || store.scope == $0.id }.map(\.login).joined(separator: ", ") }

    private func put(_ write: (NSPasteboard) -> Void) { NSPasteboard.general.clearContents(); write(.general) }

    private func png(_ card: ShareCard) -> Data? {
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    private func save(_ card: ShareCard) {
        guard let data = png(card) else { done = nil; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Shipped.png"
        panel.allowedContentTypes = [.png]
        panel.directoryURL = .downloadsDirectory
        guard panel.runModal() == .OK, let place = panel.url else { return }
        do { try data.write(to: place, options: .atomic); done = "Saved as \(place.lastPathComponent)" } catch { dismiss(); store.failure = DeckStore.Failure(text: "The picture could not be saved: \(error.localizedDescription)") }
    }
}

/// 1200 by 630, the size that link previews and social posts use. Always dark, so it looks the same everywhere.
struct ShareCard: View {
    let report: ShippedReport
    let who: String
    let dates: String

    /// The largest picture in the icon file. The icon that macOS hands out is a small one, and blurry at this size.
    private static let icon: Image = {
        let file = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }
        let largest = file?.representations.max { $0.pixelsWide < $1.pixelsWide }?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return largest.map { Image(decorative: $0, scale: 1) } ?? Image(nsImage: NSApp.applicationIconImage)
    }()

    var body: some View {
        let ink = Color(red: 0.94, green: 0.96, blue: 0.99), soft = Color(red: 0.57, green: 0.6, blue: 0.63), blue = Color(red: 0.27, green: 0.58, blue: 0.97)
        let top = CGFloat(max(report.slots.map(\.total).max() ?? 1, 1))
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(who).fontWeight(.semibold).foregroundStyle(ink); Spacer(); Text(dates).foregroundStyle(soft) }.font(.system(size: 28)).lineLimit(1)
            Spacer()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(report.pulls.count) merged.")
                    if !report.releases.isEmpty { Text(report.releases.count == 1 ? "1 release." : "\(report.releases.count) releases.") }
                    Text(report.repoCount == 1 ? "1 repository." : "\(report.repoCount) repositories.")
                }
                .font(.system(size: 76, weight: .semibold)).tracking(-1.5).foregroundStyle(ink).lineLimit(1)
                Spacer()
                // Large enough to read in a small preview. The icon file has an empty edge, which is not part of the layout.
                VStack(spacing: 0) {
                    Self.icon.resizable().interpolation(.high).frame(width: 240, height: 240).padding(-23)
                    Text("Made with").font(.system(size: 24)).foregroundStyle(soft).padding(.top, 14)
                    Text("Shipdeck").font(.system(size: 44, weight: .semibold)).tracking(-0.6).foregroundStyle(ink)
                }
            }
            Spacer()
            HStack(alignment: .bottom, spacing: report.slots.count > 14 ? 6 : 12) {
                ForEach(report.slots) { s in RoundedRectangle(cornerRadius: 4).fill(s.total == 0 ? soft.opacity(0.35) : blue).frame(height: max(110 * CGFloat(s.total) / top, 5)).frame(maxWidth: .infinity) }
            }
            .frame(height: 110, alignment: .bottom)
        }
        .padding(64).frame(width: 1200, height: 630).background(Color(red: 0.05, green: 0.07, blue: 0.09))
    }
}
