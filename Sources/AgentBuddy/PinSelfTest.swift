import AgentBuddyCore
import AppKit

/// `AgentBuddy --selftest-pins`: agent windows pinned to their session's
/// window, as the app in front changes (said by the test, not read): shown
/// with that window, hidden while another is in front, tabs kept together.
/// The windows are all but transparent, in a corner of the screen.
@MainActor
enum PinSelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }

        print("Which window a pinned agent window goes with")
        let code = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        func vscode(_ uri: String) -> SessionPlace {
            SessionPlace(appName: "VS Code", appURL: code, bundleID: "com.microsoft.VSCode",
                         move: .editorWindow(cli: nil, folderURI: uri, conversation: nil), exact: true, detail: "")
        }
        let zed = SessionPlace(appName: "Zed", appURL: URL(fileURLWithPath: "/Applications/Zed.app"), bundleID: "dev.zed.Zed",
                               move: .zed(URL(fileURLWithPath: "/Users/someone/notes")), exact: true, detail: "")
        let terminal = SessionPlace(appName: "Terminal", appURL: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                    bundleID: "com.apple.Terminal", move: .terminalTab(tty: "/dev/ttys001"), exact: true, detail: "")
        check(WindowPins.windowName(of: vscode("file:///Users/someone/head_show")) == "head_show", "VS Code's folder: its name")
        check(WindowPins.windowName(of: vscode("vscode-remote://ssh-remote%2Bgpu/home/someone/score")) == "score",
              "a folder on a server: its name")
        check(WindowPins.windowName(of: vscode("file:///Users/someone/my%20thesis")) == "my thesis", "a name with a space")
        check(WindowPins.windowName(of: vscode("file:///Users/someone/thesis.code-workspace")) == "thesis",
              "a workspace: its name, as the title says it")
        check(WindowPins.windowName(of: zed) == "notes", "Zed's project")
        check(WindowPins.windowName(of: terminal) == nil, "a terminal's tab: no name to go by")

        check(WindowPins.matches("main.swift \u{2014} head_show \u{2014} Visual Studio Code", name: "head_show", host: nil),
              "its folder's window")
        check(!WindowPins.matches("main.swift \u{2014} website \u{2014} Visual Studio Code", name: "head_show", host: nil),
              "another folder's window")
        check(WindowPins.matches("07.tex \u{2014} score [SSH: gpu] \u{2014} Visual Studio Code", name: "score", host: "gpu"),
              "its folder on its server")
        check(!WindowPins.matches("07.tex \u{2014} score [SSH: gpu] \u{2014} Visual Studio Code", name: "score", host: nil),
              "a folder of the same name on a server, for a session on this Mac")
        check(WindowPins.matches(nil, name: "head_show", host: nil), "no title to read (no Accessibility): the app will do")
        check(WindowPins.matches("anything", name: nil, host: nil), "no name to go by: the app will do")

        print("Shown and hidden as the app in front changes")
        func window(_ title: String) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 140), styleMask: [.titled, .closable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = title
            window.isReleasedWhenClosed = false
            window.alphaValue = 0.01
            window.setFrameOrigin(NSPoint(x: 4, y: 4))
            return window
        }
        let first = window("A"), second = window("B"), third = window("C"), lone = window("D")
        defer { [first, second, third, lone].forEach { $0.close() } }
        first.orderFront(nil)
        first.addTabbedWindow(second, ordered: .above)
        second.orderFront(nil)
        third.orderFront(nil)
        lone.orderFront(nil)
        settle()
        let pins = WindowPins(live: false)
        var thirdGone = false
        pins.pin(first) { (.found(vscode("file:///Users/someone/head_show")), nil) }
        pins.pin(second) { (.found(vscode("file:///Users/someone/head_show")), nil) }
        pins.pin(third) { thirdGone ? nil : (.found(zed), nil) }
        pins.pin(lone) { (.closed("not open"), nil) }
        func front(_ bundleID: String?, _ title: String? = nil, mine: Bool = false) {
            pins.apply(WindowPins.Front(bundleID: bundleID, mine: mine, title: { title }))
            settle()
        }
        let tabs = { first.tabGroup?.windows.map(\.title) ?? [] }

        front("com.apple.Safari", "Apple")
        check(!first.isVisible && !second.isVisible && !third.isVisible, "another app in front: they're out of sight")
        check(pins.isHidden(first) && pins.isHidden(second), "…kept, to come back")
        check(lone.isVisible && lone.level == .floating, "one whose session's window is open nowhere: still above the others")
        check(!lone.collectionBehavior.contains(.canJoinAllSpaces), "…on its own Space, not every Space")
        check(first.collectionBehavior.contains(.canJoinAllSpaces), "one whose window is open: free to follow it to its Space")

        front("com.microsoft.VSCode", "main.swift \u{2014} head_show \u{2014} Visual Studio Code")
        check(first.isVisible && second.isVisible && !third.isVisible, "its VS Code window in front: back, the other still hidden")
        check(tabs() == ["A", "B"] && first.tabGroup?.selectedWindow === second, "…as the same tabs, the same one in front")

        front("com.microsoft.VSCode", "index.ts \u{2014} website \u{2014} Visual Studio Code")
        check(!first.isVisible && !second.isVisible, "another VS Code window in front: hidden again")

        front(nil, mine: true)
        check(!first.isVisible, "Agent Buddy in front (its panel): left as it was")

        second.orderFront(nil)
        front(nil, mine: true)
        check(first.isVisible && second.isVisible && tabs() == ["A", "B"], "a tab opened again from the panel: its tabs with it")

        front("dev.zed.Zed", "notes \u{2014} plan.md")
        check(third.isVisible && !first.isVisible, "its Zed project in front: shown, VS Code's hidden")

        front("com.microsoft.VSCode", nil)
        check(first.isVisible && second.isVisible && !third.isVisible, "no title to read: VS Code in front will do")
        check(tabs() == ["A", "B"], "…still as tabs")

        pins.unpin(third)
        settle()
        check(third.isVisible && !pins.isPinned(third), "unpinned while hidden: back")

        pins.pin(third) { thirdGone ? nil : (.found(zed), nil) }
        thirdGone = true
        front("com.apple.Safari", "Apple")
        check(!pins.isPinned(third) && third.isVisible, "its session's window gone: let go, and left where it is")

        var secondGone = false
        pins.unpin(second)
        pins.pin(second) { secondGone ? nil : (.found(vscode("file:///Users/someone/head_show")), nil) }
        front("com.apple.Safari", "Apple")
        check(!first.isVisible && !second.isVisible, "hidden again, as tabs")
        secondGone = true
        pins.unpin(first)
        front("com.apple.Safari", "Apple")
        check(first.isVisible && second.isVisible && !pins.isHidden(second), "let go of while hidden: back where they were")

        pins.pin(first) { (.found(vscode("file:///Users/someone/head_show")), nil) }
        pins.pin(second) { (.found(vscode("file:///Users/someone/head_show")), nil) }
        front("com.apple.Safari", "Apple")
        pins.reveal(first)
        settle()
        check(first.isVisible && second.isVisible && tabs() == ["A", "B"], "brought back to change its pin: with its tabs")

        print(failures == 0 ? "All pin checks passed." : "\(failures) pin check(s) failed.")
        return failures == 0 ? 0 : 1
    }
}
