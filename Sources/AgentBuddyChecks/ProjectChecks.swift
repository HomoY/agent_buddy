import AgentBuddyCore
import Foundation

/// Projects: every folder the agents work in, from their logs (read once each),
/// the windows kept on servers, and what you've said of each; their
/// instructions and Claude Code's memory of them.
func checkProjects() {
    print("Projects")
    let manager = FileManager.default
    let home = manager.temporaryDirectory.appendingPathComponent("ab-projects-\(UUID().uuidString)")
    defer { try? manager.removeItem(at: home) }
    let claude = home.appendingPathComponent(".claude/projects")
    let codex = home.appendingPathComponent(".codex/sessions/2026/12/10")
    let shop = home.appendingPathComponent("work/shop_site")
    let shopLogs = claude.appendingPathComponent(Projects.claudeName(of: shop.path))
    for folder in [shopLogs, codex, shop] {
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
    func write(_ lines: [String], to url: URL, modified: String) {
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try? manager.setAttributes([.modificationDate: ISO8601DateFormatter().date(from: modified) as Any], ofItemAtPath: url.path)
    }
    func claudePrompt(_ text: String, uuid: String, at: String) -> String {
        line(["type": "user", "uuid": uuid, "parentUuid": NSNull(), "timestamp": at, "sessionId": "s", "cwd": shop.path,
              "message": ["role": "user", "content": text]])
    }
    // Claude Code: one named later (its name comes after a long answer), one not named, one with nothing asked.
    let filler = line(["type": "assistant", "uuid": "a1", "parentUuid": "u1", "timestamp": "2026-12-10T09:00:10.000Z", "sessionId": "s",
                       "message": ["role": "assistant", "model": "claude-fable-5-1", "id": "m1",
                                   "content": [["type": "text", "text": String(repeating: "Long answer. ", count: 12_000)]]]])
    write([claudePrompt("Add a checkout test\nwith two variants", uuid: "u1", at: "2026-12-10T09:00:00.000Z"), filler,
           line(["type": "custom-title", "customTitle": "Checkout test", "sessionId": "named"])],
          to: shopLogs.appendingPathComponent("named.jsonl"), modified: "2026-12-10T09:30:00Z")
    write([claudePrompt("   \n  Fix the flaky login test  ", uuid: "u2", at: "2026-12-10T11:00:00.000Z")],
          to: shopLogs.appendingPathComponent("plain.jsonl"), modified: "2026-12-10T11:05:00Z")
    write([line(["type": "summary", "summary": "x", "leafUuid": "z"])], to: shopLogs.appendingPathComponent("empty.jsonl"), modified: "2026-12-10T12:00:00Z")
    // Codex: a thread in another folder, named in its index; a sub-agent's, left out.
    func codexLog(_ id: String, cwd: String, prompt: String, subagent: Bool = false) -> [String] {
        var meta: [String: Any] = ["id": id, "cwd": cwd, "originator": "codex_exec"]
        if subagent {
            meta["source"] = ["subagent": ["thread_spawn": ["parent_thread_id": "th-1"]]]
        }
        return [line(["timestamp": "2026-12-10T08:00:00.000Z", "type": "session_meta", "payload": meta]),
                line(["timestamp": "2026-12-10T08:00:01.000Z", "type": "event_msg", "payload": ["type": "task_started", "turn_id": "t1"]]),
                line(["timestamp": "2026-12-10T08:00:01.000Z", "type": "event_msg", "payload": ["type": "user_message", "message": prompt, "turn_id": "t1"]])]
    }
    write(codexLog("th-1", cwd: "/home/me/api", prompt: "Move the API to FastAPI"),
          to: codex.appendingPathComponent("rollout-2026-12-10T08-00-00-th-1.jsonl"), modified: "2026-12-10T08:20:00Z")
    write(codexLog("th-2", cwd: "/home/me/api", prompt: "Look at one file", subagent: true),
          to: codex.appendingPathComponent("rollout-2026-12-10T08-01-00-th-2.jsonl"), modified: "2026-12-10T08:21:00Z")
    let index = home.appendingPathComponent(".codex/session_index.jsonl")
    try? [line(["id": "th-1", "thread_name": "API move (old name)"]), line(["id": "th-1", "thread_name": "API move"])]
        .joined(separator: "\n").write(to: index, atomically: true, encoding: .utf8)
    let roots = TranscriptWatcher.Roots(claudeProjects: claude, codexSessions: home.appendingPathComponent(".codex/sessions"),
                                        codexIndex: index, copilotSessions: home.appendingPathComponent(".copilot"))

    let sessions = Projects.local(roots: roots)
    check(sessions.map(\.sessionID) == ["plain", "named", "th-1"], "every session asked something, newest first, sub-agents left out: \(sessions.map(\.sessionID))")
    let named = sessions.first { $0.sessionID == "named" }
    check(named?.title == "Checkout test" && named?.firstPrompt == "Add a checkout test" && named?.folder == shop.path,
          "Claude Code's: its name from the end of its log, its first prompt's first line, its folder")
    check(sessions.first?.name == "Fix the flaky login test" && sessions.first?.title == nil, "not named: its first prompt, trimmed")
    let thread = sessions.last
    check(thread?.title == "API move" && thread?.folder == "/home/me/api" && thread?.id == "codex||th-1",
          "Codex's: its latest name from the index, its folder, its window's key (the thread)")
    check(Projects.firstLine(of: String(repeating: "word ", count: 40)).count == 120, "a long first line is cut to 120 characters")

    // Read once: an unchanged log is taken from before, a changed one read again.
    var known = Dictionary(uniqueKeysWithValues: sessions.compactMap { session in session.path.map { ($0, session) } })
    if let path = named?.path {
        known[path]?.title = "From before"
    }
    if let plain = sessions.first?.path {
        known[plain]?.title = "Stale"
        try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: plain)
    }
    let again = Projects.local(known: known, roots: roots)
    check(again.first { $0.sessionID == "named" }?.title == "From before" && again.first { $0.sessionID == "plain" }?.title == nil,
          "logs not changed since are taken from before; changed ones are read again")

    // Projects: by folder, servers' from the windows kept, notes, and folders added by hand.
    var archive = SessionArchive()
    archive.record(JobEvent(id: "j1", agent: .claude, outcome: .completed, sessionID: "remote-1", title: "Train the model", project: "ml",
                            startedAt: Date(timeIntervalSince1970: 1_796_000_000), finishedAt: Date(timeIntervalSince1970: 1_796_000_600), source: "gpu-box"))
    _ = archive.learn("claude|gpu-box|remote-1", title: "Train the model", project: "ml", path: "/srv/logs/remote-1.jsonl", folder: "/srv/ml")
    let notes: [String: ProjectNote] = [
        Projects.id(folder: shop.path, host: nil): ProjectNote(name: "Shop", about: "The storefront", starred: true),
        Projects.id(folder: "/Users/me/new", host: nil): ProjectNote(added: Date(timeIntervalSince1970: 1_700_000_000)),
    ]
    let projects = Projects.gather(local: sessions, archive: archive, notes: notes)
    check(projects.map(\.id) == ["|" + shop.path, "|/home/me/api", "gpu-box|/srv/ml", "|/Users/me/new"],
          "a project a folder, the latest used first, one added by hand last: \(projects.map(\.id))")
    check(projects.first?.name == "Shop" && projects.first?.note.starred == true && projects.first?.sessions.count == 2
          && projects.first?.agents == [.claude], "what you've said of it: its name, description and star; its sessions and agents")
    check(projects[1].name == "api" && projects[2].host == "gpu-box" && projects[2].sessions.first?.id == "claude|gpu-box|remote-1"
          && projects[2].sessions.first?.title == "Train the model", "named by its folder; a server's from the windows kept, with its window's key")
    check(projects.last?.sessions.isEmpty == true && projects.last?.lastUsed == Date(timeIntervalSince1970: 1_700_000_000), "added by hand: no sessions yet")
    check(ProjectNote().isEmpty && !ProjectNote(hidden: true).isEmpty, "a note with nothing said isn't kept")

    // Its files: instructions (made or not), and Claude Code's memory.
    check(Projects.claudeName(of: "/Users/me/github/head_show") == "-Users-me-github-head-show", "Claude Code's name for a folder: all but letters and digits a dash")
    var files = Projects.instructions(in: shop.path)
    check(files.map(\.name) == ["CLAUDE.md", "AGENTS.md"] && files.allSatisfy { !$0.exists }, "instructions not made yet are offered: CLAUDE.md, AGENTS.md")
    try? manager.createDirectory(at: shop.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try? "# Shop\nUse pnpm.\n".write(to: shop.appendingPathComponent(".claude/CLAUDE.md"), atomically: true, encoding: .utf8)
    try? "mine".write(to: shop.appendingPathComponent("CLAUDE.local.md"), atomically: true, encoding: .utf8)
    files = Projects.instructions(in: shop.path)
    check(files.map(\.name) == [".claude/CLAUDE.md", "CLAUDE.local.md", "AGENTS.md"] && files[0].exists && files[0].lines == 3,
          "the one in .claude where that's it; your own CLAUDE.local.md: \(files.map(\.name))")
    let memory = shopLogs.appendingPathComponent("memory")
    try? manager.createDirectory(at: memory, withIntermediateDirectories: true)
    for name in ["testing.md", "MEMORY.md", "Deploys.md", "notes.txt"] {
        try? "x".write(to: memory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let projectSessions = projects.first?.sessions ?? []
    check(Projects.memory(of: shop.path, sessions: projectSessions, roots: roots).map(\.name) == ["MEMORY.md", "Deploys.md", "testing.md"],
          "Claude Code's memory: the index first, then its notes")
    check(Projects.claudeFolder(of: "/elsewhere/x", sessions: [], roots: roots) == roots.claudeProjects.appendingPathComponent("-elsewhere-x"),
          "a folder without Claude Code's sessions: its folder as Claude Code would name it")
}
