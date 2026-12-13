import AgentBuddyCore
import SwiftUI

/// Token Usage ▸ Sessions and projects: the period's tokens by session or by
/// project. Click one for its bars beside the chart's, ⌃- or ⌘-click to add
/// more, double-click a session to open it. ▸ opens a project for its sessions,
/// a session for each model's tokens and its jobs, a job for its own.
struct TokenBreakdown: View {
    @EnvironmentObject private var model: AppModel
    let jobs: [JobTokens]
    let loading: Bool
    @Binding var compared: [ComparedItem]
    @State private var byProject: Bool
    /// The projects, sessions and jobs shown open.
    @State private var open_: Set<String>
    /// How many rows each list shows, past its first few.
    @State private var showing: [String: Int] = [:]

    /// - Parameter open: rows shown open at first (for pictures).
    init(jobs: [JobTokens], loading: Bool, compared: Binding<[ComparedItem]> = .constant([]), byProject: Bool = false, open: Set<String> = []) {
        self.jobs = jobs
        self.loading = loading
        _compared = compared
        _byProject = State(initialValue: byProject)
        _open_ = State(initialValue: open)
    }

    var body: some View {
        let total = jobs.reduce(0) { $0 + $1.tokens.total }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sessions and projects")
                        .uiFont(13, weight: .bold)
                        .foregroundStyle(Theme.text)
                    Text(byProject
                         ? "Click one to see its bars in the chart, \u{2303}-click to add more. \u{25B8} for its sessions and their jobs."
                         : "Click one to see its bars in the chart, \u{2303}-click to add more, double-click to open it. \u{25B8} for its models and jobs.")
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 10)
                PillPicker(choices: [(false, "By session"), (true, "By project")], selection: $byProject)
            }
            if jobs.isEmpty {
                Text(loading ? "Reading the jobs\u{2026}" : "No jobs in this period.")
                    .uiFont(12)
                    .foregroundStyle(Theme.text3)
            } else if byProject {
                list("projects", JobStatistics.projects(jobs), first: 12) { project in
                    projectRow(project, total: total)
                }
            } else {
                list("sessions", JobStatistics.sessions(jobs), first: 12) { session in
                    sessionRow(session, total: total, depth: 0)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 16)
    }

    // MARK: Rows

    private func projectRow(_ project: ProjectTokens, total: Int) -> some View {
        let key = "project:\(project.id)"
        let sessions = project.sessions.count
        return VStack(alignment: .leading, spacing: 4) {
            let name = project.source.map { "\(project.name) \u{00B7} on \($0)" } ?? project.name
            row(key, depth: 0, value: project.tokens.total, total: total, title: name,
                meta: "\(sessions) session\(sessions == 1 ? "" : "s") \u{00B7} \(project.jobCount) job\(project.jobCount == 1 ? "" : "s")",
                picked: picked(.project, project.id), pick: { adding in pick(.project, project.id, name, adding) },
                open: { toggle(key) }) {
                Image(systemName: project.source == nil ? "folder" : "server.rack")
                    .uiFont(11)
                    .foregroundStyle(Theme.text3)
                    .frame(width: 18)
            }
            if open_.contains(key) {
                list(key, project.sessions, first: 8) { session in
                    sessionRow(session, total: total, depth: 1)
                }
            }
        }
    }

    private func sessionRow(_ session: SessionTokens, total: Int, depth: Int) -> some View {
        let key = "session:\(session.id)"
        let count = session.jobs.count
        var where_: [String] = []
        if depth == 0, let project = session.project {
            where_.append(project)
        }
        if let source = session.source {
            where_.append("on \(source)")
        }
        let meta = where_ + ["\(count) job\(count == 1 ? "" : "s")", Format.ago(session.last, now: model.now)]
        return VStack(alignment: .leading, spacing: 4) {
            row(key, depth: depth, value: session.tokens.total, total: total, title: session.name, meta: meta.joined(separator: " \u{00B7} "),
                picked: picked(.session, session.id), pick: { adding in pick(.session, session.id, session.name, adding) },
                open: { model.showWindow(session.windowKey, focus: nil, path: session.jobs.first.flatMap { model.jobUsage.logPath(of: $0) }) }) {
                AgentMark(agent: session.agent, size: 18)
            }
            if open_.contains(key) {
                VStack(alignment: .leading, spacing: 6) {
                    details(session.usage, depth: depth) {
                        Button("Open its agent window") {
                            model.showWindow(session.windowKey, focus: nil, path: session.jobs.first.flatMap { model.jobUsage.logPath(of: $0) })
                        }
                    }
                    list(key, session.jobs, first: 10) { job in
                        jobRow(job, total: total, depth: depth + 1)
                    }
                }
            }
        }
    }

    private func jobRow(_ job: JobTokens, total: Int, depth: Int) -> some View {
        let key = "job:\(job.id)"
        let models = job.usage.map(\.model)
        let meta = [Format.ago(job.at, now: model.now), models.count == 1 ? models[0] : "\(models.count) models"]
        return VStack(alignment: .leading, spacing: 4) {
            row(key, depth: depth, value: job.tokens.total, total: total,
                title: job.prompt.isEmpty ? (job.title ?? "A whole session") : job.prompt, meta: meta.joined(separator: " \u{00B7} "),
                picked: nil, pick: { _ in toggle(key) },
                open: { model.showWindow(job.windowKey, focus: job.turnID, path: model.jobUsage.logPath(of: job)) }) {
                Image(systemName: job.wholeSession ? "rectangle.stack" : "text.bubble")
                    .uiFont(10.5)
                    .foregroundStyle(Theme.text3)
                    .frame(width: 18)
            }
            if open_.contains(key) {
                details(job.usage, depth: depth) {
                    Button(job.wholeSession ? "Open its agent window" : "Open its prompt") {
                        model.showWindow(job.windowKey, focus: job.turnID, path: model.jobUsage.logPath(of: job))
                    }
                }
            }
        }
    }

    /// One row: ▸ to open it, its mark, name and what it holds, its tokens and share.
    /// A click picks it (`adding` with ⌃ or ⌘ held), a double click opens it.
    /// - Parameter picked: its colour in the chart, when it's picked.
    private func row<Mark: View>(_ key: String, depth: Int, value: Int, total: Int, title: String, meta: String,
                                 picked: Color?, pick: @escaping (_ adding: Bool) -> Void, open: @escaping () -> Void,
                                 @ViewBuilder mark: () -> Mark) -> some View {
        let isOpen = open_.contains(key)
        let mark = mark()
        return Hovering { hovered in
            HStack(spacing: 8) {
                Button {
                    toggle(key)
                } label: {
                    Image(systemName: "chevron.right")
                        .uiFont(9, weight: .semibold)
                        .foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 16, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Close it" : "Open it")
                mark
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .uiFont(12, weight: .medium)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(meta)
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let picked {
                    RoundedRectangle(cornerRadius: 2).fill(picked).frame(width: 10, height: 10)
                        .help("In the chart, in this colour")
                }
                Text(TokenStatistics.compact(value))
                    .uiFont(12, weight: .semibold, digits: true)
                    .foregroundStyle(Theme.text)
                Text(TokenUsagePage.share(value, of: total))
                    .uiFont(11, digits: true)
                    .foregroundStyle(Theme.text3)
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.leading, CGFloat(depth) * 22)
            .padding(.trailing, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(picked != nil ? Theme.fillSelected : hovered ? Theme.fillHover : Color.clear))
            .contentShape(Rectangle())
            // Each click at once: with a double-click gesture beside it, SwiftUI holds every
            // click back for the double-click time (half a second) to see if a second follows.
            // So one gesture, and the second click of a double click opens it.
            .onTapGesture {
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                    open()
                } else {
                    let held = NSEvent.modifierFlags
                    pick(held.contains(.control) || held.contains(.command))
                }
            }
            .help("\(value.formatted()) tokens")
        }
    }

    private func toggle(_ key: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            if open_.contains(key) {
                open_.remove(key)
            } else {
                open_.insert(key)
            }
        }
    }

    private func picked(_ kind: ComparedItem.Kind, _ key: String) -> Color? {
        compared.first { $0.kind == kind && $0.key == key }?.color
    }

    private func pick(_ kind: ComparedItem.Kind, _ key: String, _ name: String, _ adding: Bool) {
        compared = ComparedItem.pick(kind, key: key, name: name, adding: adding, in: compared)
    }

    /// Each model's tokens, and a link to where they were used.
    private func details<Link: View>(_ usage: [ModelTokens], depth: Int, @ViewBuilder link: () -> Link) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TokenTable(usage: usage)
                .foregroundStyle(Theme.text)
            link()
                .buttonStyle(.link)
                .uiFont(10.5)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill.opacity(0.6)))
        .padding(.leading, CGFloat(depth) * 22 + 40)
    }

    /// The first few of a list, and a button for more.
    private func list<Item: Identifiable, Row: View>(_ key: String, _ items: [Item], first: Int,
                                                     @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        let shown = showing[key] ?? first
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(items.prefix(shown)) { item in
                row(item)
            }
            if items.count > shown {
                Button("Show \(min(items.count - shown, 20)) more of \(items.count)") {
                    showing[key] = shown + 20
                }
                .buttonStyle(.link)
                .uiFont(10.5)
                .padding(.leading, 26)
            }
        }
    }
}
