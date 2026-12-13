import Foundation

/// A session in a project: what its log's first and last lines say, cheap
/// enough to read for every session there is.
public struct ProjectSession: Codable, Equatable, Sendable, Identifiable {
    public var agent: Agent
    public var sessionID: String
    /// Its log: on this Mac, or on the server.
    public var path: String?
    /// The server, or nil for this Mac.
    public var host: String?
    public var folder: String
    /// Its name (`/rename`, or the agent's own title for it).
    public var title: String?
    /// The first line of its first prompt.
    public var firstPrompt: String?
    public var lastUsed: Date

    public init(agent: Agent, sessionID: String, path: String?, host: String?, folder: String,
                title: String?, firstPrompt: String?, lastUsed: Date) {
        self.agent = agent
        self.sessionID = sessionID
        self.path = path
        self.host = host
        self.folder = folder
        self.title = title
        self.firstPrompt = firstPrompt
        self.lastUsed = lastUsed
    }

    /// Its agent window's key: "agent|server|session".
    public var id: String { "\(agent.rawValue)|\(host ?? "")|\(sessionID)" }
    public var name: String { title ?? firstPrompt ?? "Untitled session" }
}

/// What you've said about a project, kept by Agent Buddy: its folder is what
/// the agents know it by.
public struct ProjectNote: Codable, Equatable, Sendable {
    /// Its name, else its folder's.
    public var name: String?
    public var about: String?
    public var starred = false
    public var hidden = false
    /// Added by hand (a folder chosen): listed before any session there.
    public var added: Date?

    public init(name: String? = nil, about: String? = nil, starred: Bool = false, hidden: Bool = false, added: Date? = nil) {
        self.name = name
        self.about = about
        self.starred = starred
        self.hidden = hidden
        self.added = added
    }

    /// Nothing said: not worth keeping.
    public var isEmpty: Bool { self == ProjectNote() }
}

/// A folder agents work in, as Claude's projects are: its sessions, and what
/// you've said about it.
public struct Project: Equatable, Sendable, Identifiable {
    public var folder: String
    /// The server, or nil for this Mac.
    public var host: String?
    /// The newest first.
    public var sessions: [ProjectSession]
    public var note: ProjectNote

    public init(folder: String, host: String?, sessions: [ProjectSession], note: ProjectNote) {
        self.folder = folder
        self.host = host
        self.sessions = sessions
        self.note = note
    }

    /// As a WorkFolder's is: server and path.
    public var id: String { Projects.id(folder: folder, host: host) }
    public var folderName: String { URL(fileURLWithPath: folder).lastPathComponent }
    public var name: String { note.name ?? folderName }
    /// When a session there was last used, else when it was added.
    public var lastUsed: Date { sessions.first?.lastUsed ?? note.added ?? .distantPast }
    /// Those that worked there, the latest first.
    public var agents: [Agent] {
        var seen: [Agent] = []
        for session in sessions where !seen.contains(session.agent) {
            seen.append(session.agent)
        }
        return seen
    }
}

public enum Projects {
    public static func id(folder: String, host: String?) -> String { (host ?? "") + "|" + folder }

    // MARK: - Sessions on this Mac

    /// Every Claude Code and Codex session on this Mac, newest first, each read
    /// once: `known` (from before) is kept for logs not changed since. Blocking.
    public static func local(known: [String: ProjectSession] = [:], roots: TranscriptWatcher.Roots = .standard()) -> [ProjectSession] {
        let logs = SessionHistoryReader.recentLogs(since: .distantPast, roots: roots).filter { $0.agent == .claude || $0.agent == .codex }
        var names: [String: String]?
        var found: [ProjectSession] = []
        for log in logs {
            if let before = known[log.path], before.lastUsed == log.modified {
                found.append(before)
                continue
            }
            if log.agent == .codex, names == nil {
                names = codexThreadNames(roots.codexIndex)
            }
            if let session = glance(agent: log.agent, path: log.path, modified: log.modified, codexNames: names ?? [:]) {
                found.append(session)
            }
        }
        return found.sorted { $0.lastUsed > $1.lastUsed }
    }

