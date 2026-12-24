import Foundation

/// Whether Gantry offers to import a project's existing Claude Code
/// conversations when the project is opened.
public enum TranscriptImportPreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case ask
    case always
    case never

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ask: return "Ask"
        case .always: return "Always import"
        case .never: return "Never import"
        }
    }
}

/// How Gantry removes a Claude Code transcript when its session is deleted.
public enum TranscriptDeletionMode: Sendable {
    /// Move the file to the macOS Trash so it stays recoverable.
    case trash
    /// Delete the file immediately. Used by tests so they never touch the Trash.
    case permanent
}

/// Reads the JSONL transcripts Claude Code keeps under
/// `~/.claude/projects/<encoded-path>/` and turns them into Gantry sessions.
/// Imported sessions keep Claude Code's session ID so they continue with
/// `--resume` instead of starting over.
public enum ClaudeTranscriptImporter {
    /// Claude Code honours `CLAUDE_CONFIG_DIR`; otherwise it uses `~/.claude`.
    public static func projectsDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let config = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let root = config.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".claude", isDirectory: true)
        return root.appendingPathComponent("projects", isDirectory: true)
    }

    /// Claude Code names a project's folder by replacing every
    /// non-alphanumeric character of its absolute path with `-`.
    public static func encodedName(forProjectPath path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Transcripts for `projectPath` whose session is not in `knownSessionIDs`.
    public static func transcriptURLs(
        forProjectPath projectPath: String,
        excluding knownSessionIDs: Set<UUID>,
        projectsDirectory: URL = projectsDirectory()
    ) -> [URL] {
        let directory = projectsDirectory.appendingPathComponent(
            encodedName(forProjectPath: projectPath),
            isDirectory: true
        )
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        return files.filter { url in
            guard url.pathExtension == "jsonl",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return false }
            return !knownSessionIDs.contains(id)
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Session IDs an import leaves out: chats Gantry already holds and, unless
    /// `includingDeleted`, chats deleted in Gantry. A Claude Code process that
    /// still has a deleted chat open can write its transcript again at any time.
    public static func excludedSessionIDs(
        projects: [Project],
        deleted: Set<UUID>?,
        includingDeleted: Bool
    ) -> Set<UUID> {
        let held = Set(projects.flatMap(\.sessions).map(\.claudeSessionID))
        return includingDeleted ? held : held.union(deleted ?? [])
    }

    /// Adds parsed sessions to a project and returns the added ones. Chats can
    /// be imported or deleted while a transcript is parsed, so the exclusions
    /// apply again here. Importing a deleted chat forgets its deletion.
    public static func add(
        _ sessions: [ChatSession],
        to projectID: UUID,
        in projects: inout [Project],
        deleted: inout Set<UUID>?,
        includingDeleted: Bool
    ) -> [ChatSession] {
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return [] }
        let excluded = excludedSessionIDs(
            projects: projects,
            deleted: deleted,
            includingDeleted: includingDeleted
        )
        let added = sessions.filter { !excluded.contains($0.claudeSessionID) }
        projects[index].sessions += added
        deleted?.subtract(added.map(\.claudeSessionID))
        return added
    }

    /// The transcript file Claude Code writes for one session.
    public static func transcriptURL(
        forProjectPath projectPath: String,
        sessionID: UUID,
        projectsDirectory: URL = projectsDirectory()
    ) -> URL {
        projectsDirectory
            .appendingPathComponent(encodedName(forProjectPath: projectPath), isDirectory: true)
            .appendingPathComponent("\(sessionID.uuidString.lowercased()).jsonl")
    }

    /// The transcript that exists on disk for a session, if any. Claude Code
    /// has written both uppercase and lowercase UUID file names, so match the
    /// UUID case-insensitively instead of guessing the spelling.
    public static func existingTranscriptURL(
        forProjectPath projectPath: String,
        sessionID: UUID,
        projectsDirectory: URL = projectsDirectory()
    ) -> URL? {
        let directory = projectsDirectory.appendingPathComponent(
            encodedName(forProjectPath: projectPath),
            isDirectory: true
        )
        let upper = directory.appendingPathComponent("\(sessionID.uuidString).jsonl")
        let lower = transcriptURL(
            forProjectPath: projectPath,
            sessionID: sessionID,
            projectsDirectory: projectsDirectory
        )
        if FileManager.default.fileExists(atPath: lower.path) { return lower }
        if FileManager.default.fileExists(atPath: upper.path) { return upper }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        return files.first { url in
            url.pathExtension == "jsonl"
                && UUID(uuidString: url.deletingPathExtension().lastPathComponent) == sessionID
        }
    }

    /// Removes a session's transcript so Claude Code no longer lists it. That
    /// alone does not keep the chat deleted; see `excludedSessionIDs`. Returns
    /// false when the session has no transcript on disk yet.
    @discardableResult
    public static func deleteTranscript(
        forProjectPath projectPath: String,
        sessionID: UUID,
        projectsDirectory: URL = projectsDirectory(),
        mode: TranscriptDeletionMode = .trash
    ) throws -> Bool {
        guard let url = existingTranscriptURL(
            forProjectPath: projectPath,
            sessionID: sessionID,
            projectsDirectory: projectsDirectory
        ) else { return false }
        switch mode {
        case .trash:
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        case .permanent:
            try FileManager.default.removeItem(at: url)
        }
        return true
    }

    /// Returns nil when the file is unreadable or holds no visible conversation.
    public static func session(
        fromTranscript url: URL,
        model: ModelChoice = .automatic,
        permissionMode: PermissionMode = .ask,
        providerID: UUID? = nil
    ) -> ChatSession? {
        guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let (turns, context) = turns(fromTranscript: contents)
        guard turns.contains(where: { $0.role == .user }) else { return nil }

        var session = ChatSession(
            claudeSessionID: id,
            createdAt: turns.first?.createdAt ?? .now,
            updatedAt: turns.last?.createdAt ?? .now,
            turns: turns,
            model: model,
            permissionMode: permissionMode,
            claudeStarted: true,
            providerID: providerID
        )
        if let prompt = session.firstUserPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prompt.isEmpty {
            session.title = String(prompt.split(separator: "\n").first?.prefix(80) ?? "Imported session")
        } else {
            session.title = "Imported session"
        }
        session.actualModelName = turns.last(where: { $0.role == .assistant })?.usage?.modelName
        session.totalCostUSD = turns.compactMap(\.usage).reduce(0) { $0 + $1.costUSD }
        session.contextTokens = context?.tokens
        session.contextModelName = context?.model
        return session
    }

    /// Also returns the prompt size of the last API call, which the context meter shows.
    static func turns(
        fromTranscript contents: String
    ) -> (turns: [ConversationTurn], context: (tokens: Int, model: String)?) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var turns: [ConversationTurn] = []
        var counted: Set<String> = []
        var context: (tokens: Int, model: String)?

        for line in contents.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let object = (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue,
                  // Meta lines are injected context; sidechains are subagent runs.
                  object["isMeta"]?.boolValue != true,
                  object["isSidechain"]?.boolValue != true else { continue }
            let createdAt = object["timestamp"]?.stringValue.flatMap(formatter.date(from:)) ?? .now

            switch object["type"]?.stringValue {
            case "user":
                if let prompt = userPrompt(object["message"]?["content"]) {
                    turns.append(ConversationTurn(role: .user, createdAt: createdAt, blocks: [.makeText(prompt)]))
                    continue
                }
                for case .toolResults(let results) in ClaudeStreamParser.parse(line: String(line)) {
                    apply(results, to: &turns)
                }
            case "assistant":
                for case .assistant(let message) in ClaudeStreamParser.parse(line: String(line)) {
                    // Claude Code writes one line per content block; merge them into one turn.
                    if turns.last?.role != .assistant {
                        turns.append(ConversationTurn(role: .assistant, createdAt: createdAt))
                    }
                    let index = turns.count - 1
                    for content in message.content {
                        switch content {
                        case .text(let text):
                            turns[index].blocks.append(.makeText(text))
                        case .thinking(let text):
                            turns[index].blocks.append(.makeThinking(text))
                        case .toolUse(let id, let name, let input, let displayName):
                            turns[index].blocks.append(.makeTool(ToolActivity(
                                id: id,
                                name: name,
                                displayName: displayName,
                                input: input,
                                status: .interrupted,
                                startedAt: createdAt
                            )))
                        }
                    }
                    guard let model = message.model, model != "<synthetic>" else { continue }
                    var usage = turns[index].usage ?? TurnUsage()
                    usage.modelName = model
                    // Every content-block line of one API response repeats its usage; count it once.
                    if let tokens = message.usage,
                       counted.insert(message.apiMessageID ?? UUID().uuidString).inserted {
                        let response = TurnUsage(
                            inputTokens: tokens.inputTokens,
                            outputTokens: tokens.outputTokens,
                            cacheReadTokens: tokens.cacheReadTokens,
                            cacheCreationTokens: tokens.cacheCreationTokens
                        )
                        usage.inputTokens += response.inputTokens
                        usage.outputTokens += response.outputTokens
                        usage.cacheReadTokens += response.cacheReadTokens
                        usage.cacheCreationTokens += response.cacheCreationTokens
                        usage.costUSD += ModelCostEstimator.cost(of: response, model: model, at: createdAt) ?? 0
                        context = (tokens.contextTokens, model)
                    }
                    turns[index].usage = usage
                }
            default:
                continue
            }
        }
        return (turns.filter(\.hasVisibleContent), context)
    }

    /// A typed prompt is either a plain string or text blocks; tool results are not prompts.
    private static func userPrompt(_ content: JSONValue?) -> String? {
        let text: String
        if let string = content?.stringValue {
            text = string
        } else {
            let blocks = content?.arrayValue ?? []
            guard !blocks.contains(where: { $0["type"]?.stringValue == "tool_result" }) else { return nil }
            text = blocks.compactMap { $0["type"]?.stringValue == "text" ? $0["text"]?.stringValue : nil }
                .joined(separator: "\n\n")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !commandEchoTags.contains(where: { trimmed.hasPrefix("<\($0)>") }) else { return nil }
        return trimmed
    }

    /// Tags Claude Code wraps slash-command and local-command echoes in. Other
    /// markup, such as pasted HTML, is a real prompt.
    private static let commandEchoTags = [
        "command-name", "command-message", "command-args",
        "local-command-stdout", "local-command-stderr", "local-command-caveat",
        "bash-input", "bash-stdout", "bash-stderr",
    ]

    private static func apply(_ results: [ClaudeToolResult], to turns: inout [ConversationTurn]) {
        for result in results {
            for turnIndex in turns.indices.reversed() {
                guard let blockIndex = turns[turnIndex].blocks.firstIndex(where: {
                    $0.tool?.id == result.toolUseID
                }) else { continue }
                turns[turnIndex].blocks[blockIndex].tool?.resultText = result.text
                turns[turnIndex].blocks[blockIndex].tool?.isError = result.isError
                turns[turnIndex].blocks[blockIndex].tool?.status = result.isError ? .failed : .completed
                break
            }
        }
    }
}
