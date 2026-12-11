import Foundation
import Observation

struct Project: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var path: String
    var groupID: UUID?
    /// An image the user picked, copied into Application Support. Nil means
    /// find one in the folder or on GitHub.
    var iconFile: String?
    /// Show the initial even when the folder or GitHub has an icon.
    var usesInitials: Bool?
    /// Start its sessions when Merlix opens instead of the first time they are shown.
    var startsAtLaunch: Bool?
    /// List its sessions in the menu bar cat's menu and count them beside the cat.
    var showsInMenuBar: Bool?

    var displayPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// A label in the sidebar that projects sit under.
struct ProjectGroup: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    /// Optional so workspaces saved before collapsing existed still load.
    var collapsed: Bool?

    var isCollapsed: Bool { collapsed ?? false }
}

enum SessionStatus: String, Codable {
    /// Started, nothing reported yet, or the user already dealt with it.
    case idle
    /// Claude Code is running a turn (terminal progress report active).
    case working
    /// Claude Code asked for permission or input.
    case needsYou
    /// The last turn finished.
    case done
    /// The last turn ended on an error (an API error, or a failed progress report).
    case error
}

@Observable
final class Session: Identifiable {
    let id: UUID
    var projectID: UUID
    /// Name given by the user. Empty means "derive it from the terminal title".
    var name: String
    /// What gets typed into the shell on start. Empty opens a plain shell.
    let command: String

    var title: String?
    var pwd: String?
    var status: SessionStatus = .idle
    /// While it needs you or stopped on an error: why ("Wants to run a command",
    /// "Hit the rate limit") and about what (the command, Claude's error text).
    var statusKind: String?
    var statusMessage: String?
    /// Subagents running for this conversation, by id. A set, since Claude also
    /// reports a start when a subagent resumes.
    var agents: Set<String> = []
    /// A permission request not yet confirmed as a waiting dialog, and what the
    /// session showed before it (see `Workspace.handle`).
    @ObservationIgnored var pendingPermission: PendingPermission?
    /// How full Claude's context window is, from the transcript's last reply.
    var context: ContextUsage?
    @ObservationIgnored var contextReading = false
    @ObservationIgnored var contextStale = false
    /// Something happened the user has not looked at yet.
    var unread = false
    /// No notifications and not counted in the Dock badge.
    var muted = false
    var lastActivity: Date
    var isRunning = false
    /// Claude Code's own session, learnt from its hooks; used to resume it.
    var claudeSessionID: String?
    var transcriptPath: String?
    /// Where Claude runs when it was started by hand in a shell session, so a
    /// restart can go back there and resume it.
    var claudeDirectory: String?
    @ObservationIgnored var lastTranscriptScan: Date?
    /// Claude's title has shown in this run; a shell title after it means Claude exited.
    @ObservationIgnored var handClaudeRunning = false
    /// Hooks reported for this terminal, so they decide the status instead of
    /// the terminal's progress reports and notifications.
    var hooksActive = false
    /// SessionStart reached Merlix (global hooks), so it alone says which
    /// conversation the terminal runs; a `claude -p` run from inside it or
    /// in a split reports with the same terminal id and must not take over.
    @ObservationIgnored var sessionStartSeen = false

    /// Bumped when the session is restarted, so the window shows the new terminal.
    var generation = 0
    /// How many panes it has and whether one is zoomed, for the menus and card header.
    var paneCount = 1
    var zoomed = false

    /// The find bar over this session's terminal; nil while it is closed.
    var search: SearchState?

    /// The first terminal, where the session's command runs.
    @ObservationIgnored var surfaceView: TerminalSurfaceView?
    /// Holds the first terminal and any splits added beside it.
    @ObservationIgnored var paneHost: PaneHost?
    /// Splits saved in workspace.json (or kept over a restart), laid out again when the session starts.
    @ObservationIgnored var savedPanes: PaneLayout?
    /// The pane that last had focus; find and ⌘W act on it, and the highlight follows it.
    @ObservationIgnored weak var focusedSurface: TerminalSurfaceView? {
        didSet { paneHost?.active = focusedSurface }
    }

