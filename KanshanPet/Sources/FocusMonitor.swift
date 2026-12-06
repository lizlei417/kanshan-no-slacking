import AppKit

struct LocalApp: Identifiable {
  let id: String, name: String, icon: NSImage
  static func load() -> [LocalApp] {
    let ws = NSWorkspace.shared
    var urls = ws.runningApplications.compactMap {
      $0.activationPolicy == .regular ? $0.bundleURL : nil
    }
    for root in [
      "/Applications", "/System/Applications", NSHomeDirectory() + "/Applications",
      "/System/Library/CoreServices/Applications",
    ] {
      guard
        let files = FileManager.default.enumerator(
          at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
          options: [.skipsPackageDescendants, .skipsHiddenFiles])
      else { continue }
      for case let item as URL in files where item.pathExtension == "app" { urls.append(item) }
    }
    var seen = Set<String>()
    return urls.compactMap { url in
      guard let b = Bundle(url: url), let id = b.bundleIdentifier, seen.insert(id).inserted else {
        return nil
      }
      return LocalApp(
        id: id,
        name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(
          of: ".app", with: ""), icon: ws.icon(forFile: url.path))
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
}
struct ChromeTabItem: Identifiable, Hashable {
  let id: String
  let title: String
  let url: String
  let windowIndex: Int
}

enum ChromeReadError: LocalizedError, Equatable {
  case notRunning
  case permissionDenied
  case scriptFailed(code: Int?, detail: String)

  var errorDescription: String? {
    switch self {
    case .notRunning:
      return "请先打开 Chrome 及一个网页。"
    case .permissionDenied:
      return "请在系统设置 → 隐私与安全性 → 自动化中允许刘看山控制 Chrome。"
    case .scriptFailed(_, let detail):
      return detail
    }
  }
}

enum ChromeReader {
  static let id = "com.google.Chrome"
  private static var readScripts: [Bool: NSAppleScript] = [:]
  private static let workerQueue = DispatchQueue(label: "local.kanshan.chrome.reader", qos: .userInitiated)

  #if DEBUG
  /// Optional debug fault injector used strictly by real-app acceptance tests to verify error & not-running UI states.
  static var debugSimulatedError: ChromeReadError? = nil
  #endif

  static var isChromeRunning: Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
  }

  /// Thread-safe asynchronous Chrome tab fetcher for UI pickers.
  /// Always creates a fresh NSAppleScript on a dedicated serial background queue so cold-start
  /// or multi-window Chrome queries never block the main thread or suffer stale Popover snapshots.
  static func fetchTabsAsync(completion: @escaping (Result<[ChromeTabItem], ChromeReadError>) -> Void) {
    #if DEBUG
    if let forced = debugSimulatedError {
      DispatchQueue.main.async { completion(.failure(forced)) }
      return
    }
    #endif

    guard isChromeRunning else {
      DispatchQueue.main.async { completion(.failure(.notRunning)) }
      return
    }

    workerQueue.async {
      let body = """
        set rows to {}
        set winIdx to 0
        repeat with w in windows
            set winIdx to winIdx + 1
            repeat with t in tabs of w
                set end of rows to {title of t, URL of t, winIdx, id of w, id of t}
            end repeat
        end repeat
        return rows
        """
      let code = "with timeout of 5 seconds\ntell application id \"com.google.Chrome\"\n" + body + "\nend tell\nend timeout"
      guard let script = NSAppleScript(source: code) else {
        DispatchQueue.main.async {
          completion(.failure(.scriptFailed(code: nil, detail: "无法初始化 Chrome 读取脚本。")))
        }
        return
      }
      var err: NSDictionary?
      let descriptor = script.executeAndReturnError(&err)
      if let err {
        let codeNum = err[NSAppleScript.errorNumber] as? Int
        let resultError: ChromeReadError
        if codeNum == -1743 {
          resultError = .permissionDenied
        } else if codeNum == -600 || !isChromeRunning {
          resultError = .notRunning
        } else {
          resultError = .scriptFailed(
            code: codeNum,
            detail: "无法读取 Chrome，请检查窗口状态及自动化授权。"
          )
        }
        DispatchQueue.main.async { completion(.failure(resultError)) }
        return
      }

      var items: [ChromeTabItem] = []
      let count = descriptor.numberOfItems
      if count > 0 {
        items.reserveCapacity(count)
        for i in 1...count {
          guard let row = descriptor.atIndex(i),
                let url = row.atIndex(2)?.stringValue,
                !url.isEmpty,
                SiteRule(url, exact: true) != nil
          else { continue }
          let title = row.atIndex(1)?.stringValue ?? ""
          let winIdx = Int(row.atIndex(3)?.int32Value ?? 1)
          let winID = row.atIndex(4)?.int32Value ?? Int32(winIdx)
          let tabID = row.atIndex(5)?.int32Value ?? Int32(i)
          let stableID = "\(winID):\(tabID):\(url)"
          items.append(ChromeTabItem(id: stableID, title: title, url: url, windowIndex: winIdx))
        }
      }
      DispatchQueue.main.async { completion(.success(items)) }
    }
  }

  static func read(_ listing: Bool = false) throws -> NSAppleEventDescriptor {
    guard isChromeRunning else {
      throw failure("请先打开 Chrome 及一个网页。")
    }
    let body =
      listing
      ? """
      set rows to {}
      repeat with w in windows
          repeat with t in tabs of w
              set end of rows to {title of t, URL of t}
          end repeat
      end repeat
      return rows
      """ : "set w to front window\nset t to active tab of w\nreturn {URL of t, id of w, id of t, title of t}"
    let script = readScripts[listing] ?? scriptFor(body)
    readScripts[listing] = script
    return try execute(script)
  }
  struct LearningTab {
    let url: String
    let window: Int32
    let tab: Int32

    init?(_ row: NSAppleEventDescriptor) {
      guard let url = row.atIndex(1)?.stringValue,
        let windowValue = row.atIndex(2), let tabValue = row.atIndex(3)
      else { return nil }
      let window = Int32(windowValue.stringValue ?? "") ?? windowValue.int32Value
      let tab = Int32(tabValue.stringValue ?? "") ?? tabValue.int32Value
      guard window > 0, tab > 0 else { return nil }
      self.url = url
      self.window = window
      self.tab = tab
    }
  }

  static func learningTabs() throws -> [LearningTab] {
    guard isChromeRunning else { return [] }
    let rows = try execute("""
      set rows to {}
      repeat with w in windows
          repeat with t in tabs of w
              set end of rows to {URL of t, id of w as text, id of t as text}
          end repeat
      end repeat
      return rows
      """)
    guard rows.numberOfItems > 0 else { return [] }
    return (1...rows.numberOfItems).compactMap { rows.atIndex($0).flatMap(LearningTab.init) }
  }

  static func activateLearningTab(_ target: LearningTab, allow: (String) -> Bool) throws -> Bool {
    guard allow(target.url) else { return false }
    return try execute("""
      repeat with w in windows
          if (id of w as text) is "\(target.window)" then
              repeat with i from 1 to count tabs of w
                  if (id of tab i of w as text) is "\(target.tab)" and URL of tab i of w is equal to "\(escape(target.url))" then
                      set active tab index of w to i
                      set index of w to 1
                      activate
                      return true
                  end if
              end repeat
          end if
      end repeat
      return false
      """).booleanValue
  }

  private static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
  }
  private static func execute(_ body: String) throws -> NSAppleEventDescriptor {
    try execute(scriptFor(body))
  }
  private static func scriptFor(_ body: String) -> NSAppleScript {
    let code =
      "with timeout of 2 seconds\ntell application id \"com.google.Chrome\"\n" + body
      + "\nend tell\nend timeout"
    return NSAppleScript(source: code)!
  }
  private static func execute(_ script: NSAppleScript) throws -> NSAppleEventDescriptor {
    var err: NSDictionary?
    let descriptor = script.executeAndReturnError(&err)
    if let err {
      throw failure(
        (err[NSAppleScript.errorNumber] as? Int) == -1743
          ? "请在系统设置 → 隐私与安全性 → 自动化中允许刘看山控制 Chrome。" : "无法读取 Chrome，请检查窗口及自动化授权。")
    }
    return descriptor
  }
  static func failure(_ text: String) -> NSError {
    NSError(domain: "Focus", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
  }
}
