import AppKit

/// Bringing Merlix forward from outside: the menu bar icon, a capture, the global shortcut.
enum Activation {
    /// The main window, also while it is hidden or minimised.
    static var mainWindow: NSWindow? {
        Workspace.shared.selectedSession?.activeSurface?.window
            ?? NSApp.windows.first { $0.title == "Merlix" && $0.canBecomeMain }
    }

    static func bringForward(focusing surface: TerminalSurfaceView? = nil) {
        NSApp.activate()
        // Once another app is frontmost, macOS ignores activate() (cooperative
        // activation); opening Merlix through Launch Services still brings it forward.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration, completionHandler: nil)
        guard let window = surface?.window ?? mainWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        if let surface { window.makeFirstResponder(surface) }
    }
}
