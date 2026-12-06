import CryptoKit
import Foundation

enum FocusMode: String, Codable, CaseIterable {
  case apps = "仅应用"
  case sites = "仅网站"
  case both = "应用＋网站"
}
enum Attention { case study, violation, research, neutral, unknown }
enum Outcome: String, Codable {
  case perfect = "完美专注"
  case success = "成功完成"
  case failed = "超时失败"
  case early = "提前结束"
  var evaluation: String {
    switch self {
    case .perfect: return "这段时间一直守住了注意力，休息一下吧。"
    case .success: return "走神之后，你又回到了任务。今天的目标完成了。"
    case .failed: return "这次分心到了上限。下次可以先从一个小目标开始。"
    case .early: return "这段已完成的专注时间，已经记下了。"
    }
  }
}
struct SiteRule: Codable, Hashable {
  var rangeLabel: String { fingerprint == nil ? "整个网站" : "指定页面" }
  let host: String
  var page: String?
  private let fingerprint: String?
  enum CodingKeys: String, CodingKey { case host, fingerprint }
  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host == rhs.host && lhs.fingerprint == rhs.fingerprint
  }
  func hash(into hasher: inout Hasher) {
    hasher.combine(host)
    hasher.combine(fingerprint)
  }
  init?(_ input: String, exact: Bool) {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var url = URLComponents(string: value.contains("://") ? value : "https://" + value),
      ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
      let domain = url.host?.lowercased(),
      !domain.isEmpty, !domain.contains(" "), url.user == nil, url.password == nil
    else { return nil }
    host = domain
    url.host = domain
    url.scheme = url.scheme?.lowercased()
    if url.port == (url.scheme == "https" ? 443 : 80) { url.port = nil }
    if url.path.isEmpty { url.path = "/" }
    if url.fragment?.hasPrefix("/") != true && url.fragment?.hasPrefix("!") != true {
      url.fragment = nil
    }
    let params = (url.percentEncodedQuery ?? "").components(separatedBy: "&").filter {
      let key = $0.components(separatedBy: "=")[0].lowercased()
      return !$0.isEmpty && !key.hasPrefix("utm_") && !["fbclid", "gclid"].contains(key)
    }
    url.percentEncodedQuery = params.isEmpty ? nil : params.joined(separator: "&")
    page = exact ? url.string : nil
    fingerprint = page.map {
      SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined()
    }
  }
  func allows(_ candidate: SiteRule) -> Bool {
    if let fingerprint { return fingerprint == candidate.fingerprint }
    return host == candidate.host || candidate.host.hasSuffix("." + host)
  }
}
struct FocusRun: Codable, Identifiable {
  static let minutes = 1...480
  /// Silent observation buffer duration (seconds) before entering formal violation.
  static let violationGraceSeconds: Double = 5.0
  var id = UUID(), start = Date(), end: Date?, result: Outcome?
  var name: String, duration: Double, limit: Double, mode: FocusMode, apps: Set<String>,
    sites: Set<SiteRule>, researchAllowed: Bool, autoReturn: Bool
  /// When enabled, non-whitelisted Chrome tabs are semantically judged by AI using task name + page title.
  var aiSemanticJudge: Bool = false
  var effective = 0.0, debt = 0.0, violations = 0.0, peak = 0.0, research = 0.0, grant = 0.0,
    episodes = 0, additions = 0
  var addedRules: [SiteRule]?
  var elapsed: Double?
  var wasViolating = false
  /// Accumulated continuous non-whitelist observation time (0...violationGraceSeconds).
  var violationGraceElapsed: Double = 0.0
  /// True once continuous non-whitelist stay has reached violationGraceSeconds and entered formal violation.
  var confirmedViolating: Bool = false
  /// True if supervision encountered unverified permission/unknown state during an active supervised run.
  /// Never alters running supervision behavior; only prevents granting unverified Perfect reward on completion.
  var hadUnverifiedSupervision: Bool = false
  var isObservingViolation: Bool { !confirmedViolating && violationGraceElapsed > 0 }
  var quota: Double { max(0, duration / 12 - research) }
  var supervisesApps: Bool { mode != .sites && !apps.isEmpty }
  var supervisesSites: Bool { mode != .apps && (!sites.isEmpty || aiSemanticJudge) }
  var isUnmonitored: Bool { !supervisesApps && !supervisesSites }
  var effectiveSupervisionLabel: String {
    if isUnmonitored { return "纯专注计时（无白名单）" }
    let aiSuffix = aiSemanticJudge && mode != .apps ? " · AI 语义" : ""
    if supervisesApps && supervisesSites { return FocusMode.both.rawValue + aiSuffix }
    return (supervisesApps ? FocusMode.apps.rawValue : FocusMode.sites.rawValue) + aiSuffix
  }
  var stage: Int {
    if debt == 0 { return 0 }
    if limit - debt <= 10 { return 6 }
    if limit - debt <= 30 { return 5 }
    return 1 + min(3, Int(debt * 4 / limit))
  }

  enum CodingKeys: String, CodingKey {
    case id, start, end, result, name, duration, limit, mode, apps, sites, researchAllowed,
      autoReturn, aiSemanticJudge, effective, debt, violations, peak, research, grant, episodes,
      additions, addedRules, elapsed, wasViolating, violationGraceElapsed, confirmedViolating,
      hadUnverifiedSupervision
  }

