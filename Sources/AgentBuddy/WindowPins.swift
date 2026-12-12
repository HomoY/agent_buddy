import AgentBuddyCore
import AppKit
import ApplicationServices

/// Agent windows pinned to where their session is open (the window Jump to
/// goes to): above it while it's in front, out of sight while another app (or
/// another of that app's windows) is, back as soon as it's in front again; not
/// above every window, on every Space.
@MainActor
final class WindowPins {
    static let shared = WindowPins()

    private struct Pin {
        weak var window: NSWindow?
        /// Where its session's window is, and the server it's on; nil once the session's window is gone.
        var place: () -> (place: PlaceResult?, host: String?)?
    }

    /// The app in front, and its focused window's title (read only if needed).
    struct Front {
        var bundleID: String?
        /// Agent Buddy itself: an agent window, or the panel.
        var mine: Bool
        var title: () -> String?
    }

    private final class Weak {
        weak var window: NSWindow?
        init(_ window: NSWindow) { self.window = window }
    }

    /// A window out of sight with its tabs: hidden, a tab leaves its group, so
    /// the group's kept here (in order, and the tab that was in front) to be made again.
    private struct Hidden {
        var tabs: [Weak]
        weak var selected: NSWindow?
    }

    private var pins: [ObjectIdentifier: Pin] = [:]
    private var hidden: [Hidden] = []
    private var activations: NSObjectProtocol?
    private var timer: Timer?
    /// Following the apps you move between; a self-test's says which is in front itself.
    private let live: Bool

    init(live: Bool = true) {
        self.live = live
    }

    /// Pinned to its session's window, kept up to date as you move between apps.
    func pin(_ window: NSWindow, for details: SessionDetails) {
        pin(window) { [weak details] in details.map { ($0.place, $0.host) } }
    }

    func pin(_ window: NSWindow, place: @escaping () -> (place: PlaceResult?, host: String?)?) {
        pins[ObjectIdentifier(window)] = Pin(window: window, place: place)
        window.level = .floating
        window.collectionBehavior.remove(.moveToActiveSpace)
        watch()
        update()
    }

    func isPinned(_ window: NSWindow) -> Bool {
        pins[ObjectIdentifier(window)] != nil
    }

    /// Out of sight, waiting for its session's window to come to the front.
    func isHidden(_ window: NSWindow) -> Bool {
        hidden.contains { $0.tabs.contains { $0.window === window } }
    }

    func unpin(_ window: NSWindow) {
        guard pins.removeValue(forKey: ObjectIdentifier(window)) != nil else { return }
        if let index = hidden.firstIndex(where: { $0.tabs.contains { $0.window === window } }) {
            show(hidden.remove(at: index))
        }
        if pins.isEmpty {
            stopWatching()
        }
    }

    /// Back with its tabs if it's out of sight (as its pin's about to change, say).
    func reveal(_ window: NSWindow) {
        if let index = hidden.firstIndex(where: { $0.tabs.contains { $0.window === window } }) {
            show(hidden.remove(at: index))
        }
    }

