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
        button.setAccessibilityLabel(count == 0 ? "Merlix" : count == 1 ? "Merlix, 1 session needs you" : "Merlix, \(count) sessions need you")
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

    /// The sidebar's status icons (`StatusIcon`) drawn for a menu: an open arc
    /// while working, an orange ring and dot when it needs you, a filled check
    /// or "!" while unseen. Drawn when shown, so the label colour follows the menu.
    static func glyph(for session: Session) -> NSImage {
        let status = session.status
        let unread = session.unread
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            let circle = rect.insetBy(dx: 1.5, dy: 1.5)
            func ring(_ colour: NSColor, width: CGFloat) {
                let path = NSBezierPath(ovalIn: circle.insetBy(dx: width / 2, dy: width / 2))
                path.lineWidth = width
                colour.setStroke()
                path.stroke()
            }
            func symbol(_ name: String, size: CGFloat, colours: [NSColor]) {
                let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .bold)
                    .applying(.init(paletteColors: colours))
                guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(configuration) else { return }
                let fit = image.size
                image.draw(in: NSRect(x: rect.midX - fit.width / 2, y: rect.midY - fit.height / 2, width: fit.width, height: fit.height))
            }
            switch status {
            case .working:
                // The spinner's arc, standing still.
                let path = NSBezierPath()
                let radius = circle.width / 2 - 0.75
                path.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: radius,
                               startAngle: 90 - 0.08 * 360, endAngle: 90 - 0.82 * 360, clockwise: true)
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                NSColor.labelColor.setStroke()
                path.stroke()
            case .needsYou:
                ring(.systemOrange, width: 1.5)
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: circle.insetBy(dx: 3.5, dy: 3.5)).fill()
            case .done where unread:
                // One colour keeps the symbol's check a cut-out, as in the sidebar.
                symbol("checkmark.circle.fill", size: 11, colours: [.labelColor])
            case .done:
                symbol("checkmark", size: 9, colours: [.tertiaryLabelColor])
            case .error where unread:
                symbol("exclamationmark.circle.fill", size: 11, colours: [.white, .systemRed])
            case .error:
                symbol("exclamationmark.circle", size: 11, colours: [.systemRed.withAlphaComponent(0.8)])
            case .idle:
                break
            }
            return true
        }
        image.accessibilityDescription = summary(of: session)
        return image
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
