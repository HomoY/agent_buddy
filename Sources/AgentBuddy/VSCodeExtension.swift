import AgentBuddyCore
import AppKit
import SwiftUI

/// Agent Buddy's VS Code extension (Extensions/vscode-selection), bundled with
/// the app as a .vsix: it tells Agent Buddy what you select in VS Code and its
/// kin, so they needn't be switched into screen reader mode. Installed with
/// each editor's own command-line tool.
enum VSCodeExtension {
    static let id = "homoy.agent-buddy-selection"

    /// The .vsix: in the app, else (a build run from the checkout) built beside it.
    static var package: URL? {
        if let bundled = Bundle.main.url(forResource: "agent-buddy-selection", withExtension: "vsix") {
            return bundled
        }
        let built = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/agent-buddy-selection.vsix")
        return FileManager.default.fileExists(atPath: built.path) ? built : nil
    }

    struct Editor: Identifiable, Equatable {
        var name: String
        var app: URL
        var cli: URL?
        var installed: Bool
        var id: String { app.path }
    }

    /// Where each editor keeps its extensions, under your home.
    static let folders: [String: String] = [
        "VS Code": ".vscode/extensions", "VS Code Insiders": ".vscode-insiders/extensions", "Cursor": ".cursor/extensions",
        "Windsurf": ".windsurf/extensions", "VSCodium": ".vscode-oss/extensions",
    ]

    /// The editors on this Mac, and whether each has it. Blocking (it looks at the disk).
    static func editors(home: URL = Environment.home) -> [Editor] {
        EditorFamily.all.compactMap { family in
            guard let app = family.bundleIDs.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first
            else { return nil }
            let folder = home.appendingPathComponent(folders[family.name] ?? ".vscode/extensions")
            let installed = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { $0.lowercased().hasPrefix(id + "-") }
            return Editor(name: family.name, app: app, cli: family.cli(app), installed: installed)
        }
    }

    /// Installs it in `editor`; nil when that worked, else why not. Blocking.
    static func install(in editor: Editor) -> String? {
        guard let package else { return "Agent Buddy's copy of the extension is missing." }
        guard let cli = editor.cli else { return "\(editor.name)'s command-line tool isn't in the app." }
        guard let result = ProcessRunner.run(cli, ["--install-extension", package.path, "--force"], timeout: 120) else {
            return "\(editor.name) didn't answer."
        }
        guard result.status == 0 else {
            let said = (result.text + String(decoding: result.errorOutput, as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(editor.name) couldn't install it" + (said.isEmpty ? "." : ": " + String(said.prefix(200)))
        }
        Diagnostics.log("selection: installed Agent Buddy's extension in \(editor.name)")
        return nil
    }
}

/// Settings › General › Selections: the extension, in each editor on this Mac.
struct VSCodeExtensionRow: View {
    /// For the tour's pictures: these editors, nothing looked at.
    static var preview: [VSCodeExtension.Editor]?
    @State private var editors: [VSCodeExtension.Editor] = Self.preview ?? []
    @State private var installing: String?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if editors.isEmpty {
                Text("VS Code: not on this Mac")
                    .foregroundStyle(.secondary)
            }
            ForEach(editors) { editor in
                HStack(spacing: 6) {
                    if editor.installed {
                        Label("\(editor.name): Agent Buddy's extension is installed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text("\(editor.name): ")
                        Button(installing == editor.id ? "Installing\u{2026}" : "Install Agent Buddy's Extension") {
                            install(editor)
                        }
                        .disabled(installing != nil)
                    }
                }
            }
            if let problem {
                Text(problem)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .uiFont(11.5)
        .help("A small extension of Agent Buddy's own, for VS Code and its kin: it tells Agent Buddy, on this Mac, what you select (also in a window on a server), only while an agent window is open. No screen reader mode, no sounds, no Accessibility needed. Nothing leaves the Mac.")
        .onAppear(perform: look)
    }

    private func look() {
        guard Self.preview == nil else { return }
        Task.detached(priority: .utility) {
            let found = VSCodeExtension.editors()
            await MainActor.run { editors = found }
        }
    }

    private func install(_ editor: VSCodeExtension.Editor) {
        installing = editor.id
        problem = nil
        Task.detached(priority: .userInitiated) {
            let failed = VSCodeExtension.install(in: editor)
            let found = VSCodeExtension.editors()
            await MainActor.run {
                installing = nil
                problem = failed
                editors = found
            }
        }
    }
}
