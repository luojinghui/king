import SwiftUI
import AppKit
import FileOneCore

struct ImageContentView: View {
    let session: DocumentSession
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                if let image {
                    let fit = fittedSize(image.size, in: CGSize(width: geo.size.width - 64, height: geo.size.height - 96))
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: fit.width * session.zoom, height: fit.height * session.zoom)
                        .padding(EdgeInsets(top: 32, leading: 32, bottom: 64, trailing: 32))
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                        .accessibilityLabel(session.displayName)
                } else if failed {
                    UnsupportedFileView(session: session, reason: "The image couldn't be decoded.")
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .task(id: "\(session.url.path)|\(session.contentVersion)") {
            let url = session.url
            let loaded = await Task.detached { NSImage(contentsOf: url) }.value
            image = loaded
            failed = loaded == nil
        }
    }

    private func fittedSize(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return size }
        let scale = min(1, min(box.width / size.width, box.height / size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

struct UnsupportedFileView: View {
    let session: DocumentSession
    var reason: String?

    private var kindDescription: String {
        switch session.kind {
        case .pdf: return "PDF document"
        case .image: return "Image"
        default:
            let ext = session.url.pathExtension.uppercased()
            return ext.isEmpty ? "Binary file" : "\(ext) file"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: session.url.path))
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text(session.displayName).font(.title3.weight(.semibold))
            VStack(spacing: 4) {
                Text(kindDescription)
                Text(ByteCountFormatter.string(fromByteCount: session.fileSize, countStyle: .file))
                if let date = session.diskModificationDate {
                    Text("Modified \(date.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            Text(reason ?? (session.kind == .pdf
                 ? "A built-in PDF viewer is planned. Open it in the default app for now."
                 : "FileOne can't preview this file type yet."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            HStack {
                Button("Open in Default App") { FileService.openWithDefaultApp(session.url) }
                    .keyboardShortcut(.defaultAction)
                Button("Show in Finder") { FileService.revealInFinder(session.url) }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
