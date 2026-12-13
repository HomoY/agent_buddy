import AppKit
import AgentBuddyCore
import IOKit
import IOKit.ps
import UserNotifications

/// Keeps the Mac from sleeping while an agent is working, as Codex's "Prevent
/// sleep while running" does for Codex: for every agent Agent Buddy watches, on
/// this Mac and on your servers. The lid closing still sleeps the Mac.
@MainActor
final class AwakeKeeper {
    private var activity: NSObjectProtocol?
    private var options: ProcessInfo.ActivityOptions = []
    private var reason = ""

    var isHolding: Bool { activity != nil }

    func update(working: [WorkingSession], enabled: Bool, display: Bool) {
        guard enabled, !working.isEmpty else {
            release()
            return
        }
        // `pmset -g assertions` shows this, so it names who's working.
        let reason = "Agent Buddy: " + working.map(\.label).joined(separator: ", ")
            + (working.count == 1 ? " is working" : " are working")
        let options: ProcessInfo.ActivityOptions = display ? [.idleSystemSleepDisabled, .idleDisplaySleepDisabled] : [.idleSystemSleepDisabled]
        guard activity == nil || reason != self.reason || options != self.options else { return }
        release()
        activity = ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
        self.options = options
        self.reason = reason
        Diagnostics.log("keeping the Mac awake\(display ? " with its display on" : ""): \(reason)")
    }

    func release() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
        Diagnostics.log("letting the Mac sleep again")
    }
}

/// Keeps agents working with the lid closed, which keeping the Mac awake can't:
/// macOS's sleep switched off (`pmset disablesleep`) while an agent works, and
/// on again as soon as none is, when Agent Buddy quits, or below 20% battery on
/// battery. If a copy quit without switching it on again, the next one does at
/// launch; if it's killed or crashes, a small watcher it leaves switches it on
/// as soon as it's gone. `pmset` needs root: a rule set up once with your admin
/// password lets Agent Buddy run just those two commands. Sleep you switched off
/// yourself is left as it is.
@MainActor
final class LidKeeper {
    nonisolated static let rulePath = "/etc/sudoers.d/agent-buddy-sleep"
    nonisolated static let holdingKey = "lid.holding"
    /// Below this, on battery, sleep comes back on: the Mac shouldn't run itself flat.
    static let lowBattery = 20

    private(set) var holding = false
    /// Sleep was already off when agents started (you switched it off): left as it is, theirs to keep.
    private(set) var foundOff = false
    /// Quitting, or the rule being taken away: sleep isn't switched off again meanwhile.
    var held = false
    /// Runs `pmset -a disablesleep 1` (true) or `0`; whether it did (replaced in the self-test).
    var run: (_ disable: Bool) -> Bool = LidKeeper.pmset
    /// Whether macOS has sleep switched off now (`pmset -g`'s SleepDisabled).
    var sleepDisabled: () -> Bool = LidKeeper.sleepDisabledNow
    /// The battery, in percent, and whether the Mac's on its adapter; nil without a battery.
    var power: () -> (percent: Int, onAdapter: Bool)? = LidKeeper.powerSource
    var isSetUp: () -> Bool = { FileManager.default.fileExists(atPath: LidKeeper.rulePath) }
    /// While sleep's off: a watcher that switches it on if this copy dies without (true starts it, false stops it).
    var guardExit: (_ on: Bool) -> Void = LidKeeper.exitGuard
    /// Low on battery with the lid already closed: to sleep now, as closing it then would have.
    var sleepNow: () -> Void = LidKeeper.sleepIfLidClosed
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// At launch: sleep back on, if a copy that quit unexpectedly left it off.
    func recover() {
        guard defaults.bool(forKey: Self.holdingKey) else { return }
        Diagnostics.log("lid: switching sleep back on, left off by the last run")
        if run(false) {
            defaults.set(false, forKey: Self.holdingKey)
            guardExit(false)
        }
    }

