import AgentBuddyCore
import AppKit
import SwiftUI

/// `AgentBuddy --selftest-new-session [PNG]`: new sessions' agent windows, off
/// screen: what their first prompt would run, and a new Codex session taking
/// the id Codex says (from a stand-in's output: nothing is sent to an agent).
/// With PNG, pictures of a new session's window and of the New Session window,
/// from sample folders.
@MainActor
enum NewSessionSelfTest {
    static func run(image: URL?) -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        func wait(_ seconds: Double, until done: () -> Bool) {
            let deadline = Date().addingTimeInterval(seconds)
            while !done(), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ab-new-session-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = SessionDetailsController()
        controller.offscreen = true

        print("A new Claude Code session's window")
        let claudeKey = controller.showNew(agent: .claude, host: nil, folder: folder.path)
        guard let claude = controller.open(claudeKey) else {
            check(false, "its window opens")
            return 1
        }
        wait(0.6) { false }
        let details = claude.details
        check(details.fresh?.folder == folder.path && details.history == nil && details.problem == nil && !details.loading,
              "nothing to read before its first prompt, and no problem said")
        check(details.title == "New session" && details.facts.hasSuffix("\(folder.lastPathComponent) \u{00B7} new session"),
              "it says what it is: \(details.title); \(details.facts)")
        check(UUID(uuidString: details.sessionID) != nil, "Claude Code is to take an id of its own: \(details.sessionID)")
        if case .success(let plan)? = details.sendPlan {
            check(Array(plan.arguments.prefix(3)) == ["-p", "--session-id", details.sessionID] && plan.folder == folder.path,
                  "its first prompt begins it, in that folder: claude \(plan.arguments.prefix(3).joined(separator: " "))")
        } else {
            check(false, "a prompt can be sent from it: \(String(describing: details.sendPlan))")
        }
        check(details.folder == folder.path, "a new session beside it begins in the same folder")
        details.composing.options = PromptSender.Options(model: "opus", effort: "high", mode: "auto")
        let besideKey = controller.showNew(agent: .claude, host: nil, folder: folder.path, like: details)
        let beside = controller.open(besideKey)?.details.sendRequest("\u{2026}")
        check(beside?.permissionMode == "auto" && beside?.model == "opus" && beside?.effort == "high" && beside?.isNew == true,
              "opened from a window (\u{2318}N), it begins as that window's box would send: \(beside?.permissionMode ?? "-"), \(beside?.model ?? "-")")
        controller.open(besideKey)?.window.close()
        details.composing.options = PromptSender.Options()
        if let image {
            write(claude.window, to: image.deletingPathExtension().appendingPathExtension("window.png"))
        }

        print("A new Codex session's window, taking the id Codex says")
        let codexKey = controller.showNew(agent: .codex, host: nil, folder: folder.path)
        guard let codex = controller.open(codexKey) else {
            check(false, "its window opens")
            return 1
        }
        let fresh = codex.details
        check(fresh.sessionID.hasPrefix("new-"), "until Codex names it, a stand-in id: \(fresh.sessionID)")
        if case .success(let plan)? = fresh.sendPlan {
            check(plan.arguments.first == "exec" && !plan.arguments.contains("resume") && plan.arguments.last == "-",
                  "its first prompt: codex exec, a thread of its own")
        } else {
            check(false, "a prompt can be sent from it")
        }
        // As if Codex had begun: its output's first line names the thread.
        let output = folder.appendingPathComponent("codex-output.log")
        try? """
        {"type":"thread.started","thread_id":"th-selftest-1"}
        {"type":"turn.started"}
        {"type":"turn.completed","usage":{}}
        {"hs_exit":0}

        """.write(to: output, atomically: true, encoding: .utf8)
        fresh.didStart(.success(PromptSender.Started(agent: .codex, host: nil, pid: Int32.max, log: output.path, at: Date())),
                       prompt: "Begin the proof", attached: nil, fromBox: false, onSent: nil)
        check(fresh.fresh?.started == true && fresh.title == "Begin the proof", "sent: begun, the prompt shown as its name")
        let named = "codex||th-selftest-1"
        wait(5) { fresh.key == named }
        check(fresh.key == named && fresh.sessionID == "th-selftest-1", "it takes Codex's id: \(fresh.key)")
        check(controller.open(named)?.window === codex.window && controller.open(codexKey) == nil, "the same window, under its new key")
        let next = fresh.sessionRequest("And then")
        check(next?.isNew == false && next?.sessionID == "th-selftest-1", "its next prompt resumes the session")

        print("A branch of a session")
        for agent in [Agent.claude, .codex] {
            var known = SessionHistory(agent: agent, sessionID: "parent-\(agent.rawValue)", title: "Plan the migration", cwd: folder.path, client: "cli",
                                       turns: [PromptTurn(id: "t1", text: "Plan the migration", askedAt: Date().addingTimeInterval(-600), parent: nil,
                                                          answer: "Here's the plan.", endedAt: Date().addingTimeInterval(-500), outcome: .completed)])
            known.permissionMode = agent == .claude ? "acceptEdits" : nil
            known.model = agent == .claude ? "opus" : "gpt-6"
            let parent = SessionDetails(preview: known, info: WindowInfo(title: nil, project: nil, path: nil, finished: []), host: nil,
                                        place: .closed("Not open"))
            var ended = known.turns[0]
            check(!parent.canBranch(at: ended), "\(agent.clientName): a turn whose log doesn't say where can't be branched from")
            ended.branchPoint = "point-1"
            var running = ended
            running.endedAt = nil
            check(parent.canBranch(at: ended) && !parent.canBranch(at: running), "\(agent.clientName): an ended turn can, one still at work can't")
            // A branch made by its first prompt (Codex's, when it can't be made at once).
            guard parent.canBranch, let branchKey = controller.showBranch(of: parent, forkingCodex: false),
                  let branched = controller.open(branchKey)?.details else {
                check(false, "\(agent.clientName): a branch's window opens")
                continue
            }
            check(branched.title == "Branch of Plan the migration" && branched.facts.hasSuffix("\u{00B7} branch") && branched.stillUnnamed,
                  "\(agent.clientName): its window says what it's a branch of: \(branched.title)")
            check(branched.history == nil && branched.shownHistory?.turns.map(\.id) == ["t1"] && branched.latestID == "t1",
                  "\(agent.clientName): it shows the history it takes, the last prompt open, until its own log has it")
            if let namedKey = controller.showBranch(of: parent, name: "  Try the cache  ", forkingCodex: false),
               let namedBranch = controller.open(namedKey)?.details {
                if let image, agent == .claude, let window = controller.open(namedKey)?.window {
                    wait(0.8) { false }
                    write(window, to: image.deletingPathExtension().appendingPathExtension("branch.png"))
                }
                var carried = false
                if case .success(let plan)? = namedBranch.sendPlan {
                    carried = agent == .codex || plan.arguments.suffix(2) == ["--name", "Try the cache"]
                }
                check(namedBranch.title == "Try the cache" && namedBranch.fresh?.branchOf?.name == "Try the cache" && carried,
                      "\(agent.clientName): a branch named as it's made: its window's title\(agent == .claude ? ", and Claude Code's --name" : "")")
                controller.open(namedKey)?.window.close()
            } else {
                check(false, "\(agent.clientName): a named branch's window opens")
            }
            if case .success(let plan)? = branched.sendPlan {
                let forks = agent == .claude
                    ? Array(plan.arguments.prefix(4)) == ["-p", "--resume", "parent-claude", "--fork-session"] && plan.arguments.contains("acceptEdits")
                    : Array(plan.arguments.prefix(2)) == ["exec", "fork"] && plan.arguments.suffix(2) == ["parent-codex", "-"]
                check(forks && plan.arguments.contains(known.model ?? "-") && plan.folder == folder.path,
                      "\(agent.clientName): its first prompt forks the session, as its box would send it (its mode and model)")
            } else {
                check(false, "\(agent.clientName): a prompt can be sent from it")
            }
            // As if the agent had begun the branch: its first line names it.
            let said = folder.appendingPathComponent("branch-\(agent.rawValue).log")
            let first = agent == .claude ? #"{"type":"system","subtype":"init","session_id":"b0b0-claude"}"# : #"{"type":"thread.started","thread_id":"b0b0-codex"}"#
            try? (first + "\n{\"hs_exit\":0}\n").write(to: said, atomically: true, encoding: .utf8)
            branched.didStart(.success(PromptSender.Started(agent: agent, host: nil, pid: Int32.max, log: said.path, at: Date())),
                              prompt: "Do it the other way", attached: nil, fromBox: false, onSent: nil)
            let named = "\(agent.rawValue)||b0b0-\(agent.rawValue)"
            wait(5) { branched.key == named }
            let next = branched.sessionRequest("And then")
            check(branched.key == named && controller.open(named) != nil && next?.fork == false && next?.name == nil
                  && next?.sessionID == "b0b0-\(agent.rawValue)",
                  "\(agent.clientName): it takes the branch's id; its next prompt goes to the branch: \(branched.key)")
            controller.open(named)?.window.close()
        }

        print("Naming a branch")
        check(SessionDetailsController.suggestedName(for: "Plan the migration") == "Branch of Plan the migration"
              && SessionDetailsController.suggestedName(for: String(repeating: "x", count: 90)).count == 70,
              "the name it suggests: what it's a branch of, kept short")
        print("Send Now, for a prompt waiting")
        // A window whose folder isn't there: what it sends goes nowhere (nothing reaches an agent).
        let nowKey = controller.showNew(agent: .claude, host: nil, folder: "/nonexistent/ab-send-now-\(getpid())")
        guard let waiting = controller.open(nowKey)?.details else {
            check(false, "its window opens")
            return 1
        }
        // As if a prompt sent from here were under way: a stand-in process.
        let standIn = Process()
        standIn.executableURL = URL(fileURLWithPath: "/bin/sleep")
        standIn.arguments = ["30"]
        try? standIn.run()
        let underWay = folder.appendingPathComponent("under-way.log")
        FileManager.default.createFile(atPath: underWay.path, contents: nil)
        waiting.didStart(.success(PromptSender.Started(agent: .claude, host: nil, pid: standIn.processIdentifier, log: underWay.path, at: Date())),
                         prompt: "Plot the conversion rates", attached: nil, fromBox: false, onSent: nil)
        waiting.previewQueued(["Then the daily plots", "And the README"])
        check(waiting.canSendNow && waiting.queued.count == 2, "a prompt sent from here is under way, two wait: Send Now is there")
        if let second = waiting.queued.last?.id {
            waiting.sendNow(second)
        }
        check(waiting.queued.first?.typed == "And the README", "the one chosen goes first, before the other waiting")
        wait(6) { waiting.queued.count == 1 && !standIn.isRunning && waiting.sent != nil }
        check(!standIn.isRunning, "what was under way is stopped")
        if case .notSent(let why)? = waiting.sent {
            check(why.contains("isn't there") && waiting.queued.map(\.typed) == ["Then the daily plots"],
                  "then the chosen one is sent at once, the other still waiting: \(why.prefix(60))")
        } else {
            check(false, "then the chosen one is sent at once: \(String(describing: waiting.sent))")
        }
        controller.open(nowKey)?.window.close()

        print("A prompt sent from here, found in the session's log")
        let sentAt = Date()
        let sentHere = SessionDetails.PendingPrompt(text: "Check the results in Appendix D", at: sentAt)
        func log(_ text: String, ended: Bool) -> SessionHistory {
            let turn = PromptTurn(id: "t1", text: text, askedAt: sentAt.addingTimeInterval(1), parent: nil,
                                  endedAt: ended ? sentAt.addingTimeInterval(60) : nil, outcome: ended ? .completed : .open)
            return SessionHistory(agent: .claude, sessionID: "s", turns: [turn])
        }
        check(SessionDetails.recorded(sentHere, in: log("Check the results in Appendix D", ended: false)), "its words: found")
        check(SessionDetails.recorded(sentHere, in: log("<ide_selection>The user selected the lines 1 to 400 from 05_cat.tex: Check the results in Appendix D", ended: false)),
              "after a context the log kept with it: found")
        check(!SessionDetails.recorded(sentHere, in: log("<ide_selection>The user selected the lines 1 to 400 from 05_cat.tex: Line 1", ended: false)),
              "words it hasn't, while it's still at work: not yet")
        check(SessionDetails.recorded(sentHere, in: log("<ide_selection>The user selected the lines 1 to 400 from 05_cat.tex: Line 1", ended: true), ended: true),
              "its turn over, a prompt asked since and ended is it, whatever its words")

        print("The New Session window")
        let model = NewSessionModel()
        let now = Date()
        model.preview([
            WorkFolder(path: NSHomeDirectory() + "/Documents/github/agent-buddy", host: nil, agents: [.claude, .codex], lastUsed: now.addingTimeInterval(-300)),
            WorkFolder(path: "/home/me/papers/lindblad", host: "gpu", agents: [.codex], lastUsed: now.addingTimeInterval(-7200)),
            WorkFolder(path: NSHomeDirectory() + "/Documents/notes", host: nil, agents: [.claude], lastUsed: now.addingTimeInterval(-90_000)),
        ], servers: ["gpu"])
        check(model.chosen?.name == "agent-buddy", "the newest folder is chosen first")
        model.filter = "gpu"
        check(model.shown.map(\.name) == ["lindblad"], "the filter finds a server's folders by the server too")
        model.filter = ""
        model.include(WorkFolder(path: "/srv/site", host: "gpu", agents: [.claude], lastUsed: now))
        check(model.chosen?.path == "/srv/site" && model.chosen?.host == "gpu", "a window's own folder, preselected, listed or not")
        if let image {
            model.preview([
                WorkFolder(path: NSHomeDirectory() + "/Documents/github/agent-buddy", host: nil, agents: [.claude, .codex], lastUsed: now.addingTimeInterval(-300)),
                WorkFolder(path: "/home/me/papers/lindblad", host: "gpu", agents: [.codex], lastUsed: now.addingTimeInterval(-7200)),
                WorkFolder(path: NSHomeDirectory() + "/Documents/notes", host: nil, agents: [.claude], lastUsed: now.addingTimeInterval(-90_000)),
            ], servers: ["gpu"])
            let view = NewSessionView(model: model, start: { _, _, _ in }, cancel: {}).displayStyled()
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 520, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentViewController = NSHostingController(rootView: view)
            window.setContentSize(NSSize(width: 520, height: 400))
            window.orderBack(nil)
            wait(0.8) { false }
            write(window, to: image.deletingPathExtension().appendingPathExtension("picker.png"))
            window.orderOut(nil)
        }
        claude.window.close()
        codex.window.close()
        print(failures == 0 ? "New session self-test passed." : "\(failures) new session checks failed.")
        return failures == 0 ? 0 : 1
    }

    private static func write(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("  wrote \(url.path)")
    }
}
