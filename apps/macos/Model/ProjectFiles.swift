import CoreServices
import Foundation
import Observation

/// A file or folder in the files panel. Folders have children; files do not.
struct FileNode: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    var children: [FileNode]?

    var id: String { path }
    var isDirectory: Bool { children != nil }
}

/// A file open in the editor: the text being edited and what is on disk.
/// Preview tabs are kept the same way: a page, image or PDF has no text.
@Observable
final class EditedFile {
    let url: URL
    /// Shown rendered rather than as text: HTML and SVG (with their source a
    /// click away), images and PDFs, and pages served on this Mac.
    let preview: Preview?
    /// An HTML or SVG preview showing its source in the editor instead.
    var showsSource = false
    /// Bumped when the previewed file changes on disk, so the preview reloads.
    private(set) var previewRevision = 0
    /// The preview's web view, kept while the tab is open so switching tabs does not reload it.
    @ObservationIgnored var previewView: AnyObject?
    var text: String
    private(set) var savedText: String
    /// Bumped when the text is replaced from disk, so the editor reloads it.
    private(set) var revision = 0
    /// The file changed on disk while it had unsaved edits.
    private(set) var changedOnDisk = false
    /// The file was deleted or moved away on disk.
    private(set) var deletedOnDisk = false
    /// Keep Mine on a deleted file: the next save writes it again.
    private var savedMissing = false
    /// A line the editor should scroll to and select, once.
    var revealLine: Int?
    /// Its own undo history, which survives switching tabs; the window's
    /// would be shared by every editor and the terminal.
    @ObservationIgnored let undoManager = UndoManager()

    var isDirty: Bool { savedMissing || text != savedText }

    /// Why a save did not write: the disk no longer holds what the editor started from.
    enum DiskConflict: LocalizedError {
        case changed, deleted

        var errorDescription: String? {
            switch self {
            case .changed: "It changed on disk since Merlix read it. Reload it, or keep yours and save again."
            case .deleted: "It was deleted or moved on disk. Keep yours to save it there again."
            }
        }
    }

    enum Preview {
        /// HTML or SVG: text that renders.
        case document
        /// An image or PDF.
        case media
        /// A page served on this Mac (localhost).
        case page

        /// What a file of this name previews as, if anything.
        static func kind(of url: URL) -> Preview? {
            switch url.pathExtension.lowercased() {
            case "html", "htm", "xhtml", "svg": .document
            case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff", "ico", "pdf": .media
            default: nil
            }
        }
    }

    init(url: URL, text: String, preview: Preview? = nil) {
        self.url = url
        self.text = text
        self.preview = preview
        savedText = text
    }

    /// Only text is ever written back; an image or a page has none.
    var hasText: Bool { preview != .media && preview != .page }

    enum ReadError: Error { case unreadable, tooLarge, binary }

    /// Reads a UTF-8 text file, checking its size before reading any of it.
    static func readText(_ url: URL) -> Result<String, ReadError> {
        var info = stat()
        // Only regular files: reading a FIFO would block for good.
        guard stat(url.path(percentEncoded: false), &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return .failure(.unreadable)
        }
        guard info.st_size <= ProjectFiles.largeFile * 5 else { return .failure(.tooLarge) }
        guard let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
        guard !data.prefix(8000).contains(0), let text = String(data: data, encoding: .utf8) else {
            return .failure(.binary)
        }
        return .success(text)
    }

    private func readDisk() -> String? {
        try? Self.readText(url).get()
    }

    /// Writes the text, unless the disk changed since it was read: then the
    /// Changed or Deleted on Disk bar shows and the save throws.
    func save() throws {
        guard hasText else { return }
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            if !savedMissing {
                deletedOnDisk = true
                throw DiskConflict.deleted
            }
        } else if let disk = readDisk(), savedMissing || disk != savedText {
            savedMissing = false
            deletedOnDisk = false
            changedOnDisk = true
            throw DiskConflict.changed
        }
        // To the link's target: an atomic write to the link would replace it with a plain file.
        try text.write(to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
        savedText = text
        savedMissing = false
        changedOnDisk = false
        deletedOnDisk = false
        previewRevision += 1
    }

