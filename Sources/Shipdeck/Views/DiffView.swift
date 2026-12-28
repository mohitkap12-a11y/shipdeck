import ShipdeckCore
import SwiftUI

/// The changed files of a commit or pull request, one below the other, with line comments in place.
struct FilesView: View {
    @Environment(DeckStore.self) private var store
    let files: [FileChange]
    /// With a pull request, lines can be commented on.
    var pull: PullRequest?
    @State private var folded: Set<String> = []
    @State private var opened: Set<String> = []
    @State private var writing: Spot?

    struct Spot: Equatable { var path: String; var line: Int; var isOldSide: Bool }

    var body: some View {
        let threads = Dictionary(grouping: pull.map { store.shelf.threads["threads|\($0.id)"] ?? [] } ?? [], by: \.path)
        let drafts = Dictionary(grouping: pull.map { store.shelf.drafts[$0.id] ?? [] } ?? [], by: \.path)
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                bar(scroll)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(Array(files.enumerated()), id: \.element.id) { i, file in
                            // Folded files that follow each other are one list, without gaps.
                            let isShut = isFolded(file), above = isShut && i > 0 && isFolded(files[i - 1]), below = isShut && i + 1 < files.count && isFolded(files[i + 1])
                            SwiftUI.Section {
                                if !isShut { FileLines(file: file, pull: pull, threads: threads[file.path] ?? [], drafts: drafts[file.path] ?? [], writing: $writing) }
                                Color.clear.frame(height: below ? 0 : 14)
                            } header: { header(file, isShut, joinsAbove: above, joinsBelow: below).id(top(file)) }
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                }
            }
        }
    }

    /// Very long files start folded, as on GitHub.
    private func isFolded(_ file: FileChange) -> Bool { folded.contains(file.path) || (file.additions + file.deletions > 600 && !opened.contains(file.path)) }

    private func open(_ file: FileChange) { folded.remove(file.path); opened.insert(file.path) }
    private func toggle(_ file: FileChange) { if isFolded(file) { open(file) } else { folded.insert(file.path) } }
    /// Where a jump to the file lands. The file's own name already stands for its whole section.
    private func top(_ file: FileChange) -> String { "top of \(file.path)" }

    private func bar(_ scroll: ScrollViewProxy) -> some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(files) { f in Button("\(f.path)   +\(f.additions) −\(f.deletions)") { open(f); scroll.scrollTo(top(f), anchor: .top) } }
            } label: { HStack(spacing: 6) { IconView(icon: .file, size: 14); Text(files.count == 1 ? "1 file" : "\(files.count) files"); IconView(icon: .chevron, size: 12) } }
                .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize().help("Jump to a file")
            Text("+\(files.reduce(0) { $0 + $1.additions })").foregroundStyle(Theme.green).fontWeight(.medium)
            Text("−\(files.reduce(0) { $0 + $1.deletions })").foregroundStyle(Theme.red).fontWeight(.medium)
            Spacer()
            Button("Expand All") { folded = []; opened = Set(files.map(\.path)) }.buttonStyle(DeckButton()).disabled(!files.contains(where: isFolded)).help("Show the changes in every file")
            Button("Fold All") { folded = Set(files.map(\.path)) }.buttonStyle(DeckButton()).disabled(files.allSatisfy(isFolded)).help("Show only the names of the files")
        }
        .monospacedDigit().padding(.horizontal, 24).padding(.vertical, 10)
    }

    private func header(_ file: FileChange, _ isShut: Bool, joinsAbove: Bool, joinsBelow: Bool) -> some View {
        let up: CGFloat = joinsAbove ? 0 : 8, down: CGFloat = isShut && !joinsBelow ? 8 : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: up, bottomLeadingRadius: down, bottomTrailingRadius: down, topTrailingRadius: up)
        return HStack(spacing: 8) {
            Button { toggle(file) } label: {
                HStack(spacing: 8) {
                    IconView(icon: .chevron, size: 12).foregroundStyle(Theme.secondary).rotationEffect(.degrees(isShut ? -90 : 0))
                    Text((file.oldPath.map { "\($0) → " } ?? "") + file.path).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    if file.status == .added || file.status == .removed || file.status == .renamed { Text(file.status == .added ? "New" : file.status == .removed ? "Deleted" : "Renamed").caption() }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(isShut ? "Folded" : "Open")
            Text("+\(file.additions)").foregroundStyle(Theme.green)
            Text("−\(file.deletions)").foregroundStyle(Theme.red)
            IconButton(icon: .copy, help: "Copy path") { copy(file.path) }
        }
        .font(.system(size: 12)).monospacedDigit().padding(.leading, 12).padding(.trailing, 4).frame(height: 36)
        .background(Theme.muted, in: shape)
        // Its lower edge lies under the upper edge of the next one, so there is one line between them.
        .overlay { shape.strokeBorder(Theme.border).padding(.bottom, joinsBelow ? -1 : 0) }
        .background(Theme.canvas)
    }
}

