import Foundation

/// What a backup holds of an agent: its chats, its memory and instructions,
/// or its settings.
public enum BackupKind: String, Codable, CaseIterable, Sendable {
    case chats
    case memory
    case settings
}

/// One part of what an agent keeps on this Mac, as counted for a backup.
public struct BackupItem: Codable, Equatable, Sendable, Identifiable {
    /// "claude", "codex", "copilot" or "agentbuddy".
    public var owner: String
    public var kind: BackupKind
    public var files: Int
    public var bytes: Int64
    public var oldest: Date?
    public var newest: Date?

    public init(owner: String, kind: BackupKind, files: Int, bytes: Int64, oldest: Date? = nil, newest: Date? = nil) {
        self.owner = owner
        self.kind = kind
        self.files = files
        self.bytes = bytes
        self.oldest = oldest
        self.newest = newest
    }

    public var id: String { owner + "." + kind.rawValue }
}

/// What a backup file says about itself, at its top: when it was made, from
/// which home folder (for chats kept by folder), and what it holds.
public struct BackupManifest: Codable, Equatable, Sendable {
    public var format = 1
    public var made: Date
    public var app: String
    public var home: String
    public var items: [BackupItem]

    public init(made: Date, app: String, home: String, items: [BackupItem]) {
        self.made = made
        self.app = app
        self.home = home
        self.items = items
    }
}

/// Every agent's chats, memory and settings, gathered into one zip you choose
/// where to keep, and brought back in from one: on this Mac or another. Nothing
/// is backed up by itself. Sign-ins and keys never go in a backup.
public enum Backup {
    public static let manifestName = "AgentBuddyBackup.json"

    /// Where each agent keeps its things.
    public struct Roots: Sendable {
        public var claude: URL
        /// Claude Code's own file beside its folder: MCP servers, trusted folders, account details.
        public var claudeJSON: URL
        public var codex: URL
        public var copilot: URL
        public var home: URL

        public init(claude: URL, claudeJSON: URL, codex: URL, copilot: URL, home: URL) {
            self.claude = claude
            self.claudeJSON = claudeJSON
            self.codex = codex
            self.copilot = copilot
            self.home = home
        }

        public static func standard() -> Roots {
            let home = Environment.home
            let claude = Environment.claudeConfigDir
            // With CLAUDE_CONFIG_DIR set, .claude.json lives in that folder.
            let claudeJSON = claude.lastPathComponent == ".claude" && claude.deletingLastPathComponent().path == home.path
                ? home.appendingPathComponent(".claude.json") : claude.appendingPathComponent(".claude.json")
            return Roots(claude: claude, claudeJSON: claudeJSON, codex: Environment.codexHome,
                         copilot: home.appendingPathComponent(".copilot"), home: home)
        }

        /// The folder an archive path's first part stands for.
        func root(_ prefix: String) -> URL? {
            switch prefix {
            case "claude": return claude
            case "codex": return codex
            case "copilot": return copilot
            default: return nil
            }
        }
    }

    /// A file to back up: where it is, and its path in the backup.
    public struct File: Equatable, Sendable {
        public var archivePath: String
        public var url: URL
        public var bytes: Int64
        public var modified: Date?
    }

    public static let owners = ["claude", "codex", "copilot"]

    /// Never in a backup, wherever they are: sign-ins, keys and lock files.
    static func isSecret(_ name: String) -> Bool {
        let lower = name.lowercased()
        return [".credentials.json", "auth.json", "auth.json.lock", "auth.lock", ".ds_store"].contains(lower)
            || lower.hasSuffix(".pem") || lower.hasSuffix(".key") || lower.hasSuffix(".lock")
    }

