import SwiftUI

/// Height of the strip that holds the traffic lights. The sidebar's top bar and
/// the card header both line up with it.
let titleBarHeight: CGFloat = 52
/// Where controls can start to the right of the traffic lights.
let trafficLightsWidth: CGFloat = 80

struct RootView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.openSettings) private var openSettings
    @AppStorage("sidebarVisible", store: .merlix) private var sidebarVisible = true
    @AppStorage("sidebarWidth", store: .merlix) private var sidebarWidth = 260.0
    @AppStorage(HiddenSidebarStyle.key, store: .merlix) private var hiddenStyle = HiddenSidebarStyle.focus.rawValue
    @AppStorage(SidebarStyle.key, store: .merlix) private var sidebarStyle = SidebarStyle.sessions.rawValue
    @AppStorage("filesVisible", store: .merlix) private var filesVisible = false
    @AppStorage("filesWidth", store: .merlix) private var filesWidth = 440.0
    /// Full screen hides the traffic lights, and their gap goes with them.
    @State private var fullScreen = false

    private var leadingInset: CGFloat { fullScreen ? 12 : trafficLightsWidth }
    @State private var windowWidth: CGFloat = 0

    // The terminal keeps at least this much room; the panels give way, files first,
    // and get their own widths back when the window grows again.
    private static let cardMinimum: CGFloat = 320
    private static let sidebarMinimum: CGFloat = 180
    private static let filesMinimum: CGFloat = 240

    private var shownFilesWidth: CGFloat {
        let room = windowWidth - Self.cardMinimum - (sidebarVisible ? Self.sidebarMinimum : 0)
        return windowWidth > 0 ? max(Self.filesMinimum, min(filesWidth, room)) : filesWidth
    }

    private var shownSidebarWidth: CGFloat {
        let room = windowWidth - Self.cardMinimum - (filesVisible ? shownFilesWidth : 0)
        return windowWidth > 0 ? max(Self.sidebarMinimum, min(sidebarWidth, room)) : sidebarWidth
    }

    /// Room for the panels on show at their narrowest, beside the terminal.
    private var minimumWidth: CGFloat {
        Self.cardMinimum + (sidebarVisible ? Self.sidebarMinimum : 0) + (filesVisible ? Self.filesMinimum : 0)
    }

    /// Sidebar and Tabs: projects in the sidebar, the selected one's sessions as tabs.
    private var projectTabs: Bool { sidebarVisible && sidebarStyle == SidebarStyle.tabs.rawValue }

    var body: some View {
        @Bindable var workspace = workspace
        HStack(spacing: 0) {
            if sidebarVisible {
                SidebarView()
                    .frame(width: shownSidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    // Above the card, so the usage hover card can overhang it.
                    .zIndex(1)
            }
            // Without the sidebar the card fills the window and its header
            // becomes the title bar.
            DetailCard(
                flush: !sidebarVisible, tabs: !sidebarVisible && hiddenStyle == HiddenSidebarStyle.tabs.rawValue,
                projectTabs: projectTabs, leadingInset: leadingInset)
                .padding(sidebarVisible ? EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: filesVisible ? 0 : 8) : EdgeInsets())
            if filesVisible {
                FilesPanel()
                    .frame(width: shownFilesWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if filesVisible {
                SidebarResizeHandle(width: Binding(get: { shownFilesWidth }, set: { filesWidth = $0 }), range: 300...900, standard: 440, growsLeftward: true)
                    .padding(.top, titleBarHeight)
                    .offset(x: -shownFilesWidth + 5)
            }
        }
        .animation(.smooth(duration: 0.25), value: filesVisible)
        .overlay(alignment: .topLeading) {
            // Always beside the traffic lights, whether or not the sidebar shows.
            HStack(spacing: 2) {
                SidebarToggle()
                if !sidebarVisible { NewSessionMenu() }
            }
            .padding(.leading, leadingInset)
            .frame(height: titleBarHeight)
        }
        .overlay(alignment: .topLeading) {
            // Above the card, so the whole gap between sidebar and card grabs.
            if sidebarVisible {
                SidebarResizeHandle(width: Binding(get: { shownSidebarWidth }, set: { sidebarWidth = $0 }), standard: 260)
                    .padding(.top, titleBarHeight)
                    .offset(x: shownSidebarWidth - 5)
            }
        }
        .animation(.smooth(duration: 0.25), value: sidebarVisible)
        .overlay { BannerLayer() }
        .overlay(alignment: .top) { PaletteLayer() }
        .background { WindowTint() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .frame(minWidth: minimumWidth, minHeight: 360)
        // Everything here is drawn over the theme's tint, so text, materials and
        // controls take their light or dark look from the theme, not from macOS.
        .preferredColorScheme(GhosttyRuntime.shared.background.isDark ? .dark : .light)
        .ignoresSafeArea()
        // A fixed title: setting it lays the title bar out again, and Claude's
        // spinner would do that several times a second, undoing the traffic
        // light position.
        .navigationTitle("Merlix")
        .background(WindowConfigurator())
        .onChange(of: workspace.settingsRequest) { openSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in fullScreen = false }
        // The Project 1–9 menu items come and go with the layout.
        .onChange(of: projectTabs) { Shortcuts.refreshMenus() }
        // Files follow the selected project even with the panel closed: its tabs live in the card.
        .task(id: workspace.selectedSession.flatMap { workspace.project(for: $0) }?.path) {
            ProjectFiles.shared.show(workspace.selectedSession.flatMap { workspace.project(for: $0) }?.path)
        }
        .sheet(item: $workspace.projectDraft) { draft in
            ProjectSheet(draft: draft)
        }
        .sheet(item: $workspace.newGroupPrompt) { prompt in
            NewGroupSheet { name in createGroup(named: name, moving: prompt.projectID) }
        }
        .sheet(item: $workspace.namePrompt) { prompt in
            NameSheet(
                title: prompt.title, confirm: "Rename", initial: prompt.initial, allowsEmpty: prompt.allowsEmpty,
                note: prompt.note, create: prompt.apply)
        }
    }

    private func createGroup(named name: String, moving projectID: UUID?) {
        let group = workspace.addGroup(named: name)
        if let projectID, let project = workspace.projects.first(where: { $0.id == projectID }) {
            workspace.move(project, to: group)
        }
    }
}

/// Dims the window behind the command palette; a click outside closes it.
private struct PaletteLayer: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        if workspace.paletteVisible {
            ZStack(alignment: .top) {
                Color.black.opacity(0.15)
                    .contentShape(Rectangle())
                    .onTapGesture { workspace.closePalette() }
                CommandPalette(mode: workspace.paletteMode)
                    // A fresh query when switching between ⌘P, ⇧⌘P and ⌃⌘I.
                    .id(workspace.paletteMode)
                    .padding(.top, 90)
            }
            .transition(.opacity)
        }
    }
}

