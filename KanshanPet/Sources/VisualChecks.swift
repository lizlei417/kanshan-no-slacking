#if DEBUG
import AppKit

/// Native screenshots of the pet over a second window with a known background.
final class VisualChecks {
    let app: App, output: URL
    let background = NSWindow(contentRect:NSRect(x:50,y:180,width:450,height:390),styleMask:[.titled],backing:.buffered,defer:false)
    var sizes = Preferences.sizes
    init(_ app: App,_ folder:String) { self.app = app; output = URL(fileURLWithPath:folder) }
    func start() {
        app.heartbeat?.invalidate()
        background.title = "桌面透明度验收"
        background.backgroundColor = NSColor(calibratedRed:0.23,green:0.28,blue:0.32,alpha:1)
        background.level = .floating
        background.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        background.orderFrontRegardless()
        next()
    }
    func next() {
        guard !sizes.isEmpty else {
            app.debugPanel()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.7) {
                if let w = NSApp.windows.first(where: { $0.title == "动画验收" }) {
                    self.capture(w.frame,"动画验收面板",window:w)
                }
                self.app.settings()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                    if let w = NSApp.windows.first(where: { $0.title == "刘看山设置" }) {
                        self.capture(w.frame,"桌宠设置",window:w)
                    }
                    try! self.app.prefs.reset(); self.app.desktop.layout(self.app.prefs,reset:true)
                    NSApp.terminate(nil)
                }
            }
            return
        }
        let size = sizes.removeFirst()
        app.prefs.size = size; app.desktop.layout(app.prefs)
        app.prefs.point = CGPoint(x:90,y:220); app.desktop.layout(app.prefs)
        app.desktop.panel.orderFrontRegardless(); app.player.play("idle",once:false)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
            let panel = self.app.desktop.panel, origin = panel.frame.origin
            self.app.desktop.view.updateHit(at:CGPoint(x:origin.x+1,y:origin.y+1))
            precondition(panel.ignoresMouseEvents)
            self.app.desktop.view.updateHit(at:CGPoint(x:panel.frame.midX,y:panel.frame.midY))
            precondition(!panel.ignoresMouseEvents)
            self.capture(panel.frame.insetBy(dx:-8,dy:-8),"桌面-\(size)px")
            print("PASS",size,"px; clear corner passes input and center captures input")
            self.next()
        }
    }
    func capture(_ frame:CGRect,_ name:String,window:NSWindow? = nil) {
        let top = NSScreen.screens[0].frame.maxY-frame.maxY
        let proc = Process(); proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
        let target = window.map { ["-o","-l\($0.windowNumber)"] } ?? ["-R\(Int(frame.minX)),\(Int(top)),\(Int(frame.width)),\(Int(frame.height))"]
        proc.arguments = ["-x"] + target + [output.appendingPathComponent(name+".png").path]
        try! proc.run(); proc.waitUntilExit(); precondition(proc.terminationStatus == 0)
    }
}
#endif
