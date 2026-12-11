import AppKit

/// Merlix's own menu commands whose shortcut can be changed in Settings › Shortcuts.
enum MenuAction: String, CaseIterable, Identifiable {
    // In menu order, which is the order Settings › Shortcuts lists them in.
    case reloadTerminalSettings, openGhosttyConf
    case newSession, newShell, undoClose, addProject, saveFile, close
    case findInTerminal, findNext, findPrevious
    case toggleSidebar, toggleFiles, commandPalette
    case splitRight, splitDown, splitBestFit, equalizeSplits, zoomPane
    case goToSession, previousSession, nextSession, nextNeedingAttention, back, forward
    case insertPath, captureScreen
    case renameSession, projectSettings, markUnread, mute, copyLink, restartSession, restartAll, restartWhenIdle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reloadTerminalSettings: "Reload Terminal Settings"
        case .openGhosttyConf: "Open ghostty.conf"
        case .newSession: "New Session"
        case .newShell: "New Shell"
        case .undoClose: "Undo Close Session or Pane"
        case .addProject: "Add Project…"
        case .saveFile: "Save File"
        case .close: "Close"
        case .findInTerminal: "Find…"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .toggleSidebar: "Show or Hide Sidebar"
        case .toggleFiles: "Show or Hide Files"
        case .goToSession: "Go to Session…"
        case .commandPalette: "Command Palette…"
        case .splitRight: "Split Right"
        case .splitDown: "Split Down"
        case .splitBestFit: "Split Best Fit"
        case .equalizeSplits: "Equalize Splits"
        case .zoomPane: "Zoom or Unzoom Pane"
        case .insertPath: "Insert Path…"
        case .captureScreen: "Capture Screen…"
        case .renameSession: "Rename Session…"
        case .projectSettings: "Project Settings…"
        case .markUnread: "Mark as Unread or Read"
        case .mute: "Mute or Unmute Session"
        case .copyLink: "Copy Link to Session"
        case .restartSession: "Restart Session"
        case .restartAll: "Restart All Sessions…"
        case .restartWhenIdle: "Restart Merlix When Idle"
        case .previousSession: "Previous Session"
        case .nextSession: "Next Session"
        case .nextNeedingAttention: "Next Session Needing Attention"
        case .back: "Back"
        case .forward: "Forward"
        }
    }

    var menu: String {
        switch self {
        case .reloadTerminalSettings, .openGhosttyConf: "Merlix"
        case .newSession, .newShell, .undoClose, .addProject, .saveFile, .close: "File"
        case .findInTerminal, .findNext, .findPrevious: "Edit"
        case .toggleSidebar, .toggleFiles, .commandPalette, .splitRight, .splitDown, .splitBestFit, .equalizeSplits, .zoomPane: "View"
        case .goToSession, .previousSession, .nextSession, .nextNeedingAttention, .back, .forward: "Go"
        default: "Session"
        }
    }

    var defaultCombo: KeyCombo? {
        switch self {
        // Ghostty's own binding for reload_config, so the key does the same everywhere.
        case .reloadTerminalSettings: KeyCombo(key: ",", modifiers: [.command, .shift])
        case .newSession: KeyCombo(key: "n", modifiers: .command)
        case .newShell: KeyCombo(key: "n", modifiers: [.command, .option])
        case .undoClose: KeyCombo(key: "t", modifiers: [.command, .shift])
        case .addProject: KeyCombo(key: "o", modifiers: [.command, .shift])
        case .saveFile: KeyCombo(key: "s", modifiers: .command)
        case .close: KeyCombo(key: "w", modifiers: .command)
        case .findInTerminal: KeyCombo(key: "f", modifiers: .command)
        case .findNext: KeyCombo(key: "g", modifiers: .command)
        case .findPrevious: KeyCombo(key: "g", modifiers: [.command, .shift])
        case .toggleSidebar: KeyCombo(key: "s", modifiers: [.command, .control])
        case .toggleFiles: KeyCombo(key: "b", modifiers: [.command, .option])
        case .goToSession: KeyCombo(key: "p", modifiers: .command)
        case .commandPalette: KeyCombo(key: "p", modifiers: [.command, .shift])
        case .splitRight: KeyCombo(key: "d", modifiers: .command)
        case .splitDown: KeyCombo(key: "d", modifiers: [.command, .shift])
        // ⌥⌘D shows and hides the Dock everywhere in macOS.
        case .splitBestFit: KeyCombo(key: "d", modifiers: [.command, .option, .shift])
        case .equalizeSplits: KeyCombo(key: "=", modifiers: [.command, .control])
        case .zoomPane: KeyCombo(key: "return", modifiers: [.command, .shift])
        case .insertPath: KeyCombo(key: "i", modifiers: [.command, .control])
        case .markUnread: KeyCombo(key: "u", modifiers: [.command, .option])
        case .previousSession: KeyCombo(key: "[", modifiers: [.command, .shift])
        case .nextSession: KeyCombo(key: "]", modifiers: [.command, .shift])
        case .nextNeedingAttention: KeyCombo(key: "a", modifiers: [.command, .shift])
        case .back: KeyCombo(key: "[", modifiers: [.command, .option])
        case .forward: KeyCombo(key: "]", modifiers: [.command, .option])
        case .openGhosttyConf, .captureScreen, .renameSession, .projectSettings, .mute, .copyLink, .restartSession, .restartAll, .restartWhenIdle: nil
        }
    }
}

