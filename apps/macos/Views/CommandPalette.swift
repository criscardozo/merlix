import SwiftUI

/// ⇧⌘P: jump to any session or run a command by typing part of its name.
/// ⌘P: the sessions alone. Tab switches sessions between sidebar and activity order.
/// ⌃⌘I: the project's files, recently inserted ones first; Return types the path.
struct CommandPalette: View {
    let mode: Workspace.PaletteMode
    @Environment(Workspace.self) private var workspace
    @AppStorage("sidebarVisible", store: .merlix) private var sidebarVisible = true
    @AppStorage("paletteActivityOrder", store: .merlix) private var byActivity = false
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool
    /// Insert Path's candidates, read once when it opens.
    @State private var paths: [PathEntry] = []

    private var sessionsOnly: Bool { mode == .sessions }

    private struct Item: Identifiable {
        let id: String
        let title: String
        var detail = ""
        var session: Session?
        var symbol = "command"
        let run: () -> Void
    }

    private struct PathEntry {
        let path: String
        let title: String
        let search: String
        let recent: Bool
    }

    var body: some View {
        let items = filtered
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(placeholder, text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit { run(items) }
                    .onKeyPress(.downArrow) { move(1, in: items); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: items); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                    .onKeyPress(.tab) {
                        if mode != .paths { toggleOrder() }
                        return .handled
                    }
                    .onKeyPress(phases: [.down, .repeat]) { press in
                        guard press.modifiers.subtracting(.capsLock) == .control else { return .ignored }
                        switch press.characters {
                        case "j", "n": move(1, in: items)
                        case "k", "p": move(-1, in: items)
                        default: return .ignored
                        }
                        return .handled
                    }
                if mode != .paths {
                    Button(action: toggleOrder) {
                        Text(byActivity ? "By Activity" : "Sidebar Order")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .help("Sessions in sidebar order or by activity (Tab)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        // Rows are known by their item: an index as identity kept
                        // showing the old rows while the query narrowed them.
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item, highlighted: index == highlighted)
                                .onTapGesture { highlighted = index; run(items) }
                                .rowAccessibility(selected: index == highlighted) { highlighted = index; run(items) }
                                .onHover { if $0 { highlighted = index } }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 320)
                .onChange(of: highlighted) {
                    if items.indices.contains(highlighted) { proxy.scrollTo(items[highlighted].id) }
                }
            }
            if items.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 14)
            }
            Divider()
            HStack(spacing: 14) {
                Text("↑↓ to choose")
                Text("↩ to \(mode == .paths ? "insert" : "open")")
                if mode != .paths { Text("⇥ to change order") }
                Spacer()
                Text("esc to close")
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
        .onAppear {
            focused = true
            if mode == .paths {
                paths = Self.pathEntries(for: workspace)
                ProjectFiles.shared.listAppeared()
            }
        }
        .onDisappear { if mode == .paths { ProjectFiles.shared.listDisappeared() } }
        // A list that was stale when the palette opened arrives a moment later.
        .onChange(of: ProjectFiles.shared.nodes) { if mode == .paths { paths = Self.pathEntries(for: workspace) } }
        .onChange(of: query) { highlighted = 0 }
    }

    private func row(_ item: Item, highlighted: Bool) -> some View {
        HStack(spacing: 10) {
            if let session = item.session, let project = workspace.project(for: session) {
                ProjectIconView(project: project, size: 16)
            } else {
                Image(systemName: item.symbol)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16)
            }
            Text(item.title)
                .lineLimit(1)
            if item.session?.muted == true { MutedMark() }
            Spacer()
            Text(item.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let session = item.session {
                StatusIcon(status: session.status, unread: session.unread)
                    .frame(width: 13, height: 13)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.primary.opacity(highlighted ? SidebarMetrics.selectedFill : 0)))
        .contentShape(Rectangle())
    }

