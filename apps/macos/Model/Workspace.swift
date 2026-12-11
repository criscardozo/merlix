import AppKit
import Observation

/// Projects, their sessions, the selection, and the rules that turn terminal
/// events into session status. Persists to Application Support/Merlix.
@Observable
final class Workspace {
    static let shared = Workspace()

    private(set) var projects: [Project] = []
    private(set) var groups: [ProjectGroup] = []
    /// The project sheet: a new project being imported, or one being edited.
    var projectDraft: ProjectDraft?
    private(set) var sessions: [Session] = []
    private(set) var selectedSessionID: UUID?
    var paletteVisible = false
    /// ⇧⌘P commands and sessions; ⌘P only the sessions, to jump to one; ⌃⌘I the project's files, to insert one's path.
    private(set) var paletteMode = PaletteMode.commands

    enum PaletteMode { case commands, sessions, paths }

    /// Opens the palette, or closes it when it is already open in that mode.
    func togglePalette(_ mode: PaletteMode = .commands) {
        if paletteVisible, paletteMode == mode {
            closePalette()
        } else {
            if !paletteVisible { paletteReturn = Activation.mainWindow?.firstResponder as? NSView }
            paletteMode = mode
            paletteVisible = true
        }
    }

    /// What had the keyboard before the palette opened: a terminal, or a file's editor.
    @ObservationIgnored private weak var paletteReturn: NSView?

    static let recentPathsKey = "recentInsertedPaths"

    /// Types a file's shell-escaped path at the cursor of the active pane, as a
    /// drop would: relative to that pane's folder when the file is inside it,
    /// absolute otherwise.
    func insertPath(_ path: String) {
        guard let session = selectedSession, let surface = session.activeSurface else { return NSSound.beep() }
        let folder = surface.pwd ?? project(for: session)?.path
        surface.paste(paths: [URL(filePath: path)], relativeTo: folder)
        var recent = UserDefaults.merlix.stringArray(forKey: Self.recentPathsKey) ?? []
        recent.removeAll { $0 == path }
        recent.insert(path, at: 0)
        UserDefaults.merlix.set(Array(recent.prefix(30)), forKey: Self.recentPathsKey)
    }

    /// Hides the palette and gives the keyboard back to what had it, or to the
    /// terminal when that went out of sight (the palette picked another session).
    func closePalette() {
        paletteVisible = false
        let back = paletteReturn
        paletteReturn = nil
        DispatchQueue.main.async { [weak self] in
            let view = back.flatMap { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor ? $0 : nil }
                ?? self?.selectedSession?.activeSurface
            if let view { view.window?.makeFirstResponder(view) }
        }
    }
    /// In-app notifications, newest last.
    private(set) var banners: [Banner] = []

    struct Banner: Identifiable {
        let id = UUID()
        let sessionID: UUID
        let status: SessionStatus
        let title: String
        let subtitle: String
        let body: String
    }

    func showBanner(_ banner: Banner) {
        banners.removeAll { $0.sessionID == banner.sessionID }
        banners.append(banner)
        if banners.count > 3 { banners.removeFirst() }
        Task {
            try? await Task.sleep(for: .seconds(8))
            dismissBanner(banner.id)
        }
    }

    func dismissBanner(_ id: UUID) {
        banners.removeAll { $0.id == id }
    }

    /// Restart Merlix When Idle is armed: Merlix restarts once no session is busy.
    private(set) var relaunchArmed = false
    /// Quitting to restart: no countdown, and the helper starts on the way out.
    @ObservationIgnored private(set) var relaunching = false

    /// Arms Restart Merlix When Idle, or cancels it. With nothing busy it restarts at once.
    func toggleRelaunchWhenIdle() {
        relaunchArmed.toggle()
        relaunchIfIdle()
    }