/// The selected session as a rounded card on the sidebar material: a header with
/// its name, folder and status, then the terminal.
private struct DetailCard: View {
    @Environment(Workspace.self) private var workspace
    let flush: Bool
    /// The header is a strip of tabs, one per session.
    let tabs: Bool
    /// The header is a strip of tabs, one per session of the selected project.
    let projectTabs: Bool
    /// Where the strip's controls start beside the traffic lights.
    let leadingInset: CGFloat

    var body: some View {
        let background = GhosttyRuntime.shared.background
        let fill = Color(red: background.red, green: background.green, blue: background.blue)
            .opacity(background.opacity)
        let shape = RoundedRectangle(cornerRadius: flush ? 0 : 10, style: .continuous)
        let root = workspace.selectedSession.flatMap { workspace.project(for: $0) }?.path
        let files = ProjectFiles.shared

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if tabs {
                    SessionTabs()
                } else if projectTabs {
                    SessionTabs(perProject: true)
                    if let session = workspace.selectedSession { TabDetails(session: session) }
                } else {
                    CardHeader(session: workspace.selectedSession)
                }
                if let file = root.flatMap(files.activeFile(in:)) {
                    if file.preview != nil { PreviewControls(file: file) }
                } else if let session = workspace.selectedSession {
                    PaneControls(session: session)
                }
                if workspace.relaunchArmed { RelaunchIndicator() }
                CaptureButton()
                FilesToggle()
                    .padding(.trailing, 10)
            }
                // Flush, the header is the title bar: leave room for the traffic lights and controls.
                .padding(.leading, flush ? leadingInset + 56 : 0)
                .frame(height: flush ? titleBarHeight : titleBarHeight - 16)
                // The whole strip is the title bar, also beside the traffic lights and the tabs.
                .titleBarStrip()
                .background(fill)
            Rectangle()
                .fill(.separator)
                .frame(height: 1)
            if let root, !(files.tabs[root] ?? []).isEmpty {
                FileTabStrip(root: root)
                    .frame(height: 30)
                    .background(fill)
                Rectangle()
                    .fill(.separator)
                    .frame(height: 1)
            }
            if let root, let file = files.activeFile(in: root) {
                VStack(spacing: 0) {
                    if file.changedOnDisk || file.deletedOnDisk { ChangedOnDiskBar(file: file) }
                    if file.preview != nil, !file.showsSource {
                        PreviewView(file: file, root: root, revision: file.previewRevision)
                            // Each tab its own web view, not one reused for whichever tab is on show.
                            .id(ObjectIdentifier(file))
                    } else {
                        CodeEditor(file: file, background: background, lineNumbers: true)
                    }
                }
                .background(fill)
            } else if let session = workspace.selectedSession {
                TerminalHost(session: session, generation: session.generation)
                    .overlay(alignment: .topTrailing) {
                        if let search = session.search {
                            FindBar(session: session, search: search)
                                .padding(10)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .animation(.smooth(duration: 0.18), value: session.search == nil)
            } else {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(fill)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(flush ? 0 : 0.08)))
        .shadow(color: .black.opacity(flush ? 0 : 0.25), radius: 8, y: 2)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            VStack(spacing: 14) {
                CatFace()
                    .frame(width: 92, height: 92)
                    // As faint as the system symbol it replaces.
                    .opacity(0.45)
                Text(workspace.projects.isEmpty ? "No projects" : "No session open")
            }
        } description: {
            Text(workspace.projects.isEmpty
                ? "Add a project folder to start a Claude Code session in it."
                : "Choose a session, or start a new one in \(newSessionTarget?.name ?? "a project").")
        } actions: {
            if workspace.projects.isEmpty {
                Button("Add Project…") { workspace.addProjectWithPanel() }
                    .buttonStyle(.glassProminent)
            } else {
                Button("New Session") { workspace.addSessionItem() }
                    .buttonStyle(.glassProminent)
            }
        }
    }

    /// Where New Session starts one with nothing selected.
    private var newSessionTarget: Project? {
        workspace.selectedSession.flatMap { workspace.project(for: $0) } ?? workspace.orderedProjects.first
    }
}

