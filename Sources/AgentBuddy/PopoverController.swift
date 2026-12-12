import AppKit
import Combine
import SwiftUI

/// The details popover, opened from the menu bar item or from the floating panel.
@MainActor
final class PopoverController {
    private let popover = NSPopover()
    private let model: AppModel
    /// Its page, and how tall it may be.
    let state = PopoverState()
    /// The view the popover points at: the menu bar item or the floating panel.
    private weak var anchor: NSView?
    /// Light or dark as chosen, changed while it's open too.
    private var appearanceWatch: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        let host = NSHostingController(rootView: PopoverView(state: state).environmentObject(model).environmentObject(model.settings).displayStyled())
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        appearanceWatch = model.settings.$appearance.sink { [weak self] mode in
            Task { @MainActor in self?.popover.appearance = mode.appearance }
        }
    }

    var isShown: Bool { popover.isShown }
    /// The popover's own window, while it's shown.
    var window: NSWindow? { popover.contentViewController?.view.window }

    func toggle(from view: NSView) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            show(from: view)
        }
    }

    /// - Parameter activate: Agent Buddy made the active app, so the popover takes the keyboard (not in its self-test).
    func show(from view: NSView, activate: Bool = true) {
        guard !popover.isShown, view.window != nil else { return }
        anchor = view
        model.popoverOpened()
        let (edge, room) = Self.side(for: view)
        state.room = room
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: edge)
        guard activate else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Below what it points at, as tall as fits there; above it when there's
    /// more room above (the floating panel near the foot of the screen). It
    /// stays on that side as its pages change: none is taller than fits there.
    static func side(for view: NSView) -> (edge: NSRectEdge, room: CGFloat) {
        guard let window = view.window, let area = (window.screen ?? NSScreen.main)?.visibleFrame else {
            return (.minY, .infinity)
        }
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        // The arrow, the shadow and a margin from the screen's edge.
        let chrome: CGFloat = 40
        let below = rect.minY - area.minY - chrome
        let above = area.maxY - rect.maxY - chrome
        return below >= 480 || below >= above ? (.minY, max(below, 240)) : (.maxY, max(above, 240))
    }

    func close() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    func isAnchored(to view: NSView?) -> Bool {
        guard let view, let anchor else { return false }
        return anchor === view
    }

    /// Closes the popover when the view it points at is going away.
    func close(ifAnchoredTo view: NSView?) {
        // performClose, not close(): close() leaves a transient popover open here.
        if popover.isShown, let view, anchor === view {
            popover.performClose(nil)
        }
    }
}
