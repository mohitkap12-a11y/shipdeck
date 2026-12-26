import AppKit
import ShipdeckCore
import SwiftUI

/// The colors of the app. They come from the theme someone chose, have a light and a dark value, and follow the system.
/// Every view that uses one is drawn again when the theme changes, and keeps what was typed into it.
enum Theme {
    private static var now: Paint.Coat { Paint.shared.coat }

    static var canvas: Color { now.canvas }
    static var muted: Color { now.muted }
    /// The same two without the desktop shining through, for panels that lie on top of something.
    static var solidCanvas: Color { now.solidCanvas }
    static var solidMuted: Color { now.solidMuted }
    static var control: Color { now.control }
    static var text: Color { now.text }
    static var secondary: Color { now.secondary }
    static var border: Color { now.border }
    static var hairline: Color { now.hairline }
    static var selection: Color { now.selection }
    static let hover = color(0x818B98, 0x656C76, alpha: (0.10, 0.14))
    static var accent: Color { now.accent }
    static var accentFill: Color { now.accentFill }
    static var onAccent: Color { now.onAccent }
    static var go: Color { now.go }
    static var onGo: Color { now.onGo }

    static var green: Color { now.green }
    static let greenFill = color(0x1F883D, 0x238636)
    static var greenWash: Color { now.greenWash }
    static var amber: Color { now.amber }
    static var amberWash: Color { now.amberWash }
    /// Behind the words that differ, on the wash of the same color.
    static let amberMark = color(0xF0D98C, 0x5C430F)
    static let greenMark = color(0xABF2BC, 0x1F5A32)
    static let redMark = color(0xFFC1BA, 0x72262A)
    static var red: Color { now.red }
    static let redFill = color(0xCF222E, 0xDA3633)
    static var redWash: Color { now.redWash }
    static var tabLine: Color { now.tabLine }
    static var codeKeyword: Color { now.keyword }
    static var codeString: Color { now.string }
    static var purple: Color { now.purple }
    static var teal: Color { now.teal }
    static let purpleFill = color(0x8250DF, 0x8250DF)
    static let grayFill = color(0x59636E, 0x59636E)

    fileprivate static func color(_ light: Int, _ dark: Int, alpha: (Double, Double) = (1, 1)) -> Color { color(Pair(UInt32(light), UInt32(dark)), alpha: alpha) }

    static func color(_ pair: Pair, alpha: (Double, Double) = (1, 1)) -> Color {
        Color(nsColor: NSColor(name: nil) { look in
            let isDark = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return .hex(pair[isDark], isDark ? alpha.1 : alpha.0)
        })
    }

    /// Steady colors for the round account badges.
    static func badge(for login: String) -> Color {
        let fills = [color(0x0969DA, 0x1F6FEB), purpleFill, greenFill, color(0xBC4C00, 0xBD561D), color(0xBF3989, 0xBF4B8A)]
        let sum = login.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return fills[sum % fills.count]
    }
}

/// Holds the colors in use. It can be observed, so a change of theme redraws only what shows a color.
@Observable
final class Paint: @unchecked Sendable {
    static let shared = Paint()

    struct Coat {
        let theme: ColorTheme
        let accentKey: String
        /// From 0, solid, to 1, clear.
        let glass: Double
        /// For text whose colors are worked out once and kept.
        var id: String { theme.rawValue + accentKey }
        let canvas, muted, solidCanvas, solidMuted, control, text, secondary, border, hairline, selection, accent, accentFill, onAccent, go, onGo: Color
        let green, greenWash, amber, amberWash, red, redWash, tabLine, keyword, string, purple, teal: Color

