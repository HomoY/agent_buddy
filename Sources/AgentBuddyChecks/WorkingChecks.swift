import AgentBuddyCore
import Foundation

/// Who's working, as the watcher tells it from the lines it reads.
func checkWorking() {
    print("Agents at work")
    // A prompt Agent Buddy sent and stopped: the agent ended without its turn's end in the log.
    let stoppedAt = Date(timeIntervalSince1970: 1_793_000_000)
    let stopped = WorkingSession(agent: .claude, source: "gpu", sessionID: "s1", name: nil, folder: nil, since: stoppedAt.addingTimeInterval(-60),
                                 lastWork: stoppedAt.addingTimeInterval(-2))
    let elsewhere = WorkingSession(agent: .codex, source: nil, sessionID: "s2", name: nil, folder: nil, since: stoppedAt, lastWork: stoppedAt)
    var resumed = stopped
    resumed.lastWork = stoppedAt.addingTimeInterval(30)
    check(WorkingRule.without([stopped, elsewhere], stopped: ["claude|gpu|s1": stoppedAt]).map(\.id) == ["codex||s2"]
          && WorkingRule.without([resumed], stopped: ["claude|gpu|s1": stoppedAt]).count == 1,
          "a prompt stopped from here: its session isn't at work, unless it writes more after")
    var another = stopped
    another.sessionID = "s3"
    check(WorkingSession.jobs([elsewhere, stopped, another]) == "2 jobs running by Claude Code, 1 job by Codex"
          && WorkingSession.jobs([elsewhere]) == "1 job running by Codex" && WorkingSession.jobs([]) == nil,
          "how many jobs each agent has at work, most first")
    let watcher = TranscriptWatcher(roots: TranscriptWatcher.Roots(
        claudeProjects: URL(fileURLWithPath: "/nonexistent/claude"), codexSessions: URL(fileURLWithPath: "/nonexistent/codex"),
        codexIndex: nil, copilotSessions: URL(fileURLWithPath: "/nonexistent/copilot")))
    final class Count: @unchecked Sendable {
        var value = 0
    }
    let changes = Count()
    watcher.onWorkingChange = { changes.value += 1 }
    func working() -> [WorkingSession] {
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var sessions: [WorkingSession] = []
        }
        let box = Box()
        watcher.workingSessions { sessions in
            box.sessions = sessions
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return box.sessions
    }
    let now = Date()
    func at(_ seconds: Double) -> String { stamp(now.addingTimeInterval(seconds)) }
    func line(_ object: [String: Any]) -> JSON { JSON.parse(jsonLine(object))! }
    let path = "/home/me/.claude/projects/-home-me-app/sess-1.jsonl"
    // A server 30 s ahead of this Mac.
    func feed(_ lines: [JSON]) {
        watcher.feed(source: "gpu", path: path, agent: .claude, lines: lines, prime: nil, skew: 30)
    }
    feed([line(["type": "user", "uuid": "p1", "parentUuid": NSNull(), "timestamp": at(-90), "cwd": "/home/me/app",
                "message": ["role": "user", "content": "Build it"]])])
    var now1 = working()
    check(now1.count == 1 && now1.first?.id == "claude|gpu|sess-1", "a prompt: working, as its window: \(now1.map(\.id))")
    check(now1.first?.label == "Claude Code · app · on gpu", "named by agent, folder and server")
    check(now1.first?.task == "Build it" && now1.first?.work == "Build it", "and what it's working on: its prompt")
    check(abs((now1.first?.since.timeIntervalSince(now) ?? 0) + 120) < 1, "on this Mac's clock (the server's 30 s ahead)")
    feed([line(["type": "assistant", "uuid": "a1", "parentUuid": "p1", "timestamp": at(-40),
                "message": ["role": "assistant", "stop_reason": "tool_use", "content": [["type": "tool_use", "id": "t"]]]])])
    now1 = working()
    check(abs((now1.first?.lastWork.timeIntervalSince(now) ?? 0) + 70) < 1, "each piece of work moves its last work on")
    feed([line(["type": "assistant", "uuid": "a2", "parentUuid": "a1", "timestamp": at(-10),
                "message": ["role": "assistant", "stop_reason": "end_turn", "content": [["type": "text", "text": "Done."]]]])])
    check(working().isEmpty, "the turn ends: no longer working")
    check(changes.value == 2, "told when it started and when it stopped: \(changes.value)")
    feed([line(["type": "user", "uuid": "p2", "parentUuid": "a2", "timestamp": at(0), "message": ["role": "user",
                "content": [["type": "text", "text": "<ide_opened_file>Login.swift</ide_opened_file>"], ["type": "text", "text": "Add the remember-me box"]]]])])
    check(working().count == 1, "the next prompt: working again")
    check(working().first?.task == "Add the remember-me box", "on the new prompt, without the editor's context")
    feed([line(["type": "user", "uuid": "i2", "parentUuid": "p2", "timestamp": at(1),
                "message": ["role": "user", "content": [["type": "text", "text": "[Request interrupted by user]"]]]])])
    check(working().isEmpty, "interrupted: not working")
    // A Codex sub-agent's own thread isn't a window of its own.
    watcher.feed(source: "gpu", path: "/home/me/.codex/sessions/2026/10/26/rollout-x-sub.jsonl", agent: .codex, lines: [
        line(["type": "session_meta", "payload": ["id": "sub", "source": ["subagent": ["thread_spawn": ["parent_thread_id": "p"]]]]]),
        line(["type": "event_msg", "timestamp": at(0), "payload": ["type": "task_started"]]),
    ], prime: nil, skew: 0)
    check(working().isEmpty, "a Codex sub-agent's thread counts in its parent's turn")

    // Quiet turns: over after 20 minutes, or 3 hours while the agent's process runs on this Mac.
    func session(_ id: String, source: String?, quiet: TimeInterval) -> WorkingSession {
        WorkingSession(agent: .claude, source: source, sessionID: id, name: nil, folder: "/w", since: now.addingTimeInterval(-quiet - 60),
                       lastWork: now.addingTimeInterval(-quiet))
    }
    let sessions = [
        session("busy", source: nil, quiet: 30),
        session("long-build", source: nil, quiet: 3600),
        session("crashed", source: nil, quiet: 3600),
        session("server-quiet", source: "gpu", quiet: 3600),
        session("server-busy", source: "gpu", quiet: 60),
        session("forgotten", source: nil, quiet: 4 * 3600),
    ]
    let kept = WorkingRule.working(sessions, now: now) { $0.sessionID == "long-build" || $0.sessionID == "forgotten" }
    check(Set(kept.map(\.sessionID)) == ["busy", "long-build", "server-busy"],
          "quiet 20 minutes: over, unless its process still runs (up to 3 hours): \(kept.map(\.sessionID))")
}

