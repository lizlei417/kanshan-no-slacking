import Foundation

enum SemanticFocusVerdict: String, Codable, Equatable {
  case study
  case slack
}

struct SemanticFocusDecision: Equatable {
  let url: String
  let host: String
  let title: String
  let verdict: SemanticFocusVerdict
  let reason: String
  let bubble: String
}

enum SemanticFocusLookup {
  case resolved(SemanticFocusDecision)
  case pending
  case fallback
}

/// Calls the Cloudflare Pages `/api/focus-judge` endpoint (Workers AI) to classify whether
/// a non-whitelisted Chrome tab's title is relevant to the current focus task.
/// - Sends only `(task, host, title)` — never full URL query parameters or sensitive paths.
/// - Caches verdicts per `(task, host, normalizedTitle)` for the active run to avoid repeat calls.
/// - Fails open to standard whitelist rules on timeout, offline state, or invalid responses.
final class FocusSemanticJudge {
  private struct CacheKey: Hashable {
    let task: String
    let host: String
    let title: String
  }

  private struct RequestBody: Encodable {
    let task: String
    let host: String
    let title: String
  }

  private struct ResponseBody: Decodable {
    let Code: Int?
    let verdict: String?
    let reason: String?
    let bubble: String?
  }

  private let endpoint: URL?
  private var cache: [CacheKey: SemanticFocusDecision] = [:]
  private var failures: [CacheKey: TimeInterval] = [:]
  private var inFlight: [CacheKey: Task<Void, Never>] = [:]
  private var generation = UUID()

  init(
    configuredSearchURL: String? = Bundle.main.object(forInfoDictionaryKey: "KanshanPagesSearchURL") as? String
  ) {
    var derived: URL?
    if let raw = configuredSearchURL,
       var comps = URLComponents(string: raw),
       comps.scheme == "https",
       comps.host?.hasSuffix(".pages.dev") == true,
       comps.path == "/api/search", comps.port == nil,
       comps.user == nil, comps.password == nil,
       comps.query == nil, comps.fragment == nil
    {
      comps.path = "/api/focus-judge"
      comps.query = nil
      comps.fragment = nil
      derived = comps.url
    }
    endpoint = derived
  }

  func reset() {
    generation = UUID()
    inFlight.values.forEach { $0.cancel() }
    inFlight.removeAll()
    cache.removeAll()
    failures.removeAll()
  }

  func lookupOrRequest(
    task: String,
    url: String,
    host: String,
    title: String,
    onResolved: @escaping @MainActor (SemanticFocusDecision?) -> Void
  ) -> SemanticFocusLookup {
    guard let endpoint else { return .fallback }
    let cleanTask = Self.normalize(task, maxLen: 120)
    let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let cleanTitle = Self.normalize(title, maxLen: 220)
    guard !cleanTask.isEmpty, !cleanHost.isEmpty, !cleanTitle.isEmpty else {
      return .fallback
    }

    let key = CacheKey(task: cleanTask, host: cleanHost, title: cleanTitle)
    if let cached = cache[key] {
      return .resolved(
        SemanticFocusDecision(
          url: url,
          host: cached.host,
          title: cached.title,
          verdict: cached.verdict,
          reason: cached.reason,
          bubble: cached.bubble
        )
      )
    }

    let now = ProcessInfo.processInfo.systemUptime
    if let failedAt = failures[key], now - failedAt < 20 {
      return .fallback
    }

    if inFlight[key] != nil {
      return .pending
    }

    let runToken = generation
    let targetEndpoint = endpoint
    inFlight[key] = Task { @MainActor [weak self] in
      let decision = await Self.fetchVerdict(
        endpoint: targetEndpoint,
        task: cleanTask,
        url: url,
        host: cleanHost,
        title: cleanTitle
      )
      guard let self, self.generation == runToken else { return }
      self.inFlight.removeValue(forKey: key)
      if let decision {
        self.cache[key] = decision
        self.failures.removeValue(forKey: key)
      } else {
        self.failures[key] = ProcessInfo.processInfo.systemUptime
      }
      onResolved(decision)
    }
    return .pending
  }

  private static func normalize(_ text: String, maxLen: Int) -> String {
    let collapsed = text
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if collapsed.count <= maxLen { return collapsed }
    return String(collapsed.prefix(maxLen))
  }

  private static func fetchVerdict(
    endpoint: URL,
    task: String,
    url: String,
    host: String,
    title: String
  ) async -> SemanticFocusDecision? {
    var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
    request.httpMethod = "POST"
    request.timeoutInterval = 6.0
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    guard let body = try? JSONEncoder().encode(RequestBody(task: task, host: host, title: title)) else {
      return nil
    }
    request.httpBody = body

    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 6.0
    config.timeoutIntervalForResource = 6.5
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    do {
      let (data, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
      let decoded = try JSONDecoder().decode(ResponseBody.self, from: data)
      guard decoded.Code == 0,
            let verdictRaw = decoded.verdict,
            let verdict = SemanticFocusVerdict(rawValue: verdictRaw)
      else { return nil }
      let reason = (decoded.reason?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
        $0.isEmpty ? nil : $0
      } ?? (verdict == .study ? "与当前任务相关" : "疑似与任务无关")
      let bubble = (decoded.bubble?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
        $0.isEmpty ? nil : $0
      } ?? (verdict == .study ? "认真学习中，AI 放行～" : "这好像和当前任务不太相关，先回来吧～")
      return SemanticFocusDecision(
        url: url,
        host: host,
        title: title,
        verdict: verdict,
        reason: reason,
        bubble: bubble
      )
    } catch {
      return nil
    }
  }
}
