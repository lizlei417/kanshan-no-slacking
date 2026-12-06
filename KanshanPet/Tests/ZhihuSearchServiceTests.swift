import Foundation

private final class SearchHTTPFixture: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, body) = try Self.respond!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

@main enum ZhihuSearchServiceTests {
    static func main() async throws {
        let endpoint = "https://example.pages.dev/api/search"
        let session = transport { request in
            let address = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            precondition(address.host == "example.pages.dev" && address.path == "/api/search")
            precondition(address.queryItems == [
                URLQueryItem(name: "mode", value: "global_search"),
                URLQueryItem(name: "q", value: "中文 C++ & Swift"),
            ])
            precondition(address.percentEncodedQuery?.contains("C%2B%2B") == true)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(request.value(forHTTPHeaderField: "X-Request-Timestamp") == nil)
            return (200, itemsWithLink("https://www.example.com/abc"))
        }
        let service = ZhihuSearchService(pagesEndpoint: endpoint, transport: session)
        guard case let .results(results) = try await service.response(to: " 中文 C++ & Swift ", mode: .web),
              results.first?.author == "作者"
        else { preconditionFailure("expected Pages search result") }

        for (status, code, expected): (Int, Int, String) in [
            (200, 30011, "noFreeQuota"), (429, 30012, "dailyLimit"), (429, 30001, "rateLimited"),
            (401, 20001, "unauthorized"), (504, 90004, "timedOut"),
        ] {
            let service = ZhihuSearchService(pagesEndpoint: endpoint, transport: transport { _ in
                (status, "{\"Code\":\(code)}")
            })
            do {
                _ = try await service.response(to: "query", mode: .web)
                preconditionFailure("expected \(expected)")
            } catch { precondition(String(describing: error) == expected) }
        }
        let invalid = ZhihuSearchService(pagesEndpoint: "https://pages.dev.example.com/api/search",
            transport: transport { _ in preconditionFailure("unexpected credential fallback") })
        do {
            _ = try await invalid.response(to: "query", mode: .zhihu)
            preconditionFailure("invalid Pages endpoint")
        } catch let error as PagesSearchError { precondition(error == .unconfigured) }
    }

    private static func transport(_ handler: @escaping (URLRequest) throws -> (Int, String)) -> URLSession {
        SearchHTTPFixture.respond = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SearchHTTPFixture.self]
        return URLSession(configuration: configuration)
    }

    private static func itemsWithLink(_ url: String) -> String {
        #"{"Code":0,"Data":{"Items":[{"Title":"标题","ContentText":"<em>测试</em>摘要","Url":"\#(url)","AuthorName":"作者"}]}}"#
    }
}
