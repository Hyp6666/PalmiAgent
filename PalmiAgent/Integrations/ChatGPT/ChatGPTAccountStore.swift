import Foundation
import Observation
import Security

nonisolated struct ChatGPTCatalogModel: Identifiable, Sendable {
    let id: String
    let title: String
    let vision: Bool
    let imageOnly: Bool
}
nonisolated struct ChatGPTDeviceChallenge: Equatable, Sendable {
    let code: String
    let expiresAt: Date
}
nonisolated struct ChatGPTConnectionError: LocalizedError {
    let code: String
    let status: Int?
    private let message: String
    @MainActor init(_ code: String, status: Int? = nil) {
        self.code = code; self.status = status
        let text = PalmiL10n.tr("chatgpt.error." + code)
        message = status.map { text + " (HTTP \($0))" } ?? text
    }
    var errorDescription: String? { message }
}
@MainActor @Observable
final class ChatGPTAccountStore {
    static let shared = ChatGPTAccountStore()
    static let clientID = SharedChatGPTAuth.clientID
    static let compatibility = SharedChatGPTAuth.compatibility
    static let base = SharedChatGPTAuth.base
    static let verificationURL = URL(string: "https://auth.openai.com/codex/device")!
    static let imageModelIDs = ["gpt-image-2.5-flare", "gpt-image-2.5-sunburst", "gpt-image-2", "gpt-image-1.5"]
    private(set) var account: ChatGPTAccountReference?
    private(set) var challenge: ChatGPTDeviceChallenge?
    private(set) var signingIn = false
    private(set) var revision = 0
    var errorMessage: String?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private let redirect = ChatGPTNoRedirect()
    @ObservationIgnored private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieStorage = nil; c.urlCache = nil
        c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 600
        return URLSession(configuration: c, delegate: redirect, delegateQueue: nil)
    }()
    var responseSession: URLSession { session }

    private init() {
        reloadAccount()
    }

    // Migrate on demand after first unlock. An interrupted migration can leave both
    // records; the shared record may already contain a rotated token and takes precedence.
    func reloadAccount() {
        do {
            if let old = try readCredentialData() {
                try Self.migrateLegacyCredential(old, to: SharedChatGPTAuth.vault, removeLegacy: deleteLegacyCredential)
            }
            let value = try SharedChatGPTAuth.account()
            if value != account { account = value; revision &+= 1 }
        } catch { errorMessage = PalmiL10n.tr("chatgpt.error.credentials") }
    }

    static func migrateLegacyCredential(_ old: Data, to vault: ShareModelKeychain, removeLegacy: () throws -> Void) throws {
        if let shared = try vault.read() {
            _ = try JSONDecoder().decode(SharedChatGPTAuth.Credentials.self, from: shared.data)
        } else {
            _ = try JSONDecoder().decode(SharedChatGPTAuth.Credentials.self, from: old)
            try vault.write(old)
        }
        try removeLegacy()
    }

    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "PalmiAgent.ChatGPTOAuth",
         kSecAttrAccount as String: "active-account"]
    }
    private func readCredentialData() throws -> Data? {
        var q = keychainQuery
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw ChatGPTConnectionError("credentials") }
        return data
    }
    private func deleteLegacyCredential() throws {
        let status = SecItemDelete(keychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ChatGPTConnectionError("credentials") }
    }
    func cancelSignIn() { epoch = UUID(); signingIn = false; challenge = nil }
    func signOut() throws {
        try deleteLegacyCredential()
        try SharedChatGPTAuth.vault.remove()
        cancelSignIn()
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        account = nil; revision &+= 1
    }
    func signIn() async {
        guard !signingIn else { return }
        epoch = UUID(); let ticket = epoch
        signingIn = true; errorMessage = nil
        defer { if ticket == epoch { signingIn = false; challenge = nil } }
        do {
            let start = try await jsonRequest("https://auth.openai.com/api/accounts/deviceauth/usercode",
                                             body: ["client_id": Self.clientID])
            guard let device = start["device_auth_id"] as? String,
                  let code = start["user_code"] as? String, !device.isEmpty, !code.isEmpty else {
                throw ChatGPTConnectionError("device")
            }
            let rawInterval = (start["interval"] as? NSNumber)?.doubleValue
                ?? Double(start["interval"] as? String ?? "") ?? 5
            let interval = min(60, max(5, rawInterval))
            let expiry = Date.now.addingTimeInterval(900)
            guard ticket == epoch, !Task.isCancelled else { throw CancellationError() }
            challenge = .init(code: code, expiresAt: expiry)
            while Date.now < expiry {
                try await Task.sleep(for: .seconds(interval))
                guard ticket == epoch else { throw CancellationError() }
                var request = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/deviceauth/token")!)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["device_auth_id": device, "user_code": code])
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw ChatGPTConnectionError("device") }
                if [403, 404].contains(http.statusCode) { continue }
                guard http.statusCode == 200, data.count <= 1_048_576,
                      let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let authCode = result["authorization_code"] as? String,
                      let verifier = result["code_verifier"] as? String else {
                    throw ChatGPTConnectionError("device", status: http.statusCode)
                }
                let tokens = try await SharedChatGPTAuth.tokenRequest(["grant_type": "authorization_code", "code": authCode,
                    "code_verifier": verifier, "client_id": Self.clientID,
                    "redirect_uri": "https://auth.openai.com/deviceauth/callback"], session: session)
                let value = try SharedChatGPTAuth.makeCredentials(tokens, previous: nil)
                guard ticket == epoch, !Task.isCancelled else { throw CancellationError() }
                try SharedChatGPTAuth.vault.write(JSONEncoder().encode(value))
                try? deleteLegacyCredential()
                account = value.account; revision &+= 1
                return
            }
            throw ChatGPTConnectionError("expired")
        } catch is CancellationError { }
        catch { if ticket == epoch { errorMessage = error.localizedDescription } }
    }
    func accessToken(accountID: String, forceRefresh: Bool = false) async throws -> String {
        guard account?.accountID == accountID else { throw ChatGPTConnectionError("signIn") }
        return try await SharedChatGPTAuth.accessToken(accountID: accountID, forceRefresh: forceRefresh)
    }
    func authorizedRequest(path: String, accountID: String, body: Data? = nil) async throws -> URLRequest {
        // 只新增 images/edits 这一项；保留 HTTPS、host、账号代次、认证与响应大小校验。
        guard ["responses", "models", "images/generations", "images/edits"].contains(path) else { throw ChatGPTConnectionError("request") }
        let token = try await accessToken(accountID: accountID)
        var url = Self.base.appendingPathComponent(path)
        if path == "models" {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            parts.queryItems = [URLQueryItem(name: "client_version", value: Self.compatibility)]
            url = parts.url!
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.allHTTPHeaderFields = SharedChatGPTAuth.authorizedHeaders(accountID: accountID, access: token)
        return request
    }
    func prepareResponses(_ raw: URLRequest, accountID: String) async throws -> URLRequest {
        guard let data = raw.httpBody,
              var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatGPTConnectionError("request")
        }
        object["stream"] = true; object["store"] = false
        for key in ["max_output_tokens", "max_completion_tokens", "temperature", "top_p", "truncation"] {
            object.removeValue(forKey: key)
        }
        var instructions = (object["instructions"] as? String).map { [$0] } ?? []
        if let input = object["input"] as? [[String: Any]] {
            object["input"] = input.filter { row in
                guard let role = row["role"] as? String, ["system", "developer"].contains(role) else { return true }
                if let text = row["content"] as? String { instructions.append(text) }
                else if let parts = row["content"] as? [[String: Any]] {
                    instructions.append(contentsOf: parts.compactMap { $0["text"] as? String })
                }
                return false
            }
        }
        object["instructions"] = instructions.joined(separator: "\n\n")
        var request = try await authorizedRequest(path: "responses", accountID: accountID,
                                                 body: JSONSerialization.data(withJSONObject: object))
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return request
    }
    func refreshCatalog() async throws -> [ChatGPTCatalogModel] {
        guard let account else { throw ChatGPTConnectionError("signIn") }
        var request = try await authorizedRequest(path: "models", accountID: account.accountID)
        var result = try await session.data(for: request)
        if (result.1 as? HTTPURLResponse)?.statusCode == 401 {
            _ = try await accessToken(accountID: account.accountID, forceRefresh: true)
            request = try await authorizedRequest(path: "models", accountID: account.accountID)
            result = try await session.data(for: request)
        }
        guard self.account?.accountID == account.accountID,
              let http = result.1 as? HTTPURLResponse, http.statusCode == 200,
              result.0.count <= 4 * 1024 * 1024,
              let object = try JSONSerialization.jsonObject(with: result.0) as? [String: Any],
              let rows = object["models"] as? [[String: Any]] else { throw ChatGPTConnectionError("catalog") }
        var seen = Set<String>(), output: [ChatGPTCatalogModel] = []
        for row in rows {
            guard let id = row["slug"] as? String, !id.isEmpty, seen.insert(id).inserted else { continue }
            let modalities = row["input_modalities"] as? [String] ?? []
            output.append(.init(id: id, title: row["display_name"] as? String ?? id,
                vision: modalities.contains("image"), imageOnly: Self.imageModelIDs.contains(id)))
        }
        guard !output.isEmpty else { throw ChatGPTConnectionError("catalog") }
        for id in Self.imageModelIDs where seen.insert(id).inserted {
            output.append(.init(id: id, title: id, vision: false, imageOnly: true))
        }
        return output
    }
    func imageResponse(_ request: URLRequest, accountID: String) async throws -> Data {
        guard account?.accountID == accountID, request.url?.host == "chatgpt.com",
              request.url?.path == "/backend-api/codex/images/generations"
                || request.url?.path == "/backend-api/codex/images/edits" else { throw ChatGPTConnectionError("request") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ChatGPTConnectionError("image", status: (response as? HTTPURLResponse)?.statusCode)
        }
        guard account?.accountID == accountID, data.count <= 64 * 1024 * 1024 else {
            throw ChatGPTConnectionError("responseSize")
        }
        return data
    }
    private func jsonRequest(_ address: String, body: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 1_048_576,
              let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ChatGPTConnectionError("device") }
        return result
    }
}
