import SwiftUI
import UniformTypeIdentifiers

/// Groups as small labels, each project as one row with its icon. A project's
/// first session is the row itself; any further sessions sit indented below it.
struct SidebarView: View {
    @Environment(Workspace.self) private var workspace
    /// What is being dragged, for the drop marks; the drop itself reads it from the drag.
    @State private var dragging: DragItem?
    @State private var dropMark: DropMark?
    @AppStorage(SidebarMetrics.textSizeKey, store: .merlix) private var textSize = 13.0
    /// Sidebar and Tabs: one row per folder; its sessions are tabs in the card.
    @AppStorage(SidebarStyle.key, store: .merlix) private var style = SidebarStyle.sessions.rawValue

    private var metrics: SidebarMetrics { SidebarMetrics(textSize: textSize) }
    private var folders: Bool { style == SidebarStyle.tabs.rawValue }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                NewSessionMenu()
            }
            .padding(.horizontal, 12)
            .frame(height: titleBarHeight)
            .titleBarStrip()

            PinnedUsage()

            GeometryReader { viewport in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let loose = workspace.projects(in: nil)
                    if !loose.isEmpty || (!workspace.groups.isEmpty && dragging != nil) {
                        if !workspace.groups.isEmpty {
                            GroupHeader(title: "Projects", projects: loose, collapsed: nil, toggle: nil, folders: folders) {
                                newSessionMenus(in: nil)
                                Button("Add Project…") { workspace.addProjectWithPanel(into: nil) }
                                Button("New Group…") { workspace.promptForNewGroup() }
                            }
                                .overlay(alignment: .bottom) { mark(.header(nil), before: false) }
                                .onDrop(of: [.merlixItem], delegate: dropDelegate(.header(nil), height: metrics.groupHeader))
                        }
                        ForEach(loose) { projectItem($0) }
                    }
                    ForEach(workspace.groups) { group in
                        let projects = workspace.projects(in: group)
                        GroupHeader(
                            title: group.name, projects: projects, collapsed: group.isCollapsed,
                            toggle: { withAnimation(.smooth(duration: 0.2)) { workspace.toggleCollapsed(group) } },
                            folders: folders
                        ) {
                            groupMenu(group)
                        }
                            .overlay(alignment: .top) { mark(.header(group.id), before: true) }
                            .overlay(alignment: .bottom) { mark(.header(group.id), before: false) }
                            .contextMenu { groupMenu(group) }
                            .onDrag { drag(.group(group.id)) }
                            .onDrop(of: [.merlixItem], delegate: dropDelegate(.header(group.id), height: metrics.groupHeader))
                        if !group.isCollapsed {
                            ForEach(projects) { projectItem($0) }
                        }
                    }
                    if workspace.projects.isEmpty {
                        Button("Add Project…") { workspace.addProjectWithPanel() }
                            .buttonStyle(.link)
                            .padding(10)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
                // At least as tall as the sidebar, so empty space below the
                // rows takes a right-click; rows and labels keep their own menus.
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .top)
                .contentShape(Rectangle())
                .contextMenu { AddMenuItems() }
            }
            .scrollIndicators(.never)
            }

            UsageFooter()
        }
        .environment(\.sidebarMetrics, metrics)
        // A cancelled drag tells no view; the mouse button coming up ends it, so
        // the marks and the "Projects" label shown for it go away.
        .task(id: dragging) {
            guard dragging != nil else { return }
            while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled {
                dragging = nil
                dropMark = nil
            }
        }
    }

    @ViewBuilder
    private func projectItem(_ project: Project) -> some View {
        if folders {
            folderItem(project)
        } else {
            sessionItems(project)
        }
    }

    /// A folder's row in the Sidebar and Tabs layout: the status of whichever of
    /// its sessions most wants you, so nothing hides behind a tab.
    @ViewBuilder
    private func folderItem(_ project: Project) -> some View {
        if !workspace.isFolded(project) {
            let urgent = workspace.mostUrgent(project.path)
            let selected = workspace.selectedSession.flatMap { workspace.project(for: $0) }?.path == project.path
            ProjectRow(project: project, session: urgent, selected: selected,
                       running: workspace.folderSessions(project.path).contains(where: \.isRunning)) {
                projectMenu(project, session: urgent)
            }
                .overlay(alignment: .top) { mark(.project(project.id), before: true) }
                .overlay(alignment: .bottom) { mark(.project(project.id), before: false) }
                .onTapGesture { workspace.selectFolder(project) }
                .rowAccessibility(selected: selected) { workspace.selectFolder(project) }
                .contextMenu { projectMenu(project, session: urgent) }
                .onDrag { drag(.project(project.id)) }
                .onDrop(of: [.merlixItem], delegate: dropDelegate(
                    .project(project.id),
                    height: urgent.map(StatusLine.shows) == true ? metrics.projectRowWithStatus : metrics.projectRow))
        }
    }

    @ViewBuilder
    private func sessionItems(_ project: Project) -> some View {
        let sessions = workspace.sessions(in: project)
        ProjectRow(
            project: project,
            session: sessions.first,
            selected: sessions.first.map { $0.id == workspace.selectedSessionID } ?? false
        ) {
            projectMenu(project, session: sessions.first)
        }
            .overlay(alignment: .top) { mark(.project(project.id), before: true) }
            .overlay(alignment: .bottom) { mark(.project(project.id), before: false) }
            .onTapGesture { workspace.selectProject(project) }
            .rowAccessibility(selected: sessions.first.map { $0.id == workspace.selectedSessionID } ?? false) {
                workspace.selectProject(project)
            }
            .contextMenu { projectMenu(project, session: sessions.first) }
            .onDrag { drag(.project(project.id)) }
            .onDrop(of: [.merlixItem], delegate: dropDelegate(
                .project(project.id),
                height: sessions.first.map(StatusLine.shows) == true ? metrics.projectRowWithStatus : metrics.projectRow))
        ForEach(sessions.dropFirst()) { session in
            SessionRow(session: session, selected: session.id == workspace.selectedSessionID)
                .padding(.leading, metrics.sessionIndent)
                .onTapGesture { workspace.select(session.id) }
                .rowAccessibility(selected: session.id == workspace.selectedSessionID) { workspace.select(session.id) }
                .contextMenu { sessionMenu(session) }
                // Dropped elsewhere, it becomes an item of its own.
                .onDrag { drag(.session(session.id)) }
        }
    }

    // MARK: Reordering

    /// A line where the dragged item would land.
    @ViewBuilder
    private func mark(_ spot: DropSpot, before: Bool) -> some View {
        if let dropMark, dropMark.spot == spot, dropMark.before == before {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 2)
                .padding(.horizontal, 6)
                .offset(y: before ? -1 : 1)
                .allowsHitTesting(false)
        }
    }

    private func drag(_ item: DragItem) -> NSItemProvider {
        dragging = item
        return .merlix(.merlixItem, payload: item.payload)
    }

    private func dropDelegate(_ spot: DropSpot, height: CGFloat) -> SidebarDropDelegate {
        SidebarDropDelegate(
            spot: spot, height: height, dragging: dragging, mark: $dropMark,
            accepts: { accepts($0, at: spot) },
            perform: { item, before in
                if accepts(item, at: spot) { drop(item, before: before, at: spot) }
                dragging = nil
            })
    }

    private func accepts(_ item: DragItem, at spot: DropSpot) -> Bool {
        switch (item, spot) {
        // Onto itself it would only move to the end of its group.
        case (.project(let id), .project(let target)): id != target
        case (.project, _), (.session, _): true
        // Groups reorder among groups; "Projects" always stays first.
        case (.group(let id), .header(let target)): target != nil && target != id
        default: false
        }
    }

    /// Projects dropped on a row land above or below it and join its group;
    /// dropped on a group label they go first in that group. Groups dropped
    /// on another group's label land above or below it.
    private func drop(_ item: DragItem, before: Bool, at spot: DropSpot) {
        switch (item, spot) {
        case (.project(let id), .project(let target)):
            guard let targetProject = workspace.projects.first(where: { $0.id == target }) else { return }
            let siblings = workspace.projects.filter { $0.groupID == targetProject.groupID && $0.id != id }
            let anchor: UUID?
            if before {
                anchor = target
            } else {
                let index = siblings.firstIndex { $0.id == target }.map { $0 + 1 }
                anchor = index.flatMap { siblings.indices.contains($0) ? siblings[$0].id : nil }
            }
            workspace.moveProject(id, to: targetProject.groupID, before: anchor)
        case (.project(let id), .header(let group)):
            let first = workspace.projects.first { $0.groupID == group && $0.id != id }
            workspace.moveProject(id, to: group, before: first?.id)
        case (.session(let id), .project(let target)):
            guard let targetProject = workspace.projects.first(where: { $0.id == target }) else { return }
            let siblings = workspace.projects.filter { $0.groupID == targetProject.groupID }
            let index = siblings.firstIndex { $0.id == target }.map { before ? $0 : $0 + 1 }
            let anchor = index.flatMap { siblings.indices.contains($0) ? siblings[$0].id : nil }
            workspace.promote(id, to: targetProject.groupID, before: anchor)
        case (.session(let id), .header(let group)):
            workspace.promote(id, to: group, before: workspace.projects.first { $0.groupID == group }?.id)
        case (.group(let id), .header(let target?)):
            let others = workspace.groups.filter { $0.id != id }
            let anchor: UUID?
            if before {
                anchor = target
            } else {
                let index = others.firstIndex { $0.id == target }.map { $0 + 1 }
                anchor = index.flatMap { others.indices.contains($0) ? others[$0].id : nil }
            }
            workspace.moveGroup(id, before: anchor)
        default:
            break
        }
    }

    @ViewBuilder
    private func sessionMenu(_ session: Session) -> some View {
        SessionMenuItems(session: session)
        Button("Restart Session") { workspace.requestRestart(session) }
        Divider()
        Button("Close Session", role: .destructive) {
            workspace.requestClose(session)
        }
    }

    /// `session` is the one the row shows: the first, or in Sidebar and Tabs the most urgent.
    @ViewBuilder
    private func projectMenu(_ project: Project, session: Session?) -> some View {
        Button("Project Settings…") { workspace.editProject(project) }
        Divider()
        Button("New Session") { workspace.addSessionItem(beside: project) }
        Button("New Shell") { workspace.addSessionItem(command: "", beside: project) }
        Menu("Move to Group") {
            Button("None") { workspace.move(project, to: nil) }
                .disabled(project.groupID == nil)
            ForEach(workspace.groups) { group in
                Button(group.name) { workspace.move(project, to: group) }
                    .disabled(project.groupID == group.id)
            }
            Divider()
            Button("New Group…") { workspace.promptForNewGroup(moving: project) }
        }
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: project.path)])
        }
        Toggle("Start When Merlix Opens", isOn: Binding(
            get: { project.startsAtLaunch == true },
            set: { workspace.setStartsAtLaunch(project, $0) }))
        Toggle("Show in Menu Bar", isOn: Binding(
            get: { project.showsInMenuBar == true },
            set: { workspace.setShowsInMenuBar(project, $0) }))
        if let session {
            Divider()
            SessionMenuItems(session: session)
        }
        Divider()
        Button("Remove Project", role: .destructive) { workspace.requestRemoveProject(project) }
    }

    /// New Session and New Shell for a group: pick one of its projects' folders
    /// (the session lands beside it), or another folder imported into the group.
    @ViewBuilder
    private func newSessionMenus(in group: ProjectGroup?) -> some View {
        let projects = workspace.projects(in: group)
        ForEach([("New Session", "claude"), ("New Shell", "")], id: \.0) { title, command in
            Menu(title) {
                ForEach(projects) { project in
                    Button(project.name) { workspace.addSessionItem(command: command, beside: project) }
                }
                if !projects.isEmpty { Divider() }
                Button("Other Folder…") { workspace.addProjectWithPanel(into: group) }
            }
        }
        Divider()
    }

    @ViewBuilder
    private func groupMenu(_ group: ProjectGroup) -> some View {
        newSessionMenus(in: group)
        Button("Add Project…") { workspace.addProjectWithPanel(into: group) }
        Divider()
        Button(group.isCollapsed ? "Expand Group" : "Collapse Group") {
            withAnimation(.smooth(duration: 0.2)) { workspace.toggleCollapsed(group) }
        }
        Button("Rename Group…") { workspace.promptRename(group) }
        Button("New Group…") { workspace.promptForNewGroup() }
        Divider()
        Button("Delete Group", role: .destructive) { workspace.deleteGroup(group) }
    }
}

