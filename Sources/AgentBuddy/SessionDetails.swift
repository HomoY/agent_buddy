import AppKit
import Combine
import AgentBuddyCore
import AgentBuddyMarkdown
import SwiftUI

/// One agent window's details: the prompts asked there as a tree, and where it runs.
@MainActor
final class SessionDetails: ObservableObject {
    /// "agent|server|session": a new Codex session's changes once Codex names it.
    private(set) var key: String
    let agent: Agent
    /// The server, for a session that ran on one.
    let host: String?
    private(set) var sessionID: String
    /// A new session, until its log is read: where it's to begin, how it may act,
    /// and whether its first prompt has gone.
    @Published private(set) var fresh: Fresh?
    /// A new Codex session took the id Codex gave it: the old key, the new.
    var onAdopt: ((String, String) -> Void)?

    struct Fresh: Equatable {
        var folder: String
        /// Claude Code's own default permission mode, which a new session takes.
        var mode: String?
        var started = false
        /// The first prompt failed: if the session wasn't made, the next begins it.
        var failed = false
        /// A branch: the session it's of, whose history it takes.
        var branchOf: Branch?
    }

    /// The session a branch is of: its id, its name, its prompts so far, and how
    /// its box would send (its mode, model and effort, which the branch keeps).
    struct Branch: Equatable {
        var sessionID: String
        var title: String
        var prompts: Int
        var request: PromptSender.Request
        /// From an earlier turn, not the latest: Claude Code's last answer message in it.
        var at: String?
        /// The name it's given (the agent keeps it as the session's).
        var name: String?
        /// The session's history through where it branches, shown until the branch's own log has it.
        var earlier: SessionHistory?
        /// Where that history's steps are read: the session's log.
        var earlierLog: String?
    }

    /// What the window shows: the session's history, or a branch's before its own
    /// log has it (the session's, through where it branches).
    var shownHistory: SessionHistory? {
        history ?? fresh?.branchOf?.earlier
    }

    /// Asked for a branch, from the ✎ menu (the latest turn) or a prompt's own
    /// Branch from Here: the window's controller makes it.
    var onBranch: ((SessionDetails, PromptTurn?) -> Void)?
    /// A Codex branch being made (codex app-server, here or on the server).
    @Published var branching = false

    /// Branch from Here: after this turn (nil: the latest).
    func branch(at turn: PromptTurn? = nil) {
        onBranch?(self, turn)
    }

    /// Whether a branch can begin after this turn: it ended, and the log says where.
    func canBranch(at turn: PromptTurn) -> Bool {
        canBranch && turn.endedAt != nil && turn.branchPoint != nil
    }

    /// The prompts a branch after `turn` takes: those on its line, up to it.
    func prompts(through turn: PromptTurn) -> Int {
        line(through: turn).count
    }

    /// Those prompts, the first first: `turn` and the ones it followed (not a rewind's others).
    func line(through turn: PromptTurn) -> [PromptTurn] {
        guard let turns = history?.turns else { return [] }
        let byID = Dictionary(turns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var line = [turn]
        var parent = turn.parent
        while let id = parent, let earlier = byID[id], line.count < 10_000 {
            line.append(earlier)
            parent = earlier.parent
        }
        return line.reversed()
    }
    @Published private(set) var info: WindowInfo
    @Published private(set) var history: SessionHistory?
    /// A read under way, shown: the first, or one that takes a while (a quick
    /// one isn't, or each would redraw the window twice).
    @Published private(set) var loading = false
    /// A read under way.
    private var busy = false
    @Published private(set) var problem: String?
    /// When the log was last read. Not published: the footer looks at it on a
    /// clock of its own, and a read that found nothing new redraws nothing.
    private(set) var loadedAt: Date?
    /// Each read, as it ends (for the self-test).
    let didRead = PassthroughSubject<Date, Never>()
    @Published private(set) var place: PlaceResult?
    @Published private(set) var jumping = false
    /// Why a jump, or a file or branch it was asked for, didn't go.
    @Published var jumpProblem: String?
    /// A prompt to show open, from the biggest jobs on the Token Usage page: let go of once shown.
    @Published var focus: String?
    /// Kept above other windows: those of every app on its desktop (the pin
    /// clicked), on every desktop, or only beside its session's own window.
    @Published private(set) var pinMode: PinMode = .off
    var pinned: Bool { pinMode != .off }
    /// The window, told when it's pinned or let go.
    var onPin: ((PinMode) -> Void)?

    enum PinMode: Equatable {
        case off
        /// Above every app's windows, on the desktop (Space) it's on.
        case desktop
        /// To its session's window (Jump to's): above it while it's in front, out of sight otherwise.
        case toWindow
        /// Above every window, on every desktop.
        case everywhere
    }
    @Published private(set) var now = Date()
    private(set) var path: String?
    private var modified: Date?
    /// The log as read last: one that grew is read on from there, not from the start.
    private let reading = SessionLogReading()
    /// The turns shown open, as read last: one at work is read on from there.
    private let stepsReading = StepsReading()
    /// What the last look for where it runs went by.
    private var placeAsked: PlaceFinder.Request?
    private var timer: Timer?
    private var ticks = 0
    /// Asked to read again while a read was under way: it may have missed the news.
    private var again = false

    /// What the agent did in each turn shown open, step by step: read when it's
    /// opened, and again with the history while it runs.
    @Published private(set) var steps: [String: TurnSteps] = [:]
    /// The turns shown open, those being read, and those read after they ended (they won't change).
    private var shownSteps: Set<String> = []
    private var readingSteps: Set<String> = []
    private var settledSteps: Set<String> = []

    struct TurnSteps: Equatable {
        var steps: [TurnStep]
        /// As the window's web view takes them.
        var json: String
    }
    /// Each time the log is read: the archive keeps the window's name and log.
    var onLearned: ((String, SessionHistory) -> Void)?

    /// What you're writing to the agent, and how sending it goes. The text is
    /// watched by the message box alone: typing doesn't redraw the history above it.
    let composing = MessageDraft()
    /// Searching its prompts and answers (⌘F).
    let search = HistorySearch()
    var draft: String {
        get { composing.text }
        set { composing.text = newValue }
    }
    @Published private(set) var starting = false
    @Published private(set) var sending: PromptSender.Started? {
        didSet { onSending?(key, sending) }
    }
    /// A prompt sent from here began or ended: the window may close before the
    /// agent answers, and one that opens again takes the prompt up where it was.
    var onSending: ((String, PromptSender.Started?) -> Void)?
    /// A prompt sent into the session kept open here ("Move here"): since when, until its turn ends.
    @Published private(set) var keptSince: Date?
    /// The kept session's phase, followed.
    private var keeping: AnyCancellable?
    @Published private(set) var sent: SendResult?
    /// A prompt just sent from here, shown where it goes until the session's log has it.
    @Published private(set) var pending: PendingPrompt?
    /// Whether the session's agent is at work now, as the watcher sees it.
    var isWorking: () -> Bool = { false }
    /// Whether any of the window shows.
    var isInSight: () -> Bool = { true }
    /// Out of sight, a look was skipped.
    private var missed = false
    private var stopping = false

    /// Prompts sent while one was under way: each goes as the one before ends,
    /// as Claude Code and Codex queue what's typed while they work.
    @Published private(set) var queued: [QueuedPrompt] = []

    struct QueuedPrompt: Identifiable, Equatable {
        let id = UUID()
        /// As it'll be sent: with the selection that went with it, and the box's choices then.
        var request: PromptSender.Request
        /// As typed: shown, and given back to the box.
        var typed: String
        var files: [URL]
        var attached: String?
        /// Codex, kept open here: being added to the answer under way.
        var joining = false

        static func == (a: QueuedPrompt, b: QueuedPrompt) -> Bool {
            a.id == b.id && a.joining == b.joining
        }
    }

    struct PendingPrompt: Equatable {
        var text: String
        var at: Date
        /// The selection that went with it: "main.rs, lines 10–12".
        var attached: String?
    }

    enum SendResult: Equatable {
        case notSent(String)
        case finished(Date)
        case failed(String)
    }

    /// Nil for a key that isn't an agent window's ("agent|server|session").
    /// - Parameter fresh: a new session, begun by the first prompt sent from the window.
    init?(key: String, info: WindowInfo, fresh: Fresh? = nil) {
        let parts = key.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let agent = Agent(rawValue: parts[0]), !parts[2].isEmpty else { return nil }
        self.key = key
        self.agent = agent
        host = parts[1].isEmpty ? nil : parts[1]
        sessionID = parts[2]
        self.info = info
        self.fresh = fresh
        path = info.path
    }

    /// A new session's window: Claude Code is given the id to take; Codex
    /// makes its own, and the window takes it once Codex says it.
    /// A branch's window, either agent's, takes its id once the agent says it, as a new Codex session's does.
    static func freshKey(agent: Agent, host: String?, branch: Bool = false) -> String {
        let short = UUID().uuidString.prefix(8).lowercased()
        let id = branch ? "branch-" + short : agent == .claude ? UUID().uuidString.lowercased() : "new-" + short
        return "\(agent.rawValue)|\(host ?? "")|\(id)"
    }

    /// Its id isn't the agent's yet: a new Codex session's, or a branch's, until its first prompt says it.
    var stillUnnamed: Bool {
        sessionID.hasPrefix("new-") || sessionID.hasPrefix("branch-")
    }

    /// For the snapshot mode: a history given, nothing read.
    init(preview history: SessionHistory, info: WindowInfo, host: String?, place: PlaceResult) {
        key = "\(history.agent.rawValue)|\(host ?? "")|\(history.sessionID)"
        agent = history.agent
        self.host = host
        sessionID = history.sessionID
        self.info = info
        self.history = history
        self.place = place
        loadedAt = Date()
    }

    var title: String {
        if history == nil, let fresh {
            if let branch = fresh.branchOf {
                return branch.name ?? "Branch of \(branch.title)"
            }
            return pending.map { String(($0.text.split(separator: "\n").first ?? "").prefix(80)) } ?? "New session"
        }
        return Self.title(agent: agent, history: history, info: info)
    }

    /// The folder it works in, whole: where a new session beside it would begin.
    var folder: String? {
        history?.cwd ?? fresh?.folder
    }

    /// Whether it can be branched: a Claude Code or Codex session (not a sub-agent's), read.
    var canBranch: Bool {
        guard agent == .claude || agent == .codex, let history, !history.isSubagent, !history.turns.isEmpty else { return false }
        if case .success? = sendPlan {
            return true
        }
        return false
    }

    var facts: String {
        if history == nil, let fresh {
            return [agent.clientName, URL(fileURLWithPath: fresh.folder).lastPathComponent, host.map { "on \($0)" },
                    fresh.branchOf == nil ? "new session" : "branch"]
                .compactMap { $0 }.joined(separator: " \u{00B7} ")
        }
        return Self.facts(agent: agent, host: host, history: history, info: info)
    }

    /// The session's name, else its first prompt's first line, else the agent's.
    static func title(agent: Agent, history: SessionHistory?, info: WindowInfo) -> String {
        history?.title ?? info.title
            ?? history?.turns.first.map { String(($0.text.split(separator: "\n").first ?? "").prefix(80)) }
            ?? agent.clientName
    }

    /// "Claude Code · head_show · on gpu · main · 3 finished jobs · 330M tokens".
    static func facts(agent: Agent, host: String?, history: SessionHistory?, info: WindowInfo) -> String {
        var parts = [agent.clientName]
        if let folder = history?.cwd ?? info.project.map({ "/" + $0 }) {
            parts.append(URL(fileURLWithPath: folder).lastPathComponent)
        }
        if let host {
            parts.append("on \(host)")
        }
        if let branch = history?.gitBranch, !branch.isEmpty, branch != "HEAD" {
            parts.append(branch)
        }
        if !info.finished.isEmpty {
            parts.append(info.finished.count == 1 ? "1 finished job" : "\(info.finished.count) finished jobs")
        }
        if let tokens = history?.sessionTokens.total, tokens > 0 {
            let perJob = history?.turns.contains { !$0.usage.isEmpty } ?? false
            parts.append("\(TokenStatistics.compact(tokens)) tokens\(perJob ? "" : " in the session")")
        }
        return parts.joined(separator: " · ")
    }

    /// The prompt asked last.
    var latestID: String? {
        shownHistory?.turns.max { $0.askedAt < $1.askedAt }?.id
    }

    /// The prompts whose turn reminded you: each job belongs to the last prompt asked before it finished.
    var remindedTurns: Set<String> {
        Self.remindedTurns(history, finished: info.finished)
    }

    static func remindedTurns(_ history: SessionHistory?, finished: [Date]) -> Set<String> {
        guard let turns = history?.turns.sorted(by: { $0.askedAt < $1.askedAt }), !turns.isEmpty else { return [] }
        var ids = Set<String>()
        for finished in finished {
            if let turn = turns.last(where: { $0.askedAt <= finished.addingTimeInterval(1) }) {
                ids.insert(turn.id)
            }
        }
        return ids
    }

    func update(info: WindowInfo) {
        if info != self.info {
            self.info = info
            path = path ?? info.path
        }
    }

    // MARK: - Loading

    func start() {
        followKept()
        load()
        timer?.invalidate()
        // Each window at its own moment in the five seconds: many open at once
        // don't all look (and redraw) together.
        Self.opened += 1
        let tick = Timer(fire: Date().addingTimeInterval(5 + Double(Self.opened % 10) * 0.5), interval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick.tolerance = 0.25
        RunLoop.main.add(tick, forMode: .default)
        timer = tick
    }

    /// Windows opened so far, for their clocks' moments.
    private static var opened = 0

    func stop() {
        timer?.invalidate()
        timer = nil
        // Its window closed while it listened: nothing left to write into.
        VoiceInput.shared.stop(if: composing)
    }

    /// Reads the history again: the local log at once (on from where it was
    /// last read, unless `whole`), a server's over SSH.
    func load(whole: Bool = false) {
        // A new session has no log until its first prompt has gone.
        if fresh?.started == false {
            return
        }
        if whole {
            reading.forget()
            stepsReading.forget()
        }
        guard !busy else {
            again = true
            return
        }
        busy = true
        if history == nil {
            loading = true
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if let self, self.busy, !self.loading {
                    self.loading = true
                }
            }
        }
        let (agent, host, path, sessionID, reading) = (self.agent, self.host, self.path, self.sessionID, self.reading)
        // The turns shown open and still going, read with it (a log here): what
        // the read brings shows at once, in one redraw.
        let open = host != nil || agent == .copilot ? [] : shownSteps.subtracting(settledSteps).subtracting(readingSteps)
        readingSteps.formUnion(open)
        let stepsReading = self.stepsReading
        Task.detached(priority: .userInitiated) { [weak self] in
            let (result, modified) = Self.read(agent: agent, host: host, path: path, sessionID: sessionID, reading: reading)
            var steps: [(id: String, steps: TurnSteps?, ended: Bool)] = []
            if case .success(let history) = result {
                for id in open {
                    guard let turn = history.turns.first(where: { $0.id == id }) else { continue }
                    let read = Self.turnSteps(agent: agent, host: nil, path: history.logPath ?? path, sessionID: sessionID, turn: turn,
                                              cwd: history.cwd, reading: stepsReading)
                    steps.append((id, read, turn.endedAt != nil))
                }
            }
            await self?.finish(result, modified: modified, steps: steps, asked: open)
        }
    }

    /// Blocking: a session's history, from its log here or over SSH from the
    /// server; with the log's modification time, for one here.
    /// - Parameter reading: the log here as read before, to read on from there.
    nonisolated static func read(
        agent: Agent, host: String?, path: String?, sessionID: String, reading: SessionLogReading? = nil
    ) -> (Result<SessionHistory, ReadError>, Date?) {
        if let host {
            // Without a recorded path, the server looks for the session by its id.
            return (RemoteHistory.fetch(host: host, agent: agent, path: path, sessionID: sessionID), nil)
        }
        guard let file = path ?? SessionHistoryReader.locate(agent: agent, sessionID: sessionID) else {
            return (.failure(ReadError("Agent Buddy can't find this session's log on this Mac.")), nil)
        }
        let modified = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        var read = SessionHistoryReader.read(agent: agent, path: file, reading: reading)
        // A Codex thread another program has open: Codex refuses a second writer.
        // Agent Buddy's own prompt holds it too while the agent answers; that's
        // this session at work, which the window says in its own words.
        if agent == .codex, case .success(var history) = read {
            history.openElsewhere = CodexWriter.holder(thread: history.sessionID, includingOurs: false)
            read = .success(history)
        }
        return (read, modified)
    }

    private func finish(
        _ result: Result<SessionHistory, ReadError>, modified: Date?, steps read: [(id: String, steps: TurnSteps?, ended: Bool)] = [],
        asked: Set<String> = []
    ) {
        busy = false
        if loading {
            loading = false
        }
        let now = Date()
        loadedAt = now
        didRead.send(now)
        self.modified = modified ?? self.modified
        switch result {
        case .success(let history):
            // Unchanged, it's left alone: nothing on screen redraws for nothing.
            if self.history != history {
                self.history = history
            }
            // A new session, begun: an agent window like any other now.
            if fresh != nil {
                fresh = nil
            }
            readingSteps.subtract(asked)
            for turn in read {
                gotSteps(turn.id, turn.steps, ended: turn.ended)
            }
            if problem != nil {
                problem = nil
            }
            path = path ?? history.logPath
            onLearned?(key, history)
            // Read: connected at once, if Settings asks for it.
            connectIfWanted()
            // The log has the prompt sent from here: it shows as itself now.
            if let pending, Self.recorded(pending, in: history, ended: inFlight == nil && sent != nil) {
                self.pending = nil
            }
        case .failure(let error):
            readingSteps.subtract(asked)
            if let fresh, history == nil {
                // A new session's log isn't there until the agent has begun it. Its
                // first prompt failed with none: the next prompt begins it.
                if fresh.failed {
                    self.fresh?.started = false
                    self.fresh?.failed = false
                }
            } else if problem != error.message {
                problem = error.message
            }
        }
        // Again only if what it's found by changed (the clock looks every few seconds anyway).
        if placeRequest != placeAsked {
            findPlace()
        }
        // A turn shown open that's still going, not read with it: its steps again.
        for id in shownSteps where !settledSteps.contains(id) && !read.contains(where: { $0.id == id }) {
            readSteps(id)
        }
        if again {
            again = false
            load()
        }
    }

    // MARK: - A turn's steps

    /// A turn shown open: its steps are read, and kept up while it runs.
    func showSteps(_ id: String) {
        shownSteps.insert(id)
        readSteps(id)
    }

    func hideSteps(_ id: String) {
        shownSteps.remove(id)
    }

    private func readSteps(_ id: String) {
        guard agent != .copilot, !readingSteps.contains(id), !settledSteps.contains(id),
              let shown = shownHistory, let turn = shown.turns.first(where: { $0.id == id })
        else { return }
        readingSteps.insert(id)
        let ended = turn.endedAt != nil
        // A branch's history before its own log has it: the steps from the session's log.
        let branch = history == nil ? fresh?.branchOf : nil
        let (agent, host, cwd, reading) = (self.agent, self.host, shown.cwd, stepsReading)
        let (path, sessionID) = branch.map { ($0.earlierLog, $0.sessionID) } ?? (self.path, self.sessionID)
        Task.detached(priority: .userInitiated) { [weak self] in
            let read = Self.turnSteps(agent: agent, host: host, path: path, sessionID: sessionID, turn: turn, cwd: cwd, reading: reading)
            await self?.gotSteps(id, read, ended: ended)
        }
    }

    /// Blocking: a turn's steps, from the log here (read on from where it was) or the server's.
    nonisolated private static func turnSteps(
        agent: Agent, host: String?, path: String?, sessionID: String, turn: PromptTurn, cwd: String?, reading: StepsReading
    ) -> TurnSteps? {
        var read: [TurnStep]?
        if let host {
            read = try? RemoteHistory.steps(host: host, agent: agent, path: path, sessionID: sessionID, turn: turn, cwd: cwd).get()
        } else if let path {
            read = SessionHistoryReader.steps(agent: agent, path: path, turn: turn, cwd: cwd, reading: reading)
        }
        let json = read.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        return read.flatMap { steps in json.map { TurnSteps(steps: steps, json: $0) } }
    }

    private func gotSteps(_ id: String, _ read: TurnSteps?, ended: Bool) {
        readingSteps.remove(id)
        guard let read else { return }
        if steps[id] != read {
            steps[id] = read
        }
        if ended {
            settledSteps.insert(id)
        }
    }

    /// Looks again for where it runs, and rereads a local log that grew. A
    /// server's log is read when the app sees the session start or stop working
    /// or finish a job (`SessionDetailsController.refresh`), and every 30 seconds
    /// while it works.
    private func tick() {
        let date = Date()
        // What the window shows of the time goes by days (a prompt's time, "since"):
        // told at midnight, not at each look, which would redraw all of it.
        if !Calendar.current.isDate(date, inSameDayAs: now) {
            now = date
        }
        ticks += 1
        if let pending, date.timeIntervalSince(pending.at) > 15 * 60 {
            self.pending = nil
        }
        // A prompt sent from here is followed even out of sight: its end is told
        // (on a server, over SSH, less often while it's out of sight).
        let inSight = isInSight()
        if sending != nil, host == nil || ticks % (inSight ? 2 : 6) == 0 {
            checkSending()
        }
        // A new session begun: read until its log shows (a server's every other look).
        if fresh?.started == true, history == nil, host == nil || ticks % 2 == 0 {
            load()
        }
        // A prompt waiting (for a session at work elsewhere, say): sent once it's
        // free, in sight or not.
        if !queued.isEmpty {
            sendNextQueued()
        }
        connectIfWanted(now: date)
        // Out of sight (covered by other windows, or in the Dock), nothing is
        // read or looked for: many windows open cost what the ones in sight do.
        // It catches up as soon as it shows again.
        guard inSight else {
            missed = true
            return
        }
        missed = false
        look()
    }

    /// The window shows again: what it missed. The one in front at once; others
    /// shown with it each in turn, a moment apart, so many windows coming back
    /// together (Agent Buddy brought forward) don't all redraw at once.
    func cameIntoSight(inFront: Bool) {
        guard missed else { return }
        missed = false
        let turn = inFront ? 0 : Self.catchingUp + 1
        Self.catchingUp += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3 * Double(turn)) { [weak self] in
            Self.catchingUp -= 1
            guard let self else { return }
            if self.host != nil, self.sending != nil || self.isWorking() || self.heldElsewhere != nil {
                self.load()
            }
            self.look()
        }
    }

