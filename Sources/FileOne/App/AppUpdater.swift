import AppKit
import Observation
import Sparkle
import KingServices
import FileOneCore

/// Sparkle-backed self-update with King's own UI. The feed (`SUFeedURL`) and public key (`SUPublicEDKey`)
/// live in Info.plist; releases are published by `.github/workflows/release.yml`. See spec/release-update.md.
///
/// Flow: a found update downloads in the background right away, shown as a progress ring in the sidebar
/// footer (`UpdateBadge`). When it is ready the badge opens a prompt to restart now or install on quit.
/// If the sidebar is hidden, the prompt falls back to an alert.
@MainActor
@Observable
final class AppUpdater: NSObject {
    static let shared = AppUpdater()

    enum Phase: Equatable {
        case idle
        /// A check the user started from the menu or settings; background checks stay silent.
        case checking
        case downloading
        case extracting(Double)
        /// Downloaded and verified; waiting for the user to choose.
        case ready
        /// The user chose "install on quit".
        case pendingOnQuit
        case installing
        case failed(String)
    }

    /// False when running outside King.app (e.g. `swift run`) or when the feed is not configured.
    let isAvailable: Bool
    private(set) var phase: Phase = .idle
    private(set) var version: String?
    private(set) var releaseNotes: String?
    private(set) var receivedBytes: UInt64 = 0
    private(set) var expectedBytes: UInt64 = 0
    private(set) var lastCheckDate: Date?
    /// Set when the badge should open its prompt; the badge clears it once shown.
    var wantsPrompt = false

    var automaticallyChecks: Bool {
        didSet { updater?.automaticallyChecksForUpdates = automaticallyChecks }
    }

    var canCheckForUpdates: Bool {
        switch phase {
        case .idle, .failed: return true
        default: return false
        }
    }

    /// Download progress 0…1, or nil while the size is unknown.
    var downloadProgress: Double? {
        guard expectedBytes > 0 else { return nil }
        return min(1, Double(receivedBytes) / Double(expectedBytes))
    }

    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var userInitiated = false
    @ObservationIgnored private var installReply: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var cancelDownload: (() -> Void)?
    @ObservationIgnored private var retryTerminate: (() -> Void)?
    @ObservationIgnored private var installWhenFound = false
    /// Raw byte counter; `receivedBytes` only follows it once per percent to limit re-renders.
    @ObservationIgnored private var rawReceivedBytes: UInt64 = 0
    /// Number of visible sidebar footers (badge hosts); 0 means the prompt falls back to an alert.
    @ObservationIgnored var badgeHosts = 0 { didSet { trace("badgeHosts \(badgeHosts)") } }

    private override init() {
        let bundle = Bundle.main
        isAvailable = bundle.bundleURL.pathExtension == "app"
            && bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil
            && bundle.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        automaticallyChecks = false
        super.init()
        guard isAvailable else { return }
        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: self, delegate: nil)
        self.updater = updater
        do {
            try updater.start()
        } catch {
            KingLog.error("update", "updater failed to start: \(error.localizedDescription)")
        }
        // Downloads are driven by this class (always in the background, then a prompt).
        updater.automaticallyDownloadsUpdates = false
        automaticallyChecks = updater.automaticallyChecksForUpdates
        lastCheckDate = updater.lastUpdateCheckDate
    }

    /// Creates the updater so its scheduled checks start; call once at launch.
    /// `KING_CHECK_UPDATES_ON_LAUNCH=1` forces a background check right away (for testing the update UI).
    func start() {
        if ProcessInfo.processInfo.environment["KING_CHECK_UPDATES_ON_LAUNCH"] == "1" {
            updater?.checkForUpdatesInBackground()
        }
    }

    // MARK: - Actions

    func checkForUpdates() {
        guard let updater else {
            alert(L("Unable to Check for Updates", zh: "无法检查更新"), info: L("King is not running from King.app, so automatic updates are unavailable.", zh: "当前不是从 King.app 运行，自动更新不可用。"))
            return
        }
        if case .failed = phase { phase = .idle }
        updater.checkForUpdates()
    }

    /// Restart now and install the downloaded update.
    func installNow() {
        if let reply = installReply {
            installReply = nil
            phase = .installing
            reply(.install)
        } else if phase == .installing, let retry = retryTerminate {
            retry()
        } else if phase == .pendingOnQuit, let updater {
            // The session was dismissed; a new check resumes it at the "installing" stage.
            installWhenFound = true
            updater.checkForUpdates()
        }
    }

    /// Keep working; Sparkle installs the update when King quits.
    func installOnQuit() {
        guard let reply = installReply else { return }
        installReply = nil
        phase = .pendingOnQuit
        reply(.dismiss)
    }

    func cancel() {
        cancelDownload?()
        cancelDownload = nil
        resetProgress()
        phase = .idle
    }

    // MARK: - Helpers

    private func resetProgress() {
        rawReceivedBytes = 0
        receivedBytes = 0
        expectedBytes = 0
    }

    private func requestPrompt() {
        if badgeHosts > 0 {
            wantsPrompt = true
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
            return
        }
        // Sidebar hidden: ask with an alert instead.
        let alert = NSAlert()
        alert.messageText = L("King \(version ?? "") downloaded", zh: "King \(version ?? "") 已下载完成")
        alert.informativeText = L("Restart King to finish the upgrade, or install automatically when you quit.", zh: "重启 King 即可完成升级，也可以在退出时自动安装。")
        alert.addButton(withTitle: L("Restart and Install", zh: "重启并安装"))
        alert.addButton(withTitle: L("Install on Quit", zh: "退出时安装"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { installNow() } else { installOnQuit() }
    }

    private func alert(_ message: String, info: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        NSApp.activate()
        alert.runModal()
    }

    @ObservationIgnored private let debug = ProcessInfo.processInfo.environment["KING_CHECK_UPDATES_ON_LAUNCH"] == "1"
    fileprivate func trace(_ message: @autoclosure () -> String) {
        KingLog.shared.log(debug ? .info : .debug, "update", message())
    }

    private var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }
}