/// Shortcuts of menu items Settings does not change: macOS's own, ⌘1–9 and ⌥⌘1–9.
struct FixedShortcut: Identifiable {
    let title: String
    let combos: [KeyCombo]
    var id: String { title }

    var label: String {
        combos.count > 1 ? "\(combos[0].label)–\(combos[combos.count - 1].label)" : combos.first?.label ?? ""
    }

    static let all: [FixedShortcut] = [
        FixedShortcut(title: "Session 1–9", combos: (1...9).map { KeyCombo(key: "\($0)", modifiers: .command) }),
        // Only in the Sidebar and Tabs layout, where ⌘1–9 pick a tab of the selected project.
        FixedShortcut(title: "Project 1–9 (Sidebar and Tabs)", combos: (1...9).map { KeyCombo(key: "\($0)", modifiers: [.command, .option]) }),
        FixedShortcut(title: "Settings…", combos: [KeyCombo(key: ",", modifiers: .command)]),
        FixedShortcut(title: "Hide Merlix", combos: [KeyCombo(key: "h", modifiers: .command)]),
        FixedShortcut(title: "Hide Others", combos: [KeyCombo(key: "h", modifiers: [.command, .option])]),
        FixedShortcut(title: "Quit Merlix", combos: [KeyCombo(key: "q", modifiers: .command)]),
        FixedShortcut(title: "Undo", combos: [KeyCombo(key: "z", modifiers: .command)]),
        FixedShortcut(title: "Redo", combos: [KeyCombo(key: "z", modifiers: [.command, .shift])]),
        FixedShortcut(title: "Cut", combos: [KeyCombo(key: "x", modifiers: .command)]),
        FixedShortcut(title: "Copy", combos: [KeyCombo(key: "c", modifiers: .command)]),
        FixedShortcut(title: "Paste", combos: [KeyCombo(key: "v", modifiers: .command)]),
        FixedShortcut(title: "Select All", combos: [KeyCombo(key: "a", modifiers: .command)]),
        FixedShortcut(title: "Minimize", combos: [KeyCombo(key: "m", modifiers: .command)]),
        FixedShortcut(title: "Enter Full Screen", combos: [KeyCombo(key: "f", modifiers: [.command, .control])]),
    ]
}

/// The shortcuts in use: each action's default unless Settings changed or cleared it.
/// Stored in defaults as JSON text (`[action: combo or null]`), which @AppStorage can watch.
struct Shortcuts {
    static let key = "menuShortcuts"

    private(set) var overrides: [String: KeyCombo?] = [:]

    init(_ text: String) {
        overrides = (try? JSONDecoder().decode([String: KeyCombo?].self, from: Data(text.utf8))) ?? [:]
    }

    static var current: Shortcuts {
        Shortcuts(UserDefaults.merlix.string(forKey: key) ?? "")
    }

    subscript(action: MenuAction) -> KeyCombo? {
        if let override = overrides[action.rawValue] { return override }
        return action.defaultCombo
    }

    func isCustom(_ action: MenuAction) -> Bool { overrides[action.rawValue] != nil }

    mutating func set(_ combo: KeyCombo?, for action: MenuAction) {
        if combo == action.defaultCombo || (combo.map { action.defaultCombo?.matches($0) == true } ?? false) {
            overrides[action.rawValue] = nil
        } else {
            overrides[action.rawValue] = .some(combo)
        }
    }

    var encoded: String {
        guard !overrides.isEmpty, let data = try? JSONEncoder().encode(overrides) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// What else in Merlix's menus answers to `combo`.
    func conflicts(of action: MenuAction) -> [String] {
        guard let combo = self[action] else { return [] }
        let actions = MenuAction.allCases.filter { $0 != action && self[$0]?.matches(combo) == true }.map(\.title)
        let fixed = FixedShortcut.all.filter { $0.combos.contains { $0.matches(combo) } }.map(\.title)
        return actions + fixed
    }

    /// SwiftUI rebuilds a menu's items only when it is about to open, and until
    /// then its key equivalents keep the old shortcuts. Asking every menu now
    /// makes a newly recorded shortcut work straight away.
    static func refreshMenus() {
        DispatchQueue.main.async {
            for item in NSApp.mainMenu?.items ?? [] {
                if let menu = item.submenu { menu.delegate?.menuNeedsUpdate?(menu) }
            }
        }
    }

    /// "⌘D", or empty when it has none: for the palette and tooltips.
    func label(_ action: MenuAction) -> String {
        self[action]?.label ?? ""
    }

    /// "Split Right (⌘D)", or the name alone without a shortcut.
    static func help(_ title: String, _ action: MenuAction) -> String {
        let shortcut = current.label(action)
        return shortcut.isEmpty ? title : "\(title) (\(shortcut))"
    }
}