    /// Windows catching up now.
    private static var catchingUp = 0

    /// Where it runs, and the log again if it grew (or a server's, now and then).
    private func look() {
        findPlace()
        if sending != nil {
            // A server's log is read again now and then, to show the reply coming.
            if host != nil, ticks % 3 == 0 {
                load()
            }
        } else if host != nil, ticks % 6 == 0, isWorking() {
            load()
        } else if host != nil, ticks % 4 == 0, heldElsewhere != nil, !busy {
            // Waiting for the program that has the thread open to let go of it.
            load()
        }
        guard host == nil, !busy, let file = path else { return }
        let changed = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        if let changed, changed != modified {
            load()
        } else if heldElsewhere != nil, ticks % 2 == 0 {
            load()
        }
    }

    private var placeRequest: PlaceFinder.Request {
        PlaceFinder.Request(
            agent: agent, sessionID: history?.sessionID ?? sessionID, host: host, client: history?.client,
            folders: history?.folders ?? [])
    }

    private func findPlace() {
        let request = placeRequest
        placeAsked = request
        Task.detached(priority: .utility) { [weak self] in
            let result = PlaceFinder.find(request)
            await self?.setPlace(result)
        }
    }

    private func setPlace(_ result: PlaceResult) {
        if place != result {
            place = result
        }
    }

    /// Pinned or let go with the other tabs of its window.
    func showPinned(_ mode: PinMode) {
        pinMode = mode
    }

    /// The pin clicked: above all windows on its desktop, or let go.
    func togglePin() {
        pin(pinned ? .off : .desktop)
    }

    func pin(_ mode: PinMode) {
        pinMode = mode
        onPin?(mode)
    }

    /// The app its session's window is in, for the pin's words ("VS Code").
    var pinnedApp: String? {
        if case .found(let place)? = place {
            return place.appName
        }
        return nil
    }

    func jump() {
        guard case .found(let place) = place, !jumping else { return }
        jumping = true
        jumpProblem = nil
        Task {
            jumpProblem = await Jumper.go(place)
            jumping = false
        }
    }

    /// Opens a file an answer names, at its line, where the session runs (see FileOpener).
    func openFile(_ target: String) {
        guard let mention = FileMention.parse(target) else { return }
        let found: SessionPlace? = if case .found(let place) = place { place } else { nil }
        let host = self.host
        var folders: [String] = []
        for folder in [history?.cwd].compactMap({ $0 }) + (history?.folders ?? []) where !folders.contains(folder) {
            folders.append(folder)
        }
        if folders.isEmpty, let project = info.project {
            folders = ["/" + project]
        }
        jumpProblem = nil
        Task {
            let way = await Task.detached(priority: .userInitiated) {
                FileOpener.way(mention, folders: folders, host: host, place: found)
            }.value
            switch way {
            case .success(let way):
                Diagnostics.log("open file from \(key): \(FileOpener.describe(way))")
                jumpProblem = await FileOpener.open(way)
                if let problem = jumpProblem {
                    Diagnostics.log("open file: \(problem)")
                }
            case .failure(let problem):
                Diagnostics.log("open file from \(key): \(problem.message)")
                jumpProblem = problem.message
            }
        }
    }

