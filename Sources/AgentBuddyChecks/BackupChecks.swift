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