extension View {
    /// A row that is clicked to select it, read by VoiceOver as one button, selected or not.
    func rowAccessibility(selected: Bool, action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }
}

/// A session's own commands, in its sidebar row's, folder row's and tab's menus.
struct SessionMenuItems: View {
    @Environment(Workspace.self) private var workspace
    let session: Session

    var body: some View {
        Button("Rename Session…") { workspace.promptRename(session) }
        Button(session.unread ? "Mark as Read" : "Mark as Unread") { workspace.toggleUnread(session) }
        Button(session.muted ? "Unmute" : "Mute") { workspace.toggleMuted(session) }
        Button("Copy Link") { DeepLink.copy(session) }
    }
}

private enum DragItem: Equatable {
    case project(UUID)
    /// A project's second or later session.
    case session(UUID)
    case group(UUID)
}

extension DragItem {
    var isGroup: Bool { if case .group = self { true } else { false } }

    var payload: String {
        switch self {
        case .project(let id): "project:\(id.uuidString)"
        case .session(let id): "session:\(id.uuidString)"
        case .group(let id): "group:\(id.uuidString)"
        }
    }

    init?(payload: String) {
        let parts = payload.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return nil }
        switch parts[0] {
        case "project": self = .project(id)
        case "session": self = .session(id)
        case "group": self = .group(id)
        default: return nil
        }
    }
}

