import Foundation

/// UI language. English is the default; Chinese is optional in Settings.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case chinese = "zh-Hans"

    public var id: String { rawValue }
    public var locale: Locale {
        switch self {
        case .english: return Locale(identifier: "en")
        case .chinese: return Locale(identifier: "zh-Hans")
        }
    }
}

/// Runtime language used by `L(_:zh:)`. Persist with `appLanguage` in UserDefaults.
public enum L10n {
    public static let defaultsKey = "appLanguage"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: AppLanguage = load()

    public static var language: AppLanguage {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set {
            lock.lock(); stored = newValue; lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    public static var isChinese: Bool { language == .chinese }
    public static var locale: Locale { language.locale }

    public static func load() -> AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .english
    }
}

/// Picks English or Chinese. English is the source copy.
public func L(_ en: String, zh: String) -> String {
    L10n.isChinese ? zh : en
}