    /// Keeps the edits over what is on disk now; the next save replaces it.
    func keepMine() {
        if deletedOnDisk {
            savedMissing = true
        } else if let disk = readDisk() {
            savedText = disk
        }
        changedOnDisk = false
        deletedOnDisk = false
    }

    /// Takes the disk's version; unsaved edits are lost.
    func reload() {
        guard hasText, let disk = readDisk() else { return }
        savedText = disk
        savedMissing = false
        changedOnDisk = false
        deletedOnDisk = false
        replaceText(disk)
        previewRevision += 1
    }

    /// Loads the preview again, as it is now on disk or on the server.
    func reloadPreview() {
        previewRevision += 1
    }

    /// Replaces the text from outside the editor, which then shows it.
    func replaceText(_ new: String) {
        text = new
        revision += 1
        undoManager.removeAllActions()
    }

    /// Called when the file changed on disk: reload it, unless that would
    /// throw away edits, in which case ask.
    func diskChanged() {
        guard url.isFileURL else { return }
        guard hasText else {
            previewRevision += 1
            return
        }
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            if !savedMissing {
                changedOnDisk = false
                deletedOnDisk = true
            }
            return
        }
        if deletedOnDisk || savedMissing {
            // Back again, from a checkout or an undo of the delete.
            deletedOnDisk = false
            savedMissing = false
        }
        guard let disk = readDisk(), disk != savedText else { return }
        if isDirty {
            changedOnDisk = true
        } else {
            reload()
        }
    }
}

/// The files of the selected session's project, kept current while Claude
/// creates, edits and deletes them, and the file open in the editor.
@Observable
final class ProjectFiles {
    static let shared = ProjectFiles()

    private(set) var root: String?
    private(set) var nodes: [FileNode] = []
    private(set) var loading = false
    /// The list stops at `fileLimit` files; the panel says so.
    private(set) var truncated = false
    var openFile: EditedFile?
    /// Files opened in tabs over the terminal, per project folder.
    private(set) var tabs: [String: [EditedFile]] = [:]
    /// The tab each project's card shows; no entry means the terminal.
    var activeTab: [String: URL] = [:]
    /// Why the last file could not be opened (binary, too large).
    var openError: String?

    /// Files larger than this open read-only and without colours.
    static let largeFile = 2_000_000
    nonisolated static let fileLimit = 20_000

    /// Each project keeps the file it had open, unsaved edits included.
    @ObservationIgnored private var buffers: [String: EditedFile] = [:]
    @ObservationIgnored private var stream: FSEventStreamRef?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// The panel or the palette's path list, while either is on screen. With
    /// neither, changes only mark the list stale, to be read when one appears.
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var stale = false
    /// The shown folder has been listed at least once.
    @ObservationIgnored private var listed = false

    /// Every file in the list, as absolute paths, in the list's order.
    var filePaths: [String] {
        var paths: [String] = []
        func add(_ nodes: [FileNode]) {
            for node in nodes {
                if let children = node.children { add(children) } else { paths.append(node.path) }
            }
        }
        add(nodes)
        return paths
    }

    /// Shows `path`'s files; nothing changes if it is already shown.
    func show(_ path: String?) {
        guard path != root else { return }
        stopWatching()
        if let root { buffers[root] = openFile }
        root = path
        nodes = []
        truncated = false
        listed = false
        loading = false
        refreshTask?.cancel()
        // Taken out, so a file closed later is not still counted as unsaved.
        openFile = path.flatMap { buffers.removeValue(forKey: $0) }
        openError = nil
        // Changes made while this project was not being watched.
        if let path {
            for file in tabs[path] ?? [] { file.diskChanged() }
            openFile?.diskChanged()
        }
        guard let path else { return }
        refresh()
        watch(path)
    }

