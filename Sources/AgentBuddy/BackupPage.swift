import AgentBuddyCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Agent Buddy's window › Backup: what every agent keeps on this Mac, counted;
/// one click backs it all up into a file you choose, and one brings a backup
/// in, on this Mac or another. Nothing is backed up by itself.
@MainActor
final class BackupModel: ObservableObject {
    enum State: Equatable {
        case idle
        case working(String, Double)
        case done(String, URL?)
        case failed(String)
    }

    /// A backup chosen to bring in, and how.
    struct Migration: Identifiable {
        let id = UUID()
        let file: URL
        let manifest: BackupManifest
        var chosen: Set<String>
        var replace = false
    }

    @Published private(set) var items: [BackupItem] = []
    @Published private(set) var scanning = false
    /// The parts to back up: all, until some are unticked.
    @Published var chosen: Set<String> = []
    @Published private(set) var state: State = .idle {
        didSet { Self.inProgress = busy }
    }
    @Published var migration: Migration?
    /// Agent Buddy's own settings came in: they take effect when it opens again.
    @Published private(set) var needsRelaunch = false
    /// How long Claude Code keeps a chat it hasn't touched (its cleanupPeriodDays).
    @Published private(set) var claudeKeepsDays = 30

    /// Everything, or chosen projects and chats.
    enum Scope: Hashable { case everything, chosen }
    @Published var scope: Scope = .everything
    /// The chats chosen (their windows' keys), and whether each chosen project's memory goes too.
    @Published var chosenChats: Set<String> = []
    @Published var withMemory = true
    @Published var expanded: Set<String> = []
    @Published var chatQuery = ""
    /// Each chat's size, as measured.
    @Published private(set) var chatBytes: [String: Int64] = [:]
    /// The projects and their chats, as the Projects page reads them; and how they're read again.
    weak var projects: ProjectsModel?
    var refreshProjects: () -> Void = {}
    private var measuring = false

    private var unticked: Set<String> = []
    nonisolated static let agentBuddyID = "agentbuddy.settings"
    nonisolated static let settingsPath = "agent-buddy/settings.plist"
    private var domain: String { Bundle.main.bundleIdentifier ?? "io.github.homoy.agentbuddy" }

    var busy: Bool {
        if case .working = state { return true }
        return false
    }

