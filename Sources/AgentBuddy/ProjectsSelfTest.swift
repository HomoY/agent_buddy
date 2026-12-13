import AgentBuddyCore
import AppKit
import SwiftUI

/// `AgentBuddy --selftest-projects [--picture FOLDER]`: the Projects window's
/// list, made from sample sessions in a scratch folder (nothing of yours is
/// read): starring, hiding, searching, sorting and adding a folder, kept as
/// they would be. With --picture, the list and a project's page, drawn off screen.
@MainActor
enum ProjectsSelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        let suite = "io.github.homoy.agentbuddy.selftest-projects"
        guard let defaults = UserDefaults(suiteName: suite) else { return 1 }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appendingPathComponent("ab-projects-test-\(UUID().uuidString.prefix(8))")
        defer { try? manager.removeItem(at: work) }
        let (sessions, shop) = samples(in: work)
        let now = Date()

        print("Projects")
        let model = ProjectsModel(defaults: defaults, cache: nil)
        model.preview(sessions: sessions, notes: [:], now: now)
        let shopID = Projects.id(folder: shop.path, host: nil)
        let apiID = Projects.id(folder: "/home/me/api", host: nil)
        check(model.projects.map(\.name) == ["shop", "api", "ml", "notes"], "a project a folder, the latest used first: \(model.projects.map(\.name))")
        let mlID = Projects.id(folder: "/srv/ml", host: "gpu-box")
        check(model.project(shopID)?.sessions.count == 4 && model.project(mlID)?.host == "gpu-box", "its sessions; a server's own")
        model.change(mlID) { $0.about = "Training" }
        check(model.project(mlID)?.note.about == "Training", "a server's project keeps what you say of it too")
        model.change(mlID) { $0.about = nil }

        model.change(shopID) { note in
            note.starred = true
            note.name = "Shop"
            note.about = "The storefront: checkout, cart and the login flow."
        }
        let kept = defaults.data(forKey: ProjectsModel.notesKey).flatMap { try? JSONDecoder().decode([String: ProjectNote].self, from: $0) }
        check(kept?[shopID]?.starred == true && kept?[shopID]?.name == "Shop", "a star, a name and a description are kept")
        model.show = .starred
        check(model.shown.map(\.id) == [shopID], "Starred: the starred alone")
        model.show = .all
        model.query = "fast"
        check(model.shown.isEmpty, "search looks at names, folders and descriptions, not sessions")
        model.query = "storefront"
        check(model.shown.map(\.id) == [shopID], "found by its description")
        model.query = ""
        model.change(apiID) { $0.hidden = true }
        check(!model.shown.contains { $0.id == apiID } && model.hiddenCount == 1, "a hidden project leaves the list")
        model.hiddenShown = true
        check(model.shown.contains { $0.id == apiID }, "and shows again when asked")
        model.hiddenShown = false
        model.change(apiID) { $0.hidden = false }
        check(kept != nil && (defaults.data(forKey: ProjectsModel.notesKey).flatMap { try? JSONDecoder().decode([String: ProjectNote].self, from: $0) })?[apiID] == nil,
              "a note back to nothing said isn't kept")
        model.sort = .name
        check(model.shown.map(\.name) == ["api", "ml", "notes", "Shop"], "sorted by name: \(model.shown.map(\.name))")
        model.sort = .activity
        let added = work.appendingPathComponent("new-site").path
        model.add(folder: added)
        check(model.open == Projects.id(folder: added, host: nil) && model.project(model.open)?.sessions.isEmpty == true,
              "a folder added is a project, opened at once, with no sessions yet")
        model.open = nil
        model.change(Projects.id(folder: added, host: nil)) { $0 = ProjectNote() }

        if let index = CommandLine.arguments.firstIndex(of: "--picture"), index + 1 < CommandLine.arguments.count {
            let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            ProjectsView.home = work.path
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            picture(ProjectsView(model: model, actions: ProjectActions()).background(Theme.page), size: NSSize(width: 980, height: 700),
                    to: folder.appendingPathComponent("projects.png"))
            model.open = shopID
            picture(ProjectsView(model: model, actions: ProjectActions()).background(Theme.page), size: NSSize(width: 980, height: 760),
                    to: folder.appendingPathComponent("project.png"))
            picture(ProjectsView(model: model, actions: ProjectActions()).background(Theme.page), size: NSSize(width: 660, height: 900),
                    to: folder.appendingPathComponent("project-narrow.png"))
            if let instructions = Projects.instructions(in: shop.path).first {
                picture(ProjectFileEditor(file: instructions, done: {}), size: NSSize(width: 680, height: 420),
                        to: folder.appendingPathComponent("editor.png"))
            }
            model.open = nil
            // With servers: New Project on one, and its sheet.
            picture(ProjectsView(model: model, actions: ProjectActions(servers: { ["gpu-box", "build-server"] })).background(Theme.page),
                    size: NSSize(width: 980, height: 240), to: folder.appendingPathComponent("projects-servers.png"))
            picture(ServerFolderSheet(host: "gpu-box", known: ["/srv/ml", "/home/me/site"]) { _ in }, size: NSSize(width: 460, height: 340),
                    to: folder.appendingPathComponent("server-folder.png"))
        }
        print(failures == 0 ? "Projects self-test passed." : "\(failures) projects check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    /// Sample sessions, as the tour's: a shop on this Mac (with its instructions
    /// and Claude Code's memory, in the scratch folder), an API, notes, and a
    /// server's model training.
    static func samples(in work: URL) -> ([ProjectSession], URL) {
        let manager = FileManager.default
        let shop = work.appendingPathComponent("shop")
        let logs = work.appendingPathComponent("claude/projects/\(Projects.claudeName(of: shop.path))")
        try? manager.createDirectory(at: logs.appendingPathComponent("memory"), withIntermediateDirectories: true)
        try? manager.createDirectory(at: shop, withIntermediateDirectories: true)
        try? "# Shop\n\n- Use pnpm, not npm.\n- Run `pnpm test` before saying it's done.\n- The checkout lives in src/checkout.\n"
            .write(to: shop.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        for (name, text) in [("MEMORY.md", "- [Testing](testing.md)\n- [Deploys](deploys.md)\n"),
                             ("testing.md", "The login test is flaky on CI: retry once.\n"),
                             ("deploys.md", "Deploys go out on Tuesdays.\n")] {
            try? text.write(to: logs.appendingPathComponent("memory/\(name)"), atomically: true, encoding: .utf8)
        }
        let now = Date()
        func session(_ agent: Agent, _ id: String, _ folder: String, _ title: String?, _ prompt: String?, _ minutesAgo: Double, host: String? = nil) -> ProjectSession {
            ProjectSession(agent: agent, sessionID: id, path: host == nil && agent == .claude ? logs.appendingPathComponent("\(id).jsonl").path : nil,
                           host: host, folder: folder, title: title, firstPrompt: prompt, lastUsed: now.addingTimeInterval(-minutesAgo * 60))
        }
        let sessions = [
            session(.claude, "s1", shop.path, "Checkout test: is the new page better?", "Is variant B really better? Work out the significance", 4),
            session(.codex, "s2", shop.path, "Add dark mode to the dashboard", "Add dark mode, following the system", 95),
            session(.claude, "s3", shop.path, nil, "Fix the flaky login test", 60 * 26),
            session(.claude, "s4", shop.path, "Move the cart to the new API", "The cart should call /v2/cart", 60 * 50),
            session(.codex, "s5", "/home/me/api", "Move the API to FastAPI", "Move the API to FastAPI, keeping the routes", 60 * 3),
            session(.claude, "s6", "/srv/ml", "Train the ranking model", nil, 60 * 5, host: "gpu-box"),
            session(.claude, "s7", "/home/me/notes", "Summarize this week's meeting notes", "Summarize this week's meeting notes", 60 * 30),
        ]
        return (sessions, shop)
    }

    static func picture(_ view: some View, size: NSSize, to url: URL, dark: Bool = false) {
        let host = NSHostingView(rootView: view.displayStyled())
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("  wrote \(url.path)")
        }
    }
}
