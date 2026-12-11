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
    /// Anything else is cancelled, and a web link the user really clicked
    /// (`isRealClick`) goes to the browser.
    static func decide(_ url: URL, page: URL?, folder: URL?, userClicked: Bool) -> Decision {
        if url.scheme?.lowercased() == "about" { return .allow }
        if let page, sameOrigin(url, page) { return .allow }
        if let folder, url.isFileURL, contains(folder, url) { return .allow }
        let web = url.scheme.map { ["http", "https"].contains($0.lowercased()) } ?? false
        return web && userClicked ? .browser : .cancel
    }

    /// A link the person clicked with the mouse in this web view, in its main frame
    /// or for a new window: not a script's `click()`, `location` or `window.open`.
    static func isRealClick(
        _ type: WKNavigationType, mainFrame: Bool, button: Int, event: NSEvent?, window: NSWindow?
    ) -> Bool {
        guard type == .linkActivated, mainFrame, button != 0, let event, let window, event.window === window else { return false }
        return [.leftMouseUp, .leftMouseDown, .otherMouseUp, .otherMouseDown].contains(event.type)
    }

    /// Content rules for a preview's web view: every load is blocked but the
    /// preview's own content, so a page cannot send anything anywhere with
    /// `fetch`, an image, a script or a WebSocket. A file preview loads only
    /// files (and inline data); a page only its own scheme, host and port (and
    /// WebSockets to that same host and port, which dev servers reload through).
    static func contentRules(page: URL?) -> String {
        // Content rule regexes have no alternation (`|`), so one pattern each.
        var allowed = ["^data:", "^blob:", "^about:"]
        if let page {
            allowed += originPatterns(page)
        } else {
            allowed.append("^file:")
        }
        let rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
            + allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
        let data = (try? JSONSerialization.data(withJSONObject: rules)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Removes WebRTC before a page's own scripts run, in every frame. Content
    /// rules never see its traffic: a peer connection reaches any STUN or TURN
    /// server a page names, whatever the rules block.
    static let withoutWebRTC = """
        for (const name of Object.getOwnPropertyNames(window)) {
            if (/^(webkit)?RTC/.test(name)) { try { delete window[name] } catch {} }
        }
        """

    /// `^http://localhost:8765[/?#]` and its WebSocket twin; nothing when the URL is not http(s).
    static func originPatterns(_ page: URL) -> [String] {
        guard let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = page.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return [] }
        let name = host.contains(":") ? "[\(host)]" : host
        let standard = scheme == "https" ? 443 : 80
        let port = page.port.flatMap { $0 == standard ? nil : ":\($0)" } ?? ""
        let rest = escaped(name + port) + "[/?#]"
        return ["^\(scheme)://" + rest, "^\(scheme == "https" ? "wss" : "ws")://" + rest]
    }

    private static func escaped(_ text: String) -> String {
        text.map { ".[]()*+?^$|\\{}".contains($0) ? "\\\($0)" : String($0) }.joined()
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

    /// What a file preview may read: the file's own folder (and below) when it
    /// is in the project, else the file alone.
    static func readAccess(for file: URL, root: String?) -> URL {
        guard let root, contains(URL(filePath: root, directoryHint: .isDirectory), file) else { return file }
        return file.deletingLastPathComponent()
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
        // Held back until the content rules are in place.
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
    private let content: WKUserContentController
    private weak var file: EditedFile?
    private(set) var loadedRevision = -1
    /// Nothing loads until the content rules are installed.
    private var rulesReady = false
    private var pendingLoad = false

    init(file: EditedFile, root: String?) {
        target = file.url
        folder = file.url.isFileURL ? PreviewPolicy.readAccess(for: file.url, root: root) : nil
        // Scripts only where pages need them: HTML and served pages, not images, PDFs or SVGs.
        let scripts = file.preview == .page || ["html", "htm", "xhtml"].contains(file.url.pathExtension.lowercased())
        guardian = PreviewGuardian(page: file.url.isFileURL ? nil : file.url, folder: folder, scripts: scripts)

        self.file = file
        content = WKUserContentController()
        if scripts {
            content.addUserScript(WKUserScript(source: PreviewPolicy.withoutWebRTC, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = content
        // Nothing kept between previews: no cookies, storage or cache on disk.
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        // WebRTC off in the engine (WebKit SPI, read by key-value coding through its
        // `_set…:` setter); the user script above is the fallback if the key goes away.
        if configuration.preferences.responds(to: NSSelectorFromString("_setPeerConnectionEnabled:")) {
            configuration.preferences.setValue(false, forKey: "peerConnectionEnabled")
        }
        configuration.defaultWebpagePreferences.allowsContentJavaScript = scripts
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        super.init(frame: .zero, configuration: configuration)
        navigationDelegate = guardian
        uiDelegate = guardian
        allowsBackForwardNavigationGestures = false
        allowsMagnification = true
        installRules(page: file.url.isFileURL ? nil : file.url)
    }

    /// Compiles and installs the content rules, then makes any load asked for
    /// meanwhile. If they cannot be compiled the preview never loads unrestricted:
    /// HTML and SVG show their source, anything else a short note.
    private func installRules(page: URL?) {
        let rules = PreviewPolicy.contentRules(page: page)
        let store = WKContentRuleListStore(url: FileManager.default.temporaryDirectory.appending(path: "Merlix-ContentRules"))
        let identifier = page.map { "page-" + PreviewPolicy.originPatterns($0).joined() } ?? "files"
        store?.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rules) { [weak self] list, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let list, error == nil else { return self.rulesFailed(error) }
                self.content.add(list)
                self.rulesReady = true
                if self.pendingLoad {
                    self.pendingLoad = false
                    self.load(revision: self.loadedRevision)
                }
            }
        }
        if store == nil { rulesFailed(nil) }
    }

    private func rulesFailed(_ error: Error?) {
        logger.error("preview content rules failed: \(error?.localizedDescription ?? "no store", privacy: .public)")
        pendingLoad = false
        if file?.preview == .document {
            file?.showsSource = true
        } else {
            loadHTMLString("<p style=\"font: 13px -apple-system; color: gray\">This preview could not be shown safely.</p>", baseURL: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Loads the file (reading only within its project folder) or the page.
    /// Again later, a file comes back to itself after any link followed inside
    /// the folder; a page reloads where it is.
    func load(revision: Int) {
        let first = loadedRevision < 0 || url == nil
        loadedRevision = revision
        guard rulesReady else {
            pendingLoad = true
            return
        }
        if let folder {
            loadFileURL(target, allowingReadAccessTo: folder)
        } else if !first {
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
        // No target frame: a link to a new window (target="_blank"), which counts as the main frame.
        let clicked = PreviewPolicy.isRealClick(
            action.navigationType, mainFrame: action.targetFrame?.isMainFrame ?? true, button: action.buttonNumber,
            event: NSApp.currentEvent, window: webView.window)
        let decision = PreviewPolicy.decide(url, page: page, folder: folder, userClicked: clicked)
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

    /// `window.open` and links to a new window: never a window here; a web link
    /// really clicked goes to the browser, a script's `window.open` nowhere.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let clicked = PreviewPolicy.isRealClick(
            action.navigationType, mainFrame: true, button: action.buttonNumber, event: NSApp.currentEvent, window: webView.window)
        if let url = action.request.url, PreviewPolicy.decide(url, page: nil, folder: nil, userClicked: clicked) == .browser {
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
