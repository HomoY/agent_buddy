import AgentBuddyCore
import AppKit
import SwiftUI

/// The Projects window's: every folder Claude Code and Codex work in, as
/// Claude's projects are, with what you've said of each (kept here). The
/// sessions are read in the background, each log once until it changes.
@MainActor
final class ProjectsModel: ObservableObject {
    enum Sort: Hashable { case activity, name }
    enum Show: Hashable { case all, starred }

    @Published private(set) var projects: [Project] = []
    @Published private(set) var reading = false
    @Published var query = ""
    @Published var sort: Sort = .activity
    @Published var show: Show = .all
    @Published var hiddenShown = false
    /// The project open, else the list.
    @Published var open: String?
    /// Moved on each minute, for "3h ago".
    @Published private(set) var now = Date()

    private var notes: [String: ProjectNote]
    private var local: [ProjectSession]
    private var archive = SessionArchive()
    private let defaults: UserDefaults
    private let cache: URL?
    private var clock: Timer?

    static let notesKey = "projects.notes"

    /// - Parameter cache: where the sessions read are kept between launches (nil: nowhere, as for pictures).
    init(defaults: UserDefaults = .standard, cache: URL? = ProjectsModel.standardCache) {
        self.defaults = defaults
        self.cache = cache
        notes = (defaults.data(forKey: Self.notesKey)).flatMap { try? JSONDecoder().decode([String: ProjectNote].self, from: $0) } ?? [:]
        local = cache.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([ProjectSession].self, from: $0) } ?? []
        merge()
    }

    nonisolated static var standardCache: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.homoy.agentbuddy")
            .appendingPathComponent("project-sessions.json")
    }

    /// Those to list: as searched, starred or all, hidden or not, sorted.
    var shown: [Project] {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        let listed = projects.filter { project in
            (hiddenShown || !project.note.hidden)
                && (show == .all || project.note.starred)
                && (words.isEmpty || [project.name, project.folder, project.note.about ?? "", project.host ?? ""]
                    .contains { $0.lowercased().contains(words) })
        }
        switch sort {
        case .activity:
            return listed
        case .name:
            return listed.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    var hiddenCount: Int { projects.filter(\.note.hidden).count }

    func project(_ id: String?) -> Project? {
        projects.first { $0.id == id }
    }

    /// Reads again: the windows kept at once, this Mac's logs after (those changed since last time).
    func refresh(archive: SessionArchive) {
        self.archive = archive
        merge()
        startClock()
        guard !reading else { return }
        reading = true
        let known = Dictionary(local.compactMap { session in session.path.map { ($0, session) } }, uniquingKeysWith: { first, _ in first })
        let cache = self.cache
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = Projects.local(known: known)
            if let cache, let data = try? JSONEncoder().encode(found) {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cache, options: .atomic)
            }
            await self?.read(found)
        }
    }

    private func read(_ found: [ProjectSession]) {
        local = found
        reading = false
        merge()
    }

    private func merge() {
        projects = Projects.gather(local: local, archive: archive, notes: notes)
    }

    private func startClock() {
        now = Date()
        guard clock == nil else { return }
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
    }

    /// What you've said of a project, changed and kept.
    func change(_ id: String, _ edit: (inout ProjectNote) -> Void) {
        var note = notes[id] ?? ProjectNote()
        edit(&note)
        notes[id] = note.isEmpty ? nil : note
        if let data = try? JSONEncoder().encode(notes) {
            defaults.set(data, forKey: Self.notesKey)
        }
        merge()
    }

    /// A folder chosen as a project: listed, and opened.
    func add(folder: String, host: String? = nil) {
        let id = Projects.id(folder: folder, host: host)
        if project(id) == nil {
            change(id) { $0.added = Date() }
        }
        open = id
    }

    /// For pictures and self-tests: these sessions and notes, nothing read.
    func preview(sessions: [ProjectSession], notes: [String: ProjectNote], now: Date = Date()) {
        local = sessions
        self.notes = notes
        self.now = now
        merge()
    }
}

