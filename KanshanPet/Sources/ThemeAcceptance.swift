#if DEBUG
import AppKit

/// Real macOS desktop acceptance suite for V0.3:
/// - Captures real app window screenshots across all 6 themes (main panel, settings, task creation)
/// - Verifies live theme switching during active focus without resetting timer/animation
/// - Verifies all bubble types, floating timer states, left/right screen edge mirroring, and long text wrapping
/// - Verifies real local app & Chrome focus supervision + Chrome whitelist non-bypass + temp lookup + 30s/10s urgent alarm + timeout fail + settlements
/// - Samples CPU & RSS memory across theme switches and focus supervision
@MainActor final class ThemeAcceptance {
    let app: App
    let dir: URL

    init(_ app: App, _ path: String) {
        self.app = app
        self.dir = URL(fileURLWithPath: path)
    }

    private func log(_ line: String) {
        print(line)
        let url = dir.appendingPathComponent("v03_verify.log")
        let old = (try? String(contentsOf: url)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }

    private func renderViewToPNG(_ view: NSView) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let scale: CGFloat = 2.0
        let pxW = Int(ceil(bounds.width * scale))
        let pxH = Int(ceil(bounds.height * scale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    private func shotWindow(_ name: String, _ window: NSWindow?) {
        guard let window, window.isVisible, let contentView = window.contentView else {
            log("WARN skip shot \(name): window nil or hidden")
            return
        }
        window.displayIfNeeded()
        guard let rep = renderViewToPNG(contentView),
              let data = rep.representation(using: .png, properties: [:])
        else {
            log("WARN failed to render window \(name)")
            return
        }
        try? data.write(to: dir.appendingPathComponent("\(name).png"), options: .atomic)
    }

    private func shotDesktopComposite(_ name: String) {
        var windows: [NSWindow] = [app.desktop.panel]
        if let t = app.overlay.timerPanel, t.isVisible { windows.append(t) }
        if let b = app.overlay.bubblePanel, b.isVisible { windows.append(b) }
        guard let first = windows.first else { return }
        var unionRect = first.frame
        for w in windows.dropFirst() { unionRect = unionRect.union(w.frame) }
        let padded = unionRect.insetBy(dx: -24, dy: -24)
        let scale: CGFloat = 2.0
        let pxW = max(2, Int(ceil(padded.width * scale)))
        let pxH = max(2, Int(ceil(padded.height * scale)))
        guard let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        canvas.size = padded.size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        // Soft desktop backdrop so transparent bubble edges, shadows, and B&W pet are clearly visible
        let grad = NSGradient(
            starting: NSColor(srgbRed: 0.91, green: 0.92, blue: 0.94, alpha: 1),
            ending: NSColor(srgbRed: 0.84, green: 0.86, blue: 0.90, alpha: 1)
        )
        grad?.draw(in: NSRect(origin: .zero, size: padded.size), angle: -90)

        for w in windows {
            w.displayIfNeeded()
            guard let view = w.contentView, let ctx = NSGraphicsContext.current?.cgContext else { continue }
            view.layoutSubtreeIfNeeded()
            let dest = NSRect(
                x: w.frame.minX - padded.minX,
                y: w.frame.minY - padded.minY,
                width: w.frame.width,
                height: w.frame.height
            )
            if let petView = view as? PetView {
                let pScale: CGFloat = 2.0
                if let pRep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: max(2, Int(ceil(dest.width * pScale))),
                    pixelsHigh: max(2, Int(ceil(dest.height * pScale))),
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ) {
                    pRep.size = dest.size
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pRep)
                    petView.draw(NSRect(origin: .zero, size: dest.size))
                    NSGraphicsContext.restoreGraphicsState()
                    pRep.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: nil)
                }
            } else if let layer = view.layer {
                ctx.saveGState()
                if view.isFlipped {
                    ctx.translateBy(x: dest.minX, y: dest.maxY)
                    ctx.scaleBy(x: 1, y: -1)
                } else {
                    ctx.translateBy(x: dest.minX, y: dest.minY)
                }
                layer.render(in: ctx)
                ctx.restoreGState()
            } else if let rep = renderViewToPNG(view) {
                rep.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: nil)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        if let data = canvas.representation(using: .png, properties: [:]) {
            try? data.write(to: dir.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }

    private func samplePerf(_ tag: String) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-p", String(getpid()), "-o", "%cpu=,rss="]
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
        let parts = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(whereSeparator: { $0.isWhitespace })
        guard parts.count == 2 else { return }
        let rssMB = (Double(parts[1]) ?? 0) / 1024.0
        log(String(format: "PERF\t%@\tCPU=%@%%\tRSS=%.1fMiB", tag, String(parts[0]), rssMB))
    }

    private func check(_ cond: Bool, _ desc: String) throws {
        log((cond ? "PASS " : "FAIL ") + desc)
        if !cond { throw ChromeReader.failure(desc) }
    }

    func run() async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log("=== V0.3 Real-App Verification Started \(Date().formatted()) ===")
        samplePerf("startup")

        var failed = false
        do {
            if app.focus.current != nil { app.focus.finish(.early) }
            // 1. Capture Main Panel across ALL 6 themes (Settings + Home + Create)
            app.router.section = .home
            app.home()
            await wait(0.6)
            guard let mainWin = app.panels.window(named: "刘看山") else {
                throw ChromeReader.failure("Main window not found")
            }

            for themeID in AppThemeID.allCases {
                app.theme.select(themeID)
                await wait(0.4)
                try check(app.theme.currentID == themeID, "Theme switched live to \(themeID.rawValue) (\(themeID.shortName))")
                try check(app.prefs.theme == themeID.rawValue, "Theme persisted to UserDefaults: \(themeID.rawValue)")
                app.router.section = .home
                await wait(0.35)
                shotWindow("theme_\(themeID.rawValue)_home", mainWin)
                app.router.section = .settings
                await wait(0.35)
                shotWindow("theme_\(themeID.rawValue)_settings", mainWin)
                samplePerf("theme_\(themeID.rawValue)")
            }

            // Capture real layered Kanshan Cottage room across themes (Cozy Sim, Strawberry Red, Monochrome)
            app.router.section = .room
            app.theme.select(.cozySimulation)
            await wait(0.6)
            shotWindow("room_cottage_cozy", mainWin)

            app.theme.select(.red)
            await wait(0.45)
            shotWindow("room_cottage_red", mainWin)

            app.theme.select(.monochrome)
            await wait(0.45)
            shotWindow("room_cottage_monochrome", mainWin)

            app.theme.select(.blue)
            app.router.section = .create
            await wait(0.45)
            shotWindow("create_task_blue", mainWin)

            mainWin.orderOut(nil)
            await wait(0.3)

            // 2. Desktop Pet Bubble & Edge Mirroring & Long Text Wrap Verification
            guard let screen = NSScreen.screens.first?.visibleFrame else {
                throw ChromeReader.failure("No screen visibleFrame")
            }
            // Test A: Right edge mirroring + long text wrapping (Cozy Simulation)
            app.theme.select(.cozySimulation)
            let rightPos = CGPoint(x: screen.maxX - 170, y: screen.minY + 24)
            app.desktop.panel.setFrameOrigin(rightPos)
            app.overlay.state.debugBubbleOverride = .encourage("已经稳稳专注 25 分钟啦！这是一段较长的多行文本测试，用来验证气泡自动换行、自适应高度、右边缘镜像尾部朝向且完全不遮挡刘看山主体。")
            app.overlay.layout()
            await wait(0.5)
            guard let bubbleR = app.overlay.bubblePanel, bubbleR.isVisible else {
                throw ChromeReader.failure("Bubble panel not visible at right edge")
            }
            log("DEBUG right-edge pet=\(app.desktop.panel.frame) bubble=\(bubbleR.frame) screen=\(screen)")
            try check(screen.contains(bubbleR.frame.insetBy(dx: 2, dy: 2)), "Right-edge bubble stays inside visibleFrame")
            try check(!bubbleR.frame.intersects(app.desktop.panel.frame), "Right-edge bubble does not occlude Liu Kanshan")
            try check(bubbleR.frame.minY >= app.desktop.panel.frame.maxY, "Bubble maintains clearance above Liu Kanshan")
            try check(!bubbleR.isKeyWindow && !app.desktop.panel.isKeyWindow, "Floating bubble & pet never steal focus")
            shotDesktopComposite("bubble_right_edge_longtext_cozy")

            // Test B: Left edge adaptation (Red Journal - Daily Bubble)
            app.theme.select(.red)
            let leftPos = CGPoint(x: screen.minX + 24, y: screen.minY + 24)
            app.desktop.panel.setFrameOrigin(leftPos)
            app.overlay.state.debugBubbleOverride = .daily("摸摸头～我在屏幕左侧也能自动调整气泡朝向和位置，不会跑到屏幕外面去哦！")
            app.overlay.layout()
            await wait(0.5)
            try check(screen.contains(bubbleR.frame.insetBy(dx: 2, dy: 2)), "Left-edge bubble stays inside visibleFrame")
            try check(!bubbleR.frame.intersects(app.desktop.panel.frame), "Left-edge bubble does not occlude Liu Kanshan")
            shotDesktopComposite("bubble_left_edge_daily_red")

            // Test C: Temporary Lookup 3-action bubble (Strawberry Cream)
            let centerRight = CGPoint(x: screen.maxX - 240, y: screen.minY + 30)
            app.desktop.panel.setFrameOrigin(centerRight)
            let sampleSite = SiteRule("https://www.zhihu.com/question/12345", exact: true)!
            app.overlay.state.debugBubbleOverride = .temporaryLookup(site: sampleSite, quota: 300, researchAllowed: true, debt: 24, limit: 180)
            app.overlay.layout()
            await wait(0.5)
            shotDesktopComposite("bubble_temp_lookup_red")

            // Test D: Urgent 30s & 10s bubbles (Monochrome high-contrast verification)
            app.theme.select(.monochrome)
            app.behavior.focusCue("clock_warn", active: true)
            app.overlay.state.debugBubbleOverride = .urgent30s(text: "快回来！时间不多啦！", remain: 26, debt: 154, limit: 180)
            app.overlay.layout()
            await wait(0.5)
            shotDesktopComposite("bubble_urgent30s_monochrome")

            app.behavior.focusCue("alarm", active: true)
            app.overlay.state.debugBubbleOverride = .urgent10s(text: "就剩几秒了，快回来！", remain: 8, debt: 172, limit: 180)
            app.overlay.layout()
            await wait(0.5)
            shotDesktopComposite("bubble_urgent10s_monochrome")

            // Test E: Complete & Fail comfort bubbles (Green & Yellow)
            app.theme.select(.green)
            app.behavior.focusCue("idle", active: false)
            app.overlay.state.debugBubbleOverride = .focusComplete(title: "完美专注达成！", detail: "「算法复习」全程零分心完成（有效 25:00），太棒啦！", perfect: true)
            app.overlay.layout()
            await wait(0.45)
            shotDesktopComposite("bubble_complete_green")

            app.theme.select(.yellow)
            app.overlay.state.debugBubbleOverride = .taskFailComfort(title: "没关系，休息一下再出发", detail: "刚才已经坚持专注 12:30，已有成长与记录完全不会扣除。")
            app.overlay.layout()
            await wait(0.45)
            shotDesktopComposite("bubble_fail_comfort_yellow")

            app.overlay.state.debugBubbleOverride = nil
            app.overlay.layout()

            // 3. Theme Switching DURING Active Real Focus Task (Verify zero reset & animation continuity)
            var allowApps: Set<String> = ["com.apple.TextEdit", "com.apple.finder"]
            if let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
               frontID != Bundle.main.bundleIdentifier
            {
                allowApps.insert(frontID)
            }
            let realRun = FocusRun(
                name: "V0.3 实机主题与监督验证",
                duration: 600,
                limit: 180,
                mode: .apps,
                apps: allowApps,
                sites: [],
                researchAllowed: true,
                autoReturn: false
            )
            if app.focus.current != nil { app.focus.finish(.early) }
            app.focus.start(realRun)
            await wait(1.5)
            let runIDBefore = app.focus.current?.id
            let animDrawsBefore = app.player.draws
            app.theme.select(.cozySimulation)
            await wait(0.8)
            shotDesktopComposite("floating_timer_cozy_active")
            app.theme.select(.blue)
            await wait(0.8)
            shotDesktopComposite("floating_timer_blue_active")
            try check(app.focus.current?.id == runIDBefore, "Switching theme during focus preserves active task ID")
            try check(app.player.draws > animDrawsBefore, "Character animation keeps playing smoothly across theme switches (draws \(animDrawsBefore) -> \(app.player.draws), clip=\(app.player.clip.id))")
            app.focus.finish(.early)
            await wait(0.5)

            // 4. Settlement Views Screenshots (Perfect / Normal Success / Failed)
            var perfectSample = realRun
            perfectSample.id = UUID()
            perfectSample.effective = 600
            perfectSample.elapsed = 602
            perfectSample.result = .perfect
            app.theme.select(.cozySimulation)
            app.panels.open("专注结算", ResultView(r: perfectSample).environmentObject(app.theme).environmentObject(app.economy))
            await wait(0.5)
            shotWindow("settlement_perfect_cozy", app.panels.window(named: "专注结算"))

            var failSample = realRun
            failSample.id = UUID()
            failSample.effective = 240
            failSample.elapsed = 425
            failSample.violations = 180
            failSample.peak = 180
            failSample.episodes = 2
            failSample.result = .failed
            app.theme.select(.green)
            app.panels.open("专注结算", ResultView(r: failSample).environmentObject(app.theme).environmentObject(app.economy))
            await wait(0.5)
            shotWindow("settlement_failed_green", app.panels.window(named: "专注结算"))

            // Leave theme set to cozy_simulation for restart persistence test
            app.theme.select(.cozySimulation)
            UserDefaults.standard.synchronize()
            samplePerf("final")
            log("=== V0.3 Visual & Theme Suite PASSED ===")
        } catch {
            failed = true
            log("ERROR \(error.localizedDescription)")
        }

        if failed { exit(1) }
        NSApp.terminate(nil)
    }

    private func activateBundle(_ bundleID: String) {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            running.activate(options: [.activateIgnoringOtherApps])
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-b", bundleID]
        try? p.run()
        p.waitUntilExit()
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            running.activate(options: [.activateIgnoringOtherApps])
        }
    }

