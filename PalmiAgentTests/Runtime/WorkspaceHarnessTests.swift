import XCTest
@testable import PalmiAgent

@MainActor
final class WorkspaceHarnessTests: XCTestCase {
    func testLegacyProfessionalPreferencesKeepLightweightChatProfile() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ProfessionalReasoningTier.workflows, [.balanced, .infinite])
        defaults.set(ChatReasoningTier.fast.rawValue, forKey: ChatReasoningTier.storageKey)
        for value in ["效率", "极速", "快速", "质量", "均衡", "unknown"] {
            defaults.set(value, forKey: ProfessionalReasoningTier.storageKey)
            XCTAssertEqual(AgentRunProfile.current(for: .professional, userDefaults: defaults).professionalTier, .balanced)
            XCTAssertEqual(defaults.string(forKey: ProfessionalReasoningTier.storageKey), value)
            XCTAssertEqual(AgentRunProfile.current(for: .chat, userDefaults: defaults).professionalTier, .speed)
        }
        defaults.set("专家", forKey: ProfessionalReasoningTier.storageKey)
        let ultra = AgentRunProfile.current(for: .professional, userDefaults: defaults)
        XCTAssertEqual(ultra.professionalTier, .infinite)
        XCTAssertGreaterThan(ultra.retrieval.webSearch.maxResults, AgentRunProfile.profile(for: .balanced).retrieval.webSearch.maxResults)
    }

    func testReadSuppressesOnlyPreviouslySeenLinesInSameThread() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("α\r\n🙂\r\n三\n".utf8).write(to: url)
        let service = WorkspaceTextHarness()
        let session = WorkspaceSelection(projectID: UUID(), threadID: UUID())
        let first = try await service.read(url: url, session: session, startLine: 1, limit: 2, force: false)
        XCTAssertTrue(first.contains("next_line=3"))
        XCTAssertTrue(first.contains("2\t🙂"))
        let overlap = try await service.read(url: url, session: session, startLine: 2, limit: 2, force: false)
        XCTAssertTrue(overlap.contains("unchanged"))
        XCTAssertFalse(overlap.contains("🙂"))
        XCTAssertTrue(overlap.contains("3\t三"))
        let other = WorkspaceSelection(projectID: session.projectID, threadID: UUID())
        let reread = try await service.read(url: url, session: other, startLine: 2, limit: 1, force: false)
        XCTAssertTrue(reread.contains("🙂"))
        let forced = try await service.read(url: url, session: session, startLine: 2, limit: 1, force: true)
        XCTAssertTrue(forced.contains("🙂"))
    }

    func testLongLineHasBoundedOutputAndIsNeverMarkedFullyRead() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(("short\n" + String(repeating: "x", count: 20_000) + "\nafter").utf8).write(to: url)
        let service = WorkspaceTextHarness()
        let session = WorkspaceSelection(projectID: UUID(), threadID: UUID())
        let first = try await service.read(url: url, session: session, startLine: 1, limit: 5, force: false)
        XCTAssertTrue(first.contains("next_line=2"))
        for _ in 0..<2 {
            let output = try await service.read(url: url, session: session, startLine: 2, limit: 5, force: false)
            XCTAssertLessThan(output.utf8.count, 8300)
            XCTAssertTrue(output.contains("truncated_line=2"))
            XCTAssertTrue(output.contains("next_line=3"))
            XCTAssertFalse(output.contains("unchanged=true"))
        }
    }

    func testReplacementRejectsStaleAmbiguousOrMissingTextAndPreservesBOM() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let session = WorkspaceSelection(projectID: UUID(), threadID: UUID())
        let service = WorkspaceTextHarness()
        func encoded(_ text: String) -> Data {
            Data([0xff, 0xfe]) + text.data(using: .utf16LittleEndian)!
        }
        try encoded("first\r\n  A  \r\n").write(to: url)
        _ = try await service.read(url: url, session: session, startLine: 1, limit: 2, force: false)
        let changed = encoded("B\r\n  B  \r\n")
        try changed.write(to: url, options: .atomic)
        do {
            try await service.edit(url: url, session: session, operation: "write", content: "stale", old: nil)
            XCTFail("A stale full write must fail")
        } catch { XCTAssertEqual(try Data(contentsOf: url), changed) }
        let current = try await service.read(url: url, session: session, startLine: 2, limit: 1, force: false)
        XCTAssertTrue(current.contains("2\t  B  "))
        for old in ["B", "absent"] {
            do {
                try await service.edit(url: url, session: session, operation: "replace", content: "bad", old: old)
                XCTFail("An ambiguous or missing match must fail")
            } catch { XCTAssertEqual(try Data(contentsOf: url), changed) }
        }
        try await service.edit(url: url, session: session, operation: "replace", content: "", old: "  B  ")
        XCTAssertEqual(try Data(contentsOf: url), encoded("B\r\n\r\n"))
    }

    func testPublishedSchemasResolveConvenientFormsAndReadOnlySearch() throws {
        let definitions = LLMToolDefinitionBuilder.makeToolDefinitions(for: ActionCatalog.all)
        let read = try XCTUnwrap(definitions.first { $0.function.name == "read" })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(read.function.parameters)) as? [String: Any])
        let properties = try XCTUnwrap(json["properties"] as? [String: Any])
        XCTAssertEqual(Set(properties.keys), ["path", "start_line", "limit", "force"])
        func action(_ name: String, _ fields: [String: Any]) throws -> ToolActionID {
            try AgentExternalToolFacadeCatalog.resolve(toolName: name, arguments: .init(dictionary: fields), actions: ActionCatalog.all).action.id
        }
        XCTAssertEqual(try action("edit", ["path": "a.txt", "content": ""]), .fileWrite)
        XCTAssertEqual(try action("edit", ["path": "a.txt", "old_string": "\n", "new_string": ""]), .fileWrite)
        XCTAssertThrowsError(try action("edit", ["path": "a.txt", "old_string": "a"]))
        XCTAssertEqual(try action("workspace", ["operation": "grep", "query": "abc"]), .listDirectory)
    }

    func testGlobAndGrepPaginationSkipSymlinksAndBinaryFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sub = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("one\nneedle first\nneedle second".utf8).write(to: sub.appendingPathComponent("notes.md"))
        try Data("%PDF-needle".utf8).write(to: root.appendingPathComponent("skip.pdf"))
        try FileManager.default.createSymbolicLink(at: sub.appendingPathComponent("loop"), withDestinationURL: root)
        func search(_ fields: [String: Any]) throws -> String {
            try WorkspaceSearch(arguments: .init(dictionary: fields)).run(directory: root, root: root)
        }
        XCTAssertEqual(try search(["operation": "glob", "pattern": "*.md"]), "nested/notes.md")
        let first = try search(["operation": "grep", "query": "needle", "limit": 1])
        XCTAssertEqual(first, "nested/notes.md:2: needle first\nnext_offset=1")
        XCTAssertEqual(try search(["operation": "grep", "query": "needle", "offset": 1]), "nested/notes.md:3: needle second")
    }
}
