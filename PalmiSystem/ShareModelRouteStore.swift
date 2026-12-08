import Foundation

nonisolated struct ShareModelRouteStore {
    enum State: String, Codable { case ready, notConfigured, credentialsUnavailable }
    private struct Marker: Codable, Equatable {
        let id: UUID
        let state: State
    }
    private struct Envelope: Codable {
        let id: UUID
        let route: ShareModelRoute
    }
    let vault: ShareModelKeychain
    let markerURL: @Sendable () throws -> URL

    private static let live = ShareModelRouteStore(vault: .init(service: "PalmiAgent.Share.ModelRoute", account: "default")) {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ShareInbox.group)
        else { throw ShareModelError.credentialsUnavailable }
        return group.appendingPathComponent("share-model-generation.json")
    }

    private func readMarker() throws -> Marker? {
        let url = try markerURL()
        do { return try JSONDecoder().decode(Marker.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        catch { throw ShareModelError.credentialsUnavailable }
    }

    /// Only the host publishes. Move the public generation before replacing the
    /// secret so a failed/locked write cannot resurrect a revoked route on unlock.
    @MainActor static func publish(_ result: Result<ShareModelRoute, ShareModelError>) throws {
        try live.replace(with: result)
    }

    @MainActor func replace(with result: Result<ShareModelRoute, ShareModelError>) throws {
        let route: ShareModelRoute?
        let state: State
        switch result {
        case .success(let value): route = value; state = .ready
        case .failure(.notConfigured): route = nil; state = .notConfigured
        case .failure: route = nil; state = .credentialsUnavailable
        }
        if let previous = try? readMarker(), previous.state == state {
            if let route, let item = try? vault.read(),
               let old = try? JSONDecoder().decode(Envelope.self, from: item.data),
               old.id == previous.id, old.route == route { return }
            if route == nil { try vault.remove(); return }
        }
        let marker = Marker(id: UUID(), state: state)
        do {
            try JSONEncoder().encode(marker).write(to: markerURL(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            try vault.remove()
            throw ShareModelError.credentialsUnavailable
        }
        if let route { try vault.write(JSONEncoder().encode(Envelope(id: marker.id, route: route))) }
        else { try vault.remove() }
    }

    static func current(forceRefresh: Bool = false) async throws -> ShareModelRoute {
        try await live.readRoute(forceRefresh: forceRefresh)
    }

    func readRoute(forceRefresh: Bool = false) async throws -> ShareModelRoute {
        guard let marker = try readMarker(), marker.state != .notConfigured else { throw ShareModelError.notConfigured }
        guard marker.state == .ready, let item = try vault.read(),
              let snapshot = try? JSONDecoder().decode(Envelope.self, from: item.data),
              snapshot.id == marker.id else { throw ShareModelError.credentialsUnavailable }
        var route = snapshot.route
        if let id = route.chatGPTAccountID {
            let url = SharedChatGPTAuth.base.appendingPathComponent("responses")
            guard route.endpoints.count == 1, route.endpoints[0].url == url, route.endpoints[0].wire == .responses else {
                throw ShareModelError.credentialsUnavailable
            }
            do {
                let access = try await SharedChatGPTAuth.accessToken(accountID: id, forceRefresh: forceRefresh)
                route.endpoints[0].headers["Authorization"] = "Bearer " + access
            } catch is CancellationError { throw CancellationError() }
            catch { throw ShareModelError.credentialsUnavailable }
        }
        guard try readMarker() == marker else { throw ShareModelError.credentialsUnavailable }
        return route
    }
}