    /// Counts what each agent keeps, again.
    func scan() {
        guard !scanning else { return }
        scanning = true
        let own = agentBuddyItem()
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = Backup.scan()
            let days = Self.cleanupPeriod()
            await self?.scanned(found + [own], days: days)
        }
    }

    private func scanned(_ found: [BackupItem], days: Int) {
        items = found.filter { $0.files > 0 }
        chosen = Set(items.map(\.id)).subtracting(unticked)
        claudeKeepsDays = days
        scanning = false
    }

    func setChosen(_ id: String, _ on: Bool) {
        if on {
            chosen.insert(id)
            unticked.remove(id)
        } else {
            chosen.remove(id)
            unticked.insert(id)
        }
    }

    var chosenBytes: Int64 {
        items.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    // MARK: Chosen projects and chats

    /// The projects on this Mac with chats to back up, as searched; each with only those chats.
    var choosable: [Project] {
        let words = chatQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return (projects?.projects ?? []).compactMap { project -> Project? in
            guard project.host == nil else { return nil }
            var project = project
            project.sessions = project.sessions.filter(Self.backsUp)
            guard !project.sessions.isEmpty else { return nil }
            if !words.isEmpty, ![project.name, project.folder].contains(where: { $0.lowercased().contains(words) }) {
                project.sessions = project.sessions.filter { $0.name.lowercased().contains(words) }
                guard !project.sessions.isEmpty else { return nil }
            }
            return project
        }
    }

    /// Every chat chosen, from every project (searched or not).
    var chosenSessions: [ProjectSession] {
        (projects?.projects ?? []).flatMap(\.sessions).filter { chosenChats.contains($0.id) && Self.backsUp($0) }
    }

    /// A chat that can be backed up from here: Claude Code's or Codex's, its log on this Mac.
    nonisolated static func backsUp(_ chat: ProjectSession) -> Bool {
        chat.host == nil && chat.path != nil && (chat.agent == .claude || chat.agent == .codex)
    }

    /// The projects with a chat chosen: their memory goes too, if wanted.
    var chosenFolders: [String] {
        Array(Set(chosenSessions.map(\.folder))).sorted()
    }

    var chosenChatBytes: Int64 {
        chosenSessions.reduce(0) { $0 + (chatBytes[$1.id] ?? 0) }
    }

    /// All of a project's chats chosen, some, or none.
    func chosenState(_ project: Project) -> Bool? {
        let picked = project.sessions.filter { chosenChats.contains($0.id) }.count
        return picked == 0 ? false : picked == project.sessions.count ? true : nil
    }

    /// Ticks a whole project, or unticks it if it was all ticked.
    func toggle(_ project: Project) {
        let ids = Set(project.sessions.map(\.id))
        if chosenState(project) == true {
            chosenChats.subtract(ids)
        } else {
            chosenChats.formUnion(ids)
        }
    }

    func toggle(_ chat: ProjectSession) {
        if chosenChats.contains(chat.id) {
            chosenChats.remove(chat.id)
        } else {
            chosenChats.insert(chat.id)
        }
    }

    /// Reads the projects again, and measures each chat (in the background, once).
    func readChats() {
        refreshProjects()
        guard !measuring else { return }
        let sessions = (projects?.projects ?? []).flatMap(\.sessions).filter { $0.host == nil && $0.path != nil && chatBytes[$0.id] == nil }
        guard !sessions.isEmpty else { return }
        measuring = true
        Task.detached(priority: .utility) { [weak self] in
            var sizes: [String: Int64] = [:]
            for session in sessions {
                sizes[session.id] = Backup.files(chats: [session]).reduce(0) { $0 + $1.bytes }
            }
            await self?.measured(sizes)
        }
    }

    private func measured(_ sizes: [String: Int64]) {
        chatBytes.merge(sizes) { _, new in new }
        measuring = false
    }

    // MARK: Backing up

    /// Asks where, then writes the parts chosen (or the chats chosen) into one zip there.
    func backUp(in window: NSWindow?) {
        let panel = NSSavePanel()
        panel.title = scope == .everything ? "Back Up Everything" : "Back Up Chosen Chats"
        panel.prompt = "Back Up"
        panel.message = "One file with your agents' chats, memory and settings, without their sign-ins. Keep it private: settings can hold keys you put in them (an MCP server's, say)."
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let folders = chosenFolders
        let what = scope == .everything ? "" : folders.count == 1 ? " \(URL(fileURLWithPath: folders[0]).lastPathComponent)" : " \(folders.count) projects"
        panel.nameFieldStringValue = "Agent Buddy Backup\(what) \(day.string(from: Date())).zip"
        let save: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            if self.scope == .everything {
                self.write(to: url)
            } else {
                self.writeChosen(to: url)
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: save)
        } else {
            save(panel.runModal())
        }
    }

    private func write(to url: URL) {
        let parts = items.filter { chosen.contains($0.id) }
        let own = chosen.contains(Self.agentBuddyID) ? settingsData() : nil
        let manifest = BackupManifest(made: Date(), app: "Agent Buddy \(Updater.shared.current)", home: Environment.home.path, items: parts)
        state = .working("Gathering what to back up\u{2026}", 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            let files = parts.filter { $0.owner != "agentbuddy" }.flatMap { Backup.files(owner: $0.owner, kind: $0.kind) }
            do {
                try Backup.write(files, extra: own.map { [(Self.settingsPath, $0)] } ?? [], manifest: manifest, to: url) { [weak self] done, total in
                    Task { @MainActor in
                        self?.state = .working("Backing up\u{2026} \(done.formatted()) of \(total.formatted()) files", total > 0 ? Double(done) / Double(total) : 0)
                    }
                }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
                await self?.finish(.done("Backed up \(files.count.formatted()) files into \(url.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))", url))
            } catch {
                await self?.finish(.failed("The backup wasn't written: \(error.localizedDescription)"))
            }
        }
    }

    /// The chats chosen, whole, and their projects' memory if wanted.
    private func writeChosen(to url: URL) {
        let chats = chosenSessions
        let folders = withMemory ? chosenFolders : []
        let projectCount = chosenFolders.count
        state = .working("Gathering the chats chosen\u{2026}", 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            let files = Backup.files(chats: chats, memoryOf: folders)
            let manifest = BackupManifest(made: Date(), app: await "Agent Buddy \(Updater.shared.current)", home: Environment.home.path,
                                          items: Backup.items(of: files))
            do {
                try Backup.write(files, extra: [], manifest: manifest, to: url) { [weak self] done, total in
                    Task { @MainActor in
                        self?.state = .working("Backing up\u{2026} \(done.formatted()) of \(total.formatted()) files", total > 0 ? Double(done) / Double(total) : 0)
                    }
                }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
                let chatWords = chats.count == 1 ? "1 chat" : "\(chats.count.formatted()) chats"
                let projectWords = projectCount == 1 ? "1 project" : "\(projectCount) projects"
                await self?.finish(.done("Backed up \(chatWords) from \(projectWords) into \(url.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))", url))
            } catch {
                await self?.finish(.failed("The backup wasn't written: \(error.localizedDescription)"))
            }
        }
    }

    private func finish(_ state: State) {
        self.state = state
    }

    // MARK: Migrating

    /// Asks for a backup, then what to bring in from it.
    func chooseBackup(in window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.title = "Migrate from a Backup"
        panel.prompt = "Open"
        panel.message = "An Agent Buddy backup, from this Mac or another."
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        let open: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let manifest = Backup.manifest(of: url) else {
                self?.state = .failed("\(url.lastPathComponent) isn't an Agent Buddy backup, or it can't be read.")
                return
            }
            self?.migration = Migration(file: url, manifest: manifest, chosen: Set(manifest.items.map(\.id)))
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: open)
        } else {
            open(panel.runModal())
        }
    }

    /// Brings in what's chosen of the backup, as chosen (kept or replaced).
    func migrate() {
        guard let migration else { return }
        self.migration = nil
        state = .working("Opening the backup\u{2026}", 0)
        let wantsOwn = migration.chosen.contains(Self.agentBuddyID)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let restored = try Backup.restore(migration.file, items: migration.chosen, replace: migration.replace,
                                                  extra: wantsOwn ? [Self.settingsPath] : []) { [weak self] done, total in
                    Task { @MainActor in
                        self?.state = .working("Bringing in\u{2026} \(done.formatted()) of \(total.formatted()) files", total > 0 ? Double(done) / Double(total) : 0)
                    }
                }
                await self?.migrated(restored, replace: migration.replace)
            } catch {
                await self?.finish(.failed("Nothing was brought in: \(error.localizedDescription)"))
            }
        }
    }

    private func migrated(_ restored: Backup.Restored, replace: Bool) {
        var words = "Brought in \(restored.added.formatted()) files"
        if restored.replaced > 0 {
            words += ", replaced \(restored.replaced.formatted())"
        }
        if restored.merged > 0 {
            words += ", joined \(restored.merged.formatted()) \(restored.merged == 1 ? "list" : "lists") to this Mac's"
        }
        if restored.kept > 0 {
            words += "; \(restored.kept.formatted()) already here \(restored.kept == 1 ? "was" : "were") kept"
        }
        if restored.failed > 0 {
            words += ". \(restored.failed.formatted()) couldn't be brought in (\(restored.problem ?? "unknown"))"
        }
        if let data = restored.extra[Self.settingsPath], applySettings(data, replace: replace) {
            needsRelaunch = true
            words += ". Agent Buddy's settings take effect when it opens again"
        }
        state = .done(words + ".", nil)
        scan()
    }

    // MARK: Agent Buddy's own settings

    private func agentBuddyItem() -> BackupItem {
        let size = settingsData()?.count ?? 0
        return BackupItem(owner: "agentbuddy", kind: .settings, files: size > 0 ? 1 : 0, bytes: Int64(size))
    }

    /// What only means something on this Mac, now: sleep switched off, the lock screen's message.
    /// Never in a backup, nor taken from one.
    /// A backup being made or brought in now: Agent Buddy isn't quit to update meanwhile.
    static var inProgress = false

    nonisolated static let thisMacOnly: Set<String> = [LidKeeper.holdingKey, LockMessage.holdingKey, LockMessage.originalKey]

    /// Its settings, kept windows and projects' notes: its defaults, as a property list.
    private func settingsData() -> Data? {
        guard let values = UserDefaults.standard.persistentDomain(forName: domain)?.filter({ !Self.thisMacOnly.contains($0.key) }),
              !values.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    /// Takes a backup's settings: those missing here, or with `replace`, all of them. Until Agent
    /// Buddy opens again, its kept windows and jobs aren't saved over them.
    private func applySettings(_ data: Data, replace: Bool) -> Bool {
        guard let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        var current = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        for (key, value) in values where (replace || current[key] == nil) && !Self.thisMacOnly.contains(key) {
            current[key] = value
        }
        UserDefaults.standard.setPersistentDomain(current, forName: domain)
        ArchiveStore.holdUntilRelaunch = true
        return true
    }

    /// Quits and opens again, once this copy has gone.
    func relaunch() {
        let app = Bundle.main.bundlePath
        guard app.hasSuffix(".app") else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", app]
        try? process.run()
        NSApp.terminate(nil)
    }

    /// Claude Code's cleanupPeriodDays: its setting, else its default (30).
    nonisolated static func cleanupPeriod() -> Int {
        let file = Environment.claudeConfigDir.appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: file), let settings = JSON.parse(data) else { return 30 }
        return settings["cleanupPeriodDays"].int ?? 30
    }

    /// For pictures: chats' sizes, those chosen and the projects open.
    func previewChats(_ sizes: [String: Int64], chosen: Set<String>, expanded: Set<String>) {
        chatBytes = sizes
        chosenChats = chosen
        self.expanded = expanded
        scope = .chosen
    }

    /// For pictures: these counts, nothing read.
    func preview(_ items: [BackupItem], state: State = .idle) {
        self.items = items
        chosen = Set(items.map(\.id))
        self.state = state
    }
}

