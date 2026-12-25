import Testing
import Foundation
@testable import KingServices

@Suite struct ThemeCatalogTests {
    static var tokensURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("web/src/tokens/tokens.json")
    }

    @Test func repoTokensHaveTenThemesTimesTwoWithNineKeys() throws {
        let catalog = try ThemeCatalog(data: Data(contentsOf: Self.tokensURL))
        #expect(catalog.themes.count == 10)
        #expect(catalog.orderedThemes.map(\.key) == ThemeKey.allCases)
        for key in ThemeKey.allCases {
            for appearance in Appearance.allCases {
                let palette = try #require(catalog.palette(key, appearance))
                let dict = palette.dictionary
                #expect(Set(dict.keys) == Set(ThemePalette.keys) && dict.count == 9)
                #expect(dict.values.allSatisfy { $0.hasPrefix("#") }, "\(key) \(appearance)")
            }
        }
        #expect(catalog.palette(.paper, .light)?.accent == "#3c6ff0")
        #expect(catalog.palette(.paper, .light)?.onAccent == "#ffffff")
        #expect(catalog.palette(.graphite, .dark)?.onAccent == "#111")
        #expect(catalog.theme(.terra)?.en == "Terracotta")
        #expect(Accent.allCases.allSatisfy { catalog.color(for: $0) != nil })
        #expect(StickyColor.allCases.allSatisfy { catalog.color(for: $0) != nil })
        #expect(catalog.semantic(.dark)?.text == "#ecebe8")
        #expect(catalog.metrics.cardHeight.medium == 256 && catalog.metrics.galleryPadding == [30, 40, 80, 40])
        #expect(catalog.derived.selAlpha == 0.13)
    }

    /// Spec 08 §3: body text on every surface and button text on the accent reach 4.5:1.
    @Test(arguments: [ThemeKey.noir, .parchment], Appearance.allCases)
    func newThemesMeetContrast(key: ThemeKey, appearance: Appearance) throws {
        let catalog = try ThemeCatalog(data: Data(contentsOf: Self.tokensURL))
        let p = try #require(catalog.palette(key, appearance))
        let text = try #require(catalog.semantic(appearance)).text
        for surface in [p.win, p.toolbar, p.side, p.insp, p.paper, p.card] {
            #expect(Self.contrast(text, surface) >= 4.5, "\(surface)")
        }
        #expect(Self.contrast(p.onAccent, p.accent) >= 4.5)
        #expect(Self.contrast(p.accent, p.win) >= 4.5)
    }

    private static func contrast(_ a: String, _ b: String) -> Double {
        func luminance(_ hex: String) -> Double {
            let v = Int(hex.dropFirst(), radix: 16)!
            let c = [16, 8, 0].map { shift -> Double in
                let x = Double((v >> shift) & 0xff) / 255
                return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func accentAutomaticIsStable() {
        #expect(Accent.automatic(for: "设计原则.md") == Accent.automatic(for: "设计原则.md"))
        #expect(Set(["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"].map(Accent.automatic(for:))).count > 2)
    }
}
