import XCTest
@testable import ShipdeckCore

final class ThemeTests: XCTestCase {
    /// Every theme with every accent, and a few colors of one's own.
    func testEverythingCanBeRead() {
        for theme in ColorTheme.allCases {
            for accent in theme.accents + [.custom(0xFFFF00), .custom(0x000000), .custom(0xFFFFFF), .custom(0x7F7F7F)] {
                let s = Shades(theme, accent)
                for dark in theme.isDarkOnly ? [true] : [false, true] {
                    func check(_ name: String, _ color: Pair, _ grounds: [Pair], _ least: Double) {
                        for g in grounds { XCTAssertGreaterThanOrEqual(color[dark].contrast(g[dark]), least, "\(theme) \(accent.name) \(dark ? "dark" : "light") \(name)") }
                    }
                    check("text", s.text, [s.canvas, s.muted, s.control], 7)
                    check("secondary", s.secondary, [s.canvas, s.muted], 4.5)
                    check("accent", s.accent, [s.canvas, s.muted], 4.4)
                    check("on accent", s.onAccent, [s.accentFill], 4.4)
                    check("on go", s.onGo, [s.go], 4.4)
                    check("green", s.green, [s.canvas, s.greenWash], 4.4)
                    check("amber", s.amber, [s.canvas, s.amberWash], 4.4)
                    check("red", s.red, [s.canvas, s.redWash], 4.4)
                }
            }
        }
    }

    func testAccentsAreKept() {
        XCTAssertEqual(ColorTheme.bento.accent("mint").name, "Mint")
        XCTAssertEqual(ColorTheme.bento.accent("nothing").name, "Sky")
        XCTAssertEqual(ColorTheme.aurora.accent("#12AB34").light, 0x12AB34)
        XCTAssertEqual(ColorTheme.aurora.accent("#12AB34").key, "#12AB34")
        XCTAssertEqual(ColorTheme.aurora.transparency(-1), 0.25)
        XCTAssertEqual(ColorTheme.aurora.transparency(0), 0)
    }

    func testGitHubLooksAsBefore() {
        let s = Shades(.github, ColorTheme.github.accent(""))
        XCTAssertEqual([s.canvas, s.muted, s.accent, s.go], [Pair(0xFFFFFF, 0x0D1117), Pair(0xF6F8FA, 0x151B23), Pair(0x0969DA, 0x4493F8), Pair(0x1F883D, 0x238636)])
    }
}
