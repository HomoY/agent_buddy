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
        let state = HubState()

        print("Agent Buddy's window")
        check(HubPage.allCases.map(\.name) == ["New Session", "Projects", "Token Usage", "Agent Windows", "Settings"],
              "its places: New Session, Projects, Token Usage, Agent Windows, Settings")
        let week = TokenStatistics.summary(model.tokenEntries ?? [], period: .week, now: Date())
        let jobs = model.jobUsage.jobs(.week, now: Date())
        check(week.total.total > 0 && !jobs.isEmpty && Set(jobs.compactMap(\.project)).count > 1,
              "the samples have a week of tokens, and jobs in more than one project")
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
                    let view = HubView(state: state, newSessions: newSessions, projects: projects, read: { _ in })
                        .environmentObject(model)
                        .environmentObject(settings)
                        .defaultAppStorage(defaults)
                    ProjectsSelfTest.picture(view, size: NSSize(width: 1120, height: 760),
                                             to: folder.appendingPathComponent("hub-\(page.rawValue)\(dark ? "-dark" : "").png"), dark: dark)
                }
                // Each tab of Settings, as the window shows it.
                if page == .settings {
                    for tab in SettingsTab.allCases {
                        let view = SettingsPage(tab: tab, inHub: true, suggestedServers: [], done: {})
                            .environmentObject(model)
                            .environmentObject(settings)
                            .defaultAppStorage(defaults)
                            .background(Theme.card)
                        ProjectsSelfTest.picture(view, size: NSSize(width: 900, height: 1100), to: folder.appendingPathComponent("settings-\(tab.rawValue).png"))
                    }
                }
                // The tokens page whole: what's below the chart too.
                if page == .tokens {
                    let view = HubView(state: state, newSessions: newSessions, projects: projects, read: { _ in })
                        .environmentObject(model)
                        .environmentObject(settings)
                        .defaultAppStorage(defaults)
                    ProjectsSelfTest.picture(view, size: NSSize(width: 1120, height: 1640), to: folder.appendingPathComponent("hub-tokens-whole.png"))
                }
            }
        }
        print(failures == 0 ? "Hub self-test passed." : "\(failures) hub check(s) failed.")
        return failures == 0 ? 0 : 1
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
