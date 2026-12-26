import Foundation

/// 0xRRGGBB for light and for dark windows.
public struct Pair: Hashable, Sendable {
    public var light: UInt32
    public var dark: UInt32
    public init(_ light: UInt32, _ dark: UInt32) { self.light = light; self.dark = dark }
    public subscript(isDark: Bool) -> UInt32 { isDark ? dark : light }
}

/// The looks of the app. The first one follows GitHub. The other four, with their accents, are the ones in MacPeek and MacPeek Remote.
public enum ColorTheme: String, CaseIterable, Identifiable, Sendable {
    case github, liquidGlass, bento, aurora, graphite

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .github: "GitHub"
        case .liquidGlass: "Liquid Glass"
        case .bento: "Bento"
        case .aurora: "Aurora"
        case .graphite: "Graphite"
        }
    }
    public var caption: String {
        switch self {
        case .github: "Default"
        case .liquidGlass: "Translucent"
        case .bento: "Warm paper"
        case .aurora: "Dark glass"
        case .graphite: "Solid, pro"
        }
    }

    public var isDarkOnly: Bool { self == .aurora || self == .graphite }

    /// From 0, solid, to 1, clear.
    public var usualTransparency: Double { self == .liquidGlass || self == .aurora ? 0.25 : 0 }
    public func transparency(_ chosen: Double) -> Double { chosen < 0 ? usualTransparency : min(chosen, 1) }

    public var accents: [Accent] {
        switch self {
        case .github:
            [
                Accent("blue", "Blue", 0x0969DA, 0x4493F8), Accent("purple", "Purple", 0x8250DF, 0xAB7DF8), Accent("teal", "Teal", 0x0B7F86, 0x39C5CF),
                Accent("orange", "Orange", 0xBC4C00, 0xDB6D28), Accent("pink", "Pink", 0xBF3989, 0xDB61A2),
            ]
        case .liquidGlass:
            [
                Accent("blue", "Blue", 0x3478F6, 0x4A90FF), Accent("indigo", "Indigo", 0x5E5CE6, 0x8584FF), Accent("teal", "Teal", 0x30B0C7, 0x40C8E0), Accent("green", "Green", 0x34C759, 0x30D158),
                Accent("orange", "Orange", 0xFF9F0A, 0xFF9F0A), Accent("pink", "Pink", 0xFF375F, 0xFF6482), Accent("multicolour", "Multicolour", 0x3478F6, 0x4A90FF, isMulticolour: true),
            ]
        case .bento:
            [
                Accent("sky", "Sky", 0x3456C9, 0xB4C6FF, tile: 0xD9E4FF), Accent("peach", "Peach", 0xC2410C, 0xFCC79A, tile: 0xFDE3C8), Accent("mint", "Mint", 0x15803D, 0x9EDDBA, tile: 0xD6F0E2),
                Accent("butter", "Butter", 0xA16207, 0xF5D774, tile: 0xFBECB8), Accent("rose", "Rose", 0xBE123C, 0xF7A8B8, tile: 0xFBD5DC), Accent("sage", "Sage", 0x4D7C0F, 0xC5DD94, tile: 0xE4EFC9),
                Accent("ink", "Ink", 0x1D1B16, 0xECE8DF, tile: 0xECE8DF),
            ]
        case .aurora:
            [
                Accent("pinkCyan", "Pink→Cyan", 0xE0367F, 0xFF5FA2, second: 0x36D6FF), Accent("violetBlue", "Violet→Blue", 0x7C5CE0, 0xA78BFA, second: 0x3B82F6), Accent("sunrise", "Sunrise", 0xE8820A, 0xFF9F0A, second: 0xFF375F),
                Accent("lagoon", "Lagoon", 0x0F9488, 0xA3E635, second: 0x14B8A6), Accent("ember", "Ember", 0xE11D48, 0xFDE047, second: 0xF43F5E), Accent("ice", "Ice", 0x0891B2, 0x67E8F9, second: 0xFFFFFF),
            ]
        case .graphite:
            [
                Accent("teal", "Teal", 0x0F9488, 0x2DD4BF), Accent("amber", "Amber", 0xB45309, 0xF59E0B), Accent("lime", "Lime", 0x4D7C0F, 0xA3E635),
                Accent("sky", "Sky", 0x0369A1, 0x38BDF8), Accent("coral", "Coral", 0xE11D48, 0xFB7185), Accent("mono", "Mono", 0x3F3F46, 0xE5E5E5),
            ]
        }
    }

    /// `key` is the name of an accent, or #RRGGBB for one's own color.
    public func accent(_ key: String) -> Accent {
        if key.hasPrefix("#"), key.count == 7, let hex = UInt32(key.dropFirst(), radix: 16) { return .custom(hex) }
        return accents.first { $0.id == key } ?? accents[0]
    }

    /// Soft fields of color behind a window that is not solid.
    public func wash(_ isDark: Bool) -> [UInt32] { neutrals(isDark).wash }

    fileprivate struct Neutrals { var ground, card, border, hairline, muted, text: UInt32; var wash: [UInt32] }
    fileprivate func neutrals(_ isDark: Bool) -> Neutrals {
        switch (self, isDark) {
        case (.github, false): Neutrals(ground: 0xF6F8FA, card: 0xFFFFFF, border: 0xD1D9E0, hairline: 0xE2E7EC, muted: 0x59636E, text: 0x1F2328, wash: [0xB6D7FF, 0xD9C8FF, 0xBFEBD0])
        case (.github, true): Neutrals(ground: 0x0D1117, card: 0x151B23, border: 0x3D444D, hairline: 0x2A313A, muted: 0x9198A1, text: 0xF0F6FC, wash: [0x16305C, 0x35215F, 0x123A2A])
        case (.bento, false): Neutrals(ground: 0xF3EEE4, card: 0xFBF9F4, border: 0xE2DACA, hairline: 0xEBE4D5, muted: 0x655E51, text: 0x1D1B16, wash: [0xD9E4FF, 0xFDE3C8, 0xD6F0E2])
        case (.bento, true): Neutrals(ground: 0x181713, card: 0x23211C, border: 0x36332C, hairline: 0x2B2924, muted: 0xADA696, text: 0xECE8DF, wash: [0x23304F, 0x4A3322, 0x1F3B2C])
        case (.aurora, true): Neutrals(ground: 0x090A13, card: 0x161727, border: 0x2B2C47, hairline: 0x202136, muted: 0xA9ABC7, text: 0xF1F1FA, wash: [0x3B1D6E, 0x07080F, 0x0E4A63])
        case (.graphite, true): Neutrals(ground: 0x121316, card: 0x181A1E, border: 0x26282D, hairline: 0x1D1F23, muted: 0xA1A1AA, text: 0xEDEDF0, wash: [0x1D1F23, 0x121316, 0x181A1E])
        case (.liquidGlass, true): Neutrals(ground: 0x111218, card: 0x1C1D25, border: 0x2D2E38, hairline: 0x24252D, muted: 0xA3A3B0, text: 0xF2F2F7, wash: [0x2B3A78, 0x5A2646, 0x1A4F48])
        case (_, false): Neutrals(ground: 0xF3F4FA, card: 0xFFFFFF, border: 0xE1E2EA, hairline: 0xEBECF1, muted: 0x5B5B6B, text: 0x1B1B24, wash: [0xA9C4FF, 0xF7C2DA, 0xC7F3E6])
        }
    }
}

