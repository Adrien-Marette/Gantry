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
