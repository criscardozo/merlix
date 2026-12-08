import AppKit

/// Trackpad gestures in the main window, each with a switch in Settings › General.
///
/// A two-finger swipe sideways over the sidebar or the header strip hides the
/// sidebar (leftwards) or shows it (rightwards). Over the terminal, sideways
/// scrolling stays the terminal's. Pinching out on a pane zooms it and pinching
/// in shows every pane again; libghostty does nothing with pinches, so the
/// terminal loses nothing. Events are only watched, never swallowed.
enum TrackpadGestures {
    static let swipeKey = "gestureSwipeSidebar"
    static let pinchKey = "gesturePinchZoom"

    static func registerDefaults() {
        UserDefaults.merlix.register(defaults: [swipeKey: true, pinchKey: true])
    }

    private static weak var window: NSWindow?
    private static var monitor: Any?
    private static var swipe = Swipe()
    private static var pinch = Pinch()

    private struct Swipe {
        var tracking = false
        var done = false
        var dx: CGFloat = 0
        var dy: CGFloat = 0
    }

    private struct Pinch {
        weak var surface: TerminalSurfaceView?
        var done = false
        var amount: CGFloat = 0
    }

    /// Watches `window`, the one with the sidebar and the terminal card.
    static func attach(to window: NSWindow) {
        self.window = window
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { event in
            if let window = TrackpadGestures.window, event.window === window {
                TrackpadGestures.handle(event, at: event.locationInWindow, in: window)
            }
            return event
        }
    }

    static func handle(_ event: NSEvent, at point: NSPoint, in window: NSWindow) {
        switch event.type {
        case .scrollWheel: scrolled(event, at: point, in: window)
        case .magnify: magnified(event, at: point, in: window)
        default: break
        }
    }

    // MARK: Swipe

    private static func scrolled(_ event: NSEvent, at point: NSPoint, in window: NSWindow) {
        // Fingers on a trackpad only: a mouse wheel has no phase, and momentum comes after they lift.
        guard event.momentumPhase.isEmpty, !event.phase.isEmpty else { return }
        if event.phase.contains(.began) {
            swipe = Swipe(tracking: UserDefaults.merlix.bool(forKey: swipeKey) && inSwipeArea(point, in: window))
        }
        guard swipe.tracking, !swipe.done, event.phase.contains(.changed) else { return }
        swipe.dx += event.scrollingDeltaX
        swipe.dy += event.scrollingDeltaY
        guard let show = sidebarChange(dx: swipe.dx, dy: swipe.dy, natural: event.isDirectionInvertedFromDevice) else { return }
        swipe.done = true
        let defaults = UserDefaults.merlix
        if (defaults.object(forKey: "sidebarVisible") as? Bool ?? true) != show {
            defaults.set(show, forKey: "sidebarVisible")
        }
    }

    /// True to show the sidebar (fingers moving right), false to hide it; nil
    /// until the fingers have clearly moved sideways rather than up or down.
    static func sidebarChange(dx: CGFloat, dy: CGFloat, natural: Bool) -> Bool? {
        guard abs(dx) > 40, abs(dx) > abs(dy) * 2 else { return nil }
        // With natural scrolling the deltas follow the fingers; without it they are reversed.
        return natural ? dx > 0 : dx < 0
    }

    /// The sidebar and the header strip above the card, where nothing else
    /// scrolls sideways. In the Tabs layout the tabs scroll themselves, so only
    /// the part beside the traffic lights counts; in Sidebar and Tabs, only the sidebar.
    static func inSwipeArea(_ point: NSPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        let defaults = UserDefaults.merlix
        let fromTop = content.bounds.height - point.y
        if defaults.object(forKey: "sidebarVisible") as? Bool ?? true {
            let width = defaults.object(forKey: "sidebarWidth") as? Double ?? 260
            // The card header sits 8 pt down, so its bottom is 8 pt short of the strip's.
            // With tabs in it, it scrolls sideways itself.
            return point.x < width || (fromTop < titleBarHeight - 8 && !SidebarStyle.projectTabs)
        }
        let tabs = defaults.string(forKey: HiddenSidebarStyle.key) == HiddenSidebarStyle.tabs.rawValue
        return fromTop < titleBarHeight && (!tabs || point.x < trafficLightsWidth + 56)
    }

    // MARK: Pinch

    private static func magnified(_ event: NSEvent, at point: NSPoint, in window: NSWindow) {
        if event.phase.contains(.began) {
            pinch = Pinch(surface: UserDefaults.merlix.bool(forKey: pinchKey) ? surface(at: point, in: window) : nil)
        }
        guard let surface = pinch.surface, !pinch.done, event.phase.contains(.changed) else { return }
        pinch.amount += event.magnification
        guard let zoomIn = zoomChange(pinch.amount) else { return }
        pinch.done = true
        zoom(surface, in: zoomIn)
    }

    /// True to zoom (pinching out), false to unzoom; nil until the pinch is clear.
    static func zoomChange(_ amount: CGFloat) -> Bool? {
        amount > 0.12 ? true : amount < -0.12 ? false : nil
    }

    /// Zooms `surface`, focusing it first, or shows every pane again.
    static func zoom(_ surface: TerminalSurfaceView, in zoomIn: Bool) {
        guard let session = Workspace.shared.selectedSession, let host = session.paneHost,
              host.surfaces.contains(surface), zoomIn != host.isZoomed
        else { return }
        if zoomIn {
            guard host.surfaces.count > 1 else { return }
            session.focusedSurface = surface
            surface.window?.makeFirstResponder(surface)
        }
        host.toggleZoom(surface)
    }

    /// The visible pane of the selected session under `point`, in window coordinates.
    static func surface(at point: NSPoint, in window: NSWindow) -> TerminalSurfaceView? {
        Workspace.shared.selectedSession?.paneHost?.surfaces.first { surface in
            surface.window === window && !surface.isHiddenOrHasHiddenAncestor
                && surface.convert(surface.bounds, to: nil).contains(point)
        }
    }
}
