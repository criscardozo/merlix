import AppKit

/// `merlix://session/<id>` selects that session, `merlix://project/<id or name>`
/// the project's first session (starting one if it has none); both bring Merlix forward.
enum DeepLink {
    static let scheme = "merlix"

    static func url(for session: Session) -> URL {
        URL(string: "\(scheme)://session/\(session.id.uuidString)")!
    }

    static func copy(_ session: Session) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url(for: session).absoluteString, forType: .string)
    }

    /// False, with a beep, when the link names nothing that exists.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        let workspace = Workspace.shared
        guard url.scheme?.lowercased() == scheme, let kind = url.host()?.lowercased(),
              let target = url.pathComponents.dropFirst().first, !target.isEmpty
        else { return failed() }
        switch kind {
        case "session":
            guard let id = UUID(uuidString: target), workspace.sessions.contains(where: { $0.id == id }) else { return failed() }
            workspace.select(id)
        case "project":
            let id = UUID(uuidString: target)
            guard let project = workspace.projects.first(where: { $0.id == id })
                ?? workspace.orderedProjects.first(where: { $0.name.localizedCaseInsensitiveCompare(target) == .orderedSame })
            else { return failed() }
            workspace.selectProject(project)
        default:
            return failed()
        }
        Activation.bringForward(focusing: workspace.selectedSession?.activeSurface)
        return true
    }

    private static func failed() -> Bool {
        NSSound.beep()
        return false
    }
}