    /// A session from its log's first lines (its folder, first prompt, Codex's
    /// thread) and last (Claude Code's name for it, which comes later): nil for
    /// one with nothing asked, or a Codex sub-agent's.
    public static func glance(agent: Agent, path: String, modified: Date, codexNames: [String: String] = [:]) -> ProjectSession? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let span = 65_536
        let head = (try? handle.read(upToCount: span)) ?? Data()
        var tail = Data()
        if let size = try? handle.seekToEnd(), size > UInt64(span) {
            try? handle.seek(toOffset: max(UInt64(span), size - UInt64(span)))
            tail = (try? handle.readToEnd()) ?? Data()
        }
        let url = URL(fileURLWithPath: path)
        let history: SessionHistory
        switch agent {
        case .claude:
            // Its names, wherever they are: `/rename`'s, and Claude Code's own.
            let named = SessionHistoryReader.lines(tail).filter { ["custom-title", "ai-title", "summary"].contains($0["type"].string ?? "") }
            history = SessionHistoryReader.claude(lines: SessionHistoryReader.lines(head) + named, sessionID: url.deletingPathExtension().lastPathComponent)
        case .codex:
            history = SessionHistoryReader.codex(lines: SessionHistoryReader.lines(head), sessionID: url.deletingPathExtension().lastPathComponent)
        default:
            return nil
        }
        let text = String(decoding: head, as: UTF8.self)
        guard !history.isSubagent, let folder = history.cwd ?? WorkFolders.folder(inLogHead: text, agent: agent) else { return nil }
        let title = history.title ?? (agent == .codex ? codexNames[history.sessionID] : nil)
        let prompt = history.turns.first.map { firstLine(of: $0.text) }.flatMap { $0.isEmpty ? nil : $0 }
        guard title != nil || prompt != nil else { return nil }
        return ProjectSession(agent: agent, sessionID: history.sessionID, path: path, host: nil, folder: folder,
                              title: title, firstPrompt: prompt, lastUsed: modified)
    }

    /// "Fix the login test" from a prompt's first line with words, at most 120 characters.
    public static func firstLine(of text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        return line.count > 120 ? String(line.prefix(119)) + "\u{2026}" : line
    }

    /// Codex's thread names (`session_index.jsonl`), the latest for each thread.
    static func codexThreadNames(_ index: URL?) -> [String: String] {
        guard let index, let text = try? String(contentsOf: index, encoding: .utf8) else { return [:] }
        var names: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            if let entry = JSON.parse(String(line)), let id = entry["id"].nonEmptyString, let name = entry["thread_name"].nonEmptyString {
                names[id] = name
            }
        }
        return names
    }

    // MARK: - Projects

    /// A project for each folder with sessions (on this Mac, and on servers from
    /// the agent windows kept) or added by hand; with what you've said of each.
    public static func gather(local: [ProjectSession], archive: SessionArchive, notes: [String: ProjectNote]) -> [Project] {
        var sessions: [String: [ProjectSession]] = [:]
        var seen = Set<String>()
        for session in local {
            sessions[id(folder: session.folder, host: session.host), default: []].append(session)
            seen.insert(session.id)
        }
        // Servers' sessions, and this Mac's older than its logs (cleared), from the windows kept.
        for entry in archive.entries where entry.agent == .claude || entry.agent == .codex {
            guard let folder = entry.folder else { continue }
            let session = ProjectSession(agent: entry.agent, sessionID: entry.sessionID, path: entry.transcriptPath, host: entry.source,
                                         folder: folder, title: entry.title, firstPrompt: nil, lastUsed: entry.lastFinished)
            guard !seen.contains(session.id) else { continue }
            seen.insert(session.id)
            sessions[id(folder: folder, host: entry.source), default: []].append(session)
        }
        var projects: [Project] = sessions.map { key, list in
            let first = list[0]
            return Project(folder: first.folder, host: first.host, sessions: list.sorted { $0.lastUsed > $1.lastUsed }, note: notes[key] ?? ProjectNote())
        }
        // Added by hand, no session yet.
        for (key, note) in notes where note.added != nil && sessions[key] == nil {
            let parts = key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            projects.append(Project(folder: String(parts[1]), host: parts[0].isEmpty ? nil : String(parts[0]), sessions: [], note: note))
        }
        return projects.sorted { ($0.lastUsed, $1.id) > ($1.lastUsed, $0.id) }
    }

    // MARK: - Its files

    /// A file of the project's: its instructions or a memory.
    public struct File: Equatable, Sendable, Identifiable {
        public var name: String
        public var path: String
        /// Not made yet: saving it makes it.
        public var exists: Bool
        public var modified: Date?
        public var lines: Int
        /// The server it's on; nil, this Mac.
        public var host: String?

        public init(name: String, path: String, exists: Bool, modified: Date?, lines: Int, host: String? = nil) {
            self.name = name
            self.path = path
            self.exists = exists
            self.modified = modified
            self.lines = lines
            self.host = host
        }

        public var id: String { "\(host ?? "")|\(path)" }
    }

    /// What every session there is told: Claude Code's CLAUDE.md (in the folder,
    /// or its .claude folder where that's the one), your own CLAUDE.local.md if
    /// you have one, and Codex's AGENTS.md. Those not made yet too, but the local one.
    public static func instructions(in folder: String) -> [File] {
        let root = URL(fileURLWithPath: folder)
        let manager = FileManager.default
        let inside = root.appendingPathComponent(".claude/CLAUDE.md")
        let claude = !manager.fileExists(atPath: root.appendingPathComponent("CLAUDE.md").path) && manager.fileExists(atPath: inside.path)
            ? inside : root.appendingPathComponent("CLAUDE.md")
        var files = [file(claude, name: claude == inside ? ".claude/CLAUDE.md" : "CLAUDE.md")]
        let personal = root.appendingPathComponent("CLAUDE.local.md")
        if manager.fileExists(atPath: personal.path) {
            files.append(file(personal, name: "CLAUDE.local.md"))
        }
        files.append(file(root.appendingPathComponent("AGENTS.md"), name: "AGENTS.md"))
        return files
    }

    /// Claude Code's memory of the folder (the notes it keeps between sessions):
    /// `memory/` in its project folder, MEMORY.md (the index) first.
    public static func memory(of folder: String, sessions: [ProjectSession], roots: TranscriptWatcher.Roots = .standard()) -> [File] {
        let manager = FileManager.default
        let memory = claudeFolder(of: folder, sessions: sessions, roots: roots).appendingPathComponent("memory")
        let names = ((try? manager.contentsOfDirectory(atPath: memory.path)) ?? []).filter { $0.hasSuffix(".md") }
        return names
            .sorted { ($0 == "MEMORY.md" ? 0 : 1, $0.lowercased()) < ($1 == "MEMORY.md" ? 0 : 1, $1.lowercased()) }
            .map { file(memory.appendingPathComponent($0), name: $0) }
    }

    /// Claude Code's folder for a project's sessions: where its logs are, else
    /// as Claude Code names it (the path, each character but letters and digits a dash).
    public static func claudeFolder(of folder: String, sessions: [ProjectSession], roots: TranscriptWatcher.Roots = .standard()) -> URL {
        if let log = sessions.first(where: { $0.agent == .claude && $0.host == nil })?.path {
            return URL(fileURLWithPath: log).deletingLastPathComponent()
        }
        return roots.claudeProjects.appendingPathComponent(claudeName(of: folder))
    }

    public static func claudeName(of folder: String) -> String {
        String(folder.unicodeScalars.map { scalar -> Character in
            scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : "-"
        })
    }

    static func file(_ url: URL, name: String) -> File {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
        let exists = values?.isRegularFile == true
        let lines = exists ? ((try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0) : 0
        return File(name: name, path: url.path, exists: exists, modified: values?.contentModificationDate, lines: lines)
    }
}
