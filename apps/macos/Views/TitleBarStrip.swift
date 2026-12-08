import SwiftUI

extension View {
    /// A strip that stands in for the hidden title bar: it drags the window, and
    /// a double-click on its empty space does what a title bar double-click does.
    func titleBarStrip() -> some View {
        background(TitleBarArea())
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
    }
}

/// The empty part of a title bar strip. It sits behind the strip's content, so
/// buttons and tabs in front keep their clicks, and only a double-click
/// on nothing reaches it.
struct TitleBarArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture().simultaneously(with: TapGesture(count: 2).onEnded {
                TitleBarDoubleClick.perform(in: NSApp.currentEvent?.window ?? Activation.mainWindow)
            }))
    }
}

/// System Settings › Desktop & Dock › "Double-click a window's title bar to".
enum TitleBarDoubleClick {
    enum Action { case zoom, minimise, nothing }

    static var action: Action {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        // Fill has no public API; zooming also fills the screen, and a second double-click puts it back.
        case "Maximize", "Fill": .zoom
        case "Minimize": .minimise
        case "None": .nothing
        // Before the setting had three choices it was a single checkbox.
        default: UserDefaults.standard.bool(forKey: "AppleMiniaturizeOnDoubleClick") ? .minimise : .zoom
        }
    }

    static func perform(in window: NSWindow?) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        switch action {
        case .zoom: window.zoom(nil)
        case .minimise: window.miniaturize(nil)
        case .nothing: break
        }
    }
}