        init(_ theme: ColorTheme, accentKey: String, glass: Double) {
            let accent = theme.accent(accentKey), s = Shades(theme, accent), isOwn = theme == .github && accent.id == "blue"
            self.theme = theme
            self.accentKey = accent.key
            self.glass = glass
            func see(_ pair: Pair, _ share: Double) -> Color { Theme.color(pair, alpha: (1 - share * glass, 1 - share * glass)) }
            canvas = see(s.canvas, 0.7); muted = see(s.muted, 0.6); solidCanvas = Theme.color(s.canvas); solidMuted = Theme.color(s.muted)
            control = Theme.color(s.control); text = Theme.color(s.text); secondary = Theme.color(s.secondary); border = Theme.color(s.border); hairline = Theme.color(s.hairline)
            selection = isOwn ? Theme.color(0x818B98, 0x656C76, alpha: (0.20, 0.26)) : Theme.color(Pair(accent.light, accent.dark), alpha: (0.14, 0.18))
            self.accent = Theme.color(s.accent); accentFill = Theme.color(s.accentFill); onAccent = Theme.color(s.onAccent); go = Theme.color(s.go); onGo = Theme.color(s.onGo)
            green = Theme.color(s.green); greenWash = Theme.color(s.greenWash); amber = Theme.color(s.amber); amberWash = Theme.color(s.amberWash); red = Theme.color(s.red); redWash = Theme.color(s.redWash)
            tabLine = isOwn ? Theme.color(0xFD8C73, 0xF78166) : Theme.color(s.accent)
            keyword = Theme.color(s.keyword); string = Theme.color(s.string); purple = Theme.color(s.purple); teal = Theme.color(s.teal)
        }
    }

    private(set) var coat = Paint.chosen()
    @ObservationIgnored private var token: NSObjectProtocol?

    private init() {
        // "Reduce transparency" in the system settings wins over any theme.
        token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
    }

    func refresh() { coat = Paint.chosen() }

    private static func chosen() -> Coat {
        let kept = UserDefaults.standard, theme = kept.string(forKey: "theme").flatMap(ColorTheme.init) ?? .github
        let glass = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency && !AppInfo.isSnapshot ? 0 : theme.transparency(kept.object(forKey: "themeTransparency") as? Double ?? -1)
        return Coat(theme, accentKey: kept.string(forKey: "themeAccent") ?? "", glass: glass)
    }

