#if DEBUG
  import AppKit
  /// Drives the production monitor against a separate, disposable Chrome window.
  @MainActor final class FocusAcceptance {
    let app: App, dir: URL
    init(_ app: App, _ path: String) {
      self.app = app
      dir = URL(fileURLWithPath: path)
    }
    func log(_ text: String) {
      let url = dir.appendingPathComponent("实机流水.txt")
      let old = (try? String(contentsOf: url)) ?? ""
      try? (old + text + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
    func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    func shot(_ name: String, _ window: NSWindow?) {
      guard let window, window.isVisible else { return }
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      process.arguments = [
        "-x", "-o", "-l" + String(window.windowNumber),
        dir.appendingPathComponent(name + ".png").path,
      ]
      try? process.run()
      process.waitUntilExit()
    }
    func check(_ success: Bool, _ text: String) throws {
      log((success ? "PASS " : "FAIL ") + text)
      if !success { throw ChromeReader.failure(text) }
    }
    func openCalculator() throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
      p.arguments = ["-b", "com.apple.calculator"]
      try p.run()
      p.waitUntilExit()
    }
    func chrome(_ command: String) throws -> NSAppleEventDescriptor {
      var error: NSDictionary?
      let d = NSAppleScript(
        source: "tell application id \"com.google.Chrome\"\n" + command + "\nend tell")!
        .executeAndReturnError(&error)
      if let error { throw ChromeReader.failure(error.description) }
      return d
    }
    func performanceSample(_ file: FileHandle) {
      let p = Process()
      let pipe = Pipe()
      p.executableURL = URL(fileURLWithPath: "/bin/ps")
      p.arguments = ["-p", String(getpid()), "-o", "%cpu=,rss="]
      p.standardOutput = pipe
      guard (try? p.run()) != nil else { return }
      p.waitUntilExit()
      let fields = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .split(whereSeparator: { $0.isWhitespace })
      guard fields.count == 2 else { return }
      let f = app.focus
      let state = f.current == nil ? "无任务" : f.status
      file.write(Data((state + "\t" + fields.joined(separator: "\t") + "\n").utf8))
    }
    func desktopShot() {
      guard let badge = app.badge, let screen = NSScreen.screens.first else { return }
      let bounds = app.desktop.panel.frame.union(badge.frame).insetBy(dx: -6, dy: -6)
      let region = [bounds.minX, screen.frame.maxY - bounds.maxY, bounds.width, bounds.height].map {
        String(Int($0))
      }.joined(separator: ",")
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      p.arguments = ["-x", "-R" + region, dir.appendingPathComponent("桌面专注组件.png").path]
      try? p.run()
      p.waitUntilExit()
    }
    func run() async {
      let samples = dir.appendingPathComponent("网页与警报采样.tsv")
      try? "state\tcpu_percent\trss_KiB\n".write(to: samples, atomically: true, encoding: .utf8)
      let file = try! FileHandle(forWritingTo: samples)
      file.seekToEndOfFile()
      let sampler = Task { @MainActor in
        while !Task.isCancelled {
          performanceSample(file)
          await wait(2)
        }
      }
      defer {
        sampler.cancel()
        try? file.close()
      }
      let f = app.focus
      let demo = CommandLine.arguments.contains("--focus-demo")
      let good = "http://127.0.0.1:18734/?page=study"
      let bad = "http://localhost:18734/?page=research"
      log("开始实机验收 " + Date().formatted())
      var failed = false
      var windowID: Int32?
      do {
        if f.current != nil { f.finish(.early) }
        await wait(1.5)
        app.home()
        app.router.section = .create
        await wait(0.6)
        shot("创建任务", NSApp.windows.first { $0.title == "刘看山" })
        shot("桌面角色", app.desktop.panel)
        windowID = try chrome(
          "set w to make new window\nset URL of active tab of w to \"" + good
            + "\"\nactivate\nreturn id of w"
        ).int32Value
        let w = "window id " + String(windowID!)
        func navigate(_ url: String) throws {
          _ = try chrome(
            "set URL of active tab of " + w + " to \"" + url + "\"\nset index of " + w
              + " to 1\nactivate")
        }
        app.home()
        await wait(0.5)
        for (action, name) in [("apps", "应用下拉多选"), ("tabs", "网站白名单选择")] {
          let existing = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
          NotificationCenter.default.post(name: .init("FocusAcceptancePicker"), object: action)
          await wait(1)
          shot(name, NSApp.windows.first { $0.isVisible && !existing.contains($0.windowNumber) })
          NotificationCenter.default.post(name: .init("FocusAcceptancePicker"), object: "close")
          await wait(0.4)
        }
        NotificationCenter.default.post(
          name: .init("FocusAcceptancePicker"), object: URL(string: good)!)
        await wait(0.8)
        shot("已配置的任务", NSApp.windows.first { $0.title == "刘看山" })
        NotificationCenter.default.post(name: .init("FocusAcceptancePicker"), object: "submit")
        await wait(0.5)
        try check(
          f.current?.duration == (demo ? 60 : 1500) && f.current?.mode == .both,
          "从原生创建表单启动" + (demo ? "1" : "25") + "分钟联合监督任务")
        NSApp.windows.first { $0.title == "刘看山" }?.close()
        try navigate(good)
        await wait(2)
        let r = FocusRun(
          name: "阅读资料 · 实机验收", duration: 90, limit: 60, mode: .both, apps: [ChromeReader.id],
          sites: [SiteRule(good, exact: false)!], researchAllowed: true, autoReturn: false)
        await wait(3)
        if f.attention != .study {
          try navigate(good)
          await wait(1.5)
          f.poll()
        }
        try check(
          f.attention == .study && f.url == good,
          "真实 Chrome 白名单网页 · " + f.status + " · " + f.foreground + " · 目标窗口 "
            + String((try ChromeReader.read()).atIndex(2)?.int32Value == windowID))
        shot("正常专注", app.badge)
        desktopShot()
        try navigate(bad)
        await wait(3)
        try check(
          f.attention == .violation && (f.current?.debt ?? 0) > 0, "Chrome 已列入允许应用时违规网页仍触发分心")
        shot("临时资料查阅提示", app.badge)
        f.research()
        await wait(2)
        try check((f.current?.research ?? 0) > 0, "真实查阅扣费")
        shot("正在查阅", app.badge)
        f.stopResearch()
        await wait(1)
        try navigate(bad)
        await wait(1)
        f.poll()
        log("查阅结束 · " + f.status + " · " + f.foreground + " · 目标页 " + String(f.url == bad))
        f.allow(true, expected: SiteRule(bad, exact: true))
        await wait(1)
        try check(
          f.attention == .study && f.current?.additions == 1,
          "本次页面白名单生效 · " + f.status + " · 添加项 " + String(f.current?.additions ?? 0))
        shot("回收分心", app.badge)
        if demo {
          try navigate(good)
          for _ in 0..<72 where f.current != nil { await wait(1) }
          try check(f.history.first?.result == .success, "一分钟真实任务完成")
          await wait(2)
          app.records()
          await wait(2)
          if let windowID { _ = try? chrome("close window id " + String(windowID)) }
          NSApp.terminate(nil)
          return
        }
        f.finish(.early)
        await wait(0.5)
        shot("提前结束", NSApp.windows.first { $0.title == "专注结算" })
        // Check real foreground switches, hidden supervision and recovery.
        var applicationRun = r
        applicationRun.id = UUID()
        applicationRun.mode = .apps
        try navigate(good)
        await wait(1)
        f.start(applicationRun)
        await wait(2)
        app.show(false)
        try openCalculator()
        await wait(3)
        try check(
          f.attention == .violation && (f.current?.debt ?? 0) > 0,
          "隐藏时前台切到计算器仍累积分心 · " + f.foreground + " · " + f.status)
        let before = f.current!.debt
        try navigate(good)
        await wait(2)
        try check(
          f.attention == .study && f.current!.debt < before && f.current!.violations >= before,
          "切回允许应用后回收且累计值保留")
        app.show(true)
        f.finish(.early)
        var web = r
        web.id = UUID()
        web.mode = .sites
        try navigate(good)
        await wait(1)
        f.start(web)
        await wait(2)
        try openCalculator()
        await wait(2)
        let paused = f.current!.effective
        await wait(2)
        try check(f.attention == .neutral && paused == f.current!.effective, "仅网站模式下计算器暂停有效计时")
        f.finish(.early)
        // Move to another actual tab and return during the last ten seconds.
        var urgentRun = r
        urgentRun.id = UUID()
        try navigate(good)
        await wait(1)
        f.start(urgentRun)
        await wait(2)
        _ = try chrome(
          "make new tab at end of tabs of " + w + " with properties {URL:\"" + bad + "\"}")
        f.timeScale = 5
        for _ in 0..<20 {
          await wait(1)
          if f.attention == .violation && f.current?.stage == 6 { break }
        }
        try check(f.current?.stage == 6 && app.player.clip.id == "alarm", "加速到最后十秒并播放紧急动画")
        f.goBack()
        await wait(1.2)
        f.poll()
        try check(f.attention == .study && app.player.clip.id != "alarm", "切回真实合规标签后警报解除")
        f.timeScale = 1
        f.endEarly()
        for outcome in [Outcome.perfect, .success, .failed] {
          var task = r
          task.id = UUID()
          task.duration = outcome == .failed ? 90 : 4
          try navigate(outcome == .perfect ? good : bad)
          await wait(1.4)
          f.start(task)
          if outcome == .success {
            await wait(2.5)
            try navigate(good)
            await wait(6)
          } else if outcome == .failed {
            await wait(32)
            shot("紧急警报", app.badge)
            await wait(21)
            shot("最后十秒", app.badge)
            await wait(10)
          } else {
            await wait(6)
          }
          try check(
            f.history.first?.id == task.id && f.history.first?.result == outcome,
            "真实监督结算 " + outcome.rawValue)
          shot(outcome.rawValue, NSApp.windows.first { $0.title == "专注结算" })
        }
        app.records()
        await wait(0.5)
        shot("专注记录", NSApp.windows.first { $0.title == "刘看山" })
      } catch {
        failed = true
        log("中断 " + error.localizedDescription)
        if f.current != nil { f.finish(.early) }
      }
      if let windowID { _ = try? chrome("close window id " + String(windowID)) }
      if failed { exit(1) }
      NSApp.terminate(nil)
    }
  }
#endif
