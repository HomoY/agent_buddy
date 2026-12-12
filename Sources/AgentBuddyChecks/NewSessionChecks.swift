import AgentBuddyCore
import Foundation

/// A new session begun from Agent Buddy: the command, Codex's id, and the
/// folders to begin in.
func checkNewSessions() {
    print("A new session, in a folder you've worked in")
    var claude = PromptSender.Request(agent: .claude, sessionID: "5d1c0f9e-new", host: nil, folder: "/Users/me/app", prompt: "Begin",
                                      permissionMode: "acceptEdits")
    claude.isNew = true
    if case .success(let plan) = PromptSender.plan(claude) {
        check(Array(plan.arguments.prefix(3)) == ["-p", "--session-id", "5d1c0f9e-new"] && !plan.arguments.contains("--resume")
              && plan.arguments.contains("acceptEdits"),
              "Claude Code: a new session, with the id it's given, its mode kept: \(plan.arguments)")
    } else {
        check(false, "a plan for a new Claude Code session")
    }
    var codex = PromptSender.Request(agent: .codex, sessionID: "new-1a2b3c4d", host: "gpu", folder: "/home/me/site", prompt: "Begin")
    codex.isNew = true
    if case .success(let plan) = PromptSender.plan(codex) {
        check(plan.arguments.first == "exec" && !plan.arguments.contains("resume") && !plan.arguments.contains("new-1a2b3c4d")
              && plan.arguments.last == "-" && plan.arguments.contains("--json"),
              "Codex: codex exec, a thread of its own, the prompt from stdin: \(plan.arguments)")
    } else {
        check(false, "a plan for a new Codex session")
    }
    codex.isNew = false
    codex.sessionID = "th-1"
    if case .success(let plan) = PromptSender.plan(codex) {
        check(Array(plan.arguments.prefix(2)) == ["exec", "resume"] && plan.arguments.suffix(2) == ["th-1", "-"], "once begun, resumed as any other")
    }
    let output = """
    {"type":"thread.started","thread_id":"0199a2b3-c4d5"}
    {"type":"turn.started"}
    """
    check(PromptSender.sessionID(inOutput: output, agent: .codex) == "0199a2b3-c4d5" && PromptSender.sessionID(inOutput: #"{"type":"turn.started"}"#, agent: .codex) == nil,
          "Codex's id, from its first line; none before it's said")

    let claudeHead = """
    {"type":"file-history-snapshot","messageId":"m1"}
    {"type":"user","cwd":"/Users/me/app","sessionId":"s1","message":{"role":"user","content":"Hi"}}
    """
    let codexHead = #"{"timestamp":"2026-11-04T10:00:00Z","type":"session_meta","payload":{"id":"th-1","cwd":"/home/me/site","originator":"codex_exec"}}"#
    check(WorkFolders.folder(inLogHead: claudeHead, agent: .claude) == "/Users/me/app"
          && WorkFolders.folder(inLogHead: codexHead, agent: .codex) == "/home/me/site"
          && WorkFolders.folder(inLogHead: #"{"type":"summary"}"#, agent: .claude) == nil,
          "a log's folder, from its first lines")
    let now = Date()
    let merged = WorkFolders.merged([
        WorkFolder(path: "/Users/me/app", host: nil, agents: [.claude], lastUsed: now.addingTimeInterval(-3600)),
        WorkFolder(path: "/Users/me/app", host: nil, agents: [.codex], lastUsed: now),
        WorkFolder(path: "/Users/me/app", host: "gpu", agents: [.claude], lastUsed: now.addingTimeInterval(-60)),
        WorkFolder(path: "/Users/me/old", host: nil, agents: [.claude], lastUsed: now.addingTimeInterval(-86_400)),
    ])
    check(merged.map(\.id) == ["|/Users/me/app", "gpu|/Users/me/app", "|/Users/me/old"] && merged.first?.agents == [.codex, .claude],
          "one of each folder, by server too, newest first, with every agent that worked there: \(merged.map(\.id))")

    var archive = SessionArchive()
    archive.record(JobEvent(id: "j1", agent: .codex, outcome: .completed, sessionID: "th-9", finishedAt: now, source: "gpu"))
    check(WorkFolders.kept(archive).isEmpty, "a kept window's folder, not yet learned, isn't offered")
    archive.learn("codex|gpu|th-9", title: nil, project: "site", path: nil, folder: "/home/me/site")
    let kept = WorkFolders.kept(archive)
    check(kept.count == 1 && kept.first?.host == "gpu" && kept.first?.path == "/home/me/site", "once learned, it's offered, on its server")
    if let data = try? JSONEncoder().encode(archive), let back = try? JSONDecoder().decode(SessionArchive.self, from: data) {
        check(back.entries.first?.folder == "/home/me/site", "and kept with the archive")
    }
    let older = #"{"entries":[{"key":"claude||s1","agent":"claude","sessionID":"s1","jobs":[]}]}"#
    check((try? JSONDecoder().decode(SessionArchive.self, from: Data(older.utf8)))?.entries.first?.folder == nil,
          "an archive kept before folders were reads as it was")

    let home = FileManager.default.temporaryDirectory.appendingPathComponent("ab-home-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    try? FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    check(WorkFolders.claudeDefaultMode(home: home) == nil, "no settings: Claude Code's own default")
    try? #"{"permissions":{"defaultMode":"acceptEdits","allow":[]}}"#.write(to: home.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
    check(WorkFolders.claudeDefaultMode(home: home) == "acceptEdits", "the default mode you set, which a new session takes")
}