    @MainActor func set(_ theme: ColorTheme) {
        guard theme != coat.theme else { return }
        // Each theme starts with its own first accent and its own transparency.
        for key in ["themeAccent", "themeTransparency"] { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
        AppInfo.fade()
        refresh()
        AppInfo.applyAppearance()
    }

    @MainActor func set(accent key: String) {
        UserDefaults.standard.set(key, forKey: "themeAccent")
        refresh()
    }

    @MainActor func set(transparency: Double) {
        UserDefaults.standard.set((transparency * 20).rounded() / 20, forKey: "themeTransparency")
        refresh()
    }
}

extension NSColor {
    static func hex(_ value: UInt32, _ alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }
    var hexValue: UInt32 {
        let c = usingColorSpace(.sRGB) ?? self
        func byte(_ v: CGFloat) -> UInt32 { UInt32(min(max((v * 255).rounded(), 0), 255)) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}

/// Primer's motion curves. Reduce Motion turns movement into nothing at all.
enum Motion {
    static let enter = Animation.timingCurve(0.3, 0.8, 0.6, 1, duration: 0.28)
    static let move = Animation.timingCurve(0.6, 0, 0.2, 1, duration: 0.45)
    static let quick = Animation.easeOut(duration: 0.15)

    @MainActor static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    @MainActor static func run(_ animation: Animation, _ change: () -> Void) {
        if isReduced { change() } else { withAnimation(animation, change) }
    }
}

// MARK: - States

struct Look {
    var icon: Icon
    var color: Color
    var wash: Color
    var spins = false
}

extension CheckState {
    var look: Look {
        switch self {
        case .passed: Look(icon: .passed, color: Theme.green, wash: Theme.greenWash)
        case .failed: Look(icon: .failed, color: Theme.red, wash: Theme.redWash)
        case .running: Look(icon: .sync, color: Theme.amber, wash: Theme.amberWash, spins: true)
        case .waiting: Look(icon: .waiting, color: Theme.secondary, wash: Theme.hover)
        case .skipped: Look(icon: .skipped, color: Theme.secondary, wash: Theme.hover)
        case .cancelled: Look(icon: .cancelled, color: Theme.secondary, wash: Theme.hover)
        }
    }
}

extension PullState {
    var icon: Icon {
        switch self {
        case .open: .pull
        case .draft: .draft
        case .merged: .merged
        case .closed: .closed
        }
    }
    var color: Color {
        switch self {
        case .open: Theme.green
        case .draft: Theme.secondary
        case .merged: Theme.purple
        case .closed: Theme.red
        }
    }
    var fill: Color {
        switch self {
        case .open: Theme.greenFill
        case .draft: Theme.grayFill
        case .merged: Theme.purpleFill
        case .closed: Theme.redFill
        }
    }
}

extension DeckEvent.Kind {
    var look: (icon: Icon, color: Color) {
        switch self {
        case .pullOpened: (.pull, Theme.green)
        case .pullMerged: (.merged, Theme.purple)
        case .pullClosed: (.closed, Theme.red)
        case .runStarted: (.sync, Theme.amber)
        case .runPassed: (.passed, Theme.green)
        case .runFailed: (.failed, Theme.red)
        case .runCancelled: (.cancelled, Theme.secondary)
        case .shipped: (.rocket, Theme.green)
        case .shipStopped: (.failed, Theme.red)
        }
    }
}

extension Insight.Severity {
    var color: Color {
        switch self {
        case .urgent: Theme.red
        case .worth: Theme.amber
        case .minor: Theme.secondary
        }
    }
    var icon: Icon { self == .minor ? .tasks : .alert }
}

// MARK: - Icons

struct IconShape: Shape {
    let icon: Icon

    private static var cache: [Icon: Path] = [:]
    private static let lock = NSLock()

    func path(in rect: CGRect) -> Path {
        let base = Self.lock.withLock { () -> Path in
            if let hit = Self.cache[icon] { return hit }
            let made = Self.parse(icon.path)
            Self.cache[icon] = made
            return made
        }
        let scale = min(rect.width, rect.height) / 16
        return base.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }

    private static func parse(_ text: String) -> Path {
        var path = Path()
        for part in text.split(separator: " ") {
            guard let command = part.first else { continue }
            let n = part.dropFirst().split(separator: ",").compactMap { Double($0) }
            switch command {
            case "M" where n.count == 2: path.move(to: CGPoint(x: n[0], y: n[1]))
            case "L" where n.count == 2: path.addLine(to: CGPoint(x: n[0], y: n[1]))
            case "C" where n.count == 6:
                path.addCurve(to: CGPoint(x: n[4], y: n[5]), control1: CGPoint(x: n[0], y: n[1]), control2: CGPoint(x: n[2], y: n[3]))
            case "Z": path.closeSubpath()
            default: break
            }
        }
        return path
    }
}

struct IconView: View {
    let icon: Icon
    var size: CGFloat = 16

    var body: some View {
        IconShape(icon: icon).fill(style: FillStyle(eoFill: false)).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A state icon. Running ones turn, drawn by the window server so they cost no CPU here.
struct StateIcon: View {
    let state: CheckState
    var size: CGFloat = 16

    var body: some View {
        Group {
            if state == .running {
                RunningIcon(size: size)
            } else {
                IconView(icon: state.look.icon, size: size).foregroundStyle(state.look.color)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(state.label)
    }
}

struct RunningIcon: View {
    var size: CGFloat = 16

    var body: some View {
        if Spinner.isStill {
            Circle().trim(from: 0, to: 0.74).stroke(Theme.amber, lineWidth: size * 0.135).rotationEffect(.degrees(-60)).padding(size * 0.13).frame(width: size, height: size)
        } else {
            Spinner().frame(width: size, height: size)
        }
    }
}

struct Spinner: NSViewRepresentable {
    var color: NSColor = NSColor(Theme.amber)

    /// Set while screenshots are taken: a layer that turns would not show up in them.
    @MainActor static var isStill = false

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.color = color }

    final class RingView: NSView {
        var color: NSColor = .systemOrange { didSet { recolor() } }
        private let ring = CAShapeLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            ring.fillColor = nil
            ring.lineCap = .butt
            layer?.addSublayer(ring)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not used") }

        override func layout() {
            super.layout()
            let side = min(bounds.width, bounds.height), line = side * 0.135
            ring.frame = bounds
            ring.lineWidth = line
            ring.path = CGPath(ellipseIn: bounds.insetBy(dx: line / 2 + side * 0.06, dy: line / 2 + side * 0.06), transform: nil)
            ring.strokeEnd = 0.74
            turn()
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); recolor(); turn() }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); recolor() }

        private func recolor() {
            effectiveAppearance.performAsCurrentDrawingAppearance { ring.strokeColor = color.cgColor }
        }
        private func turn() {
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { ring.removeAllAnimations(); return }
            guard ring.animation(forKey: "turn") == nil else { return }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 1.1
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            ring.add(spin, forKey: "turn")
        }
    }
}

// MARK: - Buttons and small parts

struct DeckButton: ButtonStyle {
    enum Kind { case plain, go, risk }
    var kind: Kind = .plain
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, isEnabled: isEnabled)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let isEnabled: Bool
        @State private var over = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .foregroundStyle(kind == .plain ? Theme.text : kind == .go ? Theme.onGo : .white)
                .background(fill, in: RoundedRectangle(cornerRadius: 6))
                .overlay { if kind == .plain { RoundedRectangle(cornerRadius: 6).strokeBorder(over ? Theme.secondary : Theme.border) } }
                .brightness(configuration.isPressed ? -0.08 : over && kind != .plain ? 0.05 : 0)
                .offset(y: configuration.isPressed ? 1 : 0)
                .opacity(isEnabled ? 1 : 0.55)
                .contentShape(Rectangle())
                .onHover { over = $0 }
        }
        private var fill: Color {
            switch kind {
            case .plain: Theme.control
            case .go: Theme.go
            case .risk: Theme.redFill
            }
        }
    }
}