    func revealLog() {
        guard host == nil, let file = path ?? SessionHistoryReader.locate(agent: agent, sessionID: sessionID) else { return }
        // OpenCode's "log" is a session in its database: the database.
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.components(separatedBy: "#")[0])])
    }

    // MARK: - Sending a prompt

    /// The session as it would be resumed with `prompt`.
    /// The session as it would be resumed with `prompt`, as the message box has chosen.
    func sendRequest(_ prompt: String) -> PromptSender.Request? {
        sessionRequest(prompt)?.with(composing.options)
    }

    /// The session as it would be resumed, as it is.
    func sessionRequest(_ prompt: String) -> PromptSender.Request? {
        if let history {
            return PromptSender.Request(history: history, host: host, prompt: prompt)
        }
        guard let fresh else { return nil }
        if let branch = fresh.branchOf {
            // As the session's own box would send, to a branch of it: forked by the
            // first prompt, then the branch's own.
            var request = branch.request
            request.prompt = prompt
            request.attachments = []
            request.isNew = false
            request.fork = !fresh.started
            request.forkAt = fresh.started ? nil : branch.at
            request.name = fresh.started ? nil : branch.name
            request.sessionID = fresh.started ? sessionID : branch.sessionID
            return request
        }
        var request = PromptSender.Request(agent: agent, sessionID: sessionID, host: host, folder: fresh.folder, prompt: prompt,
                                           permissionMode: fresh.mode)
        request.isNew = !fresh.started
        return request
    }

    /// Reads what @ and / offer, here or on the server.
    /// - Parameter again: even if they were read in the last five minutes (a read that found no files, say).
    func loadSuggestions(again: Bool = false) {
        guard again || composing.suggestionsRead.map({ Date().timeIntervalSince($0) > 300 }) ?? true else { return }
        composing.suggestionsRead = Date()
        let (agent, host, folder) = (self.agent, self.host, sessionRequest("\u{2026}")?.folder)
        Task.detached(priority: .utility) { [weak self] in
            let files = folder.map { ProjectFiles.list(folder: $0, host: host) }
            let commands = AgentCommands.list(agent: agent, folder: folder, host: host)
            await self?.gotSuggestions(files: try? files?.get(), commands: try? commands.get())
        }
    }

    private func gotSuggestions(files: [String]?, commands: [AgentCommand]?) {
        composing.projectFiles = files ?? composing.projectFiles
        composing.commands = commands ?? composing.commands
        // Typed while they were being read: shown now.
        if composing.suggestions.isShown {
            composing.suggestions.update()
        }
    }

    /// Asks Codex (here, or on the server) which models it has, for the message box's menu.
    func loadModels() {
        guard agent == .codex, composing.codexModels == nil, !composing.askingModels else { return }
        composing.askingModels = true
        let host = self.host
        Task.detached(priority: .utility) { [weak self] in
            let listed = CodexModels.list(host: host)
            await self?.gotModels(listed)
        }
    }

    private func gotModels(_ listed: Result<[CodexModel], ReadError>) {
        composing.askingModels = false
        switch listed {
        case .success(let models): composing.codexModels = models
        case .failure(let problem): composing.modelsProblem = problem.message
        }
    }

    /// How a prompt would be sent, or why none can be.
    var sendPlan: Result<PromptSender.Plan, ReadError>? {
        guard let request = sendRequest("…") else { return nil }
        if history?.isSubagent == true {
            return .failure(ReadError("This is a sub-agent's thread: send to the session that started it."))
        }
        return PromptSender.plan(request)
    }

    var canSend: Bool {
        guard case .success? = sendPlan, free || willQueue else { return false }
        return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether a prompt can go at once: nothing under way from here, and the session free.
    var free: Bool {
        guard case .success? = sendPlan, !starting, inFlight == nil else { return false }
        if SessionKeeper.shared.isKept(key) {
            // Kept open here: it takes a prompt whenever it's not on one.
            return SessionKeeper.shared.phases[key] == .ready
        }
        return !isWorking() && history?.openElsewhere == nil
    }

    /// A prompt sent from here stopped (Stop, Send Now): the app is told, so the
    /// session doesn't count as at work for the turn that was stopped.
    var onStopped: (() -> Void)?

    /// Whether a prompt waiting can go now (Send Now): what's under way is a
    /// prompt sent from here (it can be stopped), or Codex kept open here at work
    /// (it takes it into the answer).
    var canSendNow: Bool {
        guard !stopping else { return false }
        return inFlight != nil || SessionKeeper.shared.isKept(key) && SessionKeeper.shared.phases[key] == .working
    }

    /// Send Now: the prompt waiting goes at once. Codex kept open here takes it
    /// into the answer under way, as steering does in Codex; else what's under way
    /// stops, as Stop does (the others waiting stay), and this goes first.
    func sendNow(_ id: UUID) {
        guard canSendNow, let index = queued.firstIndex(where: { $0.id == id }), !queued[index].joining else { return }
        let kept = SessionKeeper.shared.isKept(key)
        let waiting = queued[index]
        if agent == .codex, kept, SessionKeeper.shared.phases[key] == .working,
           host == nil || waiting.files.allSatisfy({ PromptSender.isImage($0.path) }) {
            queued[index].joining = true
            Diagnostics.log("send now: into the answer under way in \(key)")
            join(queued[index])
            return
        }
        queued.remove(at: index)
        queued.insert(waiting, at: 0)
        stopping = true
        Diagnostics.log("send now: stopping what's under way in \(key), then sending the prompt chosen")
        if kept {
            SessionKeeper.shared.interrupt(key)
        } else if let started = sending {
            onStopped?()
            Task.detached(priority: .userInitiated) { PromptSender.stop(started) }
            // Its end told at once, not at the window's next look.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                self?.checkSending()
            }
        }
    }

    /// Whether what's sent now waits its turn: a prompt is under way (from
    /// here or elsewhere), or others are waiting already.
    var willQueue: Bool {
        guard case .success? = sendPlan else { return false }
        if SessionKeeper.shared.isKept(key) {
            guard let phase = SessionKeeper.shared.phases[key], [.opening, .ready, .working].contains(phase) else { return false }
        } else if history?.openElsewhere != nil {
            return false
        }
        return !free || !queued.isEmpty
    }

    /// Whether what's sent now joins the answer under way: Codex kept open here, at work.
    var joinsTurn: Bool {
        agent == .codex && SessionKeeper.shared.isKept(key) && SessionKeeper.shared.phases[key] == .working && queued.isEmpty
            && (host == nil || composing.files.allSatisfy { PromptSender.isImage($0.path) })
    }

    /// Since when a prompt from here has been under way: sent on its own, or into the session kept open here.
    var inFlight: Date? {
        sending?.at ?? keptSince
    }

    /// A prompt under way, sent from here or typed elsewhere: moving the session
    /// here now would resume it beside that turn, which then answers into a
    /// conversation the kept session can't see.
    var busyForMove: Bool {
        inFlight != nil || isWorking()
    }

    /// Another program with the Codex thread open (not Agent Buddy keeping it).
    var heldElsewhere: String? {
        SessionKeeper.shared.isKept(key) ? nil : history?.openElsewhere
    }

    /// "Free It": the program holding this Codex thread is asked to let go of
    /// it (after asking you), so the box can send again. Closing the chat there
    /// isn't enough: that program's Codex keeps the thread until it ends.
    func freeThread() {
        guard let request = sendRequest("\u{2026}") else { return }
        SessionKeeper.shared.free(key, request: request) { [weak self] freed in
            guard freed else { return }
            self?.load()
        }
    }

    /// "Move here": the session opened in the background, for the box to send into.
    func moveHere() {
        guard !busyForMove, let request = sendRequest("\u{2026}") else { return }
        SessionKeeper.shared.moveHere(key, request: request)
    }

    /// "Let go", by hand: not connected again by itself until the window opens again.
    func letGo() {
        letGoByHand = true
        SessionKeeper.shared.letGo(key)
    }

    /// Whether this window connects to its session as it opens (Settings).
    var connects: () -> Bool = { false }
    private var letGoByHand = false
    private var lastConnect: Date?
    /// Tries since the last connection that held: a session that can't open isn't tried forever.
    private var failedConnects = 0

    /// Connects the window to its session, as Move here does, if Settings asks
    /// for it: once the window has read the session, while nothing's under way,
    /// never taking a Codex thread another program has open; and again if the
    /// connection drops, at most every 30 seconds.
    func connectIfWanted(now: Date = Date()) {
        guard connects(), !letGoByHand, agent == .claude || agent == .codex, history != nil,
              history?.isSubagent != true, case .success? = sendPlan else { return }
        switch SessionKeeper.shared.phases[key] {
        case .ready?, .working?, .opening?, .waiting?:
            failedConnects = 0
            return
        case .failed?, nil:
            break
        }
        guard !busyForMove, heldElsewhere == nil, failedConnects < 3,
              lastConnect.map({ now.timeIntervalSince($0) >= 30 }) ?? true else { return }
        if SessionKeeper.shared.phases[key] != nil {
            failedConnects += 1
        }
        lastConnect = now
        Diagnostics.log("keep: connecting \(key) as its window opened")
        moveHere()
    }

    private func followKept() {
        keeping = SessionKeeper.shared.$phases.map { [key] in $0[key] }.removeDuplicates().sink { [weak self] phase in
            DispatchQueue.main.async { self?.keptPhase(phase) }
        }
    }

    /// The kept session's turn ended (or the session did): how it went, and the log again.
    private func keptPhase(_ phase: SessionKeeper.Phase?) {
        guard keptSince != nil, phase != .working else { return }
        keptSince = nil
        if case .failed(let why)? = phase {
            sent = .failed(why)
        } else if phase == nil {
            sent = .failed("Let go before it finished.")
        } else if let problem = SessionKeeper.shared.problems[key] {
            sent = .failed(stopping ? "Stopped." : CodexWriter.plain(problem))
        } else {
            sent = .finished(Date())
        }
        stopping = false
        load()
        sendNextQueued()
    }

    /// Sends what's typed; `context` (a selection made elsewhere) goes before it,
    /// as an editor's selection does, and `attached` says what it was.
    /// `onSent` runs once the agent has started on it.
    func send(context: String? = nil, attached: String? = nil, onSent: (() -> Void)? = nil) {
        // Said and sent in one breath: the microphone stops, and its last words
        // are in the box already.
        VoiceInput.shared.stop(if: composing)
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Codex runs its custom prompts only in its terminal: one typed with / is filled in here.
        let asked = agent == .codex ? AgentCommands.expand(typed, with: composing.commands ?? []) ?? typed : typed
        guard canSend, let request = sendRequest(context.map { $0 + "\n\n" + asked } ?? asked) else { return }
        let files = composing.files
        let attached = ([attached] + files.map { Optional($0.lastPathComponent) }).compactMap { $0 }.joined(separator: ", ")
        let shown = attached.isEmpty ? nil : attached
        if willQueue {
            let joining = joinsTurn
            draft = ""
            composing.files = []
            onSent?()
            queued.append(QueuedPrompt(request: request, typed: typed, files: files, attached: shown, joining: joining))
            if joining, let added = queued.last {
                join(added)
            } else {
                Diagnostics.log("queued a prompt for \(key)")
                sendNextQueued()
            }
            return
        }
        dispatch(request, typed: typed, files: files, attached: shown, from: SendOrigin(box: true, onSent: onSent))
    }

    /// Where a prompt came from, and who's told how it went.
    struct SendOrigin {
        /// Typed in the box: the box empties once it's gone. Else (a prompt that
        /// waited its turn) words that can't go come back to the box.
        var box = false
        var onSent: (() -> Void)?
    }

    /// Sends it now: into the session kept open here, or on its own.
    private func dispatch(_ request: PromptSender.Request, typed: String, files: [URL], attached shown: String?, from origin: SendOrigin) {
        // Queued while a new session began: to the session as it is now (its id, begun).
        var request = request
        if history == nil, let fresh {
            if let branch = fresh.branchOf {
                request.isNew = false
                request.fork = !fresh.started
                request.forkAt = fresh.started ? nil : branch.at
                request.name = fresh.started ? nil : branch.name
                request.sessionID = fresh.started ? sessionID : branch.sessionID
            } else {
                request.sessionID = sessionID
                request.isNew = !fresh.started
            }
        }
        // Into a session kept open here, images go with the prompt itself; any
        // other file (and, sent on its own, any file) is named for the agent to
        // open where it runs: copied to the server first, for one there.
        let kept = SessionKeeper.shared.isKept(key)
        let images = kept ? files.filter { PromptSender.isImage($0.path) } : []
        let named = files.filter { !images.contains($0) }
        // Here, Codex is given an image by its path, which a comma would split.
        let paths = named.map { request.agent == .codex && PromptSender.isImage($0.path) ? PromptSender.withoutCommas($0).path : $0.path }
        sent = nil
        stopping = false
        if kept, request.host == nil || named.isEmpty {
            var sending = request
            sending.attachments = paths
            return sendKept(sending, images: images, prompt: typed, attached: shown, from: origin)
        }
        starting = true
        Task.detached(priority: .userInitiated) { [weak self] in
            var sending = request
            sending.attachments = paths
            if let host = request.host, !named.isEmpty {
                switch RemoteFiles.put(named, host: host) {
                case .success(let copied):
                    sending.attachments = copied
                case .failure(let problem):
                    await self?.didStart(.failure(problem), prompt: typed, attached: nil, from: origin)
                    return
                }
            }
            if kept {
                await self?.sendKept(sending, images: images, prompt: typed, attached: shown, from: origin)
            } else {
                let result = PromptSender.start(sending)
                await self?.didStart(result, prompt: typed, attached: shown, from: origin)
            }
        }
    }

    /// Into the session kept open here, as if typed there.
    private func sendKept(_ request: PromptSender.Request, images: [URL], prompt: String, attached: String?, from origin: SendOrigin) {
        starting = false
        switch SessionKeeper.shared.send(key, request, images: images) {
        case .success:
            keptSince = Date()
            if origin.box {
                draft = ""
                composing.files = []
            }
            origin.onSent?()
            pending = PendingPrompt(text: prompt, at: Date(), attached: attached)
            Diagnostics.log("sent a prompt into \(key), kept open here")
        case .failure(let problem):
            notSent(problem.message, prompt: prompt, from: origin)
        }
    }

    /// It couldn't go: said here; a prompt that waited its turn comes back to the box.
    private func notSent(_ problem: String, prompt: String, from origin: SendOrigin) {
        sent = .notSent(problem)
        if !origin.box {
            giveBack(prompt)
        }
    }

    /// A send began (or didn't); the self-test calls it as if one had.
    func didStart(
        _ result: Result<PromptSender.Started, ReadError>, prompt: String, attached: String?, fromBox: Bool, onSent: (() -> Void)?
    ) {
        didStart(result, prompt: prompt, attached: attached, from: SendOrigin(box: fromBox, onSent: onSent))
    }

    private func didStart(_ result: Result<PromptSender.Started, ReadError>, prompt: String, attached: String?, from origin: SendOrigin) {
        starting = false
        switch result {
        case .success(let started):
            sending = started
            if fresh != nil, history == nil {
                fresh?.started = true
                fresh?.failed = false
                if stillUnnamed {
                    learnSession(started)
                }
            }
            if origin.box {
                draft = ""
                composing.files = []
            }
            origin.onSent?()
            // Shown at once where it goes, as the latest prompt, until the log has it.
            pending = PendingPrompt(text: prompt, at: started.at, attached: attached)
            Diagnostics.log("sent a prompt to \(key), pid \(started.pid), its output in \(started.log)")
        case .failure(let problem):
            Diagnostics.log("couldn't send a prompt to \(key): \(problem.message)")
            notSent(problem.message, prompt: prompt, from: origin)
        }
    }

    /// A new Codex session, or a branch: its id, as the agent says it in its
    /// output's first lines, becomes the window's.
    private func learnSession(_ started: PromptSender.Started) {
        let wait: UInt64 = started.host == nil ? 500_000_000 : 2_000_000_000
        Task { [weak self] in
            for _ in 0..<(started.host == nil ? 120 : 60) {
                try? await Task.sleep(nanoseconds: wait)
                guard let self, self.stillUnnamed else { return }
                let ended = self.sending != started
                if let named = await Task.detached(priority: .utility, operation: { PromptSender.newSession(started) }).value {
                    self.adopt(named)
                    return
                }
                if ended {
                    return
                }
            }
        }
    }

    /// The window becomes the session the agent made (a new one, or a branch).
    private func adopt(_ thread: String) {
        guard sessionID != thread else { return }
        let old = key
        sessionID = thread
        key = "\(agent.rawValue)|\(host ?? "")|\(thread)"
        followKept()
        Diagnostics.log("the new session \(old) is \(key)")
        onAdopt?(old, key)
        objectWillChange.send()
        load()
    }

    /// The next prompt waiting, once nothing's under way.
    private func sendNextQueued() {
        guard let next = queued.first, !next.joining, free else { return }
        queued.removeFirst()
        Diagnostics.log("sending the next queued prompt to \(key)")
        dispatch(next.request, typed: next.typed, files: next.files, attached: next.attached, from: SendOrigin())
    }

    /// Codex kept open here: added to the answer under way, as typing while
    /// Codex works does; should Codex not take it, it waits its turn instead.
    private func join(_ waiting: QueuedPrompt) {
        let images = waiting.files.filter { PromptSender.isImage($0.path) }
        var request = waiting.request
        request.attachments = waiting.files.filter { !images.contains($0) }.map(\.path)
        let id = waiting.id
        SessionKeeper.shared.steer(key, request, images: images) { [weak self] joined in
            guard let self, let index = self.queued.firstIndex(where: { $0.id == id }) else { return }
            if joined {
                self.queued.remove(at: index)
                Diagnostics.log("added a prompt to the answer under way in \(self.key)")
                self.load()
            } else {
                self.queued[index].joining = false
                self.sendNextQueued()
            }
        }
    }

    /// A queued prompt taken back: its words return to the box, if the box is empty.
    func unqueue(_ id: UUID) {
        guard let index = queued.firstIndex(where: { $0.id == id }), !queued[index].joining else { return }
        let taken = queued.remove(at: index)
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft = taken.typed
            composing.files = taken.files
        }
    }

    /// Words that couldn't go, back in the box (before what's being typed).
    private func giveBack(_ words: String) {
        draft = [words, draft].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
    }

    /// Stopped: what was waiting goes back in the box, as Claude Code does.
    private func takeBackQueued() {
        let waiting = queued.filter { !$0.joining }
        guard !waiting.isEmpty else { return }
        queued.removeAll { !$0.joining }
        draft = (waiting.map(\.typed) + [draft]).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
        composing.files += waiting.flatMap(\.files)
    }

    func stopSending() {
        takeBackQueued()
        if keptSince != nil, !stopping {
            stopping = true
            SessionKeeper.shared.interrupt(key)
            return
        }
        guard let started = sending, !stopping else { return }
        stopping = true
        onStopped?()
        Task.detached(priority: .userInitiated) { PromptSender.stop(started) }
    }

    /// A prompt sent from this session's window before it closed, still being
    /// answered: the window that opens again takes it up as its own, so it
    /// shows as under way and Stop stops it.
    func resume(_ started: PromptSender.Started) {
        guard sending == nil, keptSince == nil else { return }
        Task.detached(priority: .utility) { [weak self] in
            let status = PromptSender.status(started)
            await self?.resumed(started, running: status == .running)
        }
    }

    private func resumed(_ started: PromptSender.Started, running: Bool) {
        guard sending == nil, keptSince == nil else { return }
        guard running else {
            // Answered while the window was closed: there's nothing to take up.
            onSending?(key, nil)
            return
        }
        sending = started
        Diagnostics.log("\(key): the prompt sent before its window closed is still being answered")
    }

    private func checkSending() {
        guard let started = sending else { return }
        Task.detached(priority: .utility) { [weak self] in
            let status = PromptSender.status(started)
            await self?.sendingIs(status, for: started)
        }
    }

    private func sendingIs(_ status: PromptSender.Status?, for started: PromptSender.Started) {
        guard sending == started, let status, status != .running else { return }
        sending = nil
        switch status {
        case .finished:
            sent = .finished(Date())
            Diagnostics.log("the prompt sent to \(key) finished")
        case .failed(let why):
            sent = .failed(stopping ? "Stopped." : CodexWriter.plain(why))
            Diagnostics.log("the prompt sent to \(key) ended: \(stopping ? "stopped" : why)")
            if fresh != nil, history == nil {
                fresh?.failed = true
            }
            // Never reached the session: its text goes back in the box.
            if let pending, history.map({ !Self.recorded(pending, in: $0) }) ?? true {
                if draft.isEmpty {
                    draft = pending.text
                }
                self.pending = nil
            }
        case .running:
            break
        }
        load()
        sendNextQueued()
    }

    /// For the self-test's picture: a prompt as if just sent.
    func showPending(_ text: String, attached: String? = nil) {
        pending = PendingPrompt(text: text, at: Date(), attached: attached)
    }

    /// For the tour's pictures: a turn's steps, as if read.
    func preview(steps: TurnSteps, for id: String) {
        self.steps[id] = steps
        settledSteps.insert(id)
    }

    /// For the snapshot's picture: prompts as if sent while one was under way.
    func previewQueued(_ texts: [String]) {
        queued = texts.compactMap { text in sessionRequest(text).map { QueuedPrompt(request: $0, typed: text, files: [], attached: nil) } }
    }

    /// For the probe: a prompt as if sent from here and still under way, its program `started`.
    func showSending(_ started: PromptSender.Started, text: String) {
        sending = started
        pending = PendingPrompt(text: text, at: started.at)
    }

    /// Whether the session's log has the prompt sent from here: the same words,
    /// asked after it went (give or take a server's clock).
    /// - Parameter ended: the prompt's turn is over (as Agent Buddy saw it end): a
    ///   prompt asked since it was sent, and ended, is it, whatever its words (a
    ///   context sent with it can change how the log has them).
    static func recorded(_ pending: PendingPrompt, in history: SessionHistory, ended: Bool = false) -> Bool {
        func words(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let sent = words(pending.text)
        let start = String(sent.prefix(200))
        return history.turns.contains { turn in
            guard turn.askedAt >= pending.at.addingTimeInterval(-600) else { return false }
            let logged = words(turn.text)
            if logged == sent || logged.hasPrefix(String(sent.prefix(300))) || sent.hasPrefix(String(logged.prefix(300))) {
                return true
            }
            if !start.isEmpty, logged.contains(start) {
                return true
            }
            return ended && turn.endedAt != nil && turn.askedAt >= pending.at.addingTimeInterval(-60)
        }
    }
}

