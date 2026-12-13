import AppKit
import AgentBuddyCore
import SwiftUI

/// Each job's tokens: every session log on this Mac from the last 31 days, and
/// the servers' windows, read once and read again only when they change (a
/// server's at most every 10 minutes).
@MainActor
final class JobUsageStore: ObservableObject {
    private struct Local: Sendable {
        var session: UsageSession
        var size: UInt64
        var modified: Date
    }

    private struct Remote: Sendable {
        var session: UsageSession
        var read: Date
    }

    @Published private(set) var loading = false
    /// Showing sample sessions (the tour's pictures): no log is read.
    private var previewing = false
    @Published private(set) var readAt: Date?
    /// Servers that didn't answer.
    @Published private(set) var problems: [String] = []
    @Published private var local: [String: Local] = [:]
    @Published private var remote: [String: Remote] = [:]

    static let days: Double = 31
    static let serverSpacing: TimeInterval = 600

    func refresh(archive: SessionArchive, force: Bool = false) {
        guard !previewing, !loading else { return }
        loading = true
        let now = Date()
        let since = now.addingTimeInterval(-Self.days * 86400)
        let known = local.mapValues { ($0.size, $0.modified) }
        let spacing = Self.serverSpacing
        let servers = archive.entries
            .filter { $0.source != nil && $0.lastFinished > since }
            .filter { entry in force || (remote[entry.key].map { now.timeIntervalSince($0.read) > spacing } ?? true) }
            .map { (key: $0.key, agent: $0.agent, host: $0.source ?? "", path: $0.transcriptPath, session: $0.sessionID) }
        Task.detached(priority: .utility) { [weak self] in
            let logs = SessionHistoryReader.recentLogs(since: since)
            var fresh: [String: Local] = [:]
            for log in logs {
                if let was = known[log.path], was.0 == log.size, was.1 == log.modified {
                    continue
                }
                if case .success(let history) = SessionHistoryReader.read(agent: log.agent, path: log.path) {
                    let key = "\(log.agent.rawValue)||\(history.sessionID)"
                    fresh[log.path] = Local(session: UsageSession(key: key, source: nil, history: history), size: log.size, modified: log.modified)
                }
            }
            var fetched: [String: Remote] = [:]
            var problems: [String] = []
            for server in servers {
                switch RemoteHistory.fetch(host: server.host, agent: server.agent, path: server.path, sessionID: server.session) {
                case .success(let history):
                    fetched[server.key] = Remote(session: UsageSession(key: server.key, source: server.host, history: history), read: Date())
                case .failure(let error):
                    problems.append(error.message)
                }
            }
            await self?.finish(fresh: fresh, listed: Set(logs.map(\.path)), fetched: fetched, problems: problems)
        }
    }

    private func finish(fresh: [String: Local], listed: Set<String>, fetched: [String: Remote], problems: [String]) {
        var local = self.local.filter { listed.contains($0.key) }
        local.merge(fresh) { _, new in new }
        self.local = local
        remote.merge(fetched) { _, new in new }
        self.problems = Array(Set(problems)).sorted()
        readAt = Date()
        loading = false
    }

    /// A server window's history just read by its window: no need to ask again.
    /// Shows these sessions' jobs without reading any log (the tour's pictures only).
    func preview(_ sessions: [UsageSession]) {
        previewing = true
        local = Dictionary(sessions.map { ($0.key, Local(session: $0, size: 0, modified: Date())) }, uniquingKeysWith: { first, _ in first })
        readAt = Date()
    }

    func update(key: String, source: String?, history: SessionHistory) {
        guard let source else { return }
        remote[key] = Remote(session: UsageSession(key: key, source: source, history: history), read: Date())
    }

    func jobs(_ period: StatsPeriod, now: Date) -> [JobTokens] {
        let sessions = local.values.map(\.session) + remote.values.map(\.session)
        var seen = Set<String>()
        return JobStatistics.jobs(sessions, from: period.start(now: now), to: now).filter { seen.insert($0.id).inserted }
    }

    /// Where a job's session log is, to open its window.
    func logPath(of job: JobTokens) -> String? {
        local.values.first { $0.session.key == job.windowKey }?.session.history.logPath
            ?? remote[job.windowKey]?.session.history.logPath
    }

    var isEmpty: Bool { local.isEmpty && remote.isEmpty }
}

/// A prompt's tokens as a table: each model's input, output, cache and total.
struct TokenTable: View {
    let usage: [ModelTokens]

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 2) {
            GridRow {
                Text("Model").gridColumnAlignment(.leading)
                Text("Input")
                Text("Output")
                Text("Cache write")
                Text("Cache read")
                Text("Total")
            }
            .uiFont(9.5)
            .foregroundStyle(.secondary)
            ForEach(usage) { use in
                GridRow {
                    Text(use.model).lineLimit(1).gridColumnAlignment(.leading)
                    Text(TokenStatistics.compact(use.counts.input))
                    Text(TokenStatistics.compact(use.counts.output))
                    Text(TokenStatistics.compact(use.counts.cacheWrite))
                    Text(TokenStatistics.compact(use.counts.cacheRead))
                    Text(TokenStatistics.compact(use.counts.total)).fontWeight(.semibold)
                }
                .uiFont(10.5, digits: true)
            }
        }
    }
}
