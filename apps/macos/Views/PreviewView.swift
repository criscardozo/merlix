import AppKit
import SwiftUI
import WebKit

/// What a preview may show and where it may go. Previews load what an agent or
/// a dev server wrote, so they get nothing beyond their own file or page.
enum PreviewPolicy {
    /// ⌘-click on a localhost address opens it in a preview tab instead of the browser.
    static let localhostKey = "previewLocalhost"

    static var opensLocalhost: Bool {
        UserDefaults.merlix.object(forKey: localhostKey) as? Bool ?? true
    }

    /// http(s) to localhost, 127.0.0.1 or [::1], by the URL's parsed host, so
    /// `localhost.example.com` or `127.0.0.1@example.com` do not count.
    static func isLoopback(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false)?.lowercased()
        else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    enum Decision: Equatable { case allow, cancel, browser }

    /// A navigation to `url` inside a preview. A file preview stays within
    /// `folder` (what it may read); a page stays on its own scheme, host and port.
    /// Anything else is cancelled, and a web link the user clicked goes to the browser.
    static func decide(_ url: URL, page: URL?, folder: URL?, userClicked: Bool) -> Decision {
        if url.scheme?.lowercased() == "about" { return .allow }
        if let page, sameOrigin(url, page) { return .allow }
        if let folder, url.isFileURL, contains(folder, url) { return .allow }
        let web = url.scheme.map { ["http", "https"].contains($0.lowercased()) } ?? false
        return web && userClicked ? .browser : .cancel
    }

    private static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        guard let schemeA = a.scheme?.lowercased(), schemeA == b.scheme?.lowercased(),
              let hostA = a.host(percentEncoded: false)?.lowercased(), hostA == b.host(percentEncoded: false)?.lowercased()
        else { return false }
        return port(of: a) == port(of: b)
    }

    private static func port(of url: URL) -> Int? {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
    }

    /// Only ever http(s), so nothing from a preview reaches Merlix itself or another app's scheme.
    static func openInBrowser(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    /// Whether `url` is `folder` or inside it, after following symlinks.
    static func contains(_ folder: URL, _ url: URL) -> Bool {
        let base = resolved(folder).pathComponents
        let path = resolved(url).pathComponents
        return path.count >= base.count && Array(path.prefix(base.count)) == base
    }

    private static func resolved(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// What a file preview may read: the project folder when the file is in it, else the file alone.
    static func readAccess(for file: URL, root: String?) -> URL {
        guard let root else { return file }
        let folder = URL(filePath: root, directoryHint: .isDirectory)
        return contains(folder, file) ? folder : file
    }
}

/// A preview tab's content: the file or page in a web view of its own.
struct PreviewView: NSViewRepresentable {
    let file: EditedFile
    let root: String?
    /// The file's `previewRevision`, read by the caller so a change reaches `updateNSView`.
    let revision: Int

    func makeNSView(context: Context) -> PreviewWebView {
        if let view = file.previewView as? PreviewWebView {
            view.removeFromSuperview()
            return view
        }
        let view = PreviewWebView(file: file, root: root)
        file.previewView = view
        view.load(revision: revision)
        return view
    }

    func updateNSView(_ view: PreviewWebView, context: Context) {
        if view.loadedRevision != revision { view.load(revision: revision) }
    }
}

final class PreviewWebView: WKWebView {
    private let target: URL
    private let folder: URL?
    // The web view keeps its delegates weakly.
    private let guardian: PreviewGuardian
    private(set) var loadedRevision = -1

    init(file: EditedFile, root: String?) {
        target = file.url
        folder = file.url.isFileURL ? PreviewPolicy.readAccess(for: file.url, root: root) : nil
        // Scripts only where pages need them: HTML and served pages, not images, PDFs or SVGs.
        let scripts = file.preview == .page || ["html", "htm", "xhtml"].contains(file.url.pathExtension.lowercased())
        guardian = PreviewGuardian(page: file.url.isFileURL ? nil : file.url, folder: folder, scripts: scripts)

        let configuration = WKWebViewConfiguration()
        // Nothing kept between previews: no cookies, storage or cache on disk.
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = scripts
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        super.init(frame: .zero, configuration: configuration)
        navigationDelegate = guardian
        uiDelegate = guardian
        allowsBackForwardNavigationGestures = false
        allowsMagnification = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Loads the file (reading only within its project folder) or the page.
    /// Again later, a file comes back to itself after any link followed inside
    /// the folder; a page reloads where it is.
    func load(revision: Int) {
        let first = loadedRevision < 0
        loadedRevision = revision
        if let folder {
            loadFileURL(target, allowingReadAccessTo: folder)
        } else if !first, url != nil {
            reloadFromOrigin()
        } else {
            load(URLRequest(url: target))
        }
    }

    /// No downloads and no new windows from the context menu.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.items.removeAll { item in
            let id = item.identifier?.rawValue ?? ""
            return id.contains("Download") || id.contains("NewWindow")
        }
        super.willOpenMenu(menu, with: event)
    }
}

/// Keeps a preview where it started: no navigation elsewhere, no new windows,
/// downloads, camera, microphone or location. Web links the user clicks open in the browser.
private final class PreviewGuardian: NSObject, WKNavigationDelegate, WKUIDelegate {
    let page: URL?
    let folder: URL?
    let scripts: Bool

    init(page: URL?, folder: URL?, scripts: Bool) {
        self.page = page
        self.folder = folder
        self.scripts = scripts
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        preferences.allowsContentJavaScript = scripts
        guard let url = action.request.url, !action.shouldPerformDownload else {
            return decisionHandler(.cancel, preferences)
        }
        let decision = PreviewPolicy.decide(url, page: page, folder: folder, userClicked: action.navigationType == .linkActivated)
        switch decision {
        case .allow:
            decisionHandler(.allow, preferences)
        case .browser:
            decisionHandler(.cancel, preferences)
            PreviewPolicy.openInBrowser(url)
        case .cancel:
            decisionHandler(.cancel, preferences)
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        // What WebKit cannot show would be a download.
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    /// `window.open` and links to a new window: never a window here; a clicked web link goes to the browser.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, action.navigationType == .linkActivated,
           PreviewPolicy.decide(url, page: nil, folder: nil, userClicked: true) == .browser {
            PreviewPolicy.openInBrowser(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }

    @available(macOS 27.0, *)
    func webView(
        _ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }
}