/// A Claude Code session's background agents and workflow runs, still going after its turn.
func checkBackgroundWork() {
    print("Background work")
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("ab-background-\(UUID().uuidString.prefix(8))")
    defer { try? manager.removeItem(at: root) }
    let log = root.appendingPathComponent("s1.jsonl")
    let session = root.appendingPathComponent("s1")
    let subagents = session.appendingPathComponent("subagents")
    func write(_ text: String, _ url: URL, ago: TimeInterval = 0) {
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(-ago)], ofItemAtPath: url.path)
    }
    write("{}\n", log)
    check(BackgroundWork.active(log: log.path) == nil, "no subagents folder: nothing in the background")

    // A background agent at work, and one finished.
    write("{\"agentType\":\"general-purpose\"}", subagents.appendingPathComponent("agent-a1.meta.json"))
    write("{}\n", subagents.appendingPathComponent("agent-a1.jsonl"), ago: 30)
    write("{\"finished\":true}", subagents.appendingPathComponent("agent-a2.meta.json"))
    write("{}\n", subagents.appendingPathComponent("agent-a2.jsonl"))
    var active = BackgroundWork.active(log: log.path)
    check(active?.agents == 1 && active?.workflows.isEmpty == true && active?.what == "a background agent",
          "a background agent still at work counts; a finished one doesn't")

    // A workflow run going, and one with its result written.
    let runs = subagents.appendingPathComponent("workflows")
    write("{\"type\":\"launched\"}\n", runs.appendingPathComponent("wf_run1/journal.jsonl"), ago: 10)
    write("{}\n", runs.appendingPathComponent("wf_run1/agent-b1.jsonl"), ago: 5)
    write("// script", session.appendingPathComponent("workflows/scripts/polish-loop-wf_run1.js"))
    write("{}\n", runs.appendingPathComponent("wf_run2/agent-c1.jsonl"))
    write("{\"status\":\"completed\"}", session.appendingPathComponent("workflows/wf_run2.json"))
    active = BackgroundWork.active(log: log.path)
    check(active?.workflows == ["polish-loop"] && active?.agents == 1 && active?.what == "polish-loop workflow",
          "a workflow run going counts, named from its script; one with its result written doesn't: \(active?.workflows ?? [])")
    if let active {
        check(Date().timeIntervalSince(active.lastWrite) < 10, "when it last wrote: the newest of them")
    }

    // A run stopped hours ago (its result written), then resumed: Claude Code keeps its id and folder.
    write("{\"status\":\"killed\"}", session.appendingPathComponent("workflows/wf_run3.json"), ago: 3 * 3600)
    write("{}\n", runs.appendingPathComponent("wf_run3/agent-d1.jsonl"), ago: 4 * 3600)
    write("{}\n", runs.appendingPathComponent("wf_run3/agent-d2.jsonl"), ago: 20)
    active = BackgroundWork.active(log: log.path)
    check(active?.workflows.contains("wf_run3") == true, "a run resumed after its result was written: going again: \(active?.workflows ?? [])")
    write("{\"status\":\"completed\"}", session.appendingPathComponent("workflows/wf_run3.json"))
    active = BackgroundWork.active(log: log.path)
    check(active?.workflows.contains("wf_run3") == false, "and over when its result's written anew")

    // Quiet too long: Claude Code may have quit without saying.
    try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(-WorkingRule.quiet - 60)], ofItemAtPath: subagents.appendingPathComponent("agent-a1.jsonl").path)
    for name in ["journal.jsonl", "agent-b1.jsonl"] {
        try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(-WorkingRule.quiet - 60)], ofItemAtPath: runs.appendingPathComponent("wf_run1/\(name)").path)
    }
    check(BackgroundWork.active(log: log.path) == nil, "all of it quiet for \(Int(WorkingRule.quiet / 60)) minutes: over")
}

