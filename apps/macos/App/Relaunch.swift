import AppKit
import os

/// Restart Merlix When Idle: once no session is working, Merlix quits the normal
/// way (the workspace is saved, unsaved files still ask) and a small helper
/// opens it again, so a newly installed build takes over.
enum Relaunch {
    /// Sessions that were running when Merlix quit to restart: they start again
    /// at launch, so Claude resumes. Read once, then removed.
    static let sessionsKey = "relaunchRunningSessions"

    /// Variables Merlix sets for its own terminals; the rest of its MERLIX_* ones
    /// (a test instance's workspace, for one) carry over to the new process.
    private static let terminalVariables: Set = ["MERLIX_SESSION_ID", "MERLIX_HOOK_TOKEN", "MERLIX_HOOK_PORT"]

    /// What `open` is given. A plain `open` would not pass the environment on.
    static func openArguments(environment: [String: String], bundle: URL, frontmost: Bool) -> [String] {
        // -n: this process may still be on its way out, and another copy with
        // the same identifier must not be activated instead.
        var arguments = ["-n"]
        if !frontmost { arguments.append("-g") }
        for (name, value) in environment.sorted(by: { $0.key < $1.key })
        where name.hasPrefix("MERLIX_") && !terminalVariables.contains(name) {
            arguments += ["--env", "\(name)=\(value)"]
        }
        arguments.append(bundle.path)
        if environment["MERLIX_WORKSPACE"] != nil {
            arguments += ["--args", "-ApplePersistenceIgnoreState", "YES"]
        }
        return arguments
    }

    /// Started just before Merlix exits: waits for this process to be gone, then opens the app again.
    static func startHelper() {
        let arguments = openArguments(
            environment: ProcessInfo.processInfo.environment, bundle: Bundle.main.bundleURL, frontmost: NSApp.isActive)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", #"trap '' HUP; while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; shift; exec /usr/bin/open "$@""#,
            "merlix-relaunch", String(getpid()),
        ] + arguments
        do {
            try process.run()
        } catch {
            logger.error("relaunch helper failed to start: \(error.localizedDescription, privacy: .public)")
        }
    }
}
