import Foundation

@main struct LoginVaultTests {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { fatalError("usage: LoginVaultTests phase account") }
        let vault = DesktopLoginVault(account: args[2])
        switch args[1] {
        case "write":
            let before = try vault.load()
            precondition(before == nil)
            let session = DesktopLoginSession(token: String(repeating: "T", count: 43),
                                              userID: "fixture-user", displayName: "本机测试",
                                              expiresAt: .now.addingTimeInterval(300))
            try vault.save(session)
        case "read":
            let stored = try vault.load()
            precondition(stored?.isUsable == true && stored?.userID == "fixture-user")
            let expired = DesktopLoginSession(token: stored?.token ?? "",
                                              userID: "fixture-user", displayName: "",
                                              expiresAt: .now.addingTimeInterval(-1))
            precondition(!expired.isUsable)
        case "clear":
            try vault.clear()
        case "missing":
            let stored = try vault.load()
            precondition(stored == nil)
        default:
            fatalError("unknown phase")
        }
        print("PASS Keychain \(args[1])")
    }
}