/// Codex keeps its log open while the session is, and macOS reports a file's new lines only
/// when its writer closes it: the watcher looks at the sizes itself. And a log opened partway
/// through a turn whose start is megabytes back still counts as working.
func checkWorkingHeldOpen() {
    print("Agents at work, in logs held open")
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ab-held-\(getpid())")
    let day = root.appendingPathComponent("codex/sessions/2026/12/14")
    try? FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    func line(_ seconds: Double, _ type: String, _ payload: [String: Any]) -> Data {
        Data((jsonLine(["timestamp": stamp(Date().addingTimeInterval(seconds)), "type": type, "payload": payload]) + "\n").utf8)
    }
    let meta = line(-300, "session_meta", ["id": "thread-1", "cwd": "/tmp/app", "source": "vscode"])
    // Tool output a megabyte a line, quoting a turn's end as text (escaped, so not one).
    let quoted = String(repeating: "x", count: 1 << 20) + "{\"type\":\"task_complete\"}"
    let big = line(-100, "response_item", ["type": "custom_tool_call_output", "output": quoted])

    // 1. Opened partway through: the turn began 2 MB back.
    let partway = day.appendingPathComponent("rollout-2026-12-14T10-00-00-partway.jsonl")
    var data = meta
    data.append(line(-290, "event_msg", ["type": "task_started"]))
    data.append(line(-290, "event_msg", ["type": "user_message", "message": "Review the paper"]))
    data.append(big)
    data.append(big)
    data.append(line(-60, "response_item", ["type": "reasoning"]))
    FileManager.default.createFile(atPath: partway.path, contents: data)
    check(TranscriptWatcher.codexTurnStart(partway.path, before: UInt64(data.count) - 600_000).count == 2,
          "the lines that began the turn, found megabytes back (its start and its prompt)")
    // One whose last turn ended before the tail: nothing.
    let ended = day.appendingPathComponent("rollout-2026-12-14T09-00-00-ended.jsonl")
    var endedData = meta
    endedData.append(line(-290, "event_msg", ["type": "task_started"]))
    endedData.append(line(-200, "event_msg", ["type": "task_complete"]))
    endedData.append(big)
    endedData.append(big)
    FileManager.default.createFile(atPath: ended.path, contents: endedData)
    check(TranscriptWatcher.codexTurnStart(ended.path, before: UInt64(endedData.count) - 600_000).isEmpty,
          "a turn that ended before: none (and a quoted end in tool output isn't one)")

    let watcher = TranscriptWatcher(roots: .init(
        claudeProjects: root.appendingPathComponent("claude"), codexSessions: root.appendingPathComponent("codex/sessions"),
        codexIndex: nil, copilotSessions: root.appendingPathComponent("copilot")))
    watcher.requireFreshEvents = false
    func working() -> [WorkingSession] {
        final class Box: @unchecked Sendable { var sessions: [WorkingSession] = [] }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        watcher.workingSessions { box.sessions = $0; done.signal() }
        _ = done.wait(timeout: .now() + 5)
        return box.sessions
    }
    func waitFor(_ seconds: Double, _ condition: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
    watcher.start()
    check(waitFor(3) { working().contains { $0.sessionID == "thread-1" && $0.task == "Review the paper" } },
          "a log opened partway through a turn: working, on its prompt")

    // 2. A log held open, as Codex does: its new lines are read all the same.
    let held = day.appendingPathComponent("rollout-2026-12-14T11-00-00-held.jsonl")
    let heldMeta = line(-10, "session_meta", ["id": "thread-2", "cwd": "/tmp/app", "source": "vscode"])
    FileManager.default.createFile(atPath: held.path, contents: heldMeta)
    guard let handle = try? FileHandle(forWritingTo: held) else {
        check(false, "can write the held log")
        return
    }
    _ = try? handle.seekToEnd()
    func busy() -> Bool { working().contains { $0.sessionID == "thread-2" } }
    _ = waitFor(1) { false }
    try? handle.write(contentsOf: line(0, "event_msg", ["type": "task_started"]))
    check(waitFor(5, busy), "a turn begun in a log its writer keeps open: working")
    try? handle.write(contentsOf: line(1, "event_msg", ["type": "task_complete"]))
    check(waitFor(5) { !busy() }, "and its end read too, still open")
    try? handle.close()
    watcher.stop()
}
