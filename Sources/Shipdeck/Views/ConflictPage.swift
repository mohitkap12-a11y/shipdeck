import ShipdeckCore
import SwiftUI

/// Settles the conflicts between a pull request's branch and its base, file by file, and writes the merge commit.
struct ConflictPage: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest

    var body: some View {
        let key = "merge|\(pull.id)"
        Group {
            if let session = store.shelf.merges[pull.id] {
                VStack(spacing: 0) {
                    header(session)
                    if session.plan.branchSHA != pull.headSHA, !store.isDemo { outdated }
                    HStack(spacing: 0) {
                        FileList(session: session).frame(width: 260)
                        Rectangle().fill(Theme.hairline).frame(width: 1)
                        if let file = session.current { FileConflicts(session: session, file: file).id(file.id).frame(maxWidth: .infinity) } else { clean(session) }
                    }
                    .frame(maxHeight: .infinity)
                }
            } else if store.shelf.problems[key] != nil || store.isDemo {
                Waiting(key: key) { store.restartMerge(pull) }
            } else {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Comparing \(pull.branch) with \(pull.base)…").foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: store.shelf.plans[key], initial: true) { _, plan in
            if let plan, store.shelf.merges[pull.id]?.plan != plan { store.shelf.merges[pull.id] = MergeSession(plan) }
        }
    }

    private func header(_ session: MergeSession) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                (Text("Resolve conflicts") + Text(" #\(String(pull.number))").foregroundStyle(Theme.secondary).fontWeight(.regular)).font(.system(size: 18, weight: .semibold))
                (Text("Merging ") + Text(session.plan.base).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accent) + Text(" into ") + Text(session.plan.branch).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accent))
                    .foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            let done = session.done, total = session.total, busy = store.isPending("resolve|\(pull.id)")
            if total > 0 {
                HStack(spacing: 10) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.selection)
                        Capsule().fill(Theme.green).frame(width: 120 * CGFloat(done) / CGFloat(total))
                    }
                    .frame(width: 120, height: 5).animation(Motion.isReduced ? nil : Motion.enter, value: done)
                    Text("\(done) of \(total) decided").foregroundStyle(Theme.secondary).monospacedDigit().fixedSize()
                }
            }
            Button(busy ? "Committing…" : "Commit Merge…") { store.askCommitMerge(session, pull) }.buttonStyle(DeckButton(kind: .go)).disabled(busy || done < total)
        }
        .padding(.horizontal, 24).padding(.vertical, 14).hairline(.bottom)
    }

    private var outdated: some View {
        HStack(spacing: 10) {
            IconView(icon: .alert).foregroundStyle(Theme.amber)
            Text("Someone pushed to \(pull.branch) since you started. Your decisions no longer fit.")
            Spacer()
            Button("Start Again") { store.restartMerge(pull) }.buttonStyle(DeckButton())
        }
        .padding(.horizontal, 24).padding(.vertical, 8).background(Theme.amberWash).hairline(.bottom)
    }

    private func clean(_ session: MergeSession) -> some View {
        VStack(spacing: 8) {
            IconView(icon: .passed, size: 28).foregroundStyle(Theme.green)
            Text("Nothing left to decide").font(.system(size: 15, weight: .semibold))
            Text("The two branches fit together. Commit the merge to bring \(session.plan.branch) up to date.").foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FileList: View {
    let session: MergeSession
    @State private var showsCombined = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Conflicts").fontWeight(.semibold).padding(.horizontal, 10).padding(.bottom, 6)
                ForEach(session.plan.conflicts) { file in
                    let total = MergeSession.open(in: file).count, done = session.decided(file)
                    RowButton(isSelected: session.current?.id == file.id) { session.file = file.path } label: {
                        HStack(alignment: .top, spacing: 8) {
                            IconView(icon: done == total ? .passed : .alert).foregroundStyle(done == total ? Theme.green : Theme.amber).padding(.top, 1).contentTransition(.opacity)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.path.split(separator: "/").last ?? "").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Text(file.path.split(separator: "/").dropLast().joined(separator: "/")).caption().lineLimit(1).truncationMode(.head)
                            }
                            Spacer(minLength: 4)
                            Text("\(done)/\(total)").caption().monospacedDigit()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                    }
                    .help(file.path)
                }
                if !session.plan.combined.isEmpty {
                    Button { Motion.run(Motion.quick) { showsCombined.toggle() } } label: {
                        HStack(spacing: 6) {
                            IconView(icon: .chevron, size: 11).rotationEffect(.degrees(showsCombined ? 0 : -90))
                            Text(session.plan.combined.count == 1 ? "1 file combined by itself" : "\(session.plan.combined.count) files combined by themselves").multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(Theme.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.horizontal, 10).padding(.top, 14)
                    if showsCombined { ForEach(session.plan.combined, id: \.self) { Text($0).caption().lineLimit(1).truncationMode(.head).padding(.horizontal, 27).padding(.top, 3).help($0) } }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct FileConflicts: View {
    let session: MergeSession
    let file: ConflictFile
    @State private var at = 0

    var body: some View {
        switch file.kind {
        case .text(let parts, _): text(parts)
        case .deleted(let byOurs, _, let words): choice(deletedBy: byOurs, words)
        case .whole: choice(deletedBy: nil, nil)
        }
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(file.path).font(.system(size: 12.5, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.head).textSelection(.enabled)
            if let old = file.oldPath { Text("Was \(old)").caption().lineLimit(1).truncationMode(.head) }
        }
    }

    // MARK: Text

    private func text(_ parts: [MergePart]) -> some View {
        let open = MergeSession.open(in: file)
        return ScrollViewReader { scroll in
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    name
                    Spacer()
                    if open.count > 1 {
                        Text("\(min(at, open.count - 1) + 1) of \(open.count)").caption().monospacedDigit()
                        Button("Previous") { move(-1, open, scroll) }.buttonStyle(DeckButton()).disabled(at == 0)
                        Button("Next") { move(1, open, scroll) }.buttonStyle(DeckButton()).disabled(at >= open.count - 1)
                    }
                    Menu {
                        Button("Use \(session.plan.branch) for the whole file") { session.setAll(.ours, file) }
                        Button("Use \(session.plan.base) for the whole file") { session.setAll(.theirs, file) }
                        Divider()
                        Button("Undo all decisions in this file") { for part in open { session.set(nil, file, part) } }
                    } label: { IconView(icon: .more) }.menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize().help("Decide for the whole file")
                }
                .padding(.horizontal, 20).frame(minHeight: 48).hairline(.bottom)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                            switch part {
                            case .same(let lines): Agreed(lines: lines, path: file.path, isFirst: i == 0, isLast: i == parts.count - 1).id(i)
                            case .conflict(let conflict): Question(session: session, file: file, part: i, conflict: conflict) { next(after: i, open, scroll) }.id(i)
                            }
                        }
                    }
                    .padding(20)
                }
                .onAppear { if let first = open.first(where: { session.pick(file, $0) == nil }) ?? open.first { at = open.firstIndex(of: first) ?? 0; scroll.scrollTo(first, anchor: .center) } }
            }
        }
    }

    private func move(_ by: Int, _ open: [Int], _ scroll: ScrollViewProxy) {
        at = min(max(at + by, 0), open.count - 1)
        withAnimation(Motion.isReduced ? nil : Motion.enter) { scroll.scrollTo(open[at], anchor: .center) }
    }

    /// After a decision, on to the next open question: in this file, then in the next one.
    private func next(after part: Int, _ open: [Int], _ scroll: ScrollViewProxy) {
        if let next = open.first(where: { $0 > part && session.pick(file, $0) == nil }) ?? open.first(where: { session.pick(file, $0) == nil }) {
            at = open.firstIndex(of: next) ?? at
            withAnimation(Motion.isReduced ? nil : Motion.move) { scroll.scrollTo(next, anchor: .center) }
        } else if let other = session.plan.conflicts.first(where: { session.result($0) == nil }) {
            Task { try? await Task.sleep(for: .milliseconds(450)); session.file = other.path }
        }
    }

    // MARK: Whole files

    private func choice(deletedBy byOurs: Bool?, _ words: String?) -> some View {
        let plan = session.plan, side = session.sides[file.path]
        return VStack(spacing: 0) {
            HStack { name; Spacer() }.padding(.horizontal, 20).frame(minHeight: 48).hairline(.bottom)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(question(byOurs)).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        option(byOurs == nil ? "Use \(plan.branch)" : byOurs! ? "Delete the File" : "Keep the File", side == true) { session.set(side: true, file) }
                        option(byOurs == nil ? "Use \(plan.base)" : byOurs! ? "Keep the File" : "Delete the File", side == false) { session.set(side: false, file) }
                    }
                    if let words, !words.isEmpty { Agreed(lines: words.components(separatedBy: "\n"), path: file.path, isFirst: true, isLast: false).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) } }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func question(_ byOurs: Bool?) -> String {
        let plan = session.plan
        guard let byOurs else { return "Both branches changed this file, and it is not text. Which version should stay?" }
        let gone = byOurs ? plan.branch : plan.base, kept = byOurs ? plan.base : plan.branch
        if let other = file.otherPath { return "\(kept) moved the file here, \(gone) moved it to \(other)." }
        if file.oldPath != nil { return "\(kept) moved the file here, \(gone) deleted it." }
        return "\(kept) changed this file, \(gone) deleted it."
    }

    private func option(_ title: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 6) { if isOn { IconView(icon: .check, size: 14) }; Text(title) } }.buttonStyle(DeckButton(kind: isOn ? .go : .plain))
    }
}

