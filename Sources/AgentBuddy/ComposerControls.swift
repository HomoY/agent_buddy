import AgentBuddyCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The message box's controls, as an agent's own has them: + for files, how
/// it may act (Auto…), the model, its effort and fast mode. Each starts as the
/// session has it; a choice holds for the prompts sent from this window.
struct ComposerControls: View {
    @ObservedObject var details: SessionDetails
    @ObservedObject var composing: MessageDraft

    /// The session as it is, and as it would be sent.
    private var session: PromptSender.Request? { details.sessionRequest("\u{2026}") }
    private var chosen: PromptSender.Request? { session?.with(composing.options) }

    var body: some View {
        // However narrow the window, the controls stay on one line, each whole:
        // the mode's and fast mode's names give way to their symbols, then the effort's.
        ViewThatFits(in: .horizontal) {
            bar(.names)
            bar(.symbols)
            bar(.fewest)
        }
        .onAppear { details.loadModels() }
    }

    /// How much of the controls' names show.
    private enum Names {
        case names, symbols, fewest
    }

    private func bar(_ names: Names) -> some View {
        HStack(spacing: 2) {
            addMenu
            modeMenu(named: names == .names)
            modelMenu
            effortMenu(named: names != .fewest)
            fastToggle(named: names == .names)
        }
        .fixedSize()
    }

    // MARK: - +

    private var addMenu: some View {
        Menu {
            Button("Add Files or Photos\u{2026}") { Attachments.choose(into: composing) }
            Button("Grab a Picture of the Screen") { Attachments.grab(into: composing) }
            Button("Paste Image or File") { Attachments.paste(into: composing) }
                .disabled(!Attachments.canPaste())
        } label: {
            Image(systemName: "plus")
        }
        .composerMenu()
        .help("Send files or pictures with the prompt (or drop them on the box)")
    }

    // MARK: - Mode

    struct Mode {
        let id: String
        let name: String
        let what: String
    }

    private var modes: [Mode] {
        Self.modes(agent: details.agent, own: session?.permissionMode)
    }

    /// How it may act, as the menu offers it.
    static func modes(agent: Agent, own permissionMode: String?) -> [Mode] {
        var modes: [Mode]
        switch agent {
        case .claude:
            modes = [Mode(id: "auto", name: "Auto", what: "Claude decides what's safe to do"),
                     Mode(id: "acceptEdits", name: "Accept edits", what: "it edits files; anything else that asks is refused"),
                     Mode(id: "plan", name: "Plan", what: "it plans, and changes nothing")]
            // The session's own, when it's none of these (one that skipped the checks
            // keeps them from here): nothing that asks goes through.
            let own = permissionMode ?? "default"
            if !modes.contains(where: { $0.id == own }) {
                modes.append(Mode(id: own, name: "Ask first", what: "anything that asks is refused, as no one's here to answer"))
            }
        case .codex:
            modes = [Mode(id: "auto", name: "Auto", what: "it works in the folder; Codex's reviewer decides a step beyond it"),
                     Mode(id: "workspace", name: "Folder only", what: "it works in the folder; a step beyond is refused"),
                     Mode(id: "read-only", name: "Read only", what: "it reads, and changes nothing")]
        default:
            modes = []
        }
        return modes
    }

