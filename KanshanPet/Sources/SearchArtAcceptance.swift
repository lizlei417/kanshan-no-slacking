#if DEBUG
import AppKit

/// The capture host acknowledges each live desktop frame. Only the isolated QA domain may run this fixture.
@MainActor enum SearchArtAcceptance {
    static func run(_ app: App, _ dir: URL) async {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".search-qa") == true else { exit(2) }
        let panel = app.search.panel, pet = app.desktop.panel, history = app.search.history
        let screen = NSScreen.screens[0], area = screen.visibleFrame
        let backdrop = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let savedPointer = CGEvent(source:nil)?.location
        backdrop.level = .floating
        backdrop.backgroundColor = NSColor(srgbRed:0.84,green:0.87,blue:0.83,alpha:1)
        backdrop.hidesOnDeactivate = false
        let start = CGPoint(x:area.minX+350,y:area.minY+32)
        func pause(_ interval:Double) async { try? await Task.sleep(nanoseconds:UInt64(interval*1e9)) }
        func check(_ ok:Bool,_ title:String) throws {
            print(ok ? "PASS \(title)" : "FAIL \(title)"); fflush(stdout)
            if !ok { throw NSError(domain:title,code:1) }
        }
        func capture(_ name:String) async throws {
            // Visual capture is independent of the user's external clicks during this long matrix.
            // The preceding live hover checks and SearchAcceptance exercise the production transitions.
            app.search.layout()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            let scene = panel.frame.union(pet.frame).insetBy(dx:-18,dy:-10).intersection(area).integral
            backdrop.setFrame(scene,display:true)
            backdrop.orderFrontRegardless()
            pet.orderFrontRegardless()
            panel.orderFrontRegardless()
            await pause(0.26)
            if !panel.isVisible { panel.alphaValue = 1; panel.orderFrontRegardless(); await pause(0.1) }
            try check(panel.isVisible && area.contains(panel.frame),name)
            let request = [name,String(Int(scene.minX)),String(Int(screen.frame.maxY-scene.maxY)),String(Int(scene.width)),String(Int(scene.height))].joined(separator:" ")
            try request.write(to:dir.appendingPathComponent("frame.request"),atomically:true,encoding:.utf8)
            let output = dir.appendingPathComponent(name+".png")
            for _ in 0..<120 {
                if FileManager.default.fileExists(atPath:output.path) { return }
                await pause(0.06)
            }
            throw NSError(domain:"桌面截图超时 "+name,code:2)
        }
        do {
            try check(!history.current.meaningful,"独立空白 QA 存档")
            pet.setFrameOrigin(start)
            pet.orderFrontRegardless()
            app.search.layout()
            CGWarpMouseCursorPosition(CGPoint(x:pet.frame.midX,y:screen.frame.maxY-pet.frame.midY))
            await pause(1.1)
            try check(panel.isVisible && !panel.isKeyWindow,"真实悬停预览")
            let pt = CGPoint(x:panel.frame.width/2,y:panel.frame.height-25)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with:type,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!,atStart:false)
            }
            await pause(0.3)
            try check(panel.isKeyWindow,"搜索窗口主动使用")
            // Hold each visual state while the WindowServer capture runs. Interaction tests run separately.
            app.search.shutdown()
            await pause(0.4)
            for title in ["怎样整理高效阅读笔记？","番茄钟适合多长时间？"] {
                history.new()
                history.edit(history.current.id) { $0.draft = title }
                history.rename(history.current.id,to:title)
            }
            for theme in AppThemeID.allCases {
                app.theme.select(theme)
                history.new()
                try await capture(theme.rawValue+"-A")
                history.edit(history.current.id) { $0.draft = "阅读时，怎样记住一个新概念？" }
                history.send()
                try await capture(theme.rawValue+"-B")
                await pause(1.9)
                guard case .results(let items) = history.current.turns.first?.reply, items.count >= 2 else { throw NSError(domain:"多条结果",code:3) }
                history.edit(history.current.id) { $0.draft = "能帮我举一个具体的例子吗？" }
                try await capture(theme.rawValue+"-C")
                app.search.toggleSidebar()
                try await capture(theme.rawValue+"-D")
                app.search.toggleSidebar()
                history.rename(history.current.id,to:theme.shortName+" · 阅读笔记")
            }
            app.theme.select(.cozySimulation)
            backdrop.backgroundColor = NSColor(srgbRed:0.15,green:0.17,blue:0.20,alpha:1)
            try await capture("dark")
            for (i,pos) in [CGPoint(x:area.minX,y:area.minY),CGPoint(x:area.maxX-100,y:area.minY),CGPoint(x:area.minX,y:area.maxY-250),CGPoint(x:area.maxX-300,y:area.maxY-300)].enumerated() {
                app.prefs.size = [150,100,250,300][i]
                app.desktop.layout(app.prefs)
                pet.setFrameOrigin(pos)
                await pause(0.25)
                try await capture("edge-\(i+1)")
            }
            print("PASS six themes, four native states, four placements")
            if let savedPointer { CGWarpMouseCursorPosition(savedPointer) }
            backdrop.orderOut(nil)
            NSApp.terminate(nil)
        } catch { fputs("\(error)\n",stderr);exit(1) }
    }
}
#endif
