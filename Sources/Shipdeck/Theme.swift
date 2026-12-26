import AppKit
import ShipdeckCore
import SwiftUI

/// Colors from GitHub's Primer system. Each one has a light and a dark value and follows the system.
enum Theme {
    static let canvas = color(0xFFFFFF, 0x0D1117)
    static let muted = color(0xF6F8FA, 0x151B23)
    static let control = color(0xF6F8FA, 0x212830)
    static let text = color(0x1F2328, 0xF0F6FC)
    static let secondary = color(0x59636E, 0x9198A1)
    static let border = color(0xD1D9E0, 0x3D444D)
    static let hairline = color(0xE2E7EC, 0x2A313A)
    static let selection = color(0x818B98, 0x656C76, alpha: (0.20, 0.26))
    static let hover = color(0x818B98, 0x656C76, alpha: (0.10, 0.14))
    static let accent = color(0x0969DA, 0x4493F8)
    static let accentFill = color(0x0969DA, 0x1F6FEB)

    static let green = color(0x1A7F37, 0x3FB950)
    static let greenFill = color(0x1F883D, 0x238636)
    static let greenWash = color(0xDAFBE1, 0x12261E)
    static let amber = color(0x9A6700, 0xD29922)
    static let amberWash = color(0xFFF8C5, 0x272115)
    /// Behind the words that differ, on the wash of the same color.
    static let amberMark = color(0xF0D98C, 0x5C430F)
    static let greenMark = color(0xABF2BC, 0x1F5A32)
    static let redMark = color(0xFFC1BA, 0x72262A)
    static let red = color(0xD1242F, 0xF85149)
    static let redFill = color(0xCF222E, 0xDA3633)
    static let redWash = color(0xFFEBE9, 0x25171C)
    static let tabLine = color(0xFD8C73, 0xF78166)
    static let codeKeyword = color(0xCF222E, 0xFF7B72)
    static let codeString = color(0x0A3069, 0xA5D6FF)
    static let purple = color(0x8250DF, 0xAB7DF8)
    static let teal = color(0x0B7F86, 0x39C5CF)
    static let purpleFill = color(0x8250DF, 0x8250DF)
    static let grayFill = color(0x59636E, 0x59636E)

    private static func color(_ light: Int, _ dark: Int, alpha: (Double, Double) = (1, 1)) -> Color {
        Color(nsColor: NSColor(name: nil) { look in
            let isDark = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: isDark ? alpha.1 : alpha.0
            )
        })
    }

    /// Steady colors for the round account badges.
    static func badge(for login: String) -> Color {
        let fills = [accentFill, purpleFill, greenFill, color(0xBC4C00, 0xBD561D), color(0xBF3989, 0xBF4B8A)]
        let sum = login.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return fills[sum % fills.count]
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
                .foregroundStyle(kind == .plain ? Theme.text : .white)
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
            case .go: Theme.greenFill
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
