import Testing
import Foundation
@testable import KingServices

@Suite struct ThemeCatalogTests {
    static var tokensURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("web/src/tokens/tokens.json")
    }

    @Test func repoTokensHaveEightThemesTimesTwoWithNineKeys() throws {
        let catalog = try ThemeCatalog(data: Data(contentsOf: Self.tokensURL))
        #expect(catalog.themes.count == 8)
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

    @Test func accentAutomaticIsStable() {
        #expect(Accent.automatic(for: "设计原则.md") == Accent.automatic(for: "设计原则.md"))
        #expect(Set(["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"].map(Accent.automatic(for:))).count > 2)
    }
}