    /// Lists the folder again; `settling` waits for a burst of changes (a
    /// build, a checkout) to end first.
    func refresh(settling: Bool = false) {
        guard let root else { return }
        guard viewers > 0 else {
            stale = true
            return
        }
        stale = false
        loading = !listed
        refreshTask?.cancel()
        refreshTask = Task {
            if settling {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            let (tree, truncated) = await Task.detached { Self.tree(at: root) }.value
            guard !Task.isCancelled, self.root == root else { return }
            if tree != nodes { nodes = tree }
            if truncated != self.truncated { self.truncated = truncated }
            listed = true
            loading = false
        }
    }

    func listAppeared() {
        viewers += 1
        if stale || !listed { refresh() }
    }

    func listDisappeared() {
        viewers = max(0, viewers - 1)
    }

    /// Shows `path` in the panel, or brings its tab forward if it has one, so
    /// a file is never open twice with edits drifting apart.
    func open(_ path: String) {
        // Rendered files open beside the terminal, where there is room to see them.
        if EditedFile.Preview.kind(of: URL(filePath: path)) != nil {
            openInTab(path: path)
            return
        }
        openError = nil
        if let root, let tab = tabs[root]?.first(where: { Self.same($0.url, path) }) {
            activeTab[root] = tab.url
            return
        }
        if let openFile, Self.same(openFile.url, path) { return }
        if let file = load(path) { openFile = file }
    }

    /// Reads a text file; on failure says why in `openError`.
    private func load(_ path: String) -> EditedFile? {
        let url = URL(filePath: path)
        let preview = EditedFile.Preview.kind(of: url)
        if preview == .media {
            guard FileManager.default.isReadableFile(atPath: path) else {
                openError = "Merlix could not read this file."
                return nil
            }
            return EditedFile(url: url, text: "", preview: .media)
        }
        switch EditedFile.readText(url) {
        case .success(let text):
            return EditedFile(url: url, text: text, preview: preview)
        case .failure(.unreadable):
            openError = "Merlix could not read this file."
        case .failure(.tooLarge):
            openError = "This file is too large to open here."
        case .failure(.binary):
            openError = "This looks like a binary file."
        }
        return nil
    }

    /// The same file however its path is spelt: /tmp or /private/tmp, through
    /// a symlink, with `..` in it.
    nonisolated private static func same(_ url: URL, _ path: String) -> Bool {
        same(url, URL(filePath: path))
    }

    nonisolated private static func same(_ a: URL, _ b: URL) -> Bool {
        guard a != b else { return true }
        guard a.isFileURL, b.isFileURL else { return false }
        return realPath(a.path(percentEncoded: false)) == realPath(b.path(percentEncoded: false))
    }

    /// Open files with edits not yet saved, in any project.
    var unsavedFiles: [EditedFile] {
        (Array(buffers.values) + [openFile].compactMap { $0 } + tabs.values.flatMap { $0 }).filter(\.isDirty)
            .reduce(into: [EditedFile]()) { list, file in if !list.contains(where: { $0 === file }) { list.append(file) } }
    }

    // MARK: Tabs

    func activeFile(in root: String) -> EditedFile? {
        guard let url = activeTab[root] else { return nil }
        return tabs[root]?.first { $0.url == url }
    }

    /// The file ⌘S saves when no editor has focus: the tab on show, else the one in the panel.
    var currentFile: EditedFile? {
        root.flatMap { activeFile(in: $0) } ?? openFile
    }

    /// Moves `file` from the panel into a tab of the current project (or
    /// focuses its tab if it already has one), keeping any unsaved edits.
    func openInTab(_ file: EditedFile) {
        guard let root else { return }
        if openFile === file { openFile = nil }
        var list = tabs[root] ?? []
        let shown: EditedFile
        if let existing = list.first(where: { Self.same($0.url, file.url) }) {
            if existing !== file, file.isDirty { existing.replaceText(file.text) }
            shown = existing
        } else {
            list.append(file)
            shown = file
        }
        tabs[root] = list
        activeTab[root] = shown.url
    }

    /// Returns false when the file cannot be shown as text.
    @discardableResult
    func openInTab(path: String, line: Int? = nil) -> Bool {
        openError = nil
        // The panel's copy moves over with its edits; anything else is read
        // without touching the panel.
        let file = root.flatMap { tabs[$0] }?.first(where: { Self.same($0.url, path) })
            ?? openFile.flatMap { Self.same($0.url, path) ? $0 : nil }
            ?? load(path)
        guard let file else { return false }
        file.revealLine = line
        openInTab(file)
        return true
    }

    /// A page served on this Mac, in a preview tab of the current project.
    /// Returns false when no project is shown to hold the tab.
    @discardableResult
    func openPage(_ url: URL) -> Bool {
        guard let root else { return false }
        if let existing = tabs[root]?.first(where: { $0.url == url }) {
            activeTab[root] = existing.url
            existing.reloadPreview()
        } else {
            openInTab(EditedFile(url: url, text: "", preview: .page))
        }
        return true
    }

    func closeTab(_ file: EditedFile, in root: String) {
        tabs[root]?.removeAll { $0 === file }
        if activeTab[root] == file.url { activeTab[root] = nil }
    }

    /// Creates an empty file at `name` (which may include folders) inside
    /// `folder`, and returns its path.
    func createFile(named name: String, in folder: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.split(separator: "/").contains("..") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let url = URL(filePath: folder, directoryHint: .isDirectory).appending(path: trimmed)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url, options: .withoutOverwriting)
        refresh()
        return url.path(percentEncoded: false)
    }

