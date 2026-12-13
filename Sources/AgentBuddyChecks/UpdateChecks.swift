import AgentBuddyCore
import Foundation

/// Updates from GitHub's releases, and bug reports: no network (a release's JSON given here).
func checkUpdates() {
    print("Updates and bug reports")
    check(Updates.isNewer("1.10.0", than: "1.9.2") && Updates.isNewer("1.0.1", than: "1.0.0") && Updates.isNewer("2.0.0-beta", than: "1.9"),
          "a newer version, by its numbers (1.10 after 1.9)")
    check(!Updates.isNewer("1.2", than: "1.2.0") && !Updates.isNewer("1.0.0", than: "1.0.0") && !Updates.isNewer("0.9.9", than: "1.0.0"),
          "the same or an older one isn't")
    check(Updates.version(of: "v1.2.0") == "1.2.0" && Updates.version(of: "1.3") == "1.3", "a tag's version, without its v")
    check(Updates.pick(["AgentBuddy-1.1.0.dmg", "AgentBuddy-1.1.0.dmg.sha256"]) == "AgentBuddy-1.1.0.dmg"
          && Updates.pick(["AgentBuddy-1.1.0.dmg", "AgentBuddy-1.1.0.zip"]) == "AgentBuddy-1.1.0.zip"
          && Updates.pick(["Other.zip", "AgentBuddy-1.1.0.dmg"]) == "AgentBuddy-1.1.0.dmg" && Updates.pick(["notes.txt"]) == nil
          && Updates.pick(["AgentBuddy-Phone-1.1.0.zip", "AgentBuddy-1.1.0.dmg"]) == "AgentBuddy-1.1.0.dmg"
          && Updates.pick(["AgentBuddy-Phone-1.1.0.zip", "AgentBuddy-1.1.0.dmg"], edition: "Phone") == "AgentBuddy-Phone-1.1.0.zip"
          && Updates.pick(["AgentBuddy-1.1.0-dSYMs.zip", "AgentBuddy-1.1.0.dmg"]) == "AgentBuddy-1.1.0.dmg"
          && Updates.pick(["AgentBuddy-Phone-1.1.0-dSYMs.zip", "AgentBuddy-Phone-1.1.0.dmg"], edition: "Phone") == "AgentBuddy-Phone-1.1.0.dmg"
          && Updates.pick(["AgentBuddy-1.1.0.dmg", "Other.zip"], edition: "Phone") == nil,
          "the file to install from: Agent Buddy's zip, else its disk image; of this copy's edition only")

    let json = """
    {"tag_name": "v1.1.0", "name": "Agent Buddy 1.1", "html_url": "https://github.com/HomoY/agent_buddy/releases/tag/v1.1.0",
     "published_at": "2026-12-11T08:00:00Z", "body": "## What's new\\n- Typeless's look",
     "assets": [{"name": "AgentBuddy-1.1.0.dmg", "size": 6500000,
                 "browser_download_url": "https://github.com/HomoY/agent_buddy/releases/download/v1.1.0/AgentBuddy-1.1.0.dmg"},
                {"name": "AgentBuddy-1.1.0.dmg.sha256", "size": 90,
                 "browser_download_url": "https://github.com/HomoY/agent_buddy/releases/download/v1.1.0/AgentBuddy-1.1.0.dmg.sha256"}]}
    """
    if case .success(let release) = Updates.release(from: Data(json.utf8)) {
        check(release.version == "1.1.0" && release.title == "Agent Buddy 1.1" && release.assetName == "AgentBuddy-1.1.0.dmg"
              && release.checksum?.lastPathComponent == "AgentBuddy-1.1.0.dmg.sha256" && release.size == 6_500_000
              && release.notes.contains("Typeless") && release.published != nil,
              "a release read: its version, notes, file and SHA-256")
    } else {
        check(false, "a release read")
    }
    let bare = #"{"tag_name": "v1.2.0", "html_url": "https://github.com/x/y/releases/tag/v1.2.0", "assets": []}"#
    if case .failure(let problem) = Updates.release(from: Data(bare.utf8)) {
        check(problem.message.contains("no app to install"), "a release without an app to install says so")
    } else {
        check(false, "a release without an app to install says so")
    }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ab-updates-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("hello.txt")
    try? Data("hello".utf8).write(to: file)
    let hello = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
    check(Updates.sha256(of: file) == hello, "a file's SHA-256")
    check(Updates.checksum(in: hello.uppercased() + "  AgentBuddy-1.1.0.dmg\n") == hello && Updates.checksum(in: "not a sum") == nil,
          "the SHA-256 a .sha256 file gives, as shasum writes it")

    // A crash report, as macOS writes one (.ips: a line of JSON, then the report).
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let ips = #"{"app_name":"AgentBuddy","app_version":"1.0.0","bug_type":"309"}"# + "\n" + #"""
    {"exception": {"type": "EXC_BREAKPOINT", "signal": "SIGTRAP"}, "termination": {"indicator": "Trace/BPT trap: 5"},
     "usedImages": [{"name": "AgentBuddy"}, {"name": "libswiftCore.dylib"}],
     "threads": [{"frames": [{"imageIndex": 1, "symbol": "main"}]},
                 {"triggered": true, "frames": [{"imageIndex": 1, "symbol": "_assertionFailure"},
                  {"imageIndex": 0, "symbol": "SessionDetails.load() in \#(home)/Documents/app.swift"}, {"imageIndex": 0, "imageOffset": 4096}]}]}
    """#
    let crash = CrashSummary.parse(ips, file: "AgentBuddy-2026-12-11-101500.ips", date: Date())
    check(crash?.version == "1.0.0" && crash?.exception == "EXC_BREAKPOINT · SIGTRAP · Trace/BPT trap: 5"
          && crash?.frames.first == "libswiftCore.dylib  _assertionFailure" && crash?.frames.last == "AgentBuddy  0x1000",
          "a crash: its exception, the thread that crashed, frame by frame")
    check(crash?.frames.contains { $0.contains(home) || $0.contains(NSUserName()) } == false && crash?.frames[1].contains("~/Documents") == true,
          "without your home folder or your name")
    let reports = folder.appendingPathComponent("DiagnosticReports")
    try? FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
    try? ips.write(to: reports.appendingPathComponent("AgentBuddy-2026-12-11-101500.ips"), atomically: true, encoding: .utf8)
    try? ips.write(to: reports.appendingPathComponent("OtherApp-2026-12-11-101500.ips"), atomically: true, encoding: .utf8)
    check(CrashSummary.latest(process: "AgentBuddy", since: Date().addingTimeInterval(-60), folder: reports)?.file == "AgentBuddy-2026-12-11-101500.ips"
          && CrashSummary.latest(process: "AgentBuddy", since: Date().addingTimeInterval(60), folder: reports) == nil,
          "the app's own crash since it last ran; none before")

    let link = BugReport.url(repo: "HomoY/agent_buddy", appVersion: "1.1.0", build: "2", system: "Version 26.1", machine: "Mac16,1 (Apple silicon)",
                             details: ["Tracking: Claude, Codex"], crash: crash)
    let items = link.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
    let body = items.first { $0.name == "body" }?.value ?? ""
    check(link?.host == "github.com" && link?.path == "/HomoY/agent_buddy/issues/new" && items.contains { $0.name == "labels" && $0.value == "bug" }
          && body.contains("Agent Buddy 1.1.0 (2)") && body.contains("_assertionFailure") && body.contains("Tracking: Claude, Codex")
          && items.first { $0.name == "title" }?.value == "Agent Buddy quit unexpectedly",
          "a bug report: a new issue, filled in, for you to read and send")
    let long = BugReport.url(repo: "HomoY/agent_buddy", appVersion: "1", build: "1", system: "x", machine: "y",
                             details: [String(repeating: "x", count: 20_000)])
    check((long?.absoluteString.count ?? 0) < 20_000, "a long one is cut to what a link holds")
}
