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

/// Settings › General › Selections: one tick box for VS Code's selections, through
/// Agent Buddy's extension; ticked while it's missing, it offers to install it.
struct VSCodeExtensionToggle: View {
    @ObservedObject var settings: AppSettings
    /// For the tour's pictures: these editors, nothing looked at.
    static var preview: [VSCodeExtension.Editor]?
    @State private var editors: [VSCodeExtension.Editor] = Self.preview ?? []
    @State private var installing = false
    @State private var problem: String?

    /// What the extension does, for the reminder and when pointed at.
    static let does = "It tells Agent Buddy, on this Mac, what you select there (in a window on a server too), "
        + "only while an agent window is open, so it shows by the message box and goes with your next prompt. "
        + "No Accessibility, no screen reader mode, no sounds; nothing leaves the Mac."
    /// Why VS Code needs it, shown when pointed at.
    static let why = "VS Code (and Cursor, Windsurf, VSCodium) keeps what you select to itself: other apps can't see it. "
        + "Agent Buddy's small extension for it shares it. " + does

    private var missing: [VSCodeExtension.Editor] { editors.filter { !$0.installed } }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle("VS Code extension support", isOn: Binding(
                get: { settings.selectionExtension },
                set: { on in
                    settings.selectionExtension = on
                    SelectionWatcher.shared.extensionChanged()
                    if on {
                        remind()
                    }
                }))
            if settings.selectionExtension {
                if installing {
                    Text("Installing\u{2026}")
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                } else if !missing.isEmpty {
                    HStack(spacing: 4) {
                        Text("Not installed in \(Self.names(missing)) yet.")
                            .foregroundStyle(.secondary)
                        Button("Install") { install() }
                            .buttonStyle(.link)
                    }
                    .padding(.leading, 20)
                }
                if let problem {
                    Text(problem)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 20)
                }
            }
        }
        .help(Self.why)
        .onAppear(perform: look)
    }

    /// "VS Code", "VS Code and Cursor", "VS Code, Cursor and Windsurf".
    static func names(_ editors: [VSCodeExtension.Editor]) -> String {
        let names = editors.map(\.name)
        guard names.count > 1 else { return names.first ?? "VS Code" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    private func look() {
        guard Self.preview == nil else { return }
        Task.detached(priority: .utility) {
            let found = VSCodeExtension.editors()
            await MainActor.run { editors = found }
        }
    }

    /// Just ticked: if an editor on this Mac hasn't the extension, offer to install it.
    private func remind() {
        guard Self.preview == nil else { return }
        Task.detached(priority: .userInitiated) {
            let found = VSCodeExtension.editors()
            await MainActor.run {
                editors = found
                let missing = found.filter { !$0.installed }
                guard !missing.isEmpty, settings.selectionExtension else { return }
                let alert = NSAlert()
                alert.messageText = "Install Agent Buddy's extension in \(Self.names(missing))?"
                alert.informativeText = "\(Self.names(missing)) keeps what you select to itself: other apps can't see it. "
                    + "Agent Buddy's small extension for it shares it. " + Self.does
                alert.addButton(withTitle: "Install")
                alert.addButton(withTitle: "Not Now")
                if alert.runModal() == .alertFirstButtonReturn {
                    install()
                }
            }
        }
    }

    private func install() {
        let missing = missing
        guard !missing.isEmpty, !installing else { return }
        installing = true
        problem = nil
        Task.detached(priority: .userInitiated) {
            let failed = missing.compactMap { VSCodeExtension.install(in: $0) }
            let found = VSCodeExtension.editors()
            await MainActor.run {
                installing = false
                problem = failed.isEmpty ? nil : failed.joined(separator: " ")
                editors = found
            }
        }
    }
}