private struct CardHeader: View {
    @Environment(Workspace.self) private var workspace
    let session: Session?

    var body: some View {
        HStack(spacing: 8) {
            if let session, let project = workspace.project(for: session) {
                // The labels let clicks through to the strip, so a double-click on them works like on a title.
                Group {
                    ProjectIconView(project: project, size: 16)
                    // The names keep their room; the folder gives way first.
                    Text(project.name)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .layoutPriority(2)
                    // Further sessions of a project are told apart by their own name.
                    if workspace.sessions(in: project).first?.id != session.id {
                        Text(session.displayName)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                .allowsHitTesting(false)
                ProgramMark(session: session, size: 10)
                Text(project.displayPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .allowsHitTesting(false)
                Spacer(minLength: 12)
                AgentCount(session: session, size: 12)
                if let context = session.context, session.transcriptPath != nil {
                    ContextMeter(usage: context)
                }
                StatusSummary(session: session)
            } else {
                Spacer()
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
    }
}

/// What the card header shows beside the title, for the selected tab: its
/// subagents and how full its context is. The tab itself shows the status.
private struct TabDetails: View {
    let session: Session

    var body: some View {
        HStack(spacing: 8) {
            AgentCount(session: session, size: 12)
            if let context = session.context, session.transcriptPath != nil {
                ContextMeter(usage: context)
            }
        }
        .padding(.horizontal, 8)
    }
}

/// Faint buttons for a preview tab: its source (HTML and SVG), reload, and
/// opening it outside Merlix.
private struct PreviewControls: View {
    let file: EditedFile

    var body: some View {
        HStack(spacing: 0) {
            if file.preview == .document {
                PaneButton(
                    symbol: file.showsSource ? "eye" : "chevron.left.forwardslash.chevron.right",
                    label: file.showsSource ? "Show Preview" : "Show Source"
                ) { file.showsSource.toggle() }
            }
            if !file.showsSource {
                PaneButton(symbol: "arrow.clockwise", label: "Reload Preview") { file.reloadPreview() }
            }
            PaneButton(symbol: "arrow.up.forward.app", label: file.preview == .page ? "Open in Browser" : "Open in Default App") {
                NSWorkspace.shared.open(file.url)
            }
        }
        .padding(.trailing, 6)
    }
}

/// Faint buttons for the selected session's panes: split right and down, and
/// with more than one pane, zoom and close the active one.
private struct PaneControls: View {
    @Environment(Workspace.self) private var workspace
    let session: Session

    var body: some View {
        HStack(spacing: 0) {
            PaneButton(symbol: "square.split.2x1", label: "Split Right", action: .splitRight) { workspace.splitSelected(.right) }
            PaneButton(symbol: "square.split.1x2", label: "Split Down", action: .splitDown) { workspace.splitSelected(.down) }
            if session.paneCount > 1 {
                PaneButton(
                    symbol: session.zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    label: session.zoomed ? "Unzoom Pane" : "Zoom Pane", action: .zoomPane
                ) { workspace.toggleZoomSelected() }
                // The first pane runs the session, so closing it closes the session, as ⌘W does.
                PaneButton(symbol: "xmark", label: "Close Pane", action: .close) { workspace.closeSelectedSession() }
            }
        }
        .padding(.trailing, 6)
    }
}

private struct PaneButtonHelp: ViewModifier {
    let label: String
    let action: MenuAction?

    func body(content: Content) -> some View {
        if let action { content.shortcutHelp(label, action) } else { content.help(label) }
    }
}

private struct PaneButton: View {
    let symbol: String
    let label: String
    /// Whose shortcut the tooltip names.
    var action: MenuAction?
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Image(systemName: symbol)
        }
        .buttonStyle(HeaderButtonStyle(faint: true))
        .modifier(PaneButtonHelp(label: label, action: action))
        .accessibilityLabel(label)
    }
}

/// How full Claude's context window is: a thin bar and the percentage, orange
/// once it is nearly full.
private struct ContextMeter: View {
    let usage: ContextUsage

    var body: some View {
        let percent = Int((usage.fraction * 100).rounded())
        let colour: AnyShapeStyle = usage.fraction >= 0.8 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)
        HStack(spacing: 5) {
            Capsule()
                .fill(.quaternary)
                .frame(width: 26, height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(colour)
                        .frame(width: max(2, 26 * usage.fraction))
                }
            Text("\(percent)%")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(colour)
        }
        .padding(.trailing, 4)
        .help("Context: \(usage.used.formatted()) of \(usage.window.formatted()) tokens (\(percent)%), at Claude’s last reply (\(usage.model))")
        .accessibilityElement()
        .accessibilityLabel("Context \(percent)% full")
    }
}

/// "Working", "Done", "Error" or "Needs you" on the right of the card header.
private struct StatusSummary: View {
    let session: Session

    var body: some View {
        let label: String? = switch session.status {
        case .working: "Working"
        case .needsYou: session.statusKind ?? "Needs you"
        case .done: "Done"
        case .error: session.statusKind ?? "Error"
        case .idle: nil
        }
        let style: AnyShapeStyle = switch session.status {
        case .needsYou: AnyShapeStyle(.orange)
        case .error: AnyShapeStyle(.red)
        default: AnyShapeStyle(.secondary)
        }
        if let label {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(style)
                .lineLimit(1)
                .help(session.statusMessage ?? "")
        }
    }
}

/// Shows or hides the sidebar; sits beside the traffic lights.
struct SidebarToggle: View {
    @AppStorage("sidebarVisible", store: .merlix) private var sidebarVisible = true

    var body: some View {
        Button {
            sidebarVisible.toggle()
        } label: {
            Image(systemName: "sidebar.left")
        }
        .buttonStyle(HeaderButtonStyle())
        .shortcutHelp(sidebarVisible ? "Hide Sidebar" : "Show Sidebar", .toggleSidebar)
        .accessibilityLabel(sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
    }
}

/// "+": choose between a new session, a new group or importing a project.
struct NewSessionMenu: View {
    var body: some View {
        Menu {
            AddMenuItems()
        } label: {
            Image(systemName: "plus")
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(HeaderButtonStyle())
        .fixedSize()
        .shortcutHelp("New Session, Group or Project", .newSession)
        .accessibilityLabel("New Session, Group or Project")
    }
}

/// The + menu, also the sidebar's right-click menu.
struct AddMenuItems: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        Button("New Session") { workspace.addSessionItem() }
            .disabled(workspace.projects.isEmpty)
        Button("New Shell") { workspace.addSessionItem(command: "") }
            .disabled(workspace.projects.isEmpty)
        Divider()
        Button("New Group…") { workspace.promptForNewGroup() }
        Button("Add Project…") { workspace.addProjectWithPanel() }
    }
}

/// Shows that Merlix restarts once no session is working; a click cancels it.
private struct RelaunchIndicator: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        Button {
            workspace.toggleRelaunchWhenIdle()
        } label: {
            Label("Restarts when idle", systemImage: "arrow.trianglehead.2.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(.tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .padding(.trailing, 6)
        .help("Merlix restarts as soon as no session is working. Click to cancel.")
    }
}

/// Captures a region or window and pastes it into the selected session.
struct CaptureButton: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        Button {
            if let session = workspace.selectedSession { ScreenCapture.capture(into: session) }
        } label: {
            Image(systemName: "camera.viewfinder")
        }
        .buttonStyle(HeaderButtonStyle())
        .disabled(workspace.selectedSession == nil)
        .shortcutHelp("Capture a region or window into this session", .captureScreen)
        .accessibilityLabel("Capture Screen")
    }
}