public struct Accent: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var light: UInt32
    public var dark: UInt32
    public var second: UInt32?
    public var tile: UInt32?
    public var isMulticolour: Bool
    init(_ id: String, _ name: String, _ light: UInt32, _ dark: UInt32, second: UInt32? = nil, tile: UInt32? = nil, isMulticolour: Bool = false) {
        self.id = id; self.name = name; self.light = light; self.dark = dark; self.second = second; self.tile = tile; self.isMulticolour = isMulticolour
    }
    public static func custom(_ hex: UInt32) -> Accent { Accent("custom", "Custom", hex, hex.mixed(0xFFFFFF, 0.18)) }
    /// How it is kept in the settings.
    public var key: String { id == "custom" ? String(format: "#%06X", light) : id }
}

/// Every color of the app in one theme with one accent.
public struct Shades: Hashable, Sendable {
    /// Behind text and lists.
    public var canvas: Pair
    /// The sidebar, bars and headings.
    public var muted: Pair
    public var control, text, secondary, border, hairline: Pair
    /// Words and icons in the accent color.
    public var accent: Pair
    /// Areas in the accent color, and what is written on them.
    public var accentFill, onAccent: Pair
    /// The button that does the main thing.
    public var go, onGo: Pair
    public var green, amber, red, purple, teal, greenWash, amberWash, redWash, keyword, string: Pair

