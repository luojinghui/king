import SwiftUI
import AppKit
import Observation
import KingServices

/// The interface palette of the current theme × appearance (spec 08 §3) as SwiftUI colors.
/// Semantic colors (text, lines, hover) stay with the system/light-dark baseline.
struct KingColors: Equatable {
    var stage: Color
    var win: Color
    var toolbar: Color
    var side: Color
    var insp: Color
    var paper: Color
    var card: Color
    var accent: Color
    var onAccent: Color
    /// Selection fill / ring derived from the accent (13% / 62%).
    var selection: Color
    var selectionRing: Color

    init(_ p: ThemePalette, derived: DerivedTokens? = nil) {
        stage = Color(css: p.stage); win = Color(css: p.win); toolbar = Color(css: p.toolbar)
        side = Color(css: p.side); insp = Color(css: p.insp); paper = Color(css: p.paper)
        card = Color(css: p.card); accent = Color(css: p.accent); onAccent = Color(css: p.onAccent)
        selection = accent.opacity(derived?.selAlpha ?? 0.13)
        selectionRing = accent.opacity(derived?.selRingAlpha ?? 0.62)
    }

    /// 纸墨 light, used before the theme service is installed in the environment.
    static let fallback = KingColors(ThemeService.builtInCatalog.palette(.paper, .light)!)
}

private struct KingColorsKey: EnvironmentKey {
    static let defaultValue = KingColors.fallback
}

extension EnvironmentValues {
    var kingColors: KingColors {
        get { self[KingColorsKey.self] }
        set { self[KingColorsKey.self] = newValue }
    }
}

extension Color {
    /// `#rgb`, `#rrggbb` or `rgba(r,g,b,a)`; unknown strings become clear.
    init(css: String) {
        let s = css.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("#") {
            var hex = String(s.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            let v = UInt32(hex, radix: 16) ?? 0
            self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255,
                      blue: Double(v & 0xff) / 255, opacity: 1)
        } else if s.hasPrefix("rgb"), let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")") {
            let n = s[s.index(after: open)..<close].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            self.init(.sRGB, red: (n.first ?? 0) / 255, green: (n.count > 1 ? n[1] : 0) / 255,
                      blue: (n.count > 2 ? n[2] : 0) / 255, opacity: n.count > 3 ? n[3] : 1)
        } else {
            self = .clear
        }
    }
}

/// Loads tokens.json (shared with the web side) and resolves the palette for `AppSettings.theme`
/// and the effective appearance, following the system when the mode is 「跟随系统」.
@MainActor @Observable
final class ThemeService {
    static let shared = ThemeService()

    let catalog: ThemeCatalog
    /// Effective dark appearance of the app (NSApp.effectiveAppearance), kept current via KVO.
    private(set) var isDark: Bool = false