/// The page.
struct BackupPage: View {
    @ObservedObject var model: BackupModel
    @EnvironmentObject private var app: AppModel

    private static let owners: [(id: String, name: String, folder: String?)] = [
        ("claude", "Claude Code", Environment.claudeConfigDir.path),
        ("codex", "Codex", Environment.codexHome.path),
        ("copilot", "Copilot", Environment.home.appendingPathComponent(".copilot").path),
        ("agentbuddy", "Agent Buddy", nil),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubHeader(title: "Back Up & Migrate",
                      detail: "What your agents keep on this Mac: their chats, memory and instructions, and settings. Nothing is backed up by itself: Back Up Everything makes one file, where you choose; Migrate brings one in, here or on another Mac.") {
                HStack(spacing: 6) {
                    if model.scanning {
                        ProgressView().controlSize(.small)
                    }
                    Button {
                        model.scan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(IconButton())
                    .help("Count again")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    actions
                    status
                    HStack(spacing: 12) {
                        Text("What to back up")
                            .uiFont(14.5, weight: .semibold)
                            .foregroundStyle(Theme.text)
                        PillPicker(choices: [(BackupModel.Scope.everything, "Everything"), (.chosen, "Projects and chats")], selection: $model.scope)
                        Spacer()
                    }
                    .padding(.top, 6)
                    if model.scope == .everything {
                        everything
                    } else {
                        ChosenChats(model: model, projects: model.projects ?? ProjectsModel(cache: nil), now: app.now)
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .background(OverlayScroller())
            }
        }
        .sheet(item: $model.migration) { _ in
            MigrateSheet(model: model)
        }
    }

    // MARK: Parts

    /// Every agent's parts, each ticked or not.
    @ViewBuilder
    private var everything: some View {
        ForEach(Self.owners, id: \.id) { owner in
            let parts = model.items.filter { $0.owner == owner.id }
            if !parts.isEmpty {
                ownerCard(owner.id, owner.name, folder: owner.folder, parts: parts)
            }
        }
        if model.items.isEmpty && !model.scanning {
            Text("Nothing found: no agent has kept anything on this Mac yet.")
                .uiFont(12.5)
                .foregroundStyle(Theme.text3)
        }
    }

    private var actions: some View {
        HStack(alignment: .top, spacing: 14) {
            if model.scope == .everything {
                actionCard(symbol: "externaldrive.badge.plus", title: "Back Up Everything",
                           detail: "\(ByteCountFormatter.string(fromByteCount: model.chosenBytes, countStyle: .file)) of chats, memory and settings, ticked below, into one zip you choose where to keep. Sign-ins stay out; keep it private, as settings can hold keys you put in them.") {
                    Button("Back Up Everything\u{2026}") { model.backUp(in: NSApp.keyWindow) }
                        .buttonStyle(PrimaryButton())
                        .disabled(model.busy || model.chosen.isEmpty)
                }
            } else {
                actionCard(symbol: "externaldrive.badge.plus", title: "Back Up Chosen Chats", detail: chosenWords) {
                    Button("Back Up Chosen Chats\u{2026}") { model.backUp(in: NSApp.keyWindow) }
                        .buttonStyle(PrimaryButton())
                        .disabled(model.busy || model.chosenChats.isEmpty)
                }
            }
            actionCard(symbol: "arrow.down.doc", title: "Migrate",
                       detail: "Bring a backup in: on a new Mac, or this one after a fresh start. You choose what, and whether what's here is kept or replaced.") {
                Button("Migrate from a Backup\u{2026}") { model.chooseBackup(in: NSApp.keyWindow) }
                    .buttonStyle(QuietButton())
                    .disabled(model.busy)
            }
        }
    }

    /// "12 chats from 3 projects · 240 MB, with Claude Code's memory of them".
    private var chosenWords: String {
        let chats = model.chosenSessions.count
        guard chats > 0 else { return "Tick projects, or chats in them, below: they go into one zip you choose where to keep." }
        let projects = model.chosenFolders.count
        let size = ByteCountFormatter.string(fromByteCount: model.chosenChatBytes, countStyle: .file)
        return "\(chats == 1 ? "1 chat" : "\(chats) chats") from \(projects == 1 ? "1 project" : "\(projects) projects") \u{00B7} \(size)"
            + (model.withMemory ? ", with Claude Code's memory of \(projects == 1 ? "it" : "them")." : ".")
    }

    private func actionCard<Action: View>(symbol: String, title: String, detail: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .uiFont(16, weight: .medium)
                    .foregroundStyle(Theme.text2)
                Text(title)
                    .uiFont(14.5, weight: .semibold)
                    .foregroundStyle(Theme.text)
            }
            Text(detail)
                .uiFont(12)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
            action()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card(radius: 16)
    }

    @ViewBuilder
    private var status: some View {
        switch model.state {
        case .idle:
            EmptyView()
        case .working(let words, let fraction):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: fraction)
                Text(words)
                    .uiFont(12, digits: true)
                    .foregroundStyle(Theme.text2)
            }
            .padding(16)
            .card(radius: 14)
        case .done(let words, let file):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                Text(words)
                    .uiFont(12.5)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let file {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        .buttonStyle(QuietButton(small: true))
                }
                if model.needsRelaunch {
                    Button("Relaunch Agent Buddy") { model.relaunch() }
                        .buttonStyle(PrimaryButton(small: true))
                }
            }
            .padding(16)
            .card(radius: 14)
        case .failed(let words):
            Label(words, systemImage: "exclamationmark.triangle")
                .uiFont(12.5)
                .foregroundStyle(Theme.danger)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(radius: 14)
        }
    }

    private func ownerCard(_ owner: String, _ name: String, folder: String?, parts: [BackupItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let agent = Agent(rawValue: owner) {
                    AgentMark(agent: agent, size: 22)
                } else {
                    Image(nsImage: AppSymbol.image(size: 20))
                        .foregroundStyle(Theme.text)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .uiFont(14, weight: .semibold)
                        .foregroundStyle(Theme.text)
                    Text(folder.map(Self.tilde) ?? "Its settings, kept agent windows and projects' notes")
                        .uiFont(11, design: folder == nil ? nil : .monospaced)
                        .foregroundStyle(Theme.text3)
                }
                Spacer()
                if let folder {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
                        .buttonStyle(QuietButton(small: true))
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                    if index > 0 {
                        Divider()
                    }
                    partRow(part)
                }
            }
            if owner == "claude" {
                Label("Claude Code deletes chats it hasn't touched for \(model.claudeKeepsDays) days (its cleanupPeriodDays). A backup keeps them.",
                      systemImage: "clock.arrow.circlepath")
                    .uiFont(11.5)
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .card(radius: 16)
    }

    private func partRow(_ part: BackupItem) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { model.chosen.contains(part.id) }, set: { model.setChosen(part.id, $0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help("In the backup")
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.name(part))
                    .uiFont(13, weight: .medium)
                    .foregroundStyle(Theme.text)
                Text(Self.detail(part, now: app.now))
                    .uiFont(11.5, digits: true)
                    .foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 8)
            Text(ByteCountFormatter.string(fromByteCount: part.bytes, countStyle: .file))
                .uiFont(12.5, weight: .semibold, digits: true)
                .foregroundStyle(Theme.text)
        }
        .padding(.vertical, 9)
    }

    /// "~/.claude": your home folder never named.
    static func tilde(_ path: String) -> String {
        let home = Environment.home.path
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func name(_ part: BackupItem) -> String {
        switch part.kind {
        case .chats: return "Chats"
        case .memory: return "Memory and instructions"
        case .settings: return part.owner == "agentbuddy" ? "Settings, kept windows and notes" : "Settings and customizations"
        }
    }

    /// "37 chats · since Nov 3", "72 files".
    static func detail(_ part: BackupItem, now: Date) -> String {
        guard part.owner != "agentbuddy" else { return "Everything you've set in Agent Buddy" }
        let count = part.kind == .chats ? (part.files == 1 ? "1 chat" : "\(part.files.formatted()) chats")
            : (part.files == 1 ? "1 file" : "\(part.files.formatted()) files")
        guard part.kind == .chats, let oldest = part.oldest else { return count }
        let day = DateFormatter()
        day.dateFormat = Calendar.current.isDate(oldest, equalTo: now, toGranularity: .year) ? "MMM d" : "MMM d, yyyy"
        return "\(count) \u{00B7} since \(day.string(from: oldest))"
    }
}