/// What the Projects window does elsewhere.
struct ProjectActions {
    /// Opens a session's agent window.
    var openSession: (ProjectSession) -> Void = { _ in }
    /// A new session in the folder (on the server, if any), begun with the prompt.
    var start: (Agent, String?, String, String) -> Void = { _, _, _, _ in }
    /// Asks for a folder to add as a project.
    var chooseFolder: () -> Void = {}
    /// The servers Agent Buddy reaches, to add a folder on one.
    var servers: () -> [String] = { [] }
}

/// Projects, after Claude's: its projects as cards; one opened, its sessions, a
/// box to start one, its instructions and Claude Code's memory of it. A page of
/// Agent Buddy's window.
@MainActor
final class ProjectsController {
    let model = ProjectsModel()
    /// The windows kept, as they are now.
    var sources: (() -> SessionArchive?)?
    var openSession: ((ProjectSession) -> Void)?
    var start: ((Agent, String?, String, String) -> Void)?
    /// The window it's in, for its sheets.
    var window: () -> NSWindow? = { nil }

    private(set) lazy var actions = ProjectActions(
        openSession: { [weak self] session in self?.openSession?(session) },
        start: { [weak self] agent, host, folder, prompt in self?.start?(agent, host, folder, prompt) },
        chooseFolder: { [weak self] in self?.chooseFolder() },
        servers: { [weak self] in self?.servers?() ?? [] })
    /// The servers in Settings › Servers.
    var servers: (() -> [String])?

    /// Reads the sessions again (those changed since).
    func refresh() {
        model.refresh(archive: sources?() ?? SessionArchive())
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Add Project"
        panel.message = "A folder for agents to work in: its sessions, instructions and memory show here."
        guard let window = window() else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.model.add(folder: url.path)
            }
        }
    }
}

/// File › Projects (⇧⌘P).
final class ProjectCommands: NSObject {
    static let shared = ProjectCommands()
    var open: () -> Void = {}

    @objc func showProjects(_ sender: Any?) {
        open()
    }
}

struct ProjectsView: View {
    @ObservedObject var model: ProjectsModel
    let actions: ProjectActions

    var body: some View {
        Group {
            if let project = model.project(model.open) {
                ProjectPage(model: model, project: project, actions: actions)
                    .id(project.id)
            } else {
                ProjectsHome(model: model, actions: actions)
            }
        }
        .frame(minWidth: 500, minHeight: 400)
    }

    /// The folder shown as ~ (the tour's pictures: their scratch folder).
    @MainActor static var home = FileManager.default.homeDirectoryForCurrentUser.path

    /// "~/Documents/shop", or "gpu-box: ~/shop".
    @MainActor static func place(_ project: Project) -> String {
        return project.host.map { "\($0): \(project.folder)" } ?? shortened(project.folder)
    }

    @MainActor static func shortened(_ path: String) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

// MARK: - The list

struct ProjectsHome: View {
    @ObservedObject var model: ProjectsModel
    let actions: ProjectActions
    @State private var editing: Project?

    /// A folder on this server being added.
    @State private var addingOn: String?

