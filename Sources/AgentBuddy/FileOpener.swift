import AppKit
import AgentBuddyCore

/// Opens a file an agent's answer names, at its line, where the session runs:
/// in the editor window it runs in (VS Code and its relatives, or Zed), on the
/// server for a session on one; else in an editor that's open (or, for a
/// server, installed); else, on this Mac, in the app that opens such files.
enum FileOpener {
    enum Way: Equatable {
        /// The editor's command-line tool (`code -g file:42`), which brings that window forward.
        case tool(URL, [String], bundleID: String)
        /// A link the app opens: Zed's zed://ssh/….
        case link(URL, app: URL)
        /// The file, in the app macOS opens it with (no line).
        case file(URL)
        /// A folder, shown in Finder.
        case reveal(URL)
    }

    /// How `mention` would open, or why it can't. Blocking (it looks at the
    /// disk and the apps running): call it off the main thread.
    /// - Parameter folders: the session's, the first its own: a relative path is from there,
    ///   or from another of them that has it.
    static func way(_ mention: FileMention, folders: [String], host: String?, place: SessionPlace?,
                    apps: RunningApps = .now()) -> Result<Way, Problem> {
        if let host {
            return remote(mention.resolved(in: folders.first, home: FileMention.home(around: folders.first)), host: host, place: place, apps: apps)
        }
        let candidates = mention.isAbsolute || mention.path.hasPrefix("~") || folders.isEmpty
            ? [mention.resolved(in: folders.first, home: NSHomeDirectory())]
            : folders.map { mention.resolved(in: $0, home: NSHomeDirectory()) }
        var isFolder: ObjCBool = false
        guard let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path, isDirectory: &isFolder) }) else {
            return .failure(Problem("\(mention.path) isn't there\(folders.first.map { " (looked in \(URL(fileURLWithPath: $0).lastPathComponent))" } ?? "")."))
        }
        if isFolder.boolValue {
            return .success(.reveal(URL(fileURLWithPath: found.path)))
        }
        return .success(local(found, place: place, apps: apps))
    }

    struct Problem: Error, Equatable {
        var message: String

        init(_ message: String) {
            self.message = message
        }
    }

    private static func local(_ file: FileMention, place: SessionPlace?, apps: RunningApps) -> Way {
        // The editor the session runs in.
        switch place?.move {
        case .editorWindow(let cli?, _, _)?:
            return .tool(cli, ["-g", file.withPosition], bundleID: place!.bundleID)
        case .zed?:
            if let cli = zedTool(place!.appURL) {
                return .tool(cli, [file.withPosition], bundleID: place!.bundleID)
            }
        default:
            break
        }
        // An editor that's open.
        for family in EditorFamily.all {
            if let app = apps.first(bundleIDs: family.bundleIDs), let cli = family.cli(app.url) {
                return .tool(cli, ["-g", file.withPosition], bundleID: app.bundleID)
            }
        }
        if let zed = apps.all.first(where: { $0.bundleID.hasPrefix("dev.zed.Zed") }), let cli = zedTool(zed.url) {
            return .tool(cli, [file.withPosition], bundleID: zed.bundleID)
        }
        return .file(URL(fileURLWithPath: file.path))
    }

    private static func remote(_ file: FileMention, host: String, place: SessionPlace?, apps: RunningApps) -> Result<Way, Problem> {
        guard file.isAbsolute else {
            return .failure(Problem("Can't tell where \(file.path) is on \(host)."))
        }
        let position = (file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.path)
            + (file.line.map { ":\($0)" + (file.column.map { ":\($0)" } ?? "") } ?? "")
        // The editor window on the server the session runs in.
        switch place?.move {
        case .editorWindow(let cli?, let folderURI, _)?:
            // "vscode-remote://ssh-remote%2Bserver/home/me/app": the window's server, as VS Code names it.
            let prefix = "vscode-remote://"
            if folderURI.hasPrefix(prefix), let authority = folderURI.dropFirst(prefix.count).split(separator: "/").first {
                return .success(.tool(cli, ["-g", "--file-uri", "\(prefix)\(authority)\(position)"], bundleID: place!.bundleID))
            }
        case .zed(let target)?:
            if target.scheme == "zed", target.host == "ssh", let authority = target.path.split(separator: "/").first,
               let link = URL(string: "zed://ssh/\(authority)\(position)") {
                return .success(.link(link, app: place!.appURL))
            }
        default:
            break
        }
        // Connected from a terminal: an editor that can reach the server, open or installed.
        let vscodeAuthority = "ssh-remote%2B" + (host.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? host)
        for family in EditorFamily.all {
            if let app = apps.first(bundleIDs: family.bundleIDs), let cli = family.cli(app.url) {
                return .success(.tool(cli, ["-g", "--file-uri", "vscode-remote://\(vscodeAuthority)\(position)"], bundleID: app.bundleID))
            }
        }
        let zedLink = URL(string: "zed://ssh/\(host)\(position)")
        if let zed = apps.all.first(where: { $0.bundleID.hasPrefix("dev.zed.Zed") }), let zedLink {
            return .success(.link(zedLink, app: zed.url))
        }
        for family in EditorFamily.all {
            for id in family.bundleIDs {
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), let cli = family.cli(app) {
                    return .success(.tool(cli, ["-g", "--file-uri", "vscode-remote://\(vscodeAuthority)\(position)"], bundleID: id))
                }
            }
        }
        if let zed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.zed.Zed"), let zedLink {
            return .success(.link(zedLink, app: zed))
        }
        return .failure(Problem("Opening files on \(host) takes VS Code (with Remote - SSH) or Zed."))
    }

    /// Zed's command-line tool, which takes "file:42:7".
    private static func zedTool(_ app: URL) -> URL? {
        let cli = app.appendingPathComponent("Contents/MacOS/cli")
        return FileManager.default.isExecutableFile(atPath: cli.path) ? cli : nil
    }

    /// Opens it; nil when it did, else what went wrong.
    @MainActor
    static func open(_ way: Way) async -> String? {
        switch way {
        case let .tool(cli, arguments, bundleID):
            // The editor brings the window it opens the file in forward itself, as
            // Jump to has it do: Agent Buddy only lets it. (Bringing the app forward
            // here would raise whichever of its windows was in front last, over that one.)
            if #available(macOS 14.0, *) {
                NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
            }
            let result = await Task.detached(priority: .userInitiated) {
                ProcessRunner.run(cli, arguments, timeout: 15)
            }.value
            guard result?.status == 0 else {
                Jumper.activate(bundleID)
                return "\(cli.lastPathComponent) couldn't open it\(result.map { $0.text.isEmpty ? "" : ": " + $0.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160) } ?? ".")"
            }
            return nil
        case let .link(url, app):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            return await withCheckedContinuation { continuation in
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, error in
                    continuation.resume(returning: error.map { "It didn't open: \($0.localizedDescription)" })
                }
            }
        case .file(let url):
            return NSWorkspace.shared.open(url) ? nil : "No app opens \(url.lastPathComponent)."
        case .reveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return nil
        }
    }

    /// In words, for `--where … --file`.
    static func describe(_ way: Way) -> String {
        switch way {
        case let .tool(cli, arguments, bundleID):
            return "\(cli.lastPathComponent) \(arguments.joined(separator: " ")) (\(bundleID))"
        case let .link(url, app):
            return "open \(url.absoluteString) with \(app.deletingPathExtension().lastPathComponent)"
        case .file(let url):
            return "open \(url.path) in its app"
        case .reveal(let url):
            return "show \(url.path) in Finder"
        }
    }
}
