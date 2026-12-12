import AgentBuddyCore
import AppKit
import SwiftUI

/// Agent Buddy's window › Token Usage: the popover's statistics, whole. The
/// period's totals as tiles; the chart, its legend and what a column holds;
/// where the tokens went (by agent, by project, where they were used); the
/// biggest jobs; and every model's tokens as a table.
struct TokenUsagePage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var period: StatsPeriod
    @State private var hovered: Int?

    /// Starts on the last 7 days; pictures can start elsewhere.
    init(period: StatsPeriod = .week, hovered: Int? = nil) {
        _period = State(initialValue: period)
        _hovered = State(initialValue: hovered)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubHeader(title: "Token Usage",
                      detail: "Every agent's tokens, counted from their session logs on this Mac and your servers. Cache reads are the agents reading earlier context again.") {
                HStack(spacing: 8) {
                    if model.countingTokens {
                        ProgressView().controlSize(.small)
                    }
                    PillPicker(choices: [(StatsPeriod.day, "Today"), (.week, "7 days"), (.month, "30 days")], selection: $period)
                    Button {
                        model.refreshTokens(force: true)
                        model.jobUsage.refresh(archive: model.archive, force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(IconButton())
                    .help("Count again now")
                    .disabled(model.countingTokens)
                }
            }
            ScrollView {
                if let entries = model.tokenEntries {
                    content(TokenStatistics.summary(entries, period: period, now: model.now), jobs: model.jobUsage.jobs(period, now: model.now))
                } else {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Counting your tokens\u{2026}")
                            .uiFont(12)
                            .foregroundStyle(Theme.text3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                }
            }
        }
        .onChange(of: period) { _ in hovered = nil }
    }

    private func content(_ summary: StatsSummary, jobs: [JobTokens]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            tiles(summary)
            chart(summary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                agents(summary)
                projects(jobs)
                if summary.bySource.count > 1 || !settings.remoteHosts.isEmpty {
                    places(summary)
                }
                biggest(jobs)
            }
            models(summary)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .background(OverlayScroller())
    }

    // MARK: The totals

    private func tiles(_ summary: StatsSummary) -> some View {
        let total = summary.total
        let perDay = summary.days > 1 ? "About \(TokenStatistics.compact(total.total / summary.days)) a day" : "Since midnight"
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], spacing: 12) {
            tile("Tokens", total.total, note: perDay, hero: true)
            tile("Input", total.input, note: Self.share(total.input, of: total.total) + " of all")
            tile("Output", total.output, note: Self.share(total.output, of: total.total) + " of all")
            tile("Cache write", total.cacheWrite, note: Self.share(total.cacheWrite, of: total.total) + " of all")
            tile("Cache read", total.cacheRead, note: Self.share(total.cacheRead, of: total.total) + " of all")
        }
    }

    private func tile(_ name: String, _ value: Int, note: String, hero: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
                .uiFont(11.5, weight: .medium)
                .foregroundStyle(Theme.text3)
            Text(TokenStatistics.compact(value))
                .uiFont(hero ? 26 : 21, weight: .bold, digits: true)
                .foregroundStyle(Theme.text)
            Text(note)
                .uiFont(11)
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
        }
        .padding(14)
        // All as tall as the first, whose number is bigger.
        .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
        .card(radius: 14)
        .help("\(value.formatted()) tokens")
    }

    // MARK: Over time

    private func chart(_ summary: StatsSummary) -> some View {
        let present = Agent.allCases.filter { (summary.byAgent[$0]?.total ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                readout(summary)
                Spacer(minLength: 8)
                // The legend: each agent's colour, named (two or more of them).
                if present.count > 1 {
                    HStack(spacing: 12) {
                        ForEach(present) { agent in
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(agent.chartColor).frame(width: 10, height: 10)
                                Text(agent.clientName)
                                    .uiFont(11)
                                    .foregroundStyle(Theme.text2)
                            }
                        }
                    }
                }
            }
            StackedBarChart(bars: summary.bars, period: period, hovered: $hovered, plotHeight: 190)
        }
        .padding(16)
        .card(radius: 16)
    }

    /// What the column pointed at holds, else what the chart is.
    @ViewBuilder
    private func readout(_ summary: StatsSummary) -> some View {
        if let index = hovered, summary.bars.indices.contains(index) {
            let bar = summary.bars[index]
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(TokenStatistics.compact(bar.total))
                        .uiFont(13, weight: .bold, digits: true)
                        .foregroundStyle(Theme.text)
                    Text(StatsFormat.slot(bar.start, period: period))
                        .uiFont(11.5)
                        .foregroundStyle(Theme.text3)
                }
                HStack(spacing: 10) {
                    ForEach(Agent.allCases) { agent in
                        if let value = bar.byAgent[agent], value > 0 {
                            HStack(spacing: 4) {
                                Capsule().fill(agent.chartColor).frame(width: 9, height: 3)
                                Text("\(agent.clientName) \(TokenStatistics.compact(value))")
                                    .uiFont(11, digits: true)
                                    .foregroundStyle(Theme.text2)
                            }
                        }
                    }
                }
            }
            .frame(height: 34, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(period == .day ? "By hour" : "By day")
                    .uiFont(13, weight: .bold)
                    .foregroundStyle(Theme.text)
                Text("Point at a column for its numbers")
                    .uiFont(11)
                    .foregroundStyle(Theme.text3)
            }
            .frame(height: 34, alignment: .topLeading)
        }
    }

    // MARK: Where they went

    private func agents(_ summary: StatsSummary) -> some View {
        let total = summary.total.total
        let rows = Agent.allCases.compactMap { agent -> (Agent, Int)? in
            let value = summary.byAgent[agent]?.total ?? 0
            return value > 0 ? (agent, value) : nil
        }
        return section("By agent", empty: rows.isEmpty ? "No tokens in this period." : nil) {
            ForEach(rows, id: \.0) { agent, value in
                ShareRow(name: agent.clientName, value: value, total: total, color: agent.chartColor) {
                    RoundedRectangle(cornerRadius: 2).fill(agent.chartColor).frame(width: 10, height: 10)
                }
            }
        }
    }

    private func projects(_ jobs: [JobTokens]) -> some View {
        var byProject: [String: Int] = [:]
        for job in jobs {
            byProject[job.project ?? "Elsewhere", default: 0] += job.tokens.total
        }
        let sorted = byProject.sorted { $0.value > $1.value }
        let total = sorted.reduce(0) { $0 + $1.value }
        var rows = Array(sorted.prefix(7))
        if sorted.count > 7 {
            rows.append(("\(sorted.count - 7) more", sorted.dropFirst(7).reduce(0) { $0 + $1.value }))
        }
        let empty = model.jobUsage.loading && jobs.isEmpty ? "Reading the jobs\u{2026}" : jobs.isEmpty ? "No jobs in this period." : nil
        return section("By project", note: "From the jobs of the period, by the folder they ran in.", empty: empty) {
            ForEach(rows, id: \.0) { name, value in
                ShareRow(name: name, value: value, total: total, color: Theme.accent.opacity(0.7)) {
                    Image(systemName: "folder")
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                        .frame(width: 12)
                }
            }
        }
    }

    private func places(_ summary: StatsSummary) -> some View {
        let total = summary.total.total
        let rows = summary.bySource.map { ($0.key, $0.value.total) }
            .filter { $0.1 > 0 }
            .sorted { ($0.0.isEmpty ? 0 : 1, -$0.1) < ($1.0.isEmpty ? 0 : 1, -$1.1) }
        return section("Where", empty: rows.isEmpty ? "No tokens in this period." : nil) {
            ForEach(rows, id: \.0) { source, value in
                ShareRow(name: source.isEmpty ? "This Mac" : source, value: value, total: total, color: Theme.accent.opacity(0.7)) {
                    Image(systemName: source.isEmpty ? "laptopcomputer" : "server.rack")
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                        .frame(width: 12)
                }
            }
        }
    }

    private func biggest(_ jobs: [JobTokens]) -> some View {
        let top = jobs.sorted { $0.tokens.total > $1.tokens.total }.prefix(6)
        return section("Biggest jobs", note: "Click one for its prompt and answer.", empty: top.isEmpty ? (model.jobUsage.loading ? "Reading the jobs\u{2026}" : "No jobs in this period.") : nil) {
            ForEach(Array(top)) { job in
                Hovering { hovered in
                    HStack(spacing: 9) {
                        AgentMark(agent: job.agent, size: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(job.prompt.isEmpty ? (job.title ?? "A whole session") : job.prompt)
                                .uiFont(12, weight: .medium)
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text([job.project, job.source, Format.ago(job.at, now: model.now)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                .uiFont(10.5)
                                .foregroundStyle(Theme.text3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(TokenStatistics.compact(job.tokens.total))
                            .uiFont(12, weight: .semibold, digits: true)
                            .foregroundStyle(Theme.text)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovered ? Theme.fillHover : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.showWindow(job.windowKey, focus: job.turnID, path: model.jobUsage.logPath(of: job))
                    }
                }
            }
        }
    }

    // MARK: Every model

    private func models(_ summary: StatsSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Models")
                .uiFont(13, weight: .bold)
                .foregroundStyle(Theme.text)
            if summary.models.isEmpty {
                Text("No tokens in this period.")
                    .uiFont(12)
                    .foregroundStyle(Theme.text3)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 7) {
                    GridRow {
                        Text("Model").gridColumnAlignment(.leading)
                        Text("Input")
                        Text("Output")
                        Text("Cache write")
                        Text("Cache read")
                        Text("Total")
                    }
                    .uiFont(11, weight: .medium)
                    .foregroundStyle(Theme.text3)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(summary.models) { usage in
                        GridRow {
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2).fill(usage.agent.chartColor).frame(width: 8, height: 8)
                                Text(usage.model)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .gridColumnAlignment(.leading)
                            .help("\(usage.agent.clientName): \(usage.model)")
                            Text(TokenStatistics.compact(usage.counts.input))
                            Text(TokenStatistics.compact(usage.counts.output))
                            Text(TokenStatistics.compact(usage.counts.cacheWrite))
                            Text(TokenStatistics.compact(usage.counts.cacheRead))
                            Text(TokenStatistics.compact(usage.counts.total))
                                .fontWeight(.semibold)
                        }
                        .uiFont(12, digits: true)
                        .foregroundStyle(Theme.text)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 16)
    }

    // MARK: Parts

    private func section<Rows: View>(_ title: String, note: String? = nil, empty: String?, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .uiFont(13, weight: .bold)
                    .foregroundStyle(Theme.text)
                if let note {
                    Text(note)
                        .uiFont(10.5)
                        .foregroundStyle(Theme.text3)
                }
            }
            if let empty {
                Text(empty)
                    .uiFont(12)
                    .foregroundStyle(Theme.text3)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    rows()
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 16)
    }

    /// "42%", "<1%".
    static func share(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "0%" }
        let percent = Double(part) / Double(whole) * 100
        return percent > 0 && percent < 1 ? "<1%" : "\(Int(percent.rounded()))%"
    }
}

/// A part of the whole: its mark and name, its tokens and share, and a thin bar of that share.
struct ShareRow<Mark: View>: View {
    let name: String
    let value: Int
    let total: Int
    let color: Color
    @ViewBuilder var mark: Mark

    var body: some View {
        let fraction = total > 0 ? CGFloat(value) / CGFloat(total) : 0
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                mark
                Text(name)
                    .uiFont(12)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(TokenStatistics.compact(value))
                    .uiFont(12, weight: .semibold, digits: true)
                    .foregroundStyle(Theme.text)
                Text(TokenUsagePage.share(value, of: total))
                    .uiFont(11, digits: true)
                    .foregroundStyle(Theme.text3)
                    .frame(width: 34, alignment: .trailing)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fill)
                    Capsule().fill(color).frame(width: fraction > 0 ? max(geometry.size.width * fraction, 4) : 0)
                }
            }
            .frame(height: 4)
        }
        .help("\(value.formatted()) tokens")
    }
}
