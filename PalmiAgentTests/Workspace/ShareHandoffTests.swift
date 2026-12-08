import XCTest
@testable import PalmiAgent

@MainActor
final class ShareHandoffTests: XCTestCase {
    func testOnlyPublishedRequestsAreVisibleAndFilesSurvivePublication() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = SharedSource(id: UUID(), kind: .file, title: "notes.txt", type: "public.plain-text", hasFile: true)
        let item = SharedRequest(action: .save, sources: [source])
        let staging = root.appendingPathComponent("." + item.id.uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("test".utf8).write(to: staging.appendingPathComponent(source.id.uuidString))
        XCTAssertTrue(try ShareHandoff.pending(in: root).isEmpty)
        try ShareInbox.publish(item, from: staging)
        let ready = try XCTUnwrap(ShareHandoff.pending(in: root).first)
        XCTAssertEqual(ready.0.id, item.id)
        XCTAssertEqual(try Data(contentsOf: ready.1.appendingPathComponent(source.id.uuidString)), Data("test".utf8))
    }

    func testContinueCreatesOneChatAndRestoresUnsentDraftAfterRelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = WorkspaceManager(storageRootURL: root)
        let store = WorkspaceStore(workspaceManager: manager)
        let item = SharedRequest(action: .conversation, turns: [.init(id: UUID(), question: "Translate", answer: "Bonjour")],
                                 draft: "What language is this?")
        let selection = try ShareHandoff.receive(item, folder: root, store: store)
        XCTAssertEqual(store.chatProjects.map(\.id), [selection.projectID])

        let reopened = WorkspaceManager(storageRootURL: root)
        let reopenedStore = WorkspaceStore(workspaceManager: reopened)
        XCTAssertEqual(reopened.shareDraft(for: selection), item.draft)
        XCTAssertEqual(try ShareHandoff.receive(item, folder: root, store: reopenedStore), selection)
        XCTAssertEqual(try reopened.listProjects(on: .chat).count, 1)
        try reopened.writeShareDraft("", for: selection)
        _ = try ShareHandoff.receive(item, folder: root, store: reopenedStore)
        XCTAssertNil(reopened.shareDraft(for: selection))
    }

    func testRetryPreservesHistoryAttachmentAndWorkspace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = WorkspaceManager(storageRootURL: root.appendingPathComponent("store"))
        let project = try manager.createProject(named: "Reports", initialThreadName: nil, activate: false)
        let store = WorkspaceStore(workspaceManager: manager)
        let source = SharedSource(id: UUID(), kind: .image, title: "screen.png", type: "public.png", hasFile: true)
        let turn = SharedTurn(id: UUID(), question: "What is this?", answer: "Partial answer")
        let item = SharedRequest(action: .save, project: project.id, sources: [source], turns: [turn])
        let folder = root.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent(source.id.uuidString))
        let selection = try ShareHandoff.receive(item, folder: folder, store: store)
        XCTAssertEqual(selection.projectID, project.id)
        XCTAssertEqual(try ShareHandoff.receive(item, folder: folder, store: store), selection)
        XCTAssertEqual(try manager.listThreads(in: project.id).count, 1)
        try manager.withSelection(selection) {
            let messages = try manager.loadChatMessagesForCurrentThread()
            XCTAssertEqual(messages.suffix(2).map(\.content), ["What is this?", "Partial answer"])
            let attachment = try XCTUnwrap(messages.first?.attachments.first)
            XCTAssertEqual(try Data(contentsOf: manager.url(for: attachment.relativePath)), Data([1, 2, 3]))
            let session = try XCTUnwrap(manager.loadAgentSessionForCurrentThread())
            XCTAssertEqual(session.messages.first?.imageAssetPaths, [attachment.relativePath])
            XCTAssertEqual(session.messages.last?.textContent, turn.answer)
        }
    }
}
