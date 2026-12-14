import SwiftUI
import AppKit

/// Preferences window: one grouped card per topic, one control per row, text only when something needs attention.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    /// Set only when the new-file folder can't be used.
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                } label: {
                    SettingLabel("Appearance", symbol: "circle.lefthalf.filled", tint: .indigo)
                }
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button(action: showInFinder) {
                            Text(AppSettings.displayPath(settings.newFileDirectory))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Show in Finder")
                        Button("Change…", action: choose)
                    }
                } label: {
                    SettingLabel("New Files", symbol: "folder.fill", tint: .blue)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if settings.newFileDirectory.path != AppSettings.defaultNewFileDirectory.path {
                    HStack {
                        Spacer()
                        Button("Restore Default") {
                            settings.newFileDirectory = AppSettings.defaultNewFileDirectory
                            check()
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: check)
    }

    private func showInFinder() {
        try? FileManager.default.createDirectory(at: settings.newFileDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.newFileDirectory)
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
        let path = settings.newFileDirectory.path
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: path, isDirectory: &isDir) {
            problem = nil   // created with the first new file
        } else if !isDir.boolValue {
            problem = "Not a folder"
        } else if !fm.isWritableFile(atPath: path) {
            problem = "No write permission"
        } else {
            problem = nil
        }
    }
}

/// Row title with a small tinted icon tile, in the style of System Settings.
private struct SettingLabel: View {
    let title: String
    let symbol: String
    let tint: Color

    init(_ title: String, symbol: String, tint: Color) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text(title)
        }
    }
}
