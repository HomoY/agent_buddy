import AgentBuddyCore
import AppKit
import SwiftUI

/// The folders a new session can begin in, newest first: on this Mac from the
/// agents' logs, on servers from the agent windows Agent Buddy keeps.
@MainActor
final class NewSessionModel: ObservableObject {
    @Published var agent: Agent = .claude
    @Published var selected: WorkFolder.ID?
    @Published var filter = ""
    @Published private(set) var folders: [WorkFolder] = []
    @Published private(set) var reading = false
    /// The servers to name a folder on: Settings' and the agent windows'.
    @Published private(set) var servers: [String] = []

    private var local: [WorkFolder] = []
    private var kept: [WorkFolder] = []
    /// Agent windows on servers whose folder Agent Buddy hasn't learned: read, a few, once.
    private var asked: Set<String> = []

    var shown: [WorkFolder] {
        let words = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return folders }
        return folders.filter { ($0.path + " " + ($0.host ?? "")).lowercased().contains(words) }
    }

    var chosen: WorkFolder? {
        folders.first { $0.id == selected }
    }

    /// Reads them again: the kept windows' at once, this Mac's logs and the servers' unknown folders after.
    func refresh(archive: SessionArchive, servers settings: [String], learn: @escaping (String, SessionHistory) -> Void) {
        kept = WorkFolders.kept(archive)
        servers = Array(Set(settings + archive.entries.compactMap(\.source))).sorted()
        merge()
        guard !reading else { return }
        reading = true
        let since = Date().addingTimeInterval(-90 * 86_400)
        let unknown = archive.entries
            .filter { $0.source != nil && $0.folder == nil && ($0.agent == .claude || $0.agent == .codex) && !asked.contains($0.key) }
            .prefix(8)
            .map { (key: $0.key, agent: $0.agent, host: $0.source ?? "", path: $0.transcriptPath, session: $0.sessionID) }
        asked.formUnion(unknown.map(\.key))
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = WorkFolders.local(since: since)
            await self?.gotLocal(found)
            for window in unknown {
                if case .success(let history) = RemoteHistory.fetch(
                    host: window.host, agent: window.agent, path: window.path, sessionID: window.session, timeout: 20) {
                    await MainActor.run { learn(window.key, history) }
                    if let folder = history.cwd {
                        await self?.gotKept(WorkFolder(path: folder, host: window.host, agents: [window.agent], lastUsed: history.turns.last?.askedAt ?? .distantPast))
                    }
                }
            }
            await self?.doneReading()
        }
    }

    private func gotLocal(_ found: [WorkFolder]) {
        local = found
        merge()
    }

    private func gotKept(_ folder: WorkFolder) {
        kept.append(folder)
        merge()
    }

    private func doneReading() {
        reading = false
    }

    private func merge() {
        folders = WorkFolders.merged(local + kept)
        if selected == nil || !folders.contains(where: { $0.id == selected }) {
            selected = folders.first?.id
        }
    }

    /// For pictures: these folders, nothing read.
    func preview(_ folders: [WorkFolder], servers: [String]) {
        kept = folders
        local = []
        self.servers = servers
        reading = false
        merge()
    }

    /// A folder to offer and preselect (an agent window's), listed or not.
    func include(_ folder: WorkFolder) {
        kept.append(folder)
        merge()
        selected = folder.id
    }
}

/// The New Session window: a folder you've worked in (or another), and the
/// agent; Start opens an agent window there, which the first prompt begins.
@MainActor
final class NewSessionController {
    private var window: NSWindow?
    let model = NewSessionModel()
    /// Opens the new session's agent window.
    var start: ((Agent, String?, String) -> Void)?
    /// The archive and the servers, as they are now, and how a window's log is learned.
    var sources: (() -> (SessionArchive, [String])?)?
    var learn: ((String, SessionHistory) -> Void)?