    var body: some View {
        let shown = model.shown
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text("Projects")
                    .uiFont(24, weight: .bold)
                    .foregroundStyle(Theme.text)
                if model.reading {
                    ProgressView().controlSize(.small)
                        .help("Reading your sessions")
                }
                Spacer()
                let servers = actions.servers()
                if servers.isEmpty {
                    Button {
                        actions.chooseFolder()
                    } label: {
                        Label("New Project", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButton())
                    .help("Add a folder as a project, to start sessions in")
                } else {
                    // Here, or on one of your servers: a menu where you clicked.
                    Button {
                        PointerMenu.show([("Folder on This Mac\u{2026}", { actions.chooseFolder() }), nil]
                            + servers.map { host in ("Folder on \(host)\u{2026}", { addingOn = host }) })
                    } label: {
                        Label("New Project", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButton())
                    .help("Add a folder as a project, on this Mac or a server, to start sessions in")
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            Text("Every folder Claude Code and Codex have worked in, here and on your servers. Open one for its sessions, its instructions and Claude Code's memory of it.")
                .sheet(item: Binding(get: { addingOn.map(ServerChoice.init) }, set: { addingOn = $0?.host })) { choice in
                    ServerFolderSheet(host: choice.host, known: model.projects.filter { $0.host == choice.host }.map(\.folder)) { folder in
                        model.add(folder: folder, host: choice.host)
                    }
                }
                .uiFont(12)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)
                .padding(.top, 4)
            HStack(spacing: 10) {
                SearchPill(text: $model.query, prompt: "Search projects")
                    .frame(maxWidth: 300)
                PillPicker(choices: [(ProjectsModel.Show.all, "All"), (.starred, "Starred")], selection: $model.show)
                Spacer(minLength: 8)
                Text("Sort by")
                    .uiFont(11.5)
                    .foregroundStyle(Theme.text3)
                PillPicker(choices: [(ProjectsModel.Sort.activity, "Activity"), (.name, "Name")], selection: $model.sort)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if shown.isEmpty {
                        empty
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                            ForEach(shown) { project in
                                ProjectCard(project: project, now: model.now, open: { model.open = project.id },
                                            star: { model.change(project.id) { $0.starred.toggle() } },
                                            edit: { editing = project },
                                            hide: { model.change(project.id) { $0.hidden.toggle() } })
                            }
                        }
                    }
                    if model.hiddenCount > 0 {
                        Button(model.hiddenShown ? "Leave out the hidden" : "Show \(model.hiddenCount) hidden") {
                            model.hiddenShown.toggle()
                        }
                        .buttonStyle(QuietButton(small: true))
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
                .background(OverlayScroller())
            }
        }
        .sheet(item: $editing) { project in
            ProjectDetailsSheet(project: project) { name, about in
                model.change(project.id) { note in
                    note.name = name
                    note.about = about
                }
            }
        }
    }

    @ViewBuilder
    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "folder")
                .uiFont(26)
                .foregroundStyle(Theme.text4)
            Text(model.reading && model.projects.isEmpty ? "Reading your sessions\u{2026}"
                 : model.show == .starred ? "No starred projects yet: a project's \u{2606} stars it."
                 : model.query.isEmpty ? "No projects yet: they appear as Claude Code and Codex work in folders, or add one."
                 : "No project matches \u{201C}\(model.query)\u{201D}.")
                .uiFont(12.5)
                .foregroundStyle(Theme.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

/// A project in the list: its name and description, its agents, its sessions
/// and when it was last used; ☆ stars it.
struct ProjectCard: View {
    let project: Project
    let now: Date
    let open: () -> Void
    let star: () -> Void
    let edit: () -> Void
    let hide: () -> Void

    var body: some View {
        Hovering { hovered in
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(project.name)
                        .uiFont(15, weight: .bold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    StarButton(starred: project.note.starred, action: star)
                        .opacity(project.note.starred || hovered ? 1 : 0)
                }
                Text(project.note.about ?? ProjectsView.place(project))
                    .uiFont(12)
                    .foregroundStyle(Theme.text3)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                HStack(spacing: 6) {
                    HStack(spacing: -4) {
                        ForEach(project.agents.prefix(3), id: \.self) { agent in
                            AgentMark(agent: agent, size: 17)
                                .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
                        }
                    }
                    Text(summary)
                        .uiFont(11, digits: true)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    if let host = project.host {
                        Label(host, systemImage: "server.rack")
                            .uiFont(10.5, weight: .medium)
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.fill))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(hovered ? Theme.borderStrong : Theme.border, lineWidth: 1))
            .shadow(color: Color.black.opacity(hovered ? 0.07 : 0), radius: 8, y: 4)
            .opacity(project.note.hidden ? 0.55 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onTapGesture(perform: open)
            .contextMenu {
                Button("Open", action: open)
                Button(project.note.starred ? "Unstar" : "Star", action: star)
                Button("Edit Name and Description\u{2026}", action: edit)
                if project.host == nil {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.folder)]) }
                }
                Divider()
                Button(project.note.hidden ? "Show in the List" : "Hide from the List", action: hide)
            }
            .help(ProjectsView.place(project))
        }
    }

    private var summary: String {
        let count = project.sessions.count
        let sessions = count == 0 ? "No sessions yet" : count == 1 ? "1 session" : "\(count) sessions"
        guard project.lastUsed > .distantPast else { return sessions }
        return "\(sessions) \u{00B7} \(Format.ago(project.lastUsed, now: now))"
    }
}

