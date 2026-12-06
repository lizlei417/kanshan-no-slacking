import Foundation

enum ZhihuAnswerError: LocalizedError {
    case unavailable, invalidInput, freeQuota, dailyLimit, throttled, unauthorized, timedOut, badResponse

    var errorDescription: String? {
        switch self {
        case .unavailable: "直答服务尚未启用或暂时不可用。"
        case .invalidInput: "请输入 1 到 1200 字后再试。"
        case .freeQuota: "知乎官方的今日免费直答额度已经用完，明天再来吧。"
        case .dailyLimit: "知乎官方的今日免费直答额度已经用完，明天再来吧。"
        case .throttled: "现在提问的人有点多，稍等一下再试。"
        case .unauthorized: "直答服务的知乎授权暂时不可用。"
        case .timedOut: "直答响应超时，请稍后再试。"
        case .badResponse: "直答连接已中断，请重试。"
        }
    }

    static func responseError(status: Int, code: Int?) -> Self {
        switch (code, status) {
        case (30011, _): .freeQuota
        case (30012, _): .dailyLimit
        case (20001, _), (_, 401), (_, 403): .unauthorized
        case (90004, _), (_, 504): .timedOut
        case (10001, _), (_, 400), (_, 413): .invalidInput
        case (30001, _), (_, 429): .throttled
        case (90001, _), (_, 404), (_, 503): .unavailable
        default: .badResponse
        }
    }
}

struct ZhihuAnswerEvent: Decodable {
    let delta: String?
    let done: Bool?
    let error: Int?

    static func parse(_ line: String) throws -> Self? {
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard json.utf8.count <= 524_288,
              let event = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              [event.delta != nil, event.done == true, event.error != nil].filter({ $0 }).count == 1
        else { throw ZhihuAnswerError.badResponse }
        return event
    }
}

struct ZhihuAnswerService {
    private let endpoint: URL?

    init(searchEndpoint: URL?, configuredEndpoint: String? = Bundle.main.object(forInfoDictionaryKey: "KanshanPagesAnswerURL") as? String) {
        var components: URLComponents?
        if let configuredEndpoint {
            if let candidate = URLComponents(string: configuredEndpoint), candidate.scheme == "https",
               candidate.host?.hasSuffix(".pages.dev") == true, candidate.path == "/api/answer",
               candidate.port == nil, candidate.user == nil, candidate.password == nil,
               candidate.query == nil, candidate.fragment == nil {
                components = candidate
            }
        } else {
            components = searchEndpoint.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            components?.path = "/api/answer"
        }
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["KANSHAN_ANSWER_TEST_URL"],
           let local = URLComponents(string: value), local.scheme == "http",
           local.host == "127.0.0.1", local.port != nil, local.path == "/api/answer",
           local.user == nil, local.password == nil, local.query == nil, local.fragment == nil {
            components = local
        }
        #endif
        endpoint = components?.url
    }

    func response(to question: String, onDelta: @escaping @MainActor (String) -> Void) async throws -> String {
        guard let endpoint else { throw ZhihuAnswerError.unavailable }
        let input = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.unicodeScalars.count <= 1200 else { throw ZhihuAnswerError.invalidInput }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(["question": input])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let transport = ZhihuSearchCore.session(requestTimeout: 90, resourceTimeout: 95)
        defer { transport.invalidateAndCancel() }
        do {
            let (bytes, response) = try await transport.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw ZhihuAnswerError.badResponse }
            if http.statusCode != 200 {
                var body = Data()
                for try await byte in bytes {
                    if body.count == 8_192 { break }
                    body.append(byte)
                }
                let code = (try? JSONSerialization.jsonObject(with: body) as? [String: Int])?["Code"]
                throw ZhihuAnswerError.responseError(status: http.statusCode, code: code)
            }
            guard http.mimeType == "text/event-stream" else { throw ZhihuAnswerError.badResponse }

            var answer = ""
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let event = try ZhihuAnswerEvent.parse(line) else { continue }
                if let error = event.error {
                    throw ZhihuAnswerError.responseError(status: 200, code: error)
                }
                if let delta = event.delta {
                    answer += delta
                    guard answer.utf8.count <= 400_000 else { throw ZhihuAnswerError.badResponse }
                    await onDelta(delta)
                }
                if event.done == true {
                    guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ZhihuAnswerError.badResponse
                    }
                    return answer
                }
            }
            throw ZhihuAnswerError.badResponse
        } catch let error as URLError where error.code == .timedOut {
            throw ZhihuAnswerError.timedOut
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }
}