    private func modeMenu(named: Bool) -> some View {
        let current = chosen?.mode ?? (details.agent == .claude ? "default" : "workspace")
        let shown = modes.first { $0.id == current } ?? modes.last
        return Menu {
            Picker("Mode", selection: Binding(
                get: { current },
                set: { composing.options.mode = $0 == (session?.mode ?? "default") ? nil : $0 })) {
                ForEach(modes, id: \.id) { mode in
                    Text("\(mode.name): \(mode.what)").tag(mode.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if named {
                Label(shown?.name ?? "Mode", systemImage: current == "auto" ? "wand.and.stars" : "hand.raised")
            } else {
                Image(systemName: current == "auto" ? "wand.and.stars" : "hand.raised")
            }
        }
        .composerMenu(highlighted: current == "auto")
        .help("How it may act: \(shown?.what ?? "")")
    }

    // MARK: - Model

    private var modelMenu: some View {
        let current = chosen?.model
        return Menu {
            Picker("Model", selection: Binding(
                get: { current.map(listed) ?? "" },
                set: { composing.options.model = same($0, session?.model) ? nil : $0 })) {
                ForEach(models, id: \.id) { model in
                    Text(model.name).tag(model.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if details.agent == .codex, composing.codexModels == nil {
                Text(composing.modelsProblem.map { "Codex's models: \($0)" } ?? "Asking Codex for its models\u{2026}")
            }
        } label: {
            Text(current.map(name) ?? "Model")
        }
        .composerMenu()
        .help("The model for prompts sent from here")
    }

    /// The models to choose from, the session's among them.
    private var models: [(id: String, name: String)] {
        var models: [(id: String, name: String)]
        switch details.agent {
        case .claude:
            // Each the latest of its family, by its name ("Fable 5.2"): the alias is sent, which Claude Code resolves.
            models = ClaudeModels.choices.map { ($0, ClaudeModels.name($0)) }
        case .codex:
            models = (composing.codexModels ?? []).map { ($0.id, $0.name) }
        default:
            models = []
        }
        // The session's own (an older one, say), unless it's one of those.
        for model in [session?.model, composing.options.model].compactMap({ $0 }) where !models.contains(where: { same($0.id, model) }) {
            models.insert((model, name(model)), at: 0)
        }
        return models
    }

    /// Two names of one model: Claude Code's alias and the model it stands for ("opus", "claude-opus-5-5").
    private func same(_ first: String, _ second: String?) -> Bool {
        details.agent == .claude ? ClaudeModels.same(first, second) : first == second
    }

    /// The menu's own name for a model: its alias's, when it's the latest of its family.
    private func listed(_ model: String) -> String {
        models.first { same($0.id, model) }?.id ?? model
    }

    private func name(_ model: String) -> String {
        switch details.agent {
        case .claude: return ClaudeModels.name(model)
        default: return composing.codexModels?.first { $0.id == model }?.name ?? model
        }
    }

    // MARK: - Effort

    private var efforts: [String] {
        switch details.agent {
        case .claude:
            return ClaudeModels.efforts
        case .codex:
            let model = composing.codexModels?.first { $0.id == chosen?.model }
            return model?.efforts.isEmpty == false ? model?.efforts ?? [] : ["low", "medium", "high", "xhigh"]
        default:
            return []
        }
    }

    private func effortMenu(named: Bool) -> some View {
        let current = chosen?.effort
        return Menu {
            Picker("Effort", selection: Binding(
                get: { current ?? "" },
                set: { composing.options.effort = $0.isEmpty || $0 == session?.effort ? nil : $0 })) {
                if session?.effort == nil {
                    Text("As it's set").tag("")
                }
                ForEach(efforts, id: \.self) { effort in
                    Text(Self.effortName(effort)).tag(effort)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if named {
                Text(current.map(Self.effortName) ?? "Effort")
            } else {
                Image(systemName: "gauge.with.dots.needle.50percent")
            }
        }
        .composerMenu()
        .help("How hard it thinks" + (current.map { ": \(Self.effortName($0))" } ?? ""))
    }

    static func effortName(_ effort: String) -> String {
        switch effort {
        case "xhigh": return "Extra high"
        default: return effort.prefix(1).uppercased() + effort.dropFirst()
        }
    }

    // MARK: - Fast

    /// Codex's fast mode is a model's; while the list isn't in, it's offered.
    private var fastAvailable: Bool {
        guard details.agent == .codex, let models = composing.codexModels else { return details.agent != .copilot }
        return models.first { $0.id == chosen?.model }?.fast ?? true
    }

    private func fastToggle(named: Bool) -> some View {
        let on = chosen?.fast == true
        return Button {
            composing.options.fast = !on
        } label: {
            Label("Fast", systemImage: on ? "bolt.fill" : "bolt")
        }
        .buttonStyle(ComposerChipStyle(highlighted: on, named: named))
        .disabled(!fastAvailable)
        .help(details.agent == .claude
              ? "Fast mode: the same model, faster output (it uses more of your usage)"
              : "Fast mode: Codex's faster tier (it uses more of your usage)")
    }
}

/// The files to send with the prompt, each with its × to leave it out.
struct AttachedFiles: View {
    @ObservedObject var composing: MessageDraft

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(composing.files, id: \.self) { file in
                    HStack(spacing: 4) {
                        Image(systemName: PromptSender.isImage(file.path) ? "photo" : "doc")
                            .foregroundStyle(.secondary)
                        Text(file.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 160, alignment: .leading)
                        Button {
                            composing.files.removeAll { $0 == file }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Don't send it")
                    }
                    .uiFont(11)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.fill))
                    .help(file.path)
                }
            }
        }
    }
}

/// Adding files to the message box: chosen, pasted or dropped.
@MainActor
enum Attachments {
    /// At most this many files with a prompt.
    static let most = 10

    static func add(_ urls: [URL], to composing: MessageDraft) {
        for url in urls where url.isFileURL && !composing.files.contains(url) && composing.files.count < most {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            composing.files.append(url)
        }
    }

    static func choose(into composing: MessageDraft) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Files and pictures to send with the prompt"
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            add(panel.urls, to: composing)
        }
    }

    /// Whether the clipboard holds files or a picture, which ⌘V in the box
    /// sends with the prompt rather than typing.
    static func canPaste(from pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    /// The clipboard's files, or its picture (a screenshot copied, say), kept
    /// as a PNG. True if anything was taken from it.
    @discardableResult
    static func paste(into composing: MessageDraft, from pasteboard: NSPasteboard = .general) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls, to: composing)
            return true
        }
        guard let image = pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage,
              let file = keep(image, called: "Pasted image")
        else { return false }
        add([file], to: composing)
        return true
    }

