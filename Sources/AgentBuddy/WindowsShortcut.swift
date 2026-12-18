import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The keys offered for bringing the agent windows to the pointer (Settings › General).
enum WindowsShortcut: String, CaseIterable, Identifiable {
    case controlOptionA
    case controlOptionW
    case optionCommandA
    case controlOptionSpace
    case off

    var id: String { rawValue }

    /// As macOS writes it.
    var name: String {
        switch self {
        case .controlOptionA: return "\u{2303}\u{2325}A"
        case .controlOptionW: return "\u{2303}\u{2325}W"
        case .optionCommandA: return "\u{2325}\u{2318}A"
        case .controlOptionSpace: return "\u{2303}\u{2325}Space"
        case .off: return "Off"
        }
    }

    /// The key (a virtual key code) and the modifiers, as Carbon takes them.
    var key: (code: UInt32, modifiers: UInt32)? {
        let command = UInt32(cmdKey), option = UInt32(optionKey), control = UInt32(controlKey)
        switch self {
        case .controlOptionA: return (UInt32(kVK_ANSI_A), control | option)
        case .controlOptionW: return (UInt32(kVK_ANSI_W), control | option)
        case .optionCommandA: return (UInt32(kVK_ANSI_A), option | command)
        case .controlOptionSpace: return (UInt32(kVK_Space), control | option)
        case .off: return nil
        }
    }
}

/// The keys that bring the agent windows from any app (Carbon's hot keys: no
/// permission needed). One at a time; registering again replaces it.
@MainActor
final class WindowsHotKey: ObservableObject {
    static let shared = WindowsHotKey()
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var pressed: (() -> Void)?
    /// Whether macOS refused the keys (another app has them).
    @Published private(set) var taken = false

    func register(_ shortcut: WindowsShortcut) {
        if let registered {
            UnregisterEventHotKey(registered)
            self.registered = nil
        }
        guard let key = shortcut.key else {
            taken = false
            return
        }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x4142_574E), id: 1) // "ABWN"
        var made: EventHotKeyRef?
        let status = RegisterEventHotKey(key.code, key.modifiers, id, GetApplicationEventTarget(), 0, &made)
        registered = made
        taken = status != noErr
        if taken {
            Diagnostics.log("shortcut \(shortcut.name): taken by another app (\(status))")
        }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { WindowsHotKey.shared.pressed?() }
            }
            return noErr
        }, 1, &kind, nil, &handler)
    }
}

/// Settings › General › Agent windows: the keys that bring them to the pointer.
struct WindowsShortcutRow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotKey: WindowsHotKey

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsRow("Bring them to the pointer's screen") {
                Picker("Bring them to the pointer's screen", selection: $settings.windowsShortcut) {
                    ForEach(WindowsShortcut.allCases) { shortcut in
                        Text(shortcut.name).tag(shortcut)
                    }
                }
            }
            .help("From any app: every open agent window comes to the screen the pointer is on, against its right edge, the one you used last in front. Press it again while they're there to put them away.")
            if hotKey.taken && settings.windowsShortcut != .off {
                Text("Another app has these keys: choose others.")
                    .uiFont(10.5)
                    .foregroundStyle(.orange)
            }
        }
    }
}
