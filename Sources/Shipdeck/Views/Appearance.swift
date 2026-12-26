import AppKit
import ShipdeckCore
import SwiftUI

// MARK: - Settings

/// Theme, accent, transparency and mode, with the same choices as MacPeek Remote.
struct AppearanceSettings: View {
    @AppStorage("appearance") private var appearance = "system"
    /// The slider while it moves. The window follows when it is let go.
    @State private var dragged: Double?

    var body: some View {
        let paint = Paint.shared, theme = paint.coat.theme
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(ColorTheme.allCases) { t in ThemeTile(theme: t, isOn: t == theme) { paint.set(t) } }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            Section {
                LabeledContent("Accent") { Accents(theme: theme, key: paint.coat.accentKey) }
                LabeledContent {
                    HStack(spacing: 8) {
                        Text("Solid").font(.system(size: 11)).foregroundStyle(.secondary)
                        Slider(value: Binding { dragged ?? kept(theme) } set: { dragged = $0 }, in: 0...1) { isMoving in
                            guard !isMoving, let value = dragged else { return }
                            paint.set(transparency: value)
                            dragged = nil
                        }
                        .labelsHidden().frame(width: 170).accessibilityLabel("Transparency")
                        Text("Clear").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .disabled(isReduced)
                } label: {
                    Text("Transparency")
                    Text(isReduced ? "Off, because your Mac is set to reduce transparency" : "How much of the desktop shows through")
                }
                Picker(selection: $appearance) {
                    Text("Match System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                } label: {
                    Text("Mode")
                    if theme.isDarkOnly { Text("\(theme.title) is always dark") }
                }
                .pickerStyle(.segmented).disabled(theme.isDarkOnly)
            }
        }
        .formStyle(.grouped)
        .onChange(of: appearance) { AppInfo.applyAppearance() }
    }

    private var isReduced: Bool { !AppInfo.isSnapshot && NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    private func kept(_ theme: ColorTheme) -> Double { theme.transparency(UserDefaults.standard.object(forKey: "themeTransparency") as? Double ?? -1) }
}

/// A theme in its own colors: the light half and the dark half, or dark alone.
private struct ThemeTile: View {
    let theme: ColorTheme
    let isOn: Bool
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    if !theme.isDarkOnly { half(false) }
                    half(true)
                }
                .frame(width: 84, height: 54).clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(isOn ? Theme.accent : over ? Theme.secondary : Theme.border, lineWidth: isOn ? 2 : 1) }
                VStack(spacing: 1) {
                    Text(theme.title).font(.system(size: 12, weight: isOn ? .semibold : .medium))
                    Text(theme.caption).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .accessibilityLabel("\(theme.title) theme, \(theme.caption)").accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// A small window: sidebar, two lines and the main button.
    private func half(_ isDark: Bool) -> some View {
        let s = Shades(theme, theme.accents[0])
        func c(_ p: Pair) -> Color { Color(nsColor: .hex(p[isDark])) }
        return HStack(spacing: 0) {
            c(s.muted).frame(width: theme.isDarkOnly ? 24 : 10)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(c(s.text)).frame(height: 4).padding(.trailing, theme.isDarkOnly ? 14 : 6)
                Capsule().fill(c(s.secondary).opacity(0.7)).frame(height: 3)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3).fill(c(s.go)).frame(width: 13, height: 8)
                    Circle().fill(c(s.accent)).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(c(s.canvas))
        }
    }
}

private struct Accents: View {
    let theme: ColorTheme
    let key: String

    var body: some View {
        let own = theme.accent(key)
        HStack(spacing: 6) {
            ForEach(theme.accents) { a in dot(a, isOn: a.id == own.id) { Paint.shared.set(accent: a.key) } }
            if own.id == "custom" { dot(own, isOn: true) {} }
            Button("Custom…") { ColorPanel.shared.open(own.light) { Paint.shared.set(accent: Accent.custom($0).key) } }.controlSize(.small).padding(.leading, 4)
        }
        .fixedSize()
    }

    private func dot(_ a: Accent, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(fill(a)).frame(width: 20, height: 20).overlay { Circle().strokeBorder(.black.opacity(0.12)) }
                .padding(3).overlay { Circle().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 2) }.contentShape(Circle())
        }
        .buttonStyle(.plain).help(a.name).accessibilityLabel("\(a.name) accent").accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func fill(_ a: Accent) -> AnyShapeStyle {
        func c(_ hex: UInt32) -> Color { Color(nsColor: .hex(hex)) }
        if a.isMulticolour { return AnyShapeStyle(AngularGradient(colors: [0x3478F6, 0x34C759, 0xFF9F0A, 0xFF375F, 0x5E5CE6, 0x3478F6].map(c), center: .center)) }
        if let tile = a.tile { return AnyShapeStyle(LinearGradient(stops: [.init(color: c(tile), location: 0.5), .init(color: c(a.light), location: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
        if let second = a.second { return AnyShapeStyle(LinearGradient(colors: [c(a.dark), c(second)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
        return AnyShapeStyle(Theme.color(Pair(a.light, a.dark)))
    }
}

/// The color panel of macOS. It reports a color a moment after the last change.
@MainActor
private final class ColorPanel: NSObject {
    static let shared = ColorPanel()
    private var changed: ((UInt32) -> Void)?
    private var waiting: Task<Void, Never>?

    func open(_ first: UInt32, changed: @escaping (UInt32) -> Void) {
        let panel = NSColorPanel.shared
        // Setting the color would report it right away, as if someone had picked it.
        panel.setTarget(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = .hex(first)
        self.changed = changed
        panel.setTarget(self)
        panel.setAction(#selector(picked(_:)))
        panel.orderFront(nil)
    }

    @objc private func picked(_ panel: NSColorPanel) {
        let hex = panel.color.hexValue
        waiting?.cancel()
        waiting = Task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { changed?(hex) } }
    }
}

// MARK: - Behind the window

/// The desktop, blurred and tinted, as far as the theme lets it through. A solid theme draws nothing here.
struct WindowGround: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let coat = Paint.shared.coat
        ZStack {
            if coat.glass > 0 {
                Blur()
                GeometryReader { g in
                    let c = coat.theme.wash(scheme == .dark).map { Color(nsColor: .hex($0)) }, size = max(g.size.width, g.size.height)
                    ZStack {
                        LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [c[0], .clear], center: UnitPoint(x: 0.1, y: 0.1), startRadius: 0, endRadius: size * 0.7)
                        RadialGradient(colors: [c[1], .clear], center: UnitPoint(x: 0.95, y: 0.9), startRadius: 0, endRadius: size * 0.6)
                    }
                }
                .opacity((scheme == .dark ? 0.75 : 0.55) * min(1, coat.glass * 1.4))
            } else { Theme.solidCanvas }
        }
        .ignoresSafeArea().background(ClearWindow(isClear: coat.glass > 0)).accessibilityHidden(true)
    }
}

private struct Blur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct ClearWindow: NSViewRepresentable {
    let isClear: Bool
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.isClear = isClear }

    final class Probe: NSView {
        var isClear = false { didSet { apply() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        private func apply() {
            guard let window else { return }
            window.isOpaque = !isClear
            window.backgroundColor = isClear ? .clear : .windowBackgroundColor
        }
    }
}