    private var allItems: [Item] {
        let sessions = byActivity ? workspace.sessionsByActivity : workspace.orderedSessions
        var items = sessions.map { session in
            Item(
                id: session.id.uuidString,
                title: workspace.title(of: session),
                session: session,
                run: { workspace.select(session.id) })
        }
        if sessionsOnly { return items }
        let selected = workspace.selectedSession
        let shortcuts = Shortcuts.current
        items += [
            Item(id: "new", title: "New Session", detail: shortcuts.label(.newSession)) { workspace.addSessionItem() },
            Item(id: "shell", title: "New Shell", detail: shortcuts.label(.newShell)) { workspace.addSessionItem(command: "") },
            Item(id: "project", title: "Add Project…", detail: shortcuts.label(.addProject)) { workspace.addProjectWithPanel() },
            Item(id: "sidebar", title: sidebarVisible ? "Hide Sidebar" : "Show Sidebar", detail: shortcuts.label(.toggleSidebar)) {
                sidebarVisible.toggle()
            },
            Item(id: "attention", title: "Next Session Needing Attention", detail: shortcuts.label(.nextNeedingAttention)) {
                workspace.selectNextNeedingAttention()
            },
            Item(id: "back", title: "Back", detail: shortcuts.label(.back)) { workspace.goBack() },
            Item(id: "forward", title: "Forward", detail: shortcuts.label(.forward)) { workspace.goForward() },
        ]
        if let title = workspace.reopenTitle {
            items.append(Item(id: "reopen", title: title, detail: shortcuts.label(.undoClose)) {
                if !workspace.reopenClosed() { NSSound.beep() }
            })
        }
        if let selected {
            items += [
                Item(id: "find", title: "Find…", detail: shortcuts.label(.findInTerminal)) { selected.activeSurface?.performBinding("start_search") },
                Item(id: "split-right", title: "Split Right", detail: shortcuts.label(.splitRight)) { workspace.splitSelected(.right) },
                Item(id: "split-down", title: "Split Down", detail: shortcuts.label(.splitDown)) { workspace.splitSelected(.down) },
                Item(id: "split-fit", title: "Split Best Fit", detail: shortcuts.label(.splitBestFit)) { workspace.splitSelectedBestFit() },
                Item(id: "equalize", title: "Equalize Splits", detail: shortcuts.label(.equalizeSplits)) { selected.paneHost?.equalize() },
                Item(id: "zoom", title: selected.zoomed ? "Unzoom Pane" : "Zoom Pane", detail: shortcuts.label(.zoomPane)) { workspace.toggleZoomSelected() },
                Item(id: "close", title: "Close Session or Pane", detail: shortcuts.label(.close)) { workspace.closeSelectedSession() },
                Item(id: "rename", title: "Rename Session…", detail: shortcuts.label(.renameSession)) { workspace.promptRename(selected) },
                Item(id: "project-settings", title: "Project Settings…", detail: shortcuts.label(.projectSettings)) {
                    if let project = workspace.project(for: selected) { workspace.editProject(project) }
                },
                Item(id: "unread", title: selected.unread ? "Mark as Read" : "Mark as Unread", detail: shortcuts.label(.markUnread)) {
                    workspace.toggleUnread(selected)
                },
                Item(id: "mute", title: selected.muted ? "Unmute Session" : "Mute Session", detail: shortcuts.label(.mute)) { workspace.toggleMuted(selected) },
                Item(id: "copy-link", title: "Copy Link to Session", detail: shortcuts.label(.copyLink)) { DeepLink.copy(selected) },
                Item(id: "restart", title: "Restart Session", detail: shortcuts.label(.restartSession)) { workspace.requestRestart(selected) },
                Item(id: "insert-path", title: "Insert Path…", detail: shortcuts.label(.insertPath)) { workspace.togglePalette(.paths) },
                Item(id: "capture", title: "Capture Screen…", detail: shortcuts.label(.captureScreen)) { ScreenCapture.capture(into: selected) },
            ]
        }
        // The preview tab on show.
        if let root = selected.flatMap({ workspace.project(for: $0) })?.path,
           let file = ProjectFiles.shared.activeFile(in: root), let preview = file.preview {
            if preview == .document {
                items.append(Item(id: "preview-source", title: file.showsSource ? "Show Preview" : "Show Source") { file.showsSource.toggle() })
            }
            items += [
                Item(id: "preview-reload", title: "Reload Preview") { file.reloadPreview() },
                Item(id: "preview-open", title: preview == .page ? "Open in Browser" : "Open in Default App") { NSWorkspace.shared.open(file.url) },
            ]
        }
        items += [
            Item(id: "restart-all", title: "Restart All Sessions…", detail: shortcuts.label(.restartAll)) { workspace.restartRunningSessions() },
            Item(id: "relaunch", title: workspace.relaunchArmed ? "Cancel Restart When Idle" : "Restart Merlix When Idle",
                 detail: shortcuts.label(.restartWhenIdle)) {
                workspace.toggleRelaunchWhenIdle()
            },
            Item(id: "reload", title: "Reload Terminal Settings", detail: shortcuts.label(.reloadTerminalSettings)) {
                GhosttyRuntime.shared.reloadConfig()
            },
            Item(id: "settings", title: "Settings…", detail: "⌘,") { workspace.settingsRequest += 1 },
            Item(id: "overrides", title: "Open ghostty.conf", detail: shortcuts.label(.openGhosttyConf)) {
                GhosttyRuntime.shared.openOverrides()
            },
        ]
        return items
    }

