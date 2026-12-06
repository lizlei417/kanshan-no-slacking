import Foundation

private final class ZhihuSearchRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum ZhihuSearchError: LocalizedError {
    case unconfigured, unavailableMode, busy, noFreeQuota, rateLimited
    case unauthorized, invalidQuery, invalidResponse, network, timedOut, unavailable

    var errorDescription: String? {
        switch self {
        case .unconfigured: "尚未配置个人知乎搜索凭证。"
        case .unavailableMode: "AI 直答暂未接入。请选择知乎搜索或全网搜索。"
        case .busy: "已有搜索正在进行，请稍后重试。"
        case .noFreeQuota: "今日免费搜索额度不足，未发起搜索。"
        case .rateLimited: "知乎搜索请求过于频繁，请稍后重试。"
        case .unauthorized: "知乎搜索鉴权失败，请联系服务维护者或检查个人凭证。"
        case .invalidQuery: "知乎平台无法处理该关键词，请修改后重试。"
        case .invalidResponse: "知乎搜索返回了无法读取的数据。"
        case .network: "暂时无法连接知乎搜索，请检查网络。"
        case .timedOut: "知乎搜索请求超时，请稍后重试。"
        case .unavailable: "知乎搜索服务暂时不可用，请稍后重试。"
        }
    }
}

enum ZhihuSearchCore {
    private struct Envelope: Decodable {
        let Code: Int
    }

    private struct Response<Payload: Decodable>: Decodable {
        let Data: Payload
    }

    struct Results: Decodable {
        let Items: [Item]
    }

    struct Item: Decodable {
        let Title: String
        let ContentText: String
        let Url: String
        let AuthorName: String?

        func result(mode: SearchMode) -> SearchResult {
            let parts = URLComponents(string: Url)
            let webURL = parts.flatMap { parts -> URL? in
                guard parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
                      parts.user == nil, parts.password == nil
                else { return nil }
                if mode == .zhihu {
                    let domain = host.lowercased()
                    guard domain == "zhihu.com" || domain.hasSuffix(".zhihu.com") else { return nil }
                }
                return parts.url
            }
            let author = AuthorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let source = mode == .zhihu
                ? "知乎"
                : (webURL?.host ?? "全网搜索")
            return SearchResult(
                title: Title.replacingOccurrences(of: "</?em>", with: "", options: .regularExpression),
                summary: ContentText.replacingOccurrences(of: "</?em>", with: "", options: .regularExpression),
                source: source,
                url: webURL,
                author: author.isEmpty ? nil : author
            )
        }
    }

    static func session(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: ZhihuSearchRedirectPolicy(), delegateQueue: nil)
    }

    static func input(question: String, mode: SearchMode) throws -> (apiID: String, query: String) {
        let apiID: String
        switch mode {
        case .zhihu: apiID = "zhihu_search"
        case .web: apiID = "global_search"
        case .answer: throw ZhihuSearchError.unavailableMode
        }
        let query = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.unicodeScalars.count <= 300,
              !query.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && !$0.properties.isWhitespace })
        else { throw ZhihuSearchError.invalidQuery }
        return (apiID, query)
    }

    static func reply(from data: Results, mode: SearchMode) throws -> SearchReply {
        if data.Items.isEmpty { return .empty }
        let results = data.Items.prefix(5).map { $0.result(mode: mode) }.filter { $0.url != nil }
        guard !results.isEmpty else { throw ZhihuSearchError.invalidResponse }
        return .results(results)
    }

    static func fetch<Payload: Decodable>(
        _ request: URLRequest, transport: URLSession, extraErrors: [Int: Error] = [:]
    ) async throws -> Payload {
        let (body, response): (Data, URLResponse)
        do {
            (body, response) = try await transport.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
            if error.code == .timedOut { throw ZhihuSearchError.timedOut }
            throw ZhihuSearchError.network
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw ZhihuSearchError.invalidResponse }
        let decoder = JSONDecoder()
        let envelope = try? decoder.decode(Envelope.self, from: body)
        if let code = envelope?.Code, let error = extraErrors[code] { throw error }
        switch http.statusCode {
        case 200..<300: break
        case 400: throw ZhihuSearchError.invalidQuery
        case 401, 403: throw ZhihuSearchError.unauthorized
        case 429: throw ZhihuSearchError.rateLimited
        case 504: throw ZhihuSearchError.timedOut
        case 500...599: throw ZhihuSearchError.unavailable
        default: throw ZhihuSearchError.invalidResponse
        }

        guard let envelope else { throw ZhihuSearchError.invalidResponse }
        switch envelope.Code {
        case 0: break
        case 10001: throw ZhihuSearchError.invalidQuery
        case 20001: throw ZhihuSearchError.unauthorized
        case 30001: throw ZhihuSearchError.rateLimited
        case 90001: throw ZhihuSearchError.unavailable
        default: throw ZhihuSearchError.invalidResponse
        }
        guard let payload = try? decoder.decode(Response<Payload>.self, from: body) else {
            throw ZhihuSearchError.invalidResponse
        }
        return payload.Data
    }
}
