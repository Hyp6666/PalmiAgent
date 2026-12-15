import XCTest
import SwiftUI
import UIKit
@testable import PalmiAgent

@MainActor
final class ConversationHistoryTests: XCTestCase {
    func testDisplayedProjectionRefreshesWhenMessageChangesAtSameIndex() throws {
        let fixture = try ChatReadFixture(surface: .chat)
        defer { fixture.cleanUp() }
        let store = fixture.store
        let header = PalmiChatMessage(role: .agent, kind: .sessionHeader, content: "",
                                      sessionHeader: .init(startedAt: .now, finishedAt: .now))
        let answer = PalmiChatMessage(role: .agent, kind: .summary, content: "")
        store.messages = [header, answer]
        XCTAssertEqual(store.displayedTurns.last?.finalMessage?.content, "")
        XCTAssertNil(store.displayedReadTargets[answer.id])
        store.messages[1] = .init(id: answer.id, role: .agent, kind: .summary, content: "Final")
        XCTAssertEqual(store.displayedTurns.last?.finalMessage?.content, "Final")
        XCTAssertEqual(store.displayedReadTargets[answer.id], header.id)
        store.messages = []
        XCTAssertTrue(store.displayedTurns.isEmpty)
        XCTAssertTrue(store.displayedReadTargets.isEmpty)
    }

    func testUnsentRecommendationRestoresOnlyForItsOwnLatestTurn() throws {
        for hasNewTurn in [false, true] {
            let fixture = try ChatReadFixture(surface: .chat)
            defer { fixture.cleanUp() }
            let header = PalmiChatMessage(role: .agent, kind: .sessionHeader, content: "",
                                         sessionHeader: .init(startedAt: .now, finishedAt: .now))
            var transcript = [header, PalmiChatMessage(role: .agent, kind: .summary, content: "Done.")]
            if hasNewTurn { transcript.append(.init(role: .user, content: "Next question")) }
            try fixture.save(transcript)
            let fork = PalmiReplyFork(question: "Which topic?", positive: .init(label: "A", message: "Explain A"),
                                      alternative: .init(label: "B", message: "Explain B"))
            try JSONEncoder().encode(ChatStore.AnswerFork(headerID: header.id, content: fork))
                .write(to: fixture.manager.replySuggestionURL(for: fixture.selection))
            fixture.store.loadMessagesForActiveThread()
            XCTAssertEqual(fixture.store.replyFork(for: header.id), hasNewTurn ? nil : fork)
        }
    }

    func testUnsentInputSurvivesThreadAndBlankDraftSwitches() throws {
        let fixture = try ChatReadFixture(surface: .chat)
        defer { fixture.cleanUp() }
        let store = fixture.store
        store.loadMessagesForActiveThread()
        let excerpt = PalmiComposerQuote(kind: .excerpt, source: "Selected sentence", comment: "Explain this.")
        let file = ChatStore.PendingAttachment(id: UUID(), name: "notes.txt", relativePath: "notes.txt", source: .filePicker)
        store.inputText = "Unsent"
        store.pendingQuotes = [excerpt]
        store.pendingAttachments = [file]
        fixture.workspace.beginDraft()
        store.loadMessagesForActiveThread(draftMode: .chat)
        XCTAssertTrue(store.inputText.isEmpty)
        XCTAssertTrue(store.pendingQuotes.isEmpty)
        store.inputText = "New chat"
        store.loadMessagesForActiveThread(draftMode: .professional)
        XCTAssertTrue(store.inputText.isEmpty)
        store.inputText = "New professional chat"
        XCTAssertTrue(fixture.workspace.activateConversation(fixture.selection))
        store.loadMessagesForActiveThread()
        // Restoring a draft with a detached quote inserts its inline token before the text.
        XCTAssertEqual(store.inputText, "\(excerpt.inlineToken) Unsent")
        XCTAssertEqual(store.pendingQuotes, [excerpt])
        XCTAssertEqual(store.pendingAttachments, [file])
        fixture.workspace.beginDraft()
        store.loadMessagesForActiveThread(draftMode: .chat)
        XCTAssertEqual(store.inputText, "New chat")
        store.loadMessagesForActiveThread(draftMode: .professional)
        XCTAssertEqual(store.inputText, "New professional chat")
    }

