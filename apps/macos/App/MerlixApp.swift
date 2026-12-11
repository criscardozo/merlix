import SwiftUI

@main
struct MerlixApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        Self.migratePreferences()
        AlertState.registerDefaults()
        PaneSettings.registerDefaults()
        TrackpadGestures.registerDefaults()
        MenuBarIcon.registerDefaults()
        // Launched from inside Claude Code (`! make run`), Merlix inherits that
        // session's variables, and every Claude started here would think it is a
        // child of it and stop saving transcripts. Shells re-read the user's own
        // CLAUDE_* settings from their rc files.
        let environment = ProcessInfo.processInfo.environment
        if environment["CLAUDECODE"] != nil {
            for key in environment.keys where key.hasPrefix("CLAUDE") {
                unsetenv(key)
            }
        }
    }

    /// The app's identifier changed from dev.cristian.merlix to dev.cardozo.merlix
    /// (2026-10-23). Its preferences are copied over once, so the layout, font
    /// and window size carry across.
    private static func migratePreferences() {
        let defaults = UserDefaults.standard
        let marker = "migratedFromDevCristian"
        guard defaults === UserDefaults.merlix, !defaults.bool(forKey: marker) else { return }
        let old = "dev.cristian.merlix" as CFString
        let keys = CFPreferencesCopyKeyList(old, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = CFPreferencesCopyAppValue(key as CFString, old) {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: marker)
    }

    var body: some Scene {
        Window("Merlix", id: "main") {
            RootView()
                .environment(Workspace.shared)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1320, height: 840)
        .commands { MerlixCommands() }

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appearanceObservation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Workspace.shared.restore()
        Notifier.shared.setUp()
        ScreenCapture.removeOld()
        MenuBarIcon.shared.start()
        GlobalHotKey.shared.start()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Self.appearanceDidChange() }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { DeepLink.open(url) }
    }

    /// ~/.claude/settings.json may have been edited by hand meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) {
        ClaudeHookInstaller.refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reply = terminateReply()
        if reply == .terminateCancel, Workspace.shared.relaunching { Workspace.shared.relaunchCancelled() }
        return reply
    }

    private func terminateReply() -> NSApplication.TerminateReply {
        let unsaved = ProjectFiles.shared.unsavedFiles
        if !unsaved.isEmpty {
            let alert = NSAlert()
            alert.messageText = unsaved.count == 1
                ? "Save changes to “\(unsaved[0].url.lastPathComponent)” before quitting?"
                : "Save changes to \(unsaved.count) files before quitting?"
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don’t Save")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                // A file that could not be saved keeps Merlix open, edits and all.
                for file in unsaved where !file.saveOrAlert() { return .terminateCancel }
            case .alertSecondButtonReturn:
                return .terminateCancel
            default:
                break
            }
        }
        // Restarting when idle was asked for; nothing is working by then.
        guard GhosttyRuntime.shared.needsConfirmQuit, !Workspace.shared.relaunching else { return .terminateNow }
        return QuitCountdown().run() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if Workspace.shared.relaunching { Workspace.shared.prepareRelaunch() }
        Workspace.shared.saveNow()
        ClaudeHooks.shared.removeSettings()
    }

    private static func appearanceDidChange() {
        let runtime = GhosttyRuntime.shared
        runtime.appearanceDidChange()
        for session in Workspace.shared.sessions {
            for surface in session.allSurfaces { surface.setColorScheme(runtime.colorScheme) }
        }
    }
}

struct MerlixCommands: Commands {
    @AppStorage("sidebarVisible", store: .merlix) private var sidebarVisible = true
    @AppStorage(SidebarStyle.key, store: .merlix) private var sidebarStyle = SidebarStyle.sessions.rawValue
    @AppStorage("filesVisible", store: .merlix) private var filesVisible = false
    /// Settings › Shortcuts; read here so the menus change as soon as one is recorded.
    @AppStorage(Shortcuts.key, store: .merlix) private var shortcuts = ""

    private func key(_ action: MenuAction) -> KeyboardShortcut? {
        Shortcuts(shortcuts)[action]?.keyboardShortcut
    }

