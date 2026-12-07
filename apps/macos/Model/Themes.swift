import Foundation
import Observation
import SwiftUI

/// A Ghostty theme's colours, read from its file for the preview cards in Settings.
nonisolated struct ThemePreview: Identifiable, Sendable, Equatable {
    let name: String
    /// From ~/.config/ghostty/themes rather than the ones that come with Ghostty.
    let isUser: Bool
    // Ghostty's own defaults, for anything a theme leaves out.
    var background = TerminalColor(red: 0x28 / 255, green: 0x2C / 255, blue: 0x34 / 255)
    var foreground = TerminalColor(red: 1, green: 1, blue: 1)
    var cursor: TerminalColor?
    var palette: [TerminalColor?] = Array(repeating: nil, count: 16)

    var id: String { name }
    var isDark: Bool { background.luminance < 0.2 }
    var cursorColor: TerminalColor { cursor ?? foreground }

    func color(_ index: Int) -> TerminalColor {
        palette.indices.contains(index) ? palette[index] ?? foreground : foreground
    }

    /// Parses the `key = value` lines of a theme file; unknown keys are skipped.
    init(name: String, isUser: Bool, text: String) {
        self.name = name
        self.isUser = isUser
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].hasPrefix("#") else { continue }
            switch parts[0] {
            case "background": background = TerminalColor(hex: parts[1]) ?? background
            case "foreground": foreground = TerminalColor(hex: parts[1]) ?? foreground
            case "cursor-color": cursor = TerminalColor(hex: parts[1])
            case "palette":
                let entry = parts[1].split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if entry.count == 2, let index = Int(entry[0]), (0..<16).contains(index) {
                    palette[index] = TerminalColor(hex: entry[1])
                }
            default: break
            }
        }
    }
}

nonisolated extension TerminalColor {
    /// `#rrggbb` or `rrggbb`.
    init?(hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    /// Relative luminance, 0 for black and 1 for white.
    var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    var color: Color { Color(red: red, green: green, blue: blue) }
}

/// Every theme Merlix can offer: the user's own first, then Ghostty's. Read off
/// the main thread the first time Settings asks, and again only when the
/// user's theme folder changes.
@Observable
final class ThemeLibrary {
    static let shared = ThemeLibrary()

    private(set) var themes: [ThemePreview] = []
    private(set) var loaded = false
    @ObservationIgnored private var byName: [String: ThemePreview] = [:]
    @ObservationIgnored private var loadedStamp: Date?
    @ObservationIgnored private var loading = false

    private init() {}

    func load() {
        let stamp = Self.userFolderStamp()
        guard !loading, !loaded || stamp != loadedStamp else { return }
        loading = true
        let folders = (user: TerminalSettings.userThemesFolder, bundled: TerminalSettings.bundledThemesFolder)
        Task {
            let themes = await Task.detached(priority: .userInitiated) {
                ThemeLibrary.read(user: folders.user, bundled: folders.bundled)
            }.value
            self.themes = themes
            byName = Dictionary(themes.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            loadedStamp = stamp
            loaded = true
            loading = false
        }
    }

    /// A theme by the name a config gives it; absolute paths are read directly.
    func theme(named name: String?) -> ThemePreview? {
        guard let name, !name.isEmpty else { return nil }
        if name.hasPrefix("/") || name.hasPrefix("~") {
            let path = (name as NSString).expandingTildeInPath
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            return ThemePreview(name: (path as NSString).lastPathComponent, isUser: true, text: text)
        }
        if let theme = byName[name] { return theme }
        // Before the library has loaded, read just this one.
        for (folder, isUser) in [(TerminalSettings.userThemesFolder, true), (TerminalSettings.bundledThemesFolder, false)] {
            guard let folder, let text = try? String(contentsOf: folder.appending(path: name), encoding: .utf8) else { continue }
            return ThemePreview(name: name, isUser: isUser, text: text)
        }
        return nil
    }

    nonisolated private static func read(user: URL?, bundled: URL?) -> [ThemePreview] {
        var seen = Set<String>()
        var result: [ThemePreview] = []
        // The user's come first, and win over a bundled theme of the same name, as in Ghostty.
        for (folder, isUser) in [(user, true), (bundled, false)] {
            guard let folder else { continue }
            for name in TerminalSettings.themes(in: folder) where seen.insert(name).inserted {
                guard let text = try? String(contentsOf: folder.appending(path: name), encoding: .utf8) else { continue }
                result.append(ThemePreview(name: name, isUser: isUser, text: text))
            }
        }
        return result
    }

    private static func userFolderStamp() -> Date? {
        guard let folder = TerminalSettings.userThemesFolder?.resolvingSymlinksInPath() else { return nil }
        return try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
