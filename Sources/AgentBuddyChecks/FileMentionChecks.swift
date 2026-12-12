import AgentBuddyCore
import Foundation

/// Files agents' answers name, as Claude Code and Codex write them, read for opening.
func checkFileMentions() {
    print("Files an answer names")
    func parsed(_ target: String) -> FileMention? {
        FileMention.parse(target)
    }
    check(parsed("Sources/AgentBuddy/SessionDetails.swift#L42") == FileMention(path: "Sources/AgentBuddy/SessionDetails.swift", line: 42),
          "Claude Code's link: a path from the session's folder, #L and the line")
    check(parsed("src/app.ts#L12-L30") == FileMention(path: "src/app.ts", line: 12) && parsed("src/app.ts#L12C5") == FileMention(path: "src/app.ts", line: 12, column: 5),
          "a range from its first line; a column too")
    check(parsed("/Users/me/app/App.swift:42") == FileMention(path: "/Users/me/app/App.swift", line: 42)
          && parsed("/Users/me/app/App.swift:42:7") == FileMention(path: "/Users/me/app/App.swift", line: 42, column: 7),
          "Codex's link: the whole path, :line and :column")
    check(parsed("Sources/main.swift:30-34") == FileMention(path: "Sources/main.swift", line: 30), "a range written with :, from its first line")
    check(parsed("file:///Users/me/My%20App/notes.md") == FileMention(path: "/Users/me/My App/notes.md"), "file://, a space written %20")
    check(parsed("<docs/a b.md>") == FileMention(path: "docs/a b.md") && parsed("./README.md") == FileMention(path: "README.md"),
          "<…> around it, ./ before it")
    check(parsed("README.md#usage") == FileMention(path: "README.md"), "a heading's anchor: the file, from its top")
    check(parsed("https://example.com/a.swift") == nil && parsed("mailto:me@example.com") == nil && parsed("vscode://file/x") == nil && parsed("") == nil,
          "web addresses and other apps' links aren't files")

    let relative = FileMention(path: "../shared/util.py", line: 3).resolved(in: "/home/me/app", home: "/home/me")
    check(relative == FileMention(path: "/home/me/shared/util.py", line: 3), "a relative path, from the session's folder: \(relative.path)")
    check(FileMention(path: "~/notes/todo.md").resolved(in: "/home/me/app", home: "/home/me").path == "/home/me/notes/todo.md",
          "~ from the home given")
    check(FileMention(path: "/a/./b/../c.txt").resolved(in: nil, home: nil).path == "/a/c.txt", ". and .. taken out, the disk not asked")
    check(FileMention(path: "x.swift").resolved(in: nil, home: nil).path == "x.swift", "no folder known: as it was")
    check(FileMention.home(around: "/home/me/app/src") == "/home/me" && FileMention.home(around: "/Users/me/app") == "/Users/me"
          && FileMention.home(around: "/root/app") == "/root" && FileMention.home(around: "/srv/app") == nil,
          "a server's home, from the session's folder")
    check(FileMention(path: "/a.swift", line: 4, column: 2).withPosition == "/a.swift:4:2" && FileMention(path: "/a.swift").withPosition == "/a.swift",
          "file:line:column, as editors' tools take it")
}
