import AppKit

/// The quit confirmation while sessions are running: it quits by itself after a
/// few seconds unless Cancel is pressed.
final class QuitCountdown: NSObject {
    private let alert = NSAlert()
    private var remaining = 5

    /// True to quit.
    func run() -> Bool {
        alert.messageText = "Quit Merlix?"
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        updateText()
        // A selector timer, since a closure could not capture the alert under Swift 6.
        // The modal panel run loop mode keeps it firing while the alert is up.
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func tick() {
        remaining -= 1
        if remaining <= 0 {
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        } else {
            updateText()
        }
    }

    private func updateText() {
        let unit = remaining == 1 ? "second" : "seconds"
        alert.informativeText = "Sessions are still running and will be terminated. Merlix quits in \(remaining) \(unit)."
    }
}
