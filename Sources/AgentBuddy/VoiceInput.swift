import AVFoundation
import AppKit
import AgentBuddyCore
import Speech
import SwiftUI

/// Speaking a prompt into the message box, as the agents' own apps have you do:
/// press the microphone, say it, and the words appear in the box as you speak.
/// macOS listens, on this Mac itself wherever it can (`requiresOnDeviceRecognition`:
/// then nothing of what you say leaves the Mac). Only one box listens at a time.
@MainActor
final class VoiceInput: ObservableObject {
    static let shared = VoiceInput()

    /// The box being spoken into now; nil when nothing is listening.
    @Published private(set) var speaking: MessageDraft?
    /// How loud it is now, 0 to 1: the button's ring follows it.
    @Published private(set) var level: Double = 0
    /// Why it couldn't listen, in words; nil when nothing went wrong.
    @Published private(set) var problem: String?
    /// Whether what was said never left the Mac (macOS listened here).
    @Published private(set) var onDevice = true
    /// What macOS listens in ("English (US)"), once it has.
    @Published private(set) var language: String?

    /// Where the words go until the last of them has come, which is a moment
    /// after the microphone is pressed again.
    private var target: MessageDraft?
    /// The box's words before it listened: what's said follows them.
    private var before = ""
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    /// The loudness is told the window a few times a second, not with every buffer.
    private var toldLevel = Date.distantPast

    /// For the self-test: no microphone, no macOS listening.
    var standIn: ((String) -> Void)?

    func isSpeaking(into draft: MessageDraft) -> Bool {
        speaking === draft
    }

    /// The microphone pressed: start listening, or stop if this box already is.
    func toggle(into draft: MessageDraft) {
        if speaking === draft {
            stop()
        } else {
            start(into: draft)
        }
    }

    /// Its window closed, or a prompt went: stop listening if it was this box.
    func stop(if draft: MessageDraft) {
        if speaking === draft {
            stop()
        }
    }

