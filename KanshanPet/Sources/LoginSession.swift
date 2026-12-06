import Foundation
import Security

struct DesktopLoginSession: Codable {
    let token: String
    let userID: String
    let displayName: String
    let expiresAt: Date

    var isUsable: Bool {
        Self.isOpaqueToken(token) && !userID.isEmpty && expiresAt > Date()
    }

    static func isOpaqueToken(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9_-]{43,256}$", options: .regularExpression) != nil
    }
}

enum DesktopLoginError: Error, LocalizedError {
    case configuration, service, rejected, expired, invalidResponse, keychain

    var errorDescription: String? {
        switch self {
        case .configuration: "知乎账号登录功能暂未开放。"
        case .service: "暂时连不上登录服务。请检查网络，再试一次。"
        case .rejected: "知乎授权未完成，请重新发起登录。"
        case .expired: "授权等待已超时，请重新发起登录。"
        case .invalidResponse: "登录服务返回了无效响应。请联系项目负责人。"
        case .keychain: "无法读写 macOS 钥匙串。请确认钥匙串已解锁。"
        }
    }
}

struct DesktopLoginVault {
    let account: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "local.kanshan.pet") + ".zhihu-session",
         kSecAttrAccount as String: account]
    }

    func load() throws -> DesktopLoginSession? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw DesktopLoginError.keychain }
        return try JSONDecoder().decode(DesktopLoginSession.self, from: data)
    }

    func save(_ value: DesktopLoginSession) throws {
        let data = try JSONEncoder().encode(value)
        let update = [kSecValueData as String: data]
        var result = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if result == errSecItemNotFound {
            var entry = query
            entry[kSecValueData as String] = data
            result = SecItemAdd(entry as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw DesktopLoginError.keychain }
    }

    func clear() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw DesktopLoginError.keychain }
    }
}

private final class DesktopLoginRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct DesktopLoginService {
    struct Attempt: Decodable {
        let authorizationURL: URL
        let pollToken: String
    }

    struct CoStudySession: Decodable {
        let accessToken: String
        let refreshToken: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
        }
    }

    struct CoStudyPoll: Decodable {
        let status: Poll.Status
        let session: CoStudySession?
    }

    struct Poll: Decodable {
        enum Status: String, Decodable { case pending, authorized, denied, expired }
        let status: Status
        let session: DesktopLoginSession?
    }

    static var configured: Self? {
        let value = ProcessInfo.processInfo.environment["KANSHAN_LOGIN_SERVICE_URL"]
            ?? Bundle.main.object(forInfoDictionaryKey: "KanshanLoginServiceURL") as? String
        guard let value, let url = URL(string: value), url.scheme == "https", let host = url.host,
              !host.isEmpty, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return nil }
        return Self(base: url)
    }

    let base: URL
    let isCoStudy: Bool

    init(base: URL, isCoStudy: Bool = false) {
        self.base = base
        self.isCoStudy = isCoStudy
    }
    private let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: DesktopLoginRedirects(), delegateQueue: nil)
    }()

    func start() async throws -> Attempt {
        let attempt: Attempt = try await decode("attempts", method: "POST")
        guard attempt.authorizationURL.scheme == "https", attempt.authorizationURL.host == "openapi.zhihu.com",
              attempt.authorizationURL.port == nil, attempt.authorizationURL.path == "/authorize",
              attempt.authorizationURL.user == nil, attempt.authorizationURL.password == nil,
              DesktopLoginSession.isOpaqueToken(attempt.pollToken) else { throw DesktopLoginError.invalidResponse }
        return attempt
    }

    func poll(_ attempt: Attempt) async throws -> Poll {
        try await decode("poll", method: "POST", token: attempt.pollToken)
    }

    func pollCoStudy(_ attempt: Attempt) async throws -> CoStudyPoll {
        try await decode("poll", method: "POST", token: attempt.pollToken)
    }

    func cancel(_ attempt: Attempt) async {
        _ = try? await request("cancel", method: "POST", token: attempt.pollToken)
    }

    func restore(_ credential: DesktopLoginSession) async throws -> DesktopLoginSession {
        try await decode("session", method: "GET", token: credential.token)
    }

    func logout(_ credential: DesktopLoginSession) async throws {
        _ = try await request("session", method: "DELETE", token: credential.token)
    }

    private func decode<T: Decodable>(_ endpoint: String, method: String, token: String? = nil) async throws -> T {
        let data = try await request(endpoint, method: method, token: token)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do { return try decoder.decode(T.self, from: data) }
        catch { throw DesktopLoginError.invalidResponse }
    }

    private func request(_ endpoint: String, method: String, token: String?) async throws -> Data {
        let route = isCoStudy ? base : base.appendingPathComponent("v1/desktop")
        var request = URLRequest(url: route.appendingPathComponent(endpoint))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            guard DesktopLoginSession.isOpaqueToken(token) else { throw DesktopLoginError.invalidResponse }
            if isCoStudy {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["pollToken": token])
            } else {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        let response: (Data, URLResponse)
        do { response = try await transport.data(for: request) }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw DesktopLoginError.service }
        guard let http = response.1 as? HTTPURLResponse else { throw DesktopLoginError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return response.0
        case 401, 403: throw DesktopLoginError.rejected
        case 410: throw DesktopLoginError.expired
        case 429, 500...599: throw DesktopLoginError.service
        default: throw DesktopLoginError.invalidResponse
        }
    }
}