    /// Whether sleep's off for the agents now, by Agent Buddy or by you.
    var lidClosedToo: Bool { holding || foundOff }

    /// Sleep's still recorded as off (switching it on failed): the rule's removal puts it on as root.
    var leftOff: Bool { holding || defaults.bool(forKey: Self.holdingKey) }

    /// Why sleep stays on though it's wanted off, if it does: low on battery.
    var lowOnBattery: Bool {
        guard let power = power() else { return false }
        return !power.onAdapter && power.percent < Self.lowBattery
    }

    func update(working: [WorkingSession], enabled: Bool) {
        let low = lowOnBattery
        let wanted = !held && enabled && !working.isEmpty && !low && isSetUp()
        if !wanted {
            foundOff = false
        }
        guard wanted != holding else { return }
        if wanted {
            // Off already, by you: nothing to switch, and nothing to switch back on after.
            if !foundOff, sleepDisabled() {
                foundOff = true
                Diagnostics.log("lid: sleep's already off, left as it is")
                return
            }
            if foundOff {
                return
            }
        }
        set(wanted)
        if !wanted, low, !holding {
            sleepNow()
        }
    }

    func release() {
        if holding {
            set(false)
        }
    }

    /// Sleep was switched back on another way (as root, the rule being taken away): nothing left to do.
    func forget() {
        holding = false
        defaults.set(false, forKey: Self.holdingKey)
        guardExit(false)
    }

    private func set(_ disable: Bool) {
        // Remembered before pmset runs: if this copy is killed meanwhile, the next one puts sleep back on.
        if disable {
            defaults.set(true, forKey: Self.holdingKey)
        }
        guard run(disable) else {
            Diagnostics.log("lid: pmset didn't switch sleep \(disable ? "off" : "on")")
            if disable {
                defaults.set(false, forKey: Self.holdingKey)
            }
            return
        }
        holding = disable
        defaults.set(disable, forKey: Self.holdingKey)
        guardExit(disable)
        Diagnostics.log(disable ? "lid: sleep off, agents keep working with the lid closed" : "lid: sleep back on")
    }

    // MARK: The watcher