private struct FileLines: View {
    @Environment(DeckStore.self) private var store
    let file: FileChange
    let pull: PullRequest?
    let threads: [ReviewThread]
    let drafts: [DraftComment]
    @Binding var writing: FilesView.Spot?

    /// A line's number alone is not enough: all files share one lazy stack, and with the same number in two of them it draws only one.
    private struct Row: Identifiable {
        struct ID: Hashable { let path: String; let number: Int }
        let id: ID
        let line: DiffLine
    }

    var body: some View {
        let lines = Diffs.lines(file)
        if lines.isEmpty {
            Text(file.patch == nil && file.additions + file.deletions > 0 ? "GitHub does not send changes this large." : file.status == .renamed ? "Renamed without changes." : "A binary file, or nothing to show.")
                .foregroundStyle(Theme.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).overlay { Rectangle().strokeBorder(Theme.border) }
        }
        ForEach(lines.enumerated().map { Row(id: .init(path: file.path, number: $0), line: $1) }) { row in
            let spot = spot(row.line)
            VStack(alignment: .leading, spacing: 0) {
                DiffRow(line: row.line, path: file.path, comment: pull == nil || spot == nil ? nil : { writing = spot })
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 1) }.overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 1) }
                if let pull, let spot { under(spot, pull) }
            }
        }
        ForEach(threads.filter { t in !lines.contains { matches(t, $0) } }) { thread in if let pull { ThreadCard(thread: thread, pull: pull, showsCode: true).padding(12).overlay { Rectangle().strokeBorder(Theme.border) } } }
        if !lines.isEmpty { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func spot(_ line: DiffLine) -> FilesView.Spot? {
        switch line.kind {
        case .removed: line.old.map { .init(path: file.path, line: $0, isOldSide: true) }
        case .added, .same: line.new.map { .init(path: file.path, line: $0, isOldSide: false) }
        default: nil
        }
    }

    private func matches(_ t: ReviewThread, _ line: DiffLine) -> Bool { !t.isOutdated && (t.isOldSide ? line.old == t.line && line.kind != .added : line.new == t.line && line.kind != .removed) && t.line != nil }

    @ViewBuilder private func under(_ spot: FilesView.Spot, _ pull: PullRequest) -> some View {
        let here = threads.filter { !$0.isOutdated && $0.line == spot.line && $0.isOldSide == spot.isOldSide }
        ForEach(here) { boxed(ThreadCard(thread: $0, pull: pull)) }
        ForEach(drafts.filter { $0.line == spot.line && $0.isOldSide == spot.isOldSide }) { d in
            boxed(HStack(alignment: .top, spacing: 10) {
                Text("Waits for your review").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.amber).padding(.horizontal, 7).frame(height: 20).overlay { Capsule().strokeBorder(Theme.amber.opacity(0.6)) }
                MarkdownView(d.text)
                IconButton(icon: .trash, help: "Remove") { store.removeDraft(d, pull) }
            }.padding(12).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) })
        }
        if writing == spot { boxed(LineComposer(spot: spot, pull: pull) { writing = nil }) }
    }

    private func boxed(_ content: some View) -> some View {
        content.frame(maxWidth: 860, alignment: .leading).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.muted).overlay { Rectangle().strokeBorder(Theme.border) }
    }
}

private struct LineComposer: View {
    @Environment(DeckStore.self) private var store
    let spot: FilesView.Spot
    let pull: PullRequest
    let close: () -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let draft = DraftComment(path: spot.path, line: spot.line, isOldSide: spot.isOldSide, text: text)
        Composer(
            repo: pull.repoID, text: $text, prompt: "Comment on line \(spot.line)", button: "Comment Now", isBusy: store.isPending("line|\(pull.id)"), focused: $isFocused, cancel: close,
            other: (title: "Add to Review", run: { store.addDraft(draft, pull); close() }), send: { store.comment(draft, pull) { close() } }
        )
        .onAppear { isFocused = true }
    }
}