private enum DropSpot: Equatable {
    case project(UUID)
    /// A group's label; nil is the "Projects" label of ungrouped projects.
    case header(UUID?)
}

extension UTType {
    /// A sidebar row being dragged. Only Merlix's own views accept it, so
    /// dropping one on a terminal pastes nothing.
    static let merlixItem = UTType(exportedAs: "dev.cardozo.merlix.item")
    /// A tab being dragged; a type of its own, so the sidebar never takes one.
    static let merlixTab = UTType(exportedAs: "dev.cardozo.merlix.tab")
}

extension NSItemProvider {
    /// What is dragged travels with the drag, so a drop never acts on what a
    /// view last saw dragged (a cancelled drag tells it nothing).
    static func merlix(_ type: UTType, payload: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(payload.utf8), nil)
            return nil
        }
        return provider
    }
}

extension DropInfo {
    /// Reads back what `NSItemProvider.merlix` carries, on the main actor.
    func merlixPayload(_ type: UTType, _ receive: @escaping @MainActor @Sendable (String) -> Void) {
        guard let provider = itemProviders(for: [type]).first else { return }
        _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            guard let data, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in receive(text) }
        }
    }
}

private struct DropMark: Equatable {
    let spot: DropSpot
    let before: Bool
}

private struct SidebarDropDelegate: DropDelegate {
    let spot: DropSpot
    let height: CGFloat
    let dragging: DragItem?
    @Binding var mark: DropMark?
    let accepts: (DragItem) -> Bool
    let perform: @MainActor (DragItem, _ before: Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.merlixItem]) && (dragging.map(accepts) ?? true)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard validateDrop(info: info) else { return DropProposal(operation: .forbidden) }
        // Onto a label, a project goes into that group: mark below the label.
        let before = if case .header = spot, dragging?.isGroup == false { false } else { info.location.y < height / 2 }
        mark = DropMark(spot: spot, before: before)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if mark?.spot == spot { mark = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let before = mark?.before ?? (info.location.y < height / 2)
        mark = nil
        guard validateDrop(info: info) else { return false }
        let perform = perform
        info.merlixPayload(.merlixItem) { payload in
            if let item = DragItem(payload: payload) { perform(item, before) }
        }
        return true
    }
}

