#if DEBUG
import AppKit

extension DesktopLoginWindow {
    func recordVisualCheck(to path: String) async {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard let window else { throw DesktopLoginError.invalidResponse }

            let phases: [(LoginScene, String)] = [
                (.entering, "01-登场"), (.idle, "02-待机"), (.tracking, "03-悬停"),
                (.interacting, "04-点击互动"), (.sleeping, "05-休息"), (.authorizing, "06-授权等待"),
                (.success, "07-成功动画_视觉测试"), (.transitioning, "08-过渡_视觉测试"),
            ]
            for (phase, name) in phases {
                preview(phase)
                window.contentView?.layoutSubtreeIfNeeded()
                for index in 0..<5 {
                    try await Task.sleep(for: .milliseconds(160))
                    let image = directory.appendingPathComponent("\(name)-\(index).png")
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", image.path]
                    try capture.run()
                    capture.waitUntilExit()
                    guard capture.terminationStatus == 0, FileManager.default.fileExists(atPath: image.path)
                    else { throw DesktopLoginError.invalidResponse }
                }
                print("PASS 实际窗口画面已捕获：\(name)")
            }
            NSApp.terminate(nil)
        } catch {
            print("FAIL 无法完成登录窗口画面采集")
            exit(1)
        }
    }
}
#endif