/// Shows or hides the files panel on the right.
struct FilesToggle: View {
    @AppStorage("filesVisible", store: .merlix) private var filesVisible = false

    var body: some View {
        Button {
            filesVisible.toggle()
        } label: {
            Image(systemName: "sidebar.right")
        }
        .buttonStyle(HeaderButtonStyle(on: filesVisible))
        .shortcutHelp(filesVisible ? "Hide Files" : "Show Files", .toggleFiles)
        .accessibilityLabel(filesVisible ? "Hide Files" : "Show Files")
    }
}

/// The small symbol buttons in the title strips and headers: one size, colour
/// and hover for all. Faint ones (pane and preview controls) brighten on hover.
struct HeaderButtonStyle: ButtonStyle {
    var faint = false
    /// A toggle that is on, such as the files panel while it shows.
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, faint: faint, on: on)
    }

    private struct Label: View {
        let configuration: Configuration
        let faint: Bool
        let on: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let active = enabled && (hovering || configuration.isPressed)
            configuration.label
                .font(.system(size: 13))
                .frame(width: 26, height: 24)
                .foregroundStyle(active || on ? AnyShapeStyle(.primary) : faint ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.primary.opacity(configuration.isPressed ? 0.12 : active ? 0.07 : 0)))
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A thin strip on the sidebar's trailing edge that resizes it.
private struct SidebarResizeHandle: View {
    @Binding var width: Double
    var range: ClosedRange<Double> = 200...420
    /// The width a double-click goes back to.
    let standard: Double
    /// For a panel on the right, dragging left makes it wider.
    var growsLeftward = false
    @State private var startWidth: Double?