// MARK: - The window

/// One window per agent window, raised again when its reminder is clicked again.
@MainActor
final class SessionDetailsController {
    private var windows: [String: (window: NSWindow, details: SessionDetails)] = [:]
    /// How opaque agent windows are (Settings › Appearance).
    var opacity: Double = 1 {
        didSet {
            for open in windows.values {
                open.window.alphaValue = opacity
            }
        }
    }
    private var closing: [NSObjectProtocol] = []
    /// Whether new agent windows open as tabs of the one in front.
    let tabs = WindowTabs()
    /// Whether agent windows connect to their session as they open (Settings › General).
    var connectOnOpen = false
    /// Agent windows as frosted glass (Settings › Appearance).
    var glass = true {
        didSet {
            for open in windows.values {
                Self.frost(open.window, glass)
            }
        }
    }

    /// A new agent window's size: the one you last gave an agent window, else
    /// as narrow as it goes with its boxes' names (Jump to, Open here).
    static let defaultSize = NSSize(width: 530, height: 720)
    static let sizeKey = "agentWindow.size"

    static var lastSize: NSSize? {
        guard let saved = UserDefaults.standard.string(forKey: sizeKey) else { return nil }
        let size = NSSizeFromString(saved)
        guard size.width >= WindowRoom.minimum.width, size.height >= WindowRoom.minimum.height else { return nil }
        return size
    }

    /// Frosted, the window is clear behind the glass, its title bar part of it.
    static func frost(_ window: NSWindow, _ frosted: Bool) {
        window.isOpaque = !frosted
        window.backgroundColor = frosted ? .clear : Theme.pageColor
        // The title bar part of the page (or the glass), as Typeless's windows are.
        window.titlebarAppearsTransparent = true
        if frosted {
            window.styleMask.insert(.fullSizeContentView)
        } else {
            window.styleMask.remove(.fullSizeContentView)
        }
    }
    /// Prompts sent from an agent window that has closed since, still being
    /// answered: the window that opens again for that session takes its prompt
    /// up where it was, rather than opening as if nothing had been sent.
    private var stillSending: [String: PromptSender.Started] = [:]
    /// ⌘V in a message box, watched for while any agent window is open.
    private var pasteWatch: Any?
    /// Each window's Tabs menu, in its title bar.
    private var tabMenus: [String: WindowTabsMenu] = [:]
    /// Each window's coming into sight, watched.
    private var sightWatch: [String: NSObjectProtocol] = [:]
    /// A window's session log was read.
    var onLearned: ((String, SessionHistory) -> Void)?
    /// Whether an agent window's agent is at work now: no prompt is sent then.
    var isWorking: ((String) -> Bool)?
    /// The New Session window, asked for from an agent window: its agent, server and folder preselected.
    var chooseNewSession: ((Agent?, String?, String?) -> Void)?
    /// A prompt sent from a window was stopped there: its session isn't at work for that turn.
    var stoppedHere: ((String) -> Void)?

    /// A branch of the session in `details`' window: a window whose first prompt
    /// forks the session (its history so far copied) and goes to the copy, as
    /// that window's box would send it; the session itself stays as it was. Its key.
    /// - Parameter turn: the turn it's to begin after (Branch from Here); nil, the latest.
    ///   A Codex branch is made at once (codex app-server's thread/fork), and its
    ///   window opens on it; a Claude Code one by the first prompt sent from its window.
    @discardableResult
    func showBranch(of details: SessionDetails, at turn: PromptTurn? = nil, name: String? = nil, forkingCodex: Bool = true) -> String? {
        guard details.canBranch, let history = details.history, let request = details.sendRequest("\u{2026}"), let folder = details.folder
        else { return nil }
        let latest = history.turns.max { $0.askedAt < $1.askedAt }
        let earlier = turn.flatMap { $0.id == latest?.id ? nil : $0 }
        if let earlier, !details.canBranch(at: earlier) {
            details.jumpProblem = Self.unbranchable
            return nil
        }
        let line = (earlier ?? latest).map(details.line(through:)) ?? history.turns
        let name = name.map(PromptSender.branchName).flatMap { $0.isEmpty ? nil : $0 }
        if details.agent == .codex, forkingCodex {
            forkCodex(details, history: history, through: earlier, name: name, folder: folder)
            return nil
        }
        var shown = history
        shown.turns = line
        let branch = SessionDetails.Branch(sessionID: history.sessionID, title: details.title, prompts: line.count, request: request,
                                           at: earlier?.branchPoint, name: name, earlier: shown,
                                           earlierLog: details.path ?? history.logPath)
        let key = SessionDetails.freshKey(agent: details.agent, host: details.host, branch: true)
        show(key: key, info: WindowInfo(title: nil, project: details.info.project, path: nil, finished: []),
             fresh: SessionDetails.Fresh(folder: folder, mode: request.permissionMode, branchOf: branch))
        return key
    }

    /// A Codex branch, made now (here or on the server); its window then opens on
    /// it, its history the thread's up to where it branched. Codex that can't (an
    /// older one): for the latest turn, a window whose first prompt branches instead.
    private func forkCodex(_ details: SessionDetails, history: SessionHistory, through turn: PromptTurn?, name: String?, folder: String) {
        guard !details.branching else { return }
        details.branching = true
        details.jumpProblem = nil
        let (thread, host, point, title) = (history.sessionID, details.host, turn?.branchPoint, details.title)
        Task { [weak self, weak details] in
            let made = await Task.detached(priority: .userInitiated) {
                PromptSender.forkCodex(thread: thread, through: point, name: name, host: host, folder: folder)
            }.value
            guard let self, let details else { return }
            details.branching = false
            switch made {
            case .success(let id):
                Diagnostics.log("branched codex \(thread) \(point.map { "after turn \($0)" } ?? "whole") as \(id)\(host.map { " on \($0)" } ?? "")")
                let key = "codex|\(host ?? "")|\(id)"
                self.show(key: key, info: WindowInfo(title: name ?? "Branch of \(title)", project: details.info.project, path: nil, finished: []))
                self.windows[key]?.details.composing.options = details.composing.options
            case .failure(let problem):
                Diagnostics.log("couldn't branch codex \(thread): \(problem.message)")
                if turn == nil {
                    self.showBranch(of: details, name: name, forkingCodex: false)
                } else {
                    details.jumpProblem = "No branch: \(problem.message)"
                }
            }
        }
    }

    static let unbranchable = "That prompt can't be branched from: it hasn't ended, or its log doesn't say where."