/// Lines both sides agree on. Long stretches are folded.
private struct Agreed: View {
    let lines: [String]
    let path: String
    let isFirst: Bool
    let isLast: Bool
    @State private var isOpen = false

    var body: some View {
        let head = isFirst ? 0 : 4, tail = isLast ? 0 : 4
        VStack(alignment: .leading, spacing: 0) {
            if isOpen || lines.count <= head + tail + 3 {
                CodeLines(lines: lines, path: path)
            } else {
                CodeLines(lines: Array(lines.prefix(head)), path: path)
                Button { isOpen = true } label: {
                    HStack(spacing: 8) { IconView(icon: .expand, size: 12); Text("Show \(lines.count - head - tail) lines"); Spacer() }
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.horizontal, 12).frame(height: 28).background(Theme.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                CodeLines(lines: Array(lines.suffix(tail)), path: path)
            }
        }
    }
}

private struct CodeLines: View {
    let lines: [String]
    let path: String

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? AttributedString(" ") : Diffs.colored(line, path)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A line of code with a wash when it differs from the other version, and a stronger color on the words that do.
private struct Marked: View {
    let line: MarkedLine
    let path: String
    let isMarked: Bool

    var body: some View {
        Text(line.text.isEmpty ? AttributedString(" ") : Diffs.colored(line.text, path, line.marks, Theme.amberMark)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(isMarked ? Theme.amberWash : .clear)
    }
}

/// One conflict: both versions side by side, and the result once it is decided.
private struct Question: View {
    let session: MergeSession
    let file: ConflictFile
    let part: Int
    let conflict: MergeConflict
    let decided: () -> Void
    @State private var draft: String?
    @State private var showsBefore = false

