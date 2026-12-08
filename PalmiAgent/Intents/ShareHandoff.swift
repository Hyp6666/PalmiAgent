import Foundation
import UniformTypeIdentifiers

@MainActor
enum ShareHandoff {
    static func publishWorkspaces(_ projects: [WorkspaceProjectRecord]) {
        let records = projects.map { SharedWorkspace(id: $0.id, name: $0.name) }
        if let data = try? JSONEncoder().encode(records) {
            ShareInbox.preferences?.set(data, forKey: "share-workspaces")
        }
        ShareInbox.preferences?.set(PalmiLanguage.current.rawValue, forKey: "share-language")
    }

    static func pending(in directory: URL? = nil) throws -> [(SharedRequest, URL)] {
        let folders = try FileManager.default.contentsOfDirectory(at: directory ?? ShareInbox.directory(), includingPropertiesForKeys: nil,
                                                                   options: .skipsHiddenFiles)
        return folders.compactMap { folder -> (SharedRequest, URL)? in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  let data = try? Data(contentsOf: folder.appendingPathComponent("request.json")),
                  let item = try? JSONDecoder().decode(SharedRequest.self, from: data), item.id == id else { return nil }
            return (item, folder)
        }.sorted { $0.0.created < $1.0.created }
    }

    static func receive(_ item: SharedRequest, folder: URL, store: WorkspaceStore) throws -> WorkspaceSelection {
        let manager = store.workspaceManager
        let title = [item.turns.first?.question, item.draft, item.sources.first?.title, ShareInbox.label("quick")]
            .compactMap { $0 }.first { !$0.isEmpty } ?? ShareInbox.label("quick")
        let project: WorkspaceProjectRecord
        if item.action == .save {
            guard let destination = item.project.flatMap({ id in store.projects.first { $0.id == id } }) ??
                    (item.project == nil ? store.defaultWorkspace : nil) else {
                throw NSError(domain: "PalmiShare", code: 1, userInfo: [NSLocalizedDescriptionKey: ShareInbox.label("projectMissing")])
            }
            project = destination
        } else {
            // The same UUID identifies this import across a retry, including a cold start after project creation.
            project = try manager.listProjects(on: .chat).first { $0.id == item.id } ??
                manager.createProject(named: String(title.prefix(64)), id: item.id, surface: .chat, initialThreadName: nil, activate: false)
        }
        let selection = WorkspaceSelection(projectID: project.id, threadID: item.id)
        if !(try manager.listThreads(in: project.id)).contains(where: { $0.id == item.id }) {
            _ = try manager.createThread(named: String(title.prefix(64)), in: project.id, id: item.id)
        }
        try manager.withSelection(selection) {
            if let existing = try manager.loadAgentSessionForCurrentThread(), existing.id == item.id { return }
            let sourceText = item.sources.filter { !$0.text.isEmpty }.map(\.text).joined(separator: "\n\n")
            let relativeDirectory = "Shared/" + item.id.uuidString
            var attachments: [PalmiChatAttachment] = []
            var images: [String] = []
            for (index, source) in item.sources.enumerated() where source.hasFile {
                let name = URL(fileURLWithPath: source.title).lastPathComponent
                let safeName = ["", ".", ".."].contains(name) ? "Attachment" : String(name.prefix(120))
                let relative = "\(relativeDirectory)/\(index + 1)-\(safeName)"
                let dest = try manager.url(for: relative)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: dest.path) {
                    // Copy to a temporary sibling, then rename. A failed copy is never treated as a completed attachment.
                    let temporary = dest.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    try FileManager.default.copyItem(at: folder.appendingPathComponent(source.id.uuidString), to: temporary)
                    try FileManager.default.moveItem(at: temporary, to: dest)
                }
                attachments.append(PalmiChatAttachment(id: source.id, name: safeName, relativePath: relative, source: .filePicker))
                if source.kind == .image { images.append(relative) }
            }
            var messages: [PalmiChatMessage] = []
            var history: [AgentMessage] = []
            if !sourceText.isEmpty || !attachments.isEmpty {
                messages.append(.init(role: .user, content: sourceText, attachments: attachments))
                let prompt = ([sourceText] + attachments.map(\.relativePath)).filter { !$0.isEmpty }.joined(separator: "\n")
                history.append(.user(text: prompt, imagePaths: images))
            }
            for turn in item.turns {
                messages.append(.init(id: turn.id, role: .user, content: turn.question))
                history.append(.user(text: turn.question))
                if !turn.answer.isEmpty {
                    messages.append(.init(role: .agent, content: turn.answer))
                    history.append(.assistant(text: turn.answer, toolUses: []))
                }
            }
            if item.action == .save {
                let body = ([sourceText] + item.turns.flatMap { ["## " + $0.question, $0.answer] } + [item.draft])
                    .filter { !$0.isEmpty }.joined(separator: "\n\n")
                if !body.isEmpty {
                    _ = try manager.createDirectory(at: relativeDirectory)
                    _ = try manager.writeText(body, to: relativeDirectory + "/Conversation.md")
                }
            }
            if item.action != .save && !item.draft.isEmpty { try manager.writeShareDraft(item.draft, for: selection) }
            try manager.replaceHistory(messages, session: AgentSession(id: item.id, messages: history), in: selection)
        }
        store.reload()
        return selection
    }
}
