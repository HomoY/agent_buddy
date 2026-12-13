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

/// A project's instructions and memory on a server: the script run here, in a
/// scratch home standing in for the server's.
func checkRemoteProjectFiles() {
    print("Project files on a server")
    let manager = FileManager.default
    let home = manager.temporaryDirectory.appendingPathComponent("ab-remote-project-\(UUID().uuidString.prefix(8))")
    defer { try? manager.removeItem(at: home) }
    let folder = home.appendingPathComponent("work/site")
    let memory = home.appendingPathComponent(".claude/projects/\(Projects.claudeName(of: folder.path))/memory")
    try? manager.createDirectory(at: folder.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try? manager.createDirectory(at: memory, withIntermediateDirectories: true)
    try? "# Site\nUse pnpm.\n".write(to: folder.appendingPathComponent(".claude/CLAUDE.md"), atomically: true, encoding: .utf8)
    try? "- [Deploys](deploys.md)\n".write(to: memory.appendingPathComponent("MEMORY.md"), atomically: true, encoding: .utf8)
    try? "Deploy on Fridays · 周五部署\n".write(to: memory.appendingPathComponent("deploys.md"), atomically: true, encoding: .utf8)
    try? "not a memory".write(to: memory.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    let transport = ["/usr/bin/env", "HOME=\(home.path)", "PATH=/usr/bin:/bin", "python3", "-"]

    guard case .success(let listed) = RemoteProjectFiles.list(host: "gpu", folder: folder.path, claudeLog: nil, transport: transport) else {
        check(false, "lists the project's files there")
        return
    }
    check(listed.instructions.map(\.name) == [".claude/CLAUDE.md", "AGENTS.md"] && listed.instructions.map(\.exists) == [true, false],
          "its instructions: .claude/CLAUDE.md where that's the one, AGENTS.md not made yet: \(listed.instructions.map(\.name))")
    check(listed.instructions.first?.lines == 3 && listed.instructions.allSatisfy { $0.host == "gpu" }, "each with its lines, and its server")
    check(listed.memory.map(\.name) == ["MEMORY.md", "deploys.md"], "Claude Code's memory of it, MEMORY.md first, .md files alone")
    let beside = RemoteProjectFiles.list(host: "gpu", folder: "/elsewhere", claudeLog: memory.deletingLastPathComponent().appendingPathComponent("s1.jsonl").path,
                                         transport: transport)
    if case .success(let found) = beside {
        check(found.memory.count == 2, "a Claude Code log there known: its memory beside it")
    } else {
        check(false, "a Claude Code log there known: its memory beside it")
    }

    let deploys = memory.appendingPathComponent("deploys.md").path
    guard case .success(let read) = RemoteProjectFiles.read(host: "gpu", path: deploys, transport: transport), let modified = read.modified else {
        check(false, "reads a file there")
        return
    }
    check(read.text == "Deploy on Fridays · 周五部署\n", "reads a file there, \"·\" and Chinese as they are")
    let saved = RemoteProjectFiles.write(host: "gpu", path: deploys, text: "Deploy on Thursdays · 周四部署\n", expected: modified, transport: transport)
    check((try? String(contentsOfFile: deploys, encoding: .utf8)) == "Deploy on Thursdays · 周四部署\n" && (try? saved.get()) != .changed,
          "writes it, as read")
    try? "An agent wrote this\n".write(toFile: deploys, atomically: true, encoding: .utf8)
    try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: deploys)
    let stale = RemoteProjectFiles.write(host: "gpu", path: deploys, text: "Mine\n", expected: modified, transport: transport)
    check((try? stale.get()) == .changed && (try? String(contentsOfFile: deploys, encoding: .utf8)) == "An agent wrote this\n",
          "changed there since it was read: not written over unseen")
    _ = RemoteProjectFiles.write(host: "gpu", path: deploys, text: "Mine\n", expected: modified, force: true, transport: transport)
    check((try? String(contentsOfFile: deploys, encoding: .utf8)) == "Mine\n", "unless you save again")
    let agents = folder.appendingPathComponent("AGENTS.md").path
    let made = RemoteProjectFiles.write(host: "gpu", path: agents, text: "Be brief.\n", expected: nil, transport: transport)
    check((try? made.get()) != .changed && manager.fileExists(atPath: agents), "one not made yet: saving makes it")

    let moved = RemoteProjectFiles.forget(host: "gpu", path: deploys, transport: transport)
    let kept = memory.deletingLastPathComponent().appendingPathComponent("memory-forgotten/deploys.md").path
    check((try? moved.get()) == kept && !manager.fileExists(atPath: deploys) && manager.fileExists(atPath: kept),
          "forgetting moves it out of Claude Code's way, into memory-forgotten beside it")
    check((try? RemoteProjectFiles.folder(host: "gpu", path: "~/work/site/..", make: false, transport: transport).get()) == home.appendingPathComponent("work").path,
          "a folder there, as its full path, ~ and .. worked out")
    if case .failure(let missing) = RemoteProjectFiles.folder(host: "gpu", path: "~/work/new", make: false, transport: transport) {
        check(missing.message == "There's no folder ~/work/new on gpu.", "one that isn't there: said so, nothing made")
    } else {
        check(false, "one that isn't there: said so, nothing made")
    }
    check((try? RemoteProjectFiles.folder(host: "gpu", path: "~/work/new", make: true, transport: transport).get()) == home.appendingPathComponent("work/new").path
          && manager.fileExists(atPath: home.appendingPathComponent("work/new").path), "made, when asked")
    if case .failure(let problem) = RemoteProjectFiles.read(host: "gpu", path: deploys, transport: ["/usr/bin/false"]) {
        check(problem.message.hasPrefix("gpu:"), "a server that fails says so: \(problem.message)")
    } else {
        check(false, "a server that fails says so")
    }
    // CLAUDE.md linked to AGENTS.md (a common setup): saving it writes AGENTS.md, the link kept.
    let shared = home.appendingPathComponent("work/linked")
    try? manager.createDirectory(at: shared, withIntermediateDirectories: true)
    try? "Old.\n".write(to: shared.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
    try? manager.createSymbolicLink(atPath: shared.appendingPathComponent("CLAUDE.md").path, withDestinationPath: "AGENTS.md")
    let linkedPath = shared.appendingPathComponent("CLAUDE.md").path
    let linkedRead = try? RemoteProjectFiles.read(host: "gpu", path: linkedPath, transport: transport).get()
    let throughLink = RemoteProjectFiles.write(host: "gpu", path: linkedPath, text: "New.\n", expected: linkedRead?.modified, transport: transport)
    var savedThrough = false
    if case .success(.saved) = throughLink { savedThrough = true }
    check(savedThrough && (try? manager.destinationOfSymbolicLink(atPath: linkedPath)) == "AGENTS.md"
          && (try? String(contentsOf: shared.appendingPathComponent("AGENTS.md"), encoding: .utf8)) == "New.\n"
          && ((try? manager.contentsOfDirectory(atPath: shared.path)) ?? []).sorted() == ["AGENTS.md", "CLAUDE.md"],
          "saving a linked CLAUDE.md writes what it points to, keeps the link, leaves no draft")
    // A server whose shell greets every login: the answer is still read.
    let chatty = ["/bin/sh", "-c", "echo 'Welcome to gpu!'; HOME='\(home.path)' PATH=/usr/bin:/bin exec python3 -"]
    check((try? RemoteProjectFiles.read(host: "gpu", path: linkedPath, transport: chatty).get())?.text == "New.\n",
          "a server that prints a greeting first: the answer still read")
}
