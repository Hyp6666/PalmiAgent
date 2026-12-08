import Foundation
import UniformTypeIdentifiers

struct WorkspaceSnapshot: Sendable {
    let rootURL: URL
    let files: [URL]
}

struct WorkspaceEntry: Sendable {
    let url: URL
    let isDirectory: Bool
}

@MainActor
final class WorkspaceManager {
    var onChatMessagesSaved: ((WorkspaceSelection, [PalmiChatMessage]) -> Void)?
    var onThreadDeleted: ((WorkspaceSelection) -> Void)?
    var onProjectDeleted: ((UUID) -> Void)?
    var onAllWorkspaceDataDeleted: (() -> Void)?
    @TaskLocal static var pinnedSelection: WorkspaceSelection?
    // 项目级作用域：项目工作区与是否有会话无关，空项目也可访问其文件夹。
    @TaskLocal static var pinnedProjectID: UUID?
    @TaskLocal private static var executionStorageRoot: URL?
    @TaskLocal private static var executionFileRoot: URL?

    private let fileManager = FileManager.default
    private let storageRootOverride: URL?
    private var activeSelection: WorkspaceSelection?

    private struct ConversationSnapshot: Sendable {
        let messages: [PalmiChatMessage]
        let sessionData: Data?
    }
    private var conversationCache: [WorkspaceSelection: ConversationSnapshot] = [:]
    private var conversationRevision = 0

    // 磁盘读取与 JSON 解码提前完成，界面切换只领取快照。
    func prepareConversation(_ selection: WorkspaceSelection) async {
        guard conversationCache[selection] == nil else { return }
        let revision = conversationRevision
        let messagesURL = threadMessagesURL(for: selection.projectID, threadID: selection.threadID)
        let sessionURL = threadAgentSessionURL(for: selection.projectID, threadID: selection.threadID)
        let snapshot = await Task.detached(priority: .userInitiated) { () -> ConversationSnapshot? in
            do {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let messages = FileManager.default.fileExists(atPath: messagesURL.path)
                    ? try decoder.decode([PalmiChatMessage].self, from: Data(contentsOf: messagesURL)) : []
                let sessionData = FileManager.default.fileExists(atPath: sessionURL.path)
                    ? try Data(contentsOf: sessionURL) : nil
                return ConversationSnapshot(messages: messages, sessionData: sessionData)
            } catch { return nil }
        }.value
        guard !Task.isCancelled, revision == conversationRevision, let snapshot else { return }
        if conversationCache.count >= 6 { conversationCache.removeAll(keepingCapacity: true) }
        conversationCache[selection] = snapshot
    }

    private func invalidateConversation(_ selection: WorkspaceSelection) {
        conversationRevision &+= 1
        conversationCache.removeValue(forKey: selection)
    }

    init(storageRootURL: URL? = nil) {
        storageRootOverride = storageRootURL
    }

    // Workspace managers may be short-lived in isolated import/validation contexts;
    // releasing one does not need access to main-actor state.
    nonisolated deinit {}

    private var storageRoot: URL {
        if let root = Self.executionStorageRoot { return root }
        if let storageRootOverride {
            return storageRootOverride
        }
        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return baseURL.appendingPathComponent("ManualWorkspace", isDirectory: true)
    }

    private var projectsRoot: URL {
        storageRoot.appendingPathComponent("projects", isDirectory: true)
    }

    private var globalSkillsRoot: URL {
        storageRoot.appendingPathComponent("skills/global", isDirectory: true)
    }

    func withSelection<T>(
        _ selection: WorkspaceSelection,
        operation: () throws -> T
    ) rethrows -> T {
        try Self.$pinnedSelection.withValue(selection, operation: operation)
    }

    func withSelection<T>(
        _ selection: WorkspaceSelection,
        operation: () async throws -> T
    ) async rethrows -> T {
        try await Self.$pinnedSelection.withValue(selection, operation: operation)
    }

    /// 按项目作用域执行操作。项目文件夹属于项目、与是否有会话无关——
    /// 空项目也能读写它自己的工作区。
    func withProject<T>(
        _ projectID: UUID,
        operation: () throws -> T
    ) rethrows -> T {
        try Self.$pinnedProjectID.withValue(projectID, operation: operation)
    }

    func withProject<T>(
        _ projectID: UUID,
        operation: () async throws -> T
    ) async rethrows -> T {
        try await Self.$pinnedProjectID.withValue(projectID, operation: operation)
    }

    func ensureWorkspace() throws -> URL {
        try currentThreadWorkspaceURL()
    }

    /// Professional delegation keeps session metadata disposable and never activates a UI project.
    func withTemporaryProfessionalWorkspace<T>(
        using workspaceRoot: URL? = nil,
        operation: () async throws -> T
    ) async throws -> T {
        let scratch = fileManager.temporaryDirectory
            .appendingPathComponent("palmi-professional-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: scratch) }
        return try await Self.$executionStorageRoot.withValue(scratch) {
            let project = try createProject(named: "Professional delegation", activate: false)
            guard let thread = try listThreads(in: project.id).first else {
                throw AppError.invalidState("临时专业会话创建失败。")
            }
            let selection = WorkspaceSelection(projectID: project.id, threadID: thread.id)
            return try await Self.$pinnedProjectID.withValue(nil) {
                try await withSelection(selection) {
                    try await Self.$executionFileRoot.withValue(workspaceRoot) {
                        try await operation()
                    }
                }
            }
        }
    }

    func runtimeWorkspaceURL() throws -> URL {
        if Self.executionStorageRoot != nil {
            return try ensureProjectWorkspace(for: currentSelection().projectID)
        }
        return try currentThreadWorkspaceURL()
    }

    func writeReadme() throws -> URL {
        let content = """
        # PalmiAgent 工作会话

        这是当前会话的工作目录。

        - 这里会放 README、脚本、网页抓取结果和日志
        - 项目和会话信息由上层工作区管理器维护
        - 当前时间：\(Date().formatted(date: .abbreviated, time: .standard))
        """
        return try writeText(content, to: "README.md")
    }

    func writeReadme(title: String, body: String, to relativePath: String = "README.md") throws -> URL {
        let content = """
        # \(title)

        \(body)
        """
        return try writeText(content, to: relativePath)
    }

    func listFiles() throws -> WorkspaceSnapshot {
        let root = try ensureWorkspace()
        let entries = try listEntries(at: ".")
        return WorkspaceSnapshot(rootURL: root, files: entries.map(\.url))
    }

    func writeWebPage(title: String, body: String) throws -> URL {
        let safeTitle = title.replacingOccurrences(of: "/", with: "-")
        return try writeText(body, to: "\(safeTitle).md")
    }

    func rootPath() throws -> String {
        try ensureWorkspace().path
    }

    func url(for relativePath: String = ".") throws -> URL {
        try resolvePath(relativePath)
    }

    func breakdownsRootURL() throws -> URL {
        let url = try resolvePath(".files/breakdowns")
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func workspaceRelativePath(for url: URL) throws -> String {
        let root = try ensureWorkspace().standardizedFileURL.resolvingSymlinksInPath()
        let candidate = url.standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.pathComponents.starts(with: root.pathComponents) else {
            throw AppError.permissionDenied("路径不在工作区内。")
        }
        return candidate.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }

    func itemExists(at relativePath: String) throws -> Bool {
        let url = try resolvePath(relativePath)
        return fileManager.fileExists(atPath: url.path)
    }

    func listEntries(at relativePath: String = ".", showHiddenFiles: Bool = false) throws -> [WorkspaceEntry] {
        let directoryURL = try resolvePath(relativePath)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AppError.invalidState("目标路径不是目录：\(relativePath)")
        }

        let urls = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: directoryListingOptions(showHiddenFiles: showHiddenFiles)
        )

        return try urls
            .filter { shouldDisplayWorkspaceEntry($0, showHiddenFiles: showHiddenFiles) }
            .map { url in
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                return WorkspaceEntry(url: url, isDirectory: values.isDirectory == true)
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
            }
    }

