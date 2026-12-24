import Foundation
import Testing
@testable import GantryCore

@Test func encodesProjectPathLikeClaudeCode() {
    #expect(ClaudeTranscriptImporter.encodedName(forProjectPath: "/Volumes/Disque Dev/my.app") == "-Volumes-Disque-Dev-my-app")
}

@Test func importsTranscriptAsResumableSession() throws {
    let root = GantryTestTempRoot.url.appendingPathComponent("transcripts-\(UUID().uuidString)")
    let projectPath = "/tmp/Demo Project"
    let directory = root.appendingPathComponent(ClaudeTranscriptImporter.encodedName(forProjectPath: projectPath))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let sessionID = UUID()
    let known = UUID()
    let lines = [
        #"{"type":"summary","summary":"Ignored"}"#,
        #"{"type":"user","isMeta":true,"timestamp":"2026-01-01T10:00:00.000Z","message":{"role":"user","content":"<local-command-caveat>x</local-command-caveat>"}}"#,
        #"{"type":"user","timestamp":"2026-01-01T10:00:01.000Z","message":{"role":"user","content":"List the files\nplease"}}"#,
        #"{"type":"assistant","timestamp":"2026-01-01T10:00:02.000Z","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":100,"output_tokens":20,"cache_read_input_tokens":1000,"cache_creation_input_tokens":0},"content":[{"type":"text","text":"Listing."}]}}"#,
        #"{"type":"assistant","timestamp":"2026-01-01T10:00:03.000Z","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":100,"output_tokens":20,"cache_read_input_tokens":1000,"cache_creation_input_tokens":0},"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}"#,
        #"{"type":"user","timestamp":"2026-01-01T10:00:04.000Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"README.md"}]}}"#,
        #"{"type":"assistant","timestamp":"2026-01-01T10:00:05.000Z","message":{"id":"m2","model":"claude-opus-5-5","usage":{"input_tokens":5,"output_tokens":10,"cache_read_input_tokens":1200,"cache_creation_input_tokens":0},"content":[{"type":"text","text":"Done."}]}}"#,
        #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"subagent"}]}}"#,
        "not json",
    ]
    try lines.joined(separator: "\n").write(
        to: directory.appendingPathComponent("\(sessionID.uuidString.lowercased()).jsonl"),
        atomically: true,
        encoding: .utf8
    )
    try "{}".write(to: directory.appendingPathComponent("\(known.uuidString).jsonl"), atomically: true, encoding: .utf8)
    try "{}".write(to: directory.appendingPathComponent("notes.jsonl"), atomically: true, encoding: .utf8)

    let urls = ClaudeTranscriptImporter.transcriptURLs(
        forProjectPath: projectPath,
        excluding: [known],
        projectsDirectory: root
    )
    #expect(urls.count == 1)

    let session = try #require(ClaudeTranscriptImporter.session(fromTranscript: urls[0]))
    #expect(session.claudeSessionID == sessionID)
    #expect(session.claudeStarted)
    #expect(session.title == "List the files")
    #expect(session.turns.map(\.role) == [.user, .assistant])
    #expect(session.turns[1].textContent == "Listing.\n\nDone.")
    let tool = try #require(session.turns[1].tools.first)
    #expect(tool.status == .completed)
    #expect(tool.resultText == "README.md")
    #expect(session.actualModelName == "claude-opus-5-5")
    // m1 is split across two lines and must be counted once.
    let usage = try #require(session.turns[1].usage)
    #expect(usage.inputTokens == 105)
    #expect(usage.outputTokens == 30)
    #expect(usage.cacheReadTokens == 2200)
    #expect(usage.costUSD > 0)
    #expect(session.totalCostUSD == usage.costUSD)
    #expect(session.contextTokens == 1205)
}

@Test func deletingTranscriptStopsItFromBeingImportedAgain() throws {
    let root = GantryTestTempRoot.url.appendingPathComponent("delete-\(UUID().uuidString)")
    let projectPath = "/tmp/Delete Demo"
    let directory = root.appendingPathComponent(ClaudeTranscriptImporter.encodedName(forProjectPath: projectPath))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let sessionID = UUID()
    let file = directory.appendingPathComponent("\(sessionID.uuidString.lowercased()).jsonl")
    try #"{"type":"user","message":{"role":"user","content":"hi"}}"#.write(
        to: file,
        atomically: true,
        encoding: .utf8
    )

    #expect(ClaudeTranscriptImporter.transcriptURLs(
        forProjectPath: projectPath,
        excluding: [],
        projectsDirectory: root
    ).count == 1)

    let deleted = try ClaudeTranscriptImporter.deleteTranscript(
        forProjectPath: projectPath,
        sessionID: sessionID,
        projectsDirectory: root,
        mode: .permanent
    )
    #expect(deleted)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(ClaudeTranscriptImporter.transcriptURLs(
        forProjectPath: projectPath,
        excluding: [],
        projectsDirectory: root
    ).isEmpty)

    // Deleting an already absent transcript is a no-op.
    let deletedAgain = try ClaudeTranscriptImporter.deleteTranscript(
        forProjectPath: projectPath,
        sessionID: sessionID,
        projectsDirectory: root,
        mode: .permanent
    )
    #expect(!deletedAgain)
}

