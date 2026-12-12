import Foundation

/// A folder an agent worked in, on this Mac or a server: where a new session
/// can start.
public struct WorkFolder: Equatable, Sendable, Identifiable {
    public var path: String
    /// The server, or nil for this Mac.
    public var host: String?
    /// The agents that worked there, the latest first.
    public var agents: [Agent]
    public var lastUsed: Date

    public init(path: String, host: String?, agents: [Agent], lastUsed: Date) {
        self.path = path
        self.host = host
        self.agents = agents
        self.lastUsed = lastUsed
    }

    public var id: String { (host ?? "") + "|" + path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

/// The folders agents have worked in, newest first: on this Mac from the
/// session logs (each log's first lines say its folder), on servers from the
/// agent windows Agent Buddy keeps.
public enum WorkFolders {
    /// On this Mac, from Claude Code's and Codex's logs changed since `since`. Blocking.
    public static func local(since: Date, roots: TranscriptWatcher.Roots = .standard()) -> [WorkFolder] {
        var found: [WorkFolder] = []
        for log in SessionHistoryReader.recentLogs(since: since, roots: roots) where log.agent == .claude || log.agent == .codex {
            guard let handle = FileHandle(forReadingAtPath: log.path) else { continue }
            let head = String(decoding: (try? handle.read(upToCount: 65_536)) ?? Data(), as: UTF8.self)
            try? handle.close()
            if let folder = folder(inLogHead: head, agent: log.agent) {
                found.append(WorkFolder(path: folder, host: nil, agents: [log.agent], lastUsed: log.modified))
            }
        }
        return merged(found)
    }

    /// The folder a session began in, from its log's first lines: Claude Code
    /// writes `cwd` on its lines, Codex in its first (`session_meta`).
    public static func folder(inLogHead text: String, agent: Agent) -> String? {
        for line in text.split(whereSeparator: \.isNewline).prefix(200) where line.contains("\"cwd\"") {
            guard let object = JSON.parse(String(line)) else { continue }
            let cwd = agent == .codex ? object["payload"]["cwd"].nonEmptyString ?? object["cwd"].nonEmptyString : object["cwd"].nonEmptyString
            if let cwd, cwd.hasPrefix("/") {
                return cwd
            }
        }
        return nil
    }

    /// From the agent windows kept: each window's folder, once learned, on its server
    /// (or this Mac).
    public static func kept(_ archive: SessionArchive) -> [WorkFolder] {
        merged(archive.entries.compactMap { entry in
            entry.folder.map { WorkFolder(path: $0, host: entry.source, agents: [entry.agent], lastUsed: entry.lastFinished) }
        })
    }

    /// One of each folder (by server and path), newest first, with every agent that worked there.
    public static func merged(_ folders: [WorkFolder]) -> [WorkFolder] {
        var byID: [String: WorkFolder] = [:]
        for folder in folders.sorted(by: { $0.lastUsed > $1.lastUsed }) {
            if var known = byID[folder.id] {
                for agent in folder.agents where !known.agents.contains(agent) {
                    known.agents.append(agent)
                }
                byID[folder.id] = known
            } else {
                byID[folder.id] = folder
            }
        }
        return byID.values.sorted { ($0.lastUsed, $1.id) > ($1.lastUsed, $0.id) }
    }

    /// Claude Code's own default permission mode on this Mac (`permissions.defaultMode`
    /// in ~/.claude/settings.json), which a session started without one takes.
    public static func claudeDefaultMode(home: URL = Environment.home) -> String? {
        let file = home.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: file), let settings = JSON.parse(data) else { return nil }
        return settings["permissions"]["defaultMode"].nonEmptyString
    }
}