    /// - Parameters:
    ///   - agent: preselected, else the one chosen last.
    ///   - folder: preselected (a window's), else the newest.
    func show(agent: Agent? = nil, folder: String? = nil, host: String? = nil) {
        refreshFolders()
        if let agent {
            model.agent = agent
        } else if let last = UserDefaults.standard.string(forKey: Self.agentKey).flatMap(Agent.init(rawValue:)) {
            model.agent = last
        }
        if let folder {
            model.include(WorkFolder(path: folder, host: host, agents: agent.map { [$0] } ?? [], lastUsed: Date()))
        }
        if window == nil {
            let host = NSHostingController(rootView: NewSessionView(model: model, start: { [weak self] agent, host, folder in
                self?.begin(agent, host, folder)
            }, cancel: { [weak self] in
                self?.window?.close()
            }).displayStyled())
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .resizable]
            // On the page, its title bar too, as Typeless's windows are.
            window.titlebarAppearsTransparent = true
            window.backgroundColor = Theme.pageColor
            window.title = "New Session"
            window.setContentSize(NSSize(width: 520, height: 460))
            window.minSize = NSSize(width: 420, height: 320)
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static let agentKey = "newSession.agent"

    /// The folders, read again (the kept windows' at once, this Mac's logs after).
    func refreshFolders() {
        if let (archive, servers) = sources?() ?? nil {
            model.refresh(archive: archive, servers: servers, learn: { [weak self] key, history in self?.learn?(key, history) })
        }
    }

    /// Opens the new session's agent window (from this window, or Agent Buddy's).
    func begin(_ agent: Agent, _ host: String?, _ folder: String) {
        UserDefaults.standard.set(agent.rawValue, forKey: Self.agentKey)
        window?.close()
        start?(agent, host, folder)
    }
}

struct NewSessionView: View {
    @ObservedObject var model: NewSessionModel
    let start: (Agent, String?, String) -> Void
    /// Nil on Agent Buddy's window's page: nothing to cancel.
    let cancel: (() -> Void)?
    @State private var elsewhere = false
    @State private var server = ""
    @State private var serverPath = ""
    @State private var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PillPicker(choices: [(Agent.claude, Agent.claude.clientName), (Agent.codex, Agent.codex.clientName)],
                           selection: $model.agent)
                    .fixedSize()
                Spacer()
                if model.reading {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                }
                SearchPill(text: $model.filter, prompt: "Filter")
                    .frame(maxWidth: 190)
            }
            Text("Where it begins: a folder you've worked in")
                .uiFont(11.5)
                .foregroundStyle(Theme.text3)
            list
                .scrollContentBackground(.hidden)
                .padding(4)
                .card()
            if elsewhere {
                serverRow
            }
            HStack {
                Button("Choose Folder\u{2026}", action: chooseFolder)
                    .buttonStyle(QuietButton())
                    .help("A folder on this Mac")
                Button(elsewhere ? "Hide Server Folder" : "Folder on a Server\u{2026}") { elsewhere.toggle() }
                    .buttonStyle(QuietButton(on: elsewhere))
                    .help("A folder on one of your servers, by its path")
                Spacer()
                if let cancel {
                    Button("Cancel", action: cancel)
                        .buttonStyle(QuietButton())
                        .keyboardShortcut(.cancelAction)
                }
                Button("Start") {
                    if let folder = model.chosen {
                        start(model.agent, folder.host, folder.path)
                    }
                }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
                .disabled(model.chosen == nil)
                .help("Open an agent window there; your first prompt begins the session")
            }
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 320)
        // Its own window's page; on Agent Buddy's window's, that window's.
        .background(cancel == nil ? Color.clear : Theme.page)
        .onAppear { now = Date() }
    }

    private var list: some View {
        List(selection: $model.selected) {
            ForEach(model.shown) { folder in
                row(folder)
                    .tag(folder.id)
            }
        }
        .contextMenu(forSelectionType: WorkFolder.ID.self) { _ in
            EmptyView()
        } primaryAction: { ids in
            if let id = ids.first, let folder = model.folders.first(where: { $0.id == id }) {
                start(model.agent, folder.host, folder.path)
            }
        }
        .overlay {
            if model.shown.isEmpty {
                Text(model.reading ? "Looking for the folders you've worked in\u{2026}"
                     : model.filter.isEmpty ? "No folders yet: choose one below." : "None match.")
                    .uiFont(12)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ folder: WorkFolder) -> some View {
        HStack(spacing: 8) {
            Image(systemName: folder.host == nil ? "laptopcomputer" : "server.rack")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(folder.name)
                        .uiFont(13, weight: .bold)
                    if let host = folder.host {
                        Text("on \(host)")
                            .uiFont(10.5)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(Self.shortPath(folder))
                    .uiFont(10.5, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Format.ago(folder.lastUsed, now: now))
                    .uiFont(10.5)
                    .foregroundStyle(.secondary)
                Text(folder.agents.map(\.clientName).joined(separator: ", "))
                    .uiFont(10)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .help(folder.path + (folder.host.map { " on \($0)" } ?? ""))
    }

    private var serverRow: some View {
        HStack(spacing: 6) {
            Picker("Server", selection: $server) {
                ForEach(model.servers, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(maxWidth: 170)
            TextField("/home/me/project", text: $serverPath)
                .textFieldStyle(.roundedBorder)
                .uiFont(11.5, design: .monospaced)
                .onSubmit(startOnServer)
            Button("Start There", action: startOnServer)
                .disabled(server.isEmpty || !serverPath.hasPrefix("/"))
        }
        .onAppear {
            if server.isEmpty {
                server = model.chosen?.host ?? model.servers.first ?? ""
            }
        }
    }

    private func startOnServer() {
        let path = serverPath.trimmingCharacters(in: .whitespaces)
        guard !server.isEmpty, path.hasPrefix("/") else { return }
        start(model.agent, server, path)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Start Here"
        panel.message = "The folder the new \(model.agent.clientName) session begins in"
        if let local = model.chosen, local.host == nil {
            panel.directoryURL = URL(fileURLWithPath: local.path)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(model.agent, nil, url.path)
    }

    /// "~/Documents/app" on this Mac; a server's path as it is.
    static func shortPath(_ folder: WorkFolder) -> String {
        let home = NSHomeDirectory()
        if folder.host == nil, folder.path == home || folder.path.hasPrefix(home + "/") {
            return "~" + folder.path.dropFirst(home.count)
        }
        return folder.path
    }
}

/// ⌘N, a new session in the agent window in front's folder; ⇧⌘N, the New
/// Session window. Agent Buddy shows no menu bar: the keys go through the main menu.
@MainActor
final class NewSessionCommands: NSObject {
    static let shared = NewSessionCommands()
    var here: () -> Void = {}
    var elsewhere: () -> Void = {}
    var branch: () -> Void = {}

    @objc func newHere(_ sender: Any?) {
        here()
    }

    @objc func branchSession(_ sender: Any?) {
        branch()
    }

    @objc func newElsewhere(_ sender: Any?) {
        elsewhere()
    }
}

/// In an agent window's title bar: a new session in its folder, with either
/// agent, or in another folder.
struct NewSessionButton: View {
    @ObservedObject var details: SessionDetails
    /// In this folder, at once.
    let here: (Agent, String?, String) -> Void
    /// The New Session window, this window's folder preselected.
    let elsewhere: () -> Void
    /// A branch of this window's session.
    var branch: () -> Void = {}

    var body: some View {
        Menu {
            if details.canBranch {
                Button("Branch This Session", action: branch)
                    .help("A new session with this one's history so far: what you send there doesn't touch this one")
                Divider()
            }
            if let folder = details.folder {
                Section("In \(URL(fileURLWithPath: folder).lastPathComponent)\(details.host.map { " on \($0)" } ?? "")") {
                    Button("New \(Agent.claude.clientName) Session") { here(.claude, details.host, folder) }
                    Button("New \(Agent.codex.clientName) Session") { here(.codex, details.host, folder) }
                }
            }
            Button("New Session in Another Folder\u{2026}", action: elsewhere)
        } label: {
            Image(systemName: "square.and.pencil")
                .uiFont(11.5, weight: .medium)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 30, height: 28)
        .help("A branch of this session (\u{2325}\u{2318}N), or a new session: in this window's folder (\u{2318}N), or another (\u{21E7}\u{2318}N)")
    }
}