    /// What each part is, relative to its agent's folder: a file, or a folder
    /// (`/` at the end) taken whole but for what's left out.
    static func rules(owner: String, kind: BackupKind) -> (take: [String], leave: [String]) {
        switch (owner, kind) {
        case ("claude", .chats):
            return (["projects/", "history.jsonl", "file-history/", "plans/"], ["projects/*/memory/"])
        case ("claude", .memory):
            return (["projects/*/memory/", "CLAUDE.md", "rules/", "agent-memory/"], [])
        case ("claude", .settings):
            return (["settings.json", "keybindings.json", "themes/", "skills/", "commands/", "output-styles/", "agents/", "workflows/",
                     "plugins/installed_plugins.json", "plugins/known_marketplaces.json"], ["skills/.trash/"])
        case ("codex", .chats):
            return (["sessions/", "archived_sessions/", "history.jsonl", "session_index.jsonl"], [])
        case ("codex", .memory):
            return (["AGENTS.md", "memories/", "memories_1.sqlite", "memories_1.sqlite-wal", "memories_1.sqlite-shm"], [])
        case ("codex", .settings):
            return (["config.toml", "hooks.json", "prompts/", "skills/", "rules/"], [])
        case ("copilot", .chats):
            return (["session-state/"], [])
        default:
            return ([], [])
        }
    }

    /// The files of one part, by its rules; secrets never.
    public static func files(owner: String, kind: BackupKind, roots: Roots = .standard()) -> [File] {
        guard let root = roots.root(owner) else { return [] }
        let (take, leave) = rules(owner: owner, kind: kind)
        let manager = FileManager.default
        var found: [File] = []
        func left(_ relative: String) -> Bool {
            leave.contains { pattern in matches(relative, pattern) }
        }
        // Linked files (a dotfiles setup) are taken for what they point to: zip reads through the link.
        func add(_ url: URL, _ relative: String) {
            guard !isSecret(url.lastPathComponent), !left(relative) else { return }
            let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { return }
            found.append(File(archivePath: owner + "/" + relative, url: url, bytes: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate))
        }
        // Folders walked whole, and a linked folder inside one (a skill kept elsewhere) too, each once.
        var walked = Set<String>()
        func walk(_ folder: URL, _ relative: String) {
            guard walked.insert(folder.resolvingSymlinksInPath().path).inserted, !left(relative + "/"),
                  let walker = manager.enumerator(atPath: folder.path) else { return }
            // Paths relative to the folder, as walked (a URL walk may name /var as /private/var).
            for case let inside as String in walker {
                let url = folder.appendingPathComponent(inside)
                let type = (try? manager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
                var isFolder: ObjCBool = false
                if type == .typeSymbolicLink, manager.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
                    walk(url, relative + "/" + inside)
                } else {
                    add(url, relative + "/" + inside)
                }
            }
        }
        for pattern in take {
            for match in expand(pattern, in: root) {
                let relative = String(match.path.dropFirst(root.path.count + 1))
                if pattern.hasSuffix("/") {
                    walk(match, relative)
                } else {
                    add(match, relative)
                }
            }
        }
        if owner == "claude", kind == .settings, manager.fileExists(atPath: roots.claudeJSON.path) {
            let values = try? roots.claudeJSON.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            found.append(File(archivePath: "claude.json", url: roots.claudeJSON, bytes: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate))
        }
        // One of each, should rules overlap.
        var seen = Set<String>()
        return found.filter { seen.insert($0.archivePath).inserted }
    }

    /// Each agent's chats, memory and settings, counted.
    public static func scan(roots: Roots = .standard()) -> [BackupItem] {
        owners.flatMap { owner in
            BackupKind.allCases.compactMap { kind -> BackupItem? in
                guard !rules(owner: owner, kind: kind).take.isEmpty else { return nil }
                let list = files(owner: owner, kind: kind, roots: roots)
                let dates = list.compactMap(\.modified)
                return BackupItem(owner: owner, kind: kind, files: chats(in: list, owner: owner, kind: kind),
                                  bytes: list.reduce(0) { $0 + $1.bytes }, oldest: dates.min(), newest: dates.max())
            }
        }
    }