    func listEntryNames(at relativePath: String = ".") throws -> [String] {
        try listEntries(at: relativePath).map(\.url.lastPathComponent)
    }

    func listFileURLsRecursively(at relativePath: String = ".") throws -> [URL] {
        let root = try resolvePath(relativePath)
        let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var urls: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            if values.isDirectory != true {
                urls.append(url)
            }
        }
        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func directoryTree(at relativePath: String = ".") throws -> String {
        let baseURL = try resolvePath(relativePath)
        let root = try ensureWorkspace()
        let displayRoot = relativePath == "." ? root.lastPathComponent : relativePath
        var lines = [displayRoot]
        try appendTreeLines(for: baseURL, prefix: "", into: &lines)
        return lines.joined(separator: "\n")
    }

    func listFileTree(at relativePath: String = ".", showHiddenFiles: Bool = false) throws -> [WorkspaceFileNode] {
        let directoryURL = try resolvePath(relativePath)
        let workspaceRoot = try ensureWorkspace()
        return try buildFileNodes(in: directoryURL, workspaceRoot: workspaceRoot, showHiddenFiles: showHiddenFiles)
    }

    func previewText(at relativePath: String, maxCharacters: Int = 4_000) throws -> String? {
        let url = try resolvePath(relativePath)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }

        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let fileSize = values.fileSize, fileSize > 512_000 {
            return "文件过大，已省略预览。"
        }

        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.count > maxCharacters {
                return String(text.prefix(maxCharacters)) + "\n\n... 已截断预览 ..."
            }
            return text
        } catch {
            return "该文件暂不支持文本预览。"
        }
    }

    func exportArchiveForCurrentThread() throws -> URL {
        let project = try currentProject()
        let workspaceURL = try ensureWorkspace()
        let archiveName = archiveBaseName(
            projectName: project.name,
            relativePath: nil,
            rootLabel: "项目文件夹"
        )
        return try shareableURL(for: workspaceURL, preferredArchiveName: archiveName)
    }

    func exportableURL(at relativePath: String) throws -> URL {
        let url = try resolvePath(relativePath)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw AppError.invalidState("目标不存在。")
        }

        guard isDirectory.boolValue else {
            return url
        }

        let project = try currentProject()
        let archiveName = archiveBaseName(
            projectName: project.name,
            relativePath: relativePath,
            rootLabel: "项目文件夹"
        )
        return try shareableURL(for: url, preferredArchiveName: archiveName)
    }

    func createDirectory(at relativePath: String) throws -> URL {
        let url = try resolvePath(relativePath)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        try touchActiveThread()
        return url
    }

    func writeText(_ text: String, to relativePath: String) throws -> URL {
        let url = try resolvePath(relativePath)
        let parent = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try touchActiveThread()
        return url
    }

    func writeData(
        _ data: Data,
        to relativePath: String,
        touchThread: Bool = true
    ) throws -> URL {
        let url = try resolvePath(relativePath)
        let parent = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
        try data.write(to: url, options: .atomic)
        if touchThread {
            try touchActiveThread()
        }
        return url
    }

    func appendText(_ text: String, to relativePath: String) throws -> URL {
        let url = try resolvePath(relativePath)
        if !fileManager.fileExists(atPath: url.path) {
            return try writeText(text, to: relativePath)
        }

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        // 检查文件末尾是否以换行符结尾，如果不是则先补一个换行
        let endOffset = try handle.seekToEnd()
        if endOffset > 0 {
            try handle.seek(toOffset: endOffset - 1)
            if let lastByteData = try handle.read(upToCount: 1),
               let lastByte = lastByteData.first,
               lastByte != UInt8(ascii: "\n") {
                try handle.seekToEnd()
                try handle.write(contentsOf: Data([UInt8(ascii: "\n")]))
            } else {
                try handle.seekToEnd()
            }
        }

        if let data = text.data(using: .utf8) {
            try handle.write(contentsOf: data)
        }
        try touchActiveThread()
        return url
    }

    func readText(at relativePath: String) throws -> String {
        let url = try resolvePath(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func removeItem(at relativePath: String) throws {
        let url = try resolvePath(relativePath)
        guard fileManager.fileExists(atPath: url.path) else {
            throw AppError.invalidState("目标不存在：\(relativePath)")
        }
        try fileManager.removeItem(at: url)
        try touchActiveThread()
    }

    func moveItem(from sourcePath: String, to destinationPath: String) throws -> URL {
        let sourceURL = try resolvePath(sourcePath)
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw AppError.invalidState("源路径不存在：\(sourcePath)")
        }
        let destinationURL = try resolvePath(destinationPath)
        let parent = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
        if fileManager.fileExists(atPath: destinationURL.path) {
            throw AppError.invalidState("目标路径已存在：\(destinationPath)")
        }
        try fileManager.moveItem(at: sourceURL, to: destinationURL)
        try touchActiveThread()
        return destinationURL
    }

    func copyItem(from sourcePath: String, to destinationPath: String) throws -> URL {
        let sourceURL = try resolvePath(sourcePath)
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw AppError.invalidState("源路径不存在：\(sourcePath)")
        }
        let destinationURL = try resolvePath(destinationPath)
        let parent = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
        if fileManager.fileExists(atPath: destinationURL.path) {
            throw AppError.invalidState("目标路径已存在：\(destinationPath)")
        }
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        try touchActiveThread()
        return destinationURL
    }

    func importAttachmentsToHiddenFiles(_ attachments: [WorkspaceImportedAttachment]) throws -> WorkspaceAttachmentBatch {
        guard !attachments.isEmpty else {
            throw AppError.invalidState("没有可导入的附件。")
        }

        let workspaceURL = try ensureWorkspace()
        _ = try ensureHiddenFilesRoot(in: workspaceURL)
        let createdAt = Date()
        let datePath = Self.attachmentDateFormatter.string(from: createdAt)
        let batchID = "\(Self.attachmentTimeFormatter.string(from: createdAt))-\(UUID().uuidString.prefix(4).lowercased())"
        let batchRelativePath = ".files/uploads/\(datePath)/\(batchID)"
        let originalRelativePath = "\(batchRelativePath)/original"
        let previewRelativePath = "\(batchRelativePath)/preview"
        let extractedRelativePath = "\(batchRelativePath)/extracted"

        let batchURL = try resolvePath(batchRelativePath)
        let originalURL = try resolvePath(originalRelativePath)
        let previewURL = try resolvePath(previewRelativePath)
        let extractedURL = try resolvePath(extractedRelativePath)
        try fileManager.createDirectory(at: originalURL, withIntermediateDirectories: true, attributes: nil)
        try fileManager.createDirectory(at: previewURL, withIntermediateDirectories: true, attributes: nil)
        try fileManager.createDirectory(at: extractedURL, withIntermediateDirectories: true, attributes: nil)

        let storedAttachments = try attachments.map { attachment in
            try storeImportedAttachment(
                attachment,
                in: originalURL,
                workspaceRoot: workspaceURL,
                createdAt: createdAt
            )
        }

        let batch = WorkspaceAttachmentBatch(
            id: batchID,
            createdAt: createdAt,
            relativePath: batchRelativePath,
            originalRelativePath: originalRelativePath,
            previewRelativePath: previewRelativePath,
            extractedRelativePath: extractedRelativePath,
            attachments: storedAttachments
        )
        try writeJSON(
            WorkspaceAttachmentBatchMetadata(batch: batch),
            to: batchURL.appendingPathComponent("metadata.json")
        )
        try touchActiveThread()
        return batch
    }

    func importAttachments(
        _ attachments: [WorkspaceImportedAttachment],
        toDirectory relativePath: String
    ) throws -> [WorkspaceStoredAttachment] {
        guard !attachments.isEmpty else {
            throw AppError.invalidState("没有可导入的附件。")
        }

        let workspaceURL = try ensureWorkspace()
        let normalizedPath = normalizedRelativeDirectoryPath(relativePath)
        let directoryURL = try resolvePath(normalizedPath)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AppError.invalidState("目标路径不是目录：\(relativePath)")
        }

        let createdAt = Date()
        let stored = try attachments.map { attachment in
            try storeImportedAttachment(
                attachment,
                in: directoryURL,
                workspaceRoot: workspaceURL,
                createdAt: createdAt
            )
        }
        try touchActiveThread()
        return stored
    }

    struct FileItemInfo: Sendable {
        let exists: Bool
        let isDirectory: Bool
        let fileSize: Int?
        let modifiedAt: Date?
        let childCount: Int?
    }

    func fileInfo(at relativePath: String) throws -> FileItemInfo {
        let url = try resolvePath(relativePath)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return FileItemInfo(exists: false, isDirectory: false, fileSize: nil, modifiedAt: nil, childCount: nil)
        }

        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let childCount: Int?
        if isDirectory.boolValue {
            childCount = try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ).count
        } else {
            childCount = nil
        }

        return FileItemInfo(
            exists: true,
            isDirectory: isDirectory.boolValue,
            fileSize: isDirectory.boolValue ? nil : values.fileSize,
            modifiedAt: values.contentModificationDate,
            childCount: childCount
        )
    }

    func listProjects() throws -> [WorkspaceProjectRecord] {
        try listProjects(on: .professional)
    }

    func listProjects(on surface: WorkspaceProjectSurface? = nil) throws -> [WorkspaceProjectRecord] {
        _ = try ensureWorkspaceStorage()
        let entries = try fileManager.contentsOfDirectory(
            at: projectsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        return try entries.compactMap { url in
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else { return nil }
            return try? readProject(at: url)
        }
        .filter { project in
            guard let surface else { return true }
            return project.surface == surface
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    func createProject(
        named name: String,
        id: UUID = UUID(),
        surface: WorkspaceProjectSurface = .professional,
        initialThreadName: String? = "主会话",
        activate: Bool = true,
        isDefault: Bool = false
    ) throws -> WorkspaceProjectRecord {
        _ = try ensureWorkspaceStorage()
        let project = WorkspaceProjectRecord(
            id: id,
            name: normalizedDisplayName(name, fallback: "未命名项目"),
            createdAt: .now,
            surface: surface,
            isDefault: isDefault
        )
        let directoryURL = projectDirectoryURL(for: project.id)
        let workspaceURL = projectWorkspaceDirectoryURL(for: project.id)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: nil)
        try fileManager.createDirectory(at: threadsDirectoryURL(for: project.id), withIntermediateDirectories: true, attributes: nil)
        try fileManager.createDirectory(at: workspaceURL, withIntermediateDirectories: true, attributes: nil)
        _ = try ensureHiddenFilesRoot(in: workspaceURL)
        try writeJSON(project, to: projectManifestURL(for: project.id))

        // initialThreadName 为 nil：只建工作区本身（新会话草稿会在首次发送时再建会话）。
        if let initialThreadName {
            let initialThread = try createThread(named: initialThreadName, in: project.id)
            if activate { try activateThread(projectID: project.id, threadID: initialThread.id) }
        }
        return project
    }

    func renameProject(projectID: UUID, to newName: String) throws {
        let directoryURL = projectDirectoryURL(for: projectID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标项目不存在。")
        }

        var project = try readProject(at: directoryURL)
        project.name = normalizedDisplayName(newName, fallback: project.name)
        try writeJSON(project, to: projectManifestURL(for: projectID))
    }

    func deleteProject(projectID: UUID) throws {
        conversationRevision &+= 1
        conversationCache = conversationCache.filter { $0.key.projectID != projectID }
        let directoryURL = projectDirectoryURL(for: projectID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标项目不存在。")
        }

        if activeSelection?.projectID == projectID {
            activeSelection = nil
        }
        try fileManager.removeItem(at: directoryURL)
        onProjectDeleted?(projectID)
    }

    func listThreads(in projectID: UUID) throws -> [WorkspaceThreadRecord] {
        _ = try ensureWorkspaceStorage()
        let directoryURL = threadsDirectoryURL(for: projectID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            return []
        }

        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey]
        let entries = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )

        return try entries.compactMap { url -> (thread: WorkspaceThreadRecord, created: Date)? in
            let values = try url.resourceValues(forKeys: keys)
            guard values.isDirectory == true, let thread = try? readThread(at: url) else { return nil }
            return (thread, values.creationDate ?? thread.createdAt)
        }
        .sorted { lhs, rhs in
            if lhs.thread.updatedAt != rhs.thread.updatedAt { return lhs.thread.updatedAt > rhs.thread.updatedAt }
            if lhs.thread.createdAt != rhs.thread.createdAt { return lhs.thread.createdAt > rhs.thread.createdAt }
            // Existing manifests store whole seconds. Branches or imports can create two in that interval.
            if lhs.created != rhs.created { return lhs.created > rhs.created }
            return lhs.thread.id.uuidString < rhs.thread.id.uuidString
        }
        .map(\.thread)
    }

    func createThread(
        named name: String,
        in projectID: UUID,
        id: UUID = UUID(),
        subagentOrigin: WorkspaceSubagentOrigin? = nil,
        subagentStatus: AgentSubagentStatus? = nil
    ) throws -> WorkspaceThreadRecord {
        _ = try ensureWorkspaceStorage()
        let threadsURL = threadsDirectoryURL(for: projectID)
        try fileManager.createDirectory(at: threadsURL, withIntermediateDirectories: true, attributes: nil)

        let thread = WorkspaceThreadRecord(
            id: id,
            projectID: projectID,
            name: normalizedDisplayName(name, fallback: "新会话"),
            createdAt: .now,
            updatedAt: .now,
            modelPlanOverride: nil,
            subagentOrigin: subagentOrigin,
            subagentStatus: subagentStatus
        )
        let directoryURL = threadDirectoryURL(for: projectID, threadID: thread.id)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: nil)
        try writeJSON(thread, to: threadManifestURL(for: projectID, threadID: thread.id))
        return thread
    }

    func updateThreadSubagentStatus(
        projectID: UUID,
        threadID: UUID,
        status: AgentSubagentStatus
    ) throws {
        let directoryURL = threadDirectoryURL(for: projectID, threadID: threadID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标 subagent 会话不存在。")
        }
        var thread = try readThread(at: directoryURL)
        guard thread.subagentOrigin != nil else {
            throw AppError.invalidState("目标会话不是 subagent。")
        }
        thread.subagentStatus = status
        thread.updatedAt = .now
        try writeJSON(thread, to: threadManifestURL(for: projectID, threadID: threadID))
    }

    func renameThread(projectID: UUID, threadID: UUID, to newName: String) throws {
        let directoryURL = threadDirectoryURL(for: projectID, threadID: threadID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标会话不存在。")
        }

        var thread = try readThread(at: directoryURL)
        thread.name = normalizedDisplayName(newName, fallback: thread.name)
        thread.updatedAt = .now
        try writeJSON(thread, to: threadManifestURL(for: projectID, threadID: threadID))
    }

    func updateThreadModelPlanOverride(
        projectID: UUID,
        threadID: UUID,
        override: ModelPlanSessionOverride?
    ) throws {
        let directoryURL = threadDirectoryURL(for: projectID, threadID: threadID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标会话不存在。")
        }

        var thread = try readThread(at: directoryURL)
        thread.modelPlanOverride = override
        thread.updatedAt = .now
        try writeJSON(thread, to: threadManifestURL(for: projectID, threadID: threadID))
    }

    /// 模型库兼容投影的字段级 patch：只改 modelPlanOverride，不改 updatedAt 与其他字段。
    func patchThreadModelPlanOverride(
        projectID: UUID,
        threadID: UUID,
        override: ModelPlanSessionOverride?
    ) throws {
        let directoryURL = threadDirectoryURL(for: projectID, threadID: threadID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标会话不存在。")
        }
        var thread = try readThread(at: directoryURL)
        guard thread.modelPlanOverride != override else { return }
        thread.modelPlanOverride = override
        try writeJSON(thread, to: threadManifestURL(for: projectID, threadID: threadID))
    }

    func deleteThread(projectID: UUID, threadID: UUID) throws {
        invalidateConversation(WorkspaceSelection(projectID: projectID, threadID: threadID))
        let directoryURL = threadDirectoryURL(for: projectID, threadID: threadID)
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            throw AppError.invalidState("目标会话不存在。")
        }

        let deletingActiveThread = activeSelection?.projectID == projectID && activeSelection?.threadID == threadID
        try fileManager.removeItem(at: directoryURL)
        onThreadDeleted?(WorkspaceSelection(projectID: projectID, threadID: threadID))
        onChatMessagesSaved?(WorkspaceSelection(projectID: projectID, threadID: threadID), [])

        guard deletingActiveThread else { return }

        // 允许项目里没有会话：删除最后一个会话时不再自动新建替代会话。
        // 仍有剩余会话则切到下一个；否则清空激活选中，交由上层重新解析。
        let remainingThreads = try listThreads(in: projectID)
        if let nextThread = remainingThreads.first {
            activeSelection = WorkspaceSelection(projectID: projectID, threadID: nextThread.id)
        } else {
            activeSelection = nil
        }
    }

    /// 新会话草稿：界面不指向任何会话，后台任务刷新列表时也不会把界面拉回旧会话。
    func clearActiveSelection() {
        activeSelection = nil
    }

    func activateThread(projectID: UUID, threadID: UUID) throws {
        let threadURL = threadDirectoryURL(for: projectID, threadID: threadID)
        if !fileManager.fileExists(atPath: threadURL.path) {
            throw AppError.invalidState("目标会话不存在。")
        }
        activeSelection = WorkspaceSelection(projectID: projectID, threadID: threadID)
    }

    func selection(for surface: WorkspaceProjectSurface) throws -> WorkspaceSelection? {
        if let activeSelection {
            let threadURL = threadDirectoryURL(for: activeSelection.projectID, threadID: activeSelection.threadID)
            if fileManager.fileExists(atPath: threadURL.path) {
                let activeProject = try? readProject(at: projectDirectoryURL(for: activeSelection.projectID))
                if activeProject?.surface == surface {
                    return activeSelection
                }
            }
        }

        // 允许项目里没有会话：只挑仍持有会话的项目，不再为空项目自动新建会话。
        let projects = try listProjects(on: surface)
        for project in projects {
            let threads = try listThreads(in: project.id)
            if let firstThread = threads.first {
                return WorkspaceSelection(projectID: project.id, threadID: firstThread.id)
            }
        }

        return nil
    }

    /// 用户界面上真正选中的会话：忽略后台任务为自己临时固定的会话。
    /// 界面恢复选中状态必须用它，否则后台会话收尾时刷新列表会把界面跳到那个会话。
    func userSelection() throws -> WorkspaceSelection {
        try Self.$pinnedSelection.withValue(nil) { try currentSelection() }
    }

    func currentSelection() throws -> WorkspaceSelection {
        if let pinnedSelection = Self.pinnedSelection {
            let threadURL = threadDirectoryURL(for: pinnedSelection.projectID, threadID: pinnedSelection.threadID)
            guard fileManager.fileExists(atPath: threadURL.path) else {
                throw AppError.invalidState("目标会话不存在。")
            }
            return pinnedSelection
        }

        if let activeSelection {
            let threadURL = threadDirectoryURL(for: activeSelection.projectID, threadID: activeSelection.threadID)
            if fileManager.fileExists(atPath: threadURL.path) {
                return activeSelection
            }
        }

        throw AppError.invalidState("当前没有选中的工作区会话。")
    }

    func currentProject() throws -> WorkspaceProjectRecord {
        let projectID = try currentProjectID()
        return try readProject(at: projectDirectoryURL(for: projectID))
    }

    /// 当前所属项目：项目级作用域优先，否则回退到当前选中会话所属项目。
    private func currentProjectID() throws -> UUID {
        if let projectID = Self.pinnedProjectID {
            return projectID
        }
        return try currentSelection().projectID
    }

    func currentThread() throws -> WorkspaceThreadRecord {
        let selection = try currentSelection()
        return try readThread(at: threadDirectoryURL(for: selection.projectID, threadID: selection.threadID))
    }

    func currentThreadWorkspaceURL() throws -> URL {
        if let root = Self.executionFileRoot { return root }
        // 项目工作区按项目解析：项目级作用域优先，否则回退到当前选中会话所属项目。
        if let projectID = Self.pinnedProjectID {
            return try ensureProjectWorkspace(for: projectID)
        }
        let selection = try currentSelection()
        return try ensureProjectWorkspace(for: selection.projectID)
    }

    func saveChatMessagesForCurrentThread(_ messages: [PalmiChatMessage]) throws {
        let selection = try currentSelection()
        invalidateConversation(selection)
        let url = threadMessagesURL(for: selection.projectID, threadID: selection.threadID)
        try writeJSON(messages, to: url)
        // 浏览和重复保存不能把会话时间改成当前时间。
        if let activity = messages.map({ $0.sessionHeader?.finishedAt ?? $0.timestamp }).max() {
            try touchActiveThread(at: activity)
        }
        onChatMessagesSaved?(selection, messages)
    }

    func composerDraftURL(for selection: WorkspaceSelection?, mode: String) -> URL {
        if let selection {
            return threadDirectoryURL(for: selection.projectID, threadID: selection.threadID)
                .appendingPathComponent("composer-draft.json")
        }
        return storageRoot.appendingPathComponent("composer-draft-" + mode + ".json")
    }

    func replySuggestionURL(for selection: WorkspaceSelection) -> URL {
        threadDirectoryURL(for: selection.projectID, threadID: selection.threadID)
            .appendingPathComponent("reply-suggestion.json")
    }

    func shareDraft(for selection: WorkspaceSelection) -> String? {
        let file = threadDirectoryURL(for: selection.projectID, threadID: selection.threadID).appendingPathComponent("share-draft.txt")
        return try? String(contentsOf: file, encoding: .utf8)
    }

    func writeShareDraft(_ draft: String, for selection: WorkspaceSelection) throws {
        let file = threadDirectoryURL(for: selection.projectID, threadID: selection.threadID).appendingPathComponent("share-draft.txt")
        if draft.isEmpty {
            if fileManager.fileExists(atPath: file.path) { try fileManager.removeItem(at: file) }
        } else {
            try draft.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    func loadChatMessagesForCurrentThread() throws -> [PalmiChatMessage] {
        let selection = try currentSelection()
        if let cached = conversationCache[selection] { return cached.messages }
        let url = threadMessagesURL(for: selection.projectID, threadID: selection.threadID)
        guard fileManager.fileExists(atPath: url.path) else {
            return []
        }
        return try readJSON([PalmiChatMessage].self, from: url)
    }

    func threadHasMessages(projectID: UUID, threadID: UUID) -> Bool {
        let url = threadMessagesURL(for: projectID, threadID: threadID)
        guard fileManager.fileExists(atPath: url.path) else { return false }
        guard let messages = try? readJSON([PalmiChatMessage].self, from: url) else { return false }
        return !messages.isEmpty
    }

    /// 当前会话的工具结果产物目录（会话私有，不在用户工作区根目录下）。
    func toolResultArtifactsDirectoryForCurrentThread() throws -> URL {
        let selection = try currentSelection()
        let url = threadDirectoryURL(for: selection.projectID, threadID: selection.threadID)
            .appendingPathComponent("tool-results", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func saveAgentSessionForCurrentThread(_ session: AgentSession) throws {
        let selection = try currentSelection()
        invalidateConversation(selection)
        let url = threadAgentSessionURL(for: selection.projectID, threadID: selection.threadID)
        try writeJSON(session, to: url)
    }

    func loadAgentSessionForCurrentThread() throws -> AgentSession? {
        let selection = try currentSelection()
        if let cached = conversationCache[selection] {
            guard let data = cached.sessionData else { return nil }
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(AgentSession.self, from: data)
        }
        let url = threadAgentSessionURL(for: selection.projectID, threadID: selection.threadID)
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }
        return try readJSON(AgentSession.self, from: url)
    }

    func saveRunLedgerForCurrentThread(_ ledger: AgentRunLedger) throws {
        let selection = try currentSelection()
        let url = threadRunLedgerURL(for: selection.projectID, threadID: selection.threadID)
        try writeJSON(ledger, to: url)
    }

    func loadRunLedgerForCurrentThread() throws -> AgentRunLedger? {
        let selection = try currentSelection()
        let url = threadRunLedgerURL(for: selection.projectID, threadID: selection.threadID)
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }
        return try readJSON(AgentRunLedger.self, from: url)
    }

    func globalSkillsRootURL() throws -> URL {
        _ = try ensureWorkspaceStorage()
        if !fileManager.fileExists(atPath: globalSkillsRoot.path) {
            try fileManager.createDirectory(at: globalSkillsRoot, withIntermediateDirectories: true, attributes: nil)
        }
        return globalSkillsRoot
    }

    func workspaceStorageRootURL() -> URL {
        storageRoot
    }

    func deleteAllWorkspaceData() throws {
        conversationRevision &+= 1
        conversationCache.removeAll()
        activeSelection = nil
        if fileManager.fileExists(atPath: storageRoot.path) {
            try fileManager.removeItem(at: storageRoot)
        }
        onAllWorkspaceDataDeleted?()
    }

    func projectSkillsRootURL(for projectID: UUID) throws -> URL {
        let projectURL = projectDirectoryURL(for: projectID)
        guard fileManager.fileExists(atPath: projectURL.path) else {
            throw AppError.invalidState("目标项目不存在。")
        }

        let skillsURL = projectURL.appendingPathComponent("skills", isDirectory: true)
        if !fileManager.fileExists(atPath: skillsURL.path) {
            try fileManager.createDirectory(at: skillsURL, withIntermediateDirectories: true, attributes: nil)
        }
        return skillsURL
    }

    private func resolvePath(_ relativePath: String) throws -> URL {
        let root = try ensureWorkspace().standardizedFileURL
        let normalized = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty || normalized == "." {
            return root
        }

        let components = URL(fileURLWithPath: normalized).pathComponents
        if components.contains("..") {
            throw AppError.permissionDenied("不允许访问工作区外部路径：\(relativePath)")
        }

        let candidate = root.appendingPathComponent(normalized).standardizedFileURL
        let rootComponents = root.pathComponents
        guard candidate.pathComponents.starts(with: rootComponents) else {
            throw AppError.permissionDenied("不允许访问工作区外部路径：\(relativePath)")
        }
        let resolvedRoot = root.resolvingSymlinksInPath()
        guard !normalized.hasPrefix("/") else { throw RawTextReadError.outsideWorkspace }
        // Resolve existing ancestors too: the leaf of a new output need not exist yet.
        var ancestor = candidate
        while ancestor.pathComponents.count > rootComponents.count,
              !fileManager.fileExists(atPath: ancestor.path) {
            if (try? fileManager.destinationOfSymbolicLink(atPath: ancestor.path)) != nil {
                throw RawTextReadError.outsideWorkspace
            }
            ancestor.deleteLastPathComponent()
        }
        guard ancestor.resolvingSymlinksInPath().pathComponents.starts(with: resolvedRoot.pathComponents) else {
            throw RawTextReadError.outsideWorkspace
        }
        return candidate
    }

    private func appendTreeLines(for directoryURL: URL, prefix: String, into lines: inout [String]) throws {
        let entries = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        for (index, entry) in entries.enumerated() {
            let values = try entry.resourceValues(forKeys: [.isDirectoryKey])
            let isLast = index == entries.count - 1
            let connector = isLast ? "└─ " : "├─ "
            let suffix = values.isDirectory == true ? "/" : ""
            lines.append("\(prefix)\(connector)\(entry.lastPathComponent)\(suffix)")

            if values.isDirectory == true {
                let childPrefix = prefix + (isLast ? "   " : "│  ")
                try appendTreeLines(for: entry, prefix: childPrefix, into: &lines)
            }
        }
    }

    private func buildFileNodes(
        in directoryURL: URL,
        workspaceRoot: URL,
        showHiddenFiles: Bool
    ) throws -> [WorkspaceFileNode] {
        let entries = try listEntries(atURL: directoryURL, showHiddenFiles: showHiddenFiles)
        return try entries.map { entry in
            let relativePath = relativePath(for: entry.url, root: workspaceRoot)
            let children = entry.isDirectory
                ? try buildFileNodes(in: entry.url, workspaceRoot: workspaceRoot, showHiddenFiles: showHiddenFiles)
                : []
            return WorkspaceFileNode(
                id: relativePath.isEmpty ? entry.url.lastPathComponent : relativePath,
                name: entry.url.lastPathComponent,
                relativePath: relativePath,
                url: entry.url,
                isDirectory: entry.isDirectory,
                children: children
            )
        }
    }

    private func listEntries(atURL directoryURL: URL, showHiddenFiles: Bool) throws -> [WorkspaceEntry] {
        let urls = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: directoryListingOptions(showHiddenFiles: showHiddenFiles)
        )

        return try urls
            .filter { shouldDisplayWorkspaceEntry($0, showHiddenFiles: showHiddenFiles) }
            .map { url in
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                return WorkspaceEntry(url: url, isDirectory: values.isDirectory == true)
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory && !rhs.isDirectory
                }
                return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
            }
    }

    /// 目录枚举返回 /private/var/...，工作区根是 /var/...（同一位置）。先统一解析符号链接再比较，
    /// 否则会退回只剩文件名，子文件夹里的文件就指向根目录下不存在的路径。
    private func relativePath(for url: URL, root: URL) -> String {
        let rootComponents = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let components = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        if components.count > rootComponents.count, components.starts(with: rootComponents) {
            return components.dropFirst(rootComponents.count).joined(separator: "/")
        }
        return url.lastPathComponent
    }

    private func ensureWorkspaceStorage() throws -> URL {
        if !fileManager.fileExists(atPath: storageRoot.path) {
            try fileManager.createDirectory(at: storageRoot, withIntermediateDirectories: true, attributes: nil)
        }
        if !fileManager.fileExists(atPath: projectsRoot.path) {
            try fileManager.createDirectory(at: projectsRoot, withIntermediateDirectories: true, attributes: nil)
        }
        return storageRoot
    }

    private func projectDirectoryURL(for projectID: UUID) -> URL {
        projectsRoot.appendingPathComponent(projectID.uuidString, isDirectory: true)
    }

    private func threadsDirectoryURL(for projectID: UUID) -> URL {
        projectDirectoryURL(for: projectID).appendingPathComponent("threads", isDirectory: true)
    }

    private func threadDirectoryURL(for projectID: UUID, threadID: UUID) -> URL {
        threadsDirectoryURL(for: projectID).appendingPathComponent(threadID.uuidString, isDirectory: true)
    }

    private func threadWorkspaceDirectoryURL(for projectID: UUID, threadID: UUID) -> URL {
        threadDirectoryURL(for: projectID, threadID: threadID).appendingPathComponent("workspace", isDirectory: true)
    }

    private func projectWorkspaceDirectoryURL(for projectID: UUID) -> URL {
        projectDirectoryURL(for: projectID).appendingPathComponent("workspace", isDirectory: true)
    }

    private func projectManifestURL(for projectID: UUID) -> URL {
        projectDirectoryURL(for: projectID).appendingPathComponent(".palmi-project.json")
    }

    private func threadManifestURL(for projectID: UUID, threadID: UUID) -> URL {
        threadDirectoryURL(for: projectID, threadID: threadID).appendingPathComponent(".palmi-thread.json")
    }

    private func threadMessagesURL(for projectID: UUID, threadID: UUID) -> URL {
        threadDirectoryURL(for: projectID, threadID: threadID).appendingPathComponent("chat-messages.json")
    }

    private func threadAgentSessionURL(for projectID: UUID, threadID: UUID) -> URL {
        threadDirectoryURL(for: projectID, threadID: threadID).appendingPathComponent("agent-session.json")
    }

    private func threadRunLedgerURL(for projectID: UUID, threadID: UUID) -> URL {
        threadDirectoryURL(for: projectID, threadID: threadID).appendingPathComponent("run-ledger.json")
    }

    private func readProject(at directoryURL: URL) throws -> WorkspaceProjectRecord {
        try readJSON(WorkspaceProjectRecord.self, from: directoryURL.appendingPathComponent(".palmi-project.json"))
    }

    private func readThread(at directoryURL: URL) throws -> WorkspaceThreadRecord {
        try readJSON(WorkspaceThreadRecord.self, from: directoryURL.appendingPathComponent(".palmi-thread.json"))
    }

    private func normalizedDisplayName(_ name: String, fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func ensureProjectWorkspace(for projectID: UUID) throws -> URL {
        let workspaceURL = projectWorkspaceDirectoryURL(for: projectID)
        if !fileManager.fileExists(atPath: workspaceURL.path) {
            try fileManager.createDirectory(at: workspaceURL, withIntermediateDirectories: true, attributes: nil)
        }

        try migrateLegacyThreadWorkspacesIfNeeded(for: projectID, into: workspaceURL)
        _ = try ensureHiddenFilesRoot(in: workspaceURL)
        return workspaceURL
    }

    private func ensureHiddenFilesRoot(in workspaceURL: URL) throws -> URL {
        let filesURL = workspaceURL.appendingPathComponent(".files", isDirectory: true)
        let uploadsURL = filesURL.appendingPathComponent("uploads", isDirectory: true)
        if !fileManager.fileExists(atPath: uploadsURL.path) {
            try fileManager.createDirectory(at: uploadsURL, withIntermediateDirectories: true, attributes: nil)
        }
        return filesURL
    }

    private func migrateLegacyThreadWorkspacesIfNeeded(
        for projectID: UUID,
        into workspaceURL: URL
    ) throws {
        let threads = try listThreads(in: projectID)
        for thread in threads {
            let legacyURL = threadWorkspaceDirectoryURL(for: projectID, threadID: thread.id)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: legacyURL.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                continue
            }

            try mergeDirectoryContents(
                from: legacyURL,
                into: workspaceURL,
                conflictLabel: conflictLabel(for: thread)
            )

            if try directoryIsEmpty(at: legacyURL) {
                try? fileManager.removeItem(at: legacyURL)
            }
        }
    }

    private func mergeDirectoryContents(
        from sourceURL: URL,
        into destinationURL: URL,
        conflictLabel: String
    ) throws {
        let entries = try fileManager.contentsOfDirectory(
            at: sourceURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )

        for entry in entries {
            let values = try entry.resourceValues(forKeys: [.isDirectoryKey])
            let isDirectory = values.isDirectory == true
            let destinationEntryURL = destinationURL.appendingPathComponent(
                entry.lastPathComponent,
                isDirectory: isDirectory
            )

            if !fileManager.fileExists(atPath: destinationEntryURL.path) {
                try fileManager.moveItem(at: entry, to: destinationEntryURL)
                continue
            }

            var destinationIsDirectory: ObjCBool = false
            _ = fileManager.fileExists(atPath: destinationEntryURL.path, isDirectory: &destinationIsDirectory)

            if isDirectory && destinationIsDirectory.boolValue {
                try mergeDirectoryContents(
                    from: entry,
                    into: destinationEntryURL,
                    conflictLabel: conflictLabel
                )
                if try directoryIsEmpty(at: entry) {
                    try? fileManager.removeItem(at: entry)
                }
                continue
            }

            let conflictURL = uniqueConflictURL(
                for: entry,
                in: destinationURL,
                conflictLabel: conflictLabel
            )
            try fileManager.moveItem(at: entry, to: conflictURL)
        }
    }

    private func uniqueConflictURL(
        for sourceURL: URL,
        in directoryURL: URL,
        conflictLabel: String
    ) -> URL {
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        let suffix = conflictLabel.isEmpty ? "migrated" : "migrated-\(conflictLabel)"
        var attempt = 1

        while true {
            let candidateName = if attempt == 1 {
                "\(baseName)-\(suffix)"
            } else {
                "\(baseName)-\(suffix)-\(attempt)"
            }
            let candidate = if ext.isEmpty {
                directoryURL.appendingPathComponent(candidateName)
            } else {
                directoryURL.appendingPathComponent(candidateName)
                    .appendingPathExtension(ext)
            }
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            attempt += 1
        }
    }

    private func conflictLabel(for thread: WorkspaceThreadRecord) -> String {
        let fallback = String(thread.id.uuidString.prefix(8))
        let raw = normalizedDisplayName(thread.name, fallback: fallback)
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let cleaned = raw.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : "-"
        }
        let collapsed = String(cleaned)
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "--", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? fallback : collapsed
    }

    private func directoryIsEmpty(at url: URL) throws -> Bool {
        let entries = try fileManager.contentsOfDirectory(atPath: url.path)
        return entries.isEmpty
    }

    private func shareableURL(for sourceURL: URL, preferredArchiveName: String) throws -> URL {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw AppError.invalidState("目标不存在。")
        }

        guard isDirectory.boolValue else {
            return sourceURL
        }

        let exportRoot = fileManager.temporaryDirectory
            .appendingPathComponent("PalmiExports", isDirectory: true)
        if !fileManager.fileExists(atPath: exportRoot.path) {
            try fileManager.createDirectory(at: exportRoot, withIntermediateDirectories: true, attributes: nil)
        }

        let archiveURL = exportRoot.appendingPathComponent(
            "\(preferredArchiveName).zip",
            isDirectory: false
        )

        if fileManager.fileExists(atPath: archiveURL.path) {
            try fileManager.removeItem(at: archiveURL)
        }

        try fileManager.zipItem(
            at: sourceURL,
            to: archiveURL,
            shouldKeepParent: true,
            compressionMethod: .deflate
        )
        return archiveURL
    }

    private func sanitizedArchiveBaseName(_ name: String, fallback: String) -> String {
        let normalized = normalizedDisplayName(name, fallback: fallback)
        let invalidScalars = CharacterSet.alphanumerics.union(.whitespaces).inverted
        let cleanedScalars = normalized.unicodeScalars.map { scalar -> Character in
            invalidScalars.contains(scalar) ? "-" : Character(scalar)
        }
        let collapsed = String(cleanedScalars)
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "--", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? fallback : collapsed
    }

    private func archiveBaseName(
        projectName: String,
        relativePath: String?,
        rootLabel: String
    ) -> String {
        let pathComponents: [String]
        if let relativePath {
            let trimmed = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            pathComponents = trimmed.isEmpty ? [rootLabel] : trimmed.split(separator: "/").map(String.init)
        } else {
            pathComponents = [rootLabel]
        }

        let rawName = ([projectName] + pathComponents).joined(separator: "-")
        return sanitizedArchiveBaseName(rawName, fallback: "workspace-item")
    }

    private static let attachmentDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let attachmentTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HHmmss"
        return formatter
    }()

    private func directoryListingOptions(showHiddenFiles: Bool) -> FileManager.DirectoryEnumerationOptions {
        showHiddenFiles ? [] : [.skipsHiddenFiles]
    }

    private func shouldDisplayWorkspaceEntry(_ url: URL, showHiddenFiles: Bool) -> Bool {
        let name = url.lastPathComponent
        guard name.hasPrefix(".") else { return true }
        return showHiddenFiles && name == ".files"
    }

    private func normalizedRelativeDirectoryPath(_ relativePath: String) -> String {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return normalized.isEmpty ? "." : normalized
    }

    private func storeImportedAttachment(
        _ attachment: WorkspaceImportedAttachment,
        in directoryURL: URL,
        workspaceRoot: URL,
        createdAt: Date
    ) throws -> WorkspaceStoredAttachment {
        let filename = sanitizedAttachmentFilename(
            attachment.preferredFilename,
            typeIdentifier: attachment.typeIdentifier,
            source: attachment.source
        )
        let destinationURL = uniqueDestinationURL(for: filename, in: directoryURL)

        if let data = attachment.data {
            try data.write(to: destinationURL, options: .atomic)
        } else if let sourceURL = attachment.fileURL {
            let didAccess = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        } else {
            throw AppError.invalidState("附件数据不可用。")
        }

        let values = try destinationURL.resourceValues(forKeys: [.fileSizeKey])
        return WorkspaceStoredAttachment(
            id: UUID(),
            originalFilename: attachment.preferredFilename,
            storedFilename: destinationURL.lastPathComponent,
            relativePath: relativePath(for: destinationURL, root: workspaceRoot),
            source: attachment.source,
            typeIdentifier: attachment.typeIdentifier,
            byteCount: Int64(values.fileSize ?? 0),
            createdAt: createdAt
        )
    }

    private func sanitizedAttachmentFilename(
        _ rawFilename: String,
        typeIdentifier: String?,
        source: WorkspaceAttachmentSource
    ) -> String {
        let fallbackBase: String
        switch source {
        case .camera:
            fallbackBase = "camera-\(Self.attachmentTimeFormatter.string(from: .now))"
        case .photoLibrary:
            fallbackBase = "photo-\(Self.attachmentTimeFormatter.string(from: .now))"
        case .filePicker:
            fallbackBase = "file-\(Self.attachmentTimeFormatter.string(from: .now))"
        }

        let trimmed = rawFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackExtension = typeIdentifier.flatMap { UTType($0)?.preferredFilenameExtension }
        var candidate = trimmed.isEmpty ? fallbackBase : trimmed
        candidate = candidate
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if candidate.isEmpty || candidate == "." || candidate == ".." {
            candidate = fallbackBase
        }
        if candidate.hasPrefix(".") {
            candidate = "file\(candidate)"
        }
        if URL(fileURLWithPath: candidate).pathExtension.isEmpty,
           let fallbackExtension,
           !fallbackExtension.isEmpty {
            candidate += ".\(fallbackExtension)"
        }
        return candidate
    }

    private func uniqueDestinationURL(for filename: String, in directoryURL: URL) -> URL {
        let cleanURL = URL(fileURLWithPath: filename)
        let baseName = cleanURL.deletingPathExtension().lastPathComponent
        let ext = cleanURL.pathExtension
        var attempt = 0

        while true {
            let candidateName: String
            if attempt == 0 {
                candidateName = ext.isEmpty ? baseName : "\(baseName).\(ext)"
            } else {
                candidateName = ext.isEmpty ? "\(baseName)-\(attempt + 1)" : "\(baseName)-\(attempt + 1).\(ext)"
            }
            let candidateURL = directoryURL.appendingPathComponent(candidateName, isDirectory: false)
            if !fileManager.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            attempt += 1
        }
    }

    private func writeJSON<Value: Encodable>(_ value: Value, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        let parent = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: nil)
        try data.write(to: url, options: .atomic)
    }

    private func readJSON<Value: Decodable>(_ type: Value.Type, from url: URL) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: url)
        return try decoder.decode(type, from: data)
    }

    func touchActiveThread(at date: Date = .now) throws {
        // 项目级作用域（withProject）下没有具体会话可触碰：跳过，避免误碰别的会话。
        if Self.pinnedProjectID != nil && Self.pinnedSelection == nil {
            return
        }
        guard let selection = Self.pinnedSelection ?? activeSelection else { return }
        let threadURL = threadDirectoryURL(for: selection.projectID, threadID: selection.threadID)
        var thread = try readThread(at: threadURL)
        guard date > thread.updatedAt else { return }
        thread.updatedAt = date
        try writeJSON(thread, to: threadManifestURL(for: selection.projectID, threadID: selection.threadID))
    }
}

