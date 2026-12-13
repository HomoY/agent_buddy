import AgentBuddyCore
import AppKit
import SwiftUI

/// The places in Agent Buddy's window.
enum HubPage: String, CaseIterable, Identifiable {
    case newSession
    case projects
    case tokens
    case windows
    case backup
    case settings

    var id: String { rawValue }

    var name: String {
        switch self {
        case .newSession: return "New Session"
        case .projects: return "Projects"
        case .tokens: return "Token Usage"
        case .windows: return "Agent Windows"
        case .backup: return "Backup"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .newSession: return "square.and.pencil"
        case .projects: return "square.grid.2x2"
        case .tokens: return "chart.bar.xaxis"
        case .windows: return "clock.arrow.circlepath"
        case .backup: return "externaldrive"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class HubState: ObservableObject {
    @Published var page: HubPage = .projects
}

private struct RoomySettingsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Settings on Agent Buddy's window's page: roomier than in the popover.
    var roomySettings: Bool {
        get { self[RoomySettingsKey.self] }
        set { self[RoomySettingsKey.self] = newValue }
    }
}

/// Agent Buddy's own window, after Typeless's: a sidebar of places, each page
/// on a card beside it. A double click on the floating panel opens it (a
/// single click, the limits and tokens); so does the panel's ⧉.
@MainActor
final class HubController {
    let state = HubState()
    private var window: NSWindow?
    private let model: AppModel
    let newSessions: NewSessionController
    let projects: ProjectsController
    /// Back up and migrate: what the agents keep, counted.
    let backup = BackupModel()
    private var closing: NSObjectProtocol?

    init(model: AppModel, newSessions: NewSessionController, projects: ProjectsController) {
        self.model = model
        self.newSessions = newSessions
        self.projects = projects
        projects.window = { [weak self] in self?.window }
        // Backup chooses chats by project, as the Projects page lists them.
        backup.projects = projects.model
        backup.refreshProjects = { [weak projects] in projects?.refresh() }
    }

    var isShown: Bool { window?.isVisible ?? false }

    /// - Parameter page: shown at once, else the one shown last.
    func show(_ page: HubPage? = nil) {
        if let page {
            state.page = page
        }
        read(state.page)
        if window == nil {
            let view = HubView(state: state, newSessions: newSessions, projects: projects, backup: backup, read: { [weak self] page in self?.read(page) })
                .environmentObject(model)
                .environmentObject(model.settings)
                .displayStyled()
            let host = NSHostingController(rootView: view)
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "Agent Buddy"
            window.backgroundColor = Theme.pageColor
            window.setContentSize(NSSize(width: 1120, height: 760))
            window.minSize = NSSize(width: 820, height: 560)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("AgentBuddyHub")
            if !window.setFrameUsingName("AgentBuddyHub") {
                window.center()
            }
            self.window = window
            // Closed: Agent Buddy goes back to the menu bar alone.
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { Self.inDock(false) }
            }
        }
        // While it's open, Agent Buddy is an app like the others: in the Dock and in ⌘Tab.
        Self.inDock(true)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Again once macOS has made it a Dock app, or the menu bar may stay the app before's.
        DispatchQueue.main.async { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// In the Dock and ⌘Tab (a regular app), or the menu bar alone (an accessory).
    static func inDock(_ shown: Bool) {
        let policy: NSApplication.ActivationPolicy = shown ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    /// What a page shows, read again as it's shown.
    private func read(_ page: HubPage) {
        switch page {
        case .newSession:
            newSessions.refreshFolders()
        case .projects:
            projects.refresh()
        case .tokens:
            model.refreshTokens()
            model.jobUsage.refresh(archive: model.archive)
        case .backup:
            backup.scan()
            backup.readChats()
        case .windows, .settings:
            break
        }
    }
}

struct HubView: View {
    @ObservedObject var state: HubState
    let newSessions: NewSessionController
    let projects: ProjectsController
    let read: (HubPage) -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    /// Watched for the sidebar's count.
    @ObservedObject private var projectList: ProjectsModel
    @ObservedObject private var backup: BackupModel

    /// - Parameter backup: its controller's; none, one of its own (pictures).
    init(state: HubState, newSessions: NewSessionController, projects: ProjectsController, backup: BackupModel? = nil,
         read: @escaping (HubPage) -> Void) {
        self.state = state
        self.newSessions = newSessions
        self.projects = projects
        self.read = read
        projectList = projects.model
        self.backup = backup ?? BackupModel()
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 214)
            Group {
                switch state.page {
                case .newSession:
                    NewSessionPage(model: newSessions.model) { agent, host, folder in newSessions.begin(agent, host, folder) }
                case .projects:
                    ProjectsView(model: projects.model, actions: projects.actions)
                case .tokens:
                    TokenUsagePage()
                case .windows:
                    AgentWindowsPage()
                case .backup:
                    BackupPage(model: backup)
                case .settings:
                    SettingsPage(inHub: true, done: {})
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.large, style: .continuous))
            .card(radius: Theme.large)
            .padding([.top, .trailing, .bottom], 10)
        }
        .background(Theme.page)
        .ignoresSafeArea()
        .frame(minWidth: 820, minHeight: 560)
        .onChange(of: state.page) { page in read(page) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                Image(nsImage: AppSymbol.image(size: 22))
                    .foregroundStyle(Theme.text)
                Text("Agent Buddy")
                    .uiFont(15, weight: .semibold)
                    .foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 10)
            .padding(.top, 46)
            .padding(.bottom, 18)
            ForEach(HubPage.allCases) { page in
                Hovering { hovered in
                    Button {
                        state.page = page
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: page.symbol)
                                .uiFont(13, weight: .medium)
                                .frame(width: 18)
                            Text(page.name)
                                .uiFont(13.5, weight: state.page == page ? .semibold : .regular)
                            Spacer()
                            if let count = count(page) {
                                Text("\(count)")
                                    .uiFont(11.5, digits: true)
                                    .foregroundStyle(Theme.text4)
                            }
                        }
                        .foregroundStyle(state.page == page ? Theme.text : Theme.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: Theme.small, style: .continuous)
                            .fill(state.page == page ? Theme.fillSelected : hovered ? Theme.fillHover : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            HubLimits()
                .padding(.bottom, 10)
        }
        .padding(.horizontal, 10)
    }

    private func count(_ page: HubPage) -> Int? {
        switch page {
        case .projects:
            let shown = projectList.projects.filter { !$0.note.hidden }.count
            return shown > 0 ? shown : nil
        case .windows:
            return model.archive.entries.isEmpty ? nil : model.archive.entries.count
        default:
            return nil
        }
    }
}

/// At the foot of the sidebar: each agent's limits, as the floating panel shows them.
struct HubLimits: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Limits")
                .uiFont(12, weight: .semibold)
                .foregroundStyle(Theme.text)
            ForEach(settings.trackedAgents) { agent in
                // The name, then its numbers under it: Claude's are several.
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Circle().fill(agent.tint).frame(width: 6, height: 6)
                        Text(agent.displayName)
                            .uiFont(11, weight: .medium)
                            .foregroundStyle(Theme.text2)
                    }
                    Text(values(agent))
                        .uiFont(11.5, weight: .semibold, digits: true)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 12)
                }
            }
            if let last = model.lastRefresh {
                Text("Updated \(Format.ago(last, now: model.now))")
                    .uiFont(10.5)
                    .foregroundStyle(Theme.text3)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// "wk 38% · Fable 22%", or "–" before a reading.
    private func values(_ agent: Agent) -> String {
        guard let reading = model.readings[agent] else { return "\u{2013}" }
        return reading.menuValues(at: model.now).map { value in
            [value.tag, value.text].compactMap { $0 }.joined(separator: " ")
        }.joined(separator: " \u{00B7} ")
    }
}

