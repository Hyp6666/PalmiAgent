import Foundation
import UniformTypeIdentifiers

/// Build model context from the selected transcript boundary. A current hidden summary,
/// pending tool call or task snapshot may already contain information after that point.
enum ConversationHistory {
    static let backtickedPath = try! NSRegularExpression(
        pattern: #"`([^`\n]+?\.(?:md|markdown|txt|json|csv|log|html|py|js|ts|tsx|swift|yaml|yml|doc|docx|ppt|pptx|xls|xlsx|pdf|rtf|png|jpg|jpeg|gif|heic|webp|mp4|mov|m4v|mp3|wav))`"#, options: [.caseInsensitive])

    static func linkedPaths(in markdown: String) -> [String] {
        let matches = backtickedPath.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown))
        var paths = matches.compactMap { Range($0.range(at: 1), in: markdown).map { String(markdown[$0]) } }
        if markdown.contains("](") || markdown.contains("]:"),
           let attributed = try? AttributedString(markdown: markdown) {
            for run in attributed.runs {
                if let url = run.link, let path = WorkspaceLinkResolver.relativeWorkspacePath(from: url) {
                    paths.append(path)
                }
            }
        }
        return paths
    }

    static func session(for messages: [PalmiChatMessage]) -> AgentSession {
        var session = AgentSession()
        for message in messages {
            if message.role == .agent, let card = message.toolCall, card.cardKind == .tool {
                let key = message.id.uuidString
                session.append(.init(role: .assistant,
                                     blocks: [.toolUse(id: key, name: card.toolName, input: card.argumentsJSON)],
                                     timestamp: message.timestamp))
                session.append(.init(role: .tool,
                                     blocks: [.toolResult(toolUseID: key, toolName: card.toolName,
                                                          output: card.details.isEmpty ? card.summary : card.details,
                                                          isError: card.status == .failure)],
                                     timestamp: message.timestamp))
                continue
            }
            guard message.kind == .normal || message.kind == .summary else { continue }
            let paths = message.attachments.map(\.relativePath)
            let content = ([message.quotedInput?.modelText ?? message.content] + paths.map { "- `\($0)`" }).filter { !$0.isEmpty }.joined(separator: "\n")
            guard !content.isEmpty else { continue }
            let images = paths.filter { UTType(filenameExtension: ($0 as NSString).pathExtension)?.conforms(to: .image) == true }
            session.append(.init(id: message.id, role: message.role == .user ? .user : .assistant,
                                 blocks: [.text(content)], timestamp: message.timestamp,
                                 attachedImagePaths: images.isEmpty ? nil : images))
        }
        return session
    }

    static func snapshot(_ messages: [PalmiChatMessage], through id: UUID) throws -> [PalmiChatMessage] {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileReadUnknown) }
        var prefix = Array(messages[...index])
        // Totals and task status on a completed header describe the whole run.
        // A mid-turn cut must not carry progress from the discarded suffix.
        if let next = messages.dropFirst(index + 1).first, !next.isLeadingUserMessage,
           let headerIndex = prefix.lastIndex(where: { $0.kind == .sessionHeader }),
           !prefix.suffix(from: headerIndex).contains(where: \.isLeadingUserMessage),
           let header = prefix[headerIndex].sessionHeader {
            let original = prefix[headerIndex]
            prefix[headerIndex] = .init(id: original.id, role: original.role, kind: .sessionHeader,
                                        content: original.content, sessionHeader: .init(
                                            startedAt: header.startedAt,
                                            finishedAt: max(header.startedAt, messages[index].timestamp),
                                            responsePresentation: header.responsePresentation),
                                        timestamp: original.timestamp)
        }
        return prefix
    }
}

extension PalmiChatMessage {
    func copyingAttachments(_ attachments: [PalmiChatAttachment]) -> Self {
        Self(id: id, role: role, kind: kind, content: content, toolCall: toolCall, sessionHeader: sessionHeader,
                    contextCompaction: contextCompaction, attachments: attachments, quotedInput: quotedInput, turnPlacement: turnPlacement,
                    foldBehavior: foldBehavior, responseSegment: responseSegment, richContentVersion: richContentVersion,
                    timestamp: timestamp)
    }
}