    /// How many to say: for chats, the conversations (not every file they keep); else the files.
    static func chats(in list: [File], owner: String, kind: BackupKind) -> Int {
        guard kind == .chats else { return list.count }
        switch owner {
        case "claude":
            // A transcript right inside a project's folder is one conversation.
            return list.filter { $0.archivePath.hasPrefix("claude/projects/") && $0.archivePath.hasSuffix(".jsonl")
                && $0.archivePath.split(separator: "/").count == 4 }.count
        case "codex":
            return list.filter { $0.url.lastPathComponent.hasPrefix("rollout-") }.count
        case "copilot":
            return Set(list.compactMap { $0.archivePath.split(separator: "/").dropFirst(2).first.map(String.init) }).count
        default:
            return list.count
        }
    }

    /// "projects/*/memory/" against a path, a folder pattern matching what's inside it.
    static func matches(_ path: String, _ pattern: String) -> Bool {
        let parts = pattern.split(separator: "/", omittingEmptySubsequences: true)
        let names = path.split(separator: "/", omittingEmptySubsequences: true)
        guard names.count >= parts.count else { return false }
        if !pattern.hasSuffix("/"), names.count != parts.count { return false }
        return zip(parts, names).allSatisfy { $0 == "*" || $0 == $1 }
    }

    /// A rule's paths that exist: "projects/*/memory/" is each project's memory folder.
    static func expand(_ pattern: String, in root: URL) -> [URL] {
        let manager = FileManager.default
        var current = [root]
        for part in pattern.split(separator: "/") {
            current = current.flatMap { folder -> [URL] in
                if part == "*" {
                    // By name, under the folder as given: paths stay under the root as it's named.
                    return ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
                        .map { folder.appendingPathComponent($0) }.filter(isFolder)
                }
                let next = folder.appendingPathComponent(String(part))
                return manager.fileExists(atPath: next.path) ? [next] : []
            }
        }
        return current
    }

    static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    // MARK: - Writing one

