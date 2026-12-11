import AppKit

/// What Merlix does when a session enters a state, set per state in Settings › Alerts.
enum AlertState: String, CaseIterable, Identifiable {
    case needsYou, error, done, working

    var id: String { rawValue }

    init?(_ status: SessionStatus) {
        switch status {
        case .needsYou: self = .needsYou
        case .error: self = .error
        case .done: self = .done
        case .working: self = .working
        case .idle: return nil
        }
    }

    var status: SessionStatus {
        switch self {
        case .needsYou: .needsYou
        case .error: .error
        case .done: .done
        case .working: .working
        }
    }

    var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .error: "Error"
        case .done: "Done"
        case .working: "Working"
        }
    }

    /// The notification's subtitle when the session gave no reason of its own.
    var summary: String {
        switch self {
        case .needsYou: "Needs you"
        case .error: "Stopped with an error"
        case .done: "Finished"
        case .working: "Working"
        }
    }

    /// A notification or a badge for a session that just started working says nothing new.
    var canNotify: Bool { self != .working }

    var indicatorKey: String { "alert.\(rawValue).indicator" }
    var notificationKey: String { "alert.\(rawValue).notification" }
    var badgeKey: String { "alert.\(rawValue).badge" }
    var soundKey: String { "alert.\(rawValue).sound" }

    var showsIndicator: Bool { UserDefaults.merlix.bool(forKey: indicatorKey) }
    var notifies: Bool { canNotify && UserDefaults.merlix.bool(forKey: notificationKey) }
    var badges: Bool { canNotify && UserDefaults.merlix.bool(forKey: badgeKey) }
    var sound: String { UserDefaults.merlix.string(forKey: soundKey) ?? "" }

    /// What Merlix did before these settings existed, plus a sound for needs you and errors.
    static func registerDefaults() {
        var defaults: [String: Any] = [
            AlertSound.volumeKey: 0.6, AlertSound.unseenOnlyKey: true,
            BannerPosition.enabledKey: true, BannerPosition.key: BannerPosition.topTrailing.rawValue,
            BlockedAnimation.key: BlockedAnimation.none.rawValue,
        ]
        for state in allCases {
            defaults[state.indicatorKey] = true
            defaults[state.notificationKey] = state == .needsYou || state == .error
            defaults[state.badgeKey] = state == .needsYou
            defaults[state.soundKey] = switch state {
            case .needsYou: "Glass"
            case .error: "Basso"
            case .done, .working: ""
            }
        }
        UserDefaults.merlix.register(defaults: defaults)
    }
}

/// Where in the window in-app notifications appear.
enum BannerPosition: String, CaseIterable, Identifiable {
    case topLeading, top, topTrailing, bottomLeading, bottom, bottomTrailing

    static let key = "bannerPosition"
    /// While Merlix is in front, a banner in the window instead of a macOS notification.
    static let enabledKey = "inAppBanners"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeading: "Top Left"
        case .top: "Top Centre"
        case .topTrailing: "Top Right"
        case .bottomLeading: "Bottom Left"
        case .bottom: "Bottom Centre"
        case .bottomTrailing: "Bottom Right"
        }
    }

    var isTop: Bool { self == .topLeading || self == .top || self == .topTrailing }
}

/// How sidebar rows that need you catch the eye. Nothing moves while Reduce Motion is on.
enum BlockedAnimation: String, CaseIterable, Identifiable {
    case none, bounce, marquee

    static let key = "blockedRowAnimation"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .bounce: "Bounce the icon"
        case .marquee: "Scroll the message"
        }
    }
}

/// The sounds that come with macOS, played at Merlix's own volume.
enum AlertSound {
    static let volumeKey = "alertVolume"
    static let unseenOnlyKey = "alertSoundsUnseenOnly"

    static let names: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return files.filter { !$0.hasPrefix(".") }.map { ($0 as NSString).deletingPathExtension }.sorted()
    }()

    private static var playing: NSSound?
    private static var lastPlayed = Date.distantPast

    static func play(_ name: String, preview: Bool = false) {
        guard !name.isEmpty, let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        // Several sessions changing at once, after Restart All for instance, make one sound.
        guard preview || Date.now.timeIntervalSince(lastPlayed) > 1 else { return }
        lastPlayed = .now
        playing?.stop()
        sound.volume = UserDefaults.merlix.float(forKey: volumeKey)
        logger.info("playing \(name, privacy: .public) at volume \(sound.volume, privacy: .public)")
        sound.play()
        playing = sound
    }
}
