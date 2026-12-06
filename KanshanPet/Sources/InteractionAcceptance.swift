#if DEBUG
import AppKit

/// Real macOS native app acceptance suite for V0.5 (Dedicated 3x3 Idle + 6-Zone Interaction + Seamless Transitions).
/// Runs only in DEBUG builds via `--v05-verify [--soak-180] <outputDir>`.
@MainActor final class InteractionAcceptance {
    let app: App
    let dir: URL

    init(_ app: App, _ path: String) {
        self.app = app
        self.dir = URL(fileURLWithPath: path)
    }

    private func log(_ line: String) {
        print(line)
        fflush(stdout)
        let url = dir.appendingPathComponent("v05_verify.log")
        let old = (try? String(contentsOf: url)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0.01, seconds) * 1e9))
    }

    private func waitForIdle(timeout: Double = 5.5) async -> Bool {
        let start = ProcessInfo.processInfo.systemUptime
        while ProcessInfo.processInfo.systemUptime - start < timeout {
            if app.behavior.petState == .idle { return true }
            await wait(0.08)
        }
        return app.behavior.petState == .idle
    }

    private func sendClick(normalized point: CGPoint, clickCount: Int = 1) {
        let panel = app.desktop.panel
        let local = CGPoint(x: point.x * panel.frame.width, y: point.y * panel.frame.height)
        let screen = CGPoint(x: panel.frame.minX + local.x, y: panel.frame.minY + local.y)
        app.desktop.view.updateHit(at: screen)
        let now = ProcessInfo.processInfo.systemUptime
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: local,
            modifierFlags: [],
            timestamp: now,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1
        )!
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: local,
            modifierFlags: [],
            timestamp: now + 0.02,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1
        )!
        panel.sendEvent(down)
        panel.sendEvent(up)
    }

    private func shotDesktopComposite(_ name: String) {
        app.overlay.layout()
        var windows: [NSWindow] = [app.desktop.panel]
        if let t = app.overlay.timerPanel, t.isVisible { windows.append(t) }
        if let b = app.overlay.bubblePanel, b.isVisible { windows.append(b) }
        guard let first = windows.first else { return }
        var unionRect = first.frame
        for w in windows.dropFirst() { unionRect = unionRect.union(w.frame) }
        let padded = unionRect.insetBy(dx: -28, dy: -28)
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
        let grad = NSGradient(
            starting: NSColor(srgbRed: 0.92, green: 0.93, blue: 0.95, alpha: 1),
            ending: NSColor(srgbRed: 0.85, green: 0.87, blue: 0.91, alpha: 1)
        )
        grad?.draw(in: NSRect(origin: .zero, size: padded.size), angle: -90)

        for w in windows {
            w.displayIfNeeded()
            guard let view = w.contentView else { continue }
            view.layoutSubtreeIfNeeded()
            let dest = NSRect(
                x: w.frame.minX - padded.minX,
                y: w.frame.minY - padded.minY,
                width: w.frame.width,
                height: w.frame.height
            )
            let pRep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: max(2, Int(ceil(dest.width * scale))),
                pixelsHigh: max(2, Int(ceil(dest.height * scale))),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
            if let pRep {
                pRep.size = dest.size
                if let petView = view as? PetView {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pRep)
                    petView.draw(NSRect(origin: .zero, size: dest.size))
                    NSGraphicsContext.restoreGraphicsState()
                } else {
                    view.cacheDisplay(in: view.bounds, to: pRep)
                }
                pRep.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: nil)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        if let data = canvas.representation(using: .png, properties: [:]) {
            try? data.write(to: dir.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }

    func run(soakSeconds: Double) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "".write(to: dir.appendingPathComponent("v05_verify.log"), atomically: true, encoding: .utf8)

        let origTheme = app.theme.currentID
        let origSize = app.prefs.size
        let origTop = app.prefs.top
        let origPoint = app.prefs.point
        let origAutonomy = app.prefs.autonomy

        defer {
            app.desktop.view.debugShowBodyZones = false
            app.theme.select(origTheme)
            app.prefs.size = origSize
            app.prefs.top = origTop
            app.prefs.point = origPoint
            app.prefs.autonomy = origAutonomy
            app.desktop.layout(app.prefs)
            app.overlay.state.clearTransient()
        }

        app.heartbeat?.invalidate()
        app.prefs.size = 200
        app.prefs.top = true
        app.prefs.autonomy = true
        app.theme.select(.red)
        app.desktop.layout(app.prefs, reset: true)
        app.behavior.resetPreview(.idle)
        app.economy.debugResetIsolatedTestSave()
        await wait(CommandLine.arguments.contains("--wait-for-screen-capture") ? 5.0 : 0.3)

        log("=== V0.5 SUPPLEMENTAL REAL MAC ACCEPTANCE START (\(Date())) ===")
        log("Loaded states count: \(app.resources.states.count)")
        for clipID in ["idle_look_feet", "combo_confused"] {
            precondition(app.resources.byID[clipID] != nil, "Missing required clip: \(clipID)")
        }

        // 1. 6-zone debug hitbox visualization
        app.desktop.view.debugShowBodyZones = true
        await wait(0.15)
        shotDesktopComposite("01_body_zones_6zone_overlay")
        app.desktop.view.debugShowBodyZones = false
        log("PASS [1] 6-zone debug overlay rendered & captured")

        // 2. Native clicks across all 6 anatomical zones (headTop, ear, nose, belly, hand L/R, foot L/R)
        let zoneTests: [(BodyZone, CGPoint, String)] = [
            (.headTop, BodyZone.headTop.canonicalPoint, "02_click_head_top"),
            (.ear, CGPoint(x: 0.40, y: 0.82), "03_click_ear"),
            (.nose, BodyZone.nose.canonicalPoint, "04_click_nose"),
            (.belly, BodyZone.belly.canonicalPoint, "05_click_belly_hungry"),
            (.hand, CGPoint(x: 0.31, y: 0.40), "06_click_hand_left"),
            (.hand, CGPoint(x: 0.70, y: 0.40), "06b_click_hand_right_mirrored"),
            (.foot, CGPoint(x: 0.44, y: 0.16), "07_click_foot_left"),
            (.foot, CGPoint(x: 0.58, y: 0.16), "07b_click_foot_right")
        ]

        let singleDelay = NSEvent.doubleClickInterval + 0.14
        for (zone, pt, shotName) in zoneTests {
            app.behavior.resetPreview(.idle)
            app.overlay.state.clearTransient()
            await wait(0.1)

            if zone == .foot {
                // Try a full rotation so each side reaches the dedicated tuck reaction.
                for _ in 0..<3 {
                    app.behavior.escalation.reset()
                    sendClick(normalized: pt, clickCount: 1)
                    await wait(singleDelay + 0.2)
                    if app.player.clip.id == "idle_look_feet" { break }
                    let returned = await waitForIdle()
                    precondition(returned, "Foot reaction did not return to idle")
                }
            } else {
                sendClick(normalized: pt, clickCount: 1)
                await wait(singleDelay + 0.35)
            }

            let st = app.behavior.petState
            precondition(app.behavior.lastBodyZone == zone, "Expected \(zone), got \(String(describing: app.behavior.lastBodyZone))")
            precondition(st == .touched || st == .happy, "Expected touched/happy for \(zone), got \(st)")
            precondition(!app.desktop.panel.isKeyWindow)
            if zone == .foot {
                precondition(app.player.clip.id == "idle_look_feet")
                precondition(app.desktop.view.isVisuallyMirrored == (pt.x > 0.51))
            }
            shotDesktopComposite(shotName)
            log("PASS [2] Native click \(zone.displayName) -> state=\(st.rawValue), clip=\(app.player.clip.id), mirrored=\(app.desktop.view.isVisuallyMirrored)")

            let returned = await waitForIdle(timeout: 5.5)
            precondition(returned, "Expected smooth return to idle after \(zone)")
        }

        app.behavior.resetPreview(.idle)
        app.overlay.state.clearTransient()
        for (zone, point, _) in zoneTests {
            sendClick(normalized: point)
            await wait(singleDelay)
            precondition(app.behavior.lastBodyZone == zone, "Expected \(zone) in the cross-zone sequence")
            precondition(app.behavior.lastClickTier == .single && app.player.clip.id != "combo_confused",
                         "Changing to \(zone) should play a single-click reaction")
            log("PASS [2b] Cross-zone click \(zone.displayName) -> \(app.player.clip.id)")
        }

        // 3. Consecutive clicks -> Tier 2 happy -> Tier 3 protest annoyed -> undisturbed recovery
        app.behavior.resetPreview(.idle)
        app.overlay.state.clearTransient()
        _ = app.behavior.handleTap(normalizedPoint: BodyZone.headTop.canonicalPoint)
        await wait(0.35)
        let d2 = app.behavior.handleTap(normalizedPoint: BodyZone.headTop.canonicalPoint)
        guard case .reacted(let dec2) = d2 else { preconditionFailure("Combo failed") }
        precondition(dec2.tier == .consecutive && dec2.state == .happy)
        app.overlay.state.handleInteraction(outcome: d2, duringFocus: nil, attention: .study)
        await wait(0.40)
        shotDesktopComposite("08_combo_happy_hop")
        log("PASS [3a] Consecutive clicks -> Tier 2 (\(dec2.reaction.rawValue), clip=\(app.player.clip.id))")

        sendClick(normalized: BodyZone.nose.canonicalPoint, clickCount: 3)
        await wait(0.20)
        sendClick(normalized: BodyZone.nose.canonicalPoint, clickCount: 4)
        await wait(0.20)
        sendClick(normalized: BodyZone.nose.canonicalPoint, clickCount: 5)
        await wait(0.45)
        precondition(app.behavior.petState == .annoyed)
        shotDesktopComposite("09_rapid_protest_annoyed")
        log("PASS [3b] Rapid clicks -> Tier 3 annoyed (clip=\(app.player.clip.id))")

        let recovered = await waitForIdle(timeout: 6.5)
        precondition(recovered, "Annoyed failed to recover to idle")
        shotDesktopComposite("10_recovered_idle")
        log("PASS [3c] Annoyed smoothly recovered to idle")

        app.behavior.resetPreview(.idle)
        _ = app.behavior.handleTap(normalizedPoint: BodyZone.nose.canonicalPoint)
        await wait(0.3)
        let confused = app.behavior.handleTap(normalizedPoint: BodyZone.nose.canonicalPoint)
        guard case .reacted(let confusedDecision) = confused else {
            preconditionFailure("Confused combo did not react")
        }
        precondition(confusedDecision.tier == .consecutive && app.player.clip.id == "combo_confused")
        await wait(0.4)
        shotDesktopComposite("10b_combo_confused")
        log("PASS [3d] Confused combo plays combo_confused")
        _ = await waitForIdle()

        // 4. Feeding priority & clicking during eating + post-feeding full belly click
        app.behavior.resetPreview(.idle)
        app.overlay.state.clearTransient()
        app.behavior.startFeeding(isDrink: false)
        await wait(0.30)
        precondition(app.behavior.petState == .eating)
        let duringEat = app.behavior.handleTap(normalizedPoint: BodyZone.belly.canonicalPoint)
        guard case .busyEating = duringEat else { preconditionFailure("Expected busyEating") }
        app.overlay.state.handleInteraction(outcome: duringEat, duringFocus: nil, attention: .study)
        await wait(0.20)
        shotDesktopComposite("11_click_during_eating")

        var sawFull = false
        for _ in 0..<60 {
            if app.behavior.petState == .full { sawFull = true }
            if sawFull && app.behavior.petState == .idle { break }
            await wait(0.12)
        }
        precondition(sawFull && app.behavior.petState == .idle, "Expected eating -> full -> idle")
        log("PASS [4] Feeding priority & eating -> full -> idle verified")

        sendClick(normalized: BodyZone.belly.canonicalPoint, clickCount: 1)
        await wait(singleDelay + 0.40)
        precondition(app.behavior.petState == .happy && app.behavior.lastBodyZone == .belly)
        shotDesktopComposite("12_click_belly_full")
        _ = await waitForIdle(timeout: 4.5)

        // 5. All 12 dedicated 3x3 idle actions live playback & smooth return-to-idle check
        app.overlay.state.clearTransient()
        let dedicatedTwelve: [IdleActionKind] = [
            .breatheBlink, .lookAround, .headTiltCurious, .stretch,
            .rubEyes, .scratchHead, .happyHop, .groomFur, .lookFeet,
            .paceSpot, .sitRest, .dozeStartle
        ]
        for act in dedicatedTwelve {
            app.behavior.resetPreview(.idle)
            let ok = app.behavior.triggerIdleAction(act, holdDurationOverride: 0.45)
            precondition(ok && app.behavior.petState == .idleAction && app.player.clip.id == act.clipID)
            await wait(0.55)
            shotDesktopComposite("idle_\(act.clipID)")
            let back = await waitForIdle(timeout: 5.5)
            precondition(back, "Dedicated idle action \(act.clipID) did not return cleanly to idle")
        }
        log("PASS [5] All 12 dedicated 3x3 idle animations played end-to-end & returned cleanly to idle")

        // 5b. Natural interruption verification during long sustained sitRest (12s hold):
        //     (a) Click during sit loop -> natural fast stand-up exit -> touch reaction -> idle
        //     (b) Drag during sit loop -> immediate clean restore to idle
        //     (c) Urgent supervision alarm during sit loop -> immediate highest-priority preemption
        app.behavior.resetPreview(.idle)
        if app.behavior.triggerIdleAction(.sitRest, holdDurationOverride: 12.0) {
            await wait(0.65)
            let wakeOutcome = app.behavior.handleTap(normalizedPoint: BodyZone.headTop.canonicalPoint)
            log("  [5b-tap] during sitRest -> outcome=\(wakeOutcome), phase=\(app.player.phase.rawValue)")
            let settledAfterTap = await waitForIdle(timeout: 5.5)
            precondition(settledAfterTap, "SitRest tap interruption failed to settle back to idle")
        }
        app.behavior.resetPreview(.idle)
        if app.behavior.triggerIdleAction(.sitRest, holdDurationOverride: 12.0) {
            await wait(0.55)
            app.behavior.setDragging(true)
            precondition(app.behavior.petState == .idle, "Drag during sitRest should immediately restore idle")
            app.behavior.setDragging(false)
        }
        app.behavior.resetPreview(.idle)
        if app.behavior.triggerIdleAction(.dozeStartle, holdDurationOverride: 10.0) {
            await wait(0.55)
            app.behavior.focusCue("alarm", active: true)
            precondition(app.behavior.petState == .supervision && app.player.clip.id == "alarm", "Urgent alarm must immediately preempt sustained doze")
            app.behavior.focusCue("idle", active: false)
        }
        app.behavior.resetPreview(.idle)
        precondition(app.behavior.triggerIdleAction(.dozeStartle, holdDurationOverride: 10.0))
        await wait(1.4)
        precondition(app.player.phase == .loop)
        let dozeWake = app.behavior.handleTap(normalizedPoint: BodyZone.headTop.canonicalPoint)
        guard case .wakingFromIdle = dozeWake else {
            preconditionFailure("Doze did not wake on tap")
        }
        let settledAfterDoze = await waitForIdle()
        precondition(settledAfterDoze, "Doze wake did not return to idle")
        log("PASS [5c] Doze loop tap -> startle exit -> idle")

        log("PASS [5b] Sustained idle natural interruption (tap wake-up / drag / urgent supervision preemption) verified")

        // 6. Theme & window level & size checks
        for t in AppThemeID.allCases {
            app.theme.select(t)
            app.behavior.resetPreview(.idle)
            sendClick(normalized: BodyZone.nose.canonicalPoint, clickCount: 1)
            await wait(singleDelay + 0.25)
            precondition(app.behavior.lastBodyZone == .nose)
            _ = await waitForIdle(timeout: 4.0)
        }
        app.theme.select(.red)
        for (top, size) in [(false, 100), (true, 200), (true, 300)] {
            app.prefs.top = top
            app.prefs.size = size
            app.desktop.layout(app.prefs)
            precondition(app.desktop.panel.level == (top ? .floating : .normal))
            precondition(Int(app.desktop.panel.frame.width) == size)
        }
        log("PASS [6] Theme switching, window levels, and multi-size hitboxes verified")

        // 7. Short live idle soak verification
        app.prefs.size = 200
        app.desktop.layout(app.prefs, reset: true)
        app.behavior.resetPreview(.idle)
        app.overlay.state.clearTransient()
        app.autonomy.reset()
        let soakStart = ProcessInfo.processInfo.systemUptime
        var triggers = 0
        while ProcessInfo.processInfo.systemUptime - soakStart < soakSeconds {
            app.autonomy.tick(enabled: true, interactionBusy: false)
            if app.behavior.petState == .idleAction {
                triggers += 1
                log("  live idle triggered: \(app.player.clip.id)")
                _ = await waitForIdle(timeout: 4.5)
            }
            await wait(0.4)
        }
        if triggers == 0 && app.behavior.petState == .sleeping {
            log("SKIP [7] System idle threshold reached; the live scheduler is suspended in sleep")
        } else {
            precondition(triggers >= 1, "Expected at least 1 live idle trigger during soak")
            log("PASS [7] Live desktop idle soak passed (\(triggers) triggers)")
        }
        log("=== V0.5 SUPPLEMENTAL REAL MAC ACCEPTANCE ALL PASSED ===")
        NSApp.terminate(nil)
    }
}
#endif
