import Foundation

/// Theme identifiers. Raw values match `ThemeKey` in schema.ts and the keys of tokens.json.
public enum ThemeKey: String, Codable, Sendable, CaseIterable {
    case paper, mist, moss, dusk, terra, sakura, ocean, graphite, noir, parchment
}

public enum Appearance: String, Codable, Sendable, CaseIterable { case light, dark }

/// The 9 interface colors of one theme in one appearance (08-settings §3). Colors are CSS strings (`#rrggbb`).
public struct ThemePalette: Codable, Hashable, Sendable {
    public static let defaultOnAccent = "#ffffff"
    public static let keys = ["stage", "win", "toolbar", "side", "insp", "paper", "card", "accent", "onAccent"]

    public var stage: String
    public var win: String
    public var toolbar: String
    public var side: String
    public var insp: String
    public var paper: String
    public var card: String
    public var accent: String
    /// Text on accent-colored buttons; tokens.json only lists it when it isn't white.
    public var onAccent: String

    enum CodingKeys: String, CodingKey { case stage, win, toolbar, side, insp, paper, card, accent, onAccent }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = try c.decode(String.self, forKey: .stage)
        win = try c.decode(String.self, forKey: .win)
        toolbar = try c.decode(String.self, forKey: .toolbar)
        side = try c.decode(String.self, forKey: .side)
        insp = try c.decode(String.self, forKey: .insp)
        paper = try c.decode(String.self, forKey: .paper)
        card = try c.decode(String.self, forKey: .card)
        accent = try c.decode(String.self, forKey: .accent)
        onAccent = try c.decodeIfPresent(String.self, forKey: .onAccent) ?? Self.defaultOnAccent
    }

    /// Token name → color, for CSS variable injection.
    public var dictionary: [String: String] {
        ["stage": stage, "win": win, "toolbar": toolbar, "side": side, "insp": insp, "paper": paper,
         "card": card, "accent": accent, "onAccent": onAccent]
    }
}

public struct ThemeDefinition: Codable, Hashable, Sendable {
    /// Chinese display name, e.g. 纸墨.
    public var name: String
    /// English name, e.g. Paper.
    public var en: String
    public var light: ThemePalette
    public var dark: ThemePalette

    public func palette(_ appearance: Appearance) -> ThemePalette { appearance == .light ? light : dark }
}

/// Text/line/hover colors that depend only on the appearance.
public struct SemanticColors: Codable, Hashable, Sendable {
    public var text: String
    public var text2: String
    public var text3: String
    public var line: String
    public var line2: String
    public var hover: String
    public var press: String
    public var codebg: String
    public var menu: String
}

public struct CardHeights: Codable, Hashable, Sendable {
    public var small: Double
    public var medium: Double
    public var large: Double
}

public struct ThemeMetrics: Codable, Hashable, Sendable {
    public var toolbarHeight: Double
    public var sidebarWidth: Double
    public var sidebarMin: Double
    public var sidebarMax: Double
    public var inspectorWidth: Double
    public var cardRadius: Double
    public var cardHeight: CardHeights
    public var cardMinWidth: Double
    public var gridGapX: Double
    public var gridGapY: Double
    /// top, right, bottom, left
    public var galleryPadding: [Double]
    public var galleryMaxWidth: Double
    public var readingWidth: Double
}

public struct DerivedTokens: Codable, Hashable, Sendable {
    /// Selection fill alpha of the accent (13%).
    public var selAlpha: Double
    /// Selection ring alpha of the accent (62%).
    public var selRingAlpha: Double
}

/// Codable model of web/src/tokens/tokens.json — the single source of design tokens shared with the web side.
public struct ThemeCatalog: Codable, Hashable, Sendable {
    public var version: Int
    public var themes: [String: ThemeDefinition]
    public var semantic: [String: SemanticColors]
    public var cardAccents: [String: String]
    public var sticky: [String: String]
    public var metrics: ThemeMetrics
    public var derived: DerivedTokens

    public init(data: Data) throws {
        self = try JSONDecoder().decode(ThemeCatalog.self, from: data)
    }

    public init(contentsOf url: URL) throws { try self.init(data: Data(contentsOf: url)) }

    public func theme(_ key: ThemeKey) -> ThemeDefinition? { themes[key.rawValue] }

    public func palette(_ key: ThemeKey, _ appearance: Appearance) -> ThemePalette? {
        themes[key.rawValue]?.palette(appearance)
    }

    public func semantic(_ appearance: Appearance) -> SemanticColors? { semantic[appearance.rawValue] }

    public func color(for accent: Accent) -> String? { cardAccents[accent.rawValue] }

    public func color(for sticky: StickyColor) -> String? { self.sticky[sticky.rawValue] }

    /// Themes in canonical order (those present in the file).
    public var orderedThemes: [(key: ThemeKey, theme: ThemeDefinition)] {
        ThemeKey.allCases.compactMap { k in themes[k.rawValue].map { (k, $0) } }
    }
}