struct StarButton: View {
    let starred: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: starred ? "star.fill" : "star")
                .uiFont(12.5, weight: .medium)
                .foregroundStyle(starred ? Theme.warning : Theme.text3)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(starred ? "Unstar" : "Star: starred projects are a click away (All \u{203A} Starred)")
    }
}

// MARK: - A project

struct ProjectPage: View {
    @ObservedObject var model: ProjectsModel
    let project: Project
    let actions: ProjectActions
    @State private var prompt = ""
    @State private var agent: Agent = .claude
    @State private var sessionQuery = ""
    @State private var allSessions = false
    @State private var instructions: [Projects.File] = []
    @State private var memory: [Projects.File] = []
    @State private var editingFile: Projects.File?
    @State private var editingDetails = false
    @State private var forgetting: Projects.File?
    /// On a server: reading its files there, or why they couldn't be.
    @State private var reading = false
    @State private var readProblem: String?

    private static let firstSessions = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    model.open = nil
                } label: {
                    Label("All projects", systemImage: "arrow.left")
                }
                .buttonStyle(QuietButton(small: true))
                .keyboardShortcut("[", modifiers: .command)
                .help("Back to every project (\u{2318}[)")
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    // Side by side where there's room, else one above the other.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) {
                            main
                                .frame(minWidth: 380, maxWidth: .infinity)
                            side
                                .frame(width: 290)
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            main
                            side
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .background(OverlayScroller())
            }
        }
        .onAppear {
            agent = project.agents.first { $0 == .claude || $0 == .codex } ?? .claude
            readFiles()
        }
        .sheet(item: $editingFile) { file in
            ProjectFileEditor(file: file, done: { readFiles() })
        }
        .sheet(isPresented: $editingDetails) {
            ProjectDetailsSheet(project: project) { name, about in
                model.change(project.id) { note in
                    note.name = name
                    note.about = about
                }
            }
        }
        .alert("Forget \(forgetting?.name ?? "this memory")?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button(forgetting?.host == nil ? "Move to Trash" : "Forget", role: .destructive) {
                if let file = forgetting {
                    forget(file)
                }
                forgetting = nil
            }
            Button("Cancel", role: .cancel) { forgetting = nil }
        } message: {
            Text(forgetting?.host.map { "Claude Code won't read it back in this folder's sessions. On \($0), it moves to memory-forgotten beside it, so you can put it back." }
                 ?? "Claude Code won't read it back in this folder's sessions. It goes to the Trash, so you can put it back.")
        }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(project.name)
                    .uiFont(24, weight: .bold)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .textSelection(.enabled)
                StarButton(starred: project.note.starred) { model.change(project.id) { $0.starred.toggle() } }
                Spacer()
                Menu {
                    Button("Edit Name and Description\u{2026}") { editingDetails = true }
                    if project.host == nil {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.folder)]) }
                    }
                    Divider()
                    Button(project.note.hidden ? "Show in the List" : "Hide from the List") {
                        model.change(project.id) { $0.hidden.toggle() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Theme.text3)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(Theme.text3)
                .fixedSize()
                .help("More")
            }
            if let about = project.note.about {
                Text(about)
                    .uiFont(13)
                    .foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                Button("Add a description") { editingDetails = true }
                    .buttonStyle(.plain)
                    .uiFont(12.5)
                    .foregroundStyle(Theme.accent)
            }
            Label(ProjectsView.place(project), systemImage: project.host == nil ? "folder" : "server.rack")
                .uiFont(11, design: .monospaced)
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 18) {
            composer
            sessions
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 14) {
            filesCard(
                "Instructions",
                note: "What every session here is told: Claude Code reads CLAUDE.md, Codex AGENTS.md.",
                files: instructions, empty: nil, forget: false)
            filesCard(
                "Memory",
                note: "What Claude Code has learned here and keeps between sessions.",
                files: memory, empty: "Claude Code hasn't kept any memory here yet.", forget: true)
        }
    }

    /// Claude's "How can I help you today?": a new session in this folder, begun with what's typed.
    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Start a session in \(project.name)\u{2026}", text: $prompt, axis: .vertical)
                .textFieldStyle(.plain)
                .uiFont(13.5)
                .lineLimit(2...8)
                .onSubmit(send)
            HStack(spacing: 8) {
                PillPicker(choices: [(Agent.claude, Agent.claude.clientName), (.codex, Agent.codex.clientName)], selection: $agent)
                if let host = project.host {
                    Text("on \(host)")
                        .uiFont(11)
                        .foregroundStyle(Theme.text3)
                }
                Spacer()
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .uiFont(13, weight: .bold)
                        .foregroundStyle(Theme.onAction)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Theme.action))
                        .opacity(typed.isEmpty ? 0.3 : 1)
                }
                .buttonStyle(.plain)
                .disabled(typed.isEmpty)
                .help("Start the session: its agent window opens, and this is its first prompt (Return)")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .floatingShadow()
    }

    private var typed: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func send() {
        guard !typed.isEmpty else { return }
        actions.start(agent, project.host, project.folder, typed)
        prompt = ""
    }

    private var sessions: some View {
        let words = sessionQuery.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = words.isEmpty ? project.sessions : project.sessions.filter {
            [$0.title ?? "", $0.firstPrompt ?? ""].contains { $0.lowercased().contains(words) }
        }
        let listed = allSessions || !words.isEmpty ? matching : Array(matching.prefix(Self.firstSessions))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Sessions")
                    .uiFont(13, weight: .bold)
                    .foregroundStyle(Theme.text)
                Text("\(project.sessions.count)")
                    .uiFont(11.5, digits: true)
                    .foregroundStyle(Theme.text3)
                Spacer()
                if project.sessions.count > 6 {
                    SearchPill(text: $sessionQuery, prompt: "Search sessions")
                        .frame(maxWidth: 220)
                }
            }
            if project.sessions.isEmpty {
                Text("No sessions here yet: start one above.")
                    .uiFont(12)
                    .foregroundStyle(Theme.text3)
                    .padding(.vertical, 6)
            } else if listed.isEmpty {
                Text("No session matches \u{201C}\(sessionQuery)\u{201D}.")
                    .uiFont(12)
                    .foregroundStyle(Theme.text3)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 2) {
                    ForEach(listed) { session in
                        ProjectSessionRow(session: session, now: model.now) { actions.openSession(session) }
                    }
                }
                if listed.count < matching.count {
                    Button("Show all \(matching.count)") { allSessions = true }
                        .buttonStyle(QuietButton(small: true))
                }
            }
        }
        .padding(14)
        .card(radius: 16)
    }

    private func filesCard(_ title: String, note: String, files: [Projects.File], empty: String?, forget: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .uiFont(13, weight: .bold)
                .foregroundStyle(Theme.text)
            Text(note)
                .uiFont(11)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            if let host = project.host, let readProblem {
                VStack(alignment: .leading, spacing: 6) {
                    Text(readProblem)
                        .uiFont(11.5)
                        .foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { readFiles() }
                        .buttonStyle(QuietButton(small: true))
                        .help("Read them on \(host) again")
                }
                .padding(.vertical, 4)
            } else if let host = project.host, reading, files.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Reading them on \(host)\u{2026}")
                        .uiFont(11.5)
                        .foregroundStyle(Theme.text3)
                }
                .padding(.vertical, 4)
            } else if files.isEmpty, let empty {
                Text(empty)
                    .uiFont(11.5)
                    .foregroundStyle(Theme.text3)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 2) {
                    ForEach(files) { file in
                        ProjectFileRow(file: file, now: model.now) { editingFile = file }
                            .contextMenu {
                                Button(file.exists ? "Edit" : "Make It") { editingFile = file }
                                if file.exists, file.host == nil {
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) }
                                }
                                if forget, file.exists {
                                    Divider()
                                    Button("Forget\u{2026}") { forgetting = file }
                                }
                            }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 16)
    }

    private func readFiles() {
        guard let host = project.host else {
            instructions = Projects.instructions(in: project.folder)
            memory = Projects.memory(of: project.folder, sessions: project.sessions)
            return
        }
        // On a server: over SSH, its Claude Code memory beside a log of its there, if one's known.
        reading = true
        readProblem = nil
        let folder = project.folder
        let log = project.sessions.first { $0.agent == .claude && $0.host == host }?.path
        Task.detached(priority: .userInitiated) {
            let result = RemoteProjectFiles.list(host: host, folder: folder, claudeLog: log)
            await MainActor.run {
                reading = false
                switch result {
                case .success(let files):
                    instructions = files.instructions
                    memory = files.memory
                case .failure(let problem):
                    readProblem = problem.message
                }
            }
        }
    }

    private func forget(_ file: Projects.File) {
        guard let host = file.host else {
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: file.path), resultingItemURL: nil)
            readFiles()
            return
        }
        Task.detached(priority: .userInitiated) {
            let result = RemoteProjectFiles.forget(host: host, path: file.path)
            await MainActor.run {
                if case .failure(let problem) = result {
                    readProblem = problem.message
                } else {
                    readFiles()
                }
            }
        }
    }
}

