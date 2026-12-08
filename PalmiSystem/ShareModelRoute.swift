import Foundation

/// The main app resolves the active model and its endpoint contract. This snapshot
/// contains authorization headers and must only be persisted in the shared Keychain.
nonisolated struct ShareModelRoute: Codable, Equatable, Sendable {
    enum Wire: String, Codable, Sendable {
        case responses, chatCompletions, anthropicMessages
    }

    struct Endpoint: Codable, Equatable, Sendable {
        var wire: Wire
        var url: URL
        var headers: [String: String]
    }

    var model: String
    var endpoints: [Endpoint]
    var supportsVision: Bool
    var chatGPTAccountID: String?
}

nonisolated enum ShareModelError: LocalizedError, Equatable {
    case notConfigured, credentialsUnavailable, invalidResponse, outputTooLarge
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .notConfigured: ShareInbox.label("share.model.configure")
        case .credentialsUnavailable, .httpStatus(401), .httpStatus(403): ShareInbox.label("share.model.credentials")
        case .httpStatus(let code): String(format: ShareInbox.label("share.model.http"), code)
        case .invalidResponse: ShareInbox.label("share.model.response")
        case .outputTooLarge: ShareInbox.label("share.model.longAnswer")
        }
    }
}