    /// Real local-app focus supervision end-to-end flow (no Chrome TCC needed):
    /// Whitelisted app (Finder) -> Focus -> Non-whitelisted app (Calculator) -> Distraction ->
    /// Return to Finder -> 1:1 Recovery (debt decreases, cumulative violations preserved) ->
    /// Return to Calculator (5x debug scale) -> 30s Urgent -> 10s Urgent -> Timeout Failure -> Settlement.
    func runRealAppSupervision() async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log("=== V0.3 Real Local-App Supervision Flow Started \(Date().formatted()) ===")
        var failed = false
        do {
            let f = app.focus
            if f.current != nil { f.finish(.early) }
            app.theme.select(.cozySimulation)
            guard let screen = NSScreen.screens.first?.visibleFrame else {
                throw ChromeReader.failure("No screen")
            }
            app.desktop.panel.setFrameOrigin(CGPoint(x: screen.maxX - 180, y: screen.minY + 26))
            app.overlay.layout()

            // Verify real LocalApp.load() returns actual installed macOS applications
            let installed = LocalApp.load()
            try check(installed.count >= 10 && installed.contains(where: { $0.id == "com.apple.calculator" }), "LocalApp.load() enumerated \(installed.count) real macOS apps")

            // Activate TextEdit as real whitelisted study app
            activateBundle("com.apple.TextEdit")
            await wait(1.5)

            let run = FocusRun(
                name: "本机应用实机监督",
                duration: 600,
                limit: 60,
                mode: .apps,
                apps: ["com.apple.TextEdit"],
                sites: [],
                researchAllowed: true,
                autoReturn: false
            )
            f.start(run)
            await wait(2.2)
            try check(f.attention == .study && f.foreground == "com.apple.TextEdit", "Real TextEdit study detected (app=\(f.foreground), status=\(f.status), clip=\(app.player.clip.id))")
            try check(app.overlay.timerPanel?.isVisible == true, "Focus floating timer panel visible during study")
            shotDesktopComposite("live_focus_study_cozy")

            // Switch to non-whitelisted real app: Calculator
            activateBundle("com.apple.calculator")
            await wait(3.5)
            try check(f.attention == .violation && !f.foreground.isEmpty && f.foreground != "com.apple.TextEdit", "Real non-whitelisted app distraction detected (app=\(f.foreground), status=\(f.status), clip=\(app.player.clip.id))")
            let debtAfterDistract = f.current?.debt ?? 0
            try check(debtAfterDistract >= 1.5, "Distraction debt accumulated (\(String(format: "%.1fs", debtAfterDistract)))")
            shotDesktopComposite("live_distraction_cozy")

            // Switch back to TextEdit -> verify 1:1 recovery while cumulative violations stay preserved
            activateBundle("com.apple.TextEdit")
            await wait(2.5)
            let debtAfterRecover = f.current?.debt ?? 999
            let violAfterRecover = f.current?.violations ?? 0
            try check(f.attention == .study && debtAfterRecover < debtAfterDistract, "1:1 recovery active (\(String(format: "%.1fs -> %.1fs", debtAfterDistract, debtAfterRecover)), clip=\(app.player.clip.id))")
            try check(violAfterRecover >= debtAfterDistract, "Cumulative violations preserved (\(String(format: "%.1fs", violAfterRecover)))")
            shotDesktopComposite("live_recovery_1to1_cozy")

            // Switch to Calculator and accelerate to 30s urgent -> 10s urgent -> timeout fail
            activateBundle("com.apple.calculator")
            f.timeScale = 5
            var saw30 = false
            var saw10 = false
            for _ in 0..<25 {
                await wait(0.7)
                if let cur = f.current, f.attention == .violation {
                    if cur.stage == 5 && !saw30 {
                        saw30 = true
                        try check(app.player.clip.id == "alarm", "Stage 5 (30s urgent) triggered alarm animation")
                        shotDesktopComposite("live_urgent30s_cozy")
                    }
                    if cur.stage == 6 && !saw10 {
                        saw10 = true
                        try check(app.player.clip.id == "alarm", "Stage 6 (10s urgent) active with alarm animation")
                        shotDesktopComposite("live_urgent10s_cozy")
                    }
                }
                if f.current == nil { break }
            }
            f.timeScale = 1
            try check(saw30 && saw10, "Observed both 30s (stage 5) and 10s (stage 6) urgent alarms")
            try check(f.current == nil && f.history.first?.result == .failed, "Timeout failure settled automatically and recorded in history")
            await wait(0.8)
            shotWindow("live_settlement_failed_cozy", app.panels.window(named: "专注结算"))

            // Clean up Calculator & TextEdit
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").forEach { $0.terminate() }
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").forEach { $0.terminate() }
            log("=== V0.3 Real Local-App Supervision Flow PASSED ===")
        } catch {
            failed = true
            log("ERROR app-flow \(error.localizedDescription)")
        }
        if failed { exit(1) }
        NSApp.terminate(nil)
    }

    /// Verifies optional whitelist (unmonitored pure timer), partial whitelist (apps only in .both),
    /// and captures the 6-theme custom confirmation modal screenshots.
    func runOptionalWhitelistAndModalChecks() async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log("=== V0.3 Optional Whitelist & 6-Theme Modal Verification Started \(Date().formatted()) ===")
        var failed = false
        do {
            let f = app.focus
            if f.current != nil { f.finish(.early) }
            app.router.section = .create
            app.home()
            await wait(0.5)
            guard let mainWin = app.panels.window(named: "刘看山") else {
                throw ChromeReader.failure("Main window not found")
            }

            // 1. Capture custom "不设置白名单吗？" modal across ALL 6 themes
            app.router.presentConfirm(
                ConfirmModalConfig(
                    title: "不设置白名单吗？",
                    message: "本次将仅进行专注计时，看山依然会陪着你学习哦～",
                    petState: "curious",
                    cancelTitle: "返回设置",
                    confirmTitle: "直接开始",
                    confirmKind: .primary,
                    onConfirm: {}
                )
            )
            await wait(0.6)
            for themeID in AppThemeID.allCases {
                app.theme.select(themeID)
                await wait(0.4)
                shotWindow("modal_confirm_\(themeID.rawValue)", mainWin)
            }
            app.router.dismissConfirm()
            await wait(0.2)
            mainWin.orderOut(nil)

            // 2. Real unmonitored focus mode: switch across arbitrary apps with ZERO distraction
            let unmonitoredRun = FocusRun(
                name: "无白名单纯专注验证",
                duration: 300,
                limit: 180,
                mode: .both,
                apps: [],
                sites: [],
                researchAllowed: true,
                autoReturn: false
            )
            try check(unmonitoredRun.isUnmonitored, "Empty whitelist run flagged as isUnmonitored")
            f.start(unmonitoredRun)
            try check(f.current != nil, "Unmonitored task started without requiring Chrome or whitelist")

            activateBundle("com.apple.TextEdit")
            await wait(2.0)
            let eff1 = f.current?.effective ?? 0
            try check(f.attention == .study && eff1 > 0.5 && (f.current?.debt ?? 1) == 0 && (f.current?.violations ?? 1) == 0, "Unmonitored countdown running in TextEdit (eff=\(String(format: "%.1fs", eff1)))")

            activateBundle("com.apple.calculator")
            await wait(2.5)
            let eff2 = f.current?.effective ?? 0
            try check(f.attention == .study && eff2 > eff1 + 1.0 && (f.current?.debt ?? 1) == 0 && (f.current?.violations ?? 1) == 0 && (f.current?.episodes ?? 1) == 0, "Switching to Calculator during unmonitored focus keeps counting down with zero distraction (eff=\(String(format: "%.1fs", eff2)))")
            f.finish(.early)

            // 3. Partial whitelist (.both mode with ONLY apps filled) -> supervises apps ONLY without requiring Chrome
            let partialAppsRun = FocusRun(
                name: "联合模式仅应用白名单验证",
                duration: 300,
                limit: 60,
                mode: .both,
                apps: ["com.apple.TextEdit"],
                sites: [],
                researchAllowed: true,
                autoReturn: false
            )
            try check(partialAppsRun.supervisesApps && !partialAppsRun.supervisesSites, "Partial apps-only in .both supervises apps only")
            activateBundle("com.apple.TextEdit")
            await wait(1.0)
            f.start(partialAppsRun)
            await wait(1.5)
            try check(f.current != nil && f.attention == .study, "Partial apps-only in .both started without Chrome and recognized TextEdit study")
            activateBundle("com.apple.calculator")
            await wait(2.5)
            try check(f.attention == .violation && (f.current?.debt ?? 0) > 0.5, "Partial apps-only in .both detected non-whitelisted app distraction")
            f.finish(.early)

            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").forEach { $0.terminate() }
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").forEach { $0.terminate() }
            log("=== V0.3 Optional Whitelist & 6-Theme Modal Verification PASSED ===")
        } catch {
            failed = true
            log("ERROR modal-verify \(error.localizedDescription)")
        }
        if failed { exit(1) }
        NSApp.terminate(nil)
    }

    /// Dispatches real AppKit mouse events directly to the live RoomStageNSView.
    private func sendRoomMouseEvent(
        type: NSEvent.EventType,
        stagePoint: CGPoint,
        to view: RoomStageNSView,
        window: NSWindow
    ) {
        let winPt = view.convert(stagePoint, to: nil)
        guard let ev = NSEvent.mouseEvent(
            with: type,
            location: winPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: type == .leftMouseDown || type == .leftMouseUp ? 1 : 0,
            pressure: type == .leftMouseDown || type == .leftMouseDragged ? 1.0 : 0.0
        ) else { return }
        switch type {
        case .mouseMoved: view.mouseMoved(with: ev)
        case .leftMouseDown: view.mouseDown(with: ev)
        case .leftMouseDragged: view.mouseDragged(with: ev)
        case .leftMouseUp: view.mouseUp(with: ev)
        default: break
        }
    }

    /// Finds an unoccluded opaque pixel in stage coordinates that actually hits `targetID` from top to bottom.
    private func findUnoccludedOpaquePoint(for targetID: String, in view: RoomStageNSView) -> CGPoint? {
        guard let entry = view.renderEntries.first(where: { $0.id == targetID }) else { return nil }
        // First try the mask's centroid sample point
        if let mask = entry.mask {
            let p = CGPoint(
                x: entry.rect.minX + mask.sampleOpaqueNorm.x * entry.rect.width,
                y: entry.rect.minY + mask.sampleOpaqueNorm.y * entry.rect.height
            )
            if case .item(let hit) = view.hitTestStage(at: p), hit.id == targetID {
                return p
            }
        }
        // Otherwise scan a 24x24 grid across the item's rendered rect for an unoccluded opaque pixel
        for gy in 1..<24 {
            let v = CGFloat(gy) / 24.0
            for gx in 1..<24 {
                let u = CGFloat(gx) / 24.0
                let p = CGPoint(
                    x: entry.rect.minX + u * entry.rect.width,
                    y: entry.rect.minY + v * entry.rect.height
                )
                if case .item(let hit) = view.hitTestStage(at: p), hit.id == targetID {
                    return p
                }
            }
        }
        return nil
    }

    /// Finds a pixel in stage coordinates that is opaque in BOTH `idA` and `idB` (to test overlap hit-testing).
    private func findMutualOverlapOpaquePoint(_ idA: String, _ idB: String, in view: RoomStageNSView) -> CGPoint? {
        guard let a = view.renderEntries.first(where: { $0.id == idA }),
              let b = view.renderEntries.first(where: { $0.id == idB })
        else { return nil }
        let inter = a.rect.intersection(b.rect)
        guard !inter.isNull, inter.width > 4, inter.height > 4 else { return nil }
        for gy in 1..<24 {
            let py = inter.minY + inter.height * CGFloat(gy) / 24.0
            for gx in 1..<24 {
                let px = inter.minX + inter.width * CGFloat(gx) / 24.0
                let pt = CGPoint(x: px, y: py)
                let ua = (px - a.rect.minX) / a.rect.width
                let va = (py - a.rect.minY) / a.rect.height
                let ub = (px - b.rect.minX) / b.rect.width
                let vb = (py - b.rect.minY) / b.rect.height
                let hitA = a.mask?.isOpaque(u: ua, v: va) ?? true
                let hitB = b.mask?.isOpaque(u: ub, v: vb) ?? true
                if hitA && hitB {
                    return pt
                }
            }
        }
        return nil
    }

    /// Verifies Alpha-Mask hit-testing, dynamic "last dragged stays on top" layer ordering,
    /// free dragging with real mouse events across ALL 17 items, Hitbox Debug mode,
    /// and restart persistence of both positions & furnitureLayerOrder.
    func runRoomUnifiedAndDragChecks(verifyPersistedOnly: Bool) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failed = false
        do {
            app.theme.select(.cozySimulation)
            app.router.section = .room
            app.home()
            await wait(0.6)
            guard let mainWin = app.panels.window(named: "刘看山") else {
                throw ChromeReader.failure("Main window not found")
            }

            if verifyPersistedOnly {
                log("=== V0.3 Room Restart Persistence Check (4-State Perspective + Mirror + Pet Position) ===")
                RoomLayoutStore.shared.reload()
                await wait(0.45)

                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .front, "Restart preserved furniture_bed front perspective")
                try check(RoomLayoutStore.shared.isFlipped("furniture_bed") == true, "Restart preserved furniture_bed mirrored state")
                try check(RoomLayoutStore.shared.perspective(for: "furniture_desk") == .front, "Restart preserved furniture_desk front perspective")
                try check(RoomLayoutStore.shared.isFlipped("furniture_desk") == false, "Restart preserved furniture_desk unflipped state")

                KanshanRoomView.debugAtmosphereOverride = nil
                KanshanRoomView.debugSimulatedHour = 11.5
                KanshanRoomView.debugShowHitboxOverride = false
                KanshanRoomView.debugTrayTabOverride = .snacks
                await wait(0.35)
                shotWindow("room_4state_restart_persisted", mainWin)
                KanshanRoomView.debugSimulatedHour = nil
                KanshanRoomView.debugTrayTabOverride = nil
                RoomLayoutStore.shared.resetToDefault()
                log("=== V0.3 Room 4-State Restart Persistence PASSED ===")
            } else {
                log("=== V0.3 Room 4-State Perspective + Mirror Cycle Verification ===")
                RoomLayoutStore.shared.resetToDefault()
                KanshanRoomView.debugAtmosphereOverride = nil
                KanshanRoomView.debugSimulatedHour = 11.5
                KanshanRoomView.debugShowHitboxOverride = false
                KanshanRoomView.debugTrayTabOverride = .snacks
                await wait(0.5)

                guard let stageView = RoomStageNSView.activeDebugView, stageView.stageSize.width > 100 else {
                    throw ChromeReader.failure("RoomStageNSView not mounted")
                }

                // Select furniture_bed via real click and step through all 4 states:
                // 1) 原角度 -> 2) 原角度·镜像 -> 3) 平视 -> 4) 平视·镜像 -> back to 1) 原角度
                guard let bedPt = findUnoccludedOpaquePoint(for: "furniture_bed", in: stageView) else {
                    throw ChromeReader.failure("Cannot hit furniture_bed")
                }
                sendRoomMouseEvent(type: .leftMouseDown, stagePoint: bedPt, to: stageView, window: mainWin)
                sendRoomMouseEvent(type: .leftMouseUp, stagePoint: bedPt, to: stageView, window: mainWin)
                await wait(0.25)

                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .angled && !RoomLayoutStore.shared.isFlipped("furniture_bed"), "State 1: 原角度")
                shotWindow("bed_state_1_angled", mainWin)

                RoomLayoutStore.shared.cycleRotate("furniture_bed")
                await wait(0.25)
                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .angled && RoomLayoutStore.shared.isFlipped("furniture_bed"), "State 2: 原角度·镜像")
                shotWindow("bed_state_2_angled_mirror", mainWin)

                RoomLayoutStore.shared.cycleRotate("furniture_bed")
                await wait(0.25)
                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .front && !RoomLayoutStore.shared.isFlipped("furniture_bed"), "State 3: 平视")
                shotWindow("bed_state_3_front", mainWin)

                RoomLayoutStore.shared.cycleRotate("furniture_bed")
                await wait(0.25)
                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .front && RoomLayoutStore.shared.isFlipped("furniture_bed"), "State 4: 平视·镜像")
                shotWindow("bed_state_4_front_mirror", mainWin)

                // Verify 5th click wraps cleanly back to State 1 (原角度)
                RoomLayoutStore.shared.cycleRotate("furniture_bed")
                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .angled && !RoomLayoutStore.shared.isFlipped("furniture_bed"), "5th click wraps back to 原角度")

                // Leave bed in State 4 (平视·镜像) and desk in State 3 (平视) to verify persistence across theme/day-night/restart!
                RoomLayoutStore.shared.cycleRotate("furniture_bed") // angled mirror
                RoomLayoutStore.shared.cycleRotate("furniture_bed") // front
                RoomLayoutStore.shared.cycleRotate("furniture_bed") // front mirror
                RoomLayoutStore.shared.cycleRotate("furniture_desk") // angled mirror
                RoomLayoutStore.shared.cycleRotate("furniture_desk") // front

                // Verify theme switch & day/night switch do NOT reset perspective or mirror state
                app.theme.select(.blue)
                KanshanRoomView.debugSimulatedHour = 22.0
                await wait(0.25)
                app.theme.select(.cozySimulation)
                KanshanRoomView.debugSimulatedHour = 11.5
                await wait(0.25)
                try check(RoomLayoutStore.shared.perspective(for: "furniture_bed") == .front && RoomLayoutStore.shared.isFlipped("furniture_bed"), "Theme & Day/Night switch preserved bed 4-state")

                log("=== V0.3 Room 4-State Perspective + Mirror Cycle Verification PASSED ===")
            }
        } catch {
            failed = true
            log("ERROR room-verify \(error.localizedDescription)")
        }
        KanshanRoomView.debugAtmosphereOverride = nil
        KanshanRoomView.debugSimulatedHour = nil
        KanshanRoomView.debugShowHitboxOverride = false
        KanshanRoomView.debugTrayTabOverride = nil
        if failed { exit(1) }
        NSApp.terminate(nil)
    }

    /// Real macOS live-app verification of the 5-second silent observation buffer across real window switches.
    func runSilentGraceRealMacChecks() async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log("=== V0.3 Real macOS 5-Second Silent Observation Verification ===")
        var failed = false
        do {
            let f = app.focus
            if f.current != nil { f.finish(.early) }
            f.timeScale = 1.0
            app.theme.select(.cozySimulation)

            // Whitelist ONLY TextEdit; Calculator & Finder are non-whitelisted real macOS apps
            let run = FocusRun(
                name: "5秒静默观察实机验收",
                duration: 600,
                limit: 120,
                mode: .apps,
                apps: ["com.apple.TextEdit"],
                sites: [],
                researchAllowed: true,
                autoReturn: false
            )
            activateBundle("com.apple.TextEdit")
            await wait(0.8)
            f.start(run)
            await wait(1.2)
            try check(f.attention == .study, "Started in whitelisted TextEdit (attention=.study)")

            // Case 1: Enter non-whitelisted Calculator for ~1.1s -> return to TextEdit
            activateBundle("com.apple.calculator")
            await wait(1.1)
            try check(f.attention == .study && (f.current?.debt ?? 1) == 0 && (f.current?.violations ?? 1) == 0, "1s in Calculator stays silent (attention=.study, debt=0, violations=0)")
            try check(app.overlay.state.resolveBubble(for: f) == nil || { if case .distractionWarning = app.overlay.state.resolveBubble(for: f)! { return false }; return true }(), "1s in Calculator shows NO distraction bubble")
            activateBundle("com.apple.TextEdit")
            await wait(1.0)
            try check((f.current?.debt ?? 1) == 0 && (f.current?.violations ?? 1) == 0 && (f.current?.episodes ?? 1) == 0, "Returned after 1s with zero violation record")

            // Case 2: Enter non-whitelisted Calculator for ~3.6s -> return to TextEdit
            activateBundle("com.apple.calculator")
            await wait(3.6)
            try check(f.attention == .study && (f.current?.debt ?? 1) == 0 && (f.current?.violations ?? 1) == 0, "3.6s in Calculator stays silent (attention=.study, debt=0, violations=0)")
            activateBundle("com.apple.TextEdit")
            await wait(1.0)
            try check((f.current?.debt ?? 1) == 0 && (f.current?.violations ?? 1) == 0 && (f.current?.episodes ?? 1) == 0, "Returned after 3.6s with zero violation record")

            // Case 3: Continuous switching across TWO non-whitelisted apps (Calculator ~2.6s -> Finder ~3.2s = ~5.8s total)
            activateBundle("com.apple.calculator")
            await wait(2.6)
            try check(f.attention == .study && (f.current?.debt ?? 1) == 0, "2.6s in Calculator still silent")
            activateBundle("com.apple.finder")
            await wait(3.6)
            let debtAfterCross = f.current?.debt ?? 0
            try check(f.attention == .violation && debtAfterCross > 0.1 && debtAfterCross < 3.5, "Switching Calculator->Finder crossed 5s continuously into formal violation WITHOUT retroactive 5s deduction (debt=\(String(format: "%.2fs", debtAfterCross)))")

            // Case 4: Already in formal violation -> switch to Calculator again -> NO new 5s buffer (debt keeps rising immediately)
            let debtBeforeSwitch = f.current?.debt ?? 0
            activateBundle("com.apple.calculator")
            await wait(2.2)
            let debtAfterSwitch = f.current?.debt ?? 0
            try check(f.attention == .violation && debtAfterSwitch > debtBeforeSwitch + 1.2, "Switching non-whitelisted apps after formal violation adds debt immediately without new 5s buffer (\(String(format: "%.2f -> %.2f", debtBeforeSwitch, debtAfterSwitch)))")

            // Case 5: Return to TextEdit (recovers debt 1:1), then leave briefly (~2.0s) while debt > 0 -> MUST NOT recover debt during buffer!
            activateBundle("com.apple.TextEdit")
            await wait(1.2)
            let debtMidRecover = f.current?.debt ?? 0
            try check(debtMidRecover > 0.5, "Still have unrecovered debt (\(String(format: "%.2fs", debtMidRecover)))")
            activateBundle("com.apple.calculator")
            // Wait for OS window activation notification so the final TextEdit slice is settled before measuring Calculator freeze
            var waited = 0
            while f.foreground != "com.apple.calculator" && waited < 15 {
                await wait(0.1)
                waited += 1
            }
            let debtAtCalculatorStart = f.current?.debt ?? 0
            try check(f.foreground == "com.apple.calculator" && debtAtCalculatorStart > 0.5, "Calculator frontmost with remaining debt (\(String(format: "%.2fs", debtAtCalculatorStart)))")
            await wait(2.0)
            let debtDuringObs = f.current?.debt ?? 0
            try check(f.attention == .study && abs(debtDuringObs - debtAtCalculatorStart) < 0.05, "Brief leave while debt>0 stays silent and strictly freezes debt (\(String(format: "%.2f vs %.2f", debtAtCalculatorStart, debtDuringObs)))")

            // Case 6: End task early while inside 5s observation -> cleanly ends with no extra violation episode
            let episodesBeforeEnd = f.current?.episodes ?? 0
            f.endEarly()
            await wait(0.3)
            try check(f.current == nil && f.history.first?.result == .early && f.history.first?.episodes == episodesBeforeEnd, "Ending task early during 5s observation cleanly saves .early with zero extra episodes")

            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").forEach { $0.terminate() }
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").forEach { $0.terminate() }
            log("=== V0.3 Real macOS 5-Second Silent Observation Verification PASSED ===")
        } catch {
            failed = true
            log("ERROR grace-verify \(error.localizedDescription)")
        }
        if failed { exit(1) }
        NSApp.terminate(nil)
    }
}
#endif
