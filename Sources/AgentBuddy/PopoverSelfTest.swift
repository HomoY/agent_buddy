import AgentBuddyCore
import AppKit
import SwiftUI

/// `AgentBuddy --selftest-popover`: opens the panel's popover, filled with the
/// tour's samples, from stand-ins for the floating panel (high on the screen,
/// with less room below, near the foot), goes through its pages and back, and
/// checks it stays where it opened, never moving beside the panel. The stand-ins
/// and the popover are see-through, and the keyboard isn't taken: nothing shows.
@MainActor
enum PopoverSelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
            if !ok {
                failures += 1
            }
        }
        func settle(_ seconds: TimeInterval = 0.8) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        let suite = "io.github.homoy.agentbuddy.selftest-popover"
        guard let defaults = UserDefaults(suiteName: suite), !NSScreen.screens.isEmpty else {
            print("  skip  no screen")
            return 0
        }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = AppModel(settings: settings, notifier: Notifier())
        model.preview(readings: Tour.sampleReadings())
        model.preview(jobs: Tour.sampleJobs())
        model.preview(tokens: Tour.sampleTokens())
        model.preview(archive: Tour.sampleArchive())
        let popover = PopoverController(model: model)

        print("The panel's popover, through its pages and back")
        let size = NSSize(width: 308, height: 47)
        // On each screen: high on the right (as the panel usually is), lower, and near the foot.
        let places: [(String, NSPoint, NSRect)] = NSScreen.screens.enumerated().flatMap { index, screen -> [(String, NSPoint, NSRect)] in
            let area = screen.visibleFrame
            let name = NSScreen.screens.count > 1 ? "screen \(index + 1), " : ""
            return [
                ("\(name)high on the right", NSPoint(x: area.maxX - size.width - 8, y: area.maxY - size.height - 8), area),
                ("\(name)with less room below than the limits need", NSPoint(x: area.midX - size.width / 2, y: area.minY + 520), area),
                ("\(name)near the foot", NSPoint(x: area.minX + 40, y: area.minY + 40), area),
            ]
        }
        for (place, origin, area) in places {
            let stand = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            stand.isReleasedWhenClosed = false
            stand.alphaValue = 0
            stand.ignoresMouseEvents = true
            stand.level = .floating
            stand.orderFrontRegardless()
            guard let anchor = stand.contentView else { continue }
            popover.state.page = .usage
            popover.show(from: anchor, activate: false)
            popover.window?.alphaValue = 0
            settle()
            guard popover.isShown, let opened = popover.window?.frame else {
                check(false, "\(place): it opens")
                stand.close()
                continue
            }
            let panel = stand.frame
            let below = opened.maxY <= panel.minY + 2
            let above = opened.minY >= panel.maxY - 2
            check((below || above) && opened.minX < panel.midX && panel.midX < opened.maxX,
                  "\(place): it opens \(below ? "below" : above ? "above" : "beside") the panel, \(Int(opened.height)) high, with \(popover.state.room.isFinite ? "\(Int(popover.state.room))" : "no end") of room")
            var steady = true
            var trail: [String] = []
            for page in [PopoverView.Page.statistics, .usage, .statistics, .usage] {
                popover.state.page = page
                popover.window?.alphaValue = 0
                settle()
                let frame = popover.window?.frame ?? .zero
                // Its edge by the panel stays put; only its other edge moves, as the page is taller or shorter.
                let edge = below ? abs(frame.maxY - opened.maxY) : abs(frame.minY - opened.minY)
                if !popover.isShown || edge > 1 || abs(frame.minX - opened.minX) > 1 {
                    steady = false
                }
                trail.append("\(page) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.height))")
            }
            check(steady, "\(place): every page opens from the same place: \(trail.joined(separator: "; "))")
            check(popover.window?.frame == opened, "\(place): back on the limits, it's where it opened")
            check(area.insetBy(dx: -1, dy: -1).contains(opened), "\(place): on screen")
            popover.close()
            let closing = Date().addingTimeInterval(3)
            while popover.isShown, Date() < closing {
                settle(0.1)
            }
            settle(0.3)
            stand.close()
        }
        if let index = CommandLine.arguments.firstIndex(of: "--picture"), index + 1 < CommandLine.arguments.count {
            picture(model: model, settings: settings, to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        clickChecks(check)
        print(failures == 0 ? "Popover self-test passed." : "\(failures) popover check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    /// The floating panel's clicks: one opens the details after a moment; two,
    /// Agent Buddy's window, and not the details; a slow second click still does,
    /// closing the details the first opened.
    static func clickChecks(_ check: (Bool, String) -> Void) {
        print("The floating panel's clicks")
        var said: [String] = []
        let sorter = ClickSorter(wait: 0.2)
        sorter.single = { said.append("details") }
        sorter.double = { said.append("window") }
        sorter.undoSingle = { said.append("close details") }
        func settle(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        sorter.click(count: 1)
        check(said.isEmpty, "one click waits a moment for a second")
        settle(0.35)
        check(said == ["details"], "then opens the details: \(said)")
        said = []
        sorter.click(count: 1)
        settle(0.05)
        sorter.click(count: 2)
        settle(0.35)
        check(said == ["window"], "a double click opens Agent Buddy's window, not the details: \(said)")
        said = []
        sorter.click(count: 1)
        settle(0.3)
        sorter.click(count: 2)
        settle(0.1)
        check(said == ["details", "close details", "window"], "a slow double click closes the details and opens the window: \(said)")
    }

    /// The tokens page, as the popover shows it: the arrow back where the app's symbol is.
    static func picture(model: AppModel, settings: AppSettings, to url: URL, state given: PopoverState? = nil) {
        let state = given ?? PopoverState()
        if given == nil {
            state.page = .statistics
        }
        let view = PopoverView(state: state)
            .environmentObject(model)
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
        // And the limits' page, its header's buttons.
        if state.page == .statistics {
            state.page = .usage
            picture(model: model, settings: settings, to: url.deletingPathExtension().appendingPathExtension("usage.png"), state: state)
        }
    }
}
