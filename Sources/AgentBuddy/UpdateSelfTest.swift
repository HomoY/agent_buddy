import AgentBuddyCore
import AppKit
import SwiftUI

/// `AgentBuddy --selftest-update APP`: updates installed as they would be, from
/// a stand-in for GitHub on this Mac, into a copy of APP (a built Agent Buddy)
/// in a scratch folder: new versions made from APP, re-signed with your Apple
/// Development certificate. Your installed Agent Buddy isn't touched, nothing
/// relaunches, and GitHub isn't asked.
@MainActor
enum UpdateSelfTest {
    static func run(app: URL) -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        func shell(_ tool: String, _ arguments: [String]) -> String? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
        }
        func wait(_ task: @escaping () async -> Void) {
            var done = false
            Task { @MainActor in
                await task()
                done = true
            }
            while !done {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
        guard let team = Updater.team(of: app),
              let identity = shell("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])?
                .split(separator: "\n").first(where: { $0.contains("Apple Development") })
                .flatMap({ line in line.split(separator: "\"").dropFirst().first.map(String.init) })
        else {
            print("  skip  \(app.lastPathComponent) isn't signed by a developer team, or there's no Apple Development certificate to sign new versions with")
            return 0
        }
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appendingPathComponent("ab-update-test-\(UUID().uuidString.prefix(8))")
        let www = work.appendingPathComponent("www")
        let files = www.appendingPathComponent("files")
        let latest = www.appendingPathComponent("repos/HomoY/agent_buddy/releases")
        try? manager.createDirectory(at: files, withIntermediateDirectories: true)
        try? manager.createDirectory(at: latest, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        let installed = work.appendingPathComponent("installed/Agent Buddy.app")
        try? manager.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = shell("/usr/bin/ditto", [app.path, installed.path])

        // The stand-in for GitHub: this folder, over http on this Mac.
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-u", "-I", "-m", "http.server", "0", "--bind", "127.0.0.1", "--directory", www.path]
        let said = Pipe()
        server.standardOutput = said
        server.standardError = FileHandle.nullDevice
        guard (try? server.run()) != nil else {
            print("  skip  python3 isn't here to stand in for GitHub")
            return 0
        }
        defer { server.terminate() }
        var port = ""
        let first = said.fileHandleForReading.availableData
        if let line = String(data: first, encoding: .utf8), let range = line.range(of: "port ") {
            port = String(line[range.upperBound...].prefix { $0.isNumber })
        }
        guard !port.isEmpty, let base = URL(string: "http://127.0.0.1:\(port)") else {
            check(false, "the stand-in for GitHub starts")
            return 1
        }

        /// A release of `version`: APP as that version, re-signed; zipped or in a disk image; `tamper`, changed after signing.
        func publish(_ version: String, dmg: Bool = false, tamper: Bool = false, wrongSum: Bool = false) {
            let stage = work.appendingPathComponent("stage-\(version)")
            let copy = stage.appendingPathComponent("Agent Buddy.app")
            try? manager.createDirectory(at: stage, withIntermediateDirectories: true)
            _ = shell("/usr/bin/ditto", [app.path, copy.path])
            _ = shell("/usr/libexec/PlistBuddy", ["-c", "Set :CFBundleShortVersionString \(version)", copy.appendingPathComponent("Contents/Info.plist").path])
            _ = shell("/usr/bin/codesign", ["--force", "--deep", "--sign", identity, copy.path])
            if tamper {
                try? Data("changed".utf8).write(to: copy.appendingPathComponent("Contents/Resources/extra.txt"))
                _ = shell("/usr/libexec/PlistBuddy", ["-c", "Set :CFBundleName Tampered", copy.appendingPathComponent("Contents/Info.plist").path])
            }
            let name = "AgentBuddy-\(Updater.edition.map { $0 + "-" } ?? "")\(version)." + (dmg ? "dmg" : "zip")
            let file = files.appendingPathComponent(name)
            if dmg {
                _ = shell("/usr/bin/hdiutil", ["create", "-quiet", "-volname", "Agent Buddy", "-srcfolder", stage.path, "-fs", "HFS+", "-format", "UDZO", "-ov", file.path])
            } else {
                _ = shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", copy.path, file.path])
            }
            let sum = wrongSum ? String(repeating: "0", count: 64) : (Updates.sha256(of: file) ?? "")
            try? "\(sum)  \(name)\n".write(to: files.appendingPathComponent(name + ".sha256"), atomically: true, encoding: .utf8)
            let json: [String: Any] = [
                "tag_name": "v\(version)", "name": "Agent Buddy \(version)", "body": "- Something new",
                "html_url": "https://github.com/HomoY/agent_buddy/releases/tag/v\(version)",
                "assets": [["name": name, "size": 1, "browser_download_url": base.appendingPathComponent("files/\(name)").absoluteString],
                           ["name": name + ".sha256", "size": 1, "browser_download_url": base.appendingPathComponent("files/\(name).sha256").absoluteString]],
            ]
            try? JSONSerialization.data(withJSONObject: json).write(to: latest.appendingPathComponent("latest"))
        }
        func version(of app: URL) -> String? {
            NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }

        let updater = Updater()
        updater.api = base
        updater.currentOverride = "1.0.0"
        updater.target = installed
        updater.relaunches = false
        updater.teamOverride = team

        print("Updating Agent Buddy (into a copy in a scratch folder, from a stand-in for GitHub)")
        publish("9.9.9")
        wait { await updater.check(manual: true) }
        guard case .available(let release) = updater.state else {
            check(false, "a newer release is found: \(updater.state)")
            return 1
        }
        check(release.version == "9.9.9" && release.checksum != nil, "a newer release is found, with its SHA-256")
        wait { await updater.install(release) }
        check(updater.state == .upToDate(Date()) || { if case .upToDate = updater.state { return true }; return false }(),
              "downloaded, checked and put in place: \(updater.state)")
        check(version(of: installed) == "9.9.9" && Updater.valid(installed, team: team), "the copy is now 9.9.9, signed by the same developer")

        publish("9.9.10", tamper: true)
        wait { await updater.check(manual: true) }
        if case .available(let tampered) = updater.state {
            wait { await updater.install(tampered) }
        }
        if case .failed(let why, _) = updater.state {
            check(why.contains("isn't signed by Agent Buddy's developer") && version(of: installed) == "9.9.9",
                  "a download changed after it was signed isn't installed")
        } else {
            check(false, "a download changed after it was signed isn't installed: \(updater.state)")
        }

        publish("9.9.11", wrongSum: true)
        wait { await updater.check(manual: true) }
        if case .available(let mismatched) = updater.state {
            wait { await updater.install(mismatched) }
        }
        if case .failed(let why, _) = updater.state {
            check(why.contains("SHA-256") && version(of: installed) == "9.9.9",
                  "one that doesn't match its SHA-256 isn't installed: \(why) (\(version(of: installed) ?? "-"))")
        } else {
            check(false, "one that doesn't match its SHA-256 isn't installed: \(updater.state)")
        }

        publish("9.9.12", dmg: true)
        wait { await updater.check(manual: true) }
        if case .available(let image) = updater.state {
            wait { await updater.install(image) }
        }
        check(version(of: installed) == "9.9.12" && Updater.valid(installed, team: team), "from a disk image too, as releases are made now")

        // After Agent Buddy quits: the script waits for it to be gone, then puts the new copy in place.
        publish("9.9.13")
        let stage = work.appendingPathComponent("stage-9.9.13/Agent Buddy.app")
        let script = work.appendingPathComponent("install.sh")
        try? Updater.installScript.write(to: script, atomically: true, encoding: .utf8)
        let stand = Process()
        stand.executableURL = URL(fileURLWithPath: "/bin/sleep")
        stand.arguments = ["1"]
        try? stand.run()
        let swap = Process()
        swap.executableURL = URL(fileURLWithPath: "/bin/sh")
        swap.arguments = [script.path, String(stand.processIdentifier), stage.path, installed.path, "stay"]
        try? swap.run()
        let started = Date()
        swap.waitUntilExit()
        check(Date().timeIntervalSince(started) > 0.5 && version(of: installed) == "9.9.13" && Updater.valid(installed, team: team),
              "the install script waits for Agent Buddy to quit, then puts the new copy in place")

        updater.currentOverride = "9.9.13"
        wait { await updater.check(manual: true) }
        if case .upToDate = updater.state {
            check(true, "the latest already: up to date")
        } else {
            check(false, "the latest already: up to date: \(updater.state)")
        }
        check(!manager.fileExists(atPath: installed.deletingLastPathComponent().appendingPathComponent(".Agent Buddy.app.old").path),
              "no old copy left behind")
        if let index = CommandLine.arguments.firstIndex(of: "--picture"), index + 1 < CommandLine.arguments.count {
            picture(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        print(failures == 0 ? "Update self-test passed." : "\(failures) update check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    /// The panel's banners (a release, a crash) and Settings' group, drawn from samples.
    static func picture(to url: URL) {
        let shown = Updater()
        let release = AppRelease(version: "1.1.0", title: "Agent Buddy 1.1.0", notes: "## What's new\n- Typeless's look\n- **Updates** and bug reports",
                                 page: URL(string: "https://github.com/HomoY/agent_buddy/releases/tag/v1.1.0")!,
                                 asset: URL(string: "https://example.com/a.dmg")!, assetName: "AgentBuddy-1.1.0.dmg", size: 1)
        shown.currentOverride = "1.0.0"
        shown.preview(.available(release), crash: CrashSummary(file: "AgentBuddy.ips", date: Date(), version: "1.0.0", exception: "EXC_BREAKPOINT", frames: []))
        let settings = AppSettings(defaults: UserDefaults(suiteName: "io.github.homoy.agentbuddy.selftest-update") ?? .standard)
        let view = VStack(alignment: .leading, spacing: 12) {
            UpdateBanner(updater: shown)
            UpdatesSettings(updater: shown)
        }
        .padding(12)
        .frame(width: 350)
        .background(Theme.page)
        .environmentObject(settings)
        .displayStyled()
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("  wrote \(url.path)")
        }
    }
}
