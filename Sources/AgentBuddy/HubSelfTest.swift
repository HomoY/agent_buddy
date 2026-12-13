import AgentBuddyCore
import AppKit
import SwiftUI

/// `AgentBuddy --selftest-hub [--picture FOLDER]`: Agent Buddy's window, from
/// the tour's samples (nothing of yours is read), each page drawn off screen:
/// New Session, Projects, Token Usage, Agent Windows and Settings, light and dark.
@MainActor
enum HubSelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        let suite = "io.github.homoy.agentbuddy.selftest-hub"
        guard let defaults = UserDefaults(suiteName: suite) else { return 1 }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("ab-hub-test-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: work) }

        let settings = AppSettings(defaults: defaults)
        settings.remoteHosts = ["gpu-box", "build-server"]
        let model = AppModel(settings: settings, notifier: Notifier())
        model.preview(readings: Tour.sampleReadings())
        model.preview(jobs: Tour.sampleJobs())
        model.preview(tokens: Tour.sampleTokens())
        model.preview(archive: Tour.sampleArchive())
        model.jobUsage.preview(Tour.sampleUsageSessions())
        let (newSessions, projects) = samples(in: work)
        let backup = sampleBackup()
        let state = HubState()

        print("Agent Buddy's window")
        check(HubPage.allCases.map(\.name) == ["New Session", "Projects", "Token Usage", "Agent Windows", "Backup", "Settings"],
              "its places: New Session, Projects, Token Usage, Agent Windows, Backup, Settings")
        check(BackupPage.detail(BackupItem(owner: "claude", kind: .chats, files: 37, bytes: 1, oldest: Date()), now: Date()).hasPrefix("37 chats · since ")
              && BackupPage.detail(BackupItem(owner: "codex", kind: .memory, files: 1, bytes: 1), now: Date()) == "1 file",
              "a part's count: its chats and since when, or its files")
        let week = TokenStatistics.summary(model.tokenEntries ?? [], period: .week, now: Date())
        let jobs = model.jobUsage.jobs(.week, now: Date())
        check(week.total.total > 0 && !jobs.isEmpty && Set(jobs.compactMap(\.project)).count > 1,
              "the samples have a week of tokens, and jobs in more than one project")
        let projectsOfWeek = JobStatistics.projects(jobs)
        check(projectsOfWeek.reduce(0) { $0 + $1.tokens.total } == jobs.reduce(0) { $0 + $1.tokens.total }
              && projectsOfWeek.allSatisfy { !$0.sessions.isEmpty },
              "sessions and projects: every job's tokens in one, each project with its sessions")
        var picked = ComparedItem.pick(.session, key: "a", name: "A", adding: false, in: [])
        check(picked.map(\.id) == ["session:a"], "a click picks a session to compare")
        picked = ComparedItem.pick(.project, key: "shop|", name: "shop", adding: true, in: picked)
        check(picked.map(\.id) == ["session:a", "project:shop|"] && picked.map(\.slot) == [0, 1], "\u{2303}-click adds a project, in a colour of its own")
        let projectSlot = picked[1].slot
        picked = ComparedItem.pick(.session, key: "a", name: "A", adding: true, in: picked)
        check(picked.map(\.id) == ["project:shop|"] && picked[0].slot == projectSlot, "\u{2303}-click again takes it away; the other keeps its colour")
        picked = ComparedItem.pick(.session, key: "b", name: "B", adding: false, in: picked)
        check(picked.map(\.id) == ["session:b"], "a plain click: that one alone")
        check(ComparedItem.pick(.session, key: "b", name: "B", adding: false, in: picked).isEmpty, "clicked again: none")
        for key in ["c", "d", "e", "f", "g"] {
            picked = ComparedItem.pick(.session, key: key, name: key, adding: true, in: picked)
        }
        check(picked.count == ComparedItem.most && picked.first?.key == "c" && Set(picked.map(\.slot)).count == ComparedItem.most,
              "at most \(ComparedItem.most), the first leaving, each its own colour")
        check(clickPicksAtOnce(model: model, jobs: jobs), "a click on a session picks it at once, not after the double-click time")
        check(TokenUsagePage.share(1, of: 300) == "<1%" && TokenUsagePage.share(150, of: 300) == "50%" && TokenUsagePage.share(0, of: 0) == "0%",
              "shares: <1%, 50%, nothing of nothing")

        if let index = CommandLine.arguments.firstIndex(of: "--picture"), index + 1 < CommandLine.arguments.count {
            let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let home = ProjectsView.home
            ProjectsView.home = work.path
            defer { ProjectsView.home = home }
            for page in HubPage.allCases {
                state.page = page
                for dark in page == .tokens || page == .projects ? [false, true] : [false] {
                    let view = HubView(state: state, newSessions: newSessions, projects: projects, backup: backup, read: { _ in })
                        .environmentObject(model)
                        .environmentObject(settings)
                        .defaultAppStorage(defaults)
                    ProjectsSelfTest.picture(view, size: NSSize(width: 1120, height: 760),
                                             to: folder.appendingPathComponent("hub-\(page.rawValue)\(dark ? "-dark" : "").png"), dark: dark)
                }
                // The cartoons, large: standing, then each step of the stride; and the floating panel with them, Claude at work.
                if page == .newSession {
                    for dark in [false, true] {
                        let grid = Grid(horizontalSpacing: 14, verticalSpacing: 10) {
                            ForEach(Agent.allCases) { agent in
                                GridRow {
                                    Text(agent.clientName).uiFont(13).foregroundStyle(Theme.text)
                                    AgentCartoon(agent: agent, running: false, size: 72)
                                    ForEach(0..<4, id: \.self) { step in
                                        AgentCartoon(agent: agent, running: true, size: 72, step: step)
                                    }
                                }
                            }
                        }
                        .padding(20)
                        .background(Theme.page)
                        ProjectsSelfTest.picture(grid, size: NSSize(width: 640, height: 720), to: folder.appendingPathComponent("cartoons\(dark ? "-dark" : "").png"), dark: dark)
                    }
                    settings.cartoons = true
                    model.preview(working: [WorkingSession(agent: .claude, source: nil, sessionID: "c", name: nil, folder: "/w/shop",
                                                           since: Date(), lastWork: Date())], keepingAwake: true)
                    ProjectsSelfTest.picture(FloatingHUDView().environmentObject(model).environmentObject(settings).padding(20).background(Theme.page),
                                             size: NSSize(width: 520, height: 110), to: folder.appendingPathComponent("panel-cartoons.png"))
                    settings.cartoons = false
                    model.preview(working: [], keepingAwake: false)
                }
                // Each tab of Settings, as the window shows it.
                if page == .settings {
                    for tab in SettingsTab.allCases {
                        let view = SettingsPage(tab: tab, inHub: true, suggestedServers: [], done: {})
                            .environmentObject(model)
                            .environmentObject(settings)
                            .defaultAppStorage(defaults)
                            .background(Theme.card)
                        ProjectsSelfTest.picture(view, size: NSSize(width: 900, height: 1500), to: folder.appendingPathComponent("settings-\(tab.rawValue).png"))
                    }
                }
                // Choosing projects and chats to back up.
                if page == .backup {
                    backup.projects = projects.model
                    let shop = projects.model.projects.first { $0.name == "Shop" }
                    let sessions = projects.model.projects.flatMap(\.sessions)
                    let sizes = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { ($1.id, Int64(4_000_000 + $0 * 3_100_000)) })
                    backup.previewChats(sizes, chosen: Set((shop?.sessions.prefix(3) ?? []).map(\.id)), expanded: Set([shop?.id].compactMap { $0 }))
                    let offered = backup.choosable.first { $0.name == "Shop" }!
                    check(backup.chosenState(offered) == nil && backup.chosenSessions.count == 2 && backup.chosenFolders.count == 1,
                          "two of the shop's three chats on this Mac chosen (its Codex chat has no log here): half ticked, two counted")
                    backup.toggle(offered)
                    check(backup.chosenState(offered) == true && backup.chosenSessions.count == 3, "its tick takes the rest")
                    backup.toggle(offered)
                    check(backup.chosenState(offered) == false && backup.chosenSessions.isEmpty, "and again, none")
                    backup.previewChats(sizes, chosen: Set((shop?.sessions.prefix(3) ?? []).map(\.id)), expanded: Set([shop?.id].compactMap { $0 }))
                    check(!backup.choosable.contains { $0.host != nil }, "a server's project isn't offered: its chats aren't on this Mac")
                    let view = HubView(state: state, newSessions: newSessions, projects: projects, backup: backup, read: { _ in })
                        .environmentObject(model)
                        .environmentObject(settings)
                        .defaultAppStorage(defaults)
                    ProjectsSelfTest.picture(view, size: NSSize(width: 1120, height: 900), to: folder.appendingPathComponent("hub-backup-chosen.png"))
                    backup.scope = .everything
                }
                // Bringing a backup in: what's in it, and how.
                if page == .backup {
                    backup.migration = BackupModel.Migration(
                        file: URL(fileURLWithPath: "/Volumes/Backup/Agent Buddy Backup 2026-12-12.zip"),
                        manifest: BackupManifest(made: Date().addingTimeInterval(-86_400), app: "Agent Buddy 1.0.0", home: "/Users/someone-else", items: backup.items),
                        chosen: Set(backup.items.map(\.id)))
                    ProjectsSelfTest.picture(MigrateSheet(model: backup).environmentObject(model).environmentObject(settings),
                                             size: NSSize(width: 560, height: 560), to: folder.appendingPathComponent("hub-migrate.png"))
                    backup.migration = nil
                }
                // The tokens page whole: what's below the chart too.
                if page == .tokens {
                    let view = HubView(state: state, newSessions: newSessions, projects: projects, backup: backup, read: { _ in })
                        .environmentObject(model)
                        .environmentObject(settings)
                        .defaultAppStorage(defaults)
                    ProjectsSelfTest.picture(view, size: NSSize(width: 1120, height: 1640), to: folder.appendingPathComponent("hub-tokens-whole.png"))
                    // Comparing: the biggest session and the biggest project beside every column.
                    let sessionsOfWeek = JobStatistics.sessions(jobs), projectsList = JobStatistics.projects(jobs)
                    if let session = sessionsOfWeek.first, let project = projectsList.dropFirst().first {
                        let compared = ComparedItem.pick(.project, key: project.id, name: project.name, adding: true,
                                                         in: ComparedItem.pick(.session, key: session.id, name: session.name, adding: false, in: []))
                        let comparing = TokenUsagePage(period: .week, compared: compared)
                            .environmentObject(model)
                            .environmentObject(settings)
                            .background(Theme.page)
                        ProjectsSelfTest.picture(comparing, size: NSSize(width: 900, height: 1500), to: folder.appendingPathComponent("hub-tokens-compare.png"))
                    }
                    // Sessions and projects, opened down to a job: the biggest project, its biggest session, that session's newest job.
                    if let project = JobStatistics.projects(jobs).first, let session = project.sessions.first, let job = session.jobs.first {
                        let open: Set<String> = ["project:\(project.id)", "session:\(session.id)", "job:\(job.id)"]
                        for byProject in [false, true] {
                            let breakdown = TokenBreakdown(jobs: jobs, loading: false, byProject: byProject, open: open)
                                .environmentObject(model)
                                .padding(20)
                                .background(Theme.page)
                            ProjectsSelfTest.picture(breakdown, size: NSSize(width: 820, height: 900),
                                                     to: folder.appendingPathComponent("hub-tokens-\(byProject ? "projects" : "sessions").png"))
                        }
                    }
                }
            }
        }
        print(failures == 0 ? "Hub self-test passed." : "\(failures) hub check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    /// Sessions and projects in a window of its own, off screen: one real click on
    /// its first row, and whether that row's picked within a tenth of a second.
    @MainActor
    private static func clickPicksAtOnce(model: AppModel, jobs: [JobTokens]) -> Bool {
        final class Picked: ObservableObject {
            @Published var list: [ComparedItem] = []
        }
        struct Host: View {
            @ObservedObject var picked: Picked
            let jobs: [JobTokens]
            var body: some View {
                TokenBreakdown(jobs: jobs, loading: false, compared: $picked.list)
                    .frame(width: 760)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        /// Takes the first click, as the window you're working in does (this one's in the background).
        final class FirstClick<Content: View>: NSHostingView<Content> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }
        let picked = Picked()
        // On screen but fully transparent: nothing shows, and it isn't made key.
        let origin = NSScreen.main?.visibleFrame.origin ?? .zero
        let window = NSWindow(contentRect: NSRect(origin: origin, size: NSSize(width: 800, height: 600)), styleMask: [.borderless], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = FirstClick(rootView: Host(picked: picked, jobs: jobs).environmentObject(model))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // The first row's name: below the card's title and its help.
        let point = NSPoint(x: 300, y: 600 - 108)
        // Through the app's event queue, as a real click comes.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        let start = Date()
        while picked.list.isEmpty, Date().timeIntervalSince(start) < 1 {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
        let took = Date().timeIntervalSince(start)
        print("        (picked after \(Int(took * 1000)) ms: \(picked.list.map(\.name)))")
        return !picked.list.isEmpty && took < 0.1
    }

    /// The Backup page's samples: what a Mac's agents might keep.
    static func sampleBackup() -> BackupModel {
        let backup = BackupModel()
        let day: (Double) -> Date = { Date().addingTimeInterval(-$0 * 86_400) }
        backup.preview([
            BackupItem(owner: "claude", kind: .chats, files: 37, bytes: 1_110_000_000, oldest: day(26), newest: day(0)),
            BackupItem(owner: "claude", kind: .memory, files: 72, bytes: 188_000),
            BackupItem(owner: "claude", kind: .settings, files: 41, bytes: 1_600_000),
            BackupItem(owner: "codex", kind: .chats, files: 156, bytes: 118_700_000, oldest: day(80), newest: day(1)),
            BackupItem(owner: "codex", kind: .memory, files: 2, bytes: 45_000),
            BackupItem(owner: "codex", kind: .settings, files: 12, bytes: 330_000),
            BackupItem(owner: "copilot", kind: .chats, files: 2, bytes: 8_400_000, oldest: day(40), newest: day(9)),
            BackupItem(owner: "agentbuddy", kind: .settings, files: 1, bytes: 96_000),
        ])
        return backup
    }

    /// The New Session and Projects pages' samples: folders as the tour's, and
    /// projects from the Projects self-test's (written in `work`).
    static func samples(in work: URL) -> (NewSessionController, ProjectsController) {
        let newSessions = NewSessionController()
        newSessions.model.preview([
            WorkFolder(path: NSHomeDirectory() + "/shop", host: nil, agents: [.claude, .codex], lastUsed: Date().addingTimeInterval(-240)),
            WorkFolder(path: "/home/me/api", host: "build-server", agents: [.codex], lastUsed: Date().addingTimeInterval(-3 * 3600)),
            WorkFolder(path: "/srv/ml", host: "gpu-box", agents: [.claude], lastUsed: Date().addingTimeInterval(-5 * 3600)),
            WorkFolder(path: NSHomeDirectory() + "/notes", host: nil, agents: [.claude], lastUsed: Date().addingTimeInterval(-30 * 3600)),
        ], servers: ["gpu-box", "build-server"])
        let projects = ProjectsController()
        let (sessions, shop) = ProjectsSelfTest.samples(in: work)
        projects.model.preview(sessions: sessions, notes: [
            Projects.id(folder: shop.path, host: nil): ProjectNote(name: "Shop", about: "The storefront: checkout, cart and the login flow.", starred: true),
        ])
        return (newSessions, projects)
    }
}
