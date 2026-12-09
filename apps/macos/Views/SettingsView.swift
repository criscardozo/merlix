import AppKit
import SwiftUI
import UserNotifications

/// ⌘, — sections in a sidebar, as in System Settings, each one scrolling on its own.
struct SettingsView: View {
    @AppStorage("settingsSection", store: .merlix) private var selection = SettingsSection.general

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label {
                    Text(section.sidebarTitle)
                } icon: {
                    SettingsIcon(symbol: section.symbol, color: section.color)
                }
                .tag(section)
            }
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch selection {
                case .general: GeneralPane()
                case .interface: InterfacePane()
                case .terminal: TerminalPane()
                case .alerts: AlertsPane()
                case .capture: CapturePane()
                case .shortcuts: ShortcutsPane()
                case .permissions: PermissionsPane()
                }
            }
            .navigationTitle(selection.title)
        }
        .frame(minWidth: 820, idealWidth: 840, minHeight: 600, idealHeight: 660)
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, interface, terminal, alerts, capture, shortcuts, permissions
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .interface: "Interface"
        case .terminal: "Terminal"
        case .alerts: "Alerts"
        case .capture: "Capture and Previews"
        case .shortcuts: "Shortcuts"
        case .permissions: "Permissions"
        }
    }

    /// Short enough for the sidebar column.
    var sidebarTitle: String { self == .capture ? "Capture" : title }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .interface: "rectangle.split.3x1.fill"
        case .terminal: "terminal.fill"
        case .alerts: "bell.badge.fill"
        case .capture: "camera.fill"
        case .shortcuts: "command"
        case .permissions: "lock.shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: .gray
        case .interface: .blue
        case .terminal: Color(white: 0.2)
        case .alerts: .red
        case .capture: .teal
        case .shortcuts: .indigo
        case .permissions: .green
        }
    }
}

/// A white symbol on a coloured rounded square, like System Settings' sidebar.
private struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Merlix's menu shortcuts, each one recordable or clearable. Ghostty's own
/// keybindings still come first while a terminal has focus.
private struct ShortcutsPane: View {
    @AppStorage(Shortcuts.key, store: .merlix) private var stored = ""
    @State private var query = ""