    private func relaunchIfIdle() {
        // A session waiting on a question or with subagents still running would lose them too.
        let busy = sessions.contains { $0.status == .working || $0.status == .needsYou || !$0.agents.isEmpty }
        guard relaunchArmed, !relaunching, !busy else { return }
        relaunching = true
        // After the menu or palette that armed it has closed.
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    /// The quit was cancelled (unsaved files): stay, and stop waiting.
    func relaunchCancelled() {
        relaunching = false
        relaunchArmed = false
    }

    /// On the way out: remember which sessions ran, so they start again, and start the helper.
    func prepareRelaunch() {
        let running = sessions.filter { $0.paneHost != nil }.map(\.id.uuidString)
        UserDefaults.merlix.set(running, forKey: Relaunch.sessionsKey)
        Relaunch.startHelper()
    }

    /// Asks the window for a new group's name; moves `project` into it when set.
    var newGroupPrompt: NewGroupPrompt?
    /// Asks the window for a new name for a session or group.
    var namePrompt: NamePrompt?
    /// Bumped to ask the window to open Settings, which only SwiftUI can do.
    var settingsRequest = 0

    private init() {
        GhosttyRuntime.shared.eventHandler = { [weak self] event, view in
            self?.handle(event, from: view)
        }
        ClaudeHooks.shared.onEvent = { [weak self] event in
            self?.handle(event)
        }
        GhosttyRuntime.shared.undoHandler = { [weak self] in
            self?.reopenClosed() ?? false
        }
        // Settings › Alerts decides which states the Dock badge counts, and
        // Settings › General how the active pane stands out.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateBadge()
                for session in self?.sessions ?? [] { session.paneHost?.refreshHighlight() }
            }
        }
    }

    var selectedSession: Session? {
        sessions.first { $0.id == selectedSessionID }
    }

    func sessions(in project: Project) -> [Session] {
        sessions.filter { $0.projectID == project.id }
    }

    func project(for session: Session) -> Project? {
        projects.first { $0.id == session.projectID }
    }

    /// The project's name; its later sessions add their own ("notes · tests").
    func title(of session: Session) -> String {
        guard let project = project(for: session) else { return session.displayName }
        return sessions(in: project).first?.id == session.id ? project.name : "\(project.name) · \(session.displayName)"
    }

    func projects(in group: ProjectGroup?) -> [Project] {
        projects.filter { $0.groupID == group?.id }
    }

    /// Sidebar order: projects outside any group first, then each group's.
    var orderedProjects: [Project] {
        projects(in: nil) + groups.flatMap { projects(in: $0) }
    }

    /// Sessions in sidebar order, which is what ⌘1–9 counts through.
    var orderedSessions: [Session] {
        orderedProjects.flatMap { sessions(in: $0) }
    }

    // MARK: Projects as tabs

    // In the Sidebar and Tabs layout a folder is one sidebar row, whatever
    // entries for it the other layouts show: one entry stands for the folder,
    // and the tabs are every session of every entry for it.

    /// The entry that stands for `project`'s folder: the first in sidebar order
    /// not named like an extra one ("notes 2"), else the first.
    func folderProject(_ project: Project) -> Project {
        let entries = orderedProjects.filter { $0.path == project.path }
        return entries.first { $0.name.firstMatch(of: /\s\d+$/) == nil } ?? entries.first ?? project
    }

    /// Another entry for a folder listed higher up; the sidebar leaves it out in the Sidebar and Tabs layout.
    func isFolded(_ project: Project) -> Bool {
        folderProject(project).id != project.id
    }

    /// One project per folder, in sidebar order; ⌥⌘1–9 counts through these.
    var folderProjects: [Project] {
        orderedProjects.filter { !isFolded($0) }
    }

    /// Every session in a folder, in sidebar order.
    func folderSessions(_ path: String) -> [Session] {
        let entries = Set(projects.filter { $0.path == path }.map(\.id))
        return orderedSessions.filter { entries.contains($0.projectID) }
    }

    /// The tabs of the Sidebar and Tabs layout: the selected session's folder.
    var tabSessions: [Session] {
        guard let path = selectedSession.flatMap({ project(for: $0) })?.path else { return [] }
        return folderSessions(path)
    }

    /// The session in a folder that most wants you, for its sidebar row.
    func mostUrgent(_ path: String) -> Session? {
        folderSessions(path).enumerated().min { a, b in
            if a.element.activityRank != b.element.activityRank { return a.element.activityRank < b.element.activityRank }
            if a.element.lastActivity != b.element.lastActivity { return a.element.lastActivity > b.element.lastActivity }
            return a.offset < b.offset
        }?.element
    }

    /// The tab each folder showed last, so going back to a project returns to it.
    @ObservationIgnored private var lastTab: [String: UUID] = [:]

    /// A folder's row was clicked: its last tab, else its first, else a new session.
    func selectFolder(_ project: Project) {
        let tabs = folderSessions(project.path)
        if let last = lastTab[project.path], tabs.contains(where: { $0.id == last }) {
            select(last)
        } else if let first = tabs.first {
            select(first.id)
        } else {
            newSession(in: folderProject(project).id)
        }
    }

    /// ⌥⌘1–9 in the Sidebar and Tabs layout.
    func selectFolder(at position: Int) {
        let folders = folderProjects
        guard folders.indices.contains(position - 1) else { return NSSound.beep() }
        selectFolder(folders[position - 1])
    }

    /// Sessions by what most wants you, most recent first within each kind.
    var sessionsByActivity: [Session] {
        orderedSessions.enumerated().sorted { a, b in
            if a.element.activityRank != b.element.activityRank { return a.element.activityRank < b.element.activityRank }
            if a.element.lastActivity != b.element.lastActivity { return a.element.lastActivity > b.element.lastActivity }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// What the Dock badge shows: sessions in the states Settings › Alerts picks,
    /// finished or failed ones only until they are seen. Muted sessions do not count.
    var badgeCount: Int {
        sessions.filter { session in
            guard !session.muted, let state = AlertState(session.status), state.badges else { return false }
            return session.status == .needsYou || session.unread
        }.count
    }

    // MARK: Projects

    /// Picks a folder, then opens the project sheet to name it and choose its group and icon.
    /// From a group's menu, the project starts in that group.
    func addProjectWithPanel(into group: ProjectGroup? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.message = "Choose the project’s folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        if let existing = projects.first(where: { $0.path == path }) {
            selectProject(existing)
            return
        }
        projectDraft = ProjectDraft(
            project: Project(id: UUID(), name: ProjectDraft.name(for: url), path: path, groupID: group?.id ?? selectedProjectGroupID),
            isNew: true)
    }

    /// Menus can hold an older copy of the project; always edit the current one.
    func editProject(_ project: Project) {
        guard let current = projects.first(where: { $0.id == project.id }) else { return }
        projectDraft = ProjectDraft(project: current, isNew: false)
    }

    /// Saves the sheet: adds a new project and starts its session, or updates an existing one.
    func commit(_ draft: ProjectDraft) {
        var project = draft.project
        if let image = draft.pickedImage {
            project.iconFile = ProjectIcons.store(image, for: project.id)
        }
        if draft.isNew {
            projects.append(project)
            newSession(in: project.id, command: draft.startsShell ? "" : "claude", resuming: draft.resume)
        } else if let index = projects.firstIndex(where: { $0.id == project.id }) {
            if project.groupID == draft.originalGroupID { project.groupID = projects[index].groupID }
            if project.path != projects[index].path {
                // Claude files conversations under the folder they started in, so
                // resuming one in the new folder only finds "No conversation found".
                for session in sessions where session.projectID == project.id {
                    session.claudeSessionID = nil
                    session.transcriptPath = nil
                    session.claudeDirectory = nil
                    session.context = nil
                    // A claude still running in the old folder is followed again from its next hook.
                    session.sessionStartSeen = false
                }
            }
            projects[index] = project
        }
        ProjectIcons.shared.forget(project.id)
        projectDraft = nil
        save()
    }

    /// Every new session gets its own sidebar item: an entry for the same
    /// folder ("notes 2"), so it can be dragged into any group. Beside a
    /// project it lands right after it, in its group; otherwise it starts
    /// outside any group, for the selected project's folder.
    func addSessionItem(command: String = "claude", beside project: Project? = nil) {
        guard let source = project ?? selectedSession.flatMap({ self.project(for: $0) }) ?? orderedProjects.first else {
            addProjectWithPanel()
            return
        }
        // As tabs, a new session joins its project instead of becoming an item.
        if SidebarStyle.projectTabs {
            newSession(in: folderProject(source).id, command: command)
            return
        }
        let item = copy(of: source, in: project?.groupID)
        if let project, let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects.insert(item, at: index + 1)
        } else {
            projects.append(item)
        }
        newSession(in: item.id, command: command)
    }

    /// Another entry for a project's folder, named "<name> 2", "<name> 3"…
    private func copy(of project: Project, in group: UUID?) -> Project {
        let base = project.name.replacing(/\s\d+$/, with: "")
        var number = 2
        while projects.contains(where: { $0.name == "\(base) \(number)" }) { number += 1 }
        return Project(
            id: UUID(), name: "\(base) \(number)", path: project.path, groupID: group, iconFile: project.iconFile,
            showsInMenuBar: project.showsInMenuBar)
    }

    /// Gives a session that shares a project its own sidebar item, in `group`
    /// before `anchor` (last when nil). Its terminal keeps running.
    func promote(_ sessionID: UUID, to group: UUID?, before anchor: UUID?) {
        guard let session = sessions.first(where: { $0.id == sessionID }),
              let source = project(for: session) else { return }
        let item = copy(of: source, in: group)
        projects.append(item)
        session.projectID = item.id
        moveProject(item.id, to: group, before: anchor)
    }

    /// Tabs follow sidebar order: within a project they reorder its sessions,
    /// across projects they move the dragged one's project.
    func moveTab(_ id: UUID, nextTo targetID: UUID, before: Bool) {
        guard id != targetID,
              let dragged = sessions.first(where: { $0.id == id }),
              let target = sessions.first(where: { $0.id == targetID }),
              let targetProject = project(for: target) else { return }
        if dragged.projectID == target.projectID {
            sessions.removeAll { $0.id == id }
            let index = sessions.firstIndex { $0.id == targetID } ?? sessions.endIndex
            sessions.insert(dragged, at: before ? index : min(index + 1, sessions.endIndex))
            save()
            return
        }
        let siblings = projects.filter { $0.groupID == targetProject.groupID && $0.id != dragged.projectID }
        let anchor: UUID?
        if before {
            anchor = targetProject.id
        } else {
            let index = siblings.firstIndex { $0.id == targetProject.id }.map { $0 + 1 }
            anchor = index.flatMap { siblings.indices.contains($0) ? siblings[$0].id : nil }
        }
        moveProject(dragged.projectID, to: targetProject.groupID, before: anchor)
    }

    /// Opens the project's first session, starting one if it has none.
    func selectProject(_ project: Project) {
        if let session = sessions(in: project).first {
            select(session.id)
        } else {
            newSession(in: project.id)
        }
    }

    private var selectedProjectGroupID: UUID? {
        selectedSession.flatMap { project(for: $0) }?.groupID
    }

    // MARK: Groups

    func promptForNewGroup(moving project: Project? = nil) {
        newGroupPrompt = NewGroupPrompt(projectID: project?.id)
    }

    @discardableResult
    func addGroup(named name: String) -> ProjectGroup {
        let group = ProjectGroup(id: UUID(), name: name)
        groups.append(group)
        save()
        return group
    }

    func toggleCollapsed(_ group: ProjectGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        groups[index].collapsed = !groups[index].isCollapsed
        save()
    }

    func renameGroup(_ group: ProjectGroup, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        groups[index].name = name
        save()
    }

    /// Its projects stay, outside any group.
    func deleteGroup(_ group: ProjectGroup) {
        for index in projects.indices where projects[index].groupID == group.id {
            projects[index].groupID = nil
        }
        groups.removeAll { $0.id == group.id }
        save()
    }

    /// Puts a project in `group`, before `target`, or last in the group when `target` is nil.
    func moveProject(_ id: UUID, to group: UUID?, before target: UUID?) {
        guard id != target, let from = projects.firstIndex(where: { $0.id == id }) else { return }
        var project = projects.remove(at: from)
        project.groupID = group
        if let target, let index = projects.firstIndex(where: { $0.id == target }) {
            projects.insert(project, at: index)
        } else if let last = projects.lastIndex(where: { $0.groupID == group }) {
            projects.insert(project, at: last + 1)
        } else {
            projects.append(project)
        }
        save()
    }

    /// Puts a group before `target`, or last when `target` is nil.
    func moveGroup(_ id: UUID, before target: UUID?) {
        guard id != target, let from = groups.firstIndex(where: { $0.id == id }) else { return }
        let group = groups.remove(at: from)
        if let target, let index = groups.firstIndex(where: { $0.id == target }) {
            groups.insert(group, at: index)
        } else {
            groups.append(group)
        }
        save()
    }

    func move(_ project: Project, to group: ProjectGroup?) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index].groupID = group?.id
        save()
    }

    /// Removing a project closes its sessions for good, so ask while any of them runs.
    func requestRemoveProject(_ project: Project) {
        let running = sessions(in: project).filter { $0.paneHost != nil }
        if !running.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Remove “\(project.name)”?"
            alert.informativeText = running.count == 1
                ? "Its running session will be closed. This can’t be undone."
                : "Its \(running.count) running sessions will be closed. This can’t be undone."
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        removeProject(project)
    }

    func removeProject(_ project: Project) {
        for session in sessions(in: project) { close(session, undoable: false) }
        projects.removeAll { $0.id == project.id }
        save()
    }

    // MARK: Sessions

    @discardableResult
    func newSession(
        in projectID: UUID? = nil, command: String = "claude", resuming conversation: ClaudeConversation? = nil
    ) -> Session? {
        let target = projectID
            ?? selectedSession?.projectID
            ?? projects.first?.id
        guard let target else {
            addProjectWithPanel()
            return nil
        }
        let session = Session(
            projectID: target, name: "", command: command,
            claudeSessionID: conversation?.id, transcriptPath: conversation?.transcriptPath)
        sessions.append(session)
        select(session.id)
        save()
        return session
    }

    func select(_ id: UUID?) {
        // A notification or link can name a session closed since.
        guard id == nil || sessions.contains(where: { $0.id == id }) else { return }
        selectedSessionID = id
        if let session = selectedSession {
            if let path = project(for: session)?.path { lastTab[path] = session.id }
            start(session)
            session.unread = false
            visit(session.id, session.activeSurface)
            banners.removeAll { $0.sessionID == session.id }
        }
        updateBadge()
        save()
    }

    /// ⌘1–9 and previous/next: through the sidebar's sessions, or the selected project's tabs in the Sidebar and Tabs layout.
    func selectSession(at position: Int) {
        let tabs = SidebarStyle.projectTabs ? tabSessions : []
        let ordered = tabs.isEmpty ? orderedSessions : tabs
        guard !ordered.isEmpty else { return }
        let current = ordered.firstIndex { $0.id == selectedSessionID } ?? 0
        let index: Int
        switch position {
        case -1: index = (current - 1 + ordered.count) % ordered.count
        case -2: index = (current + 1) % ordered.count
        case -3: index = ordered.count - 1
        default: index = min(max(position, 1), ordered.count) - 1
        }
        select(ordered[index].id)
    }

    /// The next session that needs you, counting on from the selected one in
    /// sidebar order; failing that, one that stopped on an error or finished unseen.
    func selectNextNeedingAttention() {
        let ordered = orderedSessions
        let start = ordered.firstIndex { $0.id == selectedSessionID }.map { $0 + 1 } ?? 0
        let candidates = (ordered[start...] + ordered[..<start]).filter { $0.id != selectedSessionID && !$0.muted }
        guard let next = candidates.first(where: { $0.status == .needsYou })
            ?? candidates.first(where: { $0.status == .error && $0.unread })
            ?? candidates.first(where: { $0.status == .done && $0.unread })
        else { return NSSound.beep() }
        select(next.id)
    }

    func toggleMuted(_ session: Session) {
        session.muted.toggle()
        if session.muted { Notifier.shared.remove(sessionID: session.id) }
        updateBadge()
        save()
    }

    /// Keeps a session bold in the sidebar until it is selected again.
    func toggleUnread(_ session: Session) {
        session.unread.toggle()
        updateBadge()
    }

    func rename(_ session: Session, to name: String) {
        session.name = name.trimmingCharacters(in: .whitespaces)
        save()
    }

    /// The window's naming sheet, for every layout: from the menus, the palette and
    /// Ghostty's prompt_surface_title and prompt_tab_title.
    func promptRename(_ session: Session) {
        guard sessions.contains(where: { $0.id == session.id }) else { return }
        namePrompt = NamePrompt(
            title: "Rename Session", initial: session.name.isEmpty ? session.displayName : session.name,
            allowsEmpty: true, note: "Leave it empty to name the session after its terminal’s title."
        ) { [weak self, weak session] name in
            if let session { self?.rename(session, to: name) }
        }
    }

    func promptRename(_ group: ProjectGroup) {
        namePrompt = NamePrompt(title: "Rename Group", initial: group.name) { [weak self] name in
            self?.renameGroup(group, to: name)
        }
    }

    func close(_ session: Session, undoable: Bool = true) {
        if undoable, let index = sessions.firstIndex(where: { $0.id == session.id }) {
            remember(.session(record(of: session), index: index))
        }
        for surface in session.allSurfaces { surface.destroy() }
        session.paneHost?.removeFromSuperview()
        session.paneHost = nil
        session.surfaceView = nil
        // As tabs, the next tab of the same project takes its place while there is one.
        let path = SidebarStyle.projectTabs ? project(for: session)?.path : nil
        let ordered = path.map(folderSessions) ?? orderedSessions
        let position = ordered.firstIndex { $0.id == session.id }
        sessions.removeAll { $0.id == session.id }
        banners.removeAll { $0.sessionID == session.id }
        Notifier.shared.remove(sessionID: session.id)
        if selectedSessionID == session.id {
            let siblings = path.map(folderSessions) ?? []
            let remaining = siblings.isEmpty ? orderedSessions : siblings
            let next = position.flatMap { remaining.indices.contains($0) ? remaining[$0] : remaining.last }
            select(next?.id)
        }
        updateBadge()
        save()
        relaunchIfIdle()
    }

    func requestClose(_ session: Session) {
        if session.needsConfirmClose {
            let alert = NSAlert()
            alert.messageText = "Close “\(session.displayName)”?"
            alert.informativeText = "A process is still running in this session and will be terminated."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        close(session)
    }

    func closeSelectedSession() {
        // A file tab covers the terminal; ⌘W closes what is on show.
        let files = ProjectFiles.shared
        if let root = selectedSession.flatMap({ project(for: $0) })?.path, let file = files.activeFile(in: root) {
            if file.isDirty {
                let alert = NSAlert()
                alert.messageText = "Save changes to “\(file.url.lastPathComponent)”?"
                alert.addButton(withTitle: "Save")
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Don’t Save")
                switch alert.runModal() {
                case .alertFirstButtonReturn: guard file.saveOrAlert() else { return }
                case .alertSecondButtonReturn: return
                default: break
                }
            }
            files.closeTab(file, in: root)
            return
        }
        if let session = selectedSession {
            guard let surface = session.activeSurface else { return close(session) }
            requestClose(surface, in: session, processAlive: surface.needsConfirmClose)
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    /// Starts every running session again, after a Claude Code update for
    /// instance. Claude comes back in the same conversation; splits come back as new shells.
    func restartRunningSessions() {
        let running = orderedSessions.filter { $0.paneHost != nil }
        guard !running.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = running.count == 1 ? "Restart the running session?" : "Restart \(running.count) running sessions?"
        alert.informativeText = "Claude Code picks up its conversation again. Anything else running in them is stopped; their splits come back as new shells."
        alert.addButton(withTitle: "Restart")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for session in running { restart(session) }
        select(selectedSessionID)
    }

    func requestRestart(_ session: Session) {
        if session.needsConfirmClose {
            let alert = NSAlert()
            alert.messageText = "Restart “\(session.displayName)”?"
            alert.informativeText = "Claude Code picks up its conversation again. Anything else running in it is stopped; its splits come back as new shells."
            alert.addButton(withTitle: "Restart")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        restart(session)
        select(selectedSessionID)
    }

    private func restart(_ session: Session) {
        session.savedPanes = session.paneHost?.layout(main: session.surfaceView, focused: session.focusedSurface)
        for surface in session.allSurfaces { surface.destroy() }
        session.paneHost?.removeFromSuperview()
        session.paneHost = nil
        session.surfaceView = nil
        session.focusedSurface = nil
        session.search = nil
        session.title = nil
        session.hooksActive = false
        session.agents = []
        session.sessionStartSeen = false
        session.handClaudeRunning = false
        session.isRunning = false
        set(session, to: .idle)
        session.unread = false
        start(session)
        session.generation += 1
    }

    /// Creates the terminal the first time a session is shown. Restored sessions
    /// stay dormant until then, unless set to start when Merlix opens.
    func start(_ session: Session) {
        guard session.surfaceView == nil, let project = project(for: session) else { return }
        // Pick Claude's conversation id now rather than learning it from the
        // first hook: a session closed before its first prompt still resumes.
        if session.isClaude, session.claudeSessionID == nil {
            let id = UUID().uuidString.lowercased()
            session.claudeSessionID = id
            session.transcriptPath = ClaudeTranscripts.transcript(for: id, in: project.path).path
            save()
        }
        // The PTY echoes initial input before the prompt draws; clearing first
        // leaves Claude Code alone on screen instead of the command twice.
        let command = session.startCommand
        let surface = TerminalSurfaceView(
            sessionID: session.id,
            workingDirectory: project.path,
            initialInput: command.isEmpty ? nil : "clear && \(command)\n",
            environment: ClaudeHooks.shared.environment(for: session.id))
        session.surfaceView = surface
        let host = PaneHost(surface)
        host.onLayoutChange = { [weak self, weak session, weak host] in
            guard let session, let host else { return }
            session.paneCount = host.surfaces.count
            session.zoomed = host.isZoomed
            self?.save()
        }
        session.paneHost = host
        session.paneCount = 1
        session.zoomed = false
        // Saved splits come back as shells in their folders; only the first pane runs the command.
        if let saved = session.savedPanes {
            session.savedPanes = nil
            let focus = host.restore(saved, main: surface) { directory in
                var isFolder: ObjCBool = false
                let folder = directory.flatMap { FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue ? $0 : nil }
                return TerminalSurfaceView(
                    sessionID: session.id,
                    workingDirectory: folder ?? project.path,
                    initialInput: nil,
                    environment: ClaudeHooks.shared.environment(for: session.id))
            }
            session.focusedSurface = focus
        }
        session.isRunning = true
        session.lastActivity = .now
        // A resumed conversation shows its context before Claude's first reply in this run.
        refreshContext(session)
    }

    // MARK: Splits

    func splitSelected(_ direction: SplitDirection) {
        guard let session = selectedSession, let surface = session.activeSurface else { return }
        split(surface, in: session, direction: direction)
    }

    /// Splits the active pane across its longer side, as Ghostty's `new_split:auto` does.
    func splitSelectedBestFit() {
        guard let session = selectedSession else { return }
        session.paneHost?.unzoom()
        guard let surface = session.activeSurface else { return }
        split(surface, in: session, direction: surface.bounds.width > surface.bounds.height ? .right : .down)
    }

    /// Shows the active pane alone, or all of them again.
    func toggleZoomSelected() {
        guard let session = selectedSession, let host = session.paneHost, let surface = session.activeSurface,
              host.isZoomed || host.surfaces.count > 1
        else { return NSSound.beep() }
        host.toggleZoom(surface)
    }

    /// A shell beside `surface`, in `directory` or else the folder that terminal is in.
    func split(_ surface: TerminalSurfaceView, in session: Session, direction: SplitDirection, directory: String? = nil) {
        guard let host = session.paneHost, let project = project(for: session) else { return }
        let pane = TerminalSurfaceView(
            sessionID: session.id,
            workingDirectory: directory ?? surface.pwd ?? project.path,
            initialInput: nil,
            environment: ClaudeHooks.shared.environment(for: session.id))
        session.focusedSurface = pane
        host.split(surface, adding: pane, direction: direction)
        pane.window?.makeFirstResponder(pane)
    }

    /// The first pane runs the session's command, so closing it closes the
    /// session; any other pane just goes away.
    func requestClose(_ surface: TerminalSurfaceView, in session: Session, processAlive: Bool) {
        guard surface !== session.surfaceView, let host = session.paneHost else {
            requestClose(session)
            return
        }
        if processAlive {
            let alert = NSAlert()
            alert.messageText = "Close this pane?"
            alert.informativeText = "A process is still running in it and will be terminated."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        // Back in its place first, so Undo Close knows where it was.
        host.unzoom()
        if let place = host.position(of: surface) {
            let directory = surface.pwd ?? project(for: session)?.path ?? NSHomeDirectory()
            remember(.pane(ClosedPane(sessionID: session.id, directory: directory, anchor: place.anchor, direction: place.direction)))
        }
        let next = host.neighbour(of: surface, toward: .previous)
        let hadFocus = session.focusedSurface === surface
        host.remove(surface)
        surface.destroy()
        // A pane that exits on its own does not take focus from the one in use.
        guard hadFocus else { return }
        let focus = next ?? session.surfaceView
        session.focusedSurface = focus
        if let focus { focus.window?.makeFirstResponder(focus) }
    }

    // MARK: Back and forward

    private struct Visit {
        let sessionID: UUID
        weak var surface: TerminalSurfaceView?
    }

    /// Sessions and panes in the order they were shown, like a browser's history.
    @ObservationIgnored private var history: [Visit] = []
    @ObservationIgnored private var historyIndex = -1

    private func visit(_ sessionID: UUID, _ surface: TerminalSurfaceView?) {
        if history.indices.contains(historyIndex), history[historyIndex].sessionID == sessionID {
            let current = history[historyIndex].surface
            // The same place, or the pane it was on has gone: refine it rather than add a step.
            if current === surface || surface == nil { return }
            if current == nil {
                history[historyIndex].surface = surface
                return
            }
        }
        history.removeSubrange((historyIndex + 1)...)
        history.append(Visit(sessionID: sessionID, surface: surface))
        if history.count > 100 { history.removeFirst() }
        historyIndex = history.count - 1
    }

    /// The nearest step that still leads somewhere other than where we are.
    private func destination(_ step: Int) -> Int? {
        var index = historyIndex + step
        while history.indices.contains(index) {
            let entry = history[index]
            if let session = sessions.first(where: { $0.id == entry.sessionID }),
               session.id != selectedSessionID || (entry.surface != nil && entry.surface !== session.activeSurface) {
                return index
            }
            index += step
        }
        return nil
    }

    func goBack() { go(-1) }
    func goForward() { go(1) }

    private func go(_ step: Int) {
        guard let index = destination(step),
              let session = sessions.first(where: { $0.id == history[index].sessionID })
        else { return NSSound.beep() }
        historyIndex = index
        let surface = history[index].surface.flatMap { session.allSurfaces.contains($0) ? $0 : nil }
        if let surface { session.focusedSurface = surface }
        select(session.id)
        if let surface { surface.window?.makeFirstResponder(surface) }
    }

    // MARK: Undo close

    private enum Closed {
        case session(Snapshot.SessionRecord, index: Int)
        case pane(ClosedPane)
    }

    private struct ClosedPane {
        let sessionID: UUID
        let directory: String
        weak var anchor: TerminalSurfaceView?
        let direction: SplitDirection
    }

    /// Closed sessions and panes, newest last. A session comes back from its
    /// record (Claude resumes its conversation), a pane as a new shell in its folder.
    private var closed: [(item: Closed, at: Date)] = []
    private static let reopenLimit: TimeInterval = 120

    private func remember(_ item: Closed) {
        closed.removeAll { Date.now.timeIntervalSince($0.at) > Self.reopenLimit }
        closed.append((item, .now))
        if closed.count > 20 { closed.removeFirst() }
    }

    /// For the menu; whether it is still in time is checked when chosen.
    var reopenTitle: String? {
        switch closed.last?.item {
        case .session: "Undo Close Session"
        case .pane: "Undo Close Pane"
        case nil: nil
        }
    }

    /// Brings back the last session or pane closed in the last two minutes.
    @discardableResult
    func reopenClosed() -> Bool {
        closed.removeAll { Date.now.timeIntervalSince($0.at) > Self.reopenLimit }
        while let last = closed.popLast() {
            switch last.item {
            case .session(let record, let index):
                guard projects.contains(where: { $0.id == record.projectID }),
                      !sessions.contains(where: { $0.id == record.id }) else { continue }
                let session = Self.session(from: record)
                sessions.insert(session, at: min(index, sessions.count))
                select(session.id)
                return true
            case .pane(let pane):
                guard let session = sessions.first(where: { $0.id == pane.sessionID }), let host = session.paneHost else { continue }
                let anchor = pane.anchor.flatMap { host.surfaces.contains($0) ? $0 : nil }
                guard let target = anchor ?? session.activeSurface else { continue }
                if selectedSessionID != session.id { select(session.id) }
                split(target, in: session, direction: anchor == nil ? .right : pane.direction, directory: pane.directory)
                return true
            }
        }
        return false
    }

    // MARK: Terminal events

    private func handle(_ event: TerminalEvent, from view: TerminalSurfaceView?) {
        let session = view.flatMap { view in sessions.first { $0.id == view.sessionID } }
        // Splits are shells beside the session: their titles, progress reports and
        // keys say nothing about what runs in the first pane.
        let main = session.flatMap { view === $0.surfaceView ? $0 : nil }

        switch event {
        case .newSession:
            addSessionItem(beside: session.flatMap { project(for: $0) })
        case .gotoSession(let position):
            selectSession(at: Int(position))
        case .closeRequested(let processAlive):
            // Never free a surface from inside its own callback.
            guard let session, let view else { return }
            DispatchQueue.main.async { [weak self] in
                self?.requestClose(view, in: session, processAlive: processAlive)
            }
        case .closeSession:
            guard let session else { return }
            DispatchQueue.main.async { [weak self] in
                self?.requestClose(session)
            }
        case .renameSession:
            guard let session else { return }
            DispatchQueue.main.async { [weak self] in
                self?.promptRename(session)
            }
        case .title(let title):
            guard let session = main else { return }
            session.title = title
            // Without hooks, the title is the only sign of a Claude typed by hand.
            if !session.isClaude, !session.hooksActive {
                followHandStartedClaude(in: session, title: title)
            }
        case .pwd(let pwd):
            guard view?.pwd != pwd else { return }
            view?.pwd = pwd
            if let session, view === session.surfaceView { session.pwd = pwd }
            // Splits come back in the folder they were last in.
            if let session, view !== session.surfaceView, session.paneCount > 1 { save() }
        case .progress(let progress):
            guard let session = main else { return }
            apply(progress, to: session)
        case .notification(let title, let body):
            // Hooks already report permission prompts and questions, with more detail.
            guard let session = main, !session.hooksActive else { return }
            set(session, to: .needsYou, message: body.isEmpty ? title : body)
        case .bell:
            guard let session, !isVisible(session) else { return }
            session.unread = true
        case .userInput:
            guard let session = main, session.status == .needsYou || session.status == .error else { return }
            // An answered permission or question lets the turn carry on, and the
            // next hook may be minutes away (a long command). Turning it down with
            // Esc fires no Stop; like an interrupt, only the progress report clearing ends it.
            set(session, to: session.status == .needsYou && session.hooksActive ? .working : .idle)
        case .focused:
            // Focus coming back to the same pane (after the palette or find bar)
            // is not a new look; it would undo Mark as Unread.
            if session?.focusedSurface !== view {
                session?.unread = false
                updateBadge()
            }
            session?.focusedSurface = view
            if let session, session.id == selectedSessionID { visit(session.id, view) }
        case .openLink(let text):
            openLink(text, from: session)
        case .commandPalette:
            togglePalette()
        case .openSettings:
            settingsRequest += 1
        case .searchStarted(let needle):
            guard let session else { return }
            if let search = session.search {
                if let needle, !needle.isEmpty { search.needle = needle }
                if let view, search.surface !== view {
                    // ⌘F in another pane moves the search there.
                    let previous = search.surface
                    search.surface = view
                    previous?.performBinding("end_search")
                    search.total = nil
                    search.selected = nil
                    if !search.needle.isEmpty { view.performBinding("search:\(search.needle)") }
                }
                search.focusRequest += 1
            } else {
                session.search = SearchState(needle: needle ?? "", surface: view)
            }
        case .searchEnded:
            guard let search = session?.search, search.surface == nil || search.surface === view else { return }
            session?.search = nil
            if let view { view.window?.makeFirstResponder(view) }
        case .searchTotal(let total):
            guard let search = session?.search, search.surface === view else { return }
            search.total = total
        case .searchSelected(let selected):
            guard let search = session?.search, search.surface === view else { return }
            search.selected = selected
        case .newSplit(let direction):
            guard let session, let view else { return }
            split(view, in: session, direction: direction)
        case .gotoSplit(let target):
            session?.paneHost?.unzoom()
            guard let view, let next = session?.paneHost?.neighbour(of: view, toward: target) else { return }
            next.window?.makeFirstResponder(next)
        case .resizeSplit(let direction, let amount):
            guard let view else { return }
            session?.paneHost?.resize(view, toward: direction, by: CGFloat(amount))
        case .equalizeSplits:
            session?.paneHost?.equalize()
        case .toggleZoom:
            guard let view, let host = session?.paneHost else { return }
            host.toggleZoom(view)
        }
    }

    private func apply(_ progress: TerminalProgress, to session: Session) {
        switch progress {
        case .working:
            if !session.hooksActive { set(session, to: .working) }
        case .paused:
            if !session.hooksActive { set(session, to: .needsYou) }
        case .failed, .finished:
            // Still used with hooks: an Esc interrupt fires no Stop hook, but it
            // does clear the progress report. With hooks, StopFailure reports errors.
            guard session.status == .working else { return }
            set(session, to: progress == .failed && !session.hooksActive ? .error : .done)
        }
    }

    // MARK: Links

    /// ⌘-click on a link in a terminal. URLs go to the browser (localhost ones to
    /// a preview tab); a file path, relative to where Claude runs in that session
    /// (or the project), opens in an editor tab at its `:line` if it has one, or
    /// rendered in a preview tab for HTML, SVG, images and PDFs.
    func openLink(_ text: String, from session: Session?) {
        // "main.swift:25" parses as a URL with the scheme "main.swift", so only
        // "scheme://…" and the few schemes without slashes count as URLs.
        let schemes = ["mailto:", "tel:", "magnet:", "news:"]
        if !text.hasPrefix("file:"), text.contains("://") || schemes.contains(where: text.hasPrefix),
           let url = URL(string: text) {
            // A dev server on this Mac opens beside the terminal, if Settings says so.
            if PreviewPolicy.isLoopback(url), PreviewPolicy.opensLocalhost, ProjectFiles.shared.openPage(url) { return }
            NSWorkspace.shared.open(url)
            return
        }
        var path = text.hasPrefix("file://") ? (URL(string: text)?.path(percentEncoded: false) ?? text) : text
        var line: Int?
        if let match = path.firstMatch(of: /:(\d+)(?::\d+)?$/) {
            line = Int(match.1)
            path = String(path[..<match.range.lowerBound])
        }
        path = (path as NSString).expandingTildeInPath
        let project = session.flatMap { self.project(for: $0) }?.path
        let bases = [session?.claudeDirectory, session?.pwd, project].compactMap { $0 }
        let candidates = path.hasPrefix("/") ? [path] : bases.map { ($0 as NSString).appendingPathComponent(path) }
        var isDirectory: ObjCBool = false
        guard let found = candidates.map({ ($0 as NSString).standardizingPath })
            .first(where: { FileManager.default.fileExists(atPath: $0, isDirectory: &isDirectory) })
        else {
            NSSound.beep()
            return
        }
        if isDirectory.boolValue {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: found)])
        } else if !ProjectFiles.shared.openInTab(path: found, line: line) {
            // Images and other binaries: their own app.
            NSWorkspace.shared.open(URL(filePath: found))
        }
    }

    // MARK: Claude started by hand

    /// In a shell session, a Claude typed by hand has no hooks. Its title gives
    /// it away, and the newest transcript in the shell's folder is its
    /// conversation, which a restart then resumes. Leaving Claude forgets it.
    private func followHandStartedClaude(in session: Session, title: String) {
        guard Session.isClaudeTitle(title) else {
            // Before Claude starts the shell has its own title too; only a shell
            // title after Claude's means it exited.
            if session.handClaudeRunning {
                session.handClaudeRunning = false
                session.claudeDirectory = nil
                session.claudeSessionID = nil
                session.transcriptPath = nil
                session.context = nil
                save()
            }
            return
        }
        session.handClaudeRunning = true
        // The title changes several times a second while Claude works.
        if let last = session.lastTranscriptScan, Date.now.timeIntervalSince(last) < 15 { return }
        session.lastTranscriptScan = .now
        guard let folder = session.pwd ?? project(for: session)?.path else { return }
        // Already following the newest transcript there: nothing to read.
        let followed = session.claudeDirectory == folder ? session.claudeSessionID : nil
        Task {
            let found = await Task.detached { () -> ClaudeConversation? in
                if let followed, ClaudeTranscripts.newestID(in: folder) == followed { return nil }
                return ClaudeTranscripts.conversations(in: folder, limit: 1).first
            }.value
            // Claude may have exited during the scan, and a copy of the project
            // in the same folder may own the newest conversation.
            guard let found, session.handClaudeRunning, !session.hooksActive,
                  Date.now.timeIntervalSince(found.modified) < 300,
                  found.id != session.claudeSessionID || session.claudeDirectory != folder,
                  !sessions.contains(where: { $0 !== session && $0.claudeSessionID == found.id })
            else { return }
            session.claudeSessionID = found.id
            session.transcriptPath = found.transcriptPath
            session.claudeDirectory = folder
            save()
            refreshContext(session)
        }
    }

    // MARK: Claude Code hooks

    private func handle(_ event: HookEvent) {
        guard let session = sessions.first(where: { $0.id == event.sessionID }) else { return }
        let reporting = session.hooksActive
        session.hooksActive = true
        if event.name == "SessionStart" {
            session.sessionStartSeen = true
            // A fresh `claude` while one is already followed is nested (`claude -p`
            // from a tool, or one in a split); /clear and /resume switch conversation.
            guard !reporting || session.claudeSessionID == nil || event.source == "clear" || event.source == "resume"
                || event.claudeSessionID == session.claudeSessionID
            else { return }
            adopt(event, in: session)
            // A new or compacted conversation starts with less in its context.
            refreshContext(session)
            return
        }
        // Events of another conversation in the same terminal.
        if session.sessionStartSeen, let id = event.claudeSessionID, id != session.claudeSessionID { return }
        // Claude exited (not /clear or /resume, which go straight on to another
        // conversation): the shell is back. A claude typed in it next is followed
        // afresh, and until then the terminal's own reports count again.
        if event.name == "SessionEnd" {
            if event.reason != "clear", event.reason != "resume" {
                session.hooksActive = false
                session.sessionStartSeen = false
                // A shell session forgets it; a Claude session keeps it to resume.
                if !session.isClaude {
                    session.claudeSessionID = nil
                    session.transcriptPath = nil
                    session.claudeDirectory = nil
                    save()
                }
            }
            session.agents = []
            refreshContext(session)
            set(session, to: .idle)
            relaunchIfIdle()
            return
        }
        // Without SessionStart (only --settings hooks), the first event of a
        // conversation after /clear is how Merlix learns its id.
        if !session.sessionStartSeen { adopt(event, in: session) }

        switch event.name {
        case "PreToolUse" where event.toolName == "AskUserQuestion":
            // Claude stops to ask; no permission request comes with it.
            set(session, to: .needsYou, kind: "Asks a question", message: event.detail)
        case "UserPromptSubmit", "PreToolUse":
            set(session, to: .working)
        case "PostToolUse", "PostToolUseFailure":
            set(session, to: .working)
            refreshContext(session)
        case "PermissionRequest":
            // Also fires for calls nobody is asked about: in auto mode the
            // classifier may approve one right after, and a background subagent's
            // command can then run for minutes with no further hook. A dialog that
            // really waits sends permission_prompt about 6 s in; until then the
            // row shows it without a sound or notification, and without one it
            // goes back to what it showed before.
            var previous = session.pendingPermission ?? PendingPermission(
                status: session.status, kind: session.statusKind, message: session.statusMessage,
                unread: session.unread, lastActivity: session.lastActivity)
            // A second request waits its own time, not what is left of the first's.
            previous.id = UUID()
            set(session, to: .needsYou, kind: Self.permissionSubtitle(event.toolName),
                message: event.detail ?? event.message, announcing: false)
            session.pendingPermission = previous
            Task { [weak self, weak session] in
                try? await Task.sleep(for: .seconds(Self.permissionPromptWait))
                guard let self, let session, session.pendingPermission?.id == previous.id else { return }
                self.restore(session, to: previous)
            }
        case "PermissionDenied":
            // Auto mode turned the call down; Claude carries on by itself.
            if let previous = session.pendingPermission { restore(session, to: previous) }
        case "Notification":
            switch event.notificationType {
            case "permission_prompt":
                // A dialog is really waiting, whatever came in meanwhile (a subagent's
                // tool calls, the quiet timeout): now it is worth a sound and a notification.
                if session.pendingPermission != nil, session.status == .needsYou {
                    session.pendingPermission = nil
                    announce(session)
                } else if session.status != .needsYou {
                    set(session, to: .needsYou, kind: Self.permissionSubtitle(nil), message: event.message)
                }
            case "elicitation_url_dialog":
                // An MCP server asking you to sign in or confirm something in the browser.
                set(session, to: .needsYou, kind: "Wants you to open a link", message: event.message)
            case "elicitation_dialog", "agent_needs_input":
                set(session, to: .needsYou, kind: "Needs your input", message: event.message)
            default:
                // permission_prompt duplicates PermissionRequest; idle_prompt
                // arrives a minute after Stop already marked it done.
                break
            }
        case "Stop":
            // Subagents sent to the background outlive the turn; the rest are over.
            // Not yet seen: whether background_tasks ids are the agent_ids
            // SubagentStart gave. The log line shows both after a real session.
            if !session.agents.isEmpty || !event.backgroundAgentIDs.isEmpty {
                logger.notice("Stop: background subagents \(event.backgroundAgentIDs, privacy: .public), tracked \(session.agents.sorted(), privacy: .public)")
            }
            session.agents.formIntersection(event.backgroundAgentIDs)
            set(session, to: .done, message: event.lastMessage.map { String($0.prefix(300)) })
            refreshContext(session)
            // The transcript may not hold the last reply yet when Stop fires; look once more shortly.
            Task { [weak self, weak session] in
                try? await Task.sleep(for: .seconds(2))
                if let session { self?.refreshContext(session) }
            }
        case "StopFailure":
            session.agents = []
            set(session, to: .error, kind: Self.errorSubtitle(event.error), message: event.lastMessage)
        case "SubagentStart":
            if let id = event.agentID { session.agents.insert(id) }
        case "SubagentStop":
            // Also sent for Claude Code's own helpers, which never reported a start.
            if let id = event.agentID { session.agents.remove(id) }
            relaunchIfIdle()
        default:
            break
        }
    }

    /// Reads how full the session's context is, off the main thread. Hook events
    /// come in bursts, so a read asked for during one runs again once it is done.
    func refreshContext(_ session: Session) {
        guard let path = session.transcriptPath else {
            session.context = nil
            return
        }
        guard !session.contextReading else {
            session.contextStale = true
            return
        }
        session.contextReading = true
        Task {
            let usage = await Task.detached { ClaudeTranscripts.contextUsage(at: path) }.value
            session.contextReading = false
            // A /clear meanwhile moved it to another transcript.
            if session.transcriptPath == path { session.context = usage }
            if session.contextStale {
                session.contextStale = false
                refreshContext(session)
            }
        }
    }

    /// Follows the conversation the event belongs to. A shell session takes its
    /// folder too, which a restart goes back to; Claude's own `cd`s later on
    /// do not count, since transcripts are filed under the folder it started in.
    private func adopt(_ event: HookEvent, in session: Session) {
        guard let id = event.claudeSessionID else { return }
        let directory = session.isClaude ? session.claudeDirectory : (event.cwd ?? session.claudeDirectory)
        guard id != session.claudeSessionID || event.transcriptPath != session.transcriptPath
            || directory != session.claudeDirectory
        else { return }
        session.claudeSessionID = id
        session.transcriptPath = event.transcriptPath
        session.claudeDirectory = directory
        save()
    }

    private static func permissionSubtitle(_ tool: String?) -> String {
        switch tool {
        case "Bash": "Wants to run a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "Wants to edit a file"
        case "WebFetch": "Wants to open a page"
        case "WebSearch": "Wants to search the web"
        case "ExitPlanMode": "Has a plan for you"
        case let tool?: "Wants to use \(tool)"
        case nil: "Needs your permission"
        }
    }

    /// StopFailure's error types, from Claude Code's hooks reference.
    static func errorSubtitle(_ error: String?) -> String {
        switch error {
        case "rate_limit": "Hit the rate limit"
        case "authentication_failed", "oauth_org_not_allowed", "cloud_credential_error": "Needs you to sign in again"
        case "account_on_hold", "billing_error": "Has a billing problem"
        case "invalid_request": "The request was rejected"
        case "model_not_found": "Model not found"
        case "server_error": "The API is overloaded or down"
        case "max_output_tokens": "Ran out of output tokens"
        default: "Stopped with an error"
        }
    }

    /// `kind` and `message` say why a session needs you or stopped (or what
    /// Claude finished with); a newer request replaces them even when the
    /// status stays the same, but only a change of status alerts.
    /// Longer than the ~6 s Claude waits before sending permission_prompt.
    private static let permissionPromptWait = 9.0

    /// Back to what the session showed before an unconfirmed permission request,
    /// without a sound, notification or newer activity time.
    private func restore(_ session: Session, to previous: PendingPermission) {
        session.pendingPermission = nil
        guard session.status == .needsYou else { return }
        session.status = previous.status
        session.lastActivity = previous.lastActivity
        session.statusKind = previous.kind
        session.statusMessage = previous.message
        session.unread = previous.unread
        updateBadge()
        banners.removeAll { $0.sessionID == session.id }
    }

    private func set(_ session: Session, to status: SessionStatus, kind: String? = nil, message: String? = nil,
                     announcing: Bool = true) {
        // A question or dialog arriving while a permission request is still
        // unconfirmed (shown, but quietly) is worth the alert the request never got.
        let supersedesPending = announcing && session.pendingPermission != nil
        session.pendingPermission = nil
        let settled = status == .needsYou || status == .error || status == .done
        session.statusKind = settled ? kind : nil
        session.statusMessage = settled ? message : nil
        guard session.status != status || supersedesPending else { return }
        session.status = status
        session.lastActivity = .now
        if settled {
            session.unread = !isVisible(session)
        }
        updateBadge()
        banners.removeAll { $0.sessionID == session.id }
        if announcing { announce(session) }
        relaunchIfIdle()
    }

    /// The sound and notification Settings › Alerts sets for the state a session just entered.
    private func announce(_ session: Session) {
        guard !session.muted, let state = AlertState(session.status) else { return }
        let visible = isVisible(session)
        if !visible || !UserDefaults.merlix.bool(forKey: AlertSound.unseenOnlyKey) {
            AlertSound.play(state.sound)
        }
        guard state.notifies, !visible else { return }
        let title = project(for: session)?.name ?? session.displayName
        let subtitle = session.statusKind ?? state.summary
        let body = session.statusMessage ?? ""
        if NSApp.isActive, UserDefaults.merlix.bool(forKey: BannerPosition.enabledKey) {
            showBanner(Banner(sessionID: session.id, status: session.status, title: title, subtitle: subtitle, body: body))
        } else {
            Notifier.shared.post(title: title, subtitle: subtitle, body: body, sessionID: session.id)
        }
    }

    private func isVisible(_ session: Session) -> Bool {
        NSApp.isActive && session.id == selectedSessionID && (NSApp.keyWindow?.isVisible ?? false)
    }

    private func updateBadge() {
        let count = badgeCount
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
    }

    // MARK: Persistence

    private struct Snapshot: Codable {
        struct SessionRecord: Codable {
            let id: UUID
            let projectID: UUID
            let name: String
            let command: String
            var lastActivity: Date?
            var claudeSessionID: String?
            var transcriptPath: String?
            var claudeDirectory: String?
            var muted: Bool?
            /// Absent for a single pane, and in files from before splits were saved.
            var panes: PaneLayout?
        }

        var projects: [Project]
        var groups: [ProjectGroup]?
        var sessions: [SessionRecord]
        var selectedSessionID: UUID?
    }

    /// `MERLIX_WORKSPACE` points a test instance at its own file, so it never
    /// touches the workspace of the copy in daily use. Its preferences live in
    /// `UserDefaults.merlix`, a separate suite, for the same reason.
    private static var storeURL: URL {
        if let path = ProcessInfo.processInfo.environment["MERLIX_WORKSPACE"] {
            return URL(filePath: path)
        }
        return URL.applicationSupportDirectory
            .appending(path: "Merlix", directoryHint: .isDirectory)
            .appending(path: "workspace.json")
    }

    /// workspace.json exists but could not be read: saving would replace it with an empty workspace.
    @ObservationIgnored private var storeUnreadable = false

    func restore() {
        let data: Data
        do {
            data = try Data(contentsOf: Self.storeURL)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            stopSaving(error)
            return
        }
        let snapshot: Snapshot
        do {
            snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        } catch {
            // Keep the file out of the way of the next save, which would replace it.
            let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
                .replacingOccurrences(of: ":", with: "")
            let aside = Self.storeURL.deletingLastPathComponent().appending(path: "workspace.unreadable-\(stamp).json")
            do {
                try FileManager.default.moveItem(at: Self.storeURL, to: aside)
                logger.error("workspace.json could not be read, moved to \(aside.path, privacy: .public): \(error, privacy: .public)")
            } catch {
                stopSaving(error)
            }
            return
        }
        groups = snapshot.groups ?? []
        // A project in a group that is gone would be in no section of the sidebar, and so invisible.
        let groupIDs = Set(groups.map(\.id))
        projects = snapshot.projects.map { project in
            var project = project
            if let id = project.groupID, !groupIDs.contains(id) { project.groupID = nil }
            return project
        }
        sessions = snapshot.sessions.compactMap { record in
            guard projects.contains(where: { $0.id == record.projectID }) else { return nil }
            return Self.session(from: record)
        }
        // Sessions that ran before Restart Merlix When Idle start again, so Claude resumes.
        let resumed = Set(UserDefaults.merlix.stringArray(forKey: Relaunch.sessionsKey) ?? [])
        UserDefaults.merlix.removeObject(forKey: Relaunch.sessionsKey)
        for session in orderedSessions where startsAtLaunch(session) || resumed.contains(session.id.uuidString) {
            start(session)
        }
        let selected = snapshot.selectedSessionID.flatMap { id in sessions.first { $0.id == id } }
        select(selected?.id ?? orderedSessions.first?.id)
    }

    /// Keeps an unreadable workspace.json from being replaced by an empty workspace, and says so.
    private func stopSaving(_ error: Error) {
        storeUnreadable = true
        let path = Self.storeURL.path(percentEncoded: false)
        logger.error("\(path, privacy: .public) could not be read, saving is off: \(error, privacy: .public)")
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Merlix couldn’t read its workspace"
            alert.informativeText = "\(error.localizedDescription)\n\nNothing will be saved over \(path) until Merlix is restarted and can read it."
            alert.runModal()
        }
    }

    private static func session(from record: Snapshot.SessionRecord) -> Session {
        let session = Session(
            id: record.id, projectID: record.projectID, name: record.name, command: record.command,
            lastActivity: record.lastActivity ?? .now,
            claudeSessionID: record.claudeSessionID, transcriptPath: record.transcriptPath,
            claudeDirectory: record.claudeDirectory, muted: record.muted ?? false)
        session.savedPanes = record.panes.flatMap { $0.leafCount > 1 ? $0 : nil }
        return session
    }

    private func record(of session: Session) -> Snapshot.SessionRecord {
        .init(
            id: session.id, projectID: session.projectID, name: session.name, command: session.command,
            lastActivity: session.lastActivity, claudeSessionID: session.claudeSessionID,
            transcriptPath: session.transcriptPath, claudeDirectory: session.claudeDirectory,
            muted: session.muted ? true : nil,
            panes: session.paneHost.map { $0.layout(main: session.surfaceView, focused: session.focusedSurface) } ?? session.savedPanes)
    }

    static let startAllAtLaunchKey = "startAllSessionsAtLaunch"

    private func startsAtLaunch(_ session: Session) -> Bool {
        UserDefaults.merlix.bool(forKey: Self.startAllAtLaunchKey)
            || project(for: session)?.startsAtLaunch == true
    }

    func setStartsAtLaunch(_ project: Project, _ on: Bool) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index].startsAtLaunch = on ? true : nil
        save()
    }

    func setShowsInMenuBar(_ project: Project, _ on: Bool) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index].showsInMenuBar = on ? true : nil
        save()
    }

    /// Sessions of the projects ticked to show in the menu bar.
    var menuBarSessions: [Session] {
        let shown = Set(projects.filter { $0.showsInMenuBar == true }.map(\.id))
        return sessions.filter { shown.contains($0.projectID) }
    }

    @ObservationIgnored private var savePending = false

    /// Writes at the end of this run-loop turn: one change often saves several
    /// times on its way (close selects the next session, and both save).
    func save() {
        guard !savePending else { return }
        savePending = true
        DispatchQueue.main.async { self.saveNow() }
    }

    /// Writes at once. Quitting calls it: a write still waiting for the turn to end would be lost.
    func saveNow() {
        savePending = false
        guard !storeUnreadable else { return }
        let snapshot = Snapshot(
            projects: projects,
            groups: groups,
            sessions: orderedSessions.map(record(of:)),
            selectedSessionID: selectedSessionID)
        do {
            let url = Self.storeURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snapshot).write(to: url, options: .atomic)
        } catch {
            logger.error("saving workspace failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

struct NewGroupPrompt: Identifiable {
    let id = UUID()
    let projectID: UUID?
}

struct NamePrompt: Identifiable {
    let id = UUID()
    let title: String
    var initial = ""
    /// A session's empty name means "follow the terminal's title"; a group needs one.
    var allowsEmpty = false
    var note: String?
    let apply: (String) -> Void
}

extension UserDefaults {
    /// Merlix's preferences; a test instance (`MERLIX_WORKSPACE`) gets its own suite.
    nonisolated(unsafe) static let merlix: UserDefaults =
        ProcessInfo.processInfo.environment["MERLIX_WORKSPACE"] == nil
            ? .standard
            : UserDefaults(suiteName: "dev.cardozo.merlix.test") ?? .standard
}
