import Foundation

/// A session in the middle of a turn: an agent at work.
public struct WorkingSession: Identifiable, Equatable, Sendable {
    public var agent: Agent
    /// The server it works on; nil on this Mac.
    public var source: String?
    public var sessionID: String
    public var name: String?
    public var folder: String?
    /// What it's working on: the start of the prompt its turn answers.
    public var task: String?
    /// When the turn began, and the latest work in it.
    public var since: Date
    public var lastWork: Date

    public init(
        agent: Agent, source: String?, sessionID: String, name: String?, folder: String?, task: String? = nil,
        since: Date, lastWork: Date
    ) {
        self.agent = agent
        self.source = source
        self.sessionID = sessionID
        self.name = name
        self.folder = folder
        self.task = task
        self.since = since
        self.lastWork = lastWork
    }

    /// What it's on: the prompt it's answering, else the session's name.
    public var work: String? { task ?? name }

    /// Its agent window's key, as `JobWindow.key`.
    public var id: String { "\(agent.rawValue)|\(source ?? "")|\(sessionID)" }

    /// "Claude Code · head_show · on gpu".
    public var label: String {
        var parts = [agent.clientName]
        if let folder, !folder.isEmpty {
            parts.append(URL(fileURLWithPath: folder).lastPathComponent)
        }
        if let source {
            parts.append("on \(source)")
        }
        return parts.joined(separator: " · ")
    }

    /// "2 jobs running by Claude Code, 1 job by Codex": how many each agent has at
    /// work, most first; nil, none.
    public static func jobs(_ working: [WorkingSession]) -> String? {
        guard !working.isEmpty else { return nil }
        let counts = Dictionary(grouping: working, by: \.agent).mapValues(\.count)
        let rank = { (agent: Agent) in Agent.allCases.firstIndex(of: agent) ?? 0 }
        let agents = counts.keys.sorted { counts[$0, default: 0] != counts[$1, default: 0] ? counts[$0, default: 0] > counts[$1, default: 0] : rank($0) < rank($1) }
        return agents.enumerated().map { index, agent in
            let count = counts[agent, default: 0]
            let jobs = "\(count) job\(count == 1 ? "" : "s")"
            return index == 0 ? "\(jobs) running by \(agent.clientName)" : "\(jobs) by \(agent.clientName)"
        }
        .joined(separator: ", ")
    }
}

/// Which sessions in a turn still count as working: a turn that was cut off
/// (the agent quit or crashed mid-turn) never logs its end.
public enum WorkingRule {
    /// Without the sessions Agent Buddy stopped itself (a prompt it sent, Stopped):
    /// the agent ended without writing its turn's end, so the log alone would keep
    /// it at work until quiet. Work written after the stop counts again.
    public static func without(_ sessions: [WorkingSession], stopped: [String: Date]) -> [WorkingSession] {
        sessions.filter { session in
            guard let at = stopped[session.id] else { return true }
            return session.lastWork > at.addingTimeInterval(5)
        }
    }

    /// Quiet this long, a turn counts as over…
    public static let quiet: TimeInterval = 20 * 60
    /// …unless the agent's process is still running there (a long build or test
    /// writes nothing until it's done), up to this long.
    public static let quietWithProcess: TimeInterval = 3 * 3600

    /// - Parameter alive: whether a session on this Mac still has its agent's process.
    public static func working(
        _ sessions: [WorkingSession], now: Date, alive: (WorkingSession) -> Bool
    ) -> [WorkingSession] {
        sessions.filter { session in
            let quietFor = now.timeIntervalSince(session.lastWork)
            if quietFor < quiet {
                return true
            }
            return session.source == nil && quietFor < quietWithProcess && alive(session)
        }
        .sorted { ($0.since, $0.id) < ($1.since, $1.id) }
    }
}