    var activeSurface: TerminalSurfaceView? { focusedSurface ?? surfaceView }
    var allSurfaces: [TerminalSurfaceView] { paneHost?.surfaces ?? [] }
    /// A process is alive in one of its panes, so closing or restarting it should ask first.
    var needsConfirmClose: Bool { allSurfaces.contains(where: \.needsConfirmClose) }

    init(
        id: UUID = UUID(), projectID: UUID, name: String, command: String, lastActivity: Date = .now,
        claudeSessionID: String? = nil, transcriptPath: String? = nil, claudeDirectory: String? = nil, muted: Bool = false
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.command = command
        self.lastActivity = lastActivity
        self.claudeSessionID = claudeSessionID
        self.transcriptPath = transcriptPath
        self.claudeDirectory = claudeDirectory
        self.muted = muted
    }

    /// Activity order: needs you, stopped on an error, finished unseen, working, then the rest.
    var activityRank: Int {
        switch status {
        case .needsYou: 0
        case .error: 1
        case .done where unread: 2
        case .working: 3
        case .done, .idle: 4
        }
    }

    var isClaude: Bool { command == "claude" }

    /// Claude Code is what runs here: the session's command, or a claude typed
    /// by hand in a shell, told apart by its title.
    var runsClaude: Bool { isClaude || title.map(Self.isClaudeTitle) == true }

    /// What to type into the shell. Claude gets Merlix's hook settings and a
    /// conversation id chosen up front (`claudeSessionID`, set by Workspace.start):
    /// resumed when its transcript exists, otherwise started under that id.
    var startCommand: String {
        // With the global hooks installed every claude reports already;
        // --settings would make each event arrive twice.
        var claude = ["claude"]
        if !ClaudeHookInstaller.isInstalled, let settings = ClaudeHooks.shared.settingsURL {
            claude += ["--settings", Self.quoted(settings.path)]
        }
        guard isClaude else {
            // A shell where Claude was running by hand: go back to its folder and resume it.
            guard let claudeSessionID, let claudeDirectory, let transcriptPath,
                  FileManager.default.fileExists(atPath: transcriptPath) else { return command }
            return "cd \(Self.quoted(claudeDirectory)) && " + (claude + ["--resume", Self.quoted(claudeSessionID)]).joined(separator: " ")
        }
        var parts = claude
        if let claudeSessionID {
            let resumable = transcriptPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
            parts += [resumable ? "--resume" : "--session-id", Self.quoted(claudeSessionID)]
        }
        return parts.joined(separator: " ")
    }

    private static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Claude Code prefixes the terminal title with "✳" when idle and a braille
    /// spinner while working; shells do not.
    static func isClaudeTitle(_ title: String) -> Bool {
        guard let first = title.unicodeScalars.first else { return false }
        return first == "✳" || (0x2800...0x28FF).contains(first.value)
    }

    var displayName: String {
        if !name.isEmpty { return name }
        if let title = cleanTitle, !title.isEmpty { return title }
        return command.isEmpty ? "shell" : "new session"
    }

    /// Claude Code prefixes its title with a spinner or "✳" glyph. Before it
    /// sets one, the title is the shell's command line, which is not a name.
    private var cleanTitle: String? {
        guard let title, !title.hasPrefix("clear && ") else { return nil }
        let trimmed = title.drop { !$0.isLetter && !$0.isNumber }
        return String(trimmed).trimmingCharacters(in: .whitespaces)
    }
}

@Observable
final class SearchState {
    var needle: String
    var total: Int?
    var selected: Int?
    /// Bumped to pull keyboard focus back into the find field.
    var focusRequest = 0
    /// The pane being searched, which keeps the search when focus moves to another.
    @ObservationIgnored weak var surface: TerminalSurfaceView?

    init(needle: String = "", surface: TerminalSurfaceView?) {
        self.needle = needle
        self.surface = surface
    }
}

/// What a session showed before a permission request, to go back to quietly if
/// no dialog turns out to be waiting.
struct PendingPermission {
    var id = UUID()
    let status: SessionStatus
    let kind: String?
    let message: String?
    let unread: Bool
    let lastActivity: Date
}
