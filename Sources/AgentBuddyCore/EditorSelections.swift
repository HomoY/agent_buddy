import Foundation

/// What Agent Buddy's VS Code extension (Extensions/vscode-selection) says is
/// selected in VS Code and its kin: a file per window, written only while
/// Agent Buddy watches (its "watching" file is there), the window last in
/// front taken. No screen reader mode, and no Accessibility, needed.
public enum EditorSelections {
    public struct Shared: Equatable, Sendable, Decodable {
        /// "Visual Studio Code", "Cursor".
        public var app: String
        /// Inside the app: "/Applications/Visual Studio Code.app/Contents/Resources/app".
        public var appRoot: String
        public var window: String
        public var workspace: String?
        /// When its window last came to the front (ms since 1970).
        public var focusedAt: Double
        public var text: String
        /// On this Mac, or on `host`.
        public var file: String?
        public var host: String?
        /// The file's name, also for one that isn't on disk ("Untitled-1").
        public var name: String?
        public var start: Int?
        public var end: Int?
        /// In front instead of a text editor: a webview or a custom editor, such as
        /// LaTeX Workshop's PDF viewer (its selection only Accessibility sees).
        public var tab: Tab?
        /// VS Code's `editor.accessibilitySupport`: "off" means switching its
        /// accessibility on can't put it in screen reader mode.
        public var accessibilitySupport: String?

        public struct Tab: Equatable, Sendable, Decodable {
            /// "webview" or "custom".
            public var kind: String
            public var viewType: String?
            /// The tab's name: "05_cat.pdf", "View: 05_cat.pdf".
            public var label: String?
            /// A custom editor's file, on this Mac or on `host`.
            public var file: String?
            public var host: String?
        }

        public var lines: ClosedRange<Int>? {
            guard let start, let end, start > 0 else { return nil }
            return start...max(start, end)
        }
    }

    public static var folder: URL {
        Environment.workDirectory.appendingPathComponent("selections", isDirectory: true)
    }

    /// An agent window open: the extension may write (and says what's selected now).
    public static func startWatching(in folder: URL = folder) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let marker = folder.appendingPathComponent("watching")
        if !FileManager.default.fileExists(atPath: marker.path) {
            FileManager.default.createFile(atPath: marker.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
    }

    /// The last agent window closed (or Agent Buddy quits): it stops, and what it wrote goes.
    public static func stopWatching(in folder: URL = folder) {
        let manager = FileManager.default
        try? manager.removeItem(at: folder.appendingPathComponent("watching"))
        for file in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasPrefix("selection-") {
            try? manager.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    /// The window last in front's, of the app at `appPath` ("/Applications/Visual
    /// Studio Code.app"); nil if its extension hasn't written (it isn't installed).
    public static func latest(appPath: String, in folder: URL = folder) -> Shared? {
        let inside = appPath.hasSuffix("/") ? appPath : appPath + "/"
        var best: Shared?
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix("selection-") && name.hasSuffix(".json") {
            guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent(name).path),
                  let shared = try? JSONDecoder().decode(Shared.self, from: data),
                  shared.appRoot.hasPrefix(inside)
            else { continue }
            if best.map({ shared.focusedAt > $0.focusedAt }) ?? true {
                best = shared
            }
        }
        return best
    }
}
