import AppKit
import Combine
import Observation
import Sparkle

/// Sparkle-backed self-update. The feed (`SUFeedURL`) and public key (`SUPublicEDKey`) live in Info.plist;
/// releases are published by `.github/workflows/release.yml`. See spec/release-update.md.
@MainActor
@Observable
final class AppUpdater {
    static let shared = AppUpdater()

    /// False when running outside King.app (e.g. `swift run`) or when the feed is not configured.
    let isAvailable: Bool
    private(set) var canCheckForUpdates = false
    private(set) var lastCheckDate: Date?

    var automaticallyChecks: Bool {
        didSet { updater?.automaticallyChecksForUpdates = automaticallyChecks }
    }
    var automaticallyDownloads: Bool {
        didSet { updater?.automaticallyDownloadsUpdates = automaticallyDownloads }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observers: Set<AnyCancellable> = []
    private var updater: SPUUpdater? { controller?.updater }

    private init() {
        let bundle = Bundle.main
        let configured = bundle.bundleURL.pathExtension == "app"
            && bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil
            && bundle.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        isAvailable = configured
        controller = configured
            ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            : nil
        automaticallyChecks = controller?.updater.automaticallyChecksForUpdates ?? false
        automaticallyDownloads = controller?.updater.automaticallyDownloadsUpdates ?? false
        lastCheckDate = controller?.updater.lastUpdateCheckDate

        guard let updater = controller?.updater else { return }
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheckForUpdates = value }
            .store(in: &observers)
        updater.publisher(for: \.lastUpdateCheckDate)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.lastCheckDate = value }
            .store(in: &observers)
    }

    /// Creates the updater so its scheduled checks start; call once at launch.
    func start() {}

    func checkForUpdates() {
        guard let controller else {
            let alert = NSAlert()
            alert.messageText = "无法检查更新"
            alert.informativeText = "当前不是从 King.app 运行，自动更新不可用。"
            alert.runModal()
            return
        }
        controller.checkForUpdates(nil)
    }
}
