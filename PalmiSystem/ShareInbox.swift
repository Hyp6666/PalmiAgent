import Foundation
import notify
import Dispatch

nonisolated struct SharedWorkspace: Codable, Identifiable, Hashable {
    let id: UUID
    let name: String
}

nonisolated struct SharedSource: Codable, Identifiable {
    enum Kind: String, Codable { case image, file, text, link }
    let id: UUID
    let kind: Kind
    var title: String
    let type: String
    var text: String = ""
    var hasFile: Bool = false
}

nonisolated struct SharedTurn: Codable, Identifiable {
    let id: UUID
    let question: String
    var answer: String
}

nonisolated struct SharedRequest: Codable {
    enum Action: String, Codable { case conversation, save, ask, composer }
    var id = UUID()
    var created = Date()
    var action: Action = .conversation
    var project: UUID?
    var sources: [SharedSource] = []
    var turns: [SharedTurn] = []
    var draft = ""
}

/// Only a completed manifest makes a transfer visible. Provider files are copied while
/// their temporary URLs are valid, then published with the manifest in one rename.
nonisolated enum ShareInbox {
    static let group = "group.com.hongyupeng.PalmiAgent"
    private static let notification = group + ".inbox.ready"

    static func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
            var token: Int32 = 0
            guard notify_register_dispatch(notification, &token, .main, { _ in stream.yield(()) }) == NOTIFY_STATUS_OK else {
                stream.finish()
                return
            }
            let registeredToken = token
            stream.onTermination = { _ in notify_cancel(registeredToken) }
        }
    }
    static var preferences: UserDefaults? { UserDefaults(suiteName: group) }
    static var workspaces: [SharedWorkspace] {
        guard let data = preferences?.data(forKey: "share-workspaces") else { return [] }
        return (try? JSONDecoder().decode([SharedWorkspace].self, from: data)) ?? []
    }
    static var language: String { preferences?.string(forKey: "share-language") ?? Bundle.main.preferredLocalizations.first ?? "en" }
    static func label(_ key: String) -> String {
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey: key, value: nil, table: "PalmiShare")
    }
    static func directory() throws -> URL {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let url = group.appendingPathComponent("ShareInbox", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func staging(_ id: UUID) throws -> URL {
        let url = try directory().appendingPathComponent("." + id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func publish(_ request: SharedRequest, from folder: URL) throws {
        try JSONEncoder().encode(request).write(to: folder.appendingPathComponent("request.json"), options: .atomic)
        let ready = folder.deletingLastPathComponent().appendingPathComponent(request.id.uuidString)
        try FileManager.default.moveItem(at: folder, to: ready)
        notify_post(notification)
    }
    static func enqueue(_ request: SharedRequest) throws {
        let folder = try staging(request.id)
        do { try publish(request, from: folder) }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
}
