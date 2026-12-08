import AppIntents
import UIKit
import UniformTypeIdentifiers

struct QuickAskIntent: AppIntent {
    static let title = LocalizedStringResource("quick", table: "PalmiShare")
    static let openAppWhenRun = true
    @Parameter(title: LocalizedStringResource("question", table: "PalmiShare")) var question: String

    func perform() async throws -> some IntentResult {
        try ShareInbox.enqueue(SharedRequest(action: .ask, draft: question))
        return .result()
    }
}

enum ClipboardAction: String, AppEnum {
    case summarize, translate, polish
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("actions", table: "PalmiShare"))
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .summarize: .init(title: LocalizedStringResource("summarize", table: "PalmiShare")),
        .translate: .init(title: LocalizedStringResource("translate", table: "PalmiShare")),
        .polish: .init(title: LocalizedStringResource("polish", table: "PalmiShare"))
    ]
}

struct AnalyzeClipboardIntent: AppIntent {
    static let title = LocalizedStringResource("clipboard", table: "PalmiShare")
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("actions", table: "PalmiShare"), default: .summarize)
    var action: ClipboardAction

    @MainActor func perform() async throws -> some IntentResult {
        let pasteboard = UIPasteboard.general
        var item = SharedRequest(action: .ask, draft: ShareInbox.label(action.rawValue))
        let folder = try ShareInbox.staging(item.id)
        defer { try? FileManager.default.removeItem(at: folder) }
        if let image = pasteboard.image, let data = image.pngData() {
            let source = SharedSource(id: UUID(), kind: .image, title: "Clipboard.png", type: UTType.png.identifier, hasFile: true)
            try data.write(to: folder.appendingPathComponent(source.id.uuidString), options: .atomic)
            item.sources = [source]
        } else if let text = pasteboard.string ?? pasteboard.url?.absoluteString, !text.isEmpty {
            item.sources = [SharedSource(id: UUID(), kind: .text, title: String(text.prefix(60)), type: UTType.plainText.identifier, text: text)]
        } else {
            throw NSError(domain: "PalmiShare", code: 2, userInfo: [NSLocalizedDescriptionKey: ShareInbox.label("empty")])
        }
        try ShareInbox.publish(item, from: folder)
        return .result()
    }
}

struct ShareWorkspaceEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("workspace", table: "PalmiShare"))
    static let defaultQuery = ShareWorkspaceQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ShareWorkspaceQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [ShareWorkspaceEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ShareWorkspaceEntity] {
        ShareInbox.workspaces.map { ShareWorkspaceEntity(id: $0.id, name: $0.name) }
    }
}

struct ImportWorkspaceFileIntent: AppIntent {
    static let title = LocalizedStringResource("importFile", table: "PalmiShare")
    static let openAppWhenRun = true
    @Parameter(title: LocalizedStringResource("file", table: "PalmiShare")) var file: IntentFile
    @Parameter(title: LocalizedStringResource("workspace", table: "PalmiShare")) var workspace: ShareWorkspaceEntity?

    func perform() async throws -> some IntentResult {
        let type = file.type ?? file.availableContentTypes.first ?? .data
        let source = SharedSource(id: UUID(), kind: type.conforms(to: .image) ? .image : .file,
                                  title: file.filename, type: type.identifier, hasFile: true)
        let item = SharedRequest(action: .save, project: workspace?.id, sources: [source])
        let folder = try ShareInbox.staging(item.id)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await file.withFile(contentType: type) { url, _ in
            try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(source.id.uuidString))
        }
        try ShareInbox.publish(item, from: folder)
        return .result()
    }
}