/// The New Session page: the New Session window's chooser, on a page of its own.
struct NewSessionPage: View {
    @ObservedObject var model: NewSessionModel
    let start: (Agent, String?, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubHeader(title: "New Session",
                      detail: "A Claude Code or Codex session in a folder you've worked in, here or on a server: its agent window opens, and your first prompt begins it.")
            NewSessionView(model: model, start: start, cancel: nil)
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 12)
        }
    }
}

/// A page's title and what it's for, as Typeless heads its pages.
struct HubHeader<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 10) {
                Text(title)
                    .uiFont(24, weight: .bold)
                    .foregroundStyle(Theme.text)
                Spacer()
                trailing
            }
            Text(detail)
                .uiFont(12)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 8)
    }
}

extension HubHeader where Trailing == EmptyView {
    init(title: String, detail: String) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// Every agent window Agent Buddy has seen finish a job, by day, for 90 days:
/// the popover's list, roomier, with a search.
struct AgentWindowsPage: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""

    var body: some View {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        let days = model.archive.byDay(now: model.now).compactMap { day -> (day: Date, entries: [SessionArchive.Entry])? in
            let entries = words.isEmpty ? day.entries : day.entries.filter {
                [$0.title ?? "", $0.project ?? "", $0.agent.clientName, $0.source ?? ""].contains { $0.lowercased().contains(words) }
            }
            return entries.isEmpty ? nil : (day.day, entries)
        }
        VStack(alignment: .leading, spacing: 0) {
            HubHeader(title: "Agent Windows",
                      detail: "Each agent window with finished jobs stays here for 90 days, even when you clear the list. Click one for its prompts; \u{2197} goes to where it runs.") {
                SearchPill(text: $query, prompt: "Search windows")
                    .frame(width: 240)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if days.isEmpty {
                        Text(words.isEmpty ? "None yet: a window appears when one of its jobs finishes." : "No window matches \u{201C}\(query)\u{201D}.")
                            .uiFont(12.5)
                            .foregroundStyle(Theme.text3)
                            .padding(.top, 30)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(days, id: \.day) { day in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(HistoryPage.title(of: day.day, now: model.now))
                                .uiFont(12, weight: .semibold)
                                .foregroundStyle(Theme.text3)
                                .padding(.leading, 4)
                            VStack(spacing: 2) {
                                ForEach(day.entries) { entry in
                                    ArchiveRow(entry: entry, now: model.now, open: { model.showWindow(entry.key) },
                                               jump: { model.jumpToWindow(entry.key) })
                                }
                            }
                            .padding(8)
                            .card(radius: 14)
                        }
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
                .background(OverlayScroller())
            }
        }
    }
}

/// Agent Buddy › Settings… (⌘,): that page of Agent Buddy's window.
final class HubCommands: NSObject {
    static let shared = HubCommands()
    var open: (HubPage) -> Void = { _ in }

    @objc func showSettings(_ sender: Any?) {
        open(.settings)
    }
}

/// One click or two, on the floating panel: one waits a moment for a second,
/// which makes it a double instead. A second click later than that (the Mac's
/// double-click time is longer) still makes a double: the single's done is undone.
@MainActor
final class ClickSorter {
    var single: () -> Void = {}
    var double: () -> Void = {}
    /// Undoes the single (closes the details it opened).
    var undoSingle: () -> Void = {}
    let wait: TimeInterval
    private var pending: DispatchWorkItem?
    private var singleDone = false

    init(wait: TimeInterval = min(NSEvent.doubleClickInterval, 0.28)) {
        self.wait = wait
    }

    func click(count: Int) {
        pending?.cancel()
        pending = nil
        if count >= 2 {
            if singleDone {
                undoSingle()
            }
            singleDone = false
            double()
            return
        }
        singleDone = false
        let work = DispatchWorkItem { [weak self] in
            self?.singleDone = true
            self?.single()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }
}