/// A group's small label, with how many of its sessions need you. On hover it
/// shows a chevron to collapse the group and a "…" menu.
private struct GroupHeader<Menu: View>: View {
    @Environment(Workspace.self) private var workspace
    let title: String
    let projects: [Project]
    /// Nil for the "Projects" label, which does not collapse.
    let collapsed: Bool?
    let toggle: (() -> Void)?
    /// Sidebar and Tabs: count the sessions of the folders whose rows sit under this label.
    var folders = false
    @ViewBuilder let menu: () -> Menu
    @State private var hovering = false
    @Environment(\.sidebarMetrics) private var metrics

    var body: some View {
        let sessions = folders
            ? projects.filter { !workspace.isFolded($0) }.flatMap { workspace.folderSessions($0.path) }
            : projects.flatMap { workspace.sessions(in: $0) }
        let needsYou = sessions.filter { $0.status == .needsYou && !$0.muted }.count
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(.secondary)
            if let collapsed, hovering || collapsed {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
            }
            Spacer()
            // Ends where the rows' status icons end; "…" takes its place on hover, as in rows.
            ZStack(alignment: .trailing) {
                if needsYou > 0 {
                    Text("\(needsYou) needs you")
                        .foregroundStyle(.orange)
                        .padding(.trailing, (SidebarMetrics.statusColumn - metrics.statusIcon) / 2)
                        .opacity(hovering ? 0 : 1)
                }
                MoreButton(visible: hovering, menu: menu)
            }
        }
        .font(.system(size: metrics.smallText, weight: .semibold))
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.top, 12)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .onTapGesture { toggle?() }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(toggle == nil ? [.isHeader] : [.isHeader, .isButton])
        .accessibilityAction(named: collapsed == true ? "Expand" : "Collapse") { toggle?() }
    }
}