  init(
    name: String, duration: Double, limit: Double, mode: FocusMode, apps: Set<String>,
    sites: Set<SiteRule>, researchAllowed: Bool, autoReturn: Bool, aiSemanticJudge: Bool = false
  ) {
    self.name = name
    self.duration = duration
    self.limit = limit
    self.mode = mode
    self.apps = apps
    self.sites = sites
    self.researchAllowed = researchAllowed
    self.autoReturn = autoReturn
    self.aiSemanticJudge = aiSemanticJudge
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
    start = try c.decodeIfPresent(Date.self, forKey: .start) ?? Date()
    end = try c.decodeIfPresent(Date.self, forKey: .end)
    result = try c.decodeIfPresent(Outcome.self, forKey: .result)
    name = try c.decode(String.self, forKey: .name)
    duration = try c.decode(Double.self, forKey: .duration)
    limit = try c.decode(Double.self, forKey: .limit)
    mode = try c.decode(FocusMode.self, forKey: .mode)
    apps = try c.decode(Set<String>.self, forKey: .apps)
    sites = try c.decode(Set<SiteRule>.self, forKey: .sites)
    researchAllowed = try c.decode(Bool.self, forKey: .researchAllowed)
    autoReturn = try c.decode(Bool.self, forKey: .autoReturn)
    aiSemanticJudge = try c.decodeIfPresent(Bool.self, forKey: .aiSemanticJudge) ?? false
    effective = try c.decodeIfPresent(Double.self, forKey: .effective) ?? 0.0
    debt = try c.decodeIfPresent(Double.self, forKey: .debt) ?? 0.0
    violations = try c.decodeIfPresent(Double.self, forKey: .violations) ?? 0.0
    peak = try c.decodeIfPresent(Double.self, forKey: .peak) ?? 0.0
    research = try c.decodeIfPresent(Double.self, forKey: .research) ?? 0.0
    grant = try c.decodeIfPresent(Double.self, forKey: .grant) ?? 0.0
    episodes = try c.decodeIfPresent(Int.self, forKey: .episodes) ?? 0
    additions = try c.decodeIfPresent(Int.self, forKey: .additions) ?? 0
    addedRules = try c.decodeIfPresent([SiteRule].self, forKey: .addedRules)
    elapsed = try c.decodeIfPresent(Double.self, forKey: .elapsed)
    wasViolating = try c.decodeIfPresent(Bool.self, forKey: .wasViolating) ?? false
    violationGraceElapsed = try c.decodeIfPresent(Double.self, forKey: .violationGraceElapsed) ?? 0.0
    confirmedViolating = try c.decodeIfPresent(Bool.self, forKey: .confirmedViolating) ?? false
    hadUnverifiedSupervision = try c.decodeIfPresent(Bool.self, forKey: .hadUnverifiedSupervision) ?? false
  }

  mutating func tick(_ state: Attention, _ seconds: Double) {
    guard result == nil, seconds > 0 else { return }
    var dt = seconds

    if state == .research {
      let use = min(dt, grant, quota, duration - effective)
      grant -= use
      research += use
      effective += use
      dt -= use
      if use > 0 {
        wasViolating = false
        violationGraceElapsed = 0
      }
      // If temporary research quota/grant ran out mid-tick, immediately resume formal violation (no new 5s buffer).
      if dt > 0 && effective < duration {
        confirmedViolating = true
        violationGraceElapsed = Self.violationGraceSeconds
      }
    } else {
      grant = 0
    }

    if state == .study {
      // Returning to a whitelisted environment ends any continuous observation / violation streak.
      violationGraceElapsed = 0
      confirmedViolating = false
      wasViolating = false
      let use = min(dt, duration - effective)
      effective += use
      debt = max(0, debt - use)
    } else if state == .violation {
      if !confirmedViolating {
        // Silent 5-second observation buffer:
        // - Main focus countdown continues normally (`effective` advances)
        // - Existing `debt` is frozen (never wrongly recovered during observation!)
        // - No debt, violations, episodes, or perfect-rating penalty accrued
        // - Non-retroactive: the 5s buffer is never deducted once formal violation begins
        let remainGrace = max(0.0, Self.violationGraceSeconds - violationGraceElapsed)
        let graceUse = min(dt, remainGrace)
        violationGraceElapsed += graceUse
        dt -= graceUse
        effective += min(graceUse, max(0.0, duration - effective))
        if violationGraceElapsed + 1e-9 >= Self.violationGraceSeconds {
          violationGraceElapsed = Self.violationGraceSeconds
          confirmedViolating = true
        }
      }
      if confirmedViolating && dt > 0 && effective < duration {
        let use = min(dt, limit - debt)
        if !wasViolating { episodes += 1 }
        debt += use
        violations += use
        peak = max(peak, debt)
        wasViolating = true
      }
    } else if state == .research {
      if confirmedViolating && dt > 0 && effective < duration {
        let use = min(dt, limit - debt)
        if !wasViolating { episodes += 1 }
        debt += use
        violations += use
        peak = max(peak, debt)
        wasViolating = true
      }
    } else {
      // .neutral / .unknown: pause timers, but do NOT clear continuous observation or confirmedViolating
      // (only genuinely returning to a whitelisted .study environment ends a non-whitelist streak).
      wasViolating = false
    }

    if debt >= limit {
      result = .failed
    } else if effective >= duration {
      let canBePerfect = !isUnmonitored && !hadUnverifiedSupervision && violations <= 0
      result = canBePerfect ? .perfect : .success
    }
  }
}