extension WorkspaceManager: ModelLibraryThreadSource {
    func modelLibraryThreads() -> [WorkspaceThreadRecord] {
        guard let projects = try? listProjects(on: nil) else { return [] }
        return projects.flatMap { (try? listThreads(in: $0.id)) ?? [] }
    }

    func patchModelPlanOverride(_ override: ModelPlanSessionOverride?, projectID: UUID, threadID: UUID) throws {
        try patchThreadModelPlanOverride(projectID: projectID, threadID: threadID, override: override)
    }
}

extension WorkspaceManager {
    /// Swap a complete thread directory so UI and model history always cross the boundary together.
    func replaceHistory(_ messages: [PalmiChatMessage], session: AgentSession, in selection: WorkspaceSelection) throws {
        let directory = threadDirectoryURL(for: selection.projectID, threadID: selection.threadID)
        let staging = directory.deletingLastPathComponent().appendingPathComponent(".history-\(UUID())")
        defer { try? fileManager.removeItem(at: staging) }
        try fileManager.copyItem(at: directory, to: staging)
        try writeJSON(messages, to: staging.appendingPathComponent("chat-messages.json"))
        try writeJSON(session, to: staging.appendingPathComponent("agent-session.json"))
        let ledger = staging.appendingPathComponent("run-ledger.json")
        if fileManager.fileExists(atPath: ledger.path) { try fileManager.removeItem(at: ledger) }
        _ = try fileManager.replaceItemAt(directory, withItemAt: staging)
        invalidateConversation(selection)
        onChatMessagesSaved?(selection, messages)
    }