    private func watch() {
        guard live, activations == nil else { return }
        activations = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        // Another of the same app's windows coming to the front says nothing: looked at every little while.
        let timer = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopWatching() {
        if let activations {
            NSWorkspace.shared.notificationCenter.removeObserver(activations)
        }
        activations = nil
        timer?.invalidate()
        timer = nil
    }

    private func update() {
        guard live else { return }
        let app = NSWorkspace.shared.frontmostApplication
        apply(Front(bundleID: app?.bundleIdentifier, mine: app?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                    title: { app.flatMap { Self.focusedTitle($0.processIdentifier) } }))
    }

    /// Each pinned window shown or hidden for the app in front.
    func apply(_ front: Front) {
        pins = pins.filter { $0.value.window != nil && $0.value.place() != nil }
        hidden = hidden.filter { $0.tabs.contains { $0.window != nil } }
        // Let go of (its session's window gone) while out of sight: back where it was.
        for (index, unit) in hidden.enumerated().reversed()
        where !unit.tabs.contains(where: { $0.window.map { pins[ObjectIdentifier($0)] != nil } == true }) {
            hidden.remove(at: index)
            show(unit)
        }
        if pins.isEmpty {
            hidden.forEach(show)
            hidden = []
            stopWatching()
            return
        }
        // One opened again from the panel (or a tab of it): its tabs come back with it.
        for (index, unit) in hidden.enumerated().reversed() where unit.tabs.contains(where: { $0.window?.isVisible == true }) {
            hidden.remove(at: index)
            show(unit)
        }
        let mine = front.mine
        // The front app's focused window's title, read once for all pins.
        var title: String?? = nil
        func shown(_ window: NSWindow) -> Bool {
            guard !mine, let (place, host) = pins[ObjectIdentifier(window)]?.place() else { return true }
            guard case .found(let place)? = place else {
                // Its window isn't open anywhere: kept above the others on its Space.
                return true
            }
            guard front.bundleID == place.bundleID else { return false }
            if title == nil {
                title = .some(front.title())
            }
            return Self.matches(title ?? nil, name: Self.windowName(of: place), host: host)
        }
        // Each window, or each group of tabs, once: the tab in front stands for them all.
        var faces: [ObjectIdentifier: NSWindow] = [:]
        for pin in pins.values {
            guard let window = pin.window, window.isVisible else { continue }
            let face = window.tabGroup?.selectedWindow ?? window
            faces[ObjectIdentifier(face)] = face
        }
        for face in faces.values where !mine && !face.isKeyWindow && !shown(face) {
            let tabs = face.tabbedWindows ?? [face]
            hidden.append(Hidden(tabs: tabs.map(Weak.init), selected: face))
            for tab in tabs {
                tab.orderOut(nil)
            }
        }
        for (index, unit) in hidden.enumerated().reversed() where !mine {
            if let face = unit.selected ?? unit.tabs.lazy.compactMap(\.window).first, shown(face) {
                hidden.remove(at: index)
                show(unit)
            }
        }
        // Following its window to any Space (or beside a full-screen app) while
        // it's open somewhere; else staying on its own Space.
        for pin in pins.values {
            guard let window = pin.window, let (place, _) = pin.place() else { continue }
            let open: Bool
            if case .found? = place {
                open = true
            } else {
                open = false
            }
            if window.collectionBehavior.contains(.canJoinAllSpaces) != open {
                if open {
                    window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
                } else {
                    window.collectionBehavior.subtract([.canJoinAllSpaces, .fullScreenAuxiliary])
                }
            }
        }
    }

    /// Back, with its tabs as they were.
    private func show(_ unit: Hidden) {
        let tabs = unit.tabs.compactMap(\.window)
        guard let first = tabs.first else { return }
        first.orderFront(nil)
        for (previous, tab) in zip(tabs, tabs.dropFirst()) where tab.tabGroup !== first.tabGroup || tab.tabGroup == nil {
            previous.addTabbedWindow(tab, ordered: .above)
        }
        if let selected = unit.selected, tabs.count > 1 {
            first.tabGroup?.selectedWindow = selected
        }
        (unit.selected ?? first).orderFront(nil)
    }

    /// The name the window's title shows for the folder its session's in: VS
    /// Code's "head_show", or its workspace's; Zed's project. Nil where titles
    /// don't say (a terminal, an app): there the app will do.
    static func windowName(of place: SessionPlace) -> String? {
        let url: URL?
        switch place.move {
        case .editorWindow(_, let folderURI, _):
            url = URL(string: folderURI)
        case .zed(let root):
            url = root
        case .link, .terminalTab, .activate:
            url = nil
        }
        guard var name = url?.lastPathComponent, !name.isEmpty, name != "/" else { return nil }
        if name.hasSuffix(".code-workspace") {
            name = String(name.dropLast(".code-workspace".count))
        }
        return name
    }

    /// Whether the window in front is the session's: its title names the
    /// folder, and VS Code's says the same server (or none, for one on this Mac).
    /// Without a title to go by (no Accessibility), the app will do.
    static func matches(_ title: String?, name: String?, host: String?) -> Bool {
        guard let title, let name else { return true }
        guard title.range(of: name, options: .caseInsensitive) != nil else { return false }
        let server = SelectionWatcher.host(inTitle: title)
        switch (server, host) {
        case let (server?, host?):
            return SSHHosts.same(server, host)
        case (.some, nil):
            return false
        default:
            return true
        }
    }

    private static func focusedTitle(_ pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(unsafeBitCast(value, to: AXUIElement.self), kAXTitleAttribute as CFString, &title)
        return (title as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}