/// One line of a diff.
struct DiffRow: View {
    let line: DiffLine
    let path: String
    var comment: (() -> Void)?
    @State private var over = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            number(line.old)
            number(line.new)
            ZStack {
                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : "").foregroundStyle(line.kind == .added ? Theme.green : Theme.red)
                if over, let comment {
                    Button(action: comment) { IconView(icon: .plus, size: 12).foregroundStyle(Theme.onAccent).frame(width: 18, height: 18).background(Theme.accentFill, in: RoundedRectangle(cornerRadius: 4)) }.buttonStyle(.plain).help("Comment on this line")
                }
            }
            .frame(width: 24, height: 20)
            Text(line.kind == .hunk || line.kind == .note ? AttributedString(line.text) : Diffs.colored(line.text, path, line.marks, line.kind == .added ? Theme.greenMark : Theme.redMark))
                .foregroundStyle(line.kind == .hunk || line.kind == .note ? Theme.secondary : Theme.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12, design: .monospaced)).frame(minHeight: 20)
        .background(wash).contentShape(Rectangle()).onHover { over = $0 }
    }

    private func number(_ n: Int?) -> some View {
        Text(n.map(String.init) ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1).frame(width: 44, alignment: .trailing).padding(.top, 3)
    }

    private var wash: Color {
        switch line.kind {
        case .added: Theme.greenWash
        case .removed: Theme.redWash
        case .hunk: Theme.muted
        default: Theme.canvas
        }
    }
}

@MainActor
enum Diffs {
    private static var parsed: [String: [DiffLine]] = [:]
    private static var colors: [String: AttributedString] = [:]
    private static var painted = ""

    static func lines(_ file: FileChange) -> [DiffLine] {
        guard let patch = file.patch, !patch.isEmpty else { return [] }
        if let hit = parsed[patch] { return hit }
        if parsed.count > 300 { parsed = [:] }
        let made = Diff.parse(patch)
        parsed[patch] = made
        return made
    }

    static func colored(_ text: String, _ path: String) -> AttributedString {
        let key = path + "\n" + text, paint = Paint.shared.coat.id
        if paint != painted { colors = [:]; painted = paint }
        if let hit = colors[key] { return hit }
        if colors.count > 20_000 { colors = [:] }
        let made = Parsed.join(Syntax.spans(text, path: path))
        colors[key] = made
        return made
    }

    /// The same, with the words that differ highlighted.
    static func colored(_ text: String, _ path: String, _ marks: [Range<Int>], _ color: Color) -> AttributedString {
        var made = colored(text, path)
        if marks.isEmpty { return made }
        let count = made.characters.count
        for mark in marks where mark.upperBound <= count {
            let start = made.index(made.startIndex, offsetByCharacters: mark.lowerBound)
            made[start..<made.index(start, offsetByCharacters: mark.count)].backgroundColor = color
        }
        return made
    }

    private static var paired: [MergeConflict: [LinePair]] = [:]

    static func pairs(_ conflict: MergeConflict) -> [LinePair] {
        if let hit = paired[conflict] { return hit }
        if paired.count > 200 { paired = [:] }
        let made = Words.pairs(conflict.ours, conflict.theirs)
        paired[conflict] = made
        return made
    }
}

// MARK: - A commit

struct CommitPage: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo.ID
    let sha: String

    var body: some View {
        let key = "commit|\(repo)|\(sha)"
        if let detail = store.shelf.commit[key] {
            let c = detail.commit
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(c.title).font(.system(size: 18, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if !c.text.isEmpty { ScrollView { MarkdownView(c.text) }.frame(maxHeight: 160).fixedSize(horizontal: false, vertical: true) }
                    HStack(spacing: 8) {
                        Badge(text: String(c.author.prefix(2)).uppercased(), color: Theme.badge(for: c.author), size: 20)
                        Text(c.author).fontWeight(.semibold)
                        Text(c.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Theme.secondary)
                        if c.isVerified { Text("Verified").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.green).padding(.horizontal, 7).frame(height: 18).overlay { Capsule().strokeBorder(Theme.green.opacity(0.6)) } }
                        Spacer()
                        ForEach(c.parents, id: \.self) { p in
                            Button { store.push(.commit(repo, p)) } label: { Text("Parent \(p.prefix(7))").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accent) }.buttonStyle(.plain)
                        }
                        Button { copy(c.sha) } label: { HStack(spacing: 6) { Text(c.sha.prefix(7)).font(.system(size: 12, design: .monospaced)); IconView(icon: .copy, size: 14) } }.buttonStyle(DeckButton()).help("Copy commit ID")
                    }
                }
                .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 12).hairline(.bottom)
                FilesView(files: detail.files)
            }
        } else { Waiting(key: key) { store.refresh() } }
    }
}

/// Shown until something has been read, and says why when it can't be.
struct Waiting: View {
    @Environment(DeckStore.self) private var store
    let key: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if let problem = store.shelf.problems[key] {
                Text(problem).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                if let account = store.signedOut(store.currentRepo) { Button("Sign In…") { store.signIn(account) }.buttonStyle(DeckButton(kind: .go)) } else { Button("Try Again", action: retry).buttonStyle(DeckButton()) }
            } else if store.isDemo { Text("Not part of the sample data.").foregroundStyle(Theme.secondary) } else { ProgressView().controlSize(.small) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
