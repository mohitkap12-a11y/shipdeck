import AppKit
import ShipdeckCore
import SwiftUI

/// What changed, in plain words: before a restart into a new version, and once after it.
struct ReleaseSheet: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let sheet: Updates.Sheet
    @State private var isIn = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let first = releases.first, !first.summary.isEmpty {
                        Text(markdown(first.summary)).font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(releases.enumerated()), id: \.element.id) { i, release in
                        if i > 0 {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Shipdeck \(release.version)").font(.system(size: 15, weight: .semibold))
                                if !release.summary.isEmpty { Text(markdown(release.summary)).foregroundStyle(Theme.secondary) }
                            }
                            .padding(.top, 20).frame(maxWidth: .infinity, alignment: .leading).hairline(.top)
                        }
                        ForEach(release.groups) { group in GroupView(group: group) }
                        if release.groups.isEmpty, release.summary.isEmpty { Text("Small fixes.").foregroundStyle(Theme.secondary) }
                    }
                }
                .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isIn ? 1 : 0).offset(y: isIn ? 0 : 14)
            }
            .frame(height: 340).background(Theme.canvas).hairline(.top).hairline(.bottom)

            HStack(spacing: 8) {
                Link("All versions", destination: URL(string: "https://mohitkap12-a11y.github.io/shipdeck/changelog.html")!).foregroundStyle(Theme.accent)
                Spacer()
                if case .ready = sheet {
                    Button("Later") { dismiss() }.buttonStyle(DeckButton()).keyboardShortcut(.cancelAction).help("Installs when you quit Shipdeck")
                    Button("Restart to Update") { dismiss(); store.updates.restart() }.buttonStyle(DeckButton(kind: .go)).keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue") { dismiss() }.buttonStyle(DeckButton(kind: .go)).keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 540)
        .background(Theme.solidMuted).background(LetsQuit()).foregroundStyle(Theme.text).font(.system(size: 13))
        .onExitCommand { dismiss() }
        .onAppear { if Motion.isReduced || Spinner.isStill { isIn = true } else { withAnimation(Motion.enter.delay(0.12)) { isIn = true } } }
    }

    private var releases: [Release] {
        switch sheet {
        case .ready(let one): [one]
        case .whatsNew(let all): all
        }
    }

    private var title: String {
        let version = releases.first?.version ?? Updates.version
        if case .ready = sheet { return "Shipdeck \(version) is ready" }
        return "What’s new in Shipdeck \(version)"
    }

    private struct GroupView: View {
        let group: Release.Group

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(group.title).fontWeight(.semibold).foregroundStyle(Theme.secondary)
                ForEach(group.points, id: \.self) { point in
                    HStack(alignment: .top, spacing: 12) {
                        IconView(icon: look.icon).foregroundStyle(look.color).padding(.top, 1)
                        Text(markdown(point)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        private var look: (icon: Icon, color: Color) {
            switch group.title {
            case "New": (.rocket, Theme.accent)
            case "Fixed": (.check, Theme.green)
            default: (.arrow, Theme.purple)
            }
        }
    }
}

private func markdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}

/// Shows up in the toolbar only while a new version waits.
struct UpdateButton: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        let updates = store.updates
        Button { updates.check() } label: { Text(updates.ready == nil ? "Update Available" : "Restart to Update") }
            .buttonStyle(DeckButton(kind: .go))
            .help("Shipdeck \(updates.ready?.version ?? updates.found ?? "")")
            .transition(.opacity)
    }
}

/// macOS keeps an app from quitting while a sheet is open. Notes to read are no reason for that: it would also hold up
/// logging out, and the update that installs when Shipdeck quits.
private struct LetsQuit: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }
}
