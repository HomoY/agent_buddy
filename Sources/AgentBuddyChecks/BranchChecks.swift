import AgentBuddyCore
import Foundation

/// A branch of a session: the command, its id from the output, a Codex
/// branch's history with its parent's (here and on a server), and copies not
/// taken for news.
func checkBranches() {
    print("A branch of a session")
    var claude = PromptSender.Request(agent: .claude, sessionID: "parent-1", host: nil, folder: "/Users/me/app", prompt: "Try it the other way",
                                      model: "opus", permissionMode: "acceptEdits")
    claude.fork = true
    if case .success(let plan) = PromptSender.plan(claude) {
        check(Array(plan.arguments.prefix(7)) == ["-p", "--resume", "parent-1", "--fork-session", "--output-format", "stream-json", "--verbose"]
              && plan.arguments.contains("acceptEdits") && plan.arguments.contains("opus"),
              "Claude Code: the session resumed as a new one, its output streamed (the new id first), its mode and model kept")
    } else {
        check(false, "a plan for a branch of a Claude Code session")
    }
    var codex = PromptSender.Request(agent: .codex, sessionID: "th-parent", host: "gpu", folder: "/home/me/site", prompt: "Try it the other way")
    codex.fork = true
    if case .success(let plan) = PromptSender.plan(codex) {
        check(Array(plan.arguments.prefix(2)) == ["exec", "fork"] && plan.arguments.suffix(2) == ["th-parent", "-"] && plan.arguments.contains("--json"),
              "Codex: codex exec fork ID, the prompt from stdin: \(plan.arguments.prefix(2).joined(separator: " ")) … \(plan.arguments.suffix(2).joined(separator: " "))")
    } else {
        check(false, "a plan for a branch of a Codex session")
    }
    let claudeOut = """
    {"type":"system","subtype":"init","session_id":"5e1f0000-branch","tools":["Bash","Read"],"model":"claude-opus-5-5"}
    {"type":"assistant","message":{"content":[{"type":"text","text":"On it."}]},"session_id":"5e1f0000-branch"}
    """
    check(PromptSender.sessionID(inOutput: claudeOut, agent: .claude) == "5e1f0000-branch"
          && PromptSender.sessionID(inOutput: #"{"type":"result","subtype":"success","session_id":"5e1f0000-branch"}"#, agent: .claude) == "5e1f0000-branch"
          && PromptSender.sessionID(inOutput: #"{"type":"thread.started","thread_id":"x"}"#, agent: .claude) == nil,
          "Claude Code's branch: its id from its first line (or its result's), not Codex's")

    // Each Claude turn says where a branch of it begins: its last answer message.
    let claudeLines = [
        #"{"type":"user","uuid":"u1","parentUuid":null,"timestamp":"2026-11-12T10:00:00.000Z","sessionId":"s","cwd":"/Users/me/app","message":{"role":"user","content":"Plan it"}}"#,
        #"{"type":"assistant","uuid":"a1","parentUuid":"u1","timestamp":"2026-11-12T10:00:10.000Z","sessionId":"s","message":{"role":"assistant","model":"claude-opus-5-5","id":"m1","content":[{"type":"tool_use","id":"t","name":"Read","input":{}}]}}"#,
        #"{"type":"assistant","uuid":"a2","parentUuid":"a1","timestamp":"2026-11-12T10:00:20.000Z","sessionId":"s","message":{"role":"assistant","model":"claude-opus-5-5","id":"m2","stop_reason":"end_turn","content":[{"type":"text","text":"Here's the plan."}]}}"#,
    ].compactMap { JSON.parse($0) }
    let planned = SessionHistoryReader.claude(lines: claudeLines, sessionID: "s")
    check(planned.turns.first?.branchPoint == "a2", "each Claude Code turn says where a branch of it begins: its last answer message")

    // A Codex branch keeps only its own lines; its history before is its parent's, to a byte.
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("ab-branch-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let sessions = home.appendingPathComponent(".codex/sessions/2026/11/12")
    try? FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
    func turn(_ text: String, _ answer: String, at minute: Int) -> [String] {
        let asked = String(format: "2026-11-12T10:%02d:00.000Z", minute)
        let ended = String(format: "2026-11-12T10:%02d:30.000Z", minute)
        let id = "turn-\(minute)"
        return [
            line(["timestamp": asked, "type": "event_msg", "payload": ["type": "task_started", "turn_id": id]]),
            line(["timestamp": asked, "type": "event_msg", "payload": ["type": "user_message", "message": text, "turn_id": id]]),
            line(["timestamp": ended, "type": "event_msg", "payload": ["type": "agent_message", "message": answer, "turn_id": id]]),
            line(["timestamp": ended, "type": "event_msg", "payload": ["type": "task_complete", "last_agent_message": answer, "turn_id": id]]),
        ]
    }
    let parentMeta = line(["timestamp": "2026-11-12T10:00:00.000Z", "type": "session_meta",
                           "payload": ["id": "th-parent", "cwd": "/home/me/site", "originator": "codex_exec"]])
    let kept = ([parentMeta] + turn("Plan the migration", "Here's the plan.", at: 1) + turn("Do step one", "Step one is done.", at: 2))
        .joined(separator: "\n") + "\n"
    let after = turn("Do step two", "Step two is done (in the original).", at: 3).joined(separator: "\n") + "\n"
    try? (kept + after).write(to: sessions.appendingPathComponent("rollout-2026-11-12T10-00-00-th-parent.jsonl"), atomically: true, encoding: .utf8)
    let forkMeta = line(["timestamp": "2026-11-12T10:05:00.000Z", "type": "session_meta",
                         "payload": ["id": "th-branch", "cwd": "/home/me/site", "originator": "codex_exec", "forked_from_id": "th-parent",
                                     "history_base": ["thread_id": "th-parent", "end_byte_offset": kept.utf8.count, "end_ordinal_exclusive": 9]]])
    let branchLog = sessions.appendingPathComponent("rollout-2026-11-12T10-05-00-th-branch.jsonl")
    try? ([forkMeta] + turn("Do step two another way", "Done the other way.", at: 6)).joined(separator: "\n")
        .write(to: branchLog, atomically: true, encoding: .utf8)
    let roots = TranscriptWatcher.Roots(claudeProjects: home.appendingPathComponent(".claude/projects"), codexSessions: home.appendingPathComponent(".codex/sessions"),
                                        codexIndex: nil, copilotSessions: home.appendingPathComponent(".copilot"))
    let here = SessionHistoryReader.read(agent: .codex, path: branchLog.path, roots: roots)
    if case .success(let history) = here {
        check(history.sessionID == "th-branch" && history.turns.map(\.text) == ["Plan the migration", "Do step one", "Do step two another way"],
              "here: the branch's prompts after its parent's, up to where it branched: \(history.turns.map(\.text))")
    } else {
        check(false, "a Codex branch reads here: \(here)")
    }
    let transport = ["/usr/bin/env", "HOME=\(home.path)", "python3", "-"]
    let there = RemoteHistory.fetch(host: "test", agent: .codex, path: branchLog.path, sessionID: "th-branch", transport: transport)
    if case .success(let remote) = there, case .success(let local) = here {
        check(remote.turns.map(\.text) == local.turns.map(\.text) && remote.sessionID == "th-branch", "and from a server, the same")
        check(local.turns.map { $0.branchPoint ?? "-" } == ["turn-1", "turn-2", "turn-6"] && remote.turns.map(\.branchPoint) == local.turns.map(\.branchPoint),
              "each Codex turn says where a branch of it begins (its turn id), here and from a server")
    } else {
        check(false, "a Codex branch reads from a server: \(there)")
    }

    // A branch through an earlier turn, made at once by codex app-server (a stand-in here).
    let bin = home.appendingPathComponent(".local/bin")
    try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    let asked = home.appendingPathComponent("asked.json")
    let named = home.appendingPathComponent("named.json")
    let server = bin.appendingPathComponent("codex")
    try? """
    #!/usr/bin/env python3
    import json, sys
    if sys.argv[1:] != ["app-server"]:
        sys.exit(2)
    for line in sys.stdin:
        message = json.loads(line)
        if message.get("method") == "initialize":
            print(json.dumps({"id": message["id"], "result": {"userAgent": "stand-in"}}), flush=True)
        elif message.get("method") == "thread/fork":
            open("\(asked.path)", "w").write(json.dumps(message["params"]))
            print(json.dumps({"method": "thread/started", "params": {}}), flush=True)
            print(json.dumps({"id": message["id"], "result": {"thread": {"id": "th-forked-1"}}}), flush=True)
        elif message.get("method") == "thread/name/set" and "\(named.path)" != "":
            open("\(named.path)", "w").write(json.dumps(message["params"]))
            print(json.dumps({"id": message["id"], "result": {}}), flush=True)
        elif "id" in message:
            print(json.dumps({"id": message["id"], "error": {"code": -32601, "message": "unknown method"}}), flush=True)
    """.write(to: server, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
    let forked = PromptSender.forkCodex(thread: "th-parent", through: "turn-1", host: "test", folder: "/home/me/site",
                                        transport: ["/usr/bin/env", "HOME=\(home.path)", "PATH=/usr/bin:/bin", "python3", "-"])
    let params = (try? Data(contentsOf: asked)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    let forkedID: String? = if case .success(let id) = forked { id } else { nil }
    check(forkedID == "th-forked-1" && params["threadId"] as? String == "th-parent" && params["lastTurnId"] as? String == "turn-1",
          "Codex: a branch through an earlier turn, made by app-server's thread/fork: \(forked)")
    let start = Date()
    let namedFork = PromptSender.forkCodex(thread: "th-parent", through: "turn-1", name: "Try the cache", host: "test", folder: "/home/me/site",
                                           transport: ["/usr/bin/env", "HOME=\(home.path)", "PATH=/usr/bin:/bin", "python3", "-"])
    let naming = (try? Data(contentsOf: named)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    let namedID: String? = if case .success(let id) = namedFork { id } else { nil }
    check(namedID == "th-forked-1" && naming["threadId"] as? String == "th-forked-1" && naming["name"] as? String == "Try the cache"
          && Date().timeIntervalSince(start) < 10,
          "Codex: a branch named as it's made (thread/name/set), where Codex keeps thread names")
    let missing = PromptSender.forkCodex(thread: "th-gone", through: nil, host: "test", folder: "/home/me/site",
                                         transport: ["/usr/bin/env", "HOME=\(home.path)", "PATH=/usr/bin:/bin", "python3", "-"])
    if case .failure(let problem) = missing {
        check(problem.message.contains("isn't on this computer"), "a thread that isn't there isn't branched")
    } else {
        check(false, "a thread that isn't there isn't branched")
    }
    var earlier = PromptSender.Request(agent: .claude, sessionID: "parent-1", host: nil, folder: "/Users/me/app", prompt: "Back to the plan")
    earlier.fork = true
    earlier.forkAt = "a1b2c3d4-0000-4000-8000-000000000001"
    if case .success(let plan) = PromptSender.plan(earlier) {
        check(Array(plan.arguments.prefix(6)) == ["-p", "--resume", "parent-1", "--fork-session", "--resume-session-at", earlier.forkAt!],
              "Claude Code: a branch from an earlier turn, resumed at its last answer")
    }
    earlier.forkAt = "--evil"
    if case .failure = PromptSender.plan(earlier) {
        check(true, "a message id that's an option isn't sent")
    } else {
        check(false, "a message id that's an option isn't sent")
    }

    // A turn that finished before its log was made is a branch's copy, if the log appeared while watching.
    let watching = Date(timeIntervalSince1970: 1_000_000)
    let made = watching.addingTimeInterval(3600)
    check(TranscriptWatcher.copied(made.addingTimeInterval(-60), madeAt: made, seen: made.addingTimeInterval(1), watching: watching)
          && !TranscriptWatcher.copied(made.addingTimeInterval(20), madeAt: made, seen: made.addingTimeInterval(1), watching: watching)
          && !TranscriptWatcher.copied(watching.addingTimeInterval(-60), madeAt: watching.addingTimeInterval(-120), seen: watching.addingTimeInterval(2), watching: watching),
          "a copied turn isn't news; a new one is, and so is one missed while Agent Buddy was closed")
}
