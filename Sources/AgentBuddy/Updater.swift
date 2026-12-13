import AgentBuddyCore
import AppKit
import Combine
import Security

/// Agent Buddy's updates, from its GitHub releases: a look once a day (or when
/// asked), a reminder when there's a new version, and installing it: downloaded,
/// its SHA-256 checked if the release gives one, its signature checked (the same
/// developer's as this copy's), put in this copy's place, and opened. Installed
/// by itself, if Settings says so, only while nothing's at work and you're away.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(Date)
        case available(AppRelease)
        case downloading(AppRelease)
        case installing(AppRelease)
        /// It didn't install: why, and the release, to download by hand.
        case failed(String, AppRelease?)
    }

    @Published private(set) var state: State = .idle
    /// Agent Buddy quit unexpectedly since it last ran: what happened, to report.
    @Published private(set) var crash: CrashSummary?
    /// The version you chose Later for: its banner stays away.
    @Published private(set) var later: String?

    private let defaults = UserDefaults.standard
    private weak var settings: AppSettings?
    private weak var model: AppModel?
    private var timer: Timer?
    /// Unticked: a version found before isn't offered any more.
    private var optOut: AnyCancellable?
    /// The panel, opened from an update's notification.
    var notify: ((String, String, String) -> Void)?

    // For the self-test: GitHub's stand-in, the version this copy is, where it's installed, and no relaunch.
    var api = Updates.api
    var currentOverride: String?
    var target = Bundle.main.bundleURL
    var relaunches = true
    var teamOverride: String?

    var repo: String {
        defaults.string(forKey: "updates.repo") ?? Bundle.main.object(forInfoDictionaryKey: "AgentBuddyUpdateRepo") as? String ?? "HomoY/agent_buddy"
    }

    var current: String {
        currentOverride ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    var lastChecked: Date? {
        defaults.object(forKey: "updates.checked") as? Date
    }

    /// This copy's edition (Support/Info.plist's AgentBuddyEdition; none for the
    /// plain one): only that edition's release files are installed, so one copy
    /// never turns into another.
    static var edition: String? {
        (Bundle.main.object(forInfoDictionaryKey: "AgentBuddyEdition") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    func start(settings: AppSettings, model: AppModel) {
        self.settings = settings
        self.model = model
        later = defaults.string(forKey: "updates.later")
        // A crash since the last launch (the first launch looks at none before it).
        let seen = defaults.object(forKey: "updates.crashSeen") as? Date
        if seen != nil {
            crash = CrashSummary.latest(process: "AgentBuddy", since: seen)
        }
        defaults.set(Date(), forKey: "updates.crashSeen")
        // A look soon after launch, then each hour whether a day has passed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.tick() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer?.tolerance = 300
        optOut = settings.$checkUpdates.dropFirst().sink { [weak self] on in
            Task { @MainActor in
                guard let self, !on, case .available = self.state else { return }
                self.state = .idle
            }
        }
    }

    private func tick() {
        guard let settings, settings.checkUpdates else { return }
        if case .available(let release) = state {
            installIfQuiet(release)
            return
        }
        guard lastChecked.map({ Date().timeIntervalSince($0) > 20 * 3600 }) ?? true else { return }
        Task { await check(manual: false) }
    }

    /// Looks at the latest release. `manual`: from Check Now, which says what it found, even an error.
    func check(manual: Bool) async {
        if case .downloading = state { return }
        if case .installing = state { return }
        let before = state
        state = .checking
        switch await Updates.latest(repo: repo, api: api, edition: Self.edition) {
        case .success(let release):
            defaults.set(Date(), forKey: "updates.checked")
            guard Updates.isNewer(release.version, than: current) else {
                state = .upToDate(Date())
                return
            }
            state = .available(release)
            if manual, later == release.version {
                later = nil
                defaults.removeObject(forKey: "updates.later")
            }
            announce(release)
            if !manual {
                installIfQuiet(release)
            }
        case .failure(let problem):
            Diagnostics.log("updates: \(problem.message)")
            state = manual ? .failed(problem.message, nil) : (before == .checking ? .idle : before)
        }
    }

    /// Once a version: a reminder that it's there.
    private func announce(_ release: AppRelease) {
        guard defaults.string(forKey: "updates.announced") != release.version else { return }
        defaults.set(release.version, forKey: "updates.announced")
        let first = release.notes.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*- ")) }
            .first { !$0.isEmpty } ?? ""
        notify?("update-\(release.version)", "Agent Buddy \(release.version) is available",
                (first.isEmpty ? "" : first + " ") + "Open Agent Buddy's panel to install it.")
    }

    func remindLater(_ release: AppRelease) {
        later = release.version
        defaults.set(release.version, forKey: "updates.later")
    }

    func dismissCrash() {
        crash = nil
    }

    /// For pictures: as if a release and a crash had been found.
    func preview(_ state: State, crash: CrashSummary?) {
        self.state = state
        self.crash = crash
    }

    // MARK: - Installing

    /// Installed by itself (Settings): only while no agent is at work here, no
    /// session is open in Agent Buddy, no agent window is open, and you've been away 10 minutes.
    private func installIfQuiet(_ release: AppRelease) {
        guard let settings, settings.installUpdates, quiet else { return }
        Diagnostics.log("updates: installing \(release.version) by itself, nothing at work")
        Task { await install(release, byItself: true) }
    }

    /// Nothing at work: no agent here, no session open in Agent Buddy, no window open, no backup
    /// being made or brought in, and you've been away 10 minutes.
    private var quiet: Bool {
        guard let model else { return false }
        let away = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let windows = NSApp.windows.contains { $0.isVisible && $0.identifier?.rawValue != "panel" && $0.styleMask.contains(.titled) }
        return model.working.isEmpty && SessionKeeper.shared.phases.isEmpty && !windows && !BackupModel.inProgress && away > 600
    }

    func install(_ release: AppRelease, byItself: Bool = false) async {
        state = .downloading(release)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("AgentBuddy-update-\(UUID().uuidString.prefix(8))")
        let outcome = await Task.detached(priority: .userInitiated) { Self.prepare(release, in: work) }.value
        switch outcome {
        case .failure(let problem):
            Diagnostics.log("updates: \(release.version) not installed: \(problem.message)")
            state = .failed(problem.message, release)
            try? FileManager.default.removeItem(at: work)
        case .success(let app):
            state = .installing(release)
            let team = teamOverride ?? Self.team(of: Bundle.main.bundleURL)
            guard let team else {
                state = .failed("This copy of Agent Buddy isn't signed by a developer, so a new one can't be checked against it. Download it from GitHub instead.", release)
                return
            }
            guard Self.valid(app, team: team) else {
                state = .failed("The download isn't signed by Agent Buddy's developer: it wasn't installed.", release)
                try? FileManager.default.removeItem(at: work)
                return
            }
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
            guard info?["CFBundleIdentifier"] as? String == (Bundle.main.bundleIdentifier ?? info?["CFBundleIdentifier"] as? String),
                  info?["CFBundleShortVersionString"] as? String == release.version
            else {
                state = .failed("The download isn't Agent Buddy \(release.version): it wasn't installed.", release)
                return
            }
            // Of this copy's edition: never one with features this copy hasn't, or without those it has.
            guard info?["AgentBuddyEdition"] as? String == Bundle.main.object(forInfoDictionaryKey: "AgentBuddyEdition") as? String else {
                state = .failed("The download is another edition of Agent Buddy: it wasn't installed.", release)
                try? FileManager.default.removeItem(at: work)
                return
            }
            // Installing by itself: still nothing at work, now it's ready (you may have come back meanwhile).
            if byItself, !quiet {
                Diagnostics.log("updates: \(release.version) ready, but something's at work now: installing later")
                state = .available(release)
                try? FileManager.default.removeItem(at: work)
                return
            }
            guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
                state = .failed("Agent Buddy can't write to \(target.deletingLastPathComponent().path). Download it from GitHub and drag it there yourself.", release)
                return
            }
            if relaunches {
                relaunch(with: app)
            } else {
                // The self-test: put in place here, nothing quit.
                switch Self.swap(app, into: target) {
                case .success:
                    state = .upToDate(Date())
                case .failure(let problem):
                    state = .failed(problem.message, release)
                }
            }
        }
    }

    /// Downloaded, checked against its SHA-256 (if the release gives one) and
    /// unpacked: the new app, ready. Blocking.
    nonisolated static func prepare(_ release: AppRelease, in work: URL) -> Result<URL, ReadError> {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            return .failure(ReadError("Couldn't make a folder to download into."))
        }
        let file = work.appendingPathComponent(release.assetName)
        guard let data = Updates.download(release.asset), !data.isEmpty, (try? data.write(to: file)) != nil else {
            return .failure(ReadError("The download didn't finish."))
        }
        if let checksum = release.checksum {
            guard let text = Updates.download(checksum, timeout: 30).map({ String(decoding: $0, as: UTF8.self) }),
                  let expected = Updates.checksum(in: text)
            else {
                return .failure(ReadError("The release's SHA-256 couldn't be read."))
            }
            guard Updates.sha256(of: file) == expected else {
                return .failure(ReadError("The download doesn't match the release's SHA-256: it wasn't installed."))
            }
        }
        let unpacked = work.appendingPathComponent("unpacked")
        try? manager.createDirectory(at: unpacked, withIntermediateDirectories: true)
        if release.assetName.lowercased().hasSuffix(".zip") {
            guard run("/usr/bin/ditto", ["-x", "-k", file.path, unpacked.path]) else {
                return .failure(ReadError("The download couldn't be unpacked."))
            }
        } else {
            let mount = work.appendingPathComponent("mount")
            try? manager.createDirectory(at: mount, withIntermediateDirectories: true)
            guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", mount.path, file.path]) else {
                return .failure(ReadError("The disk image couldn't be opened."))
            }
            defer { _ = run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path]) }
            guard let inside = app(in: mount), run("/usr/bin/ditto", [inside.path, unpacked.appendingPathComponent(inside.lastPathComponent).path]) else {
                return .failure(ReadError("There's no app in the disk image."))
            }
        }
        guard let found = app(in: unpacked) else { return .failure(ReadError("There's no app in the download.")) }
        return .success(found)
    }

    nonisolated private static func app(in folder: URL) -> URL? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first { $0.pathExtension == "app" }
    }

    @discardableResult
    nonisolated private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// The team a copy is signed by (a developer's), or nil (signed ad hoc).
    nonisolated static func team(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Whole, unchanged since it was signed, and signed by `team` (with a certificate Apple issued).
    nonisolated static func valid(_ app: URL, team: String) -> Bool {
        var code: SecStaticCode?
        guard team.allSatisfy({ $0.isLetter || $0.isNumber }),
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code
        else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &requirement)
                == errSecSuccess
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// The new copy in the old one's place: copied in beside it first, then swapped by renaming, so a
    /// copy that fails partway leaves the old one where it was.
    nonisolated static func swap(_ app: URL, into target: URL) -> Result<Void, ReadError> {
        let manager = FileManager.default
        let folder = target.deletingLastPathComponent()
        let old = folder.appendingPathComponent("." + target.lastPathComponent + ".old")
        let staged = folder.appendingPathComponent("." + target.lastPathComponent + ".new")
        try? manager.removeItem(at: staged)
        defer { try? manager.removeItem(at: staged) }
        guard run("/usr/bin/ditto", [app.path, staged.path]) else {
            return .failure(ReadError("Couldn't copy the new version in."))
        }
        try? manager.removeItem(at: old)
        do {
            if manager.fileExists(atPath: target.path) {
                try manager.moveItem(at: target, to: old)
            }
            try manager.moveItem(at: staged, to: target)
            _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
            try? manager.removeItem(at: old)
            return .success(())
        } catch {
            if !manager.fileExists(atPath: target.path), manager.fileExists(atPath: old.path) {
                try? manager.moveItem(at: old, to: target)
            }
            return .failure(ReadError("Couldn't put the new version in place: \(error.localizedDescription)"))
        }
    }

    /// Agent Buddy quits; a little script waits for it to be gone, puts the new
    /// copy in its place (the old one back if that fails) and opens it.
    /// The script that puts the new copy in place once Agent Buddy has quit:
    /// `sh install.sh PID NEW TARGET [open|stay]`.
    nonisolated static let installScript = """
    #!/bin/sh
    # Waits for Agent Buddy to quit, puts the new copy in its place, and opens it.
    pid="$1"; new="$2"; target="$3"; then="${4:-open}"
    old="$(dirname "$target")/.$(basename "$target").old"; staged="$(dirname "$target")/.$(basename "$target").new"
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    # Copied in beside it first: a copy that fails partway leaves the old one where it was.
    rm -rf "$staged"
    if /usr/bin/ditto "$new" "$staged"; then
      rm -rf "$old"
      if [ ! -e "$target" ] || mv "$target" "$old"; then
        if mv "$staged" "$target"; then
          rm -rf "$old"
          /usr/bin/xattr -dr com.apple.quarantine "$target" 2>/dev/null
        elif [ -e "$old" ]; then
          mv "$old" "$target"
        fi
      fi
    fi
    rm -rf "$staged"
    [ "$then" = "open" ] && /usr/bin/open "$target"
    exit 0
    """

    private func relaunch(with app: URL) {
        let script = app.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("install.sh")
        guard (try? Self.installScript.write(to: script, atomically: true, encoding: .utf8)) != nil else {
            state = .failed("Couldn't get the new version ready to install.", nil)
            return
        }
        let quoted = [script.path, String(getpid()), app.path, target.path].map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/nohup /bin/sh \(quoted.joined(separator: " ")) >/dev/null 2>&1 &"]
        guard (try? process.run()) != nil else {
            state = .failed("Couldn't start installing the new version.", nil)
            return
        }
        process.waitUntilExit()
        Diagnostics.log("updates: installing, quitting to let the new version in")
        NSApp.terminate(nil)
    }

    // MARK: - Bug reports

    /// A new issue on GitHub, with the versions (and a crash, if there's one) filled in, opened in the browser.
    func reportBug(crash: CrashSummary? = nil) {
        guard let url = BugReport.url(
            repo: repo, appVersion: current, build: build, system: ProcessInfo.processInfo.operatingSystemVersionString,
            machine: Self.machine, details: details, crash: crash)
        else { return }
        NSWorkspace.shared.open(url)
        if crash != nil {
            self.crash = nil
        }
    }

    /// What's on, without anything that names you: the agents tracked, how many servers.
    private var details: [String] {
        guard let settings else { return [] }
        var lines = ["Tracking: " + [settings.trackClaude ? "Claude" : nil, settings.trackCodex ? "Codex" : nil, settings.trackCopilot ? "Copilot" : nil]
            .compactMap { $0 }.joined(separator: ", ")]
        if !settings.remoteHosts.isEmpty {
            lines.append("Servers: \(settings.remoteHosts.count)")
        }
        return lines
    }

    static var machine: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        #if arch(arm64)
        let arch = "Apple silicon"
        #else
        let arch = "Intel"
        #endif
        return "\(String(cString: model)) (\(arch))"
    }
}