/// What to bring in from a backup, and how.
struct MigrateSheet: View {
    @ObservedObject var model: BackupModel
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        if let migration = model.migration {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Migrate from \(migration.file.lastPathComponent)")
                        .uiFont(15, weight: .bold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Made \(migration.manifest.made.formatted(date: .abbreviated, time: .shortened)) by \(migration.manifest.app)"
                         + (migration.manifest.home == Environment.home.path ? ", on this Mac." : ", in another home folder: chats kept by folder follow this one."))
                        .uiFont(11.5)
                        .foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    ForEach(Array(migration.manifest.items.enumerated()), id: \.element.id) { index, part in
                        if index > 0 {
                            Divider()
                        }
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { model.migration?.chosen.contains(part.id) ?? false },
                                set: { on in
                                    if on { model.migration?.chosen.insert(part.id) } else { model.migration?.chosen.remove(part.id) }
                                }))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                            Text("\(Self.owner(part.owner)): \(BackupPage.name(part))")
                                .uiFont(12.5)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: part.bytes, countStyle: .file))
                                .uiFont(12, digits: true)
                                .foregroundStyle(Theme.text3)
                        }
                        .padding(.vertical, 7)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .card(radius: 12)
                VStack(alignment: .leading, spacing: 6) {
                    Text("What's on this Mac already")
                        .uiFont(12, weight: .semibold)
                        .foregroundStyle(Theme.text2)
                    PillPicker(choices: [(false, "Keep it, add what's missing"), (true, "Replace it with the backup's")],
                               selection: Binding(get: { model.migration?.replace ?? false }, set: { model.migration?.replace = $0 }))
                }
                HStack {
                    Text("Agents' sessions open now see what's brought in when they start again.")
                        .uiFont(11)
                        .foregroundStyle(Theme.text3)
                    Spacer()
                    Button("Cancel") { model.migration = nil }
                        .buttonStyle(QuietButton())
                        .keyboardShortcut(.cancelAction)
                    Button("Migrate") { model.migrate() }
                        .buttonStyle(PrimaryButton())
                        .keyboardShortcut(.defaultAction)
                        .disabled(migration.chosen.isEmpty)
                }
            }
            .padding(20)
            .frame(width: 560)
            .background(Theme.page)
        }
    }

    static func owner(_ id: String) -> String {
        switch id {
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "copilot": return "Copilot"
        default: return "Agent Buddy"
        }
    }
}

