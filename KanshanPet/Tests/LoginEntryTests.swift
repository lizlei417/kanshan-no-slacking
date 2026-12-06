import AppKit
import Security

@main struct LoginEntryTests {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    // Query only this disposable test bundle's namespace; never request item values.
    static func checkEmptyVault() throws {
        guard let identifier = Bundle.main.bundleIdentifier,
              identifier.hasPrefix("local.kanshan.login-entry-test.") else {
            throw Failure("Expected an isolated test bundle identifier")
        }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: identifier + ".zhihu-session"]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        try require(status == errSecItemNotFound, "Expected an empty test vault (OSStatus \(status))")
    }

    @MainActor static func run() async throws {
        guard let mode = CommandLine.arguments.dropFirst().first,
              ["animated", "close", "disabled", "missing"].contains(mode) else {
            throw Failure("Expected a test mode")
        }
        let enabled = mode == "animated" || mode == "close"
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let palette = ThemeManager(prefs: Preferences()).palette(for: .monochrome)
        let login = DesktopLoginWindow(resources: try Resources(), palette: palette)
        var skips = 0
        var authenticated = 0
        login.onEnterDesktop = { entry in
            switch entry {
            case .skipped: skips += 1
            case .authenticated: authenticated += 1
            }
        }
        try checkEmptyVault()
        login.start()
        defer { login.window?.close() }
        try require(login.window?.isVisible == true, "Expected the native login window")
        try require(login.allowLoginSkip == enabled, "Build switch does not match the test mode")
        login.authorize()
        try require(login.notice == "知乎账号登录功能暂未开放。", "Expected immediate unconfigured notice")
        try require(!login.restoring && login.scene != .authorizing, "Unexpected pending authorization")
        login.skipLogin() // Calls the controller directly even if the view hides the action.
        if enabled {
            try require(login.isSkipping, "Expected a pending skip distinct from authentication")
            login.skipLogin()
            login.start() // Reopening the app during the transition must preserve the pending entry.
            login.authorize()
            try require(login.isSkipping, "Repeated input interrupted the pending skip")
            if mode == "close" { login.window?.close() }
        } else {
            try require(!login.isSkipping, "Controller accepted a disabled skip")
        }
        // Wait past both animation phases, including the case where closing already completed entry.
        try await Task.sleep(for: .seconds(2))
        try require(authenticated == 0, "A skip reached the authenticated callback")
        try require(skips == (enabled ? 1 : 0), "Unexpected number of skip entries: \(skips)")
        try require((login.window?.isVisible == true) == !enabled, "Unexpected window visibility after skip")
        try checkEmptyVault()
        print("PASS login entry \(mode): window, transition, callback, isolated Keychain")
    }

    @MainActor static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