/// A session in a project: its name, its first prompt under it, when it was last used.
struct ProjectSessionRow: View {
    let session: ProjectSession
    let now: Date
    let open: () -> Void

    var body: some View {
        Hovering { hovered in
            HStack(spacing: 10) {
                AgentMark(agent: session.agent, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.name)
                        .uiFont(12.5, weight: .medium)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let prompt = session.firstPrompt, session.title != nil, prompt != session.title {
                        Text(prompt)
                            .uiFont(11)
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(Format.ago(session.lastUsed, now: now))
                    .uiFont(11, digits: true)
                    .foregroundStyle(Theme.text3)
                Image(systemName: "chevron.right")
                    .uiFont(9.5, weight: .semibold)
                    .foregroundStyle(Theme.text4)
                    .opacity(hovered ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovered ? Theme.fillHover : Color.clear))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .help("Open its agent window: its prompts and answers, and a box to carry on")
        }
    }
}

/// An instructions or memory file: its name, how long, when changed; or that it isn't made yet.
struct ProjectFileRow: View {
    let file: Projects.File
    let now: Date
    let open: () -> Void

    var body: some View {
        Hovering { hovered in
            HStack(spacing: 9) {
                Image(systemName: file.exists ? "doc.text" : "doc.badge.plus")
                    .uiFont(13)
                    .foregroundStyle(file.exists ? Theme.text2 : Theme.text3)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name)
                        .uiFont(12, weight: .medium)
                        .foregroundStyle(file.exists ? Theme.text : Theme.text3)
                        .lineLimit(1)
                    Text(status)
                        .uiFont(10.5, digits: true)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovered ? Theme.fillHover : Color.clear))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
        }
    }

    private var status: String {
        guard file.exists else { return "Not made yet: click to write it" }
        let lines = file.lines == 1 ? "1 line" : "\(file.lines) lines"
        return file.modified.map { "\(lines) \u{00B7} changed \(Format.ago($0, now: now))" } ?? lines
    }
}

