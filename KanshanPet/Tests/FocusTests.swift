import Foundation

@main struct FocusTests {
  static func main() throws {
    func run() -> FocusRun {
      FocusRun(
        name: "测验", duration: 3600, limit: 180, mode: .both, apps: ["com.apple.TextEdit"], sites: [],
        researchAllowed: true, autoReturn: false)
    }
    let site = SiteRule("Example.com", exact: false)!
    func page(_ s: String) -> SiteRule { SiteRule(s, exact: true)! }
    precondition(site.allows(page("https://sub.example.com/a")))
    precondition(!site.allows(page("https://example.com.evil.test")))
    precondition(
      page("https://example.com/a?v=1&utm_source=test#toc") == page("https://example.com/a?v=1"))
    precondition(page("example.com/a?v=2") != page("example.com/a?v=1"))
    precondition(SiteRule("file:///tmp/a", exact: true) == nil)
    let exact = page("https://example.com:443/doc?id=sensitive-value")
    let encoded = try JSONEncoder().encode(exact)
    precondition(!String(decoding: encoded, as: UTF8.self).contains("sensitive-value"))
    let restoredRule = try JSONDecoder().decode(SiteRule.self, from: encoded)
    precondition(restoredRule.allows(page("https://EXAMPLE.com/doc?id=sensitive-value#paragraph")))
    precondition(!restoredRule.allows(page("https://example.com/doc?id=other")))
    precondition(page("https://example.com/#/lesson/1") != page("https://example.com/#/lesson/2"))
    precondition(SiteRule("chrome://newtab", exact: true) == nil)
    precondition(SiteRule("https://example.com@fixture.invalid/a", exact: true) == nil)
    print("PASS 网址结构、伪装域名、页面身份、锚点路由及白名单隐私序列化")

    // --- 5-Second Silent Observation Buffer Comprehensive Tests ---
    // 1. Leave non-whitelist 1s -> return: zero debt/violations, main countdown uninterrupted, perfect preserved
    var s1 = run()
    s1.tick(.study, 10)
    s1.tick(.violation, 1.0)
    precondition(!s1.confirmedViolating && s1.isObservingViolation && s1.debt == 0 && s1.violations == 0 && s1.episodes == 0 && abs(s1.effective - 11.0) < 1e-6)
    s1.tick(.study, 5)
    precondition(!s1.confirmedViolating && !s1.isObservingViolation && s1.violationGraceElapsed == 0 && s1.debt == 0 && s1.violations == 0 && abs(s1.effective - 16.0) < 1e-6)

    // 2. Leave non-whitelist 4s -> return: zero debt/violations, main countdown uninterrupted, perfect preserved
    var s2 = run()
    s2.tick(.violation, 4.0)
    precondition(!s2.confirmedViolating && s2.debt == 0 && s2.violations == 0 && s2.episodes == 0 && abs(s2.effective - 4.0) < 1e-6)
    s2.tick(.study, 3596.0)
    precondition(s2.result == .perfect && s2.violations == 0 && s2.episodes == 0)

    // 3. Continuous 5s non-whitelist -> enters formal violation WITHOUT retroactive deduction
    var s3 = run()
    s3.tick(.violation, 5.0)
    precondition(s3.confirmedViolating && s3.debt == 0 && s3.violations == 0 && s3.episodes == 0 && abs(s3.effective - 5.0) < 1e-6)
    s3.tick(.violation, 3.0)
    precondition(s3.confirmedViolating && abs(s3.debt - 3.0) < 1e-6 && abs(s3.violations - 3.0) < 1e-6 && s3.episodes == 1 && abs(s3.effective - 5.0) < 1e-6)

    // 4 & 5. Multiple non-whitelist pages / apps continuous switching (3s + 2s = 5s -> formal violation; no reset)
    var s4 = run()
    s4.tick(.violation, 3.0) // non-whitelist page A
    precondition(!s4.confirmedViolating && s4.debt == 0)
    s4.tick(.violation, 2.0) // switched to non-whitelist page B / app C
    precondition(s4.confirmedViolating && s4.debt == 0 && s4.violations == 0)
    s4.tick(.violation, 2.0) // continues charging immediately
    precondition(abs(s4.debt - 2.0) < 1e-6 && abs(s4.violations - 2.0) < 1e-6 && s4.episodes == 1)

    // 6. After formal violation, switching to another non-whitelist or neutral pause gets NO new 5s buffer
    s4.tick(.neutral, 2.0)
    s4.tick(.violation, 2.0)
    precondition(s4.confirmedViolating && abs(s4.debt - 4.0) < 1e-6 && abs(s4.violations - 4.0) < 1e-6)

    // 7. Existing unrecovered debt (> 0): leaving briefly (3s inside buffer) MUST NOT recover debt!
    var s7 = run()
    s7.tick(.violation, 5.0 + 20.0) // 20s debt
    precondition(abs(s7.debt - 20.0) < 1e-6)
    s7.tick(.study, 5.0) // recover 5s -> 15s debt remaining
    precondition(abs(s7.debt - 15.0) < 1e-6 && !s7.confirmedViolating)
    s7.tick(.violation, 3.0) // brief 3s departure -> inside 5s observation
    precondition(!s7.confirmedViolating && abs(s7.debt - 15.0) < 1e-6 && abs(s7.violations - 20.0) < 1e-6) // debt NOT reduced, violations NOT increased
    s7.tick(.study, 2.0) // back to study -> resumes 1:1 recovery
    precondition(abs(s7.debt - 13.0) < 1e-6)

    // 8. Ending task early during 5s observation leaves zero phantom violations
    var s8 = run()
    s8.tick(.study, 30.0)
    s8.tick(.violation, 3.5)
    s8.result = .early
    precondition(s8.result == .early && s8.violations == 0 && s8.debt == 0 && s8.episodes == 0)
    print("PASS 5秒静默观察缓冲期（1s/4s返回、满5s不追溯、连续跨页/跨应用累计、正式分心后无新缓冲、已有分心值不误回收、观察期提前结束）")

    // --- Existing V0.2 Core Supervision Rules (with 5s initial buffer) ---
    var levels = run()
    levels.tick(.violation, FocusRun.violationGraceSeconds) // pass 5s silent buffer
    for (seconds, expected) in [(1.0, 1), (44, 2), (45, 3), (45, 4), (15, 5), (20, 6)] {
      levels.tick(.violation, seconds)
      precondition(levels.stage == expected)
    }
    var allowance = run()
    allowance.duration = 60
    allowance.grant = min(120, allowance.quota)
    allowance.tick(.research, 1.25)
    allowance.tick(.neutral, 1)
    precondition(allowance.grant == 0 && allowance.quota == 3.75)
    allowance.grant = allowance.quota
    allowance.tick(.research, 5)
    precondition(allowance.quota == 0 && allowance.research == 5 && allowance.debt == 1.25)
    print("PASS 六级监督、查阅提前结束、按比例总额、耗尽后同一时间步内恢复违规计时")

    var r = run()
    r.tick(.violation, FocusRun.violationGraceSeconds + 45)
    precondition(r.stage == 2)
    r.tick(.study, 20)
    precondition(r.debt == 25 && r.violations == 45 && r.effective == 25 && r.episodes == 1)
    r.tick(.neutral, 8)
    r.tick(.unknown, 3)
    precondition(r.debt == 25 && r.effective == 25)
    r.grant = 120
    r.tick(.research, 121)
    precondition(r.research == 120 && r.quota == 180 && r.debt == 26 && r.effective == 145)
    r.tick(.violation, 124)
    precondition(r.stage == 5)
    r.tick(.violation, 20)
    precondition(r.stage == 6)
    r.tick(.violation, 11)
    precondition(r.result == .failed && r.debt == 180)
    r.tick(.study, 9999)
    precondition(r.effective == 145)
    let recovered = try JSONDecoder().decode(FocusRun.self, from: JSONEncoder().encode(r))
    precondition(recovered.id == r.id && recovered.violations == r.violations)
    var perfect = run()
    perfect.tick(.study, 3601)
    precondition(perfect.result == .perfect)
    var success = run()
    success.tick(.violation, FocusRun.violationGraceSeconds + 0.2)
    success.tick(.study, 3600)
    precondition(success.result == .success)

    // Optional & partial whitelist effective supervision flags + V0.4 perfect eligibility
    var unmonitored = FocusRun(name: "纯计时", duration: 1500, limit: 180, mode: .both, apps: [], sites: [], researchAllowed: true, autoReturn: false)
    precondition(unmonitored.isUnmonitored && !unmonitored.supervisesApps && !unmonitored.supervisesSites)
    unmonitored.tick(.study, 1500)
    precondition(unmonitored.result == .success) // Unmonitored completion is normal success, never perfect

    var unverified = FocusRun(name: "权限未验证", duration: 1500, limit: 180, mode: .apps, apps: ["com.apple.TextEdit"], sites: [], researchAllowed: true, autoReturn: false)
    unverified.hadUnverifiedSupervision = true
    unverified.tick(.study, 1500)
    precondition(unverified.result == .success) // Unverified supervision cannot earn perfect rating

    let partialApps = FocusRun(name: "仅应用", duration: 1500, limit: 180, mode: .both, apps: ["com.apple.TextEdit"], sites: [], researchAllowed: true, autoReturn: false)
    precondition(!partialApps.isUnmonitored && partialApps.supervisesApps && !partialApps.supervisesSites)
    let partialSites = FocusRun(name: "仅网站", duration: 1500, limit: 180, mode: .both, apps: [], sites: [site], researchAllowed: true, autoReturn: false)
    precondition(!partialSites.isUnmonitored && !partialSites.supervisesApps && partialSites.supervisesSites)
    let fullJoint = FocusRun(name: "联合", duration: 1500, limit: 180, mode: .both, apps: ["com.apple.TextEdit"], sites: [site], researchAllowed: true, autoReturn: false)
    precondition(!fullJoint.isUnmonitored && fullJoint.supervisesApps && fullJoint.supervisesSites)
    print("PASS 域名边界、指定页面、追踪参数、拒绝本地文件、1:1 回收、中性和异常暂停、查阅额度、分级阈值、终态不可逆、序列化恢复、成功分类及可选/部分白名单与完美判定")
  }
}
