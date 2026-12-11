import SwiftUI
import AppKit

struct SettingsView: View {
    @Bindable var settings: AppSettings
    @State private var status: (ok: Bool, text: String)?

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                LabeledContent("New files") {
                    HStack {
                        Text(AppSettings.displayPath(settings.newFileDirectory))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Button("Choose…", action: choose)
                    }
                }
                if let status {
                    Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status.ok ? Color.green : Color.orange)
                        .font(.callout)
                }
                HStack {
                    Button("Reset to Default") {
                        settings.newFileDirectory = AppSettings.defaultNewFileDirectory
                        check()
                    }
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: settings.newFileDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(settings.newFileDirectory)
                    }
                }
            } header: {
                Text("Default Location")
            } footer: {
                Text("“New” creates files here unless you pick another folder in the dialog.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: check)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.newFileDirectory
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.newFileDirectory = url
        check()
    }

    private func check() {
        let url = settings.newFileDirectory
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            if !isDir.boolValue {
                status = (false, "This location is a file, not a folder.")
            } else if fm.isWritableFile(atPath: url.path) {
                status = (true, "FileOne can create files in this folder.")
            } else {
                status = (false, "FileOne doesn't have permission to write here. Choose another folder.")
            }
        } else {
            status = (true, "The folder will be created with your first new file.")
        }
    }
}