/// Projects and their chats on this Mac, each ticked or not: a project's tick
/// ticks all its chats; open one to tick some of them.
struct ChosenChats: View {
    @ObservedObject var model: BackupModel
    @ObservedObject var projects: ProjectsModel
    let now: Date

    var body: some View {
        let list = model.choosable
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SearchPill(text: $model.chatQuery, prompt: "Search projects and chats")
                    .frame(maxWidth: 300)
                Spacer()
                Toggle("With Claude Code's memory of each project", isOn: $model.withMemory)
                    .toggleStyle(.checkbox)
                    .uiFont(12)
                    .help("Its memory folder for the project: what it's learned there")
            }
            if list.isEmpty {
                Text(projects.reading ? "Reading your chats\u{2026}"
                     : model.chatQuery.isEmpty ? "No chats on this Mac yet." : "Nothing matches \u{201C}\(model.chatQuery)\u{201D}.")
                    .uiFont(12.5)
                    .foregroundStyle(Theme.text3)
                    .padding(.vertical, 8)
            }
            ForEach(list) { project in
                projectCard(project)
            }
            Text("Claude Code's and Codex's chats on this Mac. Chats on your servers stay there: back them up on the server.")
                .uiFont(11.5)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func projectCard(_ project: Project) -> some View {
        let open = model.expanded.contains(project.id) || !model.chatQuery.trimmingCharacters(in: .whitespaces).isEmpty
        let bytes = project.sessions.reduce(Int64(0)) { $0 + (model.chatBytes[$1.id] ?? 0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Tick(state: model.chosenState(project)) { model.toggle(project) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name)
                        .uiFont(13.5, weight: .semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(ProjectsView.shortened(project.folder))
                        .uiFont(11, design: .monospaced)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text("\(project.sessions.count == 1 ? "1 chat" : "\(project.sessions.count) chats")\(bytes > 0 ? " \u{00B7} " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : "")")
                    .uiFont(11.5, digits: true)
                    .foregroundStyle(Theme.text3)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .uiFont(10, weight: .semibold)
                    .foregroundStyle(Theme.text3)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if model.expanded.contains(project.id) {
                            model.expanded.remove(project.id)
                        } else {
                            model.expanded.insert(project.id)
                        }
                    }
                    .help(open ? "Hide its chats" : "Its chats, to tick some")
            }
            .padding(.vertical, 10)
            if open {
                VStack(spacing: 0) {
                    ForEach(project.sessions) { chat in
                        Divider()
                        chatRow(chat)
                    }
                }
                .padding(.leading, 30)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .card(radius: 14)
    }

    private func chatRow(_ chat: ProjectSession) -> some View {
        HStack(spacing: 10) {
            Tick(state: model.chosenChats.contains(chat.id)) { model.toggle(chat) }
            AgentMark(agent: chat.agent, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(chat.name)
                    .uiFont(12.5)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(Format.ago(chat.lastUsed, now: now))
                    .uiFont(10.5, digits: true)
                    .foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 8)
            if let bytes = model.chatBytes[chat.id] {
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    .uiFont(11.5, digits: true)
                    .foregroundStyle(Theme.text3)
            }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(chat) }
    }
}

/// A tick box that can be half ticked (some of a project's chats): nil.
struct Tick: View {
    let state: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: state == true ? "checkmark.square.fill" : state == nil ? "minus.square.fill" : "square")
                .uiFont(15)
                .foregroundStyle(state == false ? Theme.text3 : Theme.accent)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
