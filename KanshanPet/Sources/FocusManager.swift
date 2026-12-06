import AppKit
import SwiftUI

private struct Ledger: Codable {
  var current: FocusRun?
  var history: [FocusRun] = []
}
final class FocusManager: ObservableObject {
  @Published private(set) var current: FocusRun?
  @Published private(set) var history: [FocusRun] = []
  @Published var message = ""
  @Published var status = "等待监督"
  private var dismissedPage: SiteRule?
  private var promptCooldown = 0.0
  var reminder = "", lastStage = -1
  var foreground = "", url = "", pageTitle = ""
  /// Published supervision state seen by UI, bubbles, floating timer, and pet animation.
  /// During the 5-second silent observation buffer, this stays `.study` while `rawAttention` is `.violation`.
  @Published private(set) var attention = Attention.neutral
  private(set) var rawAttention = Attention.neutral
  @Published private(set) var activeSemanticDecision: SemanticFocusDecision?
  @Published var awaitingRecovery = false
  var updated: (() -> Void)?, settled: ((FocusRun) -> Void)?
  var onSemanticAllowed: ((SemanticFocusDecision) -> Void)?
  private let semanticJudge = FocusSemanticJudge()
  private var semanticApprovedURLs = Set<String>()
  private var announcedSemanticKeys = Set<String>()
  private var activity: NSObjectProtocol?
  private var timer: Timer?, stamp = ProcessInfo.processInfo.systemUptime, lastSave = 0.0
  private var locked = false, systemAsleep = false, displayAsleep = false, inactiveSession = false
  private struct LearningTarget {
    let application: NSRunningApplication
    let bundleID: String
    let tab: ChromeReader.LearningTab?
    let confirmedAt: Date
  }
  private var learningHistory: [LearningTarget] = []
  private var manualReturnID = UUID()
  private var attempted = false
  private var lastAutoReturn = -Double.infinity
  #if DEBUG
    @Published var timeScale = 1.0
    private(set) var trace: [String] = []
  #endif
  private var polling = false
  private var browsers = Set<String>()
  private var sound: NSSound?, lastCue = "", lastSound = 0.0
  weak var behavior: Behavior?
  var soundEnabled: () -> Bool = { false }
  private var key: String {
    #if DEBUG
      if CommandLine.arguments.contains("--v06-collection-verify") { return "focus.v06.verify.ledger" }
      if CommandLine.arguments.contains("--v06-collection-fresh") { return "focus.v06.fresh.ledger" }
      if CommandLine.arguments.contains("--v06-collection-migration") { return "focus.v06.migration.ledger" }
      if CommandLine.arguments.contains("--focus-recovery") { return "focus.recovery.test" }
      if CommandLine.arguments.contains("--focus-acceptance") { return "focus.acceptance.ledger" }
      if CommandLine.arguments.contains("--v04-fresh-verify") { return "focus.v04.fresh.ledger" }
      if CommandLine.arguments.contains("--v04-migration-verify") { return "focus.v04.migration.ledger" }
      if CommandLine.arguments.contains("--v04-economy-verify") { return "focus.v04.verify.ledger" }
      if CommandLine.arguments.contains("--v03-verify") || CommandLine.arguments.contains("--v03-app-flow") || CommandLine.arguments.contains("--v03-modal-verify") || CommandLine.arguments.contains("--v03-grace-verify") { return "focus.v03.verify.ledger" }
    #endif
    return "focus.ledger.v2"
  }
  init() {
    locked =
      (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool
      ?? false
    reloadAccountLedger()
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.poll() }
    for (name, paused) in [
      (NSWorkspace.screensDidSleepNotification, true),
      (NSWorkspace.screensDidWakeNotification, false), (NSWorkspace.willSleepNotification, true),
      (NSWorkspace.didWakeNotification, false),
      (NSWorkspace.sessionDidResignActiveNotification, true),
      (NSWorkspace.sessionDidBecomeActiveNotification, false),
    ] {
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        switch name {
        case NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification:
          self?.displayAsleep = paused
        case NSWorkspace.sessionDidResignActiveNotification,
          NSWorkspace.sessionDidBecomeActiveNotification:
          self?.inactiveSession = paused
        default: self?.systemAsleep = paused
        }
        self?.resetSample()
      }
    }
    for (name, value) in [
      ("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false),
    ] {
      DistributedNotificationCenter.default().addObserver(
        forName: .init(name), object: nil, queue: .main
      ) { [weak self] _ in
        self?.locked = value
        self?.resetSample()
      }
    }
  }
  func suspendAccountLedger() {
    timer?.invalidate()
    timer = nil
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
    sound?.stop()
    awaitingRecovery = current != nil
  }
  static func isValidAccountLedger(_ data: Data) -> Bool {
    (try? JSONDecoder().decode(Ledger.self, from: data)) != nil
  }
  func reloadAccountLedger() {
    suspendAccountLedger()
    let ledger = AccountSaveStorage.defaults.data(forKey: key)
      .flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) }
    current = ledger?.current
    current?.grant = 0
    current?.violationGraceElapsed = 0
    current?.confirmedViolating = false
    history = ledger?.history ?? []
    awaitingRecovery = current != nil
    learningHistory.removeAll()
    semanticJudge.reset()
    semanticApprovedURLs.removeAll()
    announcedSemanticKeys.removeAll()
    activeSemanticDecision = nil
    dismissedPage = nil
    foreground = ""
    url = ""
    pageTitle = ""
    message = ""
    status = "等待监督"
    rawAttention = .neutral
    attention = .neutral
  }
  func resetSample() {
    stamp = ProcessInfo.processInfo.systemUptime
    attention = .neutral
    rawAttention = .neutral
    poll()
  }
  func listen() {
    guard !awaitingRecovery, current != nil, timer == nil else { return }
    browsers = Set(
      NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap
      { Bundle(url: $0)?.bundleIdentifier })
    activity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep, reason: "监督用户正在进行的专注任务")
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
    timer = t
    RunLoop.main.add(t, forMode: .common)
    resetSample()
  }
  func save() {
    if let data = try? JSONEncoder().encode(Ledger(current: current, history: history)) {
      AccountSaveStorage.defaults.set(data, forKey: key)
    }
  }
  func start(_ r: FocusRun) {
    guard current == nil else { return }
    if !r.sites.isEmpty && r.mode != .apps {
      do {
        guard try ChromeReader.read().atIndex(1)?.stringValue != nil else {
          throw ChromeReader.failure("请打开 Chrome 网页。")
        }
      } catch {
        message = error.localizedDescription
        return
      }
    }
    message = ""
    current = r
    learningHistory.removeAll()
    semanticJudge.reset()
    semanticApprovedURLs.removeAll()
    announcedSemanticKeys.removeAll()
    activeSemanticDecision = nil
    pageTitle = ""
    lastAutoReturn = -Double.infinity
    attempted = false
    save()
    listen()
  }
  func poll(allowAutoReturn: Bool = true) {
    guard !awaitingRecovery, !polling, var r = current else { return }
    polling = true
    defer { polling = false }
    let previousURL = url
    let previousApp = foreground
    let app = NSWorkspace.shared.frontmostApplication
    foreground = app?.bundleIdentifier ?? ""
    url = ""
    pageTitle = ""
    var learningTab: ChromeReader.LearningTab?
    var state: Attention = .unknown
    var label = "无法识别前台应用"
    if locked || systemAsleep || displayAsleep || inactiveSession {
      activeSemanticDecision = nil
      state = .neutral
      label = "屏幕暂停"
    } else if r.isUnmonitored {
      activeSemanticDecision = nil
      state = .study
      label = "专注计时中"
    } else if foreground == Bundle.main.bundleIdentifier {
      activeSemanticDecision = nil
      state = .neutral
      label = "桌宠面板 · 暂停"
    } else if foreground == ChromeReader.id && r.supervisesSites {
      do {
        let tab = try ChromeReader.read()
        url = tab.atIndex(1)?.stringValue ?? ""
        pageTitle = tab.atIndex(4)?.stringValue ?? ""
        guard !url.isEmpty else { throw ChromeReader.failure("无法读取活动网址") }
        if let site = SiteRule(url, exact: true), r.sites.contains(where: { $0.allows(site) }) {
          activeSemanticDecision = nil
          state = .study
          learningTab = ChromeReader.LearningTab(tab)
        } else if r.aiSemanticJudge,
                  let site = SiteRule(url, exact: true),
                  !pageTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          let currentURL = url
          let lookup = semanticJudge.lookupOrRequest(
            task: r.name,
            url: currentURL,
            host: site.host,
            title: pageTitle
          ) { [weak self] _ in
            self?.poll(allowAutoReturn: false)
          }
          switch lookup {
          case .resolved(let decision):
            activeSemanticDecision = decision
            if decision.verdict == .study {
              state = .study
              learningTab = ChromeReader.LearningTab(tab)
              semanticApprovedURLs.insert(currentURL)
              let announceKey = "\(site.host)|\(decision.title)"
              if announcedSemanticKeys.insert(announceKey).inserted {
                onSemanticAllowed?(decision)
              }
            } else {
              state = r.grant > 0 ? .research : .violation
            }
          case .pending, .fallback:
            activeSemanticDecision = nil
            state = r.grant > 0 ? .research : .violation
          }
        } else if SiteRule(url, exact: true) != nil && r.grant > 0 {
          activeSemanticDecision = nil
          state = .research
        } else {
          activeSemanticDecision = nil
          state = .violation
        }
      } catch {
        activeSemanticDecision = nil
        label = error.localizedDescription
      }
    } else if !foreground.isEmpty {
      activeSemanticDecision = nil
      if r.supervisesSites && browsers.contains(foreground) {
        label = "此浏览器无法监督，请返回 Chrome"
      } else if !r.supervisesApps {
        state = .neutral
        label = "非浏览器 · 暂停"
      } else {
        state = r.apps.contains(foreground) ? .study : .violation
      }
    }
    let now = ProcessInfo.processInfo.systemUptime
    let dt = now - stamp
    r.elapsed = (r.elapsed ?? 0) + max(0, dt)
    if dt <= 3 {
      // Attribute elapsed time to the last observed underlying foreground state (`rawAttention`).
      let sampled = state == .unknown ? Attention.unknown : rawAttention
      #if DEBUG
        r.tick(sampled, dt * timeScale)
      #else
        r.tick(sampled, dt)
      #endif
    }
    stamp = now
    if state != .research { r.grant = 0 }
    if state == .research && r.grant <= 0 {
      state = .violation
      r.confirmedViolating = true
      r.violationGraceElapsed = FocusRun.violationGraceSeconds
    }
    if state == .study {
      // Immediately clear any continuous non-whitelist observation / violation streak upon returning to study.
      r.violationGraceElapsed = 0
      r.confirmedViolating = false
      r.wasViolating = false
    }
    if state == .unknown && !r.isUnmonitored {
      r.hadUnverifiedSupervision = true
    }
    rawAttention = state

    // Apply 5-second silent observation buffer to the published UI/supervision state:
    // While in non-whitelist environment before reaching 5s (`!r.confirmedViolating`),
    // present normal focus state silently (no bubble, no sound, no alert animation, no pause).
    let observingViolation = (state == .violation && !r.confirmedViolating)
    let effectiveState: Attention = observingViolation ? .study : state
    if effectiveState != .violation { dismissedPage = nil }
    attention = effectiveState

    if effectiveState == .study {
      message = ""
      if state == .study, !r.isUnmonitored, let app, let bundleID = app.bundleIdentifier,
        bundleID != Bundle.main.bundleIdentifier,
        !(bundleID == ChromeReader.id && r.supervisesSites && learningTab == nil)
      {
        learningHistory.removeAll {
          $0.application.processIdentifier == app.processIdentifier && $0.tab?.tab == learningTab?.tab
        }
        learningHistory.insert(
          LearningTarget(application: app, bundleID: bundleID, tab: learningTab, confirmedAt: Date()), at: 0)
        attempted = false
      }
      label = (!observingViolation && r.debt > 0) ? "正在恢复专注" : "专注中"
    }
    if effectiveState == .research { label = "临时查阅" }
    if effectiveState == .violation {
      label = ["发现分心", "发现分心", "温柔提醒", "严肃监督", "闹钟警告", "快回来！", "最后十秒"][r.stage]
    }
    let stage = effectiveState == .violation ? max(1, r.stage) : -1
    if stage != lastStage {
      reminder = stage < 0 ? "" : ReminderCopy.pick(stage)
      lastStage = stage
    }
    #if DEBUG
      if status != label {
        trace.append(Date().formatted(date: .omitted, time: .standard) + " " + label)
        if trace.count > 24 { trace.removeFirst() }
      }
    #endif
    status = label
    current = r
    if let outcome = r.result {
      finish(outcome)
      return
    }
    let block = Int(r.effective / 90) % 4
    let studyCue: String
    if block == 1 {
      studyCue = "timer"
    } else if block == 3 {
      studyCue = "checklist"
    } else if ["代码", "编程", "开发"].contains(where: r.name.contains) {
      studyCue = "typing"
    } else if ["写", "作业", "报告"].contains(where: r.name.contains) {
      studyCue = "writing"
    } else {
      studyCue = "reading"
    }
    let cue: String
    switch effectiveState {
    case .violation:
      cue = ["notice", "notice", "remind", "stern", "clock_warn", "alarm", "alarm"][r.stage]
    case .study:
      cue = (!observingViolation && r.debt > 0) ? "refocus" : studyCue
    case .research:
      cue = "reading"
    case .unknown:
      cue = "curious"
    case .neutral:
      cue = "idle"
    }
    if cue != lastCue {
      sound?.stop()
      behavior?.focusCue(cue, active: true)
      lastCue = cue
      if effectiveState == .violation && (r.stage >= 5 || now - lastSound >= 6) {
        play(r.stage >= 5 ? "Sosumi" : "Pop")
      }
    } else if effectiveState == .violation && r.stage >= 5 && now - lastSound >= (r.stage == 6 ? 2 : 8) {
      play("Sosumi")
    }
    if !soundEnabled() { sound?.stop() }
    if allowAutoReturn && r.autoReturn && effectiveState == .violation && r.stage >= 5 && !attempted
      && now - lastAutoReturn >= 30
    {
      lastAutoReturn = now
      attempted = true
      _ = returnToLearning(r, allowFallback: false)
    }
    if now - lastSave >= 2 || previousURL != url || previousApp != foreground {
      save()
      lastSave = now
    }
    updated?()
  }
  func play(_ name: String) {
    lastSound = ProcessInfo.processInfo.systemUptime
    sound?.stop()
    if soundEnabled() {
      sound = NSSound(named: name)
      sound?.play()
    }
  }
  func goBack() {
    let requestID = UUID()
    manualReturnID = requestID
    poll(allowAutoReturn: false)
    guard let run = current, !awaitingRecovery, rawAttention != .study else { return }
    guard returnToLearning(run, allowFallback: true) else {
      updated?()
      return
    }
    poll(allowAutoReturn: false)
    guard rawAttention != .study else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
      guard let self, self.current?.id == run.id, self.manualReturnID == requestID else { return }
      self.poll(allowAutoReturn: false)
      if self.current?.id == run.id && self.rawAttention != .study {
        self.message = "系统未确认已回到合规学习位置，请手动返回。"
        self.updated?()
      }
    }
  }

  private func returnToLearning(_ run: FocusRun, allowFallback: Bool) -> Bool {
    func allowsApp(_ id: String) -> Bool {
      run.supervisesApps && run.apps.contains(id) && id != Bundle.main.bundleIdentifier
        && !(run.supervisesSites && (id == ChromeReader.id || browsers.contains(id)))
    }
    func allowsSite(_ url: String) -> Bool {
      guard run.supervisesSites, let site = SiteRule(url, exact: true) else { return false }
      return run.sites.contains { $0.allows(site) } || semanticApprovedURLs.contains(url)
    }
    func activate(_ app: NSRunningApplication) -> Bool {
      guard !app.isTerminated, app.activate(options: [.activateIgnoringOtherApps]) else { return false }
      message = ""
      return true
    }

    var chromeError: Error?
    var openTabs: [ChromeReader.LearningTab]?
    var attemptedTabs = Set<Int32>()
    func eligibleTabs() -> [ChromeReader.LearningTab] {
      if let openTabs { return openTabs }
      do { openTabs = try ChromeReader.learningTabs().filter { allowsSite($0.url) } }
      catch { chromeError = error; openTabs = [] }
      return openTabs ?? []
    }
    func activate(_ tab: ChromeReader.LearningTab) -> Bool {
      guard attemptedTabs.insert(tab.tab).inserted else { return false }
      do {
        guard try ChromeReader.activateLearningTab(tab, allow: allowsSite) else { return false }
        message = ""
        return true
      } catch { chromeError = error; return false }
    }

    let history = allowFallback ? learningHistory : Array(learningHistory.prefix(1))
    for target in history {
      if let remembered = target.tab {
        // Chrome tab IDs are stable during the process lifetime, including moves between windows.
        if !target.application.isTerminated,
          let tab = eligibleTabs().first(where: { $0.tab == remembered.tab }),
          activate(tab) { return true }
      } else if allowsApp(target.bundleID), activate(target.application) { return true }
    }

    if allowFallback {
      // With no surviving history, use a stable live order: Chrome window/tab order,
      // then allowed applications ordered by bundle ID and process ID.
      if run.supervisesSites {
        for tab in eligibleTabs() {
          if activate(tab) { return true }
        }
      }
      let applications = NSWorkspace.shared.runningApplications.filter { app in
        guard let id = app.bundleIdentifier else { return false }
        return allowsApp(id)
      }.sorted { ($0.bundleIdentifier ?? "", $0.processIdentifier) < ($1.bundleIdentifier ?? "", $1.processIdentifier) }
      for app in applications where activate(app) { return true }
    }

    message = chromeError?.localizedDescription ?? "没有找到仍开放的合规学习目标，请手动返回。"
    return false
  }
  func shouldPrompt(for site: SiteRule) -> Bool {
    site != dismissedPage && ProcessInfo.processInfo.systemUptime >= promptCooldown
  }
  func dismissPrompt(_ site: SiteRule) {
    dismissedPage = site
    promptCooldown = ProcessInfo.processInfo.systemUptime + 4
    objectWillChange.send()
    updated?()
  }
  func research(expected: SiteRule? = nil) {
    poll()
    guard attention == .violation, let page = SiteRule(url, exact: true),
      expected == nil || page == expected, var r = current,
      r.researchAllowed
    else { return }
    r.grant = min(120, r.quota)
    current = r
    attention = .research
    rawAttention = .research
    stamp = ProcessInfo.processInfo.systemUptime
    save()
    poll()
  }
  func stopResearch() {
    poll()
    current?.grant = 0
    // Ending research while still on a non-whitelisted page resumes formal violation immediately (no new 5s buffer).
    current?.confirmedViolating = true
    current?.violationGraceElapsed = FocusRun.violationGraceSeconds
    save()
    poll()
  }
  func allow(_ exact: Bool, expected: SiteRule? = nil) {
    poll()
    guard attention == .violation, let page = SiteRule(url, exact: true),
      expected == nil || page == expected, let rule = SiteRule(url, exact: exact)
    else {
      message = "活动网页已变化，请重新选择。"
      return
    }
    current?.sites.insert(rule)
    current?.addedRules = (current?.addedRules ?? []) + [rule]
    current?.additions += 1
    save()
    poll()
  }
  func endEarly() {
    poll()
    finish(.early)
  }
  func finish(_ outcome: Outcome) {
    guard var r = current else { return }
    awaitingRecovery = false
    timer?.invalidate()
    timer = nil
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
    sound?.stop()
    r.end = Date()
    r.result = outcome
    history.insert(r, at: 0)
    current = nil
    semanticJudge.reset()
    semanticApprovedURLs.removeAll()
    announcedSemanticKeys.removeAll()
    activeSemanticDecision = nil
    pageTitle = ""
    save()
    UserDefaults.standard.synchronize()
    lastCue = ""
    behavior?.announce(outcome)
    play(outcome == .failed ? "Basso" : "Glass")
    updated?()
    settled?(r)
    NotificationCenter.default.post(
      name: FocusRewardEvent.notification,
      object: FocusRewardEvent(taskID: r.id, kind: FocusReward(outcome)))
  }
  func remove(_ id: UUID) {
    history.removeAll { $0.id == id }
    save()
  }
}