    /// Web surfaces register here to receive `theme.set` payloads (see `webPayload`).
    @ObservationIgnored private var observers: [UUID: @MainActor ([String: Any]) -> Void] = [:]
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastPublished: String?
    @ObservationIgnored private var cachedColors: (key: String, colors: KingColors)?
    /// System 「降低透明度」 setting; glass falls back to solid colors while it is on.
    private(set) var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    private init() {
        catalog = Self.loadCatalog()
        isDark = Self.currentIsDark()
        appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            Task { @MainActor in ThemeService.shared.appearanceChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                ThemeService.shared.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            }
        }
    }

    var themeKey: ThemeKey { AppSettings.shared.theme }
    var appearance: Appearance { isDark ? .dark : .light }

    var palette: ThemePalette { palette(for: themeKey, appearance) }
    /// Cached per theme × appearance: every card reads this while the gallery scrolls.
    var colors: KingColors {
        let key = "\(themeKey.rawValue)/\(appearance.rawValue)"
        if let cachedColors, cachedColors.key == key { return cachedColors.colors }
        let colors = KingColors(palette, derived: catalog.derived)
        cachedColors = (key, colors)
        return colors
    }
    /// Whether the window chrome and floating panels are drawn as glass right now.
    var isGlass: Bool { AppSettings.shared.windowMaterial == .glass && !reduceTransparency }

    func palette(for key: ThemeKey, _ appearance: Appearance) -> ThemePalette {
        catalog.palette(key, appearance) ?? catalog.palette(.paper, appearance)
            ?? Self.builtInCatalog.palette(key, appearance) ?? Self.builtInCatalog.palette(.paper, appearance)!
    }

    // MARK: Web hook

    /// Message body for the web `theme.set` bridge: theme key, appearance and CSS token values.
    var webPayload: [String: Any] {
        var tokens = palette.dictionary
        if let sem = catalog.semantic(appearance) {
            for (k, v) in Mirror(reflecting: sem).children { if let k, let v = v as? String { tokens[k] = v } }
        }
        return ["theme": themeKey.rawValue, "appearance": appearance.rawValue, "tokens": tokens,
                "selAlpha": catalog.derived.selAlpha, "selRingAlpha": catalog.derived.selRingAlpha]
    }

    /// Registers a callback invoked with `webPayload` now and on every theme/appearance change.
    /// Keep the returned token and pass it to `removeObserver` when the surface goes away.
    @discardableResult
    func addObserver(_ callback: @escaping @MainActor ([String: Any]) -> Void) -> UUID {
        let id = UUID()
        observers[id] = callback
        callback(webPayload)
        return id
    }

    func removeObserver(_ id: UUID) { observers[id] = nil }

    /// Notifies observers if the effective theme/appearance changed.
    func publish() {
        let key = "\(themeKey.rawValue)/\(appearance.rawValue)"
        guard key != lastPublished else { return }
        lastPublished = key
        let payload = webPayload
        for cb in observers.values { cb(payload) }
    }

    private func appearanceChanged() {
        let dark = Self.currentIsDark()
        if dark != isDark { isDark = dark }
        publish()
    }

    private static func currentIsDark() -> Bool {
        NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: Loading

    /// App bundle `Resources/Web/tokens.json`, then the source checkout (swift run), then the built-in copy.
    private static func loadCatalog() -> ThemeCatalog {
        var candidates: [URL] = []
        if let u = Bundle.main.url(forResource: "tokens", withExtension: "json", subdirectory: "Web") { candidates.append(u) }
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Web/tokens.json")) }
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { dir.deleteLastPathComponent() }
        candidates.append(dir.appendingPathComponent("Resources/Web/tokens.json"))
        for url in candidates {
            if let c = try? ThemeCatalog(contentsOf: url), !c.themes.isEmpty { return c }
        }
        return builtInCatalog
    }

    nonisolated static let builtInCatalog: ThemeCatalog = try! ThemeCatalog(data: Data(builtInTokens.utf8))
}

extension ThemeKey: Identifiable {
    public var id: String { rawValue }
}

