import AgentBuddyCore
import AppKit
import SwiftUI

/// At the top of the panel: a new version to install (or being installed, or
/// why it wasn't), and a crash since last time, to report.
struct UpdateBanner: View {
    @ObservedObject var updater: Updater
    @State private var notesShown = false

    var body: some View {
        VStack(spacing: 10) {
            if let crash = updater.crash {
                crashCard(crash)
            }
            switch updater.state {
            case .available(let release) where updater.later != release.version:
                available(release)
            case .downloading(let release):
                working("Downloading Agent Buddy \(release.version)\u{2026}")
            case .installing(let release):
                working("Installing Agent Buddy \(release.version)\u{2026} It opens again in a moment.")
            case .failed(let why, let release?):
                failed(why, release)
            default:
                EmptyView()
            }
        }
    }

    private func available(_ release: AppRelease) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .uiFont(20)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Agent Buddy \(release.version) is available")
                        .uiFont(12.5, weight: .bold)
                        .foregroundStyle(Theme.text)
                    Text("You have \(updater.current).")
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 0)
            }
            if !release.notes.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { notesShown.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text("What's new")
                        Image(systemName: notesShown ? "chevron.up" : "chevron.down")
                    }
                    .uiFont(11, weight: .medium)
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                if notesShown {
                    Text(Self.plain(release.notes))
                        .uiFont(11)
                        .foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            HStack(spacing: 6) {
                Button("Install and Relaunch") { Task { await updater.install(release) } }
                    .buttonStyle(PrimaryButton(small: true))
                    .help("Downloads it, checks it's from Agent Buddy's developer, puts it in place of this copy, and opens it")
                Button("Later") { updater.remindLater(release) }
                    .buttonStyle(QuietButton(small: true))
                Spacer(minLength: 0)
                Button {
                    NSWorkspace.shared.open(release.page)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(IconButton(size: 24))
                .help("The release on GitHub")
            }
        }
        .padding(13)
        .card(radius: 14)
    }

    private func working(_ words: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(words)
                .uiFont(11.5, weight: .medium)
                .foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(13)
        .card(radius: 14)
    }

    private func failed(_ why: String, _ release: AppRelease) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Agent Buddy \(release.version) wasn't installed", systemImage: "exclamationmark.circle")
                .uiFont(12, weight: .bold)
                .foregroundStyle(Theme.text)
            Text(why)
                .uiFont(11)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Try Again") { Task { await updater.install(release) } }
                    .buttonStyle(QuietButton(small: true))
                Button("Download from GitHub") { NSWorkspace.shared.open(release.page) }
                    .buttonStyle(QuietButton(small: true))
            }
        }
        .padding(13)
        .card(radius: 14)
    }

    private func crashCard(_ crash: CrashSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Agent Buddy quit unexpectedly last time", systemImage: "exclamationmark.triangle")
                .uiFont(12, weight: .bold)
                .foregroundStyle(Theme.text)
            Text("A report on GitHub helps fix it: it opens filled in (what went wrong, without your name or folders), for you to read and send.")
                .uiFont(11)
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Report It") { updater.reportBug(crash: crash) }
                    .buttonStyle(PrimaryButton(small: true))
                Button("Dismiss") { updater.dismissCrash() }
                    .buttonStyle(QuietButton(small: true))
            }
        }
        .padding(13)
        .card(radius: 14)
    }

    /// Release notes without Markdown's marks, to read in the panel.
    static func plain(_ notes: String) -> String {
        notes.split(separator: "\n", omittingEmptySubsequences: false).prefix(14).map { line in
            var text = String(line)
            while text.hasPrefix("#") {
                text.removeFirst()
            }
            text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if text.hasPrefix("- ") || text.hasPrefix("* ") {
                text = "\u{2022} " + text.dropFirst(2)
            }
            return text.trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Settings › General, first: whether to look for new versions (untick to stay
/// on this one), whether to install them by themselves, and Check Now.
struct UpdatesSettings: View {
    @ObservedObject var updater: Updater
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsGroup("Updates",
                      note: "New versions come from Agent Buddy's releases on GitHub. Each is checked before it's installed: it must be signed by Agent Buddy's developer, as this copy is. Untick to stay on this version: nothing is looked for or installed, and Check Now looks only when you ask.") {
            Toggle("Check for updates once a day", isOn: $settings.checkUpdates)
                .help("A new version shows at the top of the panel, with a reminder, once")
            Toggle("Install them by themselves, while nothing's at work", isOn: $settings.installUpdates)
                .disabled(!settings.checkUpdates)
                .padding(.leading, 18)
                .help("Only while no agent is working, no session is open in Agent Buddy, no agent window is open, and you've been away for 10 minutes; else the panel offers it")
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Agent Buddy \(updater.current)")
                        .uiFont(12, weight: .semibold)
                    Text(status)
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if updater.state == .checking {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                }
                Button("Check Now") { Task { await updater.check(manual: true) } }
                    .buttonStyle(QuietButton(small: true))
                    .disabled(updater.state == .checking)
            }
        }
    }

    private var status: String {
        switch updater.state {
        case .checking:
            return "Looking for a new version\u{2026}"
        case .upToDate(let date):
            return "Up to date (looked \(Format.ago(date, now: Date())))"
        case .available(let release):
            return "\(release.version) is available: see the top of the panel"
        case .downloading(let release), .installing(let release):
            return "Installing \(release.version)\u{2026}"
        case .failed(let why, _):
            return why
        case .idle:
            if !settings.checkUpdates {
                return "Not looking for updates"
            }
            return updater.lastChecked.map { "Last looked \(Format.ago($0, now: Date()))" } ?? "Not looked yet"
        }
    }
}

/// Settings › General, last: a bug report, opened on GitHub for you to send.
struct BugReportSettings: View {
    @ObservedObject var updater: Updater

    var body: some View {
        SettingsGroup("Bug reports",
                      note: "Opens a new issue on GitHub, filled in with your Mac's and Agent Buddy's versions, for you to read and send; nothing is sent until you do.") {
            Button("Report a Bug\u{2026}") { updater.reportBug() }
                .buttonStyle(QuietButton(small: true))
        }
    }
}
