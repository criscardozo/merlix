import SwiftUI
import UniformTypeIdentifiers

/// What hiding the sidebar shows: tabs for every session, or the selected
/// session alone. Picked in Settings.
enum HiddenSidebarStyle: String {
    case tabs
    case focus

    static let key = "hiddenSidebarStyle"
}

/// What the sidebar lists while it shows: every session as its own row, or
/// each project once with its sessions as tabs in the card. Picked in Settings.
enum SidebarStyle: String {
    case sessions
    case tabs

    static let key = "sidebarStyle"

    /// The Sidebar and Tabs layout is on: the sidebar shows and lists projects.
    static var projectTabs: Bool {
        let defaults = UserDefaults.merlix
        return defaults.object(forKey: "sidebarVisible") as? Bool ?? true
            && defaults.string(forKey: key) == tabs.rawValue
    }
}

/// Every session as a tab across the title bar, in sidebar order. Drag a tab to
/// reorder; the sidebar follows. Per project, only the selected project's
/// sessions, titled by their own names, with a + for another.
struct SessionTabs: View {
    @Environment(Workspace.self) private var workspace
    var perProject = false
    @State private var dragging: UUID?
    @State private var mark: (id: UUID, before: Bool)?
    @State private var widths: [UUID: CGFloat] = [:]
    @State private var stripWidth: CGFloat = 0

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(perProject ? workspace.tabSessions : workspace.orderedSessions) { session in
                    SessionTab(session: session, selected: session.id == workspace.selectedSessionID, perProject: perProject)
                        .id(session.id)
                        .overlay(alignment: .leading) { line(session.id, before: true) }
                        .overlay(alignment: .trailing) { line(session.id, before: false) }
                        .onTapGesture { workspace.select(session.id) }
                        .rowAccessibility(selected: session.id == workspace.selectedSessionID) { workspace.select(session.id) }
                        .contextMenu { menu(session) }
                        .onDrag {
                            dragging = session.id
                            return .merlix(.merlixTab, payload: session.id.uuidString)
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[session.id] = $0 }
                        .onDrop(of: [.merlixTab], delegate: TabDropDelegate(
                            target: session.id, width: widths[session.id] ?? 110, dragging: dragging, mark: $mark,
                            perform: { id, before in
                                workspace.moveTab(id, nextTo: session.id, before: before)
                                dragging = nil
                            }))
                }
                if perProject { NewTabButton() }
            }
            // Per project the strip is the card header, which is shorter than the title bar.
            .padding(.vertical, perProject ? 3 : 8)
            // The empty space after the tabs is title bar too.
            .frame(minWidth: stripWidth, alignment: .leading)
            .background(TitleBarArea())
        }
        .scrollIndicators(.never)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
        // A tab picked with ⌘1–9, the palette or the sidebar comes into view.
        .onChange(of: workspace.selectedSessionID, initial: true) {
            guard let id = workspace.selectedSessionID else { return }
            withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo(id) }
        }
        }
    }

    @ViewBuilder
    private func menu(_ session: Session) -> some View {
        if let project = workspace.project(for: session) {
            Button("Project Settings…") { workspace.editProject(project) }
            Divider()
        }
        SessionMenuItems(session: session)
        Button("Restart Session") { workspace.requestRestart(session) }
        Divider()
        Button("Close Session", role: .destructive) { workspace.requestClose(session) }
    }

    @ViewBuilder
    private func line(_ id: UUID, before: Bool) -> some View {
        if let mark, mark.id == id, mark.before == before {
            Capsule()
                .fill(Color.accentColor)
                .frame(width: 2)
                .padding(.vertical, 4)
                .offset(x: before ? -2 : 2)
                .allowsHitTesting(false)
        }
    }
}

/// Another session in the selected project, as a tab.
private struct NewTabButton: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        Button {
            workspace.addSessionItem()
        } label: {
            Image(systemName: "plus")
        }
        .buttonStyle(HeaderButtonStyle())
        .shortcutHelp("New Session", .newSession)
        .accessibilityLabel("New Session")
    }
}

private struct SessionTab: View {
    @Environment(Workspace.self) private var workspace
    let session: Session
    let selected: Bool
    var perProject = false
    @State private var hovering = false

