import ShipdeckCore
import SwiftUI

extension Need {
    var icon: Icon {
        switch self {
        case .review: .eye
        case .failing: .failed
        case .conflicts: .alert
        case .changes: .review
        case .ready: .passed
        }
    }
    var color: Color {
        switch self {
        case .review: Theme.accent
        case .failing: Theme.red
        case .conflicts, .changes: Theme.amber
        case .ready: Theme.green
        }
    }
}

/// Pull requests from every repository that wait for you, grouped by the reason.
struct NeedRows: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        let all = store.needed
        ForEach(Need.allCases, id: \.self) { need in
            let mine = all.filter { $0.need == need }
            if !mine.isEmpty {
                HStack(spacing: 6) { Text(need.title).fontWeight(.semibold); Text("\(mine.count)").foregroundStyle(Theme.secondary).monospacedDigit(); Spacer() }
                    .font(.system(size: 12)).padding(.horizontal, 16).frame(height: 32).background(Theme.muted).hairline(.bottom).accessibilityAddTraits(.isHeader)
                ForEach(mine) { NeedRow(item: $0).transition(.move(edge: .top).combined(with: .opacity)) }
            }
        }
        if all.isEmpty { empty }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            if let problem = store.needsProblem {
                Text(problem).multilineTextAlignment(.center)
                Button("Try Again") { store.syncNow() }.buttonStyle(DeckButton())
            } else if store.needFacts.isEmpty {
                ProgressView().controlSize(.small)
                Text("Looking through your pull requests.")
            } else {
                IconView(icon: .passed, size: 24).foregroundStyle(Theme.green)
                Text("Nothing needs you").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Reviews, failed checks, conflicts and pull requests that are ready to merge show up here.").multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(Theme.secondary).padding(.horizontal, 24).padding(.vertical, 40).frame(maxWidth: .infinity)
    }
}

private struct NeedRow: View {
    @Environment(DeckStore.self) private var store
    let item: Needed
    @State private var over = false

    var body: some View {
        let isSelected = store.selectedPull == item.id
        RowButton(isSelected: isSelected, radius: 0) { store.select(need: item) } label: {
            HStack(alignment: .top, spacing: 10) {
                IconView(icon: item.need.icon).foregroundStyle(item.need.color).padding(.top, 1).accessibilityElement().accessibilityLabel(item.need.title)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.facts.title).fontWeight(.semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.trailing, 24)
                    (Text(item.repo.name).fontWeight(.medium).foregroundStyle(Theme.text) + Text(" #\(String(item.facts.number)) by \(item.facts.agent)")).caption().lineLimit(1)
                    Text("\(item.reason), \(Clock.ago(item.facts.updatedAt, now: store.now)) ago").caption().monospacedDigit().lineLimit(1)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
        }
        .overlay(alignment: .topTrailing) {
            IconButton(icon: .check, help: "Hide until something changes") { store.hide(item) }.opacity(over || isSelected ? 1 : 0).padding(.top, 6).padding(.trailing, 8)
        }
        .onHover { over = $0 }
        .hairline(.bottom)
        .contextMenu {
            Button("Hide Until Something Changes") { store.hide(item) }
            Button("Show in \(item.repo.name)") { if let pull = store.pull(item.id) { store.open(pull) } }
            if let pull = store.pull(item.id) { Divider(); PullMenu(pull: pull) }
        }
    }
}