    var body: some View {
        let pick = session.pick(file, part)
        VStack(alignment: .leading, spacing: 0) {
            if let draft { editor(draft) } else if let pick { result(pick) } else { versions }
        }
        .background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(draft != nil ? Theme.accent : pick == nil ? Theme.amber : Theme.green) }
        .padding(.vertical, 8)
        .animation(Motion.isReduced ? nil : Motion.enter, value: pick)
    }

    private var versions: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                heading(session.plan.branch, .ours)
                Rectangle().fill(Theme.border).frame(width: 1)
                heading(session.plan.base, .theirs)
            }
            .frame(height: 44).background(Theme.muted).hairline(.bottom)
            // Matching lines sit next to each other, and what differs between them is highlighted.
            LazyVStack(spacing: 0) {
                ForEach(Array(Diffs.pairs(conflict).enumerated()), id: \.offset) { i, pair in
                    HStack(alignment: .top, spacing: 0) {
                        cell(pair.left, pair.isSame, isEmpty: conflict.ours.isEmpty && i == 0)
                        Rectangle().fill(Theme.border).frame(width: 1)
                        cell(pair.right, pair.isSame, isEmpty: conflict.theirs.isEmpty && i == 0)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if showsBefore {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Before both changes").caption().padding(.horizontal, 12).padding(.vertical, 6)
                    ForEach(Array(Words.touched(conflict.before, by: [conflict.ours, conflict.theirs]).enumerated()), id: \.offset) { _, item in
                        Marked(line: item.line, path: file.path, isMarked: item.isTouched)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).background(Theme.muted).hairline(.top)
            }
            HStack(spacing: 8) {
                Menu("Use Both") {
                    Button("\(session.plan.branch) first") { choose(.both(oursFirst: true)) }
                    Button("\(session.plan.base) first") { choose(.both(oursFirst: false)) }
                }
                .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize()
                Button("Write It Yourself") { draft = (conflict.ours + conflict.theirs).joined(separator: "\n") }.buttonStyle(DeckButton())
                Spacer()
                if !conflict.before.isEmpty { Button(showsBefore ? "Hide Original" : "Show Original") { showsBefore.toggle() }.buttonStyle(DeckButton()) }
            }
            .padding(10).background(Theme.muted).hairline(.top)
        }
    }

    private func heading(_ name: String, _ pick: MergeSession.Pick) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Button("Use This") { choose(pick) }.buttonStyle(DeckButton(kind: .go))
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func cell(_ line: MarkedLine?, _ isSame: Bool, isEmpty: Bool) -> some View {
        if let line {
            Marked(line: line, path: file.path, isMarked: !isSame)
        } else {
            Text(isEmpty ? "Nothing here. These lines are removed." : " ").font(.system(size: 12)).italic().foregroundStyle(Theme.secondary)
                .padding(.horizontal, 12).padding(.vertical, 2).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Theme.muted.opacity(0.5))
        }
    }