    /// A picture that came as a picture and not as a file (pasted, or dragged
    /// from a web page or Photos), kept as a PNG to send with the prompt.
    static func keep(_ image: NSImage, called name: String) -> URL? {
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return nil }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Agent Buddy/Pasted", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let file = folder.appendingPathComponent("\(name) \(stamp.string(from: Date())).png")
        return (try? png.write(to: file)) != nil ? file : nil
    }

    /// A picture of part of the screen, as ⌃⇧⌘4 takes one, but straight into
    /// the box: Agent Buddy steps out of the way, you drag over what you want
    /// (or press Space for a window, Esc to think better of it), and the
    /// picture goes with your prompt.
    static func grab(into composing: MessageDraft) {
        guard composing.files.count < most else { return }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Agent Buddy/Shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let file = folder.appendingPathComponent("Screenshot \(stamp.string(from: Date())).png")
        // Whether macOS lets Agent Buddy take pictures of the screen: asked for
        // only if nothing comes of it, so a Mac that allows it isn't bothered.
        let allowed = CGPreflightScreenCaptureAccess()
        // Agent Buddy's windows go away while you choose, so they're not in the
        // way of what's behind them. (Hidden, not closed: tabs stay as they are.)
        let front = NSApp.keyWindow
        NSApp.hide(nil)
        Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            // -i: you choose the part; -o: no window shadow; -x: no shutter sound.
            let taken = await Task.detached(priority: .userInitiated) {
                ProcessRunner.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), ["-i", "-o", "-x", file.path], timeout: 300)
            }.value
            NSApp.activate(ignoringOtherApps: true)
            front?.makeKeyAndOrderFront(nil)
            guard FileManager.default.fileExists(atPath: file.path) else {
                // Nothing taken: thought better of it, or macOS wouldn't let it.
                if !allowed {
                    Diagnostics.log("grab: nothing taken; Agent Buddy may not be allowed to record the screen")
                    CGRequestScreenCaptureAccess()
                    sayItNeedsPermission()
                } else if let taken, taken.status != 0, taken.status != 1 {
                    Diagnostics.log("grab: screencapture said \(taken.status): \(taken.text.prefix(200))")
                }
                return
            }
            Diagnostics.log("grab: \(file.lastPathComponent) goes with the next prompt")
            add([file], to: composing)
        }
    }

    /// macOS asked, and said no (or hasn't been restarted since it said yes).
    private static func sayItNeedsPermission() {
        let alert = NSAlert()
        alert.messageText = "Agent Buddy needs to be allowed to record the screen."
        alert.informativeText = "To take a picture of part of your screen, switch Agent Buddy on under System Settings \u{203A} Privacy & Security \u{203A} Screen & System Audio Recording, then open Agent Buddy again.\n\nUntil then, take one with \u{2303}\u{21E7}\u{2318}4 and press Paste Image or File."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            VoiceInput.settings("ScreenCapture")
        }
    }

    /// What's dropped on the box: files, and pictures dropped as pictures
    /// (dragged out of a web page, Preview or Photos), which are kept as PNGs.
    static func drop(_ providers: [NSItemProvider], into composing: MessageDraft) -> Bool {
        var taken = false
        for provider in providers {
            if provider.canLoadObject(ofClass: NSURL.self) {
                taken = true
                _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                    guard let url = (object as? NSURL) as URL? else { return }
                    Task { @MainActor in add([url], to: composing) }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                taken = true
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage else { return }
                    Task { @MainActor in
                        if let file = keep(image, called: "Dropped image") {
                            add([file], to: composing)
                        }
                    }
                }
            }
        }
        return taken
    }

    /// ⌘V while you're writing a message, with files or a picture on the
    /// clipboard: they go with the prompt instead of being typed into the box.
    /// Any other clipboard (words, as usual) is left to the box itself.
    static func watchPaste(isBox: @escaping (NSWindow) -> MessageDraft?) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isPaste(event), let window = event.window, typing(in: window),
                  let composing = isBox(window), canPaste()
            else { return event }
            paste(into: composing)
            return nil
        }
    }

    /// ⌘V, and not ⇧⌘V or ⌥⌘V.
    static func isPaste(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "v"
    }

    /// Whether the message box has the keyboard in this window: it's the box
    /// that wraps (the search bar's words run on in a line).
    static func typing(in window: NSWindow) -> Bool {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        return (editor.delegate as? NSTextField)?.cell?.wraps == true
    }
}

/// A control in the message box's bar: small, in the label's color as macOS
/// draws a borderless menu's, tinted when it's on.
struct ComposerChipStyle: ButtonStyle {
    var highlighted = false
    /// Its name beside its symbol, or the symbol alone.
    var named = true

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if named {
                configuration.label.labelStyle(.titleAndIcon)
            } else {
                configuration.label.labelStyle(.iconOnly)
            }
        }
            .font(.system(size: NSFont.smallSystemFontSize))
            // Whole, on one line: never squeezed into a column of letters.
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .foregroundStyle(highlighted ? Theme.accent : Color.primary)
            .background(Capsule().fill(
                highlighted ? Theme.accentSoft
                    : configuration.isPressed ? Theme.fillSelected : Theme.fill))
            .contentShape(Rectangle())
    }
}

extension View {
    /// A menu in the message box's bar: macOS draws it, small; tinted when it's on.
    func composerMenu(highlighted: Bool = false) -> some View {
        self
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .controlSize(.small)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(Capsule().fill(highlighted ? Theme.accentSoft : Theme.fill))
    }
}
