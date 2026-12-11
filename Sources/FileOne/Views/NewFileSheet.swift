import SwiftUI
import AppKit
import FileOneCore

/// "New File" dialog: editable name with the base name pre-selected, and a location.
struct NewFileSheet: View {
    let workspace: Workspace
    @State var directory: URL
    @State private var name: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(workspace: Workspace, directory: URL) {
        self.workspace = workspace
        _directory = State(initialValue: directory)
        _name = State(initialValue: FileNaming.nextDefaultName(in: directory))
    }

    private var isBinaryName: Bool {
        let kind = FileKind.forExtension((name as NSString).pathExtension)
        return !kind.isText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New File").font(.title2.weight(.bold))
            VStack(alignment: .leading, spacing: 6) {
                Text("File name").font(.callout)
                FileNameField(text: $name, onSubmit: create)
                    .frame(height: 28)
                    .accessibilityLabel("File name")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Location").font(.callout)
                Button(action: chooseLocation) {
                    HStack {
                        Text(AppSettings.displayPath(directory))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Image(systemName: "folder").foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Choose a different folder for this file")
                .accessibilityLabel("Location, \(directory.path)")
                .accessibilityHint("Choose a folder")
            }
            if isBinaryName {
                Label("This creates an empty file. FileOne can't edit this type; use “Open in Default App” after creating it.",
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 400)
        .onChange(of: name) { _, _ in error = nil }
    }

    private func chooseLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { directory = url }
    }

    private func create() {
        do {
            try workspace.createFile(named: name, in: directory)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// NSTextField that selects only the base name when it first appears.
private struct FileNameField: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 14)
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                editor.selectedRange = FileNaming.baseNameRange(of: field.stringValue)
            }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FileNameField
        init(_ parent: FileNameField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.text = control.stringValue
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