    @ViewBuilder private func lines(_ text: [String]) -> some View {
        if text.isEmpty { Text("Nothing here. These lines are removed.").italic().foregroundStyle(Theme.secondary).padding(12) } else { CodeLines(lines: text, path: file.path).padding(.vertical, 6) }
    }

    private func result(_ pick: MergeSession.Pick) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                IconView(icon: .check, size: 14).foregroundStyle(Theme.green)
                Text(title(pick)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Edit") { draft = MergeSession.lines(pick, conflict).joined(separator: "\n") }.buttonStyle(DeckButton())
                Button("Change") { session.set(nil, file, part) }.buttonStyle(DeckButton())
            }
            .padding(.leading, 12).padding(.trailing, 8).frame(height: 44).background(Theme.greenWash).hairline(.bottom)
            lines(MergeSession.lines(pick, conflict))
        }
    }

    private func title(_ pick: MergeSession.Pick) -> String {
        switch pick {
        case .ours: "Using \(session.plan.branch)"
        case .theirs: "Using \(session.plan.base)"
        case .both(let oursFirst): "Using both, \(oursFirst ? session.plan.branch : session.plan.base) first"
        case .custom: "Your version"
        }
    }

    private func editor(_ text: String) -> some View {
        VStack(spacing: 0) {
            TextEditor(text: Binding { draft ?? "" } set: { draft = $0 }).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).padding(8)
                .frame(height: min(max(CGFloat(text.split(separator: "\n", omittingEmptySubsequences: false).count) * 17 + 40, 120), 460))
            HStack(spacing: 8) {
                Text("This text replaces both versions.").caption()
                Spacer()
                Button("Cancel") { draft = nil }.buttonStyle(DeckButton())
                Button("Use This Text") {
                    let words = draft ?? ""
                    draft = nil
                    choose(.custom(words.isEmpty ? [] : words.components(separatedBy: "\n")))
                }
                .buttonStyle(DeckButton(kind: .go))
            }
            .padding(10).background(Theme.muted).hairline(.top)
        }
    }

    private func choose(_ pick: MergeSession.Pick) {
        session.set(pick, file, part)
        decided()
    }
}
