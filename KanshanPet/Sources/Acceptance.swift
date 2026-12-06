#if DEBUG
import AppKit
import ServiceManagement
// Runs only in the isolated debug bundle. The regular player drives every frame.
final class Acceptance {
    let app: App
    var remaining: [Clip]
    init(_ app:App) { self.app = app; remaining = app.resources.states }
    func log(_ message:String) { print(message); fflush(stdout) }
    func perform(_ name:String,in menu:NSMenu) {
        let row = menu.item(withTitle:name)!
        precondition(NSApp.sendAction(row.action!,to:row.target,from:row))
    }
    func persistence(write:Bool) {
        let prefs = app.prefs
        if write {
            prefs.size = 200; prefs.top = false; prefs.autonomy = false; prefs.sound = false
            app.desktop.layout(prefs); prefs.point = CGPoint(x:180,y:200); app.desktop.layout(prefs)
        } else {
            precondition(prefs.size == 200 && !prefs.top && !prefs.autonomy && !prefs.sound)
            precondition(app.desktop.panel.frame.origin == CGPoint(x:180,y:200))
            precondition(app.desktop.panel.level == .normal)
            log("PASS relaunch restored size=200, origin=(180,200), normal level, autonomy and sound off")
            try! prefs.reset(); app.desktop.layout(prefs,reset:true)
        }
        prefs.store.synchronize()
        NSApp.terminate(nil)
    }
    private func checkLoginSwitch() {
        guard !app.prefs.login else { log("LOGIN skipped: already enabled"); return }
        do {
            try app.prefs.login(true)
            log("LOGIN requested, OS status=\(SMAppService.mainApp.status.rawValue), enabled=\(app.prefs.login)")
            try app.prefs.login(false)
            log("LOGIN restored off=\(!app.prefs.login)")
        } catch { log("LOGIN system response: \(error.localizedDescription)") }
    }
    func start() {
        checkLoginSwitch()
        app.heartbeat?.invalidate()
        let panel = app.desktop.panel
        let original = app.prefs.point
        for size in Preferences.sizes {
            app.prefs.size = size; app.desktop.layout(app.prefs)
            precondition(panel.frame.width == CGFloat(size))
            precondition(panel.screen!.visibleFrame.contains(panel.frame))
        }
        app.prefs.size = 150; app.prefs.point = original; app.desktop.layout(app.prefs)
        log("PASS five screen-safe native window sizes")
        let menu = NSMenu()
        app.menus!.fill(menu,bar:false)
        precondition(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == ["桌宠大小","设置…","暂时隐藏","退出桌宠"])
        perform("暂时隐藏",in:menu)
        precondition(!panel.isVisible && app.player.paused)
        app.menus!.fill(menu,bar:true)
        perform("显示刘看山",in:menu)
        precondition(panel.isVisible && !app.player.paused)
        app.heartbeat?.invalidate()
        log("PASS context hide -> status menu restore")
        app.behavior.send(.sleep(true)); precondition(app.player.clip.id == "sleep")
        app.behavior.send(.pat); precondition(app.player.clip.id == "pat")
        app.player.finished?(); precondition(app.player.clip.id == "idle")
        log("PASS sleep -> pat -> idle")
        log("START \(Date()) window=\(app.desktop.panel.frame) backing=\(app.desktop.panel.backingScaleFactor)")
        let b = app.behavior
        b.send(.mode(.focus)); b.send(.action("remind")); b.send(.action("alarm")); b.send(.pat)
        precondition(app.player.clip.id == "alarm")
        app.player.finished?(); precondition(app.player.clip.id == "remind")
        app.player.finished?(); precondition(app.player.clip.id == "reading")
        log("PASS alarm > reminder > pat; restored focus")
        b.send(.mode(.idle))
        let start = ProcessInfo.processInfo.systemUptime
        func watchAutonomy() {
            self.app.autonomy.tick(enabled:true)
            if self.app.player.clip.id != "idle" || ProcessInfo.processInfo.systemUptime-start > 60 {
                self.log("AUTONOMY \(self.app.player.clip.id)"); self.next(); return
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { watchAutonomy() }
        }
        watchAutonomy()
    }
    func next() {
        guard !remaining.isEmpty else {
            app.show(false)
            let n = app.player.draws
            log("HIDDEN \(Date()) draws=\(n)")
            DispatchQueue.main.asyncAfter(deadline:.now()+20) {
                precondition(self.app.player.draws == n)
                self.app.show(true)
                self.log("PASS hidden frame count unchanged; restored visible=\(self.app.desktop.panel.isVisible)")
                NSApp.terminate(nil)
            }
            return
        }
        let c = remaining.removeFirst(), n = app.player.draws
        let start = ProcessInfo.processInfo.systemUptime
        app.player.finished = { [self] in
            precondition(app.player.draws-n == c.runtime_frames.count)
            let elapsed = Int(((ProcessInfo.processInfo.systemUptime-start)*1000).rounded())
            log("PASS \(c.id) \(app.player.draws-n)/\(c.runtime_frames.count) frames cache=\(app.resources.count) expected_ms=\(c.durations_ms.reduce(0,+)) actual_ms=\(elapsed)")
            next()
        }
        app.player.play(c.id,once:true)
    }
}
#endif