    func testQuotedSelectionPreservedInTranscriptAndRebuiltModelContext() throws {
        let excerpt = PalmiComposerQuote(kind: .excerpt, source: "line 1\nline 2", comment: "why?")
        let input = PalmiQuotedInput(quotes: [excerpt], text: "Compare.")
        let message = PalmiChatMessage(role: .user, content: input.formatted, quotedInput: input)
        let restored = try JSONDecoder().decode(PalmiChatMessage.self, from: JSONEncoder().encode(message))
        XCTAssertEqual(restored.quotedInput, input)
        XCTAssertEqual(restored.copyingAttachments([]).quotedInput, input)
        XCTAssertEqual(ConversationHistory.session(for: [restored]).messages.first?.textContent, input.modelText)
        XCTAssertTrue(input.modelText.contains("[\(PalmiComposerQuote.label(1))](\(excerpt.link))\n> line 1\n> line 2"))
        XCTAssertTrue(input.formatted.contains("line 1\nline 2"))
        XCTAssertTrue(input.formatted.contains("why?"))
        XCTAssertTrue(input.formatted.hasSuffix("Compare."))
    }

    func testQuestionReplyIsPairedWithItsOwnNumberedQuote() {
        let excerpt = PalmiComposerQuote(kind: .excerpt, source: "An earlier answer", comment: "Why?")
        let question = PalmiComposerQuote(kind: .question, source: "Which direction?")
        let input = PalmiQuotedInput(quotes: [excerpt, question], text: "Go east.")
        XCTAssertEqual(input.comment(for: excerpt), "Why?")
        XCTAssertEqual(input.comment(for: question), "Go east.")
        XCTAssertTrue(input.modelText.contains("[\(PalmiL10n.tr("chat.quote.followUp"))](\(question.link))\n> Which direction?"))
        XCTAssertEqual(input.modelText.components(separatedBy: "Go east.").count, 2)
        XCTAssertFalse(input.formatted.contains("palmi-quote://"))

        let editedQuestion = PalmiComposerQuote(kind: .question, source: "Which direction?", comment: "Go east.")
        let editedInput = PalmiQuotedInput(quotes: [excerpt, editedQuestion], text: "Extra note.")
        XCTAssertEqual(editedInput.comment(for: editedQuestion), "Go east.")
        XCTAssertTrue(editedInput.modelText.contains("[\(PalmiL10n.tr("chat.quote.followUp"))](\(editedQuestion.link))\n> Which direction?"))
        XCTAssertTrue(editedInput.modelText.hasSuffix("Extra note."))
    }

    func testNextBranchTitleUsesParenthesizedNumbersWithoutNesting() throws {
        XCTAssertEqual(WorkspaceManager.nextBranchTitle(from: "Topic", existingTitles: ["Topic"]), "Topic (2)")
        XCTAssertEqual(WorkspaceManager.nextBranchTitle(from: "Topic", existingTitles: ["Topic", "Topic (2)"]), "Topic (3)")
        XCTAssertEqual(WorkspaceManager.nextBranchTitle(from: "Topic (2)", existingTitles: ["Topic", "Topic (2)"]), "Topic (3)")

        for surface in [WorkspaceProjectSurface.professional, .chat] {
            let fixture = try ChatReadFixture(surface: surface)
            defer { fixture.cleanUp() }
            let source = fixture.selection
            let baseTitle = surface == .chat
                ? (fixture.workspace.selectedProject?.name ?? "")
                : (fixture.workspace.selectedThread?.name ?? "")
            let question = PalmiChatMessage(role: .user, content: "Start")
            let answer = PalmiChatMessage(role: .agent, kind: .summary, content: "Reply")
            try fixture.save([question, answer])
            fixture.store.loadMessagesForActiveThread()

            let firstBranch = try XCTUnwrap(fixture.store.branch(through: answer.id, in: source))
            XCTAssertTrue(fixture.workspace.activateConversation(firstBranch))
            let firstTitle = surface == .chat
                ? fixture.workspace.selectedProject?.name
                : fixture.workspace.selectedThread?.name
            XCTAssertEqual(firstTitle, "\(baseTitle) (2)")

            fixture.store.loadMessagesForActiveThread()
            let secondBranch = try XCTUnwrap(fixture.store.branch(through: answer.id, in: firstBranch))
            XCTAssertTrue(fixture.workspace.activateConversation(secondBranch))
            let secondTitle = surface == .chat
                ? fixture.workspace.selectedProject?.name
                : fixture.workspace.selectedThread?.name
            XCTAssertEqual(secondTitle, "\(baseTitle) (3)")
        }
    }