    private var emptyText: String {
        if mode == .paths { return paths.isEmpty ? "No files in this project" : "No matches" }
        if query.isEmpty || workspace.sessions.isEmpty && sessionsOnly { return "No sessions" }
        return "No matches"
    }

    private var placeholder: String {
        switch mode {
        case .commands: "Search sessions and commands"
        case .sessions: "Go to session"
        case .paths: "Insert the path of a file"
        }
    }

    /// The project's files, relative to its folder, recently inserted ones first.
    private static func pathEntries(for workspace: Workspace) -> [PathEntry] {
        guard let root = workspace.selectedSession.flatMap({ workspace.project(for: $0) })?.path else { return [] }
        let base = root.hasSuffix("/") ? root : root + "/"
        let files = ProjectFiles.shared.root.map { ($0 as NSString).standardizingPath } == (root as NSString).standardizingPath
            ? ProjectFiles.shared.filePaths : []
        let recent = (UserDefaults.merlix.stringArray(forKey: Workspace.recentPathsKey) ?? [])
            .filter { $0.hasPrefix(base) && FileManager.default.fileExists(atPath: $0) }
        let recentSet = Set(recent)
        return (recent + files.filter { !recentSet.contains($0) }).map { path in
            let title = path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
            return PathEntry(path: path, title: title, search: title.lowercased(), recent: recentSet.contains(path))
        }
    }

    /// At most this many rows, so a project of thousands of files stays quick to filter.
    private static let pathLimit = 200

    private var pathItems: [Item] {
        let needle = query.lowercased().filter { !$0.isWhitespace }
        let matches: [PathEntry]
        if needle.isEmpty {
            matches = Array(paths.prefix(Self.pathLimit))
        } else {
            var scored: [(entry: PathEntry, score: Int, index: Int)] = []
            for (index, entry) in paths.enumerated() {
                if let score = Self.score(needle, in: entry.search) { scored.append((entry, score, index)) }
            }
            scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            matches = scored.prefix(Self.pathLimit).map(\.entry)
        }
        return matches.map { entry in
            Item(id: entry.path, title: entry.title, detail: entry.recent ? "Recent" : "", symbol: entry.recent ? "clock" : "doc") {
                workspace.insertPath(entry.path)
            }
        }
    }

    private var filtered: [Item] {
        if mode == .paths { return pathItems }
        let needle = query.lowercased().filter { !$0.isWhitespace }
        guard !needle.isEmpty else { return allItems }
        // Equal scores keep the list's own order (sidebar or activity).
        return allItems.enumerated()
            .compactMap { index, item -> (Item, Int, Int)? in
                Self.score(needle, in: "\(item.title) \(item.detail)".lowercased()).map { (item, $0, index) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
    }

    /// Characters must appear in order; consecutive and word-start hits score higher.
    private static func score(_ needle: String, in haystack: String) -> Int? {
        var score = 0
        var index = haystack.startIndex
        var previous: String.Index?
        for character in needle {
            guard let found = haystack[index...].firstIndex(of: character) else { return nil }
            if let previous, haystack.index(after: previous) == found { score += 3 }
            if found == haystack.startIndex || " /._-".contains(haystack[haystack.index(before: found)]) { score += 2 }
            score += 1
            previous = found
            index = haystack.index(after: found)
        }
        return score
    }

    private func toggleOrder() {
        byActivity.toggle()
        highlighted = 0
    }

    private func move(_ step: Int, in items: [Item]) {
        guard !items.isEmpty else { return }
        highlighted = (highlighted + step + items.count) % items.count
    }

    private func run(_ items: [Item]) {
        guard items.indices.contains(highlighted) else { return }
        let item = items[highlighted]
        dismiss()
        item.run()
    }

    private func dismiss() {
        workspace.closePalette()
    }
}
