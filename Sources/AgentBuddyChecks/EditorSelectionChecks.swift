import AgentBuddyCore
import Foundation

/// VS Code's selection, as Agent Buddy's extension there writes it; the
/// extension itself (with a stand-in for VS Code, when node is here) and its package.
func checkEditorSelections() {
    print("VS Code's selection, from Agent Buddy's extension")
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent("ab-selections-\(UUID().uuidString)")
    defer { try? manager.removeItem(at: folder) }
    let code = "/Applications/Visual Studio Code.app"
    check(EditorSelections.latest(appPath: code, in: folder) == nil, "nothing written: the extension isn't there (screen reader mode, or a copy, instead)")
    EditorSelections.startWatching(in: folder)
    check(manager.fileExists(atPath: folder.appendingPathComponent("watching").path), "an agent window open: the extension may write")
    func write(_ name: String, _ json: String) {
        try? json.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let root = code + "/Contents/Resources/app"
    write("selection-a.json", #"{"version":1,"app":"Visual Studio Code","appRoot":"\#(root)","window":"a","focusedAt":100,"text":"old","file":"/Users/me/a.txt","host":null,"name":"a.txt","start":3,"end":3}"#)
    write("selection-b.json", #"{"version":1,"app":"Visual Studio Code","appRoot":"\#(root)","window":"b","workspace":"score","focusedAt":200,"text":"\\begin{lemma}","file":"/home/me/score/05_cat.tex","host":"gpu","name":"05_cat.tex","start":40,"end":41}"#)
    write("selection-c.json", #"{"version":1,"app":"Cursor","appRoot":"/Applications/Cursor.app/Contents/Resources/app","window":"c","focusedAt":300,"text":"cursor's","name":"x.ts"}"#)
    write("selection-d.json", "{not json")
    let latest = EditorSelections.latest(appPath: code, in: folder)
    check(latest?.window == "b" && latest?.host == "gpu" && latest?.lines == 40...41 && latest?.text == "\\begin{lemma}",
          "of several windows, the one last in front: its text, file, server and lines")
    check(EditorSelections.latest(appPath: "/Applications/Cursor.app", in: folder)?.text == "cursor's" && latest?.app == "Visual Studio Code",
          "each editor its own (Cursor's aren't VS Code's); a broken file is skipped")
    write("notes.txt", "kept")
    EditorSelections.stopWatching(in: folder)
    let left = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
    check(left == ["notes.txt"], "the last agent window closed: the marker and what was written go (\(left))")

    // The extension, run in node with a stand-in for VS Code, and its .vsix.
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let checks = repo.appendingPathComponent("Extensions/vscode-selection/check.js")
    if let node = Executables.find("node") {
        let run = ProcessRunner.run(node, [checks.path], timeout: 60)
        let passed = run?.text.components(separatedBy: "\n").filter { $0.hasPrefix("  ok") }.count ?? 0
        check(run?.status == 0 && passed >= 10, "the extension, with a stand-in for VS Code: \(passed) of its checks pass")
    } else {
        print("  (node isn't here: the extension's own checks are skipped)")
    }
    let vsix = folder.appendingPathComponent("agent-buddy-selection.vsix")
    let made = ProcessRunner.run(URL(fileURLWithPath: "/bin/bash"), [repo.appendingPathComponent("scripts/make-vscode-extension.sh").path, vsix.path], timeout: 60)
    let listed = ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-Z1", vsix.path], timeout: 20)?.text
        .split(separator: "\n").map(String.init) ?? []
    check(made?.status == 0 && Set(listed).isSuperset(of: ["[Content_Types].xml", "extension.vsixmanifest", "extension/package.json", "extension/extension.js"])
          && !listed.contains("extension/check.js"),
          "packed as VS Code installs it, its checks left out: \(listed.count) entries")
}
