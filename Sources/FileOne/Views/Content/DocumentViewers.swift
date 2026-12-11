import SwiftUI
import AppKit
import PDFKit
import AVKit
import Quartz
import FileOneCore

// MARK: PDF

/// PDF view whose scale is "fit width" multiplied by the tab's zoom, so the zoom pill and pinch
/// behave the same as for other documents.
final class ZoomablePDFView: PDFView {
    var zoom: Double = 1 { didSet { if abs(oldValue - zoom) > 0.0001 { applyScale() } } }
    /// Upper bound for the fit-width base scale so wide windows don't blow pages up.
    private let maxFitScale: CGFloat = 1.25

    override func layout() {
        super.layout()
        applyScale()
    }

    /// FileOne owns pinch zooming; keep PDFKit's own magnification out of the way.
    override func magnify(with event: NSEvent) {}
    override func smartMagnify(with event: NSEvent) {}

    func applyScale() {
        guard let page = document?.page(at: 0) else { return }
        let pageWidth = page.bounds(for: displayBox).width
        guard pageWidth > 0, bounds.width > 0 else { return }
        let fit = min((bounds.width - 48) / pageWidth, maxFitScale)
        let target = max(fit, 0.1) * CGFloat(zoom)
        if abs(scaleFactor - target) > 0.0005 { scaleFactor = target }
    }
}

struct PDFContentView: NSViewRepresentable {
    let session: DocumentSession
    let zoom: Double
    let version: Int

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> ZoomablePDFView {
        let view = ZoomablePDFView()
        view.autoScales = false
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.pageBreakMargins = NSEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        view.backgroundColor = .windowBackgroundColor
        view.setAccessibilityLabel("PDF document \(session.displayName)")
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
        return view
    }

    func updateNSView(_ view: ZoomablePDFView, context: Context) {
        let c = context.coordinator
        c.session = session
        if c.loadedVersion != version || c.loadedURL != session.url {
            c.loadedVersion = version
            c.loadedURL = session.url
            let document = PDFDocument(url: session.url)
            view.document = document
            guard document != nil else {
                session.viewerInfo = nil
                session.loadError = "The PDF couldn't be opened. It may be damaged or password-protected."
                return
            }
            view.applyScale()
            let restore = min(session.pdfPageIndex, max((document?.pageCount ?? 1) - 1, 0))
            DispatchQueue.main.async {
                if let page = document?.page(at: restore) { view.go(to: page) }
                c.updateInfo(view)
            }
        }
        view.zoom = zoom
    }

    static func dismantleNSView(_ view: ZoomablePDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    final class Coordinator: NSObject {
        var session: DocumentSession
        var loadedVersion = -1
        var loadedURL: URL?

        init(session: DocumentSession) { self.session = session }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView else { return }
            updateInfo(view)
        }

        func updateInfo(_ view: PDFView) {
            guard let document = view.document else { return }
            let index = view.currentPage.map { document.index(for: $0) } ?? 0
            session.pdfPageIndex = index
            let info = "Page \(index + 1) of \(document.pageCount)"
            if session.viewerInfo != info { session.viewerInfo = info }
        }
    }
}

// MARK: Audio and video

struct MediaPlayerView: NSViewRepresentable {
    let url: URL
    let version: Int

    final class Coordinator {
        var loadedKey = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        let key = "\(url.path)|\(version)"
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key
        view.player?.pause()
        view.player = AVPlayer(url: url)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        // Leaving the tab stops playback.
        view.player?.pause()
        view.player = nil
    }
}

// MARK: Quick Look

/// Office, iWork, RTF, fonts and other formats the system can preview.
struct QuickLookView: NSViewRepresentable {
    let url: URL
    let version: Int

    final class Coordinator {
        var loadedKey = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.shouldCloseWithWindow = false
        view.autostarts = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        let key = "\(url.path)|\(version)"
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key
        view.previewItem = url as NSURL
        view.refreshPreviewItem()
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        view.close()
    }
}

// MARK: Animated images

/// AppKit image view used for animated GIFs (SwiftUI's Image shows only the first frame).
struct AnimatedImageView: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = true
        view.isEditable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        if view.image !== image { view.image = image }
    }
}