/// A project's name and description, as you'd have them.
struct ProjectDetailsSheet: View {
    let project: Project
    let save: (String?, String?) -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var about = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Name and description")
                .uiFont(15, weight: .bold)
            VStack(alignment: .leading, spacing: 4) {
                Text("Name").uiFont(11.5, weight: .medium).foregroundStyle(Theme.text3)
                TextField(project.folderName, text: $name)
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Description").uiFont(11.5, weight: .medium).foregroundStyle(Theme.text3)
                TextField("What it is, for you: agents don't see it", text: $about, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(3...6)
            }
            Text("The folder stays \(ProjectsView.place(project)): the agents know the project by it.")
                .uiFont(11)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(QuietButton())
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanAbout = about.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(cleanName.isEmpty || cleanName == project.folderName ? nil : cleanName, cleanAbout.isEmpty ? nil : cleanAbout)
                    dismiss()
                }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(Theme.page)
        .onAppear {
            name = project.note.name ?? ""
            about = project.note.about ?? ""
        }
    }
}

/// An instructions or memory file, to read and change; saving one not made yet makes it.
struct ProjectFileEditor: View {
    let file: Projects.File
    let done: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original = ""
    @State private var readAt: Date?
    @State private var problem: String?
    /// On a server: its time there as read (nil, not made then), and whether it's being read or saved.
    @State private var remoteModified: Double?
    /// Couldn't be read: not saved over, as what it holds isn't known.
    @State private var unreadable = false
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .uiFont(15, weight: .bold)
                Text(file.host.map { "\($0): \(file.path)" } ?? ProjectsView.shortened(file.path))
                    .uiFont(10.5, design: .monospaced)
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            TextEditor(text: $text)
                .font(.system(size: 12.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
            if let problem {
                Text(problem)
                    .uiFont(11.5)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(file.exists ? "Sessions read it as they start." : "Not made yet: saving makes it.")
                    .uiFont(11)
                    .foregroundStyle(Theme.text3)
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(QuietButton())
                    .keyboardShortcut(.cancelAction)
                if busy {
                    ProgressView().controlSize(.small)
                }
                Button("Save", action: save)
                    .buttonStyle(PrimaryButton())
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled((text == original && file.exists) || busy || unreadable)
            }
        }
        .padding(18)
        .frame(minWidth: 480, idealWidth: 680, minHeight: 340, idealHeight: 560)
        .background(Theme.page)
        .onAppear(perform: load)
    }

