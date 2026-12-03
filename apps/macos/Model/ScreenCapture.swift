import AppKit
import CoreGraphics
import os

/// Captures a region or a window with macOS's own picker (space switches between
/// them, Esc cancels) and pastes the image's path into a session's terminal,
/// where Claude Code turns it into an attachment.
enum ScreenCapture {
    static let hidesMerlixKey = "captureHidesMerlix"

    static var folder: URL {
        URL.cachesDirectory.appending(path: "Merlix/Captures", directoryHint: .isDirectory)
    }

    private static var running = false
    /// The terminal that was in use when the capture started; it gets the path.
    private static weak var target: TerminalSurfaceView?
    private static let logger = Logger(subsystem: "dev.cardozo.merlix", category: "capture")

    static var hidesMerlix: Bool {
        UserDefaults.merlix.object(forKey: hidesMerlixKey) as? Bool ?? true
    }

    static func capture(into session: Session) {
        guard !running, let surface = session.activeSurface else { return }
        // Without the permission macOS captures only the wallpaper, so ask first.
        guard CGPreflightScreenCaptureAccess() else {
            askForPermission()
            return
        }
        running = true
        target = surface
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            timeZone: .current, calendar: .current))
        let file = folder.appending(path: "capture-\(stamp).png")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hide = hidesMerlix
        if hide { NSApp.hide(nil) }
        // Give the window time to go before the picker draws over the screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + (hide ? 0.25 : 0)) {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-o", "-x", file.path]
            process.terminationHandler = { _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { finish(file, unhide: hide) }
                }
            }
            do {
                try process.run()
            } catch {
                logger.error("screencapture failed to start: \(error.localizedDescription, privacy: .public)")
                finish(file, unhide: hide)
            }
        }
    }

    private static func finish(_ file: URL, unhide: Bool) {
        running = false
        if unhide { NSApp.unhide(nil) }
        bringForward(focusing: target)
        // No file means the picker was cancelled.
        guard FileManager.default.fileExists(atPath: file.path), let target else { return }
        target.paste(paths: [file])
    }

    private static func bringForward(focusing surface: TerminalSurfaceView?) {
        NSApp.activate()
        // Once another app is frontmost, macOS ignores activate() (cooperative
        // activation); opening Merlix through Launch Services still brings it forward.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration, completionHandler: nil)
        if let surface, let window = surface.window {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(surface)
        }
    }

    private static func askForPermission() {
        // Puts Merlix in the list, and asks the first time.
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "Merlix needs Screen Recording permission"
        alert.informativeText = "Turn on Merlix in System Settings › Privacy & Security › Screen & System Audio Recording. macOS may ask to reopen Merlix afterwards."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { openSystemSettings() }
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Claude keeps the image in its transcript, so old captures are not needed.
    static func removeOld() {
        let manager = FileManager.default
        let cutoff = Date.now.addingTimeInterval(-7 * 24 * 3600)
        let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let modified, modified < cutoff { try? manager.removeItem(at: file) }
        }
    }
}