    func testActionRowFitsPhoneAndNarrowTabletInBothAppearances() async throws {
        for surface in [WorkspaceProjectSurface.chat, .professional] {
            let fixture = try ChatReadFixture(surface: surface)
            defer { fixture.cleanUp() }
            let start = Date(timeIntervalSinceNow: -15)
            let header = PalmiChatSessionHeader(startedAt: start, finishedAt: start.addingTimeInterval(4),
                                                responsePresentation: surface == .chat ? .progressive : .final)
            try fixture.save([.init(role: .user, content: "What changed?"),
                              .init(role: .agent, kind: .sessionHeader, content: "", sessionHeader: header),
                              .init(role: .agent, kind: .summary, content: "**Update**\n\nThe report is ready.")])
            fixture.store.loadMessagesForActiveThread()
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            defer { window.isHidden = true }
            let host = fixture.host(readingAllowed: true)
            let container = UIViewController()
            window.rootViewController = container
            window.makeKeyAndVisible()
            container.addChild(host)
            container.view.addSubview(host.view)
            host.didMove(toParent: container)

            for (width, height) in [(375, 812), (504, 860)] {
                for style in [UIUserInterfaceStyle.light, .dark] {
                    let size = CGSize(width: width, height: height)
                    host.view.frame = CGRect(origin: .zero, size: size)
                    host.overrideUserInterfaceStyle = style
                    try await Task.sleep(for: .milliseconds(160))
                    host.view.setNeedsLayout()
                    host.view.layoutIfNeeded()
                    let image = UIGraphicsImageRenderer(size: size).image { _ in
                        host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                    }
                    let screenshot = XCTAttachment(image: image)
                    screenshot.name = "chat-actions-\(surface.rawValue)-\(width)-\(style == .light ? "light" : "dark")"
                    screenshot.lifetime = .keepAlways
                    add(screenshot)
                    XCTAssertEqual(host.view.bounds.size, size)
                    XCTAssertEqual(image.size, size)
                    XCTAssertTrue(fixture.store.hasLoadedDisplayedConversation)
                }
            }
        }
    }

