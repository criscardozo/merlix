import AppKit

/// `merlix://session/<id>` and `merlix://project/<id>` (the project's first
/// session). Any page or app can open these, so a link only ever takes you to a
/// session: one that is running is selected at once, one that is not asks first,
/// since starting it runs its command; nothing is ever created. Names are not
/// accepted, so links cannot be guessed, and anything else is ignored quietly.
enum DeepLink {
    static let scheme = "merlix"

    static func url(for session: Session) -> URL {
        URL(string: "\(scheme)://session/\(session.id.uuidString)")!
    }

    static func copy(_ session: Session) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url(for: session).absoluteString, forType: .string)
    }

    /// Asks before a link starts a session that is not running.
    static var confirmStart: (Session, Project) -> Bool = { session, project in
        let alert = NSAlert()
        alert.messageText = "Open “\(Workspace.shared.sessions(in: project).first === session ? project.name : session.displayName)”?"
        let command = session.command.isEmpty ? "a shell" : session.command
        alert.informativeText = "A link asks to open this session, which is not running. Opening it starts \(command) in \(project.displayPath)."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The session the link names, or nil when it is malformed or names nothing.
    static func target(of url: URL) -> Session? {
        let workspace = Workspace.shared
        guard url.scheme?.lowercased() == scheme, let kind = url.host()?.lowercased(),
              url.pathComponents.count == 2, let id = UUID(uuidString: url.pathComponents[1])
        else { return nil }
        switch kind {
        case "session":
            return workspace.sessions.first { $0.id == id }
        case "project":
            return workspace.projects.first { $0.id == id }.flatMap { workspace.sessions(in: $0).first }
        default:
            return nil
        }
    }

    /// True when the link took Merlix to its session.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        let workspace = Workspace.shared
        guard let session = target(of: url), let project = workspace.project(for: session) else { return false }
        // Forward first, so a question about starting the session shows over Merlix.
        Activation.bringForward()
        if session.paneHost == nil {
            guard confirmStart(session, project) else { return false }
        }
        workspace.select(session.id)
        return true
    }
}