    var body: some View {
        let shortcuts = Shortcuts(stored)
        let actions = MenuAction.allCases.filter { matches($0.title) || matches($0.menu) }
        let fixed = FixedShortcut.all.filter { matches($0.title) }
        Form {
            Section {
                ThemeSearchField(text: $query, prompt: "Filter by name")
            }
            Section {
                ForEach(actions) { action in
                    row(action, in: shortcuts)
                }
                if actions.isEmpty {
                    Text("No commands match").foregroundStyle(.secondary)
                }
            } header: {
                Text("Menu commands")
            } footer: {
                Text("Keys typed in a terminal go to Ghostty first: a key your Ghostty config binds (⌘D splits, ⌘F finds) does that there whatever the menu says, and terminal keys are set in the Ghostty config, not here.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
            if !fixed.isEmpty {
                Section("Set by macOS and Merlix") {
                    ForEach(fixed) { item in
                        LabeledContent(item.title) {
                            Text(item.label).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Reset All") { stored = "" }
                        .disabled(stored.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: stored) { Shortcuts.refreshMenus() }
    }

    private func matches(_ text: String) -> Bool {
        query.isEmpty || text.localizedStandardContains(query.trimmingCharacters(in: .whitespaces))
    }

    private func row(_ action: MenuAction, in shortcuts: Shortcuts) -> some View {
        let conflicts = shortcuts.conflicts(of: action)
        return LabeledContent {
            HStack(spacing: 6) {
                if shortcuts.isCustom(action) {
                    Button {
                        var updated = shortcuts
                        updated.set(action.defaultCombo, for: action)
                        stored = updated.encoded
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(action.defaultCombo.map { "Back to \($0.label)" } ?? "Back to no shortcut")
                    .accessibilityLabel("Reset to default")
                }
                ShortcutRecorder(combo: shortcuts[action]) { combo in
                    var updated = shortcuts
                    updated.set(combo, for: action)
                    stored = updated.encoded
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                if !conflicts.isEmpty {
                    Label("Also used by \(conflicts.formatted(.list(type: .and)))", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(action.menu + " menu")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// How the window is laid out, each choice shown as a small drawing.
private struct InterfacePane: View {
    @AppStorage("sidebarVisible", store: .merlix) private var sidebarVisible = true
    @AppStorage(HiddenSidebarStyle.key, store: .merlix) private var hiddenStyle = HiddenSidebarStyle.focus.rawValue
    @AppStorage(SidebarStyle.key, store: .merlix) private var sidebarStyle = SidebarStyle.sessions.rawValue
    @AppStorage(PaneSettings.balanceKey, store: .merlix) private var balancePanes = true
    @AppStorage(PaneSettings.highlightKey, store: .merlix) private var highlightPane = true
    @AppStorage(PaneSettings.dimKey, store: .merlix) private var dimPanes = true
    @AppStorage(PaneSettings.dimAmountKey, store: .merlix) private var dimAmount = 0.3
    @AppStorage(SidebarMetrics.textSizeKey, store: .merlix) private var sidebarTextSize = 13.0
    @AppStorage(ProgramMark.visibleKey, store: .merlix) private var showSessionType = false
    @AppStorage(TrackpadGestures.swipeKey, store: .merlix) private var swipeSidebar = true
    @AppStorage(TrackpadGestures.pinchKey, store: .merlix) private var pinchZoom = true

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    layoutOption(.sidebar, title: "Sidebar", caption: "One session, projects at the side")
                    layoutOption(.sidebarTabs, title: "Sidebar and Tabs", caption: "Projects at the side, a tab per session")
                    layoutOption(.tabs, title: "Tabs", caption: "Sidebar hidden, a tab per session")
                    layoutOption(.focus, title: "Focus", caption: "Sidebar hidden, one session")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } header: {
                Text("Layout")
            } footer: {
                Text(Shortcuts.help("The sidebar button", .toggleSidebar) + " switches between the layouts with and without the sidebar chosen here. In Sidebar and Tabs, ⌘1–9 pick a tab and ⌥⌘1–9 a project.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section("Sidebar") {
                LabeledContent("Text size") {
                    HStack(spacing: 8) {
                        Slider(value: $sidebarTextSize, in: SidebarMetrics.textSizes, step: 1) {
                            EmptyView()
                        } minimumValueLabel: {
                            Text("A").font(.system(size: 10))
                        } maximumValueLabel: {
                            Text("A").font(.system(size: 16))
                        }
                        .labelsHidden()
                        Text("\(Int(sidebarTextSize)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                    .frame(maxWidth: 300)
                }
                Toggle("Show session type", isOn: $showSessionType)
                    .help("A mark beside each session's name: an asterisk for Claude Code, >_ for a shell")
            }

            Section {
                Toggle("Balance panes when one opens or closes", isOn: $balancePanes)
                Toggle("Outline the active pane", isOn: $highlightPane)
                Toggle("Dim the other panes", isOn: $dimPanes)
                if dimPanes {
                    LabeledContent("Dimming") {
                        Slider(value: $dimAmount, in: 0.1...0.6)
                            .frame(maxWidth: 260)
                    }
                }
            } header: {
                Text("Panes")
            } footer: {
                Text("Dividers you drag stay where you put them; \(Shortcuts.help("Equalize Splits", .equalizeSplits)) balances them all again. The outline and dimming show while a session has more than one pane.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section {
                Toggle("Swipe sideways to show or hide the sidebar", isOn: $swipeSidebar)
                Toggle("Pinch a pane to zoom it", isOn: $pinchZoom)
            } header: {
                Text("Trackpad")
            } footer: {
                Text("Swipe with two fingers over the sidebar or the bar above the terminal; over the terminal itself, sideways scrolling stays with the terminal. Pinch out to zoom a pane, in to show every pane again.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

        }
        .formStyle(.grouped)
    }

    private var currentLayout: LayoutPreview.Kind {
        if sidebarVisible { return sidebarStyle == SidebarStyle.tabs.rawValue ? .sidebarTabs : .sidebar }
        return hiddenStyle == HiddenSidebarStyle.tabs.rawValue ? .tabs : .focus
    }

    private func layoutOption(_ kind: LayoutPreview.Kind, title: String, caption: String) -> some View {
        let selected = currentLayout == kind
        return Button {
            switch kind {
            case .sidebar: sidebarStyle = SidebarStyle.sessions.rawValue; sidebarVisible = true
            case .sidebarTabs: sidebarStyle = SidebarStyle.tabs.rawValue; sidebarVisible = true
            case .tabs: hiddenStyle = HiddenSidebarStyle.tabs.rawValue; sidebarVisible = false
            case .focus: hiddenStyle = HiddenSidebarStyle.focus.rawValue; sidebarVisible = false
            }
        } label: {
            VStack(spacing: 8) {
                // Four in a row fit the window at four fifths of their size.
                LayoutPreview(kind: kind)
                    .scaleEffect(0.8)
                    .frame(width: 120, height: 78)
                    .padding(5)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(width: 128)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

/// Sessions starting, the menu bar cat and the global shortcut.
private struct GeneralPane: View {
    @AppStorage(Workspace.startAllAtLaunchKey, store: .merlix) private var startAllAtLaunch = false
    @AppStorage(MenuBarIcon.enabledKey, store: .merlix) private var menuBarIcon = true
    @AppStorage(GlobalHotKey.key, store: .merlix) private var globalHotKey = ""

    var body: some View {
        Form {
            Section {
                Toggle("Start every session when Merlix opens", isOn: $startAllAtLaunch)
            } header: {
                Text("Sessions")
            } footer: {
                Text("Otherwise a session starts the first time you open it, unless its project is set to start when Merlix opens.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section {
                Toggle("Show Merlix in the menu bar", isOn: $menuBarIcon)
            } header: {
                Text("Menu bar")
            } footer: {
                Text("The cat lists the sessions of the projects set to Show in Menu Bar (in a project’s menu or its settings), and shows how many of them need you.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section {
                LabeledContent("Show or hide Merlix") {
                    ShortcutRecorder(combo: KeyCombo.decode(globalHotKey)) { combo in
                        globalHotKey = combo?.encoded ?? ""
                    }
                }
                if let failure = GlobalHotKey.shared.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            } header: {
                Text("Global shortcut")
            } footer: {
                Text("Works from any app: it brings Merlix forward, or hides it when it is already in front.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

        }
        .formStyle(.grouped)
    }
}

/// The camera button and preview tabs.
private struct CapturePane: View {
    @AppStorage(ScreenCapture.hidesMerlixKey, store: .merlix) private var captureHidesMerlix = true
    @AppStorage(PreviewPolicy.localhostKey, store: .merlix) private var previewLocalhost = true

    var body: some View {
        Form {
            Section {
                Toggle("Open localhost links in a preview tab", isOn: $previewLocalhost)
            } header: {
                Text("Previews")
            } footer: {
                Text("⌘-click on an address on this Mac (localhost, 127.0.0.1 or [::1]) in a terminal opens it beside the terminal instead of in the browser. HTML, SVG, images and PDFs always open rendered, with their source a click away for HTML and SVG. Previews only go to their own page or project folder; other links open in the browser.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section {
                Toggle("Hide Merlix while capturing", isOn: $captureHidesMerlix)
            } header: {
                Text("Screen capture")
            } footer: {
                Text("The camera button above the terminal captures a region, or a window after pressing Space, and pastes it into the session.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
        }
        .formStyle(.grouped)
    }
}

/// Terminal font and size. They apply to Merlix only, on top of the user's
/// Ghostty config and Merlix's own ghostty.conf.
private struct TerminalPane: View {
    @AppStorage(TerminalSettings.fontFamilyKey, store: .merlix) private var fontFamily = ""
    @AppStorage(TerminalSettings.fontSizeKey, store: .merlix) private var fontSize = 0.0
    /// The theme pickers write their own preferences; a change to the lines reloads.
    @State private var appliedLines = TerminalSettings.configLines
    @State private var themeQuery = ""
    @Environment(\.colorScheme) private var colorScheme

    private let monospaced = TerminalSettings.installedMonospacedFamilies()
    private let ghosttyFont = TerminalSettings.ghosttyFontFamily()
    private let ghosttyTheme = TerminalSettings.ghosttyTheme()
    private let configuredFont = TerminalSettings.configuredFont()

    var body: some View {
        Form {
            Section("Preview") {
                TerminalPreview(
                    family: fontFamily.isEmpty ? configuredFont.family : fontFamily,
                    size: fontSize > 0 ? fontSize : configuredFont.size ?? 13,
                    dark: colorScheme == .dark)
            }

            Section("Font") {
                Picker("Font", selection: choice) {
                    Text(ghosttyFont.map { "Same as Ghostty (\($0))" } ?? "Same as Ghostty").tag("")
                    Divider()
                    ForEach(TerminalSettings.presets.filter(monospaced.contains), id: \.self) { family in
                        Text(family).tag(family)
                    }
                    Divider()
                    Text("Other…").tag(Self.other)
                }
                if choice.wrappedValue == Self.other {
                    Picker("Family", selection: $fontFamily) {
                        ForEach(others, id: \.self) { Text($0).tag($0) }
                    }
                }

                LabeledContent("Size") {
                    HStack {
                        Toggle("Same as Ghostty", isOn: sameSize)
                            .toggleStyle(.checkbox)
                        Spacer()
                        if fontSize > 0 {
                            Stepper(value: $fontSize, in: 9...32, step: 1) {
                                Text("\(Int(fontSize)) pt").monospacedDigit()
                            }
                        }
                    }
                }
            }

            Section {
                ThemeSearchField(text: $themeQuery)
                ThemeRow(title: "Light", key: TerminalSettings.lightThemeKey, dark: false, ghostty: ghosttyTheme.light,
                         query: themeQuery, active: colorScheme == .light)
                ThemeRow(title: "Dark", key: TerminalSettings.darkThemeKey, dark: true, ghostty: ghosttyTheme.dark,
                         query: themeQuery, active: colorScheme == .dark)
            } header: {
                Text("Colours")
            } footer: {
                Text("macOS switches between them with its appearance. Your own themes, in ~/.config/ghostty/themes, come first. A search lists every match in both rows.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
            .task { ThemeLibrary.shared.load() }

            Section {
                LabeledContent("More terminal settings") {
                    Button("Open ghostty.conf") { GhosttyRuntime.shared.openOverrides() }
                }
            } footer: {
                Text("Spacing and everything else Ghostty supports go in Merlix's ghostty.conf. Font, size and colours set here take precedence over it.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
        }
        .formStyle(.grouped)
        .onChange(of: fontFamily) { GhosttyRuntime.shared.reloadConfig() }
        .onChange(of: fontSize) { GhosttyRuntime.shared.reloadConfig() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            if TerminalSettings.configLines != appliedLines {
                appliedLines = TerminalSettings.configLines
                GhosttyRuntime.shared.reloadConfig()
            }
        }
    }

    private static let other = "\u{0}other"

    private var others: [String] {
        monospaced.filter { !TerminalSettings.presets.contains($0) }
    }

    /// The first picker: Ghostty's font, a preset, or "Other…" for the rest.
    private var choice: Binding<String> {
        Binding(
            get: {
                fontFamily.isEmpty || TerminalSettings.presets.contains(fontFamily) ? fontFamily : Self.other
            },
            set: { value in
                if value == Self.other {
                    if TerminalSettings.presets.contains(fontFamily) || fontFamily.isEmpty {
                        fontFamily = others.first ?? ""
                    }
                } else {
                    fontFamily = value
                }
            })
    }

    private var sameSize: Binding<Bool> {
        Binding(
            get: { fontSize == 0 },
            set: { fontSize = $0 ? 0 : 15 })
    }
}

/// A few lines of a terminal in the chosen font and size and the colours on
/// screen now, so a change shows before going back to a session.
private struct TerminalPreview: View {
    let family: String?
    let size: Double
    let dark: Bool

    var body: some View {
        // The live colours, which follow the config files too; the cursor comes from the theme file.
        let colors = GhosttyRuntime.shared.background
        let cursor = ThemeLibrary.shared.theme(named: TerminalSettings.themeName(dark: dark))?.cursorColor ?? colors.foreground
        Text(sample(colors, cursor: cursor))
            .font(font)
            .lineSpacing(size * 0.2)
            .lineLimit(5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: colors.red, green: colors.green, blue: colors.blue)))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12)))
            .padding(.vertical, 2)
            .accessibilityLabel("Terminal preview")
    }

    private var font: Font {
        if let family, NSFont(name: family, size: size) != nil || NSFontManager.shared.availableMembers(ofFontFamily: family) != nil {
            return .custom(family, fixedSize: size)
        }
        return .system(size: size, design: .monospaced)
    }

    private func sample(_ colors: TerminalBackground, cursor: TerminalColor) -> AttributedString {
        func ansi(_ index: Int) -> Color {
            let color = colors.palette.indices.contains(index) ? colors.palette[index] : colors.foreground
            return Color(red: color.red, green: color.green, blue: color.blue)
        }
        let text = Color(red: colors.foreground.red, green: colors.foreground.green, blue: colors.foreground.blue)
        let lines: [[(String, Color)]] = [
            [("~/merlix ", ansi(4)), ("main ", ansi(5)), ("❯ ", ansi(2)), ("git status --short", text)],
            [(" M ", ansi(3)), ("apps/macos/Views/SettingsView.swift", text)],
            [("?? ", ansi(1)), ("notes.md", text), ("  # 0O 1lI {}[] != =>", ansi(8))],
            [("❯ ", ansi(2)), ("make build ", text), ("✓ ", ansi(2)), ("0 warnings", ansi(6))],
            [("❯ ", ansi(2)), ("█", Color(red: cursor.red, green: cursor.green, blue: cursor.blue))],
        ]
        var result = AttributedString()
        for (index, line) in lines.enumerated() {
            for (part, color) in line {
                var run = AttributedString(part)
                run.foregroundColor = color
                result += run
            }
            if index < lines.count - 1 { result += AttributedString("\n") }
        }
        return result
    }
}

/// Filters both rows of theme cards.
private struct ThemeSearchField: View {
    @Binding var text: String
    var prompt = "Search themes"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Clear Search")
            }
        }
    }
}

/// The themes for one appearance as a strip of cards, Ghostty's own choice first.
/// Themes are sorted into light and dark by their background; a search lists
/// every match in both rows, so any theme can go on either side, and the theme
/// picked always shows.
private struct ThemeRow: View {
    let title: String
    let dark: Bool
    let ghostty: String?
    let query: String
    /// macOS is in this appearance, so this row's theme is the one on screen.
    let active: Bool
    @AppStorage private var theme: String
    private var library = ThemeLibrary.shared

    init(title: String, key: String, dark: Bool, ghostty: String?, query: String, active: Bool) {
        self.title = title
        self.dark = dark
        self.ghostty = ghostty
        self.query = query
        self.active = active
        _theme = AppStorage(wrappedValue: "", key, store: .merlix)
    }

    var body: some View {
        let themes = matching
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                if active {
                    Text("In use")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.quaternary))
                }
                Spacer()
                Text(theme.isEmpty ? ghostty ?? "Ghostty's default" : theme)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        if showsGhostty {
                            ThemeCard(
                                preview: library.theme(named: ghostty), title: "Same as Ghostty",
                                help: ghostty.map { "Same as Ghostty (\($0))" } ?? "Same as Ghostty",
                                selected: theme.isEmpty
                            ) { theme = "" }
                                .id("")
                        }
                        ForEach(themes) { preview in
                            ThemeCard(preview: preview, title: preview.name, help: preview.name, selected: theme == preview.name) {
                                theme = preview.name
                            }
                        }
                        if !library.loaded {
                            ProgressView()
                                .controlSize(.small)
                                .frame(height: ThemeCard.swatchSize.height)
                        } else if themes.isEmpty, !showsGhostty {
                            Text("No themes match")
                                .foregroundStyle(.secondary)
                                .frame(height: ThemeCard.swatchSize.height)
                        }
                    }
                    .padding(.top, 3)
                    // Room for the scroller, so it never covers the names.
                    .padding(.bottom, 14)
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.automatic)
                .frame(height: ThemeCard.swatchSize.height + 42)
                .onChange(of: library.loaded, initial: true) {
                    if library.loaded { proxy.scrollTo(theme, anchor: .center) }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var showsGhostty: Bool {
        query.isEmpty || "same as ghostty".localizedStandardContains(query)
            || ghostty?.localizedStandardContains(query) == true
    }

    private var matching: [ThemePreview] {
        library.themes.filter { preview in
            query.isEmpty
                ? preview.isDark == dark || preview.name == theme
                : preview.name.localizedStandardContains(query)
        }
    }
}

/// A theme drawn small: its background, text and cursor, and its colours as dots.
private struct ThemeCard: View {
    let preview: ThemePreview?
    let title: String
    let help: String
    let selected: Bool
    let action: () -> Void

    static let swatchSize = CGSize(width: 112, height: 64)

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                ThemeSwatch(preview: preview)
                    .frame(width: Self.swatchSize.width, height: Self.swatchSize.height)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 1))
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: Self.swatchSize.width, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ThemeSwatch: View {
    let preview: ThemePreview?

    var body: some View {
        let theme = preview ?? ThemePreview(name: "", isUser: false, text: "")
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(theme.background.color)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 2) {
                        Text("Aa")
                            .font(.system(size: 15, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.foreground.color)
                        Rectangle()
                            .fill(theme.cursorColor.color)
                            .frame(width: 8, height: 16)
                    }
                    HStack(spacing: 4) {
                        ForEach(1..<7) { index in
                            Circle()
                                .fill(theme.color(index).color)
                                .frame(width: 8, height: 8)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
            }
    }
}

/// Per state: the sidebar indicator, a macOS notification, the Dock badge and a sound.
private struct AlertsPane: View {
    @AppStorage(AlertSound.volumeKey, store: .merlix) private var volume = 0.6
    @AppStorage(AlertSound.unseenOnlyKey, store: .merlix) private var unseenOnly = true
    @AppStorage(BannerPosition.enabledKey, store: .merlix) private var banners = true
    @AppStorage(BannerPosition.key, store: .merlix) private var bannerPosition = BannerPosition.topTrailing.rawValue
    @AppStorage(BlockedAnimation.key, store: .merlix) private var blockedAnimation = BlockedAnimation.none.rawValue

    var body: some View {
        Form {
            Section {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                    GridRow {
                        Text("State")
                        Text("Indicator").gridColumnAlignment(.center)
                        Text("Notification").gridColumnAlignment(.center)
                        Text("Dock badge").gridColumnAlignment(.center)
                        Text("Sound")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    ForEach(AlertState.allCases) { state in
                        GridRow {
                            HStack(spacing: 8) {
                                AlertStateIcon(state: state)
                                Text(state.title)
                            }
                            AlertCheckbox(key: state.indicatorKey)
                            if state.canNotify {
                                AlertCheckbox(key: state.notificationKey)
                                AlertCheckbox(key: state.badgeKey)
                            } else {
                                Text("–").foregroundStyle(.tertiary)
                                Text("–").foregroundStyle(.tertiary)
                            }
                            AlertSoundPicker(key: state.soundKey)
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("When a session…")
            } footer: {
                Text("Notifications come only for sessions you are not looking at, and need permission (see Permissions). Finished and failed sessions stay in the Dock badge until you look at them. Muted sessions never alert.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section("Sounds") {
                LabeledContent("Volume") {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $volume, in: 0...1) { editing in
                            if !editing { AlertSound.play(AlertState.needsYou.sound.isEmpty ? "Glass" : AlertState.needsYou.sound, preview: true) }
                        }
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 260)
                }
                Toggle("Only for sessions you are not looking at", isOn: $unseenOnly)
            }

            Section {
                Toggle("Show notifications inside the window while Merlix is in front", isOn: $banners)
                Picker("Position", selection: $bannerPosition) {
                    ForEach(BannerPosition.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(!banners)
            } header: {
                Text("In-app notifications")
            } footer: {
                Text("For the states with Notification ticked, a small banner instead of a macOS notification. Click it to go to the session.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }

            Section {
                Picker("Sessions that need you", selection: $blockedAnimation) {
                    ForEach(BlockedAnimation.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } header: {
                Text("Motion")
            } footer: {
                Text("In the sidebar. The message scrolls only when it is too long to fit. Nothing moves while Reduce Motion is on in System Settings › Accessibility › Display.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
        }
        .formStyle(.grouped)
    }
}

/// A state's colour as a round icon, as in the Settings rows.
struct AlertStateIcon: View {
    let state: AlertState
    var size: CGFloat = 20

    var body: some View {
        let (color, symbol): (Color, String) = switch state {
        case .needsYou: (.orange, "hand.raised.fill")
        case .error: (.red, "exclamationmark")
        case .done: (.green, "checkmark")
        case .working: (.blue, "ellipsis")
        }
        Circle()
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

private struct AlertCheckbox: View {
    @AppStorage private var on: Bool

    init(key: String) {
        _on = AppStorage(wrappedValue: false, key, store: .merlix)
    }

    var body: some View {
        Toggle("", isOn: $on)
            .toggleStyle(.checkbox)
            .labelsHidden()
    }
}

/// None or one of macOS's sounds; choosing one plays it.
private struct AlertSoundPicker: View {
    @AppStorage private var sound: String

    init(key: String) {
        _sound = AppStorage(wrappedValue: "", key, store: .merlix)
    }

    var body: some View {
        Picker("Sound", selection: $sound) {
            Text("None").tag("")
            Divider()
            ForEach(AlertSound.names, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        .onChange(of: sound) { AlertSound.play(sound, preview: true) }
    }
}

/// What Merlix may need from macOS, whether it has it, and a way to ask again.
private struct PermissionsPane: View {
    @State private var notifications: UNAuthorizationStatus?
    @State private var hooks = ClaudeHookInstaller.state
    @State private var hookError: String?
    @State private var screenRecording = CGPreflightScreenCaptureAccess()

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack(spacing: 10) {
                        switch hooks {
                        case .installed:
                            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            Button("Remove") { change(ClaudeHookInstaller.uninstall) }
                        case .outdated:
                            Label("Out of date", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                                .help("Installed by an earlier Merlix, so some events (such as subagents) do not reach it")
                            Button("Update") { change(ClaudeHookInstaller.install) }
                            Button("Remove") { change(ClaudeHookInstaller.uninstall) }
                        case .notInstalled:
                            Label("Not installed", systemImage: "circle.dashed").foregroundStyle(.secondary)
                            Button("Install") { change(ClaudeHookInstaller.install) }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude Code hooks")
                        Text("Lets any claude in a Merlix terminal report its status and conversation, including one typed by hand.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Claude Code")
            } footer: {
                Text(hookError ?? "Adds entries to ~/.claude/settings.json, next to your own hooks, after saving a backup beside it. They run ~/.merlix/claude-hook.sh, which does nothing outside Merlix. Remove takes out only Merlix's entries.")
                    .foregroundStyle(hookError == nil ? .secondary : Color.red)
                    .font(.footnote)
            }

            Section {
                LabeledContent {
                    HStack(spacing: 10) {
                        status
                        switch notifications {
                        case .notDetermined:
                            Button("Ask") { Task { await Notifier.shared.requestAuthorization(); await refresh() } }
                        case .denied:
                            Button("Open System Settings") { Notifier.openSystemSettings() }
                        default:
                            EmptyView()
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notifications")
                        Text("Tells you when a session needs you while you are looking at another one.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent {
                    HStack(spacing: 10) {
                        if screenRecording {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Off", systemImage: "circle.dashed").foregroundStyle(.secondary)
                            Button("Open System Settings") {
                                CGRequestScreenCaptureAccess()
                                ScreenCapture.openSystemSettings()
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Screen Recording")
                        Text("Lets the camera button capture other apps' windows.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("macOS")
            } footer: {
                Text("macOS asks only once. After that, changes are made in System Settings.")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch notifications {
        case .authorized, .provisional, .ephemeral:
            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .denied:
            Label("Off", systemImage: "xmark.circle.fill").foregroundStyle(.red)
        case .notDetermined:
            Label("Not asked yet", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        default:
            ProgressView().controlSize(.small)
        }
    }

    private func change(_ action: () throws -> Void) {
        do {
            try action()
            hookError = nil
        } catch {
            hookError = error.localizedDescription
        }
        hooks = ClaudeHookInstaller.state
    }

    private func refresh() async {
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        hooks = ClaudeHookInstaller.state
        screenRecording = CGPreflightScreenCaptureAccess()
    }
}

/// What Settings stores, and the Ghostty config lines it turns into.
enum TerminalSettings {
    static let fontFamilyKey = "terminalFontFamily"
    static let fontSizeKey = "terminalFontSize"
    static let lightThemeKey = "terminalThemeLight"
    static let darkThemeKey = "terminalThemeDark"

    static let presets = ["Hack", "JetBrains Mono NL", "JetBrains Mono", "Menlo"]

    /// Ghostty config lines for the current choices; empty when nothing is set.
    static var configLines: String {
        let defaults = UserDefaults.merlix
        var lines: [String] = []
        if let family = defaults.string(forKey: fontFamilyKey), !family.isEmpty {
            // font-family is a fallback list; reset it so this one replaces it.
            lines += ["font-family = \"\"", "font-family = \"\(family)\""]
        }
        let size = defaults.double(forKey: fontSizeKey)
        if size > 0 { lines.append("font-size = \(Int(size))") }
        // Ghostty wants both sides in one value; a side left alone keeps the
        // theme the config files give it.
        let light = defaults.string(forKey: lightThemeKey).flatMap { $0.isEmpty ? nil : $0 }
        let dark = defaults.string(forKey: darkThemeKey).flatMap { $0.isEmpty ? nil : $0 }
        if light != nil || dark != nil {
            let current = configuredTheme()
            let pair = (light ?? current.light, dark ?? current.dark)
            switch pair {
            case let (light?, dark?): lines.append("theme = light:\(light),dark:\(dark)")
            case let (light?, nil): lines.append("theme = \(light)")
            case let (nil, dark?): lines.append("theme = \(dark)")
            default: break
            }
        }
        return lines.joined(separator: "\n")
    }

    static func installedMonospacedFamilies() -> [String] {
        let manager = NSFontManager.shared
        return manager.availableFontFamilies.filter { family in
            guard let name = manager.availableMembers(ofFontFamily: family)?.first?.first as? String else { return false }
            return NSFont(name: name, size: 12)?.isFixedPitch == true
        }
    }

    /// The last font-family in Ghostty's config files, to name the default.
    static func ghosttyFontFamily() -> String? {
        lastValue(of: "font-family", in: ghosttyConfigFiles)
    }

    /// The light and dark themes Ghostty's own config files set.
    static func ghosttyTheme() -> (light: String?, dark: String?) {
        parseTheme(lastValue(of: "theme", in: ghosttyConfigFiles))
    }

    /// The themes before Settings applies: Ghostty's files, then Merlix's ghostty.conf.
    private static func configuredTheme() -> (light: String?, dark: String?) {
        parseTheme(lastValue(of: "theme", in: ghosttyConfigFiles + [GhosttyRuntime.overridesURL]))
    }

    /// `light:A,dark:B`, or one theme for both.
    private static func parseTheme(_ value: String?) -> (light: String?, dark: String?) {
        guard let value else { return (nil, nil) }
        var light: String?
        var dark: String?
        for part in value.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if part.hasPrefix("light:") { light = String(part.dropFirst(6)) }
            else if part.hasPrefix("dark:") { dark = String(part.dropFirst(5)) }
        }
        return light == nil && dark == nil ? (value, value) : (light, dark)
    }

    /// Ghostty's config files in the order it loads them (XDG first, then
    /// Application Support, which wins).
    private static var ghosttyConfigFiles: [URL] {
        let support = URL.applicationSupportDirectory.appending(path: "com.mitchellh.ghostty", directoryHint: .isDirectory)
        return [xdgConfig.appending(path: "ghostty"), support].flatMap { [$0.appending(path: "config"), $0.appending(path: "config.ghostty")] }
    }

    private static var xdgConfig: URL {
        ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.homeDirectory.appending(path: ".config", directoryHint: .isDirectory)
    }

    private static func lastValue(of key: String, in files: [URL]) -> String? {
        let text = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        return text.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0] == key else { return nil }
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            return value.isEmpty ? nil : value
        }.last
    }

    /// The font the terminal uses before Settings: Ghostty's files, then Merlix's ghostty.conf.
    static func configuredFont() -> (family: String?, size: Double?) {
        let files = ghosttyConfigFiles + [GhosttyRuntime.overridesURL]
        return (lastValue(of: "font-family", in: files), lastValue(of: "font-size", in: files).flatMap(Double.init))
    }

    /// The theme in use for one appearance: the one picked here, else the config files'.
    static func themeName(dark: Bool) -> String? {
        let picked = UserDefaults.merlix.string(forKey: dark ? darkThemeKey : lightThemeKey) ?? ""
        if !picked.isEmpty { return picked }
        let configured = configuredTheme()
        return dark ? configured.dark : configured.light
    }

    /// ~/.config/ghostty/themes, where Ghostty looks for the user's own themes.
    static var userThemesFolder: URL? {
        xdgConfig.appending(path: "ghostty/themes", directoryHint: .isDirectory)
    }

    /// The themes that come with Ghostty, in the app's resources.
    static var bundledThemesFolder: URL? {
        Bundle.main.resourceURL?.appending(path: "ghostty/themes", directoryHint: .isDirectory)
    }

    nonisolated static func themes(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.resolvingSymlinksInPath().path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