    /// Branch from Here (or Branch This Session): the branch's name asked for, in a
    /// sheet on the session's window, then the branch made.
    func askBranchName(of details: SessionDetails, at turn: PromptTurn? = nil) {
        guard details.canBranch, let history = details.history else { return }
        let latest = history.turns.max { $0.askedAt < $1.askedAt }
        if let turn, turn.id != latest?.id, !details.canBranch(at: turn) {
            details.jumpProblem = Self.unbranchable
            return
        }
        guard let through = turn ?? latest else { return }
        let alert = NSAlert()
        alert.messageText = "Name the Branch"
        alert.informativeText = Self.branchNote(details: details, through: through, latest: through.id == latest?.id)
        alert.addButton(withTitle: "Branch")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: Self.suggestedName(for: details.title))
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        field.placeholderString = "Branch of \(details.title)"
        field.lineBreakMode = .byTruncatingTail
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let made: (NSApplication.ModalResponse) -> Void = { [weak self, weak details] response in
            guard response == .alertFirstButtonReturn, let self, let details else { return }
            self.showBranch(of: details, at: turn, name: field.stringValue)
        }
        if let window = windows[details.key]?.window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: made)
            // The name chosen, to type over.
            DispatchQueue.main.async { field.selectText(nil) }
        } else {
            made(alert.runModal())
        }
    }

    /// "Branch of Plan the migration", short enough for the title bar.
    static func suggestedName(for title: String) -> String {
        let short = title.count > 60 ? String(title.prefix(59)) + "\u{2026}" : title
        return "Branch of \(short)"
    }

    /// What the branch takes, and what it leaves as it is.
    static func branchNote(details: SessionDetails, through turn: PromptTurn, latest: Bool) -> String {
        let count = details.prompts(through: turn)
        let first = String((turn.text.split(separator: "\n").first ?? "").prefix(70))
        let taken: String
        if count == 1 {
            taken = latest ? "Its prompt so far goes with it." : "Its first prompt, \u{201C}\(first)\u{201D}, goes with it."
        } else {
            taken = latest ? "Its \(count) prompts so far go with it." : "Its first \(count) prompts, through \u{201C}\(first)\u{201D}, go with it."
        }
        return taken + " What you send next goes to the branch alone; the session it comes from stays as it is."
    }

    /// A window for a new session in `folder`, begun by the first prompt sent from it. Its key.
    /// - Parameter like: the agent window it's opened from: the same agent's session
    ///   begins as that one's box would send (how it may act, the model, effort, fast mode).
    @discardableResult
    func showNew(agent: Agent, host: String?, folder: String, like: SessionDetails? = nil) -> String {
        let fresh = SessionDetails.Fresh(folder: folder, mode: agent == .claude && host == nil ? WorkFolders.claudeDefaultMode() : nil)
        let key = SessionDetails.freshKey(agent: agent, host: host)
        show(key: key, info: WindowInfo(title: nil, project: nil, path: nil, finished: []), fresh: fresh)
        if let like, like.agent == agent, let chosen = like.sendRequest("\u{2026}"), let made = windows[key]?.details {
            made.composing.options = PromptSender.Options(model: chosen.model, effort: chosen.effort, fast: chosen.fast, mode: chosen.mode)
        }
        return key
    }

    /// A new session in `folder`, begun with `prompt` as its window's box would
    /// send it (a project's box): its agent window opens, sending. If it can't go
    /// at once, it waits in the box.
    func startNew(agent: Agent, host: String?, folder: String, prompt: String) {
        let key = showNew(agent: agent, host: host, folder: folder)
        guard let details = windows[key]?.details else { return }
        details.draft = prompt
        details.send()
    }

    func show(key: String, info: WindowInfo, focus: String? = nil, fresh: SessionDetails.Fresh? = nil) {
        if let open = windows[key] {
            open.details.update(info: info)
            open.details.focus = focus ?? open.details.focus
            open.details.load()
            present(open.window)
            return
        }
        guard let details = SessionDetails(key: key, info: info, fresh: fresh) else { return }
        details.focus = focus
        details.onSending = { [weak self] key, started in self?.stillSending[key] = started }
        // A prompt sent before this session's last window closed, still under way.
        if let started = stillSending[key] {
            details.resume(started)
        }
        weak var made: NSWindow?
        details.onLearned = { [weak self, weak details] key, history in
            // A tab says which session it is.
            if let details, let tab = made?.tab {
                tab.title = details.title
                tab.toolTip = Self.tabTip(details)
            }
            self?.onLearned?(key, history)
        }
        details.isWorking = { [weak self, weak details] in self?.isWorking?(details?.key ?? key) ?? false }
        details.onAdopt = { [weak self] old, new in self?.rekey(old, new) }
        details.onBranch = { [weak self] from, turn in self?.askBranchName(of: from, at: turn) }
        details.onStopped = { [weak self, weak details] in
            if let key = details?.key {
                self?.stoppedHere?(key)
            }
        }
        details.connects = { [weak self] in self?.connectOnOpen ?? false }
        let host = NSHostingController(rootView: SessionDetailsView(details: details).displayStyled())
        // The window's sizes are its own (below): SwiftUI needn't work out the
        // history's smallest size each time it changes.
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        made = window
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        // Agent windows can be merged into tabs of one, and only with each other.
        window.tabbingIdentifier = Self.tabbing
        window.tab.title = details.title
        window.tab.toolTip = Self.tabTip(details)
        window.title = [details.agent.clientName, details.host.map { "on \($0)" }].compactMap { $0 }.joined(separator: " ")
        window.setContentSize(Self.lastSize ?? Self.defaultSize)
        window.minSize = WindowRoom.minimum
        window.isReleasedWhenClosed = false
        window.alphaValue = opacity
        Self.frost(window, glass)
        window.collectionBehavior.insert(.moveToActiveSpace)
        // A tab of the agent window in front, if they open as tabs; else each new
        // window a little below and right of the last.
        let front = NSApp.orderedWindows.first { candidate in
            candidate.isVisible && windows.values.contains { $0.window === candidate }
        }
        if tabs.openAsTabs, let front {
            front.addTabbedWindow(window, ordered: .above)
            if let mode = windows.values.first(where: { $0.window === front })?.details.pinMode, mode != .off {
                Self.pin(window, mode, details: details)
                details.showPinned(mode)
            }
        } else if let last = windows.values.map(\.window).last {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
        } else {
            window.center()
        }
        details.onPin = { [weak self, weak window] mode in
            if let window {
                self?.pinTabs(of: window, mode)
            }
        }
        // The pin sits in the title bar, after the close, minimize and zoom buttons.
        let pin = NSTitlebarAccessoryViewController()
        let pinView = NSHostingView(rootView: PinButton(details: details))
        pinView.frame = NSRect(x: 0, y: 0, width: 30, height: 28)
        pin.view = pinView
        pin.layoutAttribute = .left
        window.addTitlebarAccessoryViewController(pin)
        // Aa at the title bar's other end: the text's size and typeface.
        let style = NSTitlebarAccessoryViewController()
        let styleView = NSHostingView(rootView: TextStyleButton())
        styleView.frame = NSRect(x: 0, y: 0, width: 36, height: 28)
        style.view = styleView
        style.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(style)
        // ✎: a new session, in this window's folder or another.
        let compose = NSTitlebarAccessoryViewController()
        let composeView = NSHostingView(rootView: NewSessionButton(details: details, here: { [weak self, weak details] agent, host, folder in
            self?.showNew(agent: agent, host: host, folder: folder, like: details)
        }, elsewhere: { [weak self, weak details] in
            self?.chooseNewSession?(details?.agent, details?.host, details?.folder)
        }, branch: { [weak details] in
            details?.branch()
        }))
        composeView.frame = NSRect(x: 0, y: 0, width: 30, height: 28)
        compose.view = composeView
        compose.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(compose)
        // Tabs: merge the agent windows into one, or take this one out.
        let tabMenu = WindowTabsMenu(window: window, tabs: tabs, controller: self)
        tabMenus[key] = tabMenu
        let tabsAccessory = NSTitlebarAccessoryViewController()
        tabsAccessory.view = tabMenu.view
        tabsAccessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(tabsAccessory)
        windows[key] = (window, details)
        // In sight if any of it shows (the self-test's windows, kept out of the way, count as shown).
        details.isInSight = { [weak self, weak window] in
            guard let window else { return false }
            return self?.offscreen == true || window.occlusionState.contains(.visible) && !window.isMiniaturized
        }
        sightWatch[key] = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak details, weak window] _ in
            MainActor.assumeIsolated {
                if let window, window.occlusionState.contains(.visible) {
                    details?.cameIntoSight(inFront: window.isKeyWindow)
                }
            }
        }
        // Resized while you type: the words wrap to the box. (The text being typed
        // keeps the width it started with, unless told to follow the box.)
        closing.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                // A box that wraps (the message box), not one that scrolls sideways (search).
                guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
                      (editor.delegate as? NSTextField)?.cell?.wraps == true, let container = editor.textContainer
                else { return }
                container.widthTracksTextView = true
                container.containerSize = NSSize(width: editor.frame.width, height: container.containerSize.height)
            }
        })
        // Resized by hand: the next agent window opens that size.
        closing.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                if let size = window?.contentView?.frame.size {
                    UserDefaults.standard.set(NSStringFromSize(size), forKey: Self.sizeKey)
                }
            }
        })
        closing.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self, weak details] _ in
            Task { @MainActor in
                // Its key now: a new session's may have changed since it opened.
                let key = details?.key ?? key
                if let watch = self?.sightWatch.removeValue(forKey: key) {
                    NotificationCenter.default.removeObserver(watch)
                }
                self?.windows[key]?.details.stop()
                self?.windows[key] = nil
                self?.tabMenus[key] = nil
                self?.rememberOpen()
                SelectionWatcher.shared.release()
                // A session moved here ends with its window (once its turn is done).
                SessionKeeper.shared.windowClosed(key)
            }
        })
        // ⌘F and ⌘G search the agent window in front.
        SearchCommands.shared.searchOf = { [weak self] window in
            self?.windows.values.first { $0.window === window }?.details.search
        }
        // ⌘V with a picture or files on the clipboard: they go with the prompt.
        if pasteWatch == nil {
            pasteWatch = Attachments.watchPaste { [weak self] window in
                self?.windows.values.first { $0.window === window }?.details.composing
            }
        }
        // What you select elsewhere shows by its message box while it's open.
        SelectionWatcher.shared.retain()
        SessionKeeper.shared.windowOpened(key)
        details.start()
        present(window)
        rememberOpen()
    }

    /// The agent window `window` is, if it is one.
    func details(of window: NSWindow?) -> SessionDetails? {
        windows.values.first { $0.window === window }?.details
    }

    /// A new session's window took the id its agent gave the session.
    private func rekey(_ old: String, _ new: String) {
        guard old != new, let open = windows.removeValue(forKey: old) else { return }
        windows[new] = open
        tabMenus[new] = tabMenus.removeValue(forKey: old)
        sightWatch[new] = sightWatch.removeValue(forKey: old)
        stillSending[new] = stillSending.removeValue(forKey: old)
        SessionKeeper.shared.windowOpened(new)
    }

    /// An agent window's agent and session: ("Claude Code", "Fix the login page on gpu").
    func source(of window: NSWindow) -> (app: String, title: String)? {
        guard let details = windows.values.first(where: { $0.window === window })?.details else { return nil }
        return (details.agent.clientName, details.title + (details.host.map { " on \($0)" } ?? ""))
    }

    /// The session's open window, if any, reads it again: a job finished there,
    /// or it started or stopped working.
    func refresh(_ key: String) {
        windows[key]?.details.load()
    }

    /// Jumps straight to where the window's session runs; shows the details if it can't.
    func jump(key: String, info: WindowInfo) {
        show(key: key, info: info)
        guard let details = windows[key]?.details else { return }
        Task { @MainActor in
            for _ in 0..<40 {
                if case .found = details.place {
                    details.jump()
                    return
                }
                if case .closed = details.place {
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    static let tabbing = "io.github.homoy.agentbuddy.agent-window"

    /// A tab's tip: the session, its agent, and where it runs.
    static func tabTip(_ details: SessionDetails) -> String {
        details.title + " \u{00B7} " + details.agent.clientName + (details.host.map { " on \($0)" } ?? "")
    }

    /// The agent windows, as they're stacked on screen, front first.
    var agentWindows: [NSWindow] {
        windows.values.map(\.window)
    }

    /// Every agent window as a tab of `window`'s, pinned as it is.
    func mergeAll(into window: NSWindow) {
        for other in agentWindows where other !== window && !(window.tabbedWindows ?? []).contains(other) {
            window.addTabbedWindow(other, ordered: .above)
        }
        window.makeKeyAndOrderFront(nil)
        pinTabs(of: window, windows.values.first { $0.window === window }?.details.pinMode ?? .off)
    }

    /// A pinned tab pins its whole window (its tabs share it), and letting go lets go of it all.
    func pinTabs(of window: NSWindow, _ mode: SessionDetails.PinMode) {
        // Hidden, its tabs are apart: together again first.
        WindowPins.shared.reveal(window)
        let front = windows.values.first { $0.window === window }?.details
        for tab in window.tabbedWindows ?? [window] {
            let details = windows.values.first { $0.window === tab }?.details
            // Each tab goes with its own session's window (the one in front decides for them all).
            if let target = details ?? front {
                Self.pin(tab, mode, details: target)
            }
            details?.showPinned(mode)
        }
    }

    /// Pinned on its desktop, it floats above every app's windows there (Spotify's
    /// too), staying on that desktop; on every desktop, it's on each, and beside
    /// full-screen apps; to its session's window, it shows above that window and
    /// only beside it (WindowPins); let go, it's an ordinary window again.
    static func pin(_ window: NSWindow, _ mode: SessionDetails.PinMode, details: SessionDetails) {
        switch mode {
        case .desktop:
            WindowPins.shared.unpin(window)
            window.level = .floating
            window.collectionBehavior.subtract([.canJoinAllSpaces, .fullScreenAuxiliary])
            window.collectionBehavior.insert(.moveToActiveSpace)
        case .toWindow:
            WindowPins.shared.pin(window, for: details)
        case .everywhere:
            WindowPins.shared.unpin(window)
            window.level = .floating
            window.collectionBehavior.remove(.moveToActiveSpace)
            window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        case .off:
            WindowPins.shared.unpin(window)
            window.level = .normal
            window.collectionBehavior.subtract([.canJoinAllSpaces, .fullScreenAuxiliary])
            window.collectionBehavior.insert(.moveToActiveSpace)
        }
    }

    private func present(_ window: NSWindow) {
        guard !offscreen else {
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.orderBack(nil)
            return
        }
        // Reopened as Agent Buddy opens: shown, without taking you from what you're in.
        if reopening {
            window.orderFront(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// For the self-test: windows open off screen and don't take focus.
    var offscreen = false

    // MARK: Open again when Agent Buddy opens

    /// An agent window open when Agent Buddy quit: its session, where it was,
    /// and which of the others it shared tabs with.
    struct Remembered: Codable, Equatable {
        var key: String
        var path: String?
        /// x, y, width, height.
        var frame: [Double]?
        /// The same number for windows that were tabs of one window.
        var group: Int?
    }

    /// Where the open windows are kept (Agent Buddy's own windows; a self-test's aren't).
    static let rememberKey = "windows.reopen"
    /// Whether this controller keeps its open windows in UserDefaults: the app's, not a self-test's.
    var remembersOpen = false
    /// Set once Agent Buddy is quitting: windows closing then aren't windows you closed.
    private var quitting = false
    private var reopening = false

    /// The open agent windows, front to back; a new session's that has none yet left out.
    func openWindows() -> [Remembered] {
        let stacked = NSApp.orderedWindows
        let open = windows.values.filter { !($0.details.fresh != nil && $0.details.history == nil) }
            .sorted { first, second in
                let a = stacked.firstIndex { $0 === first.window } ?? Int.max
                let b = stacked.firstIndex { $0 === second.window } ?? Int.max
                return a != b ? a < b : first.details.key < second.details.key
            }
        var groups: [ObjectIdentifier: Int] = [:]
        return open.map { entry in
            let window = entry.window
            var group: Int?
            if (window.tabbedWindows?.count ?? 1) > 1, let tabs = window.tabGroup {
                let id = ObjectIdentifier(tabs)
                group = groups[id] ?? groups.count
                groups[id] = group
            }
            let frame = window.frame
            return Remembered(key: entry.details.key, path: entry.details.info.path,
                              frame: [frame.minX, frame.minY, frame.width, frame.height], group: group)
        }
    }

    /// Keeps the open windows, as they open and close, and as Agent Buddy quits.
    func rememberOpen(quitting last: Bool = false) {
        guard remembersOpen, !quitting else { return }
        let open = openWindows()
        if let data = try? JSONEncoder().encode(open), let text = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(text, forKey: Self.rememberKey)
        }
        if last {
            quitting = true
            if !open.isEmpty {
                Diagnostics.log("quitting with \(open.count) agent window\(open.count == 1 ? "" : "s") open: they open again with Agent Buddy")
            }
        }
    }

    /// What was kept, if any.
    static func remembered() -> [Remembered] {
        guard let text = UserDefaults.standard.string(forKey: rememberKey), let data = text.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([Remembered].self, from: data)) ?? []
    }

    /// Opens the windows that were open, back to front, where they were (if
    /// that's on a screen now), tabs together as they were. `open` opens one
    /// by its key, as a reminder would.
    func reopen(_ saved: [Remembered], open: (String, String?) -> Void) {
        guard !saved.isEmpty else { return }
        let tabbing = tabs.openAsTabs
        tabs.openAsTabs = false
        reopening = !offscreen
        defer {
            tabs.openAsTabs = tabbing
            reopening = false
        }
        var firstOfGroup: [Int: NSWindow] = [:]
        var opened = 0
        for one in saved.reversed() {
            open(one.key, one.path)
            guard let window = windows[one.key]?.window else { continue }
            opened += 1
            if let frame = one.frame, frame.count == 4 {
                let place = NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
                if offscreen || NSScreen.screens.contains(where: { $0.visibleFrame.intersects(place) }) {
                    window.setFrame(place, display: false)
                }
            }
            if let group = one.group {
                if let first = firstOfGroup[group] {
                    first.addTabbedWindow(window, ordered: .above)
                } else {
                    firstOfGroup[group] = window
                }
            }
        }
        Diagnostics.log("opened \(opened) of \(saved.count) agent window\(saved.count == 1 ? "" : "s") that were open when Agent Buddy quit")
        // Kept again now they're where they were (each was kept as it opened, before it moved there).
        rememberOpen()
    }

    /// What the shortcut did.
    enum Summoned: Equatable { case nothing, brought, putAway }

    /// Where the shortcut last put each window (one per tab group), the one in front first.
    private var summoned: [(window: NSWindow, frame: NSRect)] = []
    /// Where it meant to put them, for the self-test (off screen, macOS keeps
    /// windows where they are, on a screen).
    private(set) var aimed: [(window: NSWindow, frame: NSRect)] = []

    /// The shortcut (Settings › General): every open agent window to the screen
    /// the pointer is on, against its right edge, the one used last in front and
    /// each behind it a step to the left. Pressed again while they're still
    /// there, in front, Agent Buddy hides, as ⌘H does (tabs stay as they are);
    /// the next press brings them back. A tab group moves as one window.
    /// `room` is for the self-test: where to put them, instead of the pointer's screen.
    @discardableResult
    func summon(room given: NSRect? = nil) -> Summoned {
        let all = windows.values.map(\.window)
        guard !all.isEmpty else { return .nothing }
        // Front to back: as they're stacked now; those hidden or minimized, as last put away.
        let stacked = NSApp.orderedWindows.filter(\.isVisible)
        let before = summoned.map(\.window)
        func rank(_ window: NSWindow) -> Int {
            let members = window.tabbedWindows ?? [window]
            if let at = stacked.firstIndex(where: { shown in members.contains { $0 === shown } }) { return at }
            if let at = before.firstIndex(where: { put in members.contains { $0 === put } }) { return 10_000 + at }
            return 20_000
        }
        var groups: [NSWindow] = []
        for window in all {
            let front = window.tabGroup?.selectedWindow ?? window
            if !groups.contains(where: { $0 === front || ($0.tabbedWindows ?? []).contains { $0 === front } }) {
                groups.append(front)
            }
        }
        groups.sort { rank($0) < rank($1) }
        let room = given ?? Self.pointerScreen().visibleFrame
        let active = offscreen || (NSApp.isActive && !NSApp.isHidden)
        // Still where they were put, in front: away.
        if active, summoned.count == groups.count,
           zip(summoned, groups).allSatisfy({ put, window in
               put.window === window && window.isVisible && !window.isMiniaturized && WindowPlacement.same(window.frame, put.frame)
           }),
           offscreen || groups.contains(where: { $0.isKeyWindow }) {
            // In the order they're in now, to come back in.
            summoned = groups.map { ($0, $0.frame) }
            if offscreen {
                groups.forEach { $0.orderOut(nil) }
            } else {
                NSApp.hide(nil)
            }
            Diagnostics.log("shortcut: put \(groups.count) agent window\(groups.count == 1 ? "" : "s") away")
            return .putAway
        }
        let places = WindowPlacement.rightAligned(groups.map(\.frame.size), in: room)
        aimed = Array(zip(groups, places))
        if !offscreen {
            NSApp.activate(ignoringOtherApps: true)
        }
        // Back first, so the one used last ends in front.
        for (window, place) in zip(groups, places).reversed() {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            if offscreen {
                if !window.isVisible {
                    window.orderBack(nil)
                }
            } else {
                window.setFrame(place, display: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
        summoned = groups.map { ($0, $0.frame) }
        Diagnostics.log("shortcut: brought \(groups.count) agent window\(groups.count == 1 ? "" : "s") to the pointer's screen")
        return .brought
    }

    /// The screen the pointer is on.
    static func pointerScreen() -> NSScreen {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// The open window and its details, for the self-test.
    func open(_ key: String) -> (window: NSWindow, details: SessionDetails)? {
        windows[key]
    }
}

/// The message box's text, apart from the window's other state, with the
/// files to send with it and how the prompts sent from here are to go.
@MainActor
final class MessageDraft: ObservableObject {
    @Published var text = ""
    /// Files on this Mac to send with the next prompt.
    @Published var files: [URL] = []
    /// The model, effort, fast mode and mode chosen (each nil: the session's own).
    @Published var options = PromptSender.Options()
    /// Codex's models where the session runs, once asked; why not, if it couldn't be.
    @Published var codexModels: [CodexModel]?
    @Published var modelsProblem: String?
    var askingModels = false
    /// What @ and / offer: the session folder's files, and the agent's commands
    /// (read when first wanted, and again after five minutes).
    @Published var projectFiles: [String]?
    @Published var commands: [AgentCommand]?
    var suggestionsRead: Date?
    /// What @ and / show as you type.
    let suggestions = ComposerSuggestions()
}

// MARK: - Views

struct SessionDetailsView: View {
    @ObservedObject var details: SessionDetails
    @ObservedObject private var search: HistorySearch
    @AppStorage(FrostedGlass.key) private var glass = true
    @State private var expanded: Set<String>
    /// Older prompts whose whole answer you asked for (the latest's always shows whole).
    @State private var whole: Set<String> = []
    /// The latest prompt is open unless you fold it: these are folded by hand.
    @State private var folded: Set<String> = []

    /// - Parameter expanded: prompts shown open at first (the snapshot mode).
    init(details: SessionDetails, expanded: Set<String> = []) {
        self.details = details
        _search = ObservedObject(wrappedValue: details.search)
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        // Small, the parts around the history give way: it keeps the room.
        GeometryReader { space in
            let room = WindowRoom(short: space.size.height < WindowRoom.shortBelow, narrow: space.size.width < WindowRoom.narrowBelow)
            whole(room)
                .environment(\.windowRoom, room)
                .environment(\.openFile, { target in details.openFile(target) })
        }
        .frame(minWidth: WindowRoom.minimum.width, minHeight: WindowRoom.minimum.height)
        .background {
            if glass {
                GlassBackground()
                    .ignoresSafeArea()
            }
        }
    }

    private func whole(_ room: WindowRoom) -> some View {
        VStack(spacing: 0) {
            header(room)
                .padding(.horizontal, room.narrow ? 12 : 16)
                .padding(.vertical, room.short ? 8 : 14)
            if search.shown {
                HistorySearchBar(search: search, rows: { details.shownHistory?.rows ?? [] })
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            // The history as a list of cards on the page, one a prompt, as Typeless lists its own.
            content(room)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // @ and /'s choices, at the foot of the history, just above the message box.
                .overlay(alignment: .bottom) {
                    SuggestionOverlay(suggestions: details.composing.suggestions)
                        .padding(.horizontal, room.narrow ? 8 : 10)
                }
            PromptComposer(details: details)
                .padding(.horizontal, room.narrow ? 8 : 10)
                .padding(.top, room.short ? 6 : 10)
                .padding(.bottom, room.short ? 4 : 6)
            footer(room)
                .padding(.horizontal, room.narrow ? 12 : 16)
                .padding(.bottom, room.short ? 5 : 8)
        }
    }

    private func header(_ room: WindowRoom) -> some View {
        HStack(alignment: room.short ? .center : .top, spacing: room.narrow ? 8 : 12) {
            AgentMark(agent: details.agent)
            VStack(alignment: .leading, spacing: 3) {
                Text(details.title)
                    .uiFont(14, weight: .semibold)
                    .lineLimit(room.short ? 1 : 2)
                    .help(details.title)
                if !room.short {
                    Text(details.facts)
                        .uiFont(11)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 8)
            SessionControls(details: details)
        }
    }

    @ViewBuilder
    private func content(_ room: WindowRoom) -> some View {
        if let history = details.shownHistory, !history.turns.isEmpty {
            let rows = history.rows
            let reminded = details.remindedTurns
            let latest = details.latestID
            let found = Set(search.matches)
            let currentMatch = search.shown ? search.currentID : nil
            ScrollViewReader { proxy in
                ScrollView {
                    // Not lazy: a lazy stack guesses the height of rows out of sight from
                    // those in sight, and guesses again at each redraw (the clock's tick),
                    // so the history jumped under what you were reading.
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            let open = isOpen(row.id, latest: latest)
                            PromptRowView(
                                row: row, reminded: reminded.contains(row.id), expanded: open,
                                wholeAnswer: row.id == latest || whole.contains(row.id), now: details.now,
                                steps: details.steps[row.id],
                                shown: { shown in shown ? details.showSteps(row.id) : details.hideSteps(row.id) },
                                toggle: {
                                    if open {
                                        expanded.remove(row.id)
                                        folded.insert(row.id)
                                    } else {
                                        expanded.insert(row.id)
                                        folded.remove(row.id)
                                    }
                                },
                                showWhole: { whole.insert(row.id) },
                                searched: found.contains(row.id) ? search.query : "", currentMatch: row.id == currentMatch,
                                reveal: row.id == currentMatch ? search.moves : 0,
                                branch: details.canBranch(at: row.turn) && !details.branching ? { details.branch(at: row.turn) } : nil)
                            .equatable()
                            .id(row.id)
                        }
                        // A branch's history before its own log has it: where the branch begins.
                        if details.history == nil, let fresh = details.fresh, let branch = fresh.branchOf {
                            BranchStartRow(details: details, fresh: fresh, branch: branch)
                        }
                        if let pending = details.pending {
                            PendingPromptRow(pending: pending, client: details.agent.clientName, now: details.now, lineAbove: !rows.isEmpty)
                                .id(PendingPromptRow.id)
                        }
                    }
                    .padding(.leading, room.narrow ? 4 : 6)
                    .padding(.trailing, room.narrow ? 8 : 12)
                    .padding(.vertical, 4)
                    .background(OverlayScroller())
                }
                .onAppear { reveal(rows, proxy) }
                .onChange(of: details.pending) { pending in
                    if pending != nil {
                        withAnimation { proxy.scrollTo(PendingPromptRow.id, anchor: .bottom) }
                    }
                }
                .onChange(of: rows.count) { _ in
                    search.refresh(rows)
                    withAnimation { reveal(rows, proxy) }
                }
                // Found: the prompt opened, its whole answer shown, and scrolled to.
                .onChange(of: search.moves) { _ in
                    guard let id = search.currentID else { return }
                    expanded.insert(id)
                    folded.remove(id)
                    whole.insert(id)
                    withAnimation { proxy.scrollTo(id, anchor: .top) }
                }
                .onChange(of: details.focus) { focus in
                    // Asked for again (a job clicked while the window's open); not when let go of.
                    if focus != nil {
                        withAnimation { reveal(rows, proxy) }
                    }
                }
            }
        } else if let fresh = details.fresh {
            FreshSessionView(details: details, fresh: fresh)
        } else {
            VStack(spacing: 10) {
                Spacer()
                if details.loading {
                    ProgressView()
                    Text(details.host == nil ? "Reading the session…" : "Asking \(details.host ?? "the server")…")
                        .uiFont(12)
                        .foregroundStyle(.secondary)
                } else if let problem = details.problem {
                    Image(systemName: "exclamationmark.triangle")
                        .uiFont(22)
                        .foregroundStyle(.orange)
                    Text(problem)
                        .uiFont(12)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 30)
                } else {
                    Text("No prompts in this session yet.")
                        .uiFont(12)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Open: a prompt opened by hand, and the latest unless folded by hand.
    private func isOpen(_ id: String, latest: String?) -> Bool {
        expanded.contains(id) || (id == latest && !folded.contains(id))
    }

    /// Scrolls to the prompt asked for, open; else to the latest, from its top,
    /// its whole answer below. A prompt asked for (a job's) is shown once: what
    /// comes after, such as a prompt landing in the session, doesn't go back to it.
    private func reveal(_ rows: [HistoryRow], _ proxy: ScrollViewProxy) {
        let target: String?
        let anchor: UnitPoint
        if let focus = details.focus, rows.contains(where: { $0.id == focus }) {
            expanded.insert(focus)
            folded.remove(focus)
            (target, anchor) = (focus, .center)
        } else {
            (target, anchor) = (details.latestID ?? rows.last?.id, .top)
        }
        if details.focus != nil {
            DispatchQueue.main.async { details.focus = nil }
        }
        guard let target else { return }
        proxy.scrollTo(target, anchor: anchor)
        // Again once laid out: a window just put on screen may not scroll the first time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            proxy.scrollTo(target, anchor: anchor)
        }
    }

    private func footer(_ room: WindowRoom) -> some View {
        HStack(spacing: 10) {
            if let history = details.history {
                HStack(spacing: 0) {
                    Text(summary(history))
                        .lineLimit(1)
                    // Narrow: when it was read, left to the tooltip.
                    if details.loadedAt != nil, !room.narrow {
                        // On a clock of its own: the rest of the window isn't redrawn for it.
                        TimelineView(.periodic(from: .now, by: 15)) { context in
                            Text(" · read \(Format.ago(details.loadedAt ?? context.date, now: context.date))")
                        }
                    }
                }
                .uiFont(10.5)
                .foregroundStyle(.secondary)
            }
            if let problem = details.problem, details.history != nil {
                Text(problem)
                    .uiFont(10.5)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(problem)
            }
            Spacer()
            if details.loading && details.history != nil {
                ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 14, height: 14)
            }
            Button {
                search.open()
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .uiFont(11)
            .help("Search this session's prompts and answers (⌘F)")
            if details.host == nil {
                Button("Show Log") { details.revealLog() }
                    .buttonStyle(.borderless)
                    .uiFont(11)
                    .help("Show the session's log file in Finder")
            }
            Button("Refresh") { details.load(whole: true) }
                .buttonStyle(.borderless)
                .uiFont(11)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(details.loading)
        }
    }

    private func summary(_ history: SessionHistory) -> String {
        let prompts = history.turns.count == 1 ? "1 prompt" : "\(history.turns.count) prompts"
        let rows = history.rows
        let edited = rows.filter { $0.branchStart && !$0.turn.separate }.count
        let separate = rows.filter(\.turn.separate).count
        var text = prompts
        if edited > 0 {
            text += " · \(edited) edited away"
        }
        if separate > 0 {
            text += " · \(separate) sent separately"
        }
        return text
    }
}

/// Beside the session's title: for a session on a server, its signal; under it,
/// what's going on (a branch being made, why opening a file or jumping didn't
/// work, why the session couldn't be kept open here). ⌘J jumps to where the
/// session runs; when another program holds it, the box says so, with Jump.
struct SessionControls: View {
    @ObservedObject var details: SessionDetails
    @ObservedObject private var keeper = SessionKeeper.shared
    @SwiftUI.Environment(\.windowRoom) private var room

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if details.host != nil {
                ConnectionTag(host: details.host)
            }
            notes(keeper.phases[details.key])
        }
        .background(jumpKey)
    }

    /// ⌘J, with no button of its own: to where the session runs.
    @ViewBuilder
    private var jumpKey: some View {
        if case .found(_)? = details.place {
            Button("") { details.jump() }
                .keyboardShortcut("j", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func notes(_ phase: SessionKeeper.Phase?) -> some View {
        if details.branching {
            HStack(spacing: 5) {
                ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12)
                note("Making a branch\u{2026}", .secondary)
            }
        }
        if let problem = details.jumpProblem {
            note(problem, .orange)
        }
        if case .failed(let why)? = phase, !room.short {
            note(why, .orange)
        }
    }

    private func note(_ words: String, _ color: Color) -> some View {
        Text(words)
            .uiFont(10)
            .foregroundStyle(color)
            .lineLimit(room.short ? 1 : 3)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: room.narrow ? 150 : 230, alignment: .trailing)
            .help(words)
    }
}

/// One prompt: when, how its turn went, and the start of what was asked. Click
/// it for the whole prompt, the agent's answer and its tokens.
struct PromptRowView: View {
    let row: HistoryRow
    let reminded: Bool
    let expanded: Bool
    /// The whole answer, or its start with a link to the rest.
    let wholeAnswer: Bool
    let now: Date
    /// What the agent did, step by step, once read.
    let steps: SessionDetails.TurnSteps?
    /// Told when it's shown open, and when no longer.
    let shown: (Bool) -> Void
    let toggle: () -> Void
    let showWhole: () -> Void
    /// Words searched for that it has, marked (empty: none).
    var searched = ""
    /// The match shown now: marked out.
    var currentMatch = false
    /// Each move to it as the match: its answer scrolls to the words (0: never).
    var reveal = 0
    /// Branch from Here: a branch of the session beginning after this turn (nil: it can't be).
    var branch: (() -> Void)?
    @AppStorage(TextStyle.sizeKey) private var textSize = TextStyle.standardSize
    @AppStorage(TextStyle.fontKey) private var font: MarkdownFont = .system

    static let column: CGFloat = 16
    /// The dot, level with the card's first line.
    static let dotY: CGFloat = 21
    /// Between one card and the next (half above, half below each): the tree's line runs through it.
    static let gap: CGFloat = 8

    var body: some View {
        let turn = row.turn
        HStack(alignment: .top, spacing: 4) {
            HistoryGutter(row: row)
                .frame(width: CGFloat(row.depth + 1) * Self.column + 4)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(Self.when(turn.askedAt, now: now))
                        .uiFont(10.5, digits: true)
                        .foregroundStyle(.secondary)
                    OutcomeBadge(turn: turn)
                    if reminded {
                        Image(systemName: "bell.fill")
                            .uiFont(9)
                            .foregroundStyle(.blue)
                            .help("Agent Buddy reminded you when this finished")
                    }
                    if turn.separate {
                        badge("Sent separately", help: row.current
                            ? "Sent on its own, as Agent Buddy's message box does (claude -p): the session's own window doesn't show it"
                            : "Sent on its own, as Agent Buddy's message box does (claude -p): the session's own window didn't see it, and what was typed there next carried on without it")
                    } else if row.branchStart {
                        badge("Edited away", help: "You went back and asked something else here; this line was left behind")
                    }
                    Spacer(minLength: 0)
                    if let branch {
                        Button(action: branch) {
                            Image(systemName: "arrow.triangle.branch")
                                .uiFont(10.5, weight: .medium)
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help("Branch from here: a new session with the conversation up to this prompt and its answer. What you send there leaves this session as it is.")
                    }
                    if !turn.usage.isEmpty {
                        Text("\(TokenStatistics.compact(turn.tokens.total)) tokens")
                            .uiFont(10.5, digits: true)
                            .foregroundStyle(.secondary)
                            .help(turn.usage.map { "\($0.model): \(TokenStatistics.compact($0.counts.total))" }.joined(separator: "\n"))
                    }
                    if expanded || turn.answer != nil || turn.text.count > 120 || !turn.usage.isEmpty {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .uiFont(8.5, weight: .semibold)
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
                .help(expanded ? "Click to fold it" : "Click for the whole prompt, the agent's answer and its tokens")
                if expanded {
                    // Open: select any of it to copy it.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(promptText)
                            .font(.system(size: textSize - 0.5, design: TextStyle.design(font)))
                            .fixedSize(horizontal: false, vertical: true)
                        if !turn.selections.isEmpty {
                            PromptSelectionsView(selections: turn.selections, open: true, searched: searched)
                        }
                        let read = steps?.steps.isEmpty == false ? steps : nil
                        if read != nil || turn.answer != nil {
                            // The prompt above, the agent's answer below.
                            Rectangle()
                                .fill(Theme.border)
                                .frame(height: 1)
                                .padding(.vertical, 4)
                            // The words in the prompt itself: it shows them; else the answer scrolls to them.
                            let inPrompt = !searched.isEmpty && turn.text.range(of: searched, options: HistorySearch.options) != nil
                            TurnPage(steps: read, answer: turn.answer ?? "", whole: wholeAnswer, showWhole: showWhole,
                                     searched: searched, reveal: inPrompt ? 0 : reveal)
                                .padding(.top, 2)
                        } else if turn.outcome == .running {
                            Text("No answer yet: it's working on it. Nothing shows while it thinks, and at a high effort a hard question can take 5 minutes or more.")
                                .uiFont(11)
                                .foregroundStyle(.secondary)
                        }
                        if !turn.usage.isEmpty {
                            TokenTable(usage: turn.usage)
                                .padding(.top, 4)
                        }
                    }
                    .textSelection(.enabled)
                    .onAppear { shown(true) }
                    .onDisappear { shown(false) }
                } else {
                    Text(promptText)
                        .font(.system(size: textSize - 0.5, design: TextStyle.design(font)))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: toggle)
                        .help("Click for the whole prompt, the agent's answer and its tokens")
                    if !turn.selections.isEmpty {
                        PromptSelectionsView(selections: turn.selections, open: false)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: toggle)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The match shown now, among those found: its edge blue.
            .historyCard(marked: currentMatch)
            .padding(.vertical, Self.gap / 2)
        }
        .opacity(row.current ? 1 : 0.6)
        .contextMenu {
            if let branch {
                Button("Branch from Here", action: branch)
            }
        }
    }

    static func when(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? Format.clock(date, now: now) : Format.dayAndTime(date)
    }

    /// The prompt, the words searched for marked.
    private var promptText: AttributedString {
        searched.isEmpty ? AttributedString(row.turn.text) : HistorySearch.marked(row.turn.text, searched)
    }

    private func badge(_ words: String, help: String) -> some View {
        Text(words)
            .uiFont(9.5, weight: .medium)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Theme.fill))
            .help(help)
    }

}

/// A row is redrawn only when what it shows changed (its turn, steps, whether
/// it's open, the day), not each time the window's other parts do. Its actions
/// are the same for the same row.
extension PromptRowView: Equatable {
    static func == (a: PromptRowView, b: PromptRowView) -> Bool {
        a.row == b.row && a.reminded == b.reminded && a.expanded == b.expanded && a.wholeAnswer == b.wholeAnswer
            && a.now == b.now && a.steps == b.steps && a.searched == b.searched && a.currentMatch == b.currentMatch && a.reveal == b.reveal
            && (a.branch == nil) == (b.branch == nil)
    }
}

/// Where a branch begins, after the history it takes (shown until its own log has
/// it): its name, what it's of, and that what's sent goes to it alone.
struct BranchStartRow: View {
    @ObservedObject var details: SessionDetails
    let fresh: SessionDetails.Fresh
    let branch: SessionDetails.Branch

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                line
                Label(branch.name ?? "Branch", systemImage: "arrow.triangle.branch")
                    .uiFont(11.5, weight: .semibold)
                    .lineLimit(1)
                    .foregroundStyle(Theme.accent)
                    .layoutPriority(1)
                line
            }
            Text(fresh.started
                 ? "Branched from \u{201C}\(branch.title)\u{201D}: the prompt below goes to the branch alone."
                 : "Begins here, from \u{201C}\(branch.title)\u{201D}. What you send next goes to the branch alone; that session stays as it is.")
                .uiFont(10.5)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private var line: some View {
        Rectangle()
            .fill(Theme.accent.opacity(0.35))
            .frame(height: 1)
    }
}

/// A prompt just sent from here: at the end of the line, as the latest, until
/// the session's log has it and it shows as itself.
/// A new session's window before its log shows: where it begins, then the
/// first prompt, sent.
struct FreshSessionView: View {
    @ObservedObject var details: SessionDetails
    let fresh: SessionDetails.Fresh

    var body: some View {
        if let pending = details.pending {
            ScrollView {
                PendingPromptRow(pending: pending, client: details.agent.clientName, now: details.now, lineAbove: false)
                    .padding(.vertical, 8)
            }
        } else if let branch = fresh.branchOf {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "arrow.triangle.branch")
                    .uiFont(22)
                    .foregroundStyle(.secondary)
                Text(branch.name ?? "Branch of \u{201C}\(branch.title)\u{201D}")
                    .uiFont(14, weight: .semibold)
                    .multilineTextAlignment(.center)
                Text(fresh.folder + (details.host.map { " on \($0)" } ?? ""))
                    .uiFont(11, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Text("Its \(branch.prompts == 1 ? "prompt" : "\(branch.prompts) prompts") so far go with it. What you send next goes to the branch alone; the session it came from stays as it is.")
                    .uiFont(11)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(.horizontal, 30)
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 8) {
                Spacer()
                AgentMark(agent: details.agent)
                Text("New \(details.agent.clientName) session")
                    .uiFont(14, weight: .semibold)
                Text(fresh.folder + (details.host.map { " on \($0)" } ?? ""))
                    .uiFont(11, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Text("Your first prompt below begins it, in that folder. Then this window follows the session like any other.")
                    .uiFont(11)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(.horizontal, 30)
            .frame(maxWidth: .infinity)
        }
    }
}

struct PendingPromptRow: View {
    static let id = "pending-prompt"
    let pending: SessionDetails.PendingPrompt
    let client: String
    let now: Date
    let lineAbove: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Canvas { context, _ in
                let x = PromptRowView.column / 2 + 2
                let dotY = PromptRowView.dotY
                if lineAbove {
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: dotY))
                    context.stroke(path, with: .color(Color.secondary.opacity(0.35)), lineWidth: 1.5)
                }
                context.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: dotY - 4.5, width: 9, height: 9)), with: .color(.accentColor))
            }
            .frame(width: PromptRowView.column + 4)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(PromptRowView.when(pending.at, now: now))
                        .uiFont(10.5, digits: true)
                        .foregroundStyle(.secondary)
                    Label("working", systemImage: "ellipsis.circle")
                        .uiFont(10.5)
                        .foregroundStyle(.blue)
                        .labelStyle(.titleAndIcon)
                    Text("Sent from here")
                        .uiFont(9.5, weight: .medium)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.fill))
                    Spacer(minLength: 0)
                }
                Text(pending.text)
                    .uiFont(12)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let attached = pending.attached {
                    Label("With your selection: \(attached)", systemImage: "text.cursor")
                        .uiFont(10.5)
                        .foregroundStyle(.secondary)
                }
                Text("No answer yet: \(client) is starting on it.")
                    .uiFont(11)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .historyCard()
            .padding(.vertical, PromptRowView.gap / 2)
        }
    }
}