    /// Which copy has sleep off: the watcher only switches it on if that's still the one it watched.
    nonisolated static var holderFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? Environment.home.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgentBuddy/lid-holder")
    }

    private static var watcher: pid_t = 0

    /// What the watcher runs once the copy it watches is gone: sleep back on.
    nonisolated static let switchOn = ["/usr/bin/sudo", "-n", "/usr/bin/pmset", "-a", "disablesleep", "0"]

    static func exitGuard(_ on: Bool) {
        if watcher > 0 {
            kill(watcher, SIGTERM)
            watcher = 0
        }
        let file = holderFile
        guard on else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        let pid = getpid()
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "\(pid)".write(to: file, atomically: true, encoding: .utf8)
        watcher = spawnWatcher(watching: pid, holder: file, then: switchOn) ?? 0
    }

    /// A shell, in a session of its own so it outlives this copy, that waits for `pid` to be gone, then (if the
    /// holder file still names it) runs `command` and removes the file. Its pid, or nil if it didn't start.
    nonisolated static func spawnWatcher(watching pid: pid_t, holder: URL, then command: [String]) -> pid_t? {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 2; done
            [ "$(/bin/cat "$2" 2>/dev/null)" = "$1" ] || exit 0
            shift 2
            "$@" && /bin/rm -f "$0"
            """
        // "$0" is the holder file once shifted: passed again first, so `rm` knows it.
        let arguments = ["/bin/sh", "-c", script, holder.path, "\(pid)", holder.path] + command
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", descriptor == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var child: pid_t = 0
        guard posix_spawn(&child, "/bin/sh", &actions, &attributes, argv, environ) == 0 else { return nil }
        // Reaped when it ends, killed or done, so it doesn't linger as a zombie.
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            waitpid(child, &status, 0)
        }
        return child
    }

    /// `pmset -g`: whether SleepDisabled is 1.
    nonisolated static func sleepDisabledNow() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").contains { line in
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            return words.count >= 2 && words[0] == "SleepDisabled" && words[1] == "1"
        }
    }

    /// `pmset sleepnow` if the lid's closed (IOPMrootDomain's AppleClamshellState): no root needed.
    nonisolated static func sleepIfLidClosed() {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return }
        defer { IOObjectRelease(root) }
        let closed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool ?? false
        guard closed else { return }
        Diagnostics.log("lid: low on battery with the lid closed: sleeping now")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["sleepnow"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    /// `sudo -n pmset -a disablesleep 1|0`, as the rule allows: never asks for a password.
    nonisolated static func pmset(_ disable: Bool) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", disable ? "1" : "0"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    nonisolated static func powerSource() -> (percent: Int, onAdapter: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            let state = description[kIOPSPowerSourceStateKey] as? String
            return (current * 100 / maximum, state == kIOPSACPowerValue)
        }
        return nil
    }

    /// The rule: just those two commands, for this user, without a password.
    nonisolated static func rule(user: String) -> String {
        "# Agent Buddy: switch sleep off while agents work with the lid closed, and on again.\n"
            + "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0\n"
    }
}

/// Rules that let Agent Buddy run a command or two as root without asking:
/// checked with visudo, then put in place with your admin password, once.
enum AdminRule {
    /// Whether visudo finds a rule file well formed.
    nonisolated static func check(_ path: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/visudo")
        process.arguments = ["-c", "-f", path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// A shell command as root, macOS asking for an admin password. Nil when it worked.
    nonisolated static func administrator(_ command: String) -> String? {
        let script = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "osascript couldn't start." }
        let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return nil }
        return said.contains("-128") ? "Cancelled." : "It wasn't set up: \(said.trimmingCharacters(in: .whitespacesAndNewlines))"
    }
}

/// While agents work, a line under your name on the lock screen: macOS's own
/// lock screen message (System Settings ▸ Lock Screen ▸ Show message when
/// locked), naming the agents at work. A message of yours stays, under it, and is
/// put back as it was when they're done, when Agent Buddy quits, or (if a copy
/// quit without) at the next launch. The message is the system's, so writing it
/// takes root: a small helper, set up once with your admin password, that writes
/// that message and nothing else.
@MainActor
final class LockMessage {
    nonisolated static let helperPath = "/Library/PrivilegedHelperTools/agent-buddy-lock-message"
    nonisolated static let rulePath = "/etc/sudoers.d/agent-buddy-lock-message"
    nonisolated static let holdingKey = "lockMessage.holding"
    nonisolated static let originalKey = "lockMessage.original"

    /// Writes the message (nil: none); whether it did (replaced in the self-test).
    var write: (_ text: String?) -> Bool = LockMessage.helper
    /// The message there now: yours, before Agent Buddy's goes up.
    var current: () -> String? = LockMessage.read
    var isSetUp: () -> Bool = { LockMessage.installed }
    /// Agent Buddy's lines up now; nil, none.
    private(set) var shown: String?
    /// While the helper's being taken away: nothing goes up, so nothing's left up with no helper to take it down.
    var held = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// At launch: yours back, if a copy that quit unexpectedly left Agent Buddy's up.
    func recover() {
        guard defaults.bool(forKey: Self.holdingKey) else { return }
        Diagnostics.log("lock message: putting yours back, left by the last run")
        if write(defaults.string(forKey: Self.originalKey)) {
            defaults.set(false, forKey: Self.holdingKey)
            defaults.removeObject(forKey: Self.originalKey)
        }
    }

    /// Yours to put back, if Agent Buddy's lines are still up (taking them down failed); nil, nothing to put back.
    var leftUp: String?? {
        defaults.bool(forKey: Self.holdingKey) ? .some(defaults.string(forKey: Self.originalKey)) : nil
    }

    /// Yours was put back another way (as root, the helper being taken away): nothing left to do.
    func forget() {
        defaults.set(false, forKey: Self.holdingKey)
        defaults.removeObject(forKey: Self.originalKey)
        shown = nil
    }

    /// Agent Buddy's lines under your name; nil takes them away, yours back as it was.
    func show(_ text: String?) {
        let text = held ? nil : text.flatMap { $0.isEmpty ? nil : $0 }
        guard text != shown else { return }
        if let text {
            guard isSetUp() else { return }
            if !defaults.bool(forKey: Self.holdingKey) {
                defaults.set(current(), forKey: Self.originalKey)
                defaults.set(true, forKey: Self.holdingKey)
            }
            guard write([text, defaults.string(forKey: Self.originalKey)].compactMap { $0 }.joined(separator: "\n")) else {
                Diagnostics.log("lock message: the helper didn't write it")
                return
            }
            shown = text
            Diagnostics.log("lock message: \(text.prefix { $0 != "\n" })")
        } else {
            guard defaults.bool(forKey: Self.holdingKey) else {
                shown = nil
                return
            }
            guard write(defaults.string(forKey: Self.originalKey)) else {
                Diagnostics.log("lock message: the helper didn't put yours back")
                return
            }
            defaults.set(false, forKey: Self.holdingKey)
            defaults.removeObject(forKey: Self.originalKey)
            shown = nil
            Diagnostics.log("lock message: taken away")
        }
    }

    /// How many jobs each agent has at work, then whether the Mac's kept awake for them.
    static func text(_ working: [WorkingSession], awake: String?) -> String? {
        guard let jobs = WorkingSession.jobs(working) else { return nil }
        return ["Agent Buddy: \(jobs)", awake].compactMap { $0 }.joined(separator: "\n")
    }

    nonisolated static var installed: Bool {
        FileManager.default.fileExists(atPath: rulePath) && FileManager.default.isExecutableFile(atPath: helperPath)
    }

    /// `sudo -n` the helper, as the rule allows: never asks for a password.
    nonisolated static func helper(_ text: String?) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", helperPath] + (text.map { [$0] } ?? [])
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// The lock screen message now, as System Settings has it; nil, none. Read
    /// through cfprefsd, not `defaults read`, which prints "·" as "\267".
    nonisolated static func read() -> String? {
        let domain = "com.apple.loginwindow" as CFString
        CFPreferencesSynchronize(domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        let text = CFPreferencesCopyValue("LoginwindowText" as CFString, domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost) as? String
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The helper: one argument sets the message, none takes it away; nothing else.
    nonisolated static let script = """
        #!/bin/sh
        # Agent Buddy: the message under your name on the lock screen (System Settings >
        # Lock Screen > Show message when locked). One argument sets it, none takes it
        # away. It writes nothing else.
        domain=/Library/Preferences/com.apple.loginwindow
        case "$#" in
          0) /usr/bin/defaults delete "$domain" LoginwindowText 2>/dev/null; exit 0 ;;
          1) exec /usr/bin/defaults write "$domain" LoginwindowText -string "$1" ;;
          *) exit 64 ;;
        esac

        """

    /// The rule: just the helper, for this user, without a password.
    nonisolated static func rule(user: String) -> String {
        "# Agent Buddy: the agents at work under your name on the lock screen, and gone after.\n"
            + "\(user) ALL=(root) NOPASSWD: \(helperPath)\n"
    }
}

/// Keeping agents working, set up once with your admin password: the lid's rule
/// (sleep off while they work) and the lock message's helper and rule, together.
enum KeepWorking {
    nonisolated static var isSetUp: Bool {
        FileManager.default.fileExists(atPath: LidKeeper.rulePath) && LockMessage.installed
    }

    /// A user name as macOS makes them: safe in a sudoers rule as it is.
    nonisolated static func plainName(_ user: String) -> Bool {
        !user.isEmpty && !user.hasPrefix("-") && user.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    /// Text for a root shell without quoting: base64, decoded there.
    nonisolated static func decoded(_ text: String) -> String {
        "$(echo \(Data(text.utf8).base64EncodedString()) | /usr/bin/base64 -D)"
    }

    /// The root command that sets it up: every file written by root, in a folder only root can write,
    /// checked with visudo there, then put in place. Nothing a program of yours could change in between.
    nonisolated static func setUpCommand(user: String) -> String {
        let folder = (LockMessage.helperPath as NSString).deletingLastPathComponent
        func file(_ name: String, _ text: String) -> String {
            "echo \(Data(text.utf8).base64EncodedString()) | /usr/bin/base64 -D > \"$d/\(name)\""
        }
        return [
            "d=$(/usr/bin/mktemp -d /tmp/agent-buddy-setup.XXXXXXXX)",
            "trap '/bin/rm -rf \"$d\"' EXIT",
            file("sleep", LidKeeper.rule(user: user)),
            file("helper", LockMessage.script),
            file("lock", LockMessage.rule(user: user)),
            "/usr/sbin/visudo -c -q -f \"$d/sleep\"",
            "/usr/sbin/visudo -c -q -f \"$d/lock\"",
            "{ [ -d '\(folder)' ] || /usr/bin/install -d -m 0755 -o root -g wheel '\(folder)'; }",
            "/usr/bin/install -m 0440 -o root -g wheel \"$d/sleep\" '\(LidKeeper.rulePath)'",
            "/usr/bin/install -m 0755 -o root -g wheel \"$d/helper\" '\(LockMessage.helperPath)'",
            "/usr/bin/install -m 0440 -o root -g wheel \"$d/lock\" '\(LockMessage.rulePath)'",
        ].joined(separator: " && ")
    }

    /// Puts it in place (macOS asks for an admin password). Nil when it worked, else why not.
    nonisolated static func setUp(user: String = NSUserName()) -> String? {
        guard plainName(user) else { return "Your user name has characters a sudoers rule can't take, so nothing was set up." }
        // Checked here first too, for a clear answer before the password's asked.
        let draft = FileManager.default.temporaryDirectory.appendingPathComponent("agent-buddy-rule-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: draft) }
        for rule in [LidKeeper.rule(user: user), LockMessage.rule(user: user)] {
            guard (try? rule.write(to: draft, atomically: true, encoding: .utf8)) != nil, AdminRule.check(draft.path) else {
                return "The rules didn't pass visudo's check, so nothing was set up."
            }
        }
        return AdminRule.administrator(setUpCommand(user: user))
    }

    /// The root command that takes it away: sleep back on and your message back first, as root, if Agent
    /// Buddy still had them, so nothing's left with no rule to undo it.
    /// - Parameters:
    ///   - sleep: switch sleep back on (Agent Buddy had it off).
    ///   - message: your lock screen message to put back (nil: nothing to put back; `.some(nil)`: none).
    nonisolated static func removeCommand(sleep: Bool, message: String??) -> String {
        var steps: [String] = []
        if sleep {
            steps.append("/usr/bin/pmset -a disablesleep 0")
        }
        if let message {
            let domain = "/Library/Preferences/com.apple.loginwindow"
            steps.append(message.map { "/usr/bin/defaults write \(domain) LoginwindowText -string \"\(decoded($0))\"" }
                         ?? "{ /usr/bin/defaults delete \(domain) LoginwindowText 2>/dev/null; true; }")
        }
        steps.append("/bin/rm -f '\(LidKeeper.rulePath)' '\(LockMessage.rulePath)' '\(LockMessage.helperPath)'")
        return steps.joined(separator: "; ")
    }

    /// Takes them away again (macOS asks for an admin password). Nil when it worked, else why not.
    nonisolated static func remove(sleep: Bool, message: String??) -> String? {
        AdminRule.administrator(removeCommand(sleep: sleep, message: message))
    }
}

/// While the Mac is locked, a notification lists the agents at work, so the
/// lock screen shows them. It changes as agents start and stop, and goes when
/// the Mac is unlocked.
@MainActor
final class LockScreenStatus {
    static let id = "agents-working"
    /// How long macOS takes, after the lock or the screen coming back on while locked, to show its lock screen.
    /// A note that arrives before then, while the screen is still off, is muted and left off the lock screen:
    /// on some Macs ⌃⌘Q turns the screen off for half a second before the lock screen comes up.
    static let settle: TimeInterval = 2

    private let post: (_ id: String, _ title: String, _ body: String) -> Void
    private let remove: (_ ids: [String]) -> Void
    private var locked = false
    private var screenOff = false
    /// The lock screen is up and showing: a note posted now is seen.
    private var showing = false
    /// Each wait for the lock screen bumps it, so only the latest one posts.
    private var waits = 0
    private var working: [WorkingSession] = []
    private var shown: [String] = []
    private var observers: [NSObjectProtocol] = []
    var enabled: () -> Bool = { true }
    /// A line above the agents, as the Mac is kept awake for them ("…lid closed too"); nil, none.
    var tag: () -> String? = { nil }
    /// Runs the post once the lock screen's up; the self-test runs it when it likes.
    var later: (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Void = { delay, work in
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            work()
        }
    }

    init(notifier: Notifier) {
        post = { [weak notifier] id, title, body in
            Diagnostics.log("lock screen: \(title)")
            // Out with the one already there, so this one shows anew rather than updating one macOS kept quiet.
            notifier?.removeDelivered([id])
            notifier?.postStatus(id: id, title: title, body: body)
        }
        remove = { [weak notifier] ids in
            Diagnostics.log("lock screen: cleared")
            notifier?.removeDelivered(ids)
        }
    }

    /// For the self-test: what it posts and removes, without notifications.
    init(post: @escaping (String, String, String) -> Void, remove: @escaping ([String]) -> Void) {
        self.post = post
        self.remove = remove
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        for (name, value) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    Diagnostics.log(value ? "screen locked" : "screen unlocked")
                    self?.setLocked(value)
                }
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screenSlept() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screenWoke() }
        })
    }

    func update(_ working: [WorkingSession]) {
        self.working = working
        refresh()
    }

    /// For the self-test too.
    func setLocked(_ value: Bool) {
        locked = value
        showing = false
        if value {
            awaitLockScreen()
        } else {
            waits += 1
            refresh()
        }
    }

    func screenSlept() {
        screenOff = true
        showing = false
        waits += 1
    }

    func screenWoke() {
        screenOff = false
        if locked {
            Diagnostics.log("screen on, locked")
            awaitLockScreen()
        }
    }

    /// Posts once the lock screen's had time to come up, afresh: one posted while the screen was off sits muted.
    private func awaitLockScreen() {
        waits += 1
        let wait = waits
        later(Self.settle) { [weak self] in
            guard let self, wait == self.waits, self.locked, !self.screenOff else { return }
            self.showing = true
            self.refresh(afresh: true)
        }
    }

    private func refresh(afresh: Bool = false) {
        let ids = working.map(\.id)
        if locked && enabled() && !working.isEmpty {
            // Not yet up (or the screen's off): it's posted when it is.
            guard showing else { return }
            // The same agents still at work: leave it as it is, rather than alert again.
            guard afresh || ids != shown else { return }
            shown = ids
            post(Self.id, Self.title(working), [tag(), Self.body(working, now: Date())].compactMap { $0 }.joined(separator: "\n"))
        } else if !shown.isEmpty {
            shown = []
            remove([Self.id])
        }
    }

    static func title(_ working: [WorkingSession]) -> String {
        working.count == 1 ? "\(working[0].agent.clientName) is working" : "\(working.count) agents are working"
    }

    /// Per agent: who and where, since when, then what it's working on.
    static func body(_ working: [WorkingSession], now: Date) -> String {
        working.map { session in
            let line = "\(session.label) · since \(Format.clock(session.since, now: now))"
            return session.work.map { "\(line)\n\u{201C}\($0)\u{201D}" } ?? line
        }
        .joined(separator: "\n")
    }
}