    // Items whose state depends on the workspace are never disabled: SwiftUI
    // can leave a command's disabled state stale, and a disabled item also
    // swallows its shortcut. Their actions beep when there is nothing to do.
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Merlix") { Self.showAbout() }
        }
        CommandGroup(replacing: .sidebar) {
            Button(sidebarVisible ? "Hide Sidebar" : "Show Sidebar") { sidebarVisible.toggle() }
                .keyboardShortcut(key(.toggleSidebar))
            Button(filesVisible ? "Hide Files" : "Show Files") { filesVisible.toggle() }
                .keyboardShortcut(key(.toggleFiles))
        }
        CommandGroup(replacing: .saveItem) {
            // Not .disabled: which editor has focus is not observed, and a stale
            // disabled item would swallow ⌘S.
            Button("Save File") {
                if let file = CodeEditor.focusedFile ?? ProjectFiles.shared.currentFile, file.isDirty {
                    file.saveOrAlert()
                }
            }
            .keyboardShortcut(key(.saveFile))
            // ⌘W closes the session even when the terminal does not have focus,
            // instead of closing the only window and quitting.
            Button("Close") { Workspace.shared.closeSelectedSession() }
                .keyboardShortcut(key(.close))
        }
        CommandGroup(replacing: .newItem) {
            Button("New Session") { Workspace.shared.addSessionItem() }
                .keyboardShortcut(key(.newSession))
            Button("New Shell") { Workspace.shared.addSessionItem(command: "") }
                .keyboardShortcut(key(.newShell))
            Button(Workspace.shared.reopenTitle ?? "Undo Close Session") {
                if !Workspace.shared.reopenClosed() { NSSound.beep() }
            }
                .keyboardShortcut(key(.undoClose))
            Divider()
            Button("Add Project…") { Workspace.shared.addProjectWithPanel() }
                .keyboardShortcut(key(.addProject))
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find…") { Self.find(.showFindInterface, terminal: "start_search") }
                .keyboardShortcut(key(.findInTerminal))
            Button("Find Next") { Self.find(.nextMatch, terminal: "navigate_search:next") }
                .keyboardShortcut(key(.findNext))
            Button("Find Previous") { Self.find(.previousMatch, terminal: "navigate_search:previous") }
                .keyboardShortcut(key(.findPrevious))
        }
        CommandGroup(after: .sidebar) {
            Button("Command Palette…") { Workspace.shared.togglePalette() }
                .keyboardShortcut(key(.commandPalette))
            Divider()
            Button("Split Right") { Workspace.shared.splitSelected(.right) }
                .keyboardShortcut(key(.splitRight))
            Button("Split Down") { Workspace.shared.splitSelected(.down) }
                .keyboardShortcut(key(.splitDown))
            Button("Split Best Fit") { Workspace.shared.splitSelectedBestFit() }
                .keyboardShortcut(key(.splitBestFit))
            Button("Equalize Splits") { Workspace.shared.selectedSession?.paneHost?.equalize() }
                .keyboardShortcut(key(.equalizeSplits))
            Button(Workspace.shared.selectedSession?.zoomed == true ? "Unzoom Pane" : "Zoom Pane") {
                Workspace.shared.toggleZoomSelected()
            }
                .keyboardShortcut(key(.zoomPane))
        }
        CommandGroup(before: .systemServices) {
            Button("Reload Terminal Settings") { GhosttyRuntime.shared.reloadConfig() }
                .keyboardShortcut(key(.reloadTerminalSettings))
            Button("Open ghostty.conf") { GhosttyRuntime.shared.openOverrides() }
                .keyboardShortcut(key(.openGhosttyConf))
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Merlix Help") { NSWorkspace.shared.open(Self.readme) }
        }
        CommandMenu("Go") {
            Button("Go to Session…") { Workspace.shared.togglePalette(.sessions) }
                .keyboardShortcut(key(.goToSession))
            Divider()
            Button("Previous Session") { Workspace.shared.selectSession(at: -1) }
                .keyboardShortcut(key(.previousSession))
            Button("Next Session") { Workspace.shared.selectSession(at: -2) }
                .keyboardShortcut(key(.nextSession))
            Button("Next Session Needing Attention") { Workspace.shared.selectNextNeedingAttention() }
                .keyboardShortcut(key(.nextNeedingAttention))
            Divider()
            Button("Back") { Workspace.shared.goBack() }
                .keyboardShortcut(key(.back))
            Button("Forward") { Workspace.shared.goForward() }
                .keyboardShortcut(key(.forward))
            Divider()
            // Sidebar and Tabs: ⌘1–9 pick a tab of the selected project, ⌥⌘1–9 a project.
            let projectTabs = sidebarVisible && sidebarStyle == SidebarStyle.tabs.rawValue
            ForEach(1...9, id: \.self) { index in
                Button(projectTabs ? "Tab \(index)" : "Session \(index)") { Workspace.shared.selectSession(at: index) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index)")))
            }
            if projectTabs {
                Divider()
                ForEach(1...9, id: \.self) { index in
                    Button("Project \(index)") { Workspace.shared.selectFolder(at: index) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: [.command, .option])
                }
            }
        }
        CommandMenu("Session") {
            Button("Insert Path…") { Workspace.shared.togglePalette(.paths) }
                .keyboardShortcut(key(.insertPath))
            Button("Capture Screen…") {
                if let session = Workspace.shared.selectedSession { ScreenCapture.capture(into: session) }
            }
                .keyboardShortcut(key(.captureScreen))
            Divider()
            Button("Rename Session…") {
                if let session = Workspace.shared.selectedSession { Workspace.shared.promptRename(session) } else { NSSound.beep() }
            }
                .keyboardShortcut(key(.renameSession))
            Button("Project Settings…") {
                let workspace = Workspace.shared
                if let project = workspace.selectedSession.flatMap(workspace.project(for:)) { workspace.editProject(project) } else { NSSound.beep() }
            }
                .keyboardShortcut(key(.projectSettings))
            Button(Workspace.shared.selectedSession?.unread == true ? "Mark as Read" : "Mark as Unread") {
                if let session = Workspace.shared.selectedSession { Workspace.shared.toggleUnread(session) } else { NSSound.beep() }
            }
                .keyboardShortcut(key(.markUnread))
            Button(Workspace.shared.selectedSession?.muted == true ? "Unmute Session" : "Mute Session") {
                if let session = Workspace.shared.selectedSession { Workspace.shared.toggleMuted(session) } else { NSSound.beep() }
            }
                .keyboardShortcut(key(.mute))
            Button("Copy Link to Session") {
                if let session = Workspace.shared.selectedSession { DeepLink.copy(session) } else { NSSound.beep() }
            }
                .keyboardShortcut(key(.copyLink))
            Divider()
            Button("Restart Session") {
                if let session = Workspace.shared.selectedSession { Workspace.shared.requestRestart(session) }
            }
                .keyboardShortcut(key(.restartSession))
            Button("Restart All Sessions…") { Workspace.shared.restartRunningSessions() }
                .keyboardShortcut(key(.restartAll))
            // Read here rather than in the binding, so the checkmark follows it.
            let armed = Workspace.shared.relaunchArmed
            Toggle("Restart Merlix When Idle", isOn: Binding(
                get: { armed },
                set: { _ in Workspace.shared.toggleRelaunchWhenIdle() }))
                .keyboardShortcut(key(.restartWhenIdle))
        }
    }

    private static let readme = URL(string: "https://github.com/criscardozo/merlix#readme")!

    /// Find in the file editor when it has focus, else in the terminal.
    private static func find(_ action: NSTextFinder.Action, terminal binding: String) {
        if let editor = focusedEditor() {
            let sender = NSMenuItem()
            sender.tag = action.rawValue
            editor.performTextFinderAction(sender)
            return
        }
        Workspace.shared.selectedSession?.activeSurface?.performBinding(binding)
    }

    /// The file editor with focus, also while typing in its own find bar.
    private static func focusedEditor() -> NSTextView? {
        guard let responder = NSApp.keyWindow?.firstResponder as? NSTextView else { return nil }
        if responder.usesFindBar { return responder }
        guard responder.isFieldEditor else { return nil }
        var view = responder.delegate as? NSView
        while let current = view {
            if let scroll = current as? NSScrollView, let text = scroll.documentView as? NSTextView, text.usesFindBar {
                return text
            }
            view = current.superview
        }
        return nil
    }

    private static func showAbout() {
        let credits = NSMutableAttributedString(
            string: "Named after Merlí, a black cat.\nClaude Code sessions in one window, on libghostty.\n\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        credits.append(NSAttributedString(
            string: "github.com/criscardozo/merlix",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .link: URL(string: "https://github.com/criscardozo/merlix")!]))
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centred, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
