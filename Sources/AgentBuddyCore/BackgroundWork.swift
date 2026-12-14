import Foundation

/// Work a Claude Code session goes on with after its turn ends: agents sent
/// off in the background, and workflow runs. Each writes its own log under the
/// session's folder (`<session>/subagents/`), not in the session's log, so the
/// session's log alone says the turn is over while they still work.
public enum BackgroundWork {
    public struct Active: Equatable, Sendable {
        /// When the first of what's still going began, and when any of it last wrote.
        public var since: Date
        public var lastWrite: Date
        /// How many background agents, and the workflow runs, still going.
        public var agents: Int
        public var workflows: [String]

        /// "prl-polish workflow", "2 background agents".
        public var what: String {
            if let name = workflows.first {
                return workflows.count == 1 ? "\(name) workflow" : "\(workflows.count) workflows"
            }
            return agents == 1 ? "a background agent" : "\(agents) background agents"
        }
    }

    /// What's still going for the session whose log this is; nil, nothing. A
    /// workflow run is going until Claude Code writes its result
    /// (`<session>/workflows/<run>.json`), and again when it's resumed; a background agent until its
    /// `.meta.json` says it's finished. Either quiet for `quiet` counts as over:
    /// Claude Code may have quit without saying.
    public static func active(log: String, now: Date = Date(), quiet: TimeInterval = WorkingRule.quiet) -> Active? {
        let manager = FileManager.default
        let session = (log as NSString).deletingPathExtension
        let subagents = (session as NSString).appendingPathComponent("subagents")
        var isFolder: ObjCBool = false
        guard manager.fileExists(atPath: subagents, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        var since: Date?
        var last: Date?
        var agents = 0
        var workflows: [String] = []
        func note(began: Date, wrote: Date) {
            since = min(since ?? began, began)
            last = max(last ?? wrote, wrote)
        }
        func times(_ path: String) -> (began: Date, wrote: Date)? {
            guard let attributes = try? manager.attributesOfItem(atPath: path),
                  let wrote = attributes[.modificationDate] as? Date else { return nil }
            return ((attributes[.creationDate] as? Date) ?? wrote, wrote)
        }

        // Agents sent off on their own: going till their meta says finished.
        for name in (try? manager.contentsOfDirectory(atPath: subagents)) ?? [] where name.hasPrefix("agent-") && name.hasSuffix(".meta.json") {
            let meta = (subagents as NSString).appendingPathComponent(name)
            if let data = manager.contents(atPath: meta), let value = JSON.parse(data), value["finished"].bool == true {
                continue
            }
            let agentLog = (subagents as NSString).appendingPathComponent(String(name.dropLast(".meta.json".count)) + ".jsonl")
            guard let time = times(agentLog) ?? times(meta), now.timeIntervalSince(time.wrote) < quiet else { continue }
            agents += 1
            note(began: time.began, wrote: time.wrote)
        }

        // Workflow runs: going till their result's written.
        let runs = (subagents as NSString).appendingPathComponent("workflows")
        let results = (session as NSString).appendingPathComponent("workflows")
        for run in (try? manager.contentsOfDirectory(atPath: runs)) ?? [] where run.hasPrefix("wf_") {
            let ended = times((results as NSString).appendingPathComponent("\(run).json"))?.wrote
            let folder = (runs as NSString).appendingPathComponent(run)
            let files = ((try? manager.contentsOfDirectory(atPath: folder)) ?? []).compactMap { times((folder as NSString).appendingPathComponent($0)) }
            guard let wrote = files.map(\.wrote).max(), now.timeIntervalSince(wrote) < quiet else { continue }
            // A run stopped, then resumed, keeps its id and folder: it's going again once its
            // folder's written after its result, till the result's written anew.
            var began = (times(folder)?.began ?? files.map(\.began).min()) ?? wrote
            if let ended {
                guard wrote > ended.addingTimeInterval(2) else { continue }
                // Since the first file made after it ended (else the first written after).
                began = files.filter { $0.began > ended }.map(\.began).min()
                    ?? files.filter { $0.wrote > ended }.map(\.wrote).min() ?? wrote
            }
            workflows.append(name(of: run, in: results))
            note(began: began, wrote: wrote)
        }
        guard let since, let last else { return nil }
        return Active(since: since, lastWrite: last, agents: agents, workflows: workflows)
    }

    /// The workflow's name, from its script (`workflows/scripts/<name>-<run>.js`); else the run's id.
    static func name(of run: String, in results: String) -> String {
        let scripts = (results as NSString).appendingPathComponent("scripts")
        let suffix = "-\(run).js"
        if let script = ((try? FileManager.default.contentsOfDirectory(atPath: scripts)) ?? []).first(where: { $0.hasSuffix(suffix) }) {
            return String(script.dropLast(suffix.count))
        }
        return run
    }
}