    private func load() {
        if let host = file.host {
            busy = true
            let path = file.path
            Task.detached(priority: .userInitiated) {
                let result = RemoteProjectFiles.read(host: host, path: path)
                await MainActor.run {
                    busy = false
                    switch result {
                    case .success(let read):
                        original = read.text ?? ""
                        text = original
                        remoteModified = read.modified
                    case .failure(let failure):
                        unreadable = true
                        problem = "Couldn't read it, so it can't be saved over: \(failure.message). Cancel and try again."
                    }
                }
            }
            return
        }
        let url = URL(fileURLWithPath: file.path)
        original = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        text = original
        readAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func save() {
        if let host = file.host {
            // Changed there since it was opened: a second Save puts yours over it.
            let force = problem?.hasPrefix("It changed") == true
            busy = true
            let (path, text, expected) = (file.path, text, remoteModified)
            Task.detached(priority: .userInitiated) {
                let result = RemoteProjectFiles.write(host: host, path: path, text: text, expected: expected, force: force)
                await MainActor.run {
                    busy = false
                    switch result {
                    case .success(.saved):
                        done()
                        dismiss()
                    case .success(.changed):
                        problem = "It changed on \(host) since you opened it (an agent may have written it). Save again to put yours over it, or Cancel to keep that."
                    case .failure(let failure):
                        problem = "Couldn't save it: \(failure.message)"
                    }
                }
            }
            return
        }
        let url = URL(fileURLWithPath: file.path)
        let now = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        // Changed on disk since it was opened (an agent may have written it): not over it unseen.
        if let now, now != readAt, problem == nil {
            problem = "It changed on disk since you opened it (an agent may have written it). Save again to put yours over it, or Cancel to keep that."
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Through a link (CLAUDE.md -> AGENTS.md): what it points to is written, the link kept.
            try text.write(to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
            done()
            dismiss()
        } catch {
            problem = "Couldn't save it: \(error.localizedDescription)"
        }
    }
}

/// A server picked for a new project, as a sheet's item.
struct ServerChoice: Identifiable {
    let host: String
    var id: String { host }
}

/// A folder on a server, typed or picked from those used there, checked over SSH
/// (and made, if you like) before it's added as a project.
struct ServerFolderSheet: View {
    let host: String
    /// Folders agents have worked in there.
    let known: [String]
    let add: (String) -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var make = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("A folder on \(host)")
                    .uiFont(15, weight: .bold)
                Text("Its sessions, instructions and memory show here, read over SSH; new sessions start in it.")
                    .uiFont(11)
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("~/work/site", text: $path)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: .monospaced))
                .onSubmit(check)
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Used there")
                        .uiFont(10.5, weight: .medium)
                        .foregroundStyle(Theme.text3)
                    ForEach(suggestions, id: \.self) { folder in
                        Button(folder) { path = folder }
                            .buttonStyle(.link)
                            .uiFont(11, design: .monospaced)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            Toggle("Make the folder if it isn't there", isOn: $make)
                .uiFont(11.5)
            if let problem {
                Text(problem)
                    .uiFont(11.5)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                }
                Button("Cancel") { dismiss() }
                    .buttonStyle(QuietButton())
                    .keyboardShortcut(.cancelAction)
                Button("Add Project", action: check)
                    .buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction)
                    .disabled(path.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Theme.page)
    }

    /// The folders used there and the folders they're in, the deeper first, a few.
    private var suggestions: [String] {
        var seen = Set<String>()
        var list: [String] = []
        for folder in known.sorted() {
            for candidate in [folder, (folder as NSString).deletingLastPathComponent] where candidate.count > 1 && seen.insert(candidate).inserted {
                list.append(candidate)
            }
        }
        return Array(list.prefix(6))
    }

    private func check() {
        let typed = path.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, !busy else { return }
        busy = true
        problem = nil
        let (host, make) = (host, make)
        Task.detached(priority: .userInitiated) {
            let result = RemoteProjectFiles.folder(host: host, path: typed, make: make)
            await MainActor.run {
                busy = false
                switch result {
                case .success(let folder):
                    add(folder)
                    dismiss()
                case .failure(let failure):
                    problem = failure.message + (!make && failure.message.hasPrefix("There's no folder") ? " Tick the box to make it." : "")
                }
            }
        }
    }
}

/// A native menu where the pointer is, for a button that offers a few choices.
@MainActor
enum PointerMenu {
    private final class Choice: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func choose() { action() }
    }

    /// Each item a title and what it does; nil, a line between.
    static func show(_ items: [(String, () -> Void)?]) {
        let menu = NSMenu()
        var choices: [Choice] = []
        for item in items {
            guard let (title, action) = item else {
                menu.addItem(.separator())
                continue
            }
            let choice = Choice(action)
            choices.append(choice)
            let entry = NSMenuItem(title: title, action: #selector(Choice.choose), keyEquivalent: "")
            entry.target = choice
            menu.addItem(entry)
        }
        // Until it closes: the choices live as long as the menu's open.
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        withExtendedLifetime(choices) {}
    }
}
