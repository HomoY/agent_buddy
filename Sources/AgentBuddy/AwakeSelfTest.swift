import AppKit
import AgentBuddyCore
import IOKit.pwr_mgt

/// `AgentBuddy --selftest-awake`: holds and lets go of "keep the Mac awake" as
/// the setting does, reading macOS's own list of power assertions to check; and
/// walks the lock screen's list through locking, changes and unlocking.
@MainActor
enum AwakeSelfTest {
    static func run() -> Int32 {
        Diagnostics.quiet = true
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        let now = Date()
        let claude = WorkingSession(agent: .claude, source: nil, sessionID: "s1", name: "Fix it", folder: "/Users/me/head_show",
                                    since: now.addingTimeInterval(-600), lastWork: now)
        let codex = WorkingSession(agent: .codex, source: "gpu", sessionID: "t1", name: "Build", folder: "/home/me/site",
                                   since: now.addingTimeInterval(-60), lastWork: now)

        print("Keeping the Mac awake")
        let keeper = AwakeKeeper()
        keeper.update(working: [claude], enabled: false, display: false)
        check(!keeper.isHolding && mine().isEmpty, "off in Settings: the Mac may sleep")
        keeper.update(working: [claude], enabled: true, display: false)
        var held = mine()
        check(keeper.isHolding, "on, with an agent working: held")
        check(held.contains { $0.type == "PreventUserIdleSystemSleep" && $0.name.contains("Claude Code · head_show") },
              "macOS lists it, naming the agent: \(held.map { "\($0.type): \($0.name)" })")
        check(!held.contains { $0.type == "PreventUserIdleDisplaySleep" }, "the display may still sleep")
        keeper.update(working: [claude, codex], enabled: true, display: true)
        held = mine()
        check(held.contains { $0.type == "PreventUserIdleDisplaySleep" && $0.name.contains("on gpu") }, "with the display on too, and both agents named")
        keeper.update(working: [], enabled: true, display: true)
        check(!keeper.isHolding && mine().isEmpty, "no agent working: let go")

        print("The lock screen's list")
        var posts: [(String, String)] = []
        var removals = 0
        var enabled = true
        var waiting: [() -> Void] = []
        /// macOS's lock screen coming up: every wait that was started runs (only the latest posts).
        func lockScreenUp() { let due = waiting; waiting = []; due.forEach { $0() } }
        let status = LockScreenStatus(post: { _, title, body in posts.append((title, body)) }, remove: { _ in removals += 1 })
        status.enabled = { enabled }
        status.later = { delay, work in
            if delay < 1 { check(false, "waits a moment for the lock screen, not \(delay)s") }
            waiting.append(work)
        }
        status.update([claude])
        check(posts.isEmpty, "unlocked: nothing posted")
        status.setLocked(true)
        check(posts.isEmpty && waiting.count == 1, "just locked, the screen still off: not yet, or macOS mutes it; it waits for the lock screen")
        lockScreenUp()
        check(posts.count == 1 && posts.last?.0 == "Claude Code is working" && posts.last?.1.hasPrefix("Claude Code · head_show · since") == true,
              "the lock screen up: the agent at work, \(posts.last.map { "\($0.0) / \($0.1)" } ?? "none")")
        check(posts.last?.1.hasSuffix("\n\u{201C}Fix it\u{201D}") == true, "and what it's working on")
        status.update([claude])
        check(posts.count == 1, "the same agents: no new alert")
        status.update([claude, codex])
        check(posts.count == 2 && posts.last?.0 == "2 agents are working" && posts.last?.1.contains("Codex · site · on gpu") == true,
              "another starts: the list changes")
        status.update([codex])
        check(posts.count == 3 && posts.last?.0 == "Codex is working", "one finishes: it leaves the list")
        status.screenSlept()
        status.update([claude, codex])
        check(posts.count == 3, "the screen off: nothing posted, macOS would mute it")
        status.screenWoke()
        check(posts.count == 3, "the screen back on: not till the lock screen's up")
        lockScreenUp()
        check(posts.count == 4 && posts.last?.0 == "2 agents are working", "then the agents at work, posted afresh")
        status.screenSlept()
        status.screenWoke()
        lockScreenUp()
        check(posts.count == 5, "the screen off and on again, the same agents: posted afresh, as the one before sat muted")
        status.setLocked(false)
        check(removals == 1, "unlocked: the list goes")
        status.setLocked(true)
        status.screenSlept()
        status.screenWoke()
        lockScreenUp()
        check(posts.count == 6, "locked, the screen blinking off and on as it locks: posted once, \(posts.count - 5) times")
        status.setLocked(false)
        status.setLocked(true)
        status.setLocked(false)
        lockScreenUp()
        check(posts.count == 6, "unlocked before the lock screen came up: nothing posted")
        status.setLocked(true)
        lockScreenUp()
        check(posts.count == 7, "locked again: it's back")
        status.update([])
        check(removals == 3, "no agent working: it goes")
        enabled = false
        status.update([claude])
        check(posts.count == 7, "off in Settings: nothing on the lock screen")

        // With the lid closed: macOS's sleep off while agents work (pmset stood in for: nothing changes here).
        print("With the lid closed")
        let suite = "io.github.homoy.agentbuddy.selftest-lid"
        let scratch = UserDefaults(suiteName: suite) ?? .standard
        scratch.removePersistentDomain(forName: suite)
        defer { scratch.removePersistentDomain(forName: suite) }
        let lid = LidKeeper(defaults: scratch)
        var ran: [Bool] = []
        var battery: (percent: Int, onAdapter: Bool)? = (80, false)
        var setUp = false
        lid.run = { disable in ran.append(disable); return true }
        lid.power = { battery }
        lid.isSetUp = { setUp }
        lid.update(working: [claude], enabled: true)
        check(!lid.holding && ran.isEmpty, "its rule not set up: sleep left as it is")
        setUp = true
        lid.update(working: [claude], enabled: true)
        check(lid.holding && ran == [true] && scratch.bool(forKey: LidKeeper.holdingKey), "an agent working: sleep off, and remembered")
        lid.update(working: [claude, codex], enabled: true)
        check(ran == [true], "more agents: nothing to run again")
        lid.update(working: [], enabled: true)
        check(!lid.holding && ran == [true, false] && !scratch.bool(forKey: LidKeeper.holdingKey), "none working: sleep back on")
        lid.update(working: [claude], enabled: false)
        check(!lid.holding && ran.count == 2, "off in Settings: sleep left on")
        battery = (15, false)
        lid.update(working: [claude], enabled: true)
        check(!lid.holding && lid.lowOnBattery, "below 20% on battery: sleep stays on")
        battery = (15, true)
        lid.update(working: [claude], enabled: true)
        check(lid.holding && !lid.lowOnBattery, "low but on the adapter: sleep off")
        battery = (12, false)
        lid.update(working: [claude], enabled: true)
        check(!lid.holding, "unplugged below 20%: sleep back on")
        battery = nil
        lid.update(working: [claude], enabled: true)
        lid.release()
        check(!lid.holding && ran.last == false, "quitting: sleep back on")
        // A run that quit with sleep off: the next one switches it back on at launch.
        scratch.set(true, forKey: LidKeeper.holdingKey)
        ran = []
        lid.recover()
        check(ran == [false] && !scratch.bool(forKey: LidKeeper.holdingKey), "left off by a crash: switched back on at launch")
        let rule = LidKeeper.rule(user: "someone")
        check(rule.contains("someone ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0")
              && !rule.contains("ALL=(ALL)") && rule.components(separatedBy: "NOPASSWD").count == 2,
              "the rule allows those two commands alone, for this user")
        let draft = FileManager.default.temporaryDirectory.appendingPathComponent("ab-lid-rule-\(UUID().uuidString.prefix(8))")
        try? LidKeeper.rule(user: NSUserName()).write(to: draft, atomically: true, encoding: .utf8)
        check(AdminRule.check(draft.path), "visudo finds the rule well formed")
        try? "nonsense ALL=(\n".write(to: draft, atomically: true, encoding: .utf8)
        check(!AdminRule.check(draft.path), "and a broken one not")
        try? FileManager.default.removeItem(at: draft)
        var tagged: [String] = []
        let tagging = LockScreenStatus(post: { _, _, body in tagged.append(body) }, remove: { _ in })
        tagging.tag = { "Kept awake till they're done, lid closed too" }
        tagging.later = { _, work in work() }
        tagging.update([claude])
        tagging.setLocked(true)
        check(tagged.last?.hasPrefix("Kept awake till they're done, lid closed too\nClaude Code · head_show") == true,
              "the lock screen says the Mac's kept awake, lid closed too, above the agents")

        // Under your name: the lock screen message (its helper stood in for: nothing changes here).
        print("Under your name on the lock screen")
        let messageSuite = "io.github.homoy.agentbuddy.selftest-lockmessage"
        let messages = UserDefaults(suiteName: messageSuite) ?? .standard
        messages.removePersistentDomain(forName: messageSuite)
        defer { messages.removePersistentDomain(forName: messageSuite) }
        var written: [String?] = []
        var yours: String? = "If found, call 555 0100"
        var helperThere = false
        func lockMessage() -> LockMessage {
            let message = LockMessage(defaults: messages)
            message.write = { text in written.append(text); return true }
            message.current = { yours }
            message.isSetUp = { helperThere }
            return message
        }
        let message = lockMessage()
        message.show("Claude Code · head_show is working")
        check(written.isEmpty && message.shown == nil, "the helper not set up: nothing written")
        helperThere = true
        message.show("Claude Code · head_show is working")
        check(written.last == "Claude Code · head_show is working\nIf found, call 555 0100" && message.shown != nil,
              "set up: the agents under your name, your message under them")
        yours = written.last ?? nil
        message.show("Claude Code · head_show is working")
        check(written.count == 1, "the same agents: not written again")
        message.show("2 agents are working: Claude Code · head_show, Codex · site · on gpu")
        check(written.last == "2 agents are working: Claude Code · head_show, Codex · site · on gpu\nIf found, call 555 0100",
              "another starts: the line changes, your message still under it, not the agents' kept as yours")
        message.show(nil)
        check(written.last == "If found, call 555 0100" && message.shown == nil && !messages.bool(forKey: LockMessage.holdingKey),
              "they're done: your message back as it was")
        yours = nil
        message.show("Codex · site · on gpu is working")
        check(written.last == "Codex · site · on gpu is working", "without a message of yours: the agents alone")
        yours = written.last ?? nil
        let afterCrash = lockMessage()
        afterCrash.recover()
        check(written.last == .some(nil) && !messages.bool(forKey: LockMessage.holdingKey),
              "left up by a crash: taken away at launch, none of yours to put back")
        yours = "If found, call 555 0100"
        let removing = lockMessage()
        removing.show("Codex · site · on gpu is working")
        let before = written.count
        removing.held = true
        removing.show(nil)
        removing.show("Codex · site · on gpu is working")
        check(written.count == before + 1 && written.last == "If found, call 555 0100" && removing.shown == nil,
              "the helper being taken away: yours back, and nothing up again meanwhile")
        let one = LockMessage.text([claude], awake: "Kept awake till it's done, lid closed too")
        check(one == "Claude Code · head_show is working\nKept awake till it's done, lid closed too",
              "one agent: who and where, then that the Mac's kept awake")
        let five = LockMessage.text([claude, codex, claude, codex, claude], awake: nil)
        check(five == "5 agents are working: Claude Code · head_show, Codex · site · on gpu, Claude Code · head_show and 2 more",
              "five: the first three named, \(five ?? "none")")
        check(LockMessage.text([], awake: "Kept awake") == nil, "none working: no line")
        let messageRule = LockMessage.rule(user: "someone")
        check(messageRule.contains("someone ALL=(root) NOPASSWD: /Library/PrivilegedHelperTools/agent-buddy-lock-message\n")
              && messageRule.components(separatedBy: "NOPASSWD").count == 2 && !messageRule.contains("ALL=(ALL)"),
              "the rule allows the helper alone, for this user")
        let ruleDraft = FileManager.default.temporaryDirectory.appendingPathComponent("ab-lock-rule-\(UUID().uuidString.prefix(8))")
        try? LockMessage.rule(user: NSUserName()).write(to: ruleDraft, atomically: true, encoding: .utf8)
        check(AdminRule.check(ruleDraft.path), "visudo finds it well formed")
        try? FileManager.default.removeItem(at: ruleDraft)
        // The helper itself, writing a scratch file instead of the lock screen's.
        let scratchPlist = FileManager.default.temporaryDirectory.appendingPathComponent("ab-loginwindow-\(UUID().uuidString.prefix(8))")
        let helperCopy = scratchPlist.appendingPathExtension("sh")
        try? LockMessage.script.replacingOccurrences(of: "domain=/Library/Preferences/com.apple.loginwindow", with: "domain=\(scratchPlist.path)")
            .write(to: helperCopy, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: helperCopy); try? FileManager.default.removeItem(at: scratchPlist.appendingPathExtension("plist")) }
        func runHelper(_ arguments: [String]) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [helperCopy.path] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }
        func scratchMessage() -> String? {
            NSDictionary(contentsOf: scratchPlist.appendingPathExtension("plist"))?["LoginwindowText"] as? String
        }
        check(runHelper(["Claude Code is working\nKept awake"]) == 0 && scratchMessage() == "Claude Code is working\nKept awake",
              "the helper writes the message, two lines and all")
        check(runHelper(["-delete"]) == 0 && scratchMessage() == "-delete", "as text, whatever it starts with")
        check(runHelper(["a", "LoginHook"]) == 64 && scratchMessage() == "-delete", "two arguments: refused, nothing written")
        check(runHelper([]) == 0 && scratchMessage() == nil, "none: the message taken away")
        if let power = LidKeeper.powerSource() {
            check((0...100).contains(power.percent), "this Mac's battery reads: \(power.percent)%, \(power.onAdapter ? "on the adapter" : "on battery")")
        }
        print(failures == 0 ? "Awake self-test passed." : "\(failures) awake checks failed.")
        return failures == 0 ? 0 : 1
    }

    /// This process's power assertions, as `pmset -g assertions` lists them.
    private static func mine() -> [(type: String, name: String)] {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess,
              let byProcess = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }
        let me = NSNumber(value: getpid())
        return (byProcess[me] ?? []).map {
            (type: $0[kIOPMAssertionTypeKey] as? String ?? "", name: $0[kIOPMAssertionNameKey] as? String ?? "")
        }
    }
}
