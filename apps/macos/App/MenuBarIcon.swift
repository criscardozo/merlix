import AppKit
import Observation

/// Merlí in the menu bar, with the number of sessions that need you. Its menu
/// lists the sessions of the projects ticked "Show in Menu Bar", in sidebar
/// order with their state, and jumps to one; the count covers only those.
final class MenuBarIcon: NSObject, NSMenuDelegate {
    static let shared = MenuBarIcon()
    static let enabledKey = "menuBarIcon"

    private var item: NSStatusItem?
    private var shown: Bool?

    static func registerDefaults() {
        UserDefaults.merlix.register(defaults: [enabledKey: true])
    }

    func start() {
        apply()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    private func apply() {
        let enabled = UserDefaults.merlix.bool(forKey: Self.enabledKey)
        guard enabled != shown else { return }
        shown = enabled
        if enabled {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = CatFace.template(height: 16)
            item.button?.imagePosition = .imageLeading
            item.button?.toolTip = "Merlix"
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            self.item = item
            update()
        } else if let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    /// Sessions that want you: needing you, or stopped on an error you have not seen. Muted ones do not count.
    static func waitingCount(_ sessions: [Session]) -> Int {
        sessions.filter { !$0.muted && ($0.status == .needsYou || ($0.status == .error && $0.unread)) }.count
    }

    /// Keeps the count current; re-arms itself on every change it read.
    private func update() {
        guard let button = item?.button else { return }
        let count = withObservationTracking {
            Self.waitingCount(Workspace.shared.menuBarSessions)
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update() } }
        }
        button.title = count > 0 ? "\(count)" : ""
        button.setAccessibilityLabel(count > 0 ? "Merlix, \(count) need you" : "Merlix")
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu)
    }

    /// Groups as section headers, each ticked project's sessions under it
    /// (extra ones indented), then the app's own items.
    func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let workspace = Workspace.shared
        let sections: [(String?, [Project])] = [(workspace.groups.isEmpty ? nil : "Projects", workspace.projects(in: nil))]
            + workspace.groups.map { ($0.name, workspace.projects(in: $0)) }
        let shown = sections.map { ($0.0, $0.1.filter { $0.showsInMenuBar == true }) }
        if shown.allSatisfy({ $0.1.isEmpty }) {
            let hint = NSMenuItem(title: "Choose Show in Menu Bar in a project’s menu to list it here", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        for (title, projects) in shown {
            let entries = projects.flatMap { project in
                workspace.sessions(in: project).enumerated().map { (project, $0.element, $0.offset) }
            }
            guard !entries.isEmpty else { continue }
            if let title {
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
                menu.addItem(.sectionHeader(title: title))
            }
            for (project, session, index) in entries {
                let name = index == 0 ? project.name : session.displayName
                let item = NSMenuItem(title: name, action: #selector(choose(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = session.id
                item.indentationLevel = index == 0 ? 0 : 1
                item.image = Self.glyph(for: session)
                item.toolTip = Self.summary(of: session)
                if session.muted { item.title += " (muted)" }
                menu.addItem(item)
            }
        }
        if menu.numberOfItems == 0 {
            let empty = NSMenuItem(title: "No sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Merlix", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Merlix", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    /// The same states as the sidebar's icons; the urgent ones in colour.
    static func glyph(for session: Session) -> NSImage {
        let (symbol, colour): (String?, NSColor) = switch session.status {
        case .needsYou: ("smallcircle.filled.circle", .systemOrange)
        case .error: (session.unread ? "exclamationmark.circle.fill" : "exclamationmark.circle", .systemRed)
        case .done: (session.unread ? "checkmark.circle.fill" : "checkmark", session.unread ? .labelColor : .tertiaryLabelColor)
        case .working: ("circle.dotted", .systemBlue)
        case .idle: (nil, .clear)
        }
        let size = NSSize(width: 14, height: 14)
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [colour]))
        guard let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: summary(of: session))?
            .withSymbolConfiguration(configuration)
        else { return NSImage(size: size) }
        return centred(image, in: size)
    }

    /// Every row gets the same width, so names line up whatever the glyph.
    nonisolated private static func centred(_ image: NSImage, in size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let fit = image.size
            image.draw(in: NSRect(x: (rect.width - fit.width) / 2, y: (rect.height - fit.height) / 2, width: fit.width, height: fit.height))
            return true
        }
    }

    static func summary(of session: Session) -> String {
        switch session.status {
        case .needsYou: session.statusKind ?? "Needs you"
        case .error: session.statusKind ?? "Error"
        case .done: session.unread ? "Done, not seen yet" : "Done"
        case .working: "Working"
        case .idle: "Idle"
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        Workspace.shared.select(id)
        Activation.bringForward(focusing: Workspace.shared.selectedSession?.activeSurface)
    }

    @objc private func show() {
        Activation.bringForward(focusing: Workspace.shared.selectedSession?.activeSurface)
    }

    @objc private func openSettings() {
        Activation.bringForward()
        Workspace.shared.settingsRequest += 1
    }
}