/// Shows what only a pointer brings out, for screenshots.
private struct ShowsHover: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var showsHover: Bool { get { self[ShowsHover.self] } set { self[ShowsHover.self] = newValue } } }

struct IconButton: View {
    let icon: Icon
    let help: String
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            IconView(icon: icon)
                .foregroundStyle(over ? Theme.text : Theme.secondary)
                .frame(width: 28, height: 28)
                .background(over ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A list row that highlights on hover and when selected.
struct RowButton<Label: View>: View {
    var isSelected = false
    var radius: CGFloat = 6
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var over = false

    var body: some View {
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isSelected ? Theme.selection : over ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: radius))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var size: CGFloat = 24

    var body: some View {
        Text(text).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(color, in: Circle()).accessibilityHidden(true)
    }
}

/// One segment for each job, filled as far as it got.
struct SegmentBar: View {
    struct Part: Hashable { var progress: Double; var state: CheckState }
    let parts: [Part]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.selection)
                        Capsule().fill(part.state.look.color).frame(width: g.size.width * part.progress)
                    }
                }
                .animation(Motion.isReduced ? nil : .easeInOut(duration: 0.6), value: part)
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Redraws its content on a clock: often while something runs, rarely when nothing does.
struct Ticking<Content: View>: View {
    var isLive: Bool
    @ViewBuilder let content: (Date) -> Content
    @Environment(DeckStore.self) private var store

    var body: some View {
        if let frozen = store.frozenNow {
            content(frozen)
        } else {
            TimelineView(.periodic(from: .now, by: isLive ? 1 : 20)) { content($0.date) }
        }
    }
}

extension View {
    func hairline(_ edge: Edge) -> some View {
        overlay(alignment: edge == .bottom ? .bottom : edge == .top ? .top : edge == .leading ? .leading : .trailing) {
            Rectangle().fill(Theme.hairline)
                .frame(width: edge == .leading || edge == .trailing ? 1 : nil, height: edge == .top || edge == .bottom ? 1 : nil)
                .allowsHitTesting(false)
        }
    }

    func caption() -> some View { font(.system(size: 12)).foregroundStyle(Theme.secondary) }
}
