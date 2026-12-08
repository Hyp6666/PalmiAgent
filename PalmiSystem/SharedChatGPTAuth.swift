import Darwin
import Foundation

nonisolated struct ChatGPTAccountReference: Codable, Hashable, Sendable {
    let accountID: String
    let email: String
}
nonisolated final class ChatGPTNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated enum SharedChatGPTAuth {
    static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    static let compatibility = "0.157.1"
    static let base = URL(string: "https://chatgpt.com/backend-api/codex")!
    struct Credentials: Codable, Sendable {
        let account: ChatGPTAccountReference
        let access: String
        let refresh: String
        let expiresAt: Date
    }
    static let vault = ShareModelKeychain(service: "PalmiAgent.Share.ChatGPTOAuth", account: "active-account")

    static func account() throws -> ChatGPTAccountReference? {
        try vault.read().map { try JSONDecoder().decode(Credentials.self, from: $0.data).account }
    }

    static func authorizedHeaders(accountID: String, access: String? = nil) -> [String: String] {
        var headers = ["ChatGPT-Account-Id": accountID, "originator": "PalmiAgent", "version": compatibility,
                       "Content-Type": "application/json"]
        if let access { headers["Authorization"] = "Bearer " + access }
        return headers
    }

    private static func load(accountID: String, vault: ShareModelKeychain) throws -> (Credentials, Data) {
        guard let item = try vault.read() else { throw ShareModelError.credentialsUnavailable }
        let value = try JSONDecoder().decode(Credentials.self, from: item.data)
        guard value.account.accountID == accountID else { throw ShareModelError.credentialsUnavailable }
        return (value, item.version)
    }

    static func accessToken(accountID: String, forceRefresh: Bool) async throws -> String {
        try await accessToken(accountID: accountID, forceRefresh: forceRefresh, vault: vault, lockDirectory: {
            guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ShareInbox.group)
            else { throw ShareModelError.credentialsUnavailable }
            return directory
        }, refresh: refreshCredential)
    }

    static func accessToken(accountID: String, forceRefresh: Bool, vault: ShareModelKeychain,
                            lockDirectory: () throws -> URL,
                            refresh: (Credentials) async throws -> Credentials) async throws -> String {
        let (initial, firstVersion) = try load(accountID: accountID, vault: vault)
        if !forceRefresh, initial.expiresAt.timeIntervalSinceNow > 90 { return initial.access }
        let directory = try lockDirectory()
        // flock releases on process exit. Poll asynchronously so a suspended peer never
        // blocks either UI thread; a later request can retry a timeout.
        let fd = open(directory.appendingPathComponent("share-oauth-refresh.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ShareModelError.credentialsUnavailable }
        defer { close(fd) }
        let deadline = ContinuousClock.now + .seconds(35)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard (errno == EWOULDBLOCK || errno == EINTR), ContinuousClock.now < deadline else {
                throw ShareModelError.credentialsUnavailable
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let (old, version) = try load(accountID: accountID, vault: vault)
        if (!forceRefresh || version != firstVersion), old.expiresAt.timeIntervalSinceNow > 90 { return old.access }
        let updated = try await refresh(old)
        guard updated.account.accountID == accountID, updated.expiresAt > .now else {
            throw ShareModelError.credentialsUnavailable
        }
        // Save a rotated refresh token even if the original inference was just cancelled.
        // Sign-out and account replacement invalidate this compare-and-swap.
        try vault.write(JSONEncoder().encode(updated), replacing: version)
        return updated.access
    }

    private static func refreshCredential(_ old: Credentials) async throws -> Credentials {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: ChatGPTNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let payload = try await tokenRequest(["grant_type": "refresh_token", "refresh_token": old.refresh,
                                               "client_id": clientID], session: session)
        return try makeCredentials(payload, previous: old)
    }

    static func tokenRequest(_ fields: [String: String], session: URLSession) async throws -> [String: Any] {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let body = fields.keys.sorted().map { key in
            key.addingPercentEncoding(withAllowedCharacters: allowed)! + "="
                + fields[key]!.addingPercentEncoding(withAllowedCharacters: allowed)!
        }.joined(separator: "&")
        var request = URLRequest(url: URL(string: "https://auth.openai.com/oauth/token")!)
        request.httpMethod = "POST"; request.httpBody = Data(body.utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 1_048_576,
              let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShareModelError.credentialsUnavailable
        }
        return result
    }
    private static func claims(_ token: String) -> [String: Any] {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var text = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text), data.count <= 65_536,
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return value
    }
    static func makeCredentials(_ value: [String: Any], previous: Credentials?) throws -> Credentials {
        guard let access = value["access_token"] as? String, !access.isEmpty,
              let refresh = value["refresh_token"] as? String ?? previous?.refresh, !refresh.isEmpty else {
            throw ShareModelError.credentialsUnavailable
        }
        let id = claims(value["id_token"] as? String ?? ""), token = claims(access)
        let auth = id["https://api.openai.com/auth"] as? [String: Any]
            ?? token["https://api.openai.com/auth"] as? [String: Any] ?? [:]
        guard let accountID = auth["chatgpt_account_id"] as? String ?? previous?.account.accountID,
              !accountID.isEmpty else { throw ShareModelError.credentialsUnavailable }
        let profile = token["https://api.openai.com/profile"] as? [String: Any] ?? [:]
        let email = id["email"] as? String ?? profile["email"] as? String ?? previous?.account.email ?? ""
        let seconds = (value["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        let date = (token["exp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            ?? Date.now.addingTimeInterval(seconds)
        return Credentials(account: .init(accountID: accountID, email: email), access: access,
                           refresh: refresh, expiresAt: date)
    }
}