    public init(_ theme: ColorTheme, _ accent: Accent) {
        func both(_ make: (Bool) -> UInt32) -> Pair { Pair(make(false), make(true)) }
        func from(_ part: (ColorTheme.Neutrals) -> UInt32) -> Pair { both { part(theme.neutrals($0)) } }
        // Light windows are brightest where you read, dark windows are darkest there.
        let canvas = both { $0 ? theme.neutrals(true).ground : theme.neutrals(false).card }, muted = both { $0 ? theme.neutrals(true).card : theme.neutrals(false).ground }
        func words(_ p: Pair, on more: Pair? = nil) -> Pair { both { d in p[d].readable(on: [canvas[d], muted[d]] + (more.map { [$0[d]] } ?? []), isDark: d) } }
        func fill(_ p: Pair) -> (Pair, Pair) {
            // White needs a little more depth under it. A pale color takes dark words instead.
            func one(_ c: UInt32) -> (UInt32, UInt32) {
                guard c.contrast(0xFFFFFF) >= 3 else { return (c, 0x14151C) }
                var deep = c, n = 0
                while deep.contrast(0xFFFFFF) < 4.5, n < 40 { deep = deep.mixed(0x000000, 0.03); n += 1 }
                return (deep, 0xFFFFFF)
            }
            let l = one(p.light), d = one(p.dark)
            return (Pair(l.0, d.0), Pair(l.1, d.1))
        }
        self.canvas = canvas
        self.muted = muted
        text = from(\.text); secondary = from(\.muted); border = from(\.border); hairline = from(\.hairline)
        let main = Pair(accent.light, accent.dark)
        self.accent = words(main)
        (accentFill, onAccent) = fill(main)

        if theme == .github {
            control = Pair(0xF6F8FA, 0x212830)
            // GitHub's main button is green, whatever the accent.
            go = Pair(0x1F883D, 0x238636); onGo = Pair(0xFFFFFF, 0xFFFFFF)
            green = Pair(0x1A7F37, 0x3FB950); amber = Pair(0x9A6700, 0xD29922); red = Pair(0xD1242F, 0xF85149)
            purple = Pair(0x8250DF, 0xAB7DF8); teal = Pair(0x0B7F86, 0x39C5CF)
            greenWash = Pair(0xDAFBE1, 0x12261E); amberWash = Pair(0xFFF8C5, 0x272115); redWash = Pair(0xFFEBE9, 0x25171C)
            keyword = Pair(0xCF222E, 0xFF7B72); string = Pair(0x0A3069, 0xA5D6FF)
            if accent.id == "blue" { accentFill = Pair(0x0969DA, 0x1F6FEB); onAccent = Pair(0xFFFFFF, 0xFFFFFF) }
            return
        }
        control = both { $0 ? muted.dark.mixed(0xFFFFFF, 0.05) : canvas.light.mixed(muted.light, 0.45) }
        go = accentFill; onGo = onAccent
        func wash(_ p: Pair) -> Pair { both { canvas[$0].mixed(p[$0], $0 ? 0.13 : 0.11) } }
        let g = Pair(0x1F8A4C, 0x34C759), a = Pair(0xA3611F, 0xFF9F0A), r = Pair(0xD4372C, 0xFF453A)
        greenWash = wash(g); amberWash = wash(a); redWash = wash(r)
        green = words(g, on: greenWash); amber = words(a, on: amberWash); red = words(r, on: redWash)
        purple = words(Pair(0x8250DF, 0xAB7DF8)); teal = words(Pair(0x0B7F86, 0x40C8E0))
        keyword = words(Pair(0xCF222E, 0xFF7B72)); string = words(Pair(0x0A3069, 0xA5D6FF))
    }
}

extension UInt32 {
    /// This color on its way to another one, from 0 to 1.
    public func mixed(_ other: UInt32, _ amount: Double) -> UInt32 {
        var out: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let a = Double((self >> shift) & 0xFF), b = Double((other >> shift) & 0xFF)
            out |= UInt32(Swift.min(Swift.max((a + (b - a) * amount).rounded(), 0), 255)) << shift
        }
        return out
    }

    public var luminance: Double {
        func part(_ shift: UInt32) -> Double {
            let c = Double((self >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
    }

    public func contrast(_ other: UInt32) -> Double {
        let a = luminance, b = other.luminance
        return (Swift.max(a, b) + 0.05) / (Swift.min(a, b) + 0.05)
    }

    /// Moves toward black or white just far enough that small text can be read.
    func readable(on grounds: [UInt32], isDark: Bool) -> UInt32 {
        var c = self, n = 0
        while grounds.contains(where: { c.contrast($0) < 4.5 }), n < 60 { c = c.mixed(isDark ? 0xFFFFFF : 0x000000, 0.04); n += 1 }
        return c
    }
}