    // MARK: Listing

    /// Folders the listing skips when the project is not a git repository.
    nonisolated private static let skipped: Set<String> = [
        "node_modules", ".git", ".build", "build", "dist", "DerivedData", "Pods", ".next", ".turbo", "vendor",
    ]

    /// The project's files: git's own list when it is a repository, so
    /// ignored files stay out; otherwise a walk that skips build folders.
    nonisolated static func tree(at root: String) -> (nodes: [FileNode], truncated: Bool) {
        let paths = gitFiles(at: root) ?? walkedFiles(at: root)
        return (build(paths.prefix(fileLimit), root: root), paths.count >= fileLimit)
    }

    /// Tracked and untracked files, each once (a conflicted file has an index
    /// entry per side), without the ones deleted but not yet staged.
    nonisolated private static func gitFiles(at root: String) -> [String]? {
        // Untracked files mean a walk of the whole folder; not at home or the disk root.
        let others = ProjectIcons.isHomeOrRoot(URL(filePath: root, directoryHint: .isDirectory)) ? [] : ["--others"]
        guard let files = git(["ls-files", "--cached"] + others + ["--exclude-standard", "--deduplicate", "-z"], at: root)
        else { return nil }
        let deleted = Set(git(["ls-files", "--deleted", "-z"], at: root) ?? [])
        return deleted.isEmpty ? files : files.filter { !deleted.contains($0) }
    }

    nonisolated private static func git(_ arguments: [String], at root: String) -> [String]? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-C", root] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }

    nonisolated private static func walkedFiles(at root: String) -> [String] {
        let base = URL(filePath: root, directoryHint: .isDirectory)
        guard let walker = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants])
        else { return [] }
        // At home or the disk root only the files at the top: below are folders macOS protects.
        let topOnly = ProjectIcons.isHomeOrRoot(base)
        var paths: [String] = []
        for case let url as URL in walker {
            if skipped.contains(url.lastPathComponent) || walker.level > 8 {
                walker.skipDescendants()
                continue
            }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if topOnly && isDirectory { walker.skipDescendants() }
            if !isDirectory {
                // The enumerator may hand back the real path (/private/tmp for /tmp),
                // so the folder's own path cannot simply be cut off the front.
                paths.append(url.pathComponents.suffix(walker.level).joined(separator: "/"))
            }
            if paths.count >= fileLimit { break }
        }
        return paths
    }

    /// Turns relative paths into a tree: folders first, then files, by name.
    nonisolated private final class Folder {
        var folders: [String: Folder] = [:]
        var files: [String] = []
    }

    nonisolated private static func build(_ paths: ArraySlice<String>, root: String) -> [FileNode] {
        let top = Folder()
        for path in paths {
            var folder = top
            let parts = path.split(separator: "/").map(String.init)
            for part in parts.dropLast() {
                if let next = folder.folders[part] {
                    folder = next
                } else {
                    let next = Folder()
                    folder.folders[part] = next
                    folder = next
                }
            }
            if let file = parts.last { folder.files.append(file) }
        }
        let base = root.hasSuffix("/") ? root : root + "/"
        func nodes(_ folder: Folder, prefix: String) -> [FileNode] {
            let order: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
            let folders = folder.folders.keys.sorted(by: order).map { name in
                FileNode(path: base + prefix + name, name: name, children: nodes(folder.folders[name]!, prefix: prefix + name + "/"))
            }
            let files = folder.files.sorted(by: order).map { FileNode(path: base + prefix + $0, name: $0, children: nil) }
            return folders + files
        }
        return nodes(top, prefix: "")
    }

    // MARK: Watching

    /// FSEvents on the project: the tree refreshes and the open file reloads
    /// when something on disk changes, whoever changed it.
    private func watch(_ path: String) {
        var context = FSEventStreamContext()
        guard let stream = FSEventStreamCreate(
            nil, Self.eventCallback(), &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// Built outside the main actor: FSEvents calls it on a background queue,
    /// and a main-actor closure would trap there. The paths become Strings
    /// before hopping to the main queue.
    nonisolated private static func eventCallback() -> FSEventStreamCallback {
        { _, _, count, paths, _, _ in
            let changed = Array(UnsafeBufferPointer(
                start: paths.assumingMemoryBound(to: UnsafePointer<CChar>.self), count: count
            )).map { String(cString: $0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ProjectFiles.shared.filesChanged(changed) }
            }
        }
    }

    nonisolated private static func realPath(_ path: String) -> String {
        func resolved(_ path: String) -> String? {
            realpath(path, nil).map { pointer in
                defer { free(pointer) }
                return String(cString: pointer)
            }
        }
        // A deleted file has no real path, but its folder still does.
        let name = (path as NSString).lastPathComponent
        return resolved(path)
            ?? resolved((path as NSString).deletingLastPathComponent).map { ($0 as NSString).appendingPathComponent(name) }
            ?? path
    }

    /// What a page in a preview may load beside it: styles, scripts, images, fonts, other pages.
    nonisolated private static let pageResources: Set<String> = [
        "css", "js", "mjs", "json", "html", "htm", "xhtml", "svg", "png", "jpg", "jpeg", "gif", "webp", "avif", "ico",
        "woff", "woff2", "ttf", "otf",
    ]

    /// Whether a file the page at `path` could load, in its folder or below, is among `changed`.
    nonisolated private static func touchesPage(at path: String, _ changed: Set<String>) -> Bool {
        let folder = (path as NSString).deletingLastPathComponent + "/"
        return changed.contains { $0.hasPrefix(folder) && pageResources.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    private func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func filesChanged(_ paths: [String]) {
        // .git churns on every command; its changes do not alter the tree.
        let relevant = paths.filter { !$0.contains("/.git/") }
        guard !relevant.isEmpty else { return }
        // FSEvents reports real paths: /private/tmp, symlinks followed.
        let changed = Set(relevant)
        let open = [openFile].compactMap { $0 } + (root.flatMap { tabs[$0] } ?? [])
        for file in open where file.url.isFileURL {
            let path = Self.realPath(file.url.path(percentEncoded: false))
            if changed.contains(path) {
                file.diskChanged()
            } else if file.preview == .document, Self.touchesPage(at: path, changed) {
                file.reloadPreview()
            }
        }
        refresh(settling: true)
    }
}