    var body: some View {
        Color.clear
            .frame(width: 10)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // Not push/pop on hover: hiding the panel under the pointer would leave the cursor stuck.
            .pointerStyle(.columnResize)
            .onTapGesture(count: 2) { withAnimation(.smooth(duration: 0.2)) { width = standard } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = startWidth ?? width
                        startWidth = start
                        let delta = growsLeftward ? -value.translation.width : value.translation.width
                        width = min(range.upperBound, max(range.lowerBound, start + delta))
                    }
                    .onEnded { _ in startWidth = nil })
    }
}

/// The terminal theme's background over the window's vibrancy, so the sidebar
/// and the frame around the card match the terminal instead of the system grey.
/// A touch of the theme's text colour sets the frame apart from the card.
private struct WindowTint: View {
    var body: some View {
        let background = GhosttyRuntime.shared.background
        let text = background.foreground
        let mix = 0.05
        ZStack {
            SidebarMaterial()
            Color(
                red: background.red * (1 - mix) + text.red * mix,
                green: background.green * (1 - mix) + text.green * mix,
                blue: background.blue * (1 - mix) + text.blue * mix)
                .opacity(0.9 * background.opacity)
        }
    }
}

/// Behind-window vibrancy across the whole window: the sidebar and the frame
/// around the card show the desktop through it.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
