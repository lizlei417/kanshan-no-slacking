#if DEBUG
import AppKit

/// Feed native mouse messages to the pet panel. Physical device routing is tested separately.
final class WindowInputChecks {
    let app: App
    init(_ app:App) { self.app = app }
    private func event(_ type:NSEvent.EventType,count:Int) {
        let panel = app.desktop.panel
        let mouse = NSEvent.mouseEvent(with:type,location:CGPoint(x:panel.frame.width/2,y:panel.frame.height/2),
            modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,
            context:nil,eventNumber:0,clickCount:count,pressure:1)!
        panel.sendEvent(mouse)
    }
    private func click(_ count:Int) {
        event(.leftMouseDown,count:count); event(.leftMouseUp,count:count)
    }
    func start() {
        app.heartbeat?.invalidate()
        let panel = app.desktop.panel
        app.desktop.view.updateHit(at:CGPoint(x:panel.frame.midX,y:panel.frame.midY))
        click(1)
        DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval+0.1) {
            precondition((self.app.behavior.petState == .touched || self.app.behavior.petState == .happy) && !panel.isKeyWindow)
            print("PASS native window single mouse event -> zone interaction (\(self.app.behavior.lastBodyZone?.rawValue ?? "none")), panel is not key")
            self.app.behavior.resetPreview(.idle); self.click(1); self.click(2)
            DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval+0.1) {
                precondition(NSApp.windows.contains { $0.title == "刘看山" && $0.isVisible })
                precondition(self.app.player.clip.id == "idle" && self.app.behavior.petState == .idle)
                print("PASS native double event -> visible home window, no delayed click reaction")
                let view = self.app.desktop.view
                var receivedContext = false
                let original = view.onMenu
                view.onMenu = { _ in receivedContext = true }
                self.event(.rightMouseDown,count:1)
                view.onMenu = original
                precondition(receivedContext)
                print("PASS right mouse event -> context menu handler")
                let origin = panel.frame.origin
                view.gestures.press(at:.zero,windowOrigin:origin)
                view.gestures.drag(to:CGPoint(x:-40,y:30)); view.gestures.release(clickCount:1)
                precondition(panel.frame.origin == CGPoint(x:origin.x-40,y:origin.y+30))
                precondition(self.app.prefs.point == panel.frame.origin)
                print("PASS drag coordinates -> native panel repositioned, release persisted origin")
                self.app.prefs.point = CGPoint(x:50000,y:50000); self.app.desktop.layout(self.app.prefs)
                precondition(NSScreen.screens[0].visibleFrame.contains(panel.frame))
                print("PASS off-screen saved coordinates recovered into main work area")
                try! self.app.prefs.reset(); self.app.desktop.layout(self.app.prefs,reset:true)
                NSApp.terminate(nil)
            }
        }
    }
}
#endif