    static func nextBranchTitle(from baseName: String, existingTitles: [String]) -> String {
        let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = trimmed.replacingOccurrences(
            of: #"\s+\(\d+\)$"#,
            with: "",
            options: .regularExpression
        )
        let effectiveRoot = root.isEmpty ? trimmed : root
        let existing = Set(existingTitles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        var number = 2
        while existing.contains("\(effectiveRoot) (\(number))") {
            number += 1
        }
        return "\(effectiveRoot) (\(number))"
    }

    func branchHistory(_ messages: [PalmiChatMessage], through messageID: UUID, in source: WorkspaceSelection,
                       configure: (WorkspaceSelection) throws -> Void = { _ in }) throws -> WorkspaceSelection {
        let prefix = try ConversationHistory.snapshot(messages, through: messageID)
        let project = try readProject(at: projectDirectoryURL(for: source.projectID))
        let oldThread = try readThread(at: threadDirectoryURL(for: source.projectID, threadID: source.threadID))
        let title: String
        if project.surface == .chat {
            let existing = ((try? listProjects(on: .chat)) ?? []).map(\.name)
            title = Self.nextBranchTitle(from: project.name, existingTitles: existing)
        } else {
            let existing = ((try? listThreads(in: project.id)) ?? []).map(\.name)
            title = Self.nextBranchTitle(from: oldThread.name, existingTitles: existing)
        }
        let newProject = project.surface == .chat
            ? try createProject(named: title, surface: .chat, initialThreadName: nil, activate: false) : nil
        var createdThread: WorkspaceThreadRecord?
        var ownedFiles: URL?
        do {
            let thread = try createThread(named: title, in: newProject?.id ?? project.id)
            createdThread = thread
            let target = WorkspaceSelection(projectID: thread.projectID, threadID: thread.id)
            let sourceRoot = try ensureProjectWorkspace(for: source.projectID).resolvingSymlinksInPath()
            let targetRoot = try ensureProjectWorkspace(for: target.projectID)
            let branchFolder = ".files/branches/\(thread.id.uuidString)"
            ownedFiles = try withSelection(target) { try resolvePath(branchFolder) }
            var copies: [String: String] = [:]
            for attachment in prefix.flatMap(\.attachments) where copies[attachment.relativePath] == nil {
                let relative = attachment.relativePath
                let url = sourceRoot.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
                guard !relative.hasPrefix("/"), !relative.split(separator: "/").contains(".."),
                      url.pathComponents.starts(with: sourceRoot.pathComponents),
                      try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else { throw CocoaError(.fileReadNoPermission) }
                let newPath = newProject == nil ? "\(branchFolder)/\(attachment.id)/\(url.lastPathComponent)" : relative
                let destination = try withSelection(target) { try resolvePath(newPath) }
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.copyItem(at: url, to: destination)
                copies[relative] = newPath
            }
            // Chat conversations have separate workspace roots. Preserve files displayed
            // in the copied answers, including generated images and tool output links.
            if newProject != nil {
                let linkedFiles = Set(prefix.flatMap { message -> [String] in
                    let images = PalmiMarkdownImageParser.split(message.content).compactMap { piece -> String? in
                        guard case .image(let image) = piece, URL(string: image.source)?.scheme == nil else { return nil }
                        return image.source.removingPercentEncoding ?? image.source
                    }
                    let targets = message.toolCall?.inlineMetadata?.targets.filter { $0.kind == .workspacePath } ?? []
                    return images + targets.map(\.value) + ConversationHistory.linkedPaths(in: message.content)
                })
                for path in linkedFiles where copies[path] == nil && !path.isEmpty && !path.hasPrefix("/")
                    && !path.split(separator: "/").contains("..") {
                    let file = sourceRoot.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
                    guard file.pathComponents.starts(with: sourceRoot.pathComponents),
                          (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let destination = targetRoot.appendingPathComponent(path)
                    if fileManager.fileExists(atPath: destination.path) { continue }
                    try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fileManager.copyItem(at: file, to: destination)
                }
            }
            let history = prefix.map { message in
                let attachments = message.attachments.map { item in
                    PalmiChatAttachment(id: item.id, name: item.name, relativePath: copies[item.relativePath] ?? item.relativePath,
                                        source: item.source)
                }
                return message.copyingAttachments(attachments)
            }
            var branch = thread
            branch.modelPlanOverride = oldThread.modelPlanOverride
            branch.branchOrigin = WorkspaceBranchOrigin(selection: source, messageID: messageID)
            try writeJSON(branch, to: threadManifestURL(for: target.projectID, threadID: target.threadID))
            try replaceHistory(history, session: ConversationHistory.session(for: history), in: target)
            try configure(target)
            return target
        } catch {
            if let newProject { try? deleteProject(projectID: newProject.id) }
            else if let createdThread {
                try? deleteThread(projectID: createdThread.projectID, threadID: createdThread.id)
                if let ownedFiles { try? fileManager.removeItem(at: ownedFiles) }
            }
            throw error
        }
    }
}
