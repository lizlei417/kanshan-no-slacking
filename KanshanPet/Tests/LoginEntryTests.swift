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
              ["missing", "disabled", "ignored-true"].contains(mode) else {
            throw Failure("Expected a test mode")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let palette = ThemeManager(prefs: Preferences()).palette(for: .monochrome)
        let login = DesktopLoginWindow(resources: try Resources(), palette: palette)
        var entered = 0
        login.onEnterDesktop = { _ in entered += 1 }
        try checkEmptyVault()
        login.start()
        defer { login.window?.close() }
        try require(login.window?.isVisible == true, "Expected the native login window")
        login.authorize()
        try require(login.notice == "知乎账号登录功能暂未开放。", "Expected immediate unconfigured notice")
        try require(!login.restoring && login.scene != .authorizing, "Unexpected pending authorization")
        login.cancel()
        try require(login.scene == .error, "Cancel should move to error scene for retry")
        login.authorize()
        try require(login.notice == "知乎账号登录功能暂未开放。", "Expected retry to remain available after cancel")
        try require(entered == 0, "Unauthenticated flow should never enter desktop")
        try require(login.window?.isVisible == true, "Login window should remain visible")
        try checkEmptyVault()
        print("PASS login entry \(mode): window, retry, no skip path, isolated Keychain")
    }

    @MainActor static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