@Test func deletesUppercaseTranscriptWrittenByClaudeCode() throws {
    let root = GantryTestTempRoot.url.appendingPathComponent("delete-upper-\(UUID().uuidString)")
    let projectPath = "/tmp/Uppercase Demo"
    let directory = root.appendingPathComponent(ClaudeTranscriptImporter.encodedName(forProjectPath: projectPath))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let sessionID = UUID()
    let file = directory.appendingPathComponent("\(sessionID.uuidString).jsonl")
    try "{}".write(to: file, atomically: true, encoding: .utf8)

    let deleted = try ClaudeTranscriptImporter.deleteTranscript(
        forProjectPath: projectPath,
        sessionID: sessionID,
        projectsDirectory: root,
        mode: .permanent
    )
    #expect(deleted)
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

/// A project whose only chat has a transcript on disk.
private struct DeletedChatFixture {
    static let line = #"{"type":"user","message":{"role":"user","content":"hi"}}"#
    let root = GantryTestTempRoot.url.appendingPathComponent("deleted-chat-\(UUID().uuidString)")
    let project = Project(path: "/tmp/Deleted Demo", name: "Deleted Demo")
    let chatID = UUID()

    var file: URL {
        ClaudeTranscriptImporter.transcriptURL(
            forProjectPath: project.path,
            sessionID: chatID,
            projectsDirectory: root
        )
    }

    init() throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try writeTranscript()
    }

    /// What a Claude Code process that has the chat open does on its next message.
    func writeTranscript() throws {
        try Self.line.write(to: file, atomically: true, encoding: .utf8)
    }

    func deleteTranscript() throws {
        try ClaudeTranscriptImporter.deleteTranscript(
            forProjectPath: project.path,
            sessionID: chatID,
            projectsDirectory: root,
            mode: .permanent
        )
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    func importableNames(deleted: Set<UUID>?, includingDeleted: Bool = false) -> [String] {
        ClaudeTranscriptImporter.transcriptURLs(
            forProjectPath: project.path,
            excluding: ClaudeTranscriptImporter.excludedSessionIDs(
                projects: [project],
                deleted: deleted,
                includingDeleted: includingDeleted
            ),
            projectsDirectory: root
        ).map(\.lastPathComponent)
    }
}

@Test func skipsDeletedChatRewrittenByItsExitingProcess() async throws {
    let chat = try DeletedChatFixture()
    defer { try? FileManager.default.removeItem(at: chat.root) }

    // Like Claude Code, the fake CLI writes the end of the turn while it exits.
    let executable = chat.root.appendingPathComponent("fake-claude")
    try """
    #!/bin/sh
    trap 'printf "%s\\n" "$LINE" > "$TRANSCRIPT"; exit 0' TERM
    echo '{"type":"system","subtype":"init"}'
    while :; do sleep 0.02; done
    """.write(to: executable, atomically: false, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    let runtime = try ClaudeRuntime(configuration: ClaudeLaunchConfiguration(
        executableURL: executable,
        workingDirectory: chat.root,
        claudeSessionID: chat.chatID,
        resume: false,
        model: .automatic,
        permissionMode: .ask,
        environmentOverrides: ["TRANSCRIPT": chat.file.path, "LINE": DeletedChatFixture.line]
    ))
    // The first event means the script is ready for SIGTERM.
    for await _ in runtime.events { break }

    try chat.deleteTranscript()
    runtime.terminate()
    for await _ in runtime.events {}

    // The file is back, so only the remembered ID keeps the chat deleted.
    #expect(chat.importableNames(deleted: nil) == [chat.file.lastPathComponent])
    #expect(chat.importableNames(deleted: [chat.chatID]).isEmpty)
}

@Test func offersDeletedChatContinuedInTerminalOnlyInTheImportWindow() throws {
    let chat = try DeletedChatFixture()
    defer { try? FileManager.default.removeItem(at: chat.root) }

    try chat.deleteTranscript()
    try chat.writeTranscript()

    #expect(chat.importableNames(deleted: [chat.chatID]).isEmpty)
    #expect(chat.importableNames(deleted: [chat.chatID], includingDeleted: true) == [chat.file.lastPathComponent])
}

@Test func skipsChatDeletedWhileAnImportWasParsingIt() throws {
    let chat = try DeletedChatFixture()
    defer { try? FileManager.default.removeItem(at: chat.root) }

    let parsed = try #require(ClaudeTranscriptImporter.session(fromTranscript: chat.file))
    let newChat = ChatSession(title: "New in the terminal")
    var projects = [chat.project]
    var deleted: Set<UUID>? = [chat.chatID]

    let added = ClaudeTranscriptImporter.add(
        [parsed, newChat],
        to: chat.project.id,
        in: &projects,
        deleted: &deleted,
        includingDeleted: false
    )
    #expect(added == [newChat])
    #expect(projects[0].sessions == [newChat])
    #expect(deleted == [chat.chatID])
}

@Test func importingRestoredChatForgetsItsDeletion() throws {
    let chat = try DeletedChatFixture()
    defer { try? FileManager.default.removeItem(at: chat.root) }

    let restored = try #require(ClaudeTranscriptImporter.session(fromTranscript: chat.file))
    let stillDeleted = UUID()
    var projects = [chat.project]
    var deleted: Set<UUID>? = [chat.chatID, stillDeleted]

    let added = ClaudeTranscriptImporter.add(
        [restored],
        to: chat.project.id,
        in: &projects,
        deleted: &deleted,
        includingDeleted: true
    )
    #expect(added == [restored])
    #expect(projects[0].sessions == [restored])
    #expect(deleted == [stillDeleted])
}

@Test func defaultsConfigDirectoryAndHonoursOverride() {
    let home = URL(fileURLWithPath: "/Users/test")
    #expect(ClaudeTranscriptImporter.projectsDirectory(environment: [:], home: home).path == "/Users/test/.claude/projects")
    #expect(ClaudeTranscriptImporter.projectsDirectory(environment: ["CLAUDE_CONFIG_DIR": "/tmp/cc"], home: home).path == "/tmp/cc/projects")
}

@Test func projectWithoutAutoSyncDecodes() throws {
    let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","path":"/tmp/p","name":"p","createdAt":0,"lastOpenedAt":0,"sessions":[]}"#
    let project = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
    #expect(project.autoSyncTranscripts == nil)
}

@Test func settingsWithoutTranscriptPreferenceDecode() throws {
    let json = #"{"defaultModel":"automatic","defaultPermissionMode":"ask","showsInspector":true,"sidebarWidth":274}"#
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    #expect(settings.transcriptImport == nil)
    #expect(settings.deletedClaudeSessionIDs == nil)
}

@Test func watcherReportsNewTranscript() async throws {
    let root = GantryTestTempRoot.url
        .appendingPathComponent("watch-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    let folder = root.appendingPathComponent("-tmp-demo")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let seen = LockedURLs()
    let watcher = try #require(TranscriptWatcher(
        directory: root,
        latency: 0.1,
        queue: DispatchQueue(label: "watcher-test")
    ) { seen.append($0) })

    let file = folder.appendingPathComponent("\(UUID().uuidString.lowercased()).jsonl")
    try "{}".write(to: file, atomically: false, encoding: .utf8)

    for _ in 0..<50 where seen.isEmpty {
        try await Task.sleep(for: .milliseconds(100))
    }
    withExtendedLifetime(watcher) {}
    #expect(seen.contains { $0.lastPathComponent == file.lastPathComponent })
}

private final class LockedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    var isEmpty: Bool { lock.withLock { urls.isEmpty } }
    func append(_ new: [URL]) { lock.withLock { urls += new } }
    func contains(where predicate: (URL) -> Bool) -> Bool { lock.withLock { urls.contains(where: predicate) } }
}

@Test func keepsMarkupPromptsButSkipsCommandEchoes() {
    let lines = [
        #"{"type":"user","message":{"role":"user","content":"<command-name>/clear</command-name>"}}"#,
        #"{"type":"user","message":{"role":"user","content":"<local-command-stdout>ok</local-command-stdout>"}}"#,
        #"{"type":"user","message":{"role":"user","content":"<div>why is this not centered?</div>"}}"#,
    ]
    let turns = ClaudeTranscriptImporter.turns(fromTranscript: lines.joined(separator: "\n")).turns
    #expect(turns.map(\.textContent) == ["<div>why is this not centered?</div>"])
}
