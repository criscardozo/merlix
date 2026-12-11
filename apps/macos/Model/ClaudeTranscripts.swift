import Foundation

/// An earlier Claude Code conversation in a folder, which a new session can resume.
struct ClaudeConversation: Identifiable, Hashable, Sendable {
    let id: String
    let transcriptPath: String
    let title: String
    let modified: Date
}

/// How full Claude's context window was at its last reply: the prompt it was sent
/// (input plus cache reads and writes) against the model's window.
struct ContextUsage: Equatable, Sendable {
    let used: Int
    let window: Int
    let model: String

    var fraction: Double { min(1, Double(used) / Double(window)) }
}

/// Reads Claude Code's transcripts: `~/.claude/projects/<folder path with
/// every other character as "-">/<session id>.jsonl`.
nonisolated enum ClaudeTranscripts {
    static func directory(for folder: String) -> URL {
        // Claude names the directory after the real path (/tmp is /private/tmp).
        // URL.resolvingSymlinksInPath strips /private instead, so use realpath.
        let real = realpath(folder, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? folder
        let trimmed = real.hasSuffix("/") && real.count > 1 ? String(real.dropLast()) : real
        // Only ASCII letters and digits survive, and anything else becomes one
        // "-" per UTF-16 unit, as in Claude's JavaScript: "año" is "a-o".
        let encoded = String(decoding: trimmed.utf16.map { unit -> UInt16 in
            switch unit {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: unit
            default: 0x2D
            }
        }, as: UTF16.self)
        return URL.homeDirectory.appending(path: ".claude/projects/\(encoded)", directoryHint: .isDirectory)
    }

    /// Where Claude will write the transcript of conversation `id` started in `folder`.
    static func transcript(for id: String, in folder: String) -> URL {
        directory(for: folder).appending(path: "\(id).jsonl")
    }

    static func conversations(in folder: String, limit: Int = 20) -> [ClaudeConversation] {
        transcripts(in: directory(for: folder))
            .prefix(limit * 2)
            .compactMap { url, modified in
                guard let title = title(of: url) else { return nil }
                return ClaudeConversation(
                    id: url.deletingPathExtension().lastPathComponent,
                    transcriptPath: url.path, title: title, modified: modified)
            }
            .prefix(limit)
            .map { $0 }
    }

    /// The conversation id of the most recently written transcript in `folder`,
    /// from the listing alone: cheap enough to ask before reading any of them.
    static func newestID(in folder: String) -> String? {
        transcripts(in: directory(for: folder)).first?.url.deletingPathExtension().lastPathComponent
    }

    /// A directory's transcripts, most recently written first.
    static func transcripts(in directory: URL) -> [(url: URL, modified: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { $0.pathExtension == "jsonl" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
    }

    /// Claude's own title for the conversation (the last `ai-title` record), else
    /// its first typed prompt. Nil when nobody ever typed anything.
    private static func title(of url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var aiTitle: String?
        var firstPrompt: String?
        for line in text.split(separator: "\n") {
            if line.contains("\"ai-title\""), let record = json(line), let value = record["aiTitle"] as? String {
                aiTitle = value
            } else if firstPrompt == nil, line.contains("\"type\":\"user\""),
                      let record = json(line), let message = record["message"] as? [String: Any],
                      let content = message["content"] as? String,
                      !content.hasPrefix("<"), !content.isEmpty {
                firstPrompt = content
            }
        }
        let title = aiTitle ?? firstPrompt
        return title.map { String($0.split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces) }
    }

    // MARK: Context

    /// The context used at the last assistant reply in a transcript. Reads only
    /// the end of the file, more of it while no reply turns up (single records
    /// can be megabytes), and gives up after 16 MB. Nil without a reply or for a
    /// model whose window is not known.
    static func contextUsage(at path: String) -> ContextUsage? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }
        let marker = Data("\"type\":\"assistant\"".utf8)
        var span: UInt64 = 256 * 1024
        while true {
            let start = size > span ? size - span : 0
            guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return nil }
            var lines = data.split(separator: UInt8(ascii: "\n"))
            // The first line is cut short unless the read began at the start of the file.
            if start > 0, !lines.isEmpty { lines.removeFirst() }
            for line in lines.reversed() where line.firstRange(of: marker) != nil {
                if let usage = contextUsage(record: line) { return usage }
            }
            guard start > 0, span < 16 * 1024 * 1024 else { return nil }
            span *= 4
        }
    }

    private static func contextUsage(record line: Data) -> ContextUsage? {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              record["type"] as? String == "assistant", record["isSidechain"] as? Bool != true,
              let message = record["message"] as? [String: Any],
              let model = message["model"] as? String, model != "<synthetic>",
              var usage = message["usage"] as? [String: Any]
        else { return nil }
        // With server-side tools one reply spans several requests; the last one is the context now.
        if let last = (usage["iterations"] as? [[String: Any]])?.last { usage = last }
        let used = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .reduce(0) { $0 + ((usage[$1] as? Int) ?? 0) }
        guard used > 0, let window = contextWindow(model: model, used: used) else { return nil }
        return ContextUsage(used: used, window: window, model: model)
    }

    /// From Claude Code's model docs: Fable, Sonnet 5 and later, Haiku 5.5 and
    /// later and Opus 4.7 and later run with 1M tokens; older models with 200K,
    /// or 1M in their `[1m]` variant, which only shows once more than 200K is used.
    static func contextWindow(model: String, used: Int) -> Int? {
        let name = model.lowercased()
        let million = 1_000_000
        let window: Int
        if name.contains("[1m]") || name.contains("fable") {
            window = million
        } else if let version = version(of: "opus", in: name) {
            window = version >= 4.7 ? million : 200_000
        } else if let version = version(of: "sonnet", in: name) {
            window = version >= 5 ? million : 200_000
        } else if let version = version(of: "haiku", in: name) {
            window = version >= 5.5 ? million : 200_000
        } else if name.hasPrefix("claude-") {
            // Older ids put the version first ("claude-3-5-sonnet-…").
            window = 200_000
        } else {
            return nil
        }
        return used > window ? million : window
    }

    /// "claude-opus-4-5-20251101" → 4.5; nil when the family is not followed by a version.
    private static func version(of family: String, in name: String) -> Double? {
        guard let range = name.range(of: family + "-") else { return nil }
        let parts = name[range.upperBound...].split(separator: "-")
        // "claude-3-opus-20240229" has a date where the version would be.
        guard let major = parts.first.flatMap({ Int($0) }), major < 100 else { return nil }
        let minor = parts.dropFirst().first.flatMap { $0.count <= 2 ? Int($0) : nil } ?? 0
        return Double(major) + Double(minor) / 10
    }

    private static func json(_ line: Substring) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
}
