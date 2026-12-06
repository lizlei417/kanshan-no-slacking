#if DEBUG
  import AppKit

  @MainActor enum FocusRecoveryChecks {
    static func run(_ app: App, _ folder: URL) async {
      let f = app.focus
      let path = folder.appendingPathComponent("恢复检查点.json")
      if CommandLine.arguments.contains("--write-checkpoint") {
        if f.current != nil { f.finish(.early) }
        let run = FocusRun(
          name: "异常退出恢复验收", duration: 120, limit: 60, mode: .apps, apps: [ChromeReader.id],
          sites: [], researchAllowed: false, autoReturn: false)
        f.start(run)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        f.poll()
        f.save()
        UserDefaults.standard.synchronize()
        try! JSONEncoder().encode(f.current!).write(to: path, options: .atomic)
        kill(getpid(), SIGKILL)
      } else {
        let snapshot = try! JSONDecoder().decode(FocusRun.self, from: Data(contentsOf: path))
        precondition(f.awaitingRecovery && f.current?.id == snapshot.id)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        precondition(
          f.current?.effective == snapshot.effective && f.current?.violations == snapshot.violations
        )
        f.awaitingRecovery = false
        f.listen()
        f.endEarly()
        f.endEarly()
        precondition(f.history.filter { $0.id == snapshot.id }.count == 1)
        let data = "PASS 强制终止后恢复相同任务 ID，退出及待确认期间计时冻结，重复结束只保存一条结算。\n"
        try! data.write(
          to: folder.appendingPathComponent("重启实测.txt"), atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: path)
        NSApp.terminate(nil)
      }
    }
  }
#endif