/// Inside a ScrollView: its scroll bar floats over what scrolls, shown while
/// scrolling, rather than in a solid track beside it (as macOS draws it with a
/// mouse connected), which showed as a white strip beside the cards. SwiftUI
/// sets the style back as it updates the scroll view, so it's watched and set again.
struct OverlayScroller: NSViewRepresentable {
    final class Probe: NSView {
        private var watch: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch?.invalidate()
            watch = nil
            guard window != nil, let scroll = enclosingScrollView else { return }
            scroll.scrollerStyle = .overlay
            watch = scroll.observe(\.scrollerStyle) { scroll, _ in
                // At once, so the solid track isn't drawn in between.
                MainActor.assumeIsolated {
                    if scroll.scrollerStyle != .overlay {
                        scroll.scrollerStyle = .overlay
                    }
                }
            }
        }
    }

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// A prompt's card in an agent window: on the page, a little see-through on
/// frosted glass; `marked`, its edge blue (the match shown now).
struct HistoryCard: ViewModifier {
    var marked = false
    @AppStorage(FrostedGlass.key) private var glass = true

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(shape.fill(glass ? Theme.card.opacity(0.82) : Theme.card))
            .overlay(shape.strokeBorder(marked ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: marked ? 1.5 : 1))
    }
}

