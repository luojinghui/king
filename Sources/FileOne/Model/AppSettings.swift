import AppKit
import Observation

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Product preferences stored in UserDefaults.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    static let defaultSidebarWidth: CGFloat = 232
    static let minSidebarWidth: CGFloat = 180
    static let maxSidebarWidth: CGFloat = 420
    static let defaultFilesWidth: CGFloat = 224
    static let minFilesWidth: CGFloat = 180
    static let maxFilesWidth: CGFloat = 420

    private let defaults = UserDefaults.standard

    var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() }
    }
    var newFileDirectory: URL {
        didSet { defaults.set(newFileDirectory.path, forKey: "newFileDirectory") }
    }
    var sidebarWidth: CGFloat {
        didSet { defaults.set(Double(sidebarWidth), forKey: "sidebarWidth") }
    }
    var filesWidth: CGFloat {
        didSet { defaults.set(Double(filesWidth), forKey: "filesWidth") }
    }
    var sidebarVisible: Bool {
        didSet { defaults.set(sidebarVisible, forKey: "sidebarVisible") }
    }
    var outlineVisible: Bool {
        didSet { defaults.set(outlineVisible, forKey: "outlineVisible") }
    }
    var outlineVisibleInReader: Bool {
        didSet { defaults.set(outlineVisibleInReader, forKey: "outlineVisibleInReader") }
    }

    static var defaultNewFileDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/FileOne", isDirectory: true)
    }

    private init() {
        let d = UserDefaults.standard
        appearance = AppearanceMode(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        if let p = d.string(forKey: "newFileDirectory") {
            newFileDirectory = URL(fileURLWithPath: p, isDirectory: true)
        } else {
            newFileDirectory = Self.defaultNewFileDirectory
        }
        let w = d.double(forKey: "sidebarWidth")
        sidebarWidth = w > 0 ? min(max(CGFloat(w), Self.minSidebarWidth), Self.maxSidebarWidth) : Self.defaultSidebarWidth
        let fw = d.double(forKey: "filesWidth")
        filesWidth = fw > 0 ? min(max(CGFloat(fw), Self.minFilesWidth), Self.maxFilesWidth) : Self.defaultFilesWidth
        sidebarVisible = d.object(forKey: "sidebarVisible") as? Bool ?? true
        outlineVisible = d.object(forKey: "outlineVisible") as? Bool ?? true
        outlineVisibleInReader = d.object(forKey: "outlineVisibleInReader") as? Bool ?? true
    }

    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// Abbreviates the home directory as `~` for display.
    static func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let p = url.path
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~" + p.dropFirst(home.count) }
        return p
    }
}
