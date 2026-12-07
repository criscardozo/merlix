import AppKit
import Carbon
import Observation

/// A shortcut that shows or hides Merlix from any app. Carbon's hot keys need
/// no Accessibility permission, unlike a global event monitor.
@Observable
final class GlobalHotKey {
    static let shared = GlobalHotKey()
    static let key = "globalHotKey"

    @ObservationIgnored private var hotKey: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    private(set) var registered: KeyCombo?
    /// Why the recorded shortcut is not active (another app holds it), if it is not.
    private(set) var failure: String?
    /// What a press does; toggling the app unless replaced.
    @ObservationIgnored var onPress: () -> Void = { GlobalHotKey.toggleMerlix() }

    static var stored: KeyCombo? {
        UserDefaults.merlix.string(forKey: key).flatMap(KeyCombo.decode)
    }

    func start() {
        apply()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    /// Registers the stored shortcut, if it changed.
    func apply() {
        let wanted = Self.stored
        guard wanted != registered else { return }
        unregister()
        guard let wanted else { return }
        installHandler()
        let id = EventHotKeyID(signature: 0x4D524C58 /* MRLX */, id: 1)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(wanted.keyCode), wanted.carbonModifiers, id, GetApplicationEventTarget(), 0, &reference)
        registered = wanted
        if status == noErr, let reference {
            hotKey = reference
            failure = nil
        } else {
            failure = status == eventHotKeyExistsErr ? "Another app already uses this shortcut." : "macOS did not accept this shortcut (\(status))."
        }
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        registered = nil
        failure = nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), Self.callback(), 1, &spec, nil, &handler)
    }

    /// Built outside the main actor: a C callback must not carry its isolation.
    /// Carbon delivers hot keys on the main thread.
    nonisolated private static func callback() -> EventHandlerUPP {
        { _, _, _ in
            MainActor.assumeIsolated { GlobalHotKey.shared.onPress() }
            return noErr
        }
    }

    enum Action: Equatable { case hide, show }

    /// Frontmost with its window up, Merlix hides; otherwise it comes forward.
    static func action(active: Bool, windowVisible: Bool) -> Action {
        active && windowVisible ? .hide : .show
    }

    static func toggleMerlix() {
        let window = Activation.mainWindow
        switch action(active: NSApp.isActive, windowVisible: window?.isVisible == true && window?.isMiniaturized == false) {
        case .hide: NSApp.hide(nil)
        case .show: Activation.bringForward(focusing: Workspace.shared.selectedSession?.activeSurface)
        }
    }
}
