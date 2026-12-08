import Foundation

extension ModelLibraryStore {
    /// The share sheet has no thread scope. Use precisely the global main model,
    /// including the model library's credential availability and capability evidence.
    func shareModelRoute(contracts: LLMWireProtocolContractStore) -> Result<ShareModelRoute, ShareModelError> {
        let resolved: ResolvedModel
        switch resolveMainModel(scope: nil) {
        case .success(let value): resolved = value
        case .failure(.credentialMissing), .failure(.credentialTemporarilyUnavailable), .failure(.credentialReadFailed),
             .failure(.libraryUnavailable): return .failure(.credentialsUnavailable)
        case .failure: return .failure(.notConfigured)
        }
        let configuration = resolved.configuration.configuration
        let model = resolved.configuration.model
        let supportsVision = resolved.snapshot.supports(.visionInput) == .supported
        if let id = configuration.chatGPTOAuthAccountID {
            var headers = SharedChatGPTAuth.authorizedHeaders(accountID: id)
            headers["Accept"] = "text/event-stream"
            return .success(.init(model: model.id, endpoints: [
                .init(wire: .responses, url: SharedChatGPTAuth.base.appendingPathComponent("responses"), headers: headers)
            ], supportsVision: supportsVision, chatGPTAccountID: id))
        }
        let endpoints = configuration.endpointResolution
        let profileID = configuration.profileID
        let profile = LLMProviderRuntimeResolver.runtimeProfile(for: configuration, model: model)
        let openAIHeaders = OpenAICompatibleChatAdapter.headers(for: profile, acceptsStreaming: true)
        var result: [ShareModelRoute.Endpoint] = []
        for current in contracts.requestOrder(profileID: profileID, modelID: model.id, endpoints: endpoints) {
            switch current {
            case .responses:
                result.append(.init(wire: .responses, url: configuration.responsesURL, headers: openAIHeaders))
            case .chatCompletions:
                result.append(.init(wire: .chatCompletions, url: configuration.chatCompletionsURL, headers: openAIHeaders))
            case .anthropicMessages:
                let headers = AnthropicMessagesAdapter.headers(apiKey: configuration.apiKey, acceptsStreaming: true,
                    sendsBearer: configuration.messagesSendsBearer, extraHeaders: configuration.extraHeaders)
                result.append(.init(wire: .anthropicMessages, url: configuration.messagesURL, headers: headers))
            }
        }
        return .success(.init(model: model.id, endpoints: result, supportsVision: supportsVision, chatGPTAccountID: nil))
    }
}
