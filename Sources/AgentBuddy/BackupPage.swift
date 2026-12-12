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
    @Published private(set) var state: State = .idle
    @Published var migration: Migration?
    /// Agent Buddy's own settings came in: they take effect when it opens again.
    @Published private(set) var needsRelaunch = false
    /// How long Claude Code keeps a chat it hasn't touched (its cleanupPeriodDays).
    @Published private(set) var claudeKeepsDays = 30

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

    // MARK: Backing up

    /// Asks where, then writes the parts chosen into one zip there.
    func backUp(in window: NSWindow?) {
        let panel = NSSavePanel()
        panel.title = "Back Up Everything"
        panel.prompt = "Back Up"
        panel.message = "One file with your agents' chats, memory and settings. Sign-ins and keys aren't in it."
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = "Agent Buddy Backup \(day.string(from: Date())).zip"
        let save: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.write(to: url)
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
        if restored.kept > 0 {
            words += "; \(restored.kept.formatted()) already here \(restored.kept == 1 ? "was" : "were") kept"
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

    /// Its settings, kept windows and projects' notes: its defaults, as a property list.
    private func settingsData() -> Data? {
        guard let values = UserDefaults.standard.persistentDomain(forName: domain), !values.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    /// Takes a backup's settings: those missing here, or with `replace`, all of them.
    private func applySettings(_ data: Data, replace: Bool) -> Bool {
        guard let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        var current = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        for (key, value) in values where replace || current[key] == nil {
            current[key] = value
        }
        UserDefaults.standard.setPersistentDomain(current, forName: domain)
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
                    Text("On this Mac")
                        .uiFont(14.5, weight: .semibold)
                        .foregroundStyle(Theme.text)
                        .padding(.top, 6)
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

    private var actions: some View {
        HStack(alignment: .top, spacing: 14) {
            actionCard(symbol: "externaldrive.badge.plus", title: "Back Up Everything",
                       detail: "\(ByteCountFormatter.string(fromByteCount: model.chosenBytes, countStyle: .file)) of chats, memory and settings, ticked below, into one zip you choose where to keep. Sign-ins and keys stay out.") {
                Button("Back Up Everything\u{2026}") { model.backUp(in: NSApp.keyWindow) }
                    .buttonStyle(PrimaryButton())
                    .disabled(model.busy || model.chosen.isEmpty)
            }
            actionCard(symbol: "arrow.down.doc", title: "Migrate",
                       detail: "Bring a backup in: on a new Mac, or this one after a fresh start. You choose what, and whether what's here is kept or replaced.") {
                Button("Migrate from a Backup\u{2026}") { model.chooseBackup(in: NSApp.keyWindow) }
                    .buttonStyle(QuietButton())
                    .disabled(model.busy)
            }
        }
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
