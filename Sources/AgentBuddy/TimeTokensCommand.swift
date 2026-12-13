import AgentBuddyCore
import Foundation

/// `AgentBuddy --time-tokens`: how long Token Usage's sums take, on this Mac's
/// own logs, for each period: what the page works out when it's drawn.
enum TimeTokensCommand {
    @MainActor static func run() -> Int32 {
        func timed<T>(_ what: String, repeat times: Int = 1, _ work: () -> T) -> T {
            var result: T?
            let start = Date()
            for _ in 0..<times {
                result = work()
            }
            let each = Date().timeIntervalSince(start) / Double(times) * 1000
            print(String(format: "%8.1f ms  %@", each, what))
            return result!
        }
        let ledger = TokenLedger(roots: .standard(), cacheURL: Environment.workDirectory.appendingPathComponent("token-ledger.json"))
        let entries = timed("read the token ledger (in the background, every 20 s at most)") { ledger.refresh() }
        let now = Date()
        let since = now.addingTimeInterval(-JobUsageStore.days * 86400)
        let sessions: [UsageSession] = timed("read the sessions' histories for jobs (in the background)") {
            SessionHistoryReader.recentLogs(since: since).compactMap { log in
                guard case .success(let history) = SessionHistoryReader.read(agent: log.agent, path: log.path) else { return nil }
                return UsageSession(key: "\(log.agent.rawValue)||\(history.sessionID)", source: nil, history: history)
            }
        }
        print("\(entries.count) token entries, \(sessions.count) sessions, \(sessions.reduce(0) { $0 + $1.history.turns.count }) prompts")
        for period in [StatsPeriod.day, .week, .month] {
            print("\(period.rawValue):")
            let summary = timed("  the totals and chart (TokenStatistics.summary)", repeat: 5) { TokenStatistics.summary(entries, period: period, now: now) }
            let jobs = timed("  the period's jobs (JobStatistics.jobs)", repeat: 5) { JobStatistics.jobs(sessions, from: period.start(now: now), to: now) }
            let grouped = timed("  by session (JobStatistics.sessions)", repeat: 5) { JobStatistics.sessions(jobs) }
            _ = timed("  by project (JobStatistics.projects)", repeat: 5) { JobStatistics.projects(jobs) }
            if let session = grouped.first {
                _ = timed("  one session's bars", repeat: 5) { () -> [Int] in
                    var values = Array(repeating: 0, count: summary.bars.count)
                    for job in jobs where job.windowKey == session.windowKey {
                        if let index = summary.bars.lastIndex(where: { $0.start <= job.at }) { values[index] += job.tokens.total }
                    }
                    return values
                }
            }
            print("  \(jobs.count) jobs in \(grouped.count) sessions")
        }
        return 0
    }
}
