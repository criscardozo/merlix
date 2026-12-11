import AppKit
import Carbon
import SwiftUI

/// A key with its modifiers, as recorded in Settings: for a menu item's
/// shortcut or the global one.
struct KeyCombo: Codable, Hashable {
    /// The unshifted character ("t", "[", "=") or a named key ("return", "left"…).
    var key: String
    /// The physical key, which the global shortcut registers with.
    var keyCode: UInt16
    /// Command, Shift, Option and Control as NSEvent.ModifierFlags.
    var modifiers: UInt

    init(key: String, keyCode: UInt16 = 0, modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevant).rawValue
    }

    private static let relevant: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    private static let named: [UInt16: String] = [
        36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 117: "forwardDelete",
        123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "pageUp", 121: "pageDown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9",
        109: "f10", 103: "f11", 111: "f12", 105: "f13", 107: "f14", 113: "f15", 106: "f16", 64: "f17",
        79: "f18", 80: "f19", 90: "f20",
    ]

    /// Nil for keys that cannot be a shortcut (a bare modifier, Escape, dead keys).
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.relevant)
        if let name = Self.named[event.keyCode] {
            self.init(key: name, keyCode: event.keyCode, modifiers: flags)
        } else if let character = event.characters(byApplyingModifiers: [])?.lowercased(),
                  character.count == 1, let scalar = character.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar), scalar != " " {
            self.init(key: character, keyCode: event.keyCode, modifiers: flags)
        } else {
            return nil
        }
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// Without ⌘, ⌃ or ⌥ a key would type into the terminal instead (function keys aside).
    var hasCommandModifier: Bool {
        !flags.isDisjoint(with: [.command, .control, .option]) || isFunctionKey
    }

    /// F1–F20; "forwardDelete" starts with an f too.
    private var isFunctionKey: Bool { key.hasPrefix("f") && Int(key.dropFirst()) != nil }

    /// The same keys, whichever physical key recorded them.
    func matches(_ other: KeyCombo) -> Bool {
        key == other.key && modifiers == other.modifiers
    }

    /// "⌃⌥⇧⌘K", in the order macOS menus show them.
    var label: String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + keyLabel
    }

    private var keyLabel: String {
        switch key {
        case "return": "↩"
        case "tab": "⇥"
        case "space": "Space"
        case "delete": "⌫"
        case "forwardDelete": "⌦"
        case "left": "←"
        case "right": "→"
        case "down": "↓"
        case "up": "↑"
        case "home": "↖"
        case "end": "↘"
        case "pageUp": "⇞"
        case "pageDown": "⇟"
        default: key.uppercased()
        }
    }

    var keyboardShortcut: KeyboardShortcut? {
        let equivalent: KeyEquivalent
        switch key {
        case "return": equivalent = .return
        case "tab": equivalent = .tab
        case "space": equivalent = .space
        case "delete": equivalent = .delete
        case "forwardDelete": equivalent = .deleteForward
        case "left": equivalent = .leftArrow
        case "right": equivalent = .rightArrow
        case "down": equivalent = .downArrow
        case "up": equivalent = .upArrow
        case "home": equivalent = .home
        case "end": equivalent = .end
        case "pageUp": equivalent = .pageUp
        case "pageDown": equivalent = .pageDown
        default:
            if key.hasPrefix("f"), key.count > 1, let number = Int(key.dropFirst()),
               let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
                equivalent = KeyEquivalent(Character(scalar))
            } else if let character = key.first, key.count == 1 {
                equivalent = KeyEquivalent(character)
            } else {
                return nil
            }
        }
        var modifiers: SwiftUI.EventModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }

    var carbonModifiers: UInt32 {
        var result = 0
        if flags.contains(.command) { result |= cmdKey }
        if flags.contains(.shift) { result |= shiftKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.control) { result |= controlKey }
        return UInt32(result)
    }

    // Stored in defaults as JSON text, which @AppStorage can watch.
    static func decode(_ text: String) -> KeyCombo? {
        try? JSONDecoder().decode(KeyCombo.self, from: Data(text.utf8))
    }

    var encoded: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// A button that records the next key pressed with modifiers. Escape cancels.
struct ShortcutRecorder: View {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var id = UUID()

    private static let started = Notification.Name("dev.cardozo.merlix.shortcutRecordingStarted")

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Type a shortcut" : combo?.label ?? "Record Shortcut")
                    .foregroundStyle(recording || combo == nil ? .secondary : .primary)
                    .frame(minWidth: 110)
            }
            .help(recording ? "Press the keys, or Escape to cancel" : "Click to record a new shortcut")
            if combo != nil, !recording {
                Button {
                    onChange(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
                .accessibilityLabel("Clear shortcut")
            }
        }
        .onDisappear { stop() }
        // The monitor sees every window's keys: stop once the keys go elsewhere.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.started)) { note in
            if recording, note.object as? UUID != id { stop() }
        }
    }

    private func start() {
        recording = true
        NotificationCenter.default.post(name: Self.started, object: id)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == 53 {
                    stop()
                } else if let combo = KeyCombo(event: event), combo.hasCommandModifier {
                    stop()
                    onChange(combo)
                } else {
                    NSSound.beep()
                }
            }
            // Swallowed, so recording ⌘N does not also open a session.
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension View {
    /// A tooltip naming the action's shortcut ("Split Right (⌘D)"), kept current when it is rebound.
    func shortcutHelp(_ title: String, _ action: MenuAction) -> some View {
        modifier(ShortcutHelp(title: title, action: action))
    }
}

private struct ShortcutHelp: ViewModifier {
    let title: String
    let action: MenuAction
    @AppStorage(Shortcuts.key, store: .merlix) private var stored = ""

    func body(content: Content) -> some View {
        let shortcut = Shortcuts(stored).label(action)
        content.help(shortcut.isEmpty ? title : "\(title) (\(shortcut))")
    }
}