// MARK: - SPUUserDriver

extension AppUpdater: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest,
                                     reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        trace("userInitiatedCheck")
        userInitiated = true
        if canCheckForUpdates { phase = .checking }
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        trace("found \(appcastItem.displayVersionString) stage=\(state.stage.rawValue)")
        userInitiated = false
        lastCheckDate = updater?.lastUpdateCheckDate
        version = appcastItem.displayVersionString
        releaseNotes = appcastItem.itemDescription
        switch state.stage {
        case .installing:
            // Already downloaded and staged (e.g. after "install on quit").
            if installWhenFound {
                installWhenFound = false
                phase = .installing
                reply(.install)
            } else {
                installReply = reply
                phase = .ready
                requestPrompt()
            }
        default:
            installWhenFound = false
            resetProgress()
            phase = .downloading
            reply(.install)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        trace("notFound \(error.localizedDescription)")
        lastCheckDate = updater?.lastUpdateCheckDate
        let wasUserInitiated = userInitiated
        userInitiated = false
        if phase == .checking { phase = .idle }
        if wasUserInitiated {
            alert(L("You're Up to Date", zh: "已是最新版本"), info: L("King \(currentVersion) is the latest version.", zh: "King \(currentVersion) 是目前的最新版本。"))
        }
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        trace("error \(error.localizedDescription)")
        lastCheckDate = updater?.lastUpdateCheckDate
        let message = error.localizedDescription
        let visible = userInitiated || phase != .idle && phase != .checking
        if userInitiated {
            phase = .idle
            alert(L("Update Check Failed", zh: "检查更新失败"), info: message)
        } else if visible {
            phase = .failed(message)
        }
        userInitiated = false
        installReply = nil
        cancelDownload = nil
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        trace("downloadInitiated")
        cancelDownload = cancellation
        resetProgress()
        phase = .downloading
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        trace("expected \(expectedContentLength)")
        expectedBytes = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        rawReceivedBytes += length
        guard expectedBytes > 0 else { receivedBytes = rawReceivedBytes; return }
        let step = { (bytes: UInt64) in bytes * 100 / self.expectedBytes }
        if step(rawReceivedBytes) != step(receivedBytes) || rawReceivedBytes >= expectedBytes {
            receivedBytes = rawReceivedBytes
        }
    }

    func showDownloadDidStartExtractingUpdate() {
        trace("extracting received=\(rawReceivedBytes)")
        cancelDownload = nil
        phase = .extracting(0)
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        phase = .extracting(progress)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        trace("readyToInstall hosts=\(badgeHosts)")
        installReply = reply
        phase = .ready
        requestPrompt()
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        trace("installing terminated=\(applicationTerminated)")
        retryTerminate = retryTerminatingApplication
        phase = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        phase = .idle
        acknowledgement()
    }

    func showUpdateInFocus() {
        NSApp.activate()
        if phase == .ready { requestPrompt() }
    }

    func dismissUpdateInstallation() {
        trace("dismiss phase=\(phase)")
        installReply = nil
        cancelDownload = nil
        retryTerminate = nil
        userInitiated = false
        switch phase {
        case .pendingOnQuit, .failed: break
        default: phase = .idle
        }
    }
}