    /// Writes the files and `extra` ones (path, contents) into a zip at `zip`,
    /// the manifest at its top. Blocking; `progress` is told files done of all.
    public static func write(
        _ list: [File], extra: [(String, Data)], manifest: BackupManifest, to zip: URL,
        progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) throws {
        let manager = FileManager.default
        let stage = manager.temporaryDirectory.appendingPathComponent("AgentBuddy-backup-\(UUID().uuidString.prefix(8))")
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: stage) }
        // Each file by a link at its path in the backup: zip takes what it points to. Those with a
        // sign-in inside, without it.
        var names: [String] = []
        for file in list {
            let link = stage.appendingPathComponent(file.archivePath)
            try manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = withoutSignIn(file) {
                try data.write(to: link)
            } else {
                try manager.createSymbolicLink(at: link, withDestinationURL: file.url)
            }
            names.append(file.archivePath)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        for (path, data) in [(manifestName, try encoder.encode(manifest))] + extra {
            let target = stage.appendingPathComponent(path)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
            names.insert(path, at: 0)
        }
        // Written beside it first: a backup already there is only replaced once the new one is whole.
        let partial = zip.deletingLastPathComponent().appendingPathComponent(".\(zip.lastPathComponent).partial")
        try? manager.removeItem(at: partial)
        defer { try? manager.removeItem(at: partial) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = stage
        process.arguments = ["-X", "-@", partial.path]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let total = names.count
        let counter = Counter()
        output.fileHandleForReading.readabilityHandler = { handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            let added = text.components(separatedBy: "adding: ").count - 1
            if added > 0 {
                progress(counter.add(added), total)
            }
        }
        input.fileHandleForWriting.write(Data((names.joined(separator: "\n") + "\n").utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        output.fileHandleForReading.readabilityHandler = nil
        guard process.terminationStatus == 0 else {
            throw ReadError("zip stopped (\(process.terminationStatus)) before the backup was written.")
        }
        if manager.fileExists(atPath: zip.path) {
            _ = try manager.replaceItemAt(zip, withItemAt: partial)
        } else {
            try manager.moveItem(at: partial, to: zip)
        }
        progress(total, total)
    }

    /// Keys that are a sign-in, in Claude Code's ~/.claude.json: an API key's. Left out of backups.
    static let signInKeys = ["primaryApiKey"]

    /// A file's contents without the sign-in it holds, if it holds one: nil, take it as it is.
    static func withoutSignIn(_ file: File) -> Data? {
        guard file.archivePath == "claude.json", let data = try? Data(contentsOf: file.url),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              signInKeys.contains(where: { object[$0] != nil })
        else { return nil }
        for key in signInKeys {
            object.removeValue(forKey: key)
        }
        return try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
    }

    private final class Counter: @unchecked Sendable {
        private var value = 0
        private let lock = NSLock()

        func add(_ count: Int) -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += count
            return value
        }
    }

    // MARK: - Bringing one in

    /// What a backup says it holds, read from its top.
    public static func manifest(of zip: URL) -> BackupManifest? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", zip.path, manifestName]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return process.terminationStatus == 0 ? try? decoder.decode(BackupManifest.self, from: data) : nil
    }

    public struct Restored: Equatable, Sendable {
        public var added = 0
        public var replaced = 0
        /// Already here, and kept as they are.
        public var kept = 0
        /// Lists both had (prompt history, Codex's chat names): the backup's lines added to this Mac's.
        public var merged = 0
        /// Couldn't be brought in, and why the first one couldn't; the rest went on regardless.
        public var failed = 0
        public var problem: String?
        /// The `extra` files' contents (Agent Buddy's settings), by path.
        public var extra: [String: Data] = [:]
    }

    /// Brings the parts in `items` ("claude.chats"…) back into their agents'
    /// folders: what's missing added; what's here kept, or with `replace`, the
    /// backup's put in its place. Chats kept by folder (Claude Code's) follow a
    /// home folder that's changed. `extra` paths come back as data. Blocking.
    public static func restore(
        _ zip: URL, items: Set<String>, replace: Bool, extra: [String] = [], roots: Roots = .standard(),
        progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) throws -> Restored {
        guard let manifest = manifest(of: zip) else { throw ReadError("This isn't an Agent Buddy backup, or it can't be read.") }
        let manager = FileManager.default
        let stage = manager.temporaryDirectory.appendingPathComponent("AgentBuddy-restore-\(UUID().uuidString.prefix(8))")
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: stage) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, stage.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ReadError("The backup couldn't be opened (ditto \(process.terminationStatus)).") }

        // A link where a part's folder or file should be would lead the moves outside it: not opened.
        for top in owners + ["claude.json"] + extra {
            let type = (try? manager.attributesOfItem(atPath: stage.appendingPathComponent(top).path))?[.type] as? FileAttributeType
            if type == .typeSymbolicLink {
                throw ReadError("This backup has a link where \(top) should be, so it wasn't opened.")
            }
        }
        var restored = Restored()
        for path in extra {
            restored.extra[path] = try? Data(contentsOf: stage.appendingPathComponent(path))
        }
        // Claude Code names a project's folder by its path: under another home, the new one's.
        let oldPrefix = Projects.claudeName(of: manifest.home)
        let newPrefix = Projects.claudeName(of: roots.home.path)
        var moves: [(URL, URL)] = []
        for owner in owners {
            let from = stage.appendingPathComponent(owner)
            guard let root = roots.root(owner), let walker = manager.enumerator(atPath: from.path) else { continue }
            for case let inside as String in walker {
                let file = from.appendingPathComponent(inside)
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                var relative = inside
                guard let kind = kind(of: relative, owner: owner), items.contains(owner + "." + kind.rawValue), !isSecret(file.lastPathComponent) else { continue }
                if owner == "claude", relative.hasPrefix("projects/"), oldPrefix != newPrefix {
                    let parts = relative.split(separator: "/", maxSplits: 2).map(String.init)
                    if parts.count == 3, parts[1].hasPrefix(oldPrefix) {
                        relative = "projects/" + newPrefix + parts[1].dropFirst(oldPrefix.count) + "/" + parts[2]
                    }
                }
                moves.append((file, root.appendingPathComponent(relative)))
            }
        }
        if items.contains("claude.settings") {
            let file = stage.appendingPathComponent("claude.json")
            if manager.fileExists(atPath: file.path) {
                moves.append((file, roots.claudeJSON))
            }
        }
        for (index, (file, target)) in moves.enumerated() {
            do {
                try bringIn(file, to: target, replace: replace, into: &restored)
            } catch {
                // One that can't be (a locked file, a full disk): counted, and the rest go on.
                restored.failed += 1
                if restored.problem == nil {
                    restored.problem = "\(target.lastPathComponent): \(error.localizedDescription)"
                }
            }
            if index % 50 == 0 {
                progress(index, moves.count)
            }
        }
        progress(moves.count, moves.count)
        return restored
    }

    /// Lists that both Macs add to: the backup's lines joined to this Mac's, never one put over the other.
    static func isShared(_ target: URL) -> Bool {
        ["history.jsonl", "session_index.jsonl"].contains(target.lastPathComponent)
    }

    /// One file of a backup into its place: added if missing; if there, kept, or with `replace` the
    /// backup's put in. A link there (a dotfiles setup) has what it points to replaced, the link kept;
    /// shared lists and ~/.claude.json are joined rather than replaced.
    static func bringIn(_ file: URL, to target: URL, replace: Bool, into restored: inout Restored) throws {
        let manager = FileManager.default
        // There at all, a link that leads nowhere included.
        let here = (try? manager.attributesOfItem(atPath: target.path)) != nil
        guard here else {
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: file, to: target)
            restored.added += 1
            return
        }
        let real = target.resolvingSymlinksInPath()
        guard manager.fileExists(atPath: real.path) else {
            restored.kept += 1
            return
        }
        if isShared(target) || target.lastPathComponent == ".claude.json" {
            let joined = target.lastPathComponent == ".claude.json" ? try joinSettings(file, into: real) : try joinLines(file, into: real)
            if joined {
                restored.merged += 1
            } else {
                restored.kept += 1
            }
            return
        }
        if replace, !manager.contentsEqual(atPath: file.path, andPath: real.path) {
            _ = try manager.replaceItemAt(real, withItemAt: file)
            restored.replaced += 1
        } else {
            restored.kept += 1
        }
    }

    /// The backup's lines that this Mac's list hasn't got, added at its end. Whether any were.
    static func joinLines(_ file: URL, into target: URL) throws -> Bool {
        let theirs = try String(contentsOf: file, encoding: .utf8)
        let ours = try String(contentsOf: target, encoding: .utf8)
        let have = Set(ours.split(separator: "\n", omittingEmptySubsequences: true))
        let new = theirs.split(separator: "\n", omittingEmptySubsequences: true).filter { !have.contains($0) }
        guard !new.isEmpty else { return false }
        let joined = (ours.isEmpty || ours.hasSuffix("\n") ? ours : ours + "\n") + new.joined(separator: "\n") + "\n"
        try joined.write(to: target, atomically: true, encoding: .utf8)
        return true
    }

    /// ~/.claude.json: what the backup has and this Mac hasn't (a setting, a project's entry) added;
    /// this Mac's own (its sign-in, its folders' trust) kept. Whether anything was added.
    static func joinSettings(_ file: URL, into target: URL) throws -> Bool {
        guard let theirs = (try JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any],
              var ours = (try JSONSerialization.jsonObject(with: Data(contentsOf: target))) as? [String: Any]
        else { throw ReadError("~/.claude.json isn't readable as JSON, so it was left as it is.") }
        var added = false
        for (key, value) in theirs where !signInKeys.contains(key) {
            if ours[key] == nil {
                ours[key] = value
                added = true
            } else if key == "projects", var mine = ours[key] as? [String: Any], let others = value as? [String: Any] {
                for (project, entry) in others where mine[project] == nil {
                    mine[project] = entry
                    added = true
                }
                ours[key] = mine
            }
        }
        guard added else { return false }
        try JSONSerialization.data(withJSONObject: ours, options: [.prettyPrinted]).write(to: target, options: .atomic)
        return true
    }

    /// Which part a path in a backup belongs to, by the same rules it was made with.
    static func kind(of relative: String, owner: String) -> BackupKind? {
        // Memory first: Claude Code's sits inside its chats' folder.
        for kind in [BackupKind.memory, .settings, .chats] {
            let (take, leave) = rules(owner: owner, kind: kind)
            if leave.contains(where: { matches(relative, $0) }) { continue }
            if take.contains(where: { matches(relative, $0) }) {
                return kind
            }
        }
        return nil
    }
}