extension View {
    func historyCard(marked: Bool = false) -> some View {
        modifier(HistoryCard(marked: marked))
    }
}

/// The tree's lines: the line each level runs on, a dot for the prompt, and a
/// bend where an edited-away branch leaves the line above it.
struct HistoryGutter: View {
    let row: HistoryRow

    var body: some View {
        Canvas { context, size in
            let line = GraphicsContext.Shading.color(Color.secondary.opacity(0.35))
            func x(_ level: Int) -> CGFloat { CGFloat(level) * PromptRowView.column + PromptRowView.column / 2 + 2 }
            let dotY = PromptRowView.dotY
            for level in row.guides {
                var path = Path()
                path.move(to: CGPoint(x: x(level), y: 0))
                path.addLine(to: CGPoint(x: x(level), y: size.height))
                context.stroke(path, with: line, lineWidth: 1.5)
            }
            let me = x(row.depth)
            if row.lineAbove {
                var path = Path()
                path.move(to: CGPoint(x: me, y: 0))
                path.addLine(to: CGPoint(x: me, y: dotY))
                context.stroke(path, with: line, lineWidth: 1.5)
            }
            if row.lineBelow {
                var path = Path()
                path.move(to: CGPoint(x: me, y: dotY))
                path.addLine(to: CGPoint(x: me, y: size.height))
                context.stroke(path, with: line, lineWidth: 1.5)
            }
            if row.branchStart, row.depth > 0 {
                var path = Path()
                let from = x(row.depth - 1)
                path.move(to: CGPoint(x: from, y: max(0, dotY - 12)))
                path.addQuadCurve(to: CGPoint(x: me, y: dotY), control: CGPoint(x: from, y: dotY))
                context.stroke(path, with: line, lineWidth: 1.5)
            }
            let dot = Path(ellipseIn: CGRect(x: me - 4.5, y: dotY - 4.5, width: 9, height: 9))
            if row.current {
                context.fill(dot, with: .color(.accentColor))
            } else {
                context.fill(dot, with: .color(Theme.card))
                context.stroke(dot, with: line, lineWidth: 1.5)
            }
        }
    }
}

