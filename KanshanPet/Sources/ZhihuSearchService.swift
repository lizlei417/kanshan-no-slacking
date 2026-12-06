import Foundation

enum PagesSearchError: LocalizedError {
    case unconfigured, dailyLimit

    var errorDescription: String? {
        switch self {
        case .unconfigured: "此候选包尚未配置 Pages 搜索地址。"
        case .dailyLimit: "今日团队搜索次数已用完，请明天再试。"
        }
    }
}

actor ZhihuSearchService: SearchService, SearchAnswerStreaming {
    private let endpoint: URL?
    private let transport: URLSession
    private var inFlight = false

    init(pagesEndpoint: String?, transport: URLSession? = nil) {
        let parts = pagesEndpoint.flatMap { URLComponents(string: $0) }
        let endpoint = parts.flatMap { parts -> URL? in
            guard parts.scheme == "https", let host = parts.host, host.hasSuffix(".pages.dev"),
                  parts.path == "/api/search", parts.port == nil, parts.user == nil,
                  parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
            return parts.url
        }
        self.endpoint = endpoint
        self.transport = transport ?? ZhihuSearchCore.session(requestTimeout: 22, resourceTimeout: 24)
    }

    func streamAnswer(to question: String, onDelta: @escaping @MainActor (String) -> Void) async throws -> String {
        try await ZhihuAnswerService(searchEndpoint: endpoint).response(to: question, onDelta: onDelta)
    }

    func response(to question: String, mode: SearchMode) async throws -> SearchReply {
        let (apiID, query) = try ZhihuSearchCore.input(question: question, mode: mode)
        guard !inFlight else { throw ZhihuSearchError.busy }
        guard let endpoint, var address = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw PagesSearchError.unconfigured
        }
        inFlight = true
        defer { inFlight = false }

        address.queryItems = [URLQueryItem(name: "mode", value: apiID), URLQueryItem(name: "q", value: query)]
        address.percentEncodedQuery = address.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = address.url else { throw ZhihuSearchError.invalidQuery }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let data: ZhihuSearchCore.Results = try await ZhihuSearchCore.fetch(request, transport: transport,
            extraErrors: [30011: ZhihuSearchError.noFreeQuota, 30012: PagesSearchError.dailyLimit])
        return try ZhihuSearchCore.reply(from: data, mode: mode)
    }
}