/// "…" that opens a menu; kept in the layout while hidden so rows do not shift.
private struct MoreButton<Content: View>: View {
    let visible: Bool
    @ViewBuilder let menu: () -> Content

    var body: some View {
        Menu(content: menu) {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .foregroundStyle(.secondary)
        .fixedSize()
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .help("More")
        .accessibilityLabel("More")
        // The row's context menu offers the same to VoiceOver.
        .accessibilityHidden(!visible)
    }
}

/// A project and its first session's status. On hover, "…" replaces the age
/// and opens the project's menu.
private struct ProjectRow<Menu: View>: View {
    let project: Project
    let session: Session?
    let selected: Bool
    /// Whether any of the row's sessions runs, when that is not just `session`.
    var running: Bool?
    @ViewBuilder let menu: () -> Menu
    @State private var hovering = false
    @Environment(\.sidebarMetrics) private var metrics

    var body: some View {
        HStack(spacing: SidebarMetrics.spacing) {
            ProjectIconView(project: project, size: metrics.projectIcon)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: SidebarMetrics.spacing) {
                    Text(project.name)
                        .fontWeight(session?.unread == true ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let session { ProgramMark(session: session) }
                    if session?.muted == true { MutedMark() }
                    if let session { AgentCount(session: session) }
                }
                if let session { StatusLine(session: session, animated: true) }
            }
            Spacer(minLength: 4)
            // Only working, done and needs-you show; "…" takes the spot on hover.
            ZStack {
                if let session, !hovering {
                    StatusIcon(status: session.status, unread: session.unread, animated: true)
                        .frame(width: metrics.statusIcon, height: metrics.statusIcon)
                }
                MoreButton(visible: hovering, menu: menu)
            }
            .frame(width: SidebarMetrics.statusColumn, height: SidebarMetrics.statusColumn)
        }
        .font(.system(size: metrics.textSize))
        .opacity((running ?? session?.isRunning) == true || selected || hovering ? 1 : SidebarMetrics.dormantOpacity)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: session.map(StatusLine.shows) == true ? metrics.projectRowWithStatus : metrics.projectRow)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.primary.opacity(selected ? SidebarMetrics.selectedFill : hovering ? SidebarMetrics.hoverFill : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(project.displayPath)
    }
}