    func start(into draft: MessageDraft) {
        stop()
        problem = nil
        if let standIn {
            before = draft.text
            target = draft
            speaking = draft
            standIn("started")
            return
        }
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else {
                    self.problem = status == .denied
                        ? "Agent Buddy isn't allowed to use Speech Recognition: switch it on under System Settings \u{203A} Privacy & Security \u{203A} Speech Recognition."
                        : "macOS doesn't allow Speech Recognition on this Mac."
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    Task { @MainActor in
                        guard allowed else {
                            self.problem = "Agent Buddy isn't allowed to use the microphone: switch it on under System Settings \u{203A} Privacy & Security \u{203A} Microphone."
                            return
                        }
                        self.listen(into: draft)
                    }
                }
            }
        }
    }

    /// The language macOS listens in: the one chosen under the microphone, else
    /// the Mac's own.
    nonisolated static let languageKey = "voice.language"

    nonisolated static var chosen: Locale {
        let identifier = UserDefaults.standard.string(forKey: languageKey) ?? ""
        return identifier.isEmpty ? .current : Locale(identifier: identifier)
    }

    /// Every language macOS can listen in, by name, asked once.
    nonisolated static let languages: [Language] = SFSpeechRecognizer.supportedLocales()
        .map { Language(id: $0.identifier, name: name(of: $0)) }
        .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }

    struct Language: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
    }

    private func listen(into draft: MessageDraft) {
        guard let recognizer = SFSpeechRecognizer(locale: Self.chosen) ?? SFSpeechRecognizer() else {
            problem = "macOS can't listen in \(Self.name(of: Self.chosen)). Choose another language under the microphone."
            return
        }
        guard recognizer.isAvailable else {
            problem = "macOS isn't ready to listen in \(Self.name(of: recognizer.locale)). Its dictation languages are under System Settings \u{203A} Keyboard \u{203A} Dictation."
            return
        }
        language = Self.name(of: recognizer.locale)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // On this Mac, so what you say goes nowhere; macOS has the words for a
        // language it has downloaded (Dictation does the same).
        onDevice = recognizer.supportsOnDeviceRecognition
        request.requiresOnDeviceRecognition = onDevice
        request.addsPunctuation = true
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "No microphone is listening on this Mac."
            return
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let loud = Self.loudness(buffer)
            Task { @MainActor in self?.heard(loud) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            problem = "The microphone didn't start: \(error.localizedDescription)"
            return
        }
        before = draft.text
        target = draft
        speaking = draft
        self.engine = engine
        self.request = request
        self.recognizer = recognizer
        Diagnostics.log("voice: listening in \(language ?? "?")\(onDevice ? ", on this Mac" : " (macOS sends it to Apple: this Mac hasn't that language for dictation)")")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = result?.isFinal ?? false
            Task { @MainActor in self?.said(text, done: done, failed: error != nil) }
        }
    }

    /// Stops listening. The last words come a moment later, and land in the box.
    func stop() {
        guard speaking != nil else { return }
        speaking = nil
        level = 0
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        request?.endAudio()
        standIn?("stopped")
    }

    /// What macOS heard so far: the box keeps what was in it, with the words after.
    private func said(_ text: String?, done: Bool, failed: Bool) {
        guard let draft = target else { return }
        if let text, !text.isEmpty {
            draft.text = Self.joined(before, text)
        }
        guard done || failed else { return }
        // Nothing more is coming: the box is yours again.
        target = nil
        task = nil
        request = nil
        recognizer = nil
        if speaking != nil {
            // It ended by itself (a long silence, or macOS gave up).
            speaking = nil
            level = 0
            engine?.inputNode.removeTap(onBus: 0)
            engine?.stop()
            engine = nil
        }
    }

    private func heard(_ loud: Double) {
        guard speaking != nil else { return }
        let now = Date()
        guard now.timeIntervalSince(toldLevel) > 0.08 else { return }
        toldLevel = now
        // Falls back gently, so the ring doesn't flicker between words.
        level = max(loud, level * 0.6)
    }

    /// What was in the box, then what was said, with a space between.
    static func joined(_ before: String, _ said: String) -> String {
        guard !before.isEmpty else { return said }
        return before.last?.isWhitespace == true ? before + said : before + " " + said
    }

    /// How loud a buffer is, 0 to 1 (its root mean square, on a curve that
    /// gives quiet speech a visible ring).
    nonisolated static func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) {
            let sample = channel[index]
            sum += sample * sample
        }
        let mean = Double((sum / Float(buffer.frameLength)).squareRoot())
        return min(1, (mean * 12).squareRoot())
    }

    /// "English (US)", as macOS names a dictation language.
    nonisolated static func name(of locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// Where macOS asks about the microphone and listening.
    static func settings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The microphone beside the message box: press to speak, press again to stop.
/// While it listens it's red, with a ring that follows your voice.
struct VoiceButton: View {
    @ObservedObject var composing: MessageDraft
    @ObservedObject private var voice = VoiceInput.shared
    @AppStorage(VoiceInput.languageKey) private var language = ""

    /// The language it listens in, in words: for the tip under the microphone.
    private var named: String {
        language.isEmpty ? VoiceInput.name(of: .current) : VoiceInput.name(of: Locale(identifier: language))
    }

    var body: some View {
        let speaking = voice.isSpeaking(into: composing)
        Button {
            voice.toggle(into: composing)
        } label: {
            Image(systemName: speaking ? "waveform" : "mic")
                .uiFont(12, weight: speaking ? .semibold : .regular)
                .foregroundStyle(speaking ? Color.red : Theme.text2)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(Color.red.opacity(speaking ? 0.16 + 0.24 * voice.level : 0))
                        .scaleEffect(speaking ? 0.8 + 0.35 * voice.level : 1)
                        .animation(.easeOut(duration: 0.12), value: voice.level))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(speaking
              ? "Stop speaking: what you said is in the box, to read over before you send it"
              : "Speak the prompt into the box, in \(named). Right-click for another language.")
    }
}
