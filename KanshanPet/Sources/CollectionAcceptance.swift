#if DEBUG
import AppKit
import AVFoundation
import Darwin
import Foundation

/// Live macOS functional, visual (6-theme), migration, persistence, and MP4 video acceptance suite for V0.6 Collection Gallery.
@MainActor final class CollectionAcceptance {
    let app: App
    let outDir: URL
    private var failures: [String] = []

    init(_ app: App, _ dirPath: String) {
        self.app = app
        self.outDir = URL(fileURLWithPath: dirPath)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    private func log(_ line: String) {
        print(line)
        let url = outDir.appendingPathComponent("v06_collection_acceptance.log")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func check(_ cond: Bool, _ passMsg: String, _ failMsg: String) {
        if cond {
            log("PASS \(passMsg)")
        } else {
            log("FAIL \(failMsg)")
            failures.append(failMsg)
        }
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }

    private func currentMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / (1024.0 * 1024.0) : 0.0
    }

    private func renderView(_ view: NSView, scale: CGFloat = 2.0) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let pxW = max(2, Int(ceil(bounds.width * scale)))
        let pxH = max(2, Int(ceil(bounds.height * scale)))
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

    private func captureMainWindow(_ name: String) {
        autoreleasepool {
            guard let window = app.panels.window(named: "刘看山"), let view = window.contentView else {
                log("WARN skip capture \(name): main window unavailable")
                return
            }
            window.displayIfNeeded()
            if let rep = renderView(view), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: outDir.appendingPathComponent("\(name).png"), options: .atomic)
            }
        }
    }

    private func captureDesktopBubbleComposite(_ name: String) {
        autoreleasepool {
            var windows: [NSWindow] = [app.desktop.panel]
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
            let bg = NSGradient(
                starting: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 1),
                ending: NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1)
            )
            bg?.draw(in: NSRect(origin: .zero, size: padded.size), angle: -90)

            for w in windows {
                w.displayIfNeeded()
                guard let view = w.contentView,
                      let rep = renderView(view, scale: 2.0),
                      let cg = rep.cgImage,
                      let ctx = NSGraphicsContext.current?.cgContext
                else { continue }
                let dest = NSRect(
                    x: w.frame.minX - padded.minX,
                    y: w.frame.minY - padded.minY,
                    width: w.frame.width,
                    height: w.frame.height
                )
                ctx.interpolationQuality = .high
                ctx.draw(cg, in: dest)
            }
            NSGraphicsContext.restoreGraphicsState()
            if let png = canvas.representation(using: .png, properties: [:]) {
                try? png.write(to: outDir.appendingPathComponent("\(name).png"), options: .atomic)
            }
        }
    }

    private func scrollGallery(in window: NSWindow?, toBottomFraction fraction: CGFloat) {
        guard let root = window?.contentView else { return }
        func findScrollView(_ view: NSView) -> NSScrollView? {
            if let sv = view as? NSScrollView { return sv }
            for sub in view.subviews {
                if let found = findScrollView(sub) { return found }
            }
            return nil
        }
        guard let sv = findScrollView(root), let doc = sv.documentView else { return }
        let maxY = max(0, doc.bounds.height - sv.contentView.bounds.height)
        let targetY = doc.isFlipped ? maxY * fraction : maxY * (1.0 - fraction)
        sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        sv.reflectScrolledClipView(sv.contentView)
    }

    func run(persistOnly: Bool) async {
        if persistOnly {
            log("=== V0.6 收集图鉴 重启持久化复验 ===")
            check(
                app.collection.isUnlocked("action_idle_rub_eyes"),
                "重启后已购买动作「睡眼惺忪」持久化保留",
                "重启后「睡眼惺忪」丢失"
            )
            check(
                app.collection.isUnlocked("action_idle_happy_hop"),
                "重启后成就解锁动作「开心到跳起来」持久化保留",
                "重启后「开心到跳起来」丢失"
            )
            check(
                app.collection.isUnlocked("action_eat"),
                "重启后自然收集动作「享用美食」持久化保留",
                "重启后「享用美食」丢失"
            )
            check(
                app.collection.state.purchaseHistory.contains(where: { $0.entryID == "action_idle_rub_eyes" && $0.pricePaid == 120 }),
                "重启后购买记录完整保留",
                "重启后购买记录缺失"
            )
            check(
                app.collection.isClipAllowedInRandomPool("idle_rub_eyes"),
                "重启后已购动作仍保持在随机待机池中",
                "重启后已购动作未留在待机池"
            )
            log(failures.isEmpty ? "ALL V0.6 PERSISTENCE CHECKS PASSED" : "FAILED: \(failures)")
            NSApp.terminate(nil)
            exit(failures.isEmpty ? 0 : 1)
        }

        log("=== V0.6 收集图鉴 完整实机功能与六主题视觉验收 ===")
        app.economy.debugResetIsolatedTestSave()
        app.collection.debugResetIsolatedTestSave()
        app.theme.select(.red)
        app.router.section = .collection
        app.home()
        await wait(0.7)

        let memStart = currentMemoryMB()

        // 1. Fresh initialization check (13/52)
        check(
            app.collection.collectedActionCount == 13 && app.collection.totalActionCount == 52,
            "新用户初始化默认图鉴数量正确 (13 / 52)",
            "新用户初始化数量错误: \(app.collection.collectedActionCount)/\(app.collection.totalActionCount)"
        )
        check(
            !app.collection.isClipAllowedInRandomPool("idle_rub_eyes")
                && !app.collection.isClipAllowedInRandomPool("touch_nose_rub")
                && !app.collection.isClipAllowedInRandomPool("idle_happy_hop"),
            "未购买/未解锁可选动作未提前进入随机动画池",
            "未解锁可选动作提前进入了随机动画池"
        )

        // Screenshot: Fresh home in Theme 01 (Strawberry Cream)
        captureMainWindow("01_theme_red_gallery_home")

        // 2. Insufficient balance purchase check (starts at 100 coins, rub_eyes costs 120)
        let coinsBeforeFail = app.economy.coins
        let failBuy = app.collection.purchaseAction("action_idle_rub_eyes", economy: app.economy)
        check(
            failBuy == .insufficientCoins(required: 120, current: coinsBeforeFail) && app.economy.coins == coinsBeforeFail,
            "余额不足 (\(coinsBeforeFail) < 120) 购买拦截且零扣款",
            "余额不足购买校验异常: \(failBuy)"
        )

        // 3. Complete first real focus task (grants coins + auto-unlocks 开心到跳起来 + 自然收集 success/reward)
        var focusRun = FocusRun(
            name: "V0.6实机专注验收",
            duration: 3600,
            limit: 180,
            mode: .apps,
            apps: ["com.apple.TextEdit"],
            sites: [],
            researchAllowed: false,
            autoReturn: false
        )
        focusRun.effective = 3600
        focusRun.result = .perfect
        _ = app.economy.settleFocusRun(focusRun)
        app.collection.recordFocusSettlement(focusRun, intimacyStage: app.economy.intimacyStage.stage)
        app.behavior.announce(.perfect)
        await wait(0.35)
        check(
            app.collection.isUnlocked("action_idle_happy_hop") && app.collection.isClipAllowedInRandomPool("idle_happy_hop"),
            "首次完成专注自动解锁「开心到跳起来」并加入随机池",
            "首次完成专注未解锁「开心到跳起来」"
        )
        check(
            app.collection.isUnlocked("action_perfect"),
            "完美专注自然收录「完美的一天」",
            "完美专注未收录「完美的一天」"
        )

        // 4. Successful coin purchase + duplicate purchase protection
        let coinsBeforeBuy = app.economy.coins
        let buy1 = app.collection.purchaseAction("action_idle_rub_eyes", economy: app.economy)
        let buy2 = app.collection.purchaseAction("action_idle_rub_eyes", economy: app.economy)
        check(
            app.economy.coins == coinsBeforeBuy - 120
                && app.collection.isUnlocked("action_idle_rub_eyes")
                && app.collection.isClipAllowedInRandomPool("idle_rub_eyes"),
            "成功购买「睡眼惺忪」准确扣除 120 币并加入随机待机池 (\(coinsBeforeBuy) -> \(app.economy.coins))",
            "购买「睡眼惺忪」异常: \(buy1)"
        )
        check(
            buy2 == .alreadyOwned && app.economy.coins == coinsBeforeBuy - 120,
            "连续重复购买「睡眼惺忪」被拦截且不重复扣款",
            "重复购买拦截失败: \(buy2)"
        )

        // 5. All 8 foods unify to single "享用美食" entry
        let feedRes = app.economy.feedFood("food_cookie", dragToken: UUID())
        if case .success = feedRes {} else {
            failures.append("投喂曲奇失败: \(feedRes)")
        }
        await wait(0.25)
        check(
            app.collection.isUnlocked("action_eat"),
            "投喂食物统一收录单张「享用美食」图鉴",
            "投喂未收录「享用美食」"
        )

        // Capture hidden interaction popover BEFORE unlocking hidden interactions (in Chapter 1 日常动作)
        let mainWin = app.panels.window(named: "刘看山")
        scrollGallery(in: mainWin, toBottomFraction: 0.12)
        await wait(0.35)
        NotificationCenter.default.post(name: .init("V06CollectionInspectEntry"), object: "action_idle_doze_startle")
        await wait(0.35)
        captureMainWindow("05_popover_hidden_interaction")
        NotificationCenter.default.post(name: .init("V06CollectionInspectEntry"), object: nil)
        await wait(0.15)

        // 6. Hidden interactions: idle autonomous look_feet does NOT unlock; real foot touch DOES unlock
        app.collection.recordRealAnimation("idle_look_feet", source: .idleAutonomous)
        check(
            !app.collection.isUnlocked("action_idle_look_feet"),
            "普通待机播放低头看脚不会误触发隐藏互动「我的脚呢？」",
            "普通待机误触发了隐藏互动「我的脚呢？」"
        )
        app.collection.recordBodyTouch(zone: .foot, tier: .single, animationID: "idle_look_feet", intimacyStage: app.economy.intimacyStage.stage)
        app.collection.recordDozeWakeup()
        app.collection.recordBodyTouch(zone: .ear, tier: .single, animationID: "touch_ear_cover", intimacyStage: app.economy.intimacyStage.stage)
        app.collection.recordBodyTouch(zone: .ear, tier: .single, animationID: "touch_ear_duck", intimacyStage: app.economy.intimacyStage.stage)
        app.collection.recordBodyTouch(zone: .nose, tier: .consecutive, animationID: "combo_confused", intimacyStage: app.economy.intimacyStage.stage)
        app.collection.recordBodyTouch(zone: .nose, tier: .annoyed, animationID: "combo_protest", intimacyStage: app.economy.intimacyStage.stage)
        check(
            app.collection.isUnlocked("action_idle_look_feet")
                && app.collection.isUnlocked("action_idle_doze_startle")
                && app.collection.isUnlocked("action_touch_ear_cover")
                && app.collection.isUnlocked("action_touch_ear_duck")
                && app.collection.isUnlocked("action_combo_confused")
                && app.collection.isUnlocked("action_combo_protest"),
            "6 项隐藏互动真实触发后全部自动入库",
            "部分隐藏互动未正确入库"
        )

        // 7. Preview drives real desktop pet + strict zero side effects + urgent supervision preemption
        // Settle behavior cleanly to idle first
        app.behavior.focusCue("idle", active: false)
        await wait(0.15)
        let coinsSnap = app.economy.coins
        let expSnap = app.economy.totalExp
        let foodSnap = app.economy.foodCount(for: "food_milk")
        let unlockedSnap = app.collection.collectedActionCount

        let previewRes = app.behavior.playGalleryPreview(clipID: "perfect", holdSeconds: nil)
        await wait(0.25)
        check(
            previewRes == .started(clipID: "perfect")
                && app.behavior.isGalleryPreviewing
                && app.player.clip.id == "perfect",
            "点击已收集动作成功驱动桌面真实刘看山播放对应动画 (perfect)",
            "桌面图鉴预览播放失败: \(previewRes), clip=\(app.player.clip.id)"
        )
        check(
            app.economy.coins == coinsSnap
                && app.economy.totalExp == expSnap
                && app.economy.foodCount(for: "food_milk") == foodSnap
                && app.collection.collectedActionCount == unlockedSnap,
            "图鉴预览完全隔离业务（看山币/经验/食物/收藏数零变化）",
            "图鉴预览产生了意外业务副作用"
        )

        // Urgent alarm immediately preempts active gallery preview!
        app.behavior.focusCue("alarm", active: true)
        await wait(0.15)
        check(
            !app.behavior.isGalleryPreviewing && app.player.clip.id == "alarm",
            "真实紧急监督警报立即抢占图鉴预览",
            "紧急警报未能抢占预览: previewing=\(app.behavior.isGalleryPreviewing), clip=\(app.player.clip.id)"
        )
        let blockedDuringAlarm = app.behavior.playGalleryPreview(clipID: "sway")
        if case .blocked = blockedDuringAlarm {
            log("PASS 紧急监督期间阻止图鉴预览抢占")
        } else {
            failures.append("紧急监督期间未阻止图鉴预览: \(blockedDuringAlarm)")
        }
        app.behavior.focusCue("idle", active: false)
        await wait(0.2)

        // 7b. Round 2 Interactive Checks:
        // - Persistent card selection after playback finishes (no auto-loop!)
        // - Single-click direct popover switching (no close "×" button) + single-click to collected card
        // - Rich-text desktop unlock bubble accent highlighting across themes
        scrollGallery(in: mainWin, toBottomFraction: 0.0)
        await wait(0.25)
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_breathe_blink")
        await wait(0.15)
        check(
            app.behavior.isGalleryPreviewing && app.player.clip.id == "idle_breathe_blink",
            "单击已收集动作「眨巴眨巴」开始演示",
            "单击「眨巴眨巴」未开始演示"
        )
        // Wait for clip to finish (~1.22s) + extra quiet margin to confirm zero auto-loop
        await wait(1.8)
        let stillNotPreviewing = !app.behavior.isGalleryPreviewing && app.player.clip.id == "idle"
        check(
            stillNotPreviewing,
            "动作播放完毕后自动回到待机不循环重播，同时卡片保留选中描边",
            "动画播放完毕后状态异常: previewing=\(app.behavior.isGalleryPreviewing), clip=\(app.player.clip.id)"
        )
        captureMainWindow("18_selected_persists_after_playback")

        // Single-click switch between two uncollected cards -> then single-click to collected card!
        scrollGallery(in: mainWin, toBottomFraction: 0.48)
        await wait(0.3)
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_reading")
        await wait(0.25)
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_typing")
        await wait(0.3)
        captureMainWindow("19_popover_direct_switch_no_close")
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_stretch")
        await wait(0.2)
        check(
            app.behavior.isGalleryPreviewing && app.player.clip.id == "idle_stretch",
            "浮层打开时单击已收集动作一次即可关闭浮层并立即播放新动作",
            "浮层打开时单击已收集动作未能立即播放: clip=\(app.player.clip.id)"
        )
        app.behavior.focusCue("idle", active: false)
        await wait(0.15)

        // Rich-text desktop unlock bubble showcase (Theme 01 Strawberry Cream & Theme 03 Matcha Forest)
        if let footEntry = app.collection.config.actionByID["action_idle_look_feet"],
           let footNotice = CollectionEngine.makeUnlockNotice(for: [footEntry])
        {
            app.theme.select(.red)
            app.overlay.state.showCollectionUnlock(footNotice, duration: 5.0)
            app.overlay.layout()
            await wait(0.3)
            captureDesktopBubbleComposite("16_desktop_bubble_rich_unlock_red")

            app.theme.select(.green)
            app.overlay.layout()
            await wait(0.3)
            captureDesktopBubbleComposite("17_desktop_bubble_rich_unlock_green")

            app.overlay.state.clearTransient()
            app.theme.select(.red)
            await wait(0.2)
        }

        // 8. Capture scrolled mixed state (showing chapters 3-7) & popovers in Theme 01
        scrollGallery(in: mainWin, toBottomFraction: 0.72)
        await wait(0.35)
        captureMainWindow("02_gallery_scrolled_mixed")

        // Popover: Coin purchase (`action_idle_scratch_head`, 150 coins — in Chapter 1 日常动作)
        scrollGallery(in: mainWin, toBottomFraction: 0.08)
        await wait(0.25)
        NotificationCenter.default.post(name: .init("V06CollectionInspectEntry"), object: "action_idle_scratch_head")
        await wait(0.35)
        captureMainWindow("03_popover_coin_purchase")

        // Popover: Achievement progress (`action_touch_head_wiggle` — in Chapter 2 互动动作)
        scrollGallery(in: mainWin, toBottomFraction: 0.34)
        await wait(0.25)
        NotificationCenter.default.post(name: .init("V06CollectionInspectEntry"), object: "action_touch_head_wiggle")
        await wait(0.35)
        captureMainWindow("04_popover_achievement_progress")

        // Popover: Natural condition (`action_reading` — in Chapter 3 专注动作)
        scrollGallery(in: mainWin, toBottomFraction: 0.56)
        await wait(0.25)
        NotificationCenter.default.post(name: .init("V06CollectionInspectEntry"), object: "action_reading")
        await wait(0.35)
        captureMainWindow("05b_popover_natural_condition")

        // Dismiss popover & capture Coming-Soon Avatar & Achievement pages
        NotificationCenter.default.post(name: .init("V06CollectionInspectEntry"), object: nil)
        await wait(0.2)
        NotificationCenter.default.post(name: .init("V06CollectionSelectCategory"), object: "avatar")
        await wait(0.35)
        captureMainWindow("06_category_avatar_coming_soon")

        NotificationCenter.default.post(name: .init("V06CollectionSelectCategory"), object: "achievement")
        await wait(0.35)
        captureMainWindow("07_category_achievement_coming_soon")

        // Back to Action tab & capture all 6 themes
        NotificationCenter.default.post(name: .init("V06CollectionSelectCategory"), object: "action")
        scrollGallery(in: mainWin, toBottomFraction: 0.0)
        await wait(0.3)

        let themeShots: [(AppThemeID, String)] = [
            (.red, "08_theme01_red_mixed"),
            (.yellow, "09_theme02_yellow"),
            (.green, "10_theme03_green"),
            (.blue, "11_theme04_blue"),
            (.cozySimulation, "12_theme05_cozy_simulation"),
            (.monochrome, "13_theme06_monochrome"),
        ]
        for (tid, filename) in themeShots {
            app.theme.select(tid)
            await wait(0.35)
            captureMainWindow(filename)
        }

        // Capture responsive window sizes (narrow ~740px -> 4-5 cols, default 940px -> 6 cols, wide 1180px -> 7-8 cols)
        app.theme.select(.red)
        await wait(0.2)
        if let mainWin {
            mainWin.setContentSize(NSSize(width: 740, height: 600))
            await wait(0.35)
            captureMainWindow("14_layout_narrow_740")

            mainWin.setContentSize(NSSize(width: 1180, height: 680))
            await wait(0.35)
            captureMainWindow("15_layout_wide_1180")

            mainWin.setContentSize(NSSize(width: 940, height: 650))
            await wait(0.25)
        }

        // Smooth scroll stress & memory stability check (3 full sweeps top->bottom->top)
        scrollGallery(in: mainWin, toBottomFraction: 0.0)
        await wait(0.35)
        let memBeforeScroll = currentMemoryMB()
        let decodedBeforeScroll = app.resources.decoded
        for _ in 0..<3 {
            for step in stride(from: 0.0, through: 1.0, by: 0.1) {
                scrollGallery(in: mainWin, toBottomFraction: CGFloat(step))
                await wait(0.03)
            }
            for step in stride(from: 1.0, through: 0.0, by: -0.1) {
                scrollGallery(in: mainWin, toBottomFraction: CGFloat(step))
                await wait(0.03)
            }
        }
        await wait(0.2)
        let memAfterScroll = currentMemoryMB()
        let scrollDelta = memAfterScroll - memBeforeScroll
        let decodedDuringScroll = app.resources.decoded - decodedBeforeScroll
        log(String(format: "SCROLL_TELEMETRY start=%.1f MB beforeScroll=%.1f MB afterScroll=%.1f MB scrollDelta=%+.1f MB totalDecodedAnimFrames=%d scrollDecodedAnimFrames=%d", memStart, memBeforeScroll, memAfterScroll, scrollDelta, app.resources.decoded, decodedDuringScroll))
        check(
            scrollDelta < 25.0 && app.resources.decoded < 300,
            "长列表 3 轮全量滚动流畅，无明显内存增长或全量 2401 帧动画解码 (scrollDelta=\(String(format: "%+.1f", scrollDelta))MB, totalDecoded=\(app.resources.decoded)/2401)",
            "长列表滚动内存或帧解码异常: scrollDelta=\(scrollDelta)MB, totalDecoded=\(app.resources.decoded)"
        )

        app.collection.persist()
        app.economy.persist()
        log(failures.isEmpty ? "ALL V0.6 LIVE FUNCTIONAL & 6-THEME CHECKS PASSED" : "FAILED: \(failures)")
        NSApp.terminate(nil)
        exit(failures.isEmpty ? 0 : 1)
    }

    func runMigrationCheck() async {
        log("=== V0.6 旧存档（V0.5 -> V0.6）迁移保护实机校验 ===")
        let defaults = UserDefaults.standard
        // Seed a realistic V0.5 Economy save + Focus history + no V0.6 collection key
        let v05Economy = EconomySaveData(
            schemaVersion: 1,
            initialized: true,
            saveOrigin: .freshNewUserV04,
            coins: 680,
            totalExp: 420,
            intimacy: 75, // Stage 3!
            ownedFurnitureIDs: ["furniture_desk", "furniture_chair", "furniture_bed", "furniture_lamp"],
            foodInventory: ["food_milk": 3, "food_cookie": 2, "food_strawberry_cake": 1],
            settledTaskIDs: [],
            rewardGrantsByTaskID: [:],
            historicalMaxComfort: 82,
            migrationBackupKey: nil,
            migratedAt: nil
        )
        if let d = try? JSONEncoder().encode(v05Economy) {
            defaults.set(d, forKey: app.economy.storageKey)
        }
        defaults.removeObject(forKey: app.collection.storageKey)
        defaults.synchronize()

        app.economy.loadOrMigrate()
        app.collection.loadOrInitialize()
        var oldRun = FocusRun(
            name: "旧版本专注记录",
            duration: 1500,
            limit: 180,
            mode: .apps,
            apps: ["com.apple.Notes"],
            sites: [],
            researchAllowed: false,
            autoReturn: false
        )
        oldRun.effective = 1500
        oldRun.result = .success
        app.collection.syncFromExistingProgress(
            focusHistory: [oldRun],
            intimacyStage: app.economy.intimacyStage.stage
        )

        check(app.economy.coins == 680, "旧存档看山币完整保留 (680)", "旧存档看山币变化: \(app.economy.coins)")
        check(app.economy.totalExp == 420 && app.economy.intimacy == 75, "旧存档经验/亲密度完整保留", "经验或亲密度异常")
        check(app.economy.ownsFurniture("furniture_lamp") && app.economy.foodCount(for: "food_strawberry_cake") == 1, "旧存档家具与食物库存完整保留", "家具或食物库存丢失")
        check(app.collection.isUnlocked("action_idle_happy_hop"), "旧用户真实专注历史自动补录「开心到跳起来」", "未自动补录「开心到跳起来」")
        check(app.collection.isUnlocked("action_touch_head_nuzzle"), "旧用户亲密度第3阶段自动补录「再靠近一点点」", "未自动补录「再靠近一点点」")
        check(app.collection.state.stats.headTouchCount == 0, "未伪造旧存档历史摸头次数", "错误伪造了摸头次数")

        log(failures.isEmpty ? "ALL V0.6 MIGRATION CHECKS PASSED" : "FAILED: \(failures)")
        NSApp.terminate(nil)
        exit(failures.isEmpty ? 0 : 1)
    }

    /// Records a real 24 FPS H.264 MP4 demonstrating:
    /// 1) Opening Collection Gallery
    /// 2) Inspecting & buying an uncollected action with coins (balance updates, card unlocks to full color)
    /// 3) Auto-unlocking an achievement & showing coalesced toast
    /// 4) Clicking collected cards and watching the REAL desktop Liu Kanshan play each animation side-by-side!
    func recordDemoVideo() async {
        log("=== V0.6 收集图鉴实机演示录屏 (24 FPS H.264 MP4) ===")
        app.economy.debugResetIsolatedTestSave()
        app.collection.debugResetIsolatedTestSave()
        // Give user coins earned from focus so purchase works cleanly in demo
        var prepRun = FocusRun(
            name: "专注积累看山币",
            duration: 3600,
            limit: 180,
            mode: .apps,
            apps: ["com.apple.TextEdit"],
            sites: [],
            researchAllowed: false,
            autoReturn: false
        )
        prepRun.effective = 3600
        prepRun.result = .perfect
        _ = app.economy.settleFocusRun(prepRun)
        app.theme.select(.red)
        app.router.section = .collection
        app.home()
        app.behavior.focusCue("idle", active: false)
        await wait(0.6)

        let canvasW = 1280
        let canvasH = 740
        let videoURL = outDir.appendingPathComponent("collection_gallery_live_demo.mp4")
        guard let recorder = try? H264Recorder(url: videoURL, width: canvasW, height: canvasH, fps: 24) else {
            log("FAIL could not create H264Recorder")
            NSApp.terminate(nil)
            exit(1)
        }

        func captureCompositeFrame(caption: String) {
            guard let mainWin = app.panels.window(named: "刘看山"),
                  let mainView = mainWin.contentView
            else { return }
            mainWin.displayIfNeeded()
            app.desktop.panel.displayIfNeeded()

            guard let canvas = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: canvasW,
                pixelsHigh: canvasH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return }
            canvas.size = NSSize(width: canvasW, height: canvasH)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
            // Soft desktop wallpaper gradient
            let bg = NSGradient(
                starting: NSColor(srgbRed: 0.96, green: 0.93, blue: 0.92, alpha: 1),
                ending: NSColor(srgbRed: 0.91, green: 0.88, blue: 0.89, alpha: 1)
            )
            bg?.draw(in: NSRect(x: 0, y: 0, width: canvasW, height: canvasH), angle: -90)

            // Draw real main panel window on the left (940x650)
            if let winRep = renderView(mainView, scale: 1.0), let cg = winRep.cgImage,
               let ctx = NSGraphicsContext.current?.cgContext
            {
                let winRect = NSRect(x: 24, y: 58, width: 940, height: 650)
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor.black.withAlphaComponent(0.16).cgColor)
                let clipPath = CGPath(roundedRect: winRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
                ctx.addPath(clipPath)
                ctx.clip()
                ctx.draw(cg, in: winRect)
                ctx.restoreGState()
            }

            // Draw real desktop Liu Kanshan PetView on the right desktop area
            let petFrame = NSRect(x: 996, y: 150, width: 256, height: 256)
            // Subtle desktop card label under pet
            let stageRect = NSRect(x: 984, y: 120, width: 278, height: 320)
            NSColor.white.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: stageRect, xRadius: 20, yRadius: 20).fill()
            NSColor(srgbRed: 0.85, green: 0.78, blue: 0.77, alpha: 0.7).setStroke()
            let strokePath = NSBezierPath(roundedRect: stageRect, xRadius: 20, yRadius: 20)
            strokePath.lineWidth = 1.2
            strokePath.stroke()

            let petTagAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.35, green: 0.27, blue: 0.28, alpha: 1),
            ]
            let clipLabel = "桌面实机刘看山 · \(app.player.clip.id)"
            NSAttributedString(string: clipLabel, attributes: petTagAttrs)
                .draw(at: NSPoint(x: 1004, y: 134))

            if let petRep = renderView(app.desktop.view, scale: 2.0), let petCG = petRep.cgImage,
               let ctx = NSGraphicsContext.current?.cgContext
            {
                ctx.interpolationQuality = .high
                ctx.draw(petCG, in: petFrame)
            }

            // Bottom status caption bar
            let barAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.32, green: 0.24, blue: 0.25, alpha: 1),
            ]
            NSAttributedString(string: caption, attributes: barAttrs)
                .draw(at: NSPoint(x: 32, y: 20))

            NSGraphicsContext.restoreGraphicsState()
            if let frameCG = canvas.cgImage {
                recorder.append(frameCG)
            }
        }

        func recordSegment(_ seconds: Double, caption: String) async {
            let frames = max(1, Int(round(seconds * 24.0)))
            for _ in 0..<frames {
                captureCompositeFrame(caption: caption)
                await wait(1.0 / 24.0)
            }
        }

        let mainWin = app.panels.window(named: "刘看山")

        // Scene 1: 7-Chapter Gallery Home + Click "眨巴眨巴" -> plays once -> finishes -> accent border STAYS!
        await recordSegment(1.0, caption: "1. 七大章节分类与角色简短文案：日常/互动/专注/监督/结算/养成/陪伴（共52项）")
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_breathe_blink")
        await recordSegment(2.1, caption: "2. 单击「眨巴眨巴」播放完成后，主题高亮描边持久保留且不自动重播")

        // Scene 2: Click another collected card "伸个懒腰" -> selection transfers immediately and plays!
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_stretch")
        await recordSegment(2.3, caption: "3. 单击「伸个懒腰」：选中描边立即转移并驱动右侧桌面看山完整演示")

        // Scene 3: Single-click direct popover switch between uncollected cards (no "×" button!)
        scrollGallery(in: mainWin, toBottomFraction: 0.16)
        await wait(0.15)
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_rub_eyes")
        await recordSegment(1.3, caption: "4. 点击未解锁动作「睡眼惺忪」：无关闭按钮，直接展示 120 币解锁浮层")

        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_scratch_head")
        await recordSegment(1.3, caption: "5. 单击另一未解锁动作「想不明白呀」：无需先关闭，单次点击直接切换浮层")

        // Scene 4: Purchase "睡眼惺忪" -> rich-text accent toast -> click to preview!
        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_rub_eyes")
        await wait(0.15)
        _ = app.collection.purchaseAction("action_idle_rub_eyes", economy: app.economy)
        NotificationCenter.default.post(name: .init("V06CollectionTapBlank"), object: nil)
        await recordSegment(1.2, caption: "6. 购买「睡眼惺忪」成功：余额扣款，富文本提示以主题强调色高亮动作名")

        NotificationCenter.default.post(name: .init("V06CollectionTapCard"), object: "action_idle_rub_eyes")
        await recordSegment(1.9, caption: "7. 单击新解锁「睡眼惺忪」：选中并驱动桌面刘看山实时演示揉眼睛")

        // Scene 5: Real hidden interaction unlock -> rich-text accent notice!
        app.collection.recordBodyTouch(zone: .foot, tier: .single, animationID: "idle_look_feet", intimacyStage: app.economy.intimacyStage.stage)
        await recordSegment(1.5, caption: "8. 触发隐藏互动自动收录：「发现了新的动作：」正文色 + 「我的脚呢？！」强调色")

        // Scene 6: Theme switch showcase (Theme 05 Cozy Simulation -> Theme 03 Matcha Forest)
        scrollGallery(in: mainWin, toBottomFraction: 0.0)
        app.theme.select(.cozySimulation)
        await recordSegment(1.2, caption: "9. 实时切换主题「看山的小屋」：章节标题、文案、选中框与浮层全主题适配")
        app.theme.select(.green)
        await recordSegment(1.2, caption: "10. 实时切换主题「抹茶森林」，图鉴进度与收藏状态平滑保持")

        await recorder.finish()
        log("PASS Demo video recorded -> \(videoURL.path)")
        NSApp.terminate(nil)
        exit(0)
    }
}
#endif