/// How a turn went, in a few words.
struct OutcomeBadge: View {
    let turn: PromptTurn

    var body: some View {
        if turn.outcome == .running {
            // How long so far, a minute at a time: while it thinks, nothing else shows.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                badge("ellipsis.circle", .blue, Self.working(since: turn.askedAt, now: context.date))
            }
        } else if let (symbol, color, words) = describe {
            badge(symbol, color, words)
        }
    }

    private func badge(_ symbol: String, _ color: Color, _ words: String) -> some View {
        Label(words, systemImage: symbol)
            .uiFont(10.5)
            .foregroundStyle(color)
            .labelStyle(.titleAndIcon)
    }

    /// "working for 4 min"; just "working" under a minute, or for a turn left
    /// unfinished long ago.
    static func working(since: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(since) / 60)
        guard minutes >= 1, minutes < 12 * 60 else { return "working" }
        return minutes < 60 ? "working for \(minutes) min" : "working for \(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }

    private var describe: (String, Color, String)? {
        // A turn under a second long was replayed into the log, not timed.
        let took = turn.duration.flatMap { $0 >= 1 ? " in \(Format.duration($0))" : nil } ?? ""
        switch turn.outcome {
        case .completed: return ("checkmark.circle.fill", .green, "done\(took)")
        case .failed: return ("exclamationmark.circle.fill", .red, "stopped with an error")
        case .limited: return ("hourglass.circle.fill", .orange, "hit a usage limit")
        case .interrupted: return ("stop.circle", .secondary, "interrupted")
        case .running: return ("ellipsis.circle", .blue, "working")
        case .open: return nil
        }
    }
}

/// The pin in an agent window's title bar: clicked, the window stays above
/// every app's windows on its desktop; right-clicked, the choice of that, of
/// every desktop, or of only beside its session's own window (VS Code's, Zed's…).
struct PinButton: View {
    @ObservedObject var details: SessionDetails

    var body: some View {
        Button {
            details.togglePin()
        } label: {
            Image(systemName: details.pinned ? "pin.fill" : "pin")
                .uiFont(11.5, weight: .medium)
                .rotationEffect(.degrees(details.pinned ? 0 : 45))
                .foregroundStyle(details.pinMode == .everywhere ? Color.orange : details.pinMode == .toWindow ? Color.purple
                                 : details.pinned ? Theme.accent : Color.secondary)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .frame(width: 30, height: 28)
        .contextMenu {
            choice("Pin on This Desktop", .desktop)
            choice("Pin on Every Desktop", .everywhere)
            choice("Pin to Its Window" + (details.pinnedApp.map { " in \($0)" } ?? ""), .toWindow)
            if details.pinned {
                Divider()
                Button("Unpin") { details.pin(.off) }
            }
        }
        .help(help)
    }

    /// A way to pin it, ticked when it's pinned so.
    private func choice(_ title: String, _ mode: SessionDetails.PinMode) -> some View {
        Button {
            details.pin(mode)
        } label: {
            if details.pinMode == mode {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var help: String {
        switch details.pinMode {
        case .off:
            return "Pin: keep this window above all other windows on this desktop. Right-click for every desktop, or for only beside its session's window."
        case .desktop:
            return "Pinned above all windows on this desktop. Click to unpin; right-click for more."
        case .toWindow:
            return "Pinned to its session's window" + (details.pinnedApp.map { " in \($0)" } ?? "")
                + ": it shows while that window's in front, and hides while another app is. Click to unpin."
        case .everywhere:
            return "Pinned above all windows, on every desktop. Click to unpin."
        }
    }
}

/// Whether new agent windows open as tabs of the one in front (Settings ›
/// Appearance, or a window's Tabs menu).
@MainActor
final class WindowTabs: ObservableObject {
    @Published var openAsTabs = false
    /// Told when a window's Tabs menu changes it, for Settings to keep.
    var onChange: ((Bool) -> Void)?
}

/// The Tabs menu in an agent window's title bar: every agent window merged
/// into tabs of this one, this tab moved to a window of its own, and whether
/// new ones open as tabs. Built as it opens, so it offers only what can be done.
@MainActor
final class WindowTabsMenu: NSObject {
    let view: NSView
    private let button: NSButton
    private weak var window: NSWindow?
    private let tabs: WindowTabs
    private weak var controller: SessionDetailsController?

    init(window: NSWindow, tabs: WindowTabs, controller: SessionDetailsController) {
        self.window = window
        self.tabs = tabs
        self.controller = controller
        button = NSButton(image: NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Tabs") ?? NSImage(),
                          target: nil, action: nil)
        view = NSView(frame: NSRect(x: 0, y: 0, width: 30, height: 28))
        super.init()
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        button.frame = NSRect(x: 2, y: 3, width: 26, height: 22)
        button.target = self
        button.action = #selector(open)
        button.toolTip = "Tabs: merge the agent windows into tabs of one window"
        button.setAccessibilityLabel("Tabs")
        view.addSubview(button)
    }

    @objc private func open() {
        guard let window else { return }
        let menu = NSMenu()
        let others = (controller?.agentWindows.count ?? 1) - (window.tabbedWindows?.count ?? 1)
        let merge = menu.addItem(withTitle: "Merge All Agent Windows", action: others > 0 ? #selector(mergeAll) : nil, keyEquivalent: "")
        merge.target = self
        let tabCount = window.tabbedWindows?.count ?? 1
        let separate = menu.addItem(withTitle: "Move Tab to New Window", action: tabCount > 1 ? #selector(separate) : nil, keyEquivalent: "")
        separate.target = self
        menu.addItem(.separator())
        let always = menu.addItem(withTitle: "Open New Agent Windows as Tabs", action: #selector(toggleOpenAsTabs), keyEquivalent: "")
        always.target = self
        always.state = tabs.openAsTabs ? .on : .off
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
    }

    @objc private func mergeAll() {
        guard let window else { return }
        controller?.mergeAll(into: window)
    }

    @objc private func separate() {
        window?.moveTabToNewWindow(nil)
    }

    @objc private func toggleOpenAsTabs() {
        tabs.openAsTabs.toggle()
        tabs.onChange?(tabs.openAsTabs)
    }
}

/// How much room an agent window has. Short or narrow, the parts around the
/// history give it room: the header in a line, buttons as their icons, and the
/// message box's explanations left out (its warnings stay).
struct WindowRoom: Equatable {
    var short = false
    var narrow = false

    static let shortBelow: CGFloat = 600
    static let narrowBelow: CGFloat = 520
    /// As small as an agent window goes, the history still in sight.
    static let minimum = NSSize(width: 360, height: 340)
}

private struct WindowRoomKey: EnvironmentKey {
    static let defaultValue = WindowRoom()
}

extension EnvironmentValues {
    var windowRoom: WindowRoom {
        get { self[WindowRoomKey.self] }
        set { self[WindowRoomKey.self] = newValue }
    }
}

/// A label's style, picked as the room allows.
struct AnyLabelStyle: LabelStyle {
    let iconAlone: Bool

    static let iconOnly = AnyLabelStyle(iconAlone: true)
    static let titleAndIcon = AnyLabelStyle(iconAlone: false)

    func makeBody(configuration: Configuration) -> some View {
        if iconAlone {
            configuration.icon
        } else {
            HStack(spacing: 4) {
                configuration.icon
                configuration.title
            }
        }
    }
}