    func testReduceMotionShowsNineStaticDotsAndCompletionClearsThem() throws {
        for tool in [false, true] {
            func rendered(_ live: Bool) throws -> (CGImage, Data) {
                let renderer = ImageRenderer(content: PalmiActivityDots(isLive: live, isUsingTool: tool, reduceMotion: true))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.uiImage)
                return (try XCTUnwrap(image.cgImage), try XCTUnwrap(image.pngData()))
            }
            let (live, first) = try rendered(true)
            XCTAssertEqual(live.width, 36)
            XCTAssertEqual(live.height, 36)
            XCTAssertEqual(try rendered(true).1, first)
            let (finished, _) = try rendered(false)
            func alpha(_ image: CGImage) throws -> [UInt8] {
                var pixels = [UInt8](repeating: 0, count: 36 * 36 * 4)
                try pixels.withUnsafeMutableBytes { raw in
                    let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 36, height: 36,
                                                          bitsPerComponent: 8, bytesPerRow: 36 * 4,
                                                          space: CGColorSpaceCreateDeviceRGB(),
                                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(image, in: CGRect(x: 0, y: 0, width: 36, height: 36))
                }
                return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
            }
            let runningPixels = try alpha(live)
            for y in [6, 18, 30] {
                for x in [6, 18, 30] {
                    XCTAssertGreaterThan(runningPixels[y * 36 + x], 0)
                }
            }
            XCTAssertTrue(try alpha(finished).allSatisfy { $0 == 0 })
        }
    }

    func testBranchPersistsIndependentPrefixAndAttachmentsOnBothSurfaces() throws {
        for surface in [WorkspaceProjectSurface.professional, .chat] {
            let fixture = try ChatReadFixture(surface: surface)
            defer { fixture.cleanUp() }
            let manager = fixture.manager
            let source = fixture.selection
            let asset = try manager.withSelection(source) { try manager.writeText("original", to: "sample.txt") }
            let attachment = PalmiChatAttachment(id: UUID(), name: "sample.txt", relativePath: "sample.txt", source: .filePicker)
            let question = PalmiChatMessage(role: .user, content: "Analyze", attachments: [attachment])
            let report = try manager.withSelection(source) { try manager.writeText("report", to: "final report.md") }
            let answer = PalmiChatMessage(role: .agent, kind: .summary, content: "[Report](final%20report.md)", richContentVersion: 1)
            let later = PalmiChatMessage(role: .user, content: "private future")
            try fixture.save([question, answer, later])
            fixture.store.loadMessagesForActiveThread()

            let branch = try XCTUnwrap(fixture.store.branch(through: answer.id, in: source))
            XCTAssertNotEqual(branch.threadID, source.threadID)
            XCTAssertEqual(branch.projectID == source.projectID, surface == .professional)
            XCTAssertTrue(fixture.workspace.activateConversation(branch))
            XCTAssertEqual(fixture.workspace.selectedThread?.branchOrigin, WorkspaceBranchOrigin(selection: source, messageID: answer.id))
            fixture.store.loadMessagesForActiveThread()
            let history = fixture.store.messages
            XCTAssertEqual(history.map(\.id), [question.id, answer.id])
            XCTAssertEqual(history.map(\.role), [.user, .agent])
            XCTAssertEqual(history.last?.richContentVersion, 1)
            XCTAssertEqual(history.last?.timestamp.timeIntervalSince1970.rounded(.down),
                           answer.timestamp.timeIntervalSince1970.rounded(.down))
            let branchedReport = try manager.withSelection(branch) { try manager.url(for: "final report.md") }
            XCTAssertEqual(try String(contentsOf: branchedReport, encoding: .utf8), "report")
            if surface == .chat { XCTAssertNotEqual(branchedReport.standardizedFileURL, report.standardizedFileURL) }
            let copied = try XCTUnwrap(history.first?.attachments.first)
            XCTAssertEqual(copied.name, attachment.name)
            let copiedURL = try manager.withSelection(branch) { try manager.url(for: copied.relativePath) }
            XCTAssertNotEqual(asset.standardizedFileURL, copiedURL.standardizedFileURL)
            try "modified".write(to: asset, atomically: true, encoding: .utf8)
            XCTAssertEqual(try String(contentsOf: copiedURL, encoding: .utf8), "original")
            let model = try XCTUnwrap(manager.withSelection(branch) { try manager.loadAgentSessionForCurrentThread() })
            XCTAssertEqual(model.messages.map(\.id), [question.id, answer.id])
            XCTAssertTrue(model.messages[0].textContent.contains(copied.relativePath))
            XCTAssertFalse(model.messages.contains { $0.textContent.contains(later.content) })

            try manager.replaceHistory([], session: AgentSession(), in: branch)
            let original = try manager.withSelection(source) { try manager.loadChatMessagesForCurrentThread() }
            XCTAssertEqual(original.map(\.id), [question.id, answer.id, later.id])
        }
    }

    func testHistoricalRetryPreservesLaterRoundsInOriginalThread() async throws {
        let fixture = try ChatReadFixture(surface: .professional)
        defer { fixture.cleanUp() }
        _ = try fixture.manager.withSelection(fixture.selection) { try fixture.manager.writeText("data", to: "input.txt") }
        let attachment = PalmiChatAttachment(id: UUID(), name: "input.txt", relativePath: "input.txt", source: .filePicker)
        let prompt = PalmiChatMessage(role: .user, content: "Analyze", attachments: [attachment])
        let answer = PalmiChatMessage(role: .agent, kind: .summary, content: "First answer")
        let next = PalmiChatMessage(role: .user, content: "Next question")
        let laterAnswer = PalmiChatMessage(role: .agent, kind: .summary, content: "Later answer")
        let original = [prompt, answer, next, laterAnswer]
        try fixture.save(original)
        fixture.store.loadMessagesForActiveThread()
        let branch = try XCTUnwrap(fixture.store.regenerate(prompt, answerID: answer.id, in: fixture.selection))
        XCTAssertEqual(fixture.workspace.selectedSelection, branch)
        XCTAssertEqual(branch.projectID, fixture.selection.projectID)
        let copy = try fixture.manager.withSelection(branch) { try fixture.manager.loadChatMessagesForCurrentThread() }
        XCTAssertEqual(copy.first?.content, prompt.content)
        XCTAssertNotEqual(try XCTUnwrap(copy.first?.attachments.first).relativePath, attachment.relativePath)
        XCTAssertFalse(copy.contains { $0.id == next.id || $0.id == laterAnswer.id })
        let untouched = try fixture.manager.withSelection(fixture.selection) { try fixture.manager.loadChatMessagesForCurrentThread() }
        XCTAssertEqual(untouched.map(\.id), original.map(\.id))
        for _ in 0..<80 where fixture.store.isRunning(selection: branch) { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(fixture.store.isRunning(selection: branch))
    }

    func testMissingAttachmentRollsBackNewConversation() throws {
        let fixture = try ChatReadFixture(surface: .chat)
        defer { fixture.cleanUp() }
        let missing = PalmiChatAttachment(id: UUID(), name: "gone", relativePath: "gone", source: .filePicker)
        let question = PalmiChatMessage(role: .user, content: "question", attachments: [missing])
        let projects = try fixture.manager.listProjects(on: .chat)
        XCTAssertThrowsError(try fixture.manager.branchHistory([question], through: question.id, in: fixture.selection))
        XCTAssertEqual(try fixture.manager.listProjects(on: .chat), projects)
        XCTAssertEqual(try fixture.manager.currentSelection(), fixture.selection)
    }

    func testResendingEarlierQuestionReplacesPersistedTailAndPreservesDraft() async throws {
        let fixture = try ChatReadFixture(surface: .chat)
        defer { fixture.cleanUp() }
        _ = try fixture.manager.withSelection(fixture.selection) {
            try fixture.manager.writeText("attached data", to: "saved.txt")
        }
        let attachment = PalmiChatAttachment(id: UUID(), name: "saved.txt", relativePath: "saved.txt", source: .filePicker)
        let first = PalmiChatMessage(role: .user, content: "Original question", attachments: [attachment])
        let answer = PalmiChatMessage(role: .agent, content: "Discarded reply")
        let later = PalmiChatMessage(role: .user, content: "Discarded follow-up")
        try fixture.save([first, answer, later])
        fixture.store.loadMessagesForActiveThread()
        fixture.store.inputText = "Unsent draft"
        fixture.store.resend(first, text: "Revised question", in: fixture.selection)
        XCTAssertEqual(fixture.store.inputText, "Unsent draft")
        let stored = try fixture.manager.withSelection(fixture.selection) { try fixture.manager.loadChatMessagesForCurrentThread() }
        XCTAssertEqual(stored.first?.content, "Revised question")
        XCTAssertEqual(stored.first?.attachments, [attachment])
        XCTAssertEqual(stored.filter { $0.role == .user }.count, 1)
        XCTAssertFalse(stored.contains { $0.id == answer.id || $0.id == later.id || $0.id == first.id })
        for _ in 0..<80 where fixture.store.isRunning(selection: fixture.selection) {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(fixture.store.isRunning(selection: fixture.selection))
        let model = try fixture.manager.withSelection(fixture.selection) { try fixture.manager.loadAgentSessionForCurrentThread() }
        XCTAssertFalse(model?.messages.contains { $0.textContent.contains("Discarded") } ?? false)
    }
}