    var body: some View {
        let project = workspace.project(for: session)
        HStack(spacing: 6) {
            if perProject {
                ProgramMark(session: session, size: 10)
            } else if let project {
                ProjectIconView(project: project, size: 14)
            }
            Text(title(project))
                .fontWeight(session.unread ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.tail)
            if session.muted { MutedMark() }
            Spacer(minLength: 0)
            ZStack {
                StatusIcon(status: session.status, unread: session.unread)
                    .opacity(hovering ? 0 : 1)
                if hovering {
                    Button {
                        workspace.requestClose(session)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .shortcutHelp("Close Session", .close)
                    .accessibilityLabel("Close Session")
                }
            }
            .frame(width: 13, height: 13)
        }
        .font(.system(size: 12))
        .opacity(session.isRunning || selected ? 1 : SidebarMetrics.dormantOpacity)
        .padding(.horizontal, 10)
        .frame(minWidth: 110, maxWidth: 200)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.primary.opacity(selected ? SidebarMetrics.selectedFill : hovering ? SidebarMetrics.hoverFill : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(project?.displayPath ?? "")
    }

    /// The project's name; later sessions of a project add their own.
    private func title(_ project: Project?) -> String {
        guard !perProject, project != nil else { return session.displayName }
        return workspace.title(of: session)
    }
}

private struct TabDropDelegate: DropDelegate {
    let target: UUID
    let width: CGFloat
    /// Only for the mark; the drop reads the dragged tab from the drag.
    let dragging: UUID?
    @Binding var mark: (id: UUID, before: Bool)?
    let perform: @MainActor (UUID, _ before: Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        dragging != target && info.hasItemsConforming(to: [.merlixTab])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard validateDrop(info: info) else { return DropProposal(operation: .forbidden) }
        // The left half drops before.
        mark = (target, info.location.x < width / 2)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if mark?.id == target { mark = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let before = mark?.before ?? (info.location.x < width / 2)
        mark = nil
        guard validateDrop(info: info) else { return false }
        let perform = perform
        info.merlixPayload(.merlixTab) { payload in
            if let id = UUID(uuidString: payload) { perform(id, before) }
        }
        return true
    }
}

/// A small drawing of each layout for Settings.
struct LayoutPreview: View {
    enum Kind { case sidebar, sidebarTabs, tabs, focus }
    let kind: Kind

    private static let colours: [Color] = [
        Color(red: 0.50, green: 0.35, blue: 0.94), Color(red: 1.00, green: 0.54, blue: 0.36),
        Color(red: 0.00, green: 0.71, blue: 0.85), Color(red: 0.96, green: 0.62, blue: 0.04),
    ]

    var body: some View {
        let hasSidebar = kind == .sidebar || kind == .sidebarTabs
        let hasTabs = kind == .tabs || kind == .sidebarTabs
        let window = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack(alignment: .topLeading) {
            window.fill(.background.secondary)
            HStack(spacing: 0) {
                if hasSidebar {
                    VStack(alignment: .leading, spacing: 5) {
                        dots.padding(.bottom, 4)
                        ForEach(0..<4, id: \.self) { index in
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 2).fill(Self.colours[index]).frame(width: 8, height: 8)
                                Capsule().fill(.secondary.opacity(index == 0 ? 0.7 : 0.35)).frame(width: 26, height: 4)
                            }
                            .padding(3)
                            .background(RoundedRectangle(cornerRadius: 3).fill(.primary.opacity(index == 0 ? 0.1 : 0)))
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .frame(width: 62)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        if !hasSidebar { dots.padding(.trailing, 4) }
                        if hasTabs {
                            // Per project the tabs are one project's sessions: one colour.
                            ForEach(0..<(hasSidebar ? 2 : 3), id: \.self) { index in
                                HStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 1.5).fill(Self.colours[hasSidebar ? 0 : index]).frame(width: 6, height: 6)
                                    Capsule().fill(.white.opacity(index == 0 ? 0.7 : 0.35)).frame(width: hasSidebar ? 10 : 16, height: 3)
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 3).fill(.white.opacity(index == 0 ? 0.15 : 0)))
                            }
                        } else {
                            RoundedRectangle(cornerRadius: 1.5).fill(Self.colours[0]).frame(width: 6, height: 6)
                            Capsule().fill(.white.opacity(0.7)).frame(width: 30, height: 3)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.top, 4)
                    .frame(height: 22)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach([44, 30, 52, 22], id: \.self) { width in
                            Capsule().fill(.white.opacity(0.3)).frame(width: CGFloat(width), height: 3)
                        }
                    }
                    .padding(8)
                    Spacer(minLength: 0)
                }
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: hasSidebar ? 5 : 0, bottomLeadingRadius: hasSidebar ? 5 : 8,
                        bottomTrailingRadius: hasSidebar ? 5 : 8, topTrailingRadius: hasSidebar ? 5 : 8,
                        style: .continuous)
                        .fill(Color(white: 0.12)))
                .padding(hasSidebar ? EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 6) : EdgeInsets())
            }
        }
        .clipShape(window)
        .overlay(window.strokeBorder(.separator))
        .frame(width: 150, height: 98)
    }

    private var dots: some View {
        HStack(spacing: 3) {
            Circle().fill(.red.opacity(0.8))
            Circle().fill(.yellow.opacity(0.8))
            Circle().fill(.green.opacity(0.8))
        }
        .frame(width: 22, height: 6)
    }
}
