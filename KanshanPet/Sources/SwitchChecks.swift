#if DEBUG
import AppKit

// Sample the composed WindowServer surface while the normal player switches clips.
// Only the debug app's window is captured.
final class SwitchChecks {
    let app: App, folder: URL
    var clips: [Clip]
    init(_ app:App,_ path:String) {
        self.app = app; folder = URL(fileURLWithPath:path); clips = app.resources.states
    }
    func start() {
        app.heartbeat?.invalidate(); advance()
    }
    func advance() {
        guard !clips.isEmpty else { NSApp.terminate(nil); return }
        let clip = clips.removeFirst()
        app.player.play(clip.id,once:false)
        capture(clip.id,index:0)
    }
    private func capture(_ id:String,index:Int) {
        DispatchQueue.main.asyncAfter(deadline:.now() + (index == 0 ? 0.015:0.075)) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
            p.arguments = ["-x","-o","-l\(self.app.desktop.panel.windowNumber)",self.folder.appendingPathComponent("\(id)-\(index).png").path]
            try! p.run(); p.waitUntilExit(); precondition(p.terminationStatus == 0)
            if index == 2 { self.advance() } else { self.capture(id,index:index+1) }
        }
    }
}
#endif
