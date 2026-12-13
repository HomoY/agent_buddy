import AgentBuddyCore
import Foundation

/// Back up and migrate: every agent's chats, memory and settings counted,
/// written into one zip (sign-ins and keys never), and brought back into
/// another home folder, what's there kept or replaced.
func checkBackup() {
    print("Back up and migrate")
    let manager = FileManager.default
    let scratch = manager.temporaryDirectory.appendingPathComponent("ab-backup-\(UUID().uuidString.prefix(8))")
    defer { try? manager.removeItem(at: scratch) }
    let old = scratch.appendingPathComponent("old-home")
    let new = scratch.appendingPathComponent("new-home")
    func roots(_ home: URL) -> Backup.Roots {
        Backup.Roots(claude: home.appendingPathComponent(".claude"), claudeJSON: home.appendingPathComponent(".claude.json"),
                     codex: home.appendingPathComponent(".codex"), copilot: home.appendingPathComponent(".copilot"), home: home)
    }
    func put(_ text: String, _ path: String, in home: URL) {
        let url = home.appendingPathComponent(path)
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
    let project = Projects.claudeName(of: old.path + "/shop")
    put("{\"type\":\"user\"}\n", ".claude/projects/\(project)/s1.jsonl", in: old)
    put("{}\n", ".claude/projects/\(project)/s1/subagents/a.jsonl", in: old)
    put("- [Testing](testing.md)\n", ".claude/projects/\(project)/memory/MEMORY.md", in: old)
    put("Use pnpm.\n", ".claude/CLAUDE.md", in: old)
    put("{\"model\":\"opus\"}", ".claude/settings.json", in: old)
    put("{\"token\":\"secret\"}", ".claude/.credentials.json", in: old)
    put("# Skill", ".claude/skills/review/SKILL.md", in: old)
    put("# Gone", ".claude/skills/.trash/old/SKILL.md", in: old)
    put("cached", ".claude/cache/changelog.md", in: old)
    put("{\"mcpServers\":{}}", ".claude.json", in: old)
    put("{}\n", ".codex/sessions/2026/12/10/rollout-2026-12-10T08-00-00-th-1.jsonl", in: old)
    put("{}\n", ".codex/history.jsonl", in: old)
    put("Be brief.\n", ".codex/AGENTS.md", in: old)
    put("model = \"gpt\"\n", ".codex/config.toml", in: old)
    put("{\"tokens\":\"secret\"}", ".codex/auth.json", in: old)
    put("{}\n", ".copilot/session-state/abc/events.jsonl", in: old)

    let items = Backup.scan(roots: roots(old))
    func item(_ id: String) -> BackupItem? { items.first { $0.id == id } }
    check(item("claude.chats")?.files == 1 && (item("claude.chats")?.bytes ?? 0) > 0 && item("claude.memory")?.files == 2,
          "Claude Code: one chat (its sub-agents' with it), its memory and CLAUDE.md: \(items.map { "\($0.id) \($0.files)" })")
    let claudeSettings = Backup.files(owner: "claude", kind: .settings, roots: roots(old)).map(\.archivePath).sorted()
    check(claudeSettings == ["claude.json", "claude/settings.json", "claude/skills/review/SKILL.md"],
          "its settings, skills and .claude.json; not its sign-in, caches or the skills it threw away: \(claudeSettings)")
    check(item("codex.chats")?.files == 1 && item("codex.memory")?.files == 1 && item("codex.settings")?.files == 1 && item("copilot.chats")?.files == 1,
          "Codex's chat, AGENTS.md and config (not auth.json); Copilot's chat")
    check(item("copilot.memory") == nil && item("copilot.settings") == nil, "nothing counted where there's nothing to keep")

    // Written into one zip, the manifest at its top.
    let zip = scratch.appendingPathComponent("Backup.zip")
    let list = Backup.owners.flatMap { owner in BackupKind.allCases.flatMap { Backup.files(owner: owner, kind: $0, roots: roots(old)) } }
    let manifest = BackupManifest(made: Date(timeIntervalSince1970: 1_797_000_000), app: "Agent Buddy 1.0.0", home: old.path, items: items)
    do {
        try Backup.write(list, extra: [("agent-buddy/settings.plist", Data("plist".utf8))], manifest: manifest, to: zip)
    } catch {
        check(false, "the backup is written: \(error)")
        return
    }
    let listing = Process()
    listing.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    listing.arguments = ["-Z1", zip.path]
    let output = Pipe()
    listing.standardOutput = output
    try? listing.run()
    let entries = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
    listing.waitUntilExit()
    check(entries.contains(Backup.manifestName) && entries.contains("claude/projects/\(project)/s1/subagents/a.jsonl")
          && entries.contains("agent-buddy/settings.plist") && entries.contains("codex/AGENTS.md"),
          "the zip holds the manifest, every chat file, the memory and Agent Buddy's settings")
    check(!entries.contains { $0.contains("credentials") || $0.hasSuffix("auth.json") || $0.contains(".trash") || $0.contains("cache/") },
          "never a sign-in, a key, a cache or thrown-away skills")
    let read = Backup.manifest(of: zip)
    check(read?.made == manifest.made && read?.home == old.path && read?.items.map(\.id) == items.map(\.id)
          && read?.items.map(\.files) == items.map(\.files) && read?.items.map(\.bytes) == items.map(\.bytes),
          "its manifest reads back: when, from where, what")

    // Migrated into another home: Claude Code's project folder follows it; what's there is kept.
    put("Mine.\n", ".codex/AGENTS.md", in: new)
    let everything = Set(items.map(\.id))
    guard let restored = try? Backup.restore(zip, items: everything, replace: false, extra: ["agent-buddy/settings.plist"], roots: roots(new)) else {
        check(false, "the backup comes back in")
        return
    }
    let moved = new.appendingPathComponent(".claude/projects/\(Projects.claudeName(of: new.path + "/shop"))/s1.jsonl")
    check(manager.fileExists(atPath: moved.path) && manager.fileExists(atPath: new.appendingPathComponent(".claude/CLAUDE.md").path)
          && manager.fileExists(atPath: new.appendingPathComponent(".claude.json").path),
          "chats under the new home's project folder, memory and .claude.json in place")
    check((try? String(contentsOf: new.appendingPathComponent(".codex/AGENTS.md"), encoding: .utf8)) == "Mine.\n" && restored.kept == 1
          && restored.added == list.count - 1, "what's here already is kept, the rest added: \(restored)")
    check(restored.extra["agent-buddy/settings.plist"] == Data("plist".utf8), "Agent Buddy's settings come back for it to take")
    check(!manager.fileExists(atPath: new.appendingPathComponent(".claude/.credentials.json").path), "no sign-in brought in")
    let again = try? Backup.restore(zip, items: ["codex.memory"], replace: true, roots: roots(new))
    check((try? String(contentsOf: new.appendingPathComponent(".codex/AGENTS.md"), encoding: .utf8)) == "Be brief.\n" && again?.replaced == 1,
          "with Replace, the backup's in its place; only the parts chosen")
    let fresh = scratch.appendingPathComponent("third-home")
    _ = try? Backup.restore(zip, items: ["codex.chats"], replace: false, roots: roots(fresh))
    check(!manager.fileExists(atPath: fresh.appendingPathComponent(".claude").path)
          && manager.fileExists(atPath: fresh.appendingPathComponent(".codex/history.jsonl").path), "only the parts chosen come in")
    check(Backup.manifest(of: scratch.appendingPathComponent("missing.zip")) == nil, "not a backup: nothing read")
}

/// Backing up chosen chats: only those, each whole (a Claude Code chat with its
/// sub-agents' logs), Codex's thread names with Codex's, and the memory of the
/// chosen projects; brought back in as any backup is.
func checkBackupChosen() {
    print("Back up chosen chats")
    let manager = FileManager.default
    let home = manager.temporaryDirectory.appendingPathComponent("ab-backup-chosen-\(UUID().uuidString.prefix(8))")
    defer { try? manager.removeItem(at: home) }
    let roots = Backup.Roots(claude: home.appendingPathComponent(".claude"), claudeJSON: home.appendingPathComponent(".claude.json"),
                             codex: home.appendingPathComponent(".codex"), copilot: home.appendingPathComponent(".copilot"), home: home)
    func put(_ path: String, _ text: String = "{}\n") -> String {
        let url = home.appendingPathComponent(path)
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }
    let shop = home.path + "/shop"
    let folder = ".claude/projects/" + Projects.claudeName(of: shop)
    let one = put("\(folder)/one.jsonl")
    _ = put("\(folder)/one/subagents/agent-a.jsonl")
    _ = put("\(folder)/one/tool-results/big.txt", "lots")
    let two = put("\(folder)/two.jsonl")
    _ = put("\(folder)/memory/MEMORY.md", "- notes\n")
    let rollout = put(".codex/sessions/2026/12/10/rollout-2026-12-10T08-00-00-th-1.jsonl")
    _ = put(".codex/sessions/2026/12/11/rollout-2026-12-11T08-00-00-th-2.jsonl")
    _ = put(".codex/session_index.jsonl", "{\"id\":\"th-1\",\"thread_name\":\"API move\"}\n")
    func chat(_ agent: Agent, _ id: String, _ path: String, host: String? = nil) -> ProjectSession {
        ProjectSession(agent: agent, sessionID: id, path: path, host: host, folder: shop, title: id, firstPrompt: nil, lastUsed: Date())
    }
    let chosen = [chat(.claude, "one", one), chat(.codex, "th-1", rollout), chat(.claude, "far", "/srv/logs/far.jsonl", host: "gpu-box")]
    let files = Backup.files(chats: chosen, memoryOf: [shop], roots: roots).map(\.archivePath).sorted()
    check(files == ["claude/projects/\(Projects.claudeName(of: shop))/memory/MEMORY.md",
                    "claude/projects/\(Projects.claudeName(of: shop))/one.jsonl",
                    "claude/projects/\(Projects.claudeName(of: shop))/one/subagents/agent-a.jsonl",
                    "claude/projects/\(Projects.claudeName(of: shop))/one/tool-results/big.txt",
                    "codex/session_index.jsonl",
                    "codex/sessions/2026/12/10/rollout-2026-12-10T08-00-00-th-1.jsonl"],
          "only the chats chosen, each whole, Codex's names, the project's memory; a server's left out: \(files)")
    check(!files.contains { $0.hasSuffix("two.jsonl") || $0.contains("th-2") }, "the chats not chosen stay out")
    let withoutMemory = Backup.files(chats: [chat(.claude, "two", two)], roots: roots).map(\.archivePath)
    check(withoutMemory == ["claude/projects/\(Projects.claudeName(of: shop))/two.jsonl"], "without its memory, just the chat")
    let items = Backup.items(of: Backup.files(chats: chosen, memoryOf: [shop], roots: roots))
    check(items.map(\.id) == ["claude.memory", "claude.chats", "codex.chats"] || Set(items.map(\.id)) == ["claude.memory", "claude.chats", "codex.chats"],
          "counted as parts: \(items.map(\.id))")
    check(items.first { $0.id == "claude.chats" }?.files == 1 && items.first { $0.id == "codex.chats" }?.files == 1
          && items.first { $0.id == "claude.memory" }?.files == 1, "one chat each, the memory's one file")

    // Written and brought back elsewhere, as any backup.
    let zip = home.appendingPathComponent("Chosen.zip")
    let list = Backup.files(chats: chosen, memoryOf: [shop], roots: roots)
    let other = home.appendingPathComponent("other-home")
    let otherRoots = Backup.Roots(claude: other.appendingPathComponent(".claude"), claudeJSON: other.appendingPathComponent(".claude.json"),
                                  codex: other.appendingPathComponent(".codex"), copilot: other.appendingPathComponent(".copilot"), home: other)
    do {
        try Backup.write(list, extra: [], manifest: BackupManifest(made: Date(), app: "test", home: home.path, items: Backup.items(of: list)), to: zip)
        let restored = try Backup.restore(zip, items: Set(Backup.items(of: list).map(\.id)), replace: false, roots: otherRoots)
        let moved = other.appendingPathComponent(".claude/projects/\(Projects.claudeName(of: other.path + "/shop"))/one/subagents/agent-a.jsonl")
        check(restored.added == list.count && manager.fileExists(atPath: moved.path)
              && manager.fileExists(atPath: other.appendingPathComponent(".codex/session_index.jsonl").path),
              "brought back in on another home: the chosen chats, whole, where their agents look")
    } catch {
        check(false, "the chosen chats' backup is written and comes back: \(error)")
    }
}

/// Migrating onto a Mac that isn't empty: links kept, a file that can't be brought in doesn't stop the
/// rest, shared lists joined, ~/.claude.json joined, no API key, and a crafted backup refused.
func checkBackupSafety() {
    print("Back up and migrate, onto a Mac that isn't empty")
    let manager = FileManager.default
    let scratch = manager.temporaryDirectory.appendingPathComponent("ab-backup-safe-\(UUID().uuidString.prefix(8))")
    defer { try? manager.removeItem(at: scratch) }
    let old = scratch.appendingPathComponent("old-home")
    let new = scratch.appendingPathComponent("new-home")
    let dotfiles = scratch.appendingPathComponent("dotfiles")
    func roots(_ home: URL) -> Backup.Roots {
        Backup.Roots(claude: home.appendingPathComponent(".claude"), claudeJSON: home.appendingPathComponent(".claude.json"),
                     codex: home.appendingPathComponent(".codex"), copilot: home.appendingPathComponent(".copilot"), home: home)
    }
    func put(_ text: String, _ path: String, in home: URL) {
        let url = home.appendingPathComponent(path)
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
    func link(_ path: String, in home: URL, to target: URL) {
        let url = home.appendingPathComponent(path)
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? manager.createSymbolicLink(at: url, withDestinationURL: target)
    }
    func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    // The old Mac: a linked AGENTS.md and a linked skill folder (a dotfiles setup), an API key in .claude.json.
    put("Be brief.\n", "AGENTS.md", in: dotfiles)
    put("# Linked skill", "skills/linked/SKILL.md", in: dotfiles)
    link(".codex/AGENTS.md", in: old, to: dotfiles.appendingPathComponent("AGENTS.md"))
    link(".claude/skills/linked", in: old, to: dotfiles.appendingPathComponent("skills/linked"))
    put("Old rules.\n", ".claude/CLAUDE.md", in: old)
    put("{\"model\":\"old\"}", ".claude/settings.json", in: old)
    put("{\"id\":\"old-thread\"}\n{\"id\":\"both\"}\n", ".codex/session_index.jsonl", in: old)
    put("{}\n", ".codex/sessions/2026/12/10/rollout-a.jsonl", in: old)
    put("{\"primaryApiKey\":\"sk-ant-SECRET\",\"oauthAccount\":\"old\",\"projects\":{\"/old\":{\"trusted\":true}},\"tipsShown\":3}",
        ".claude.json", in: old)
    let items = Backup.scan(roots: roots(old))
    check(items.first { $0.id == "codex.memory" }?.files == 1 && Backup.files(owner: "claude", kind: .settings, roots: roots(old))
          .contains { $0.archivePath == "claude/skills/linked/SKILL.md" },
          "linked files and a linked skill folder are counted and taken")
    let zip = scratch.appendingPathComponent("Backup.zip")
    put("an older backup", "Backup.zip", in: scratch)
    let list = Backup.owners.flatMap { owner in BackupKind.allCases.flatMap { Backup.files(owner: owner, kind: $0, roots: roots(old)) } }
    let manifest = BackupManifest(made: Date(), app: "Agent Buddy", home: old.path, items: items)
    do {
        try Backup.write(list, extra: [], manifest: manifest, to: zip)
    } catch {
        check(false, "the backup is written: \(error)")
        return
    }
    check(Backup.manifest(of: zip) != nil && !manager.fileExists(atPath: scratch.appendingPathComponent(".Backup.zip.partial").path),
          "over an older backup: replaced once whole, nothing left beside it")
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    unzip.arguments = ["-p", zip.path, "claude.json"]
    let output = Pipe()
    unzip.standardOutput = output
    try? unzip.run()
    let inside = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    unzip.waitUntilExit()
    check(!inside.contains("sk-ant-SECRET") && inside.contains("oauthAccount"), "~/.claude.json goes in without its API key")

    // The new Mac: a linked CLAUDE.md, a link that leads nowhere, a locked folder, its own lists and account.
    put("Mine.\n", "CLAUDE.md", in: dotfiles)
    link(".claude/CLAUDE.md", in: new, to: dotfiles.appendingPathComponent("CLAUDE.md"))
    link(".codex/AGENTS.md", in: new, to: scratch.appendingPathComponent("nowhere.md"))
    // A folder the skill can't go into (locked): that one file fails.
    let locked = new.appendingPathComponent(".claude/skills")
    try? manager.createDirectory(at: locked, withIntermediateDirectories: true)
    try? manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    put("{\"id\":\"new-thread\"}\n{\"id\":\"both\"}\n", ".codex/session_index.jsonl", in: new)
    put("{\"oauthAccount\":\"new\",\"projects\":{\"/new\":{\"trusted\":true}}}", ".claude.json", in: new)
    do {
        let restored = try Backup.restore(zip, items: Set(items.map(\.id)), replace: true, roots: roots(new))
        check(restored.failed == 1 && restored.problem?.contains("SKILL.md") == true,
              "a file that can't be brought in is counted, the rest go on: \(restored.failed), \(restored.problem ?? "none")")
        check(manager.fileExists(atPath: new.appendingPathComponent(".codex/sessions/2026/12/10/rollout-a.jsonl").path),
              "and the chats after it still come in")
        let claudeMD = new.appendingPathComponent(".claude/CLAUDE.md")
        check((try? manager.destinationOfSymbolicLink(atPath: claudeMD.path)) != nil && read(dotfiles.appendingPathComponent("CLAUDE.md")) == "Old rules.\n",
              "replacing a linked CLAUDE.md: what it points to gets the backup's, the link stays")
        check((try? manager.destinationOfSymbolicLink(atPath: new.appendingPathComponent(".codex/AGENTS.md").path)) != nil,
              "a link that leads nowhere is left as it is")
        check(read(new.appendingPathComponent(".codex/session_index.jsonl")) == "{\"id\":\"new-thread\"}\n{\"id\":\"both\"}\n{\"id\":\"old-thread\"}\n",
              "Codex's chat names: the backup's joined to this Mac's, none lost, none twice")
        let joined = (try? JSONSerialization.jsonObject(with: Data(contentsOf: new.appendingPathComponent(".claude.json")))) as? [String: Any]
        let projects = joined?["projects"] as? [String: Any]
        check(joined?["oauthAccount"] as? String == "new" && projects?["/new"] != nil && projects?["/old"] != nil
              && joined?["tipsShown"] as? Int == 3 && joined?["primaryApiKey"] == nil,
              "~/.claude.json: this Mac's account kept, the old Mac's projects and settings added, no key")
    } catch {
        check(false, "the backup is brought in: \(error)")
    }

    // A crafted backup whose codex folder is a link elsewhere: refused, nothing moved.
    let crafted = scratch.appendingPathComponent("crafted")
    let victim = scratch.appendingPathComponent("victim")
    put("keep me", "AGENTS.md", in: victim)
    try? manager.createDirectory(at: crafted, withIntermediateDirectories: true)
    try? manager.copyItem(at: scratch.appendingPathComponent("old-home").appendingPathComponent("never"), to: crafted)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try? encoder.encode(manifest).write(to: crafted.appendingPathComponent(Backup.manifestName))
    try? manager.createSymbolicLink(at: crafted.appendingPathComponent("codex"), withDestinationURL: victim)
    let craftedZip = scratch.appendingPathComponent("crafted.zip")
    let zipper = Process()
    zipper.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zipper.currentDirectoryURL = crafted
    zipper.arguments = ["-q", "-y", "-r", craftedZip.path, "."]
    try? zipper.run()
    zipper.waitUntilExit()
    let elsewhere = scratch.appendingPathComponent("elsewhere-home")
    let refused = (try? Backup.restore(craftedZip, items: ["codex.memory"], replace: false, roots: roots(elsewhere))) == nil
    check(refused && read(victim.appendingPathComponent("AGENTS.md")) == "keep me"
          && !manager.fileExists(atPath: elsewhere.appendingPathComponent(".codex/AGENTS.md").path),
          "a backup with a link where a folder goes is refused, and nothing it points to is moved")
}