// MARK: - Chosen chats

extension Backup {
    /// The files of chosen chats: a Claude Code chat's log and its folder (its
    /// sub-agents' logs, large tool results), a Codex chat's log and its thread
    /// names; and Claude Code's memory of each folder in `memoryOf`. Chats on
    /// servers aren't on this Mac: left out.
    public static func files(chats: [ProjectSession], memoryOf folders: [String] = [], roots: Roots = .standard()) -> [File] {
        let manager = FileManager.default
        var found: [File] = []
        func add(_ url: URL, owner: String, root: URL) {
            guard !isSecret(url.lastPathComponent), let relative = relative(url.path, under: root) else { return }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { return }
            found.append(File(archivePath: owner + "/" + relative, url: url, bytes: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate))
        }
        func addFolder(_ folder: URL, owner: String, root: URL) {
            guard let walker = manager.enumerator(atPath: folder.path) else { return }
            for case let inside as String in walker {
                add(folder.appendingPathComponent(inside), owner: owner, root: root)
            }
        }
        let local = chats.filter { $0.host == nil && $0.path != nil }
        for chat in local {
            let log = URL(fileURLWithPath: chat.path ?? "")
            switch chat.agent {
            case .claude:
                add(log, owner: "claude", root: roots.claude)
                addFolder(log.deletingPathExtension(), owner: "claude", root: roots.claude)
            case .codex:
                add(log, owner: "codex", root: roots.codex)
            default:
                continue
            }
        }
        if local.contains(where: { $0.agent == .codex }) {
            add(roots.codex.appendingPathComponent("session_index.jsonl"), owner: "codex", root: roots.codex)
        }
        for folder in Set(folders) {
            // Claude Code's folder for the project: where its chats are, else as it names it.
            let projectFolder = local.first { $0.folder == folder && $0.agent == .claude }?.path
                .map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
                ?? roots.claude.appendingPathComponent("projects").appendingPathComponent(Projects.claudeName(of: folder))
            addFolder(projectFolder.appendingPathComponent("memory"), owner: "claude", root: roots.claude)
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.archivePath).inserted }
    }

    /// Files as a backup's parts: each agent's chats and memory, counted.
    public static func items(of files: [File]) -> [BackupItem] {
        var grouped: [String: [File]] = [:]
        var order: [String] = []
        for file in files {
            let parts = file.archivePath.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, let kind = kind(of: parts[1], owner: parts[0]) else { continue }
            let id = parts[0] + "." + kind.rawValue
            if grouped[id] == nil {
                order.append(id)
            }
            grouped[id, default: []].append(file)
        }
        return order.compactMap { id -> BackupItem? in
            guard let list = grouped[id], let dot = id.firstIndex(of: "."), let kind = BackupKind(rawValue: String(id[id.index(after: dot)...])) else { return nil }
            let owner = String(id[..<dot])
            let dates = list.compactMap(\.modified)
            return BackupItem(owner: owner, kind: kind, files: chats(in: list, owner: owner, kind: kind),
                              bytes: list.reduce(0) { $0 + $1.bytes }, oldest: dates.min(), newest: dates.max())
        }
    }

    /// A path inside `root`, relative to it, however the root is named (/var or /private/var).
    static func relative(_ path: String, under root: URL) -> String? {
        let bases = [root.path, root.resolvingSymlinksInPath().path, "/private" + root.path]
        for base in bases where path.hasPrefix(base + "/") {
            return String(path.dropFirst(base.count + 1))
        }
        return nil
    }
}
