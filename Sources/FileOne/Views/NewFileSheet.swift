import SwiftUI
import AppKit
import FileOneCore
import KingServices

/// Pending 「新建」 sheet: target folder and the preselected type.
struct NewFileRequest: Identifiable, Equatable {
    let id = UUID()
    var folder: URL
    var type: NewItemType
    /// Set when creating inside a project folder (outline menu): the file is created right there.
    var projectID: UUID? = nil
}

/// One naming sheet for every new file (documents, boards, JSON, …): the base name is preselected,
/// the type tiles swap the extension, and any typed extension is kept as-is (spec 02 §5).
struct NewFileSheet: View {
    let workspace: Workspace
    @State private var directory: URL
    @State private var name: String
    @State private var type: NewItemType?
    @State private var error: String?
    /// Bumped to make the field reselect the base name after a tile changes the name.
    @State private var selectRequest = 0
    private let projectID: UUID?
    @Environment(\.dismiss) private var dismiss

    init(workspace: Workspace, request: NewFileRequest) {
        self.workspace = workspace
        projectID = request.projectID
        _directory = State(initialValue: request.folder)
        _type = State(initialValue: request.type)
        _name = State(initialValue: FileNaming.nextDefaultName(in: request.folder, base: request.type.baseName,
                                                               ext: request.type.fileExtension))
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ext: String { (trimmed as NSString).pathExtension }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("New", zh: "新建")).font(.ui(size: 17, weight: .semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Type", zh: "类型")).font(.ui(size: 12)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(NewItemType.allCases) { t in tile(t) }
                    customTile
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Name", zh: "名称")).font(.ui(size: 12)).foregroundStyle(.secondary)
                FileNameField(text: $name, selectRequest: selectRequest, onSubmit: create)
                    .frame(height: 28)
                    .accessibilityLabel(L("File Name", zh: "文件名"))
                Text(L("You can also type another extension, such as notes.yaml", zh: "也可以直接输入其他扩展名，如 notes.yaml"))
                    .font(.ui(size: 11)).foregroundStyle(.tertiary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Location", zh: "位置")).font(.ui(size: 12)).foregroundStyle(.secondary)
                Button(action: chooseLocation) {
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(locationTitle).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(L("Change…", zh: "更改…")).foregroundStyle(.secondary)
                    }
                    .font(.ui(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Location: \(locationTitle)", zh: "位置：\(locationTitle)"))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L("Cancel", zh: "取消"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Create", zh: "创建"), action: create)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onChange(of: name) { _, _ in
            error = nil
            type = NewItemType.forExtension(ext)
        }
    }

    private var locationTitle: String {
        if let id = projectID, let p = workspace.project(id) {
            let root = p.rootURL.standardizedFileURL.path
            let path = directory.standardizedFileURL.path
            guard path.hasPrefix(root) else { return AppSettings.displayPath(directory) }
            let rel = path.dropFirst(root.count).split(separator: "/").joined(separator: " / ")
            return rel.isEmpty ? p.name : p.name + " / " + rel
        }
        let lib = workspace.libraryRoot
        guard lib.contains(directory) else { return AppSettings.displayPath(directory) }
        let rel = lib.store.relativePath(of: directory) ?? ""
        return rel.isEmpty ? L("Space", zh: "空间") : L("Space / ", zh: "空间 / ") + rel.replacingOccurrences(of: "/", with: " / ")
    }

    /// Type tile: icon + full name, the whole cell is the hit area.
    private func tile(_ t: NewItemType) -> some View {
        let on = type == t
        return Button { pick(t) } label: {
            HStack(spacing: 8) {
                Image(systemName: t.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                Text(t.title)
                    .font(.ui(size: 12.5, weight: on ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .background(on ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(on ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.06), lineWidth: on ? 1.2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(".\(t.fileExtension)")
        .accessibilityLabel(t.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Lights up when the typed extension matches no preset type.
    private var customTile: some View {
        let on = type == nil
        return HStack(spacing: 8) {
            Image(systemName: "ellipsis.curlybraces")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 18)
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
            Text(on && !ext.isEmpty ? L("Custom .\(ext)", zh: "自定义 .\(ext)") : L("Custom", zh: "自定义"))
                .font(.ui(size: 12.5, weight: on ? .semibold : .regular))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .foregroundStyle(on ? Color.accentColor : Color.secondary)
        .background(on ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(on ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.18),
                          style: StrokeStyle(lineWidth: on ? 1.2 : 1, dash: on ? [] : [3, 2])))
        .help(L("Type any extension in the name, such as notes.yaml", zh: "在名称中输入任意扩展名，如 notes.yaml"))
    }

    /// Swaps the extension; an untouched default base name follows the type (未命名文档 ↔ 未命名画板).
    private func pick(_ t: NewItemType) {
        var base = (trimmed as NSString).deletingPathExtension
        let defaults = Set(NewItemType.allCases.map(\.baseName))
        if base.isEmpty || defaults.contains(where: { base == $0 || base.hasPrefix($0 + " ") }) {
            base = (FileNaming.nextDefaultName(in: directory, base: t.baseName, ext: t.fileExtension) as NSString)
                .deletingPathExtension
        }
        name = base + "." + t.fileExtension
        type = t
        selectRequest += 1
    }

    private func chooseLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        panel.prompt = L("Choose", zh: "选择")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        directory = projectID != nil ? url.standardizedFileURL : workspace.creatableFolder(url)
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        do {
            if let id = projectID {
                try workspace.createProjectFile(named: trimmed, in: directory, project: id)
            } else {
                try workspace.createFile(named: trimmed, in: directory)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// NSTextField that focuses itself and selects only the base name (on appear and on each `selectRequest`).
private struct FileNameField: NSViewRepresentable {
    @Binding var text: String
    var selectRequest: Int
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 14)
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        context.coordinator.lastSelect = selectRequest
        DispatchQueue.main.async { Self.selectBase(field) }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.lastSelect != selectRequest {
            context.coordinator.lastSelect = selectRequest
            DispatchQueue.main.async { Self.selectBase(field) }
        }
    }

    static func selectBase(_ field: NSTextField) {
        field.window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = FileNaming.baseNameRange(of: field.stringValue)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FileNameField
        var lastSelect = 0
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