/// Generated from Resources/Web/tokens.json; used only when the bundled file is missing.
private let builtInTokens = #"""
{"version":1,"themes":{"paper":{"name":"纸墨","en":"Paper","light":{"stage":"#e7e3dc","win":"#fbfaf7","toolbar":"#f5f3ef","side":"#f1eee8","insp":"#f5f3ef","paper":"#fffdf9","card":"#ffffff","accent":"#3c6ff0"},"dark":{"stage":"#0d0d0e","win":"#1c1c1e","toolbar":"#232325","side":"#1f1f21","insp":"#212123","paper":"#29292c","card":"#29292c","accent":"#6b93ff"}},"mist":{"name":"雾蓝","en":"Mist","light":{"stage":"#dde3ea","win":"#f8fafc","toolbar":"#f0f3f7","side":"#ebeff5","insp":"#f0f3f7","paper":"#ffffff","card":"#ffffff","accent":"#2f7cf6"},"dark":{"stage":"#0a0d11","win":"#151a20","toolbar":"#1b2128","side":"#181d23","insp":"#1a1f26","paper":"#212833","card":"#212833","accent":"#5c9dff"}},"moss":{"name":"苔原","en":"Moss","light":{"stage":"#dde4da","win":"#f8fbf6","toolbar":"#eff4ec","side":"#eaf0e6","insp":"#eff4ec","paper":"#fcfefa","card":"#ffffff","accent":"#3d8b5c"},"dark":{"stage":"#0a0e0b","win":"#161b17","toolbar":"#1c221d","side":"#191e1a","insp":"#1b201c","paper":"#222a23","card":"#222a23","accent":"#6cc28d"}},"dusk":{"name":"暮紫","en":"Dusk","light":{"stage":"#e3dfec","win":"#fbfaff","toolbar":"#f3f1fa","side":"#efecf7","insp":"#f3f1fa","paper":"#fefdff","card":"#ffffff","accent":"#7356ea"},"dark":{"stage":"#0d0b12","win":"#1a1821","toolbar":"#211e2a","side":"#1d1a25","insp":"#1f1c28","paper":"#28242f","card":"#28242f","accent":"#a08cff"}},"terra":{"name":"陶土","en":"Terracotta","light":{"stage":"#ebdfd4","win":"#fdf9f5","toolbar":"#f8f0e8","side":"#f4eae0","insp":"#f8f0e8","paper":"#fffbf7","card":"#ffffff","accent":"#c8592c"},"dark":{"stage":"#100c0a","win":"#1d1815","toolbar":"#251f1b","side":"#211b17","insp":"#231d19","paper":"#2b2420","card":"#2b2420","accent":"#f08a5d"}},"sakura":{"name":"樱粉","en":"Sakura","light":{"stage":"#eee1e5","win":"#fffafb","toolbar":"#fbf1f3","side":"#f8ecef","insp":"#fbf1f3","paper":"#fffcfd","card":"#ffffff","accent":"#d6467a"},"dark":{"stage":"#110b0d","win":"#1e171a","toolbar":"#261f22","side":"#221b1e","insp":"#241d20","paper":"#2c2427","card":"#2c2427","accent":"#ff7aa2"}},"ocean":{"name":"深海","en":"Ocean","light":{"stage":"#d8e4e6","win":"#f6fbfb","toolbar":"#ecf4f5","side":"#e6f0f1","insp":"#ecf4f5","paper":"#fbfefe","card":"#ffffff","accent":"#0e8a96"},"dark":{"stage":"#071012","win":"#10191c","toolbar":"#162124","side":"#131d20","insp":"#152022","paper":"#1c282b","card":"#1c282b","accent":"#3cc7d3"}},"graphite":{"name":"石墨","en":"Graphite","light":{"stage":"#dadada","win":"#fafafa","toolbar":"#f2f2f2","side":"#eeeeee","insp":"#f2f2f2","paper":"#ffffff","card":"#ffffff","accent":"#2c2c2e"},"dark":{"stage":"#000000","win":"#161616","toolbar":"#1d1d1d","side":"#1a1a1a","insp":"#1b1b1b","paper":"#242424","card":"#242424","accent":"#e5e5ea","onAccent":"#111"}},"noir":{"name":"纯黑","en":"Noir","light":{"stage":"#d4d4d4","win":"#ffffff","toolbar":"#f5f5f5","side":"#f0f0f0","insp":"#f5f5f5","paper":"#ffffff","card":"#ffffff","accent":"#0057d9"},"dark":{"stage":"#000000","win":"#000000","toolbar":"#0c0c0c","side":"#070707","insp":"#0a0a0a","paper":"#161616","card":"#161616","accent":"#4da3ff","onAccent":"#000000"}},"parchment":{"name":"羊皮纸","en":"Parchment","light":{"stage":"#ddcfae","win":"#f7efdc","toolbar":"#f1e7d0","side":"#ece0c6","insp":"#f1e7d0","paper":"#fbf5e6","card":"#fdf8ec","accent":"#96591a"},"dark":{"stage":"#0f0c07","win":"#211c14","toolbar":"#2a2419","side":"#261f16","insp":"#282218","paper":"#322a1e","card":"#322a1e","accent":"#e0b060","onAccent":"#1f1a10"}}},"semantic":{"light":{"text":"#1f1d1a","text2":"#6c6760","text3":"#a39d94","line":"rgba(40,30,20,.09)","line2":"rgba(40,30,20,.15)","hover":"rgba(60,40,20,.05)","press":"rgba(60,40,20,.09)","codebg":"#f7f5f1","menu":"rgba(252,251,249,.95)"},"dark":{"text":"#ecebe8","text2":"#a6a39d","text3":"#6f6c67","line":"rgba(255,255,255,.08)","line2":"rgba(255,255,255,.14)","hover":"rgba(255,255,255,.06)","press":"rgba(255,255,255,.1)","codebg":"#232326","menu":"rgba(42,42,45,.96)"}},"cardAccents":{"blue":"#5b8def","amber":"#e3a23b","green":"#4fa774","rose":"#e2788b","violet":"#9b7be0","teal":"#3aa7a3","slate":"#7d8a99"},"sticky":{"yellow":"#ffe9a8","green":"#d4f0dc","pink":"#fbd9e1","blue":"#d6e6ff","violet":"#e6dcff"},"metrics":{"toolbarHeight":52,"sidebarWidth":248,"sidebarMin":180,"sidebarMax":420,"inspectorWidth":280,"cardRadius":14,"cardHeight":{"small":208,"medium":256,"large":320},"cardMinWidth":196,"gridGapX":20,"gridGapY":24,"galleryPadding":[30,40,80,40],"galleryMaxWidth":1320,"readingWidth":700},"derived":{"$comment":"sel = accent @13%, selRing = accent @62% (color-mix with transparent)","selAlpha":0.13,"selRingAlpha":0.62}}
"""#
