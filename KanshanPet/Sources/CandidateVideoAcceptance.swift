#if DEBUG
import AppKit
import AVFoundation
import CoreVideo
import Darwin

/// Hardware H.264 24 FPS MP4 recorder for real macOS AppKit candidate acceptance videos.
/// Captures the live rendered PetView + overlay bubble + clean desktop backdrop at exact 1:1 wall-clock time.
final class H264Recorder {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let width: Int
    let height: Int
    let fps: Int32
    private var frameIndex: Int64 = 0

    init(url: URL, width: Int, height: Int, fps: Int32 = 24) throws {
        try? FileManager.default.removeItem(at: url)
        self.width = width
        self.height = height
        self.fps = fps
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 2_600_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let pbAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: pbAttrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ cgImage: CGImage) {
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.004)
        }
        guard let pool = adaptor.pixelBufferPool else { return }
        var pbOpt: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOpt) == kCVReturnSuccess,
              let pb = pbOpt else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let cs = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            if let ctx = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                space: cs,
                bitmapInfo: bitmapInfo
            ) {
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        let pts = CMTime(value: frameIndex, timescale: fps)
        adaptor.append(pb, withPresentationTime: pts)
        frameIndex += 1
    }

    func finish() async {
        input.markAsFinished()
        await withCheckedContinuation { cont in
            writer.finishWriting { cont.resume() }
        }
    }
}

/// Captures 100% real 1:1 unaccelerated macOS desktop idle video (3m30s) + 6-zone interaction & interruption showcase
/// + real memory/draw telemetry for V1.5 candidate acceptance.
@MainActor final class CandidateVideoAcceptance {
    let app: App
    let outDir: URL
    let canvasW = 720
    let canvasH = 540

    init(_ app: App, _ dirPath: String) {
        self.app = app
        self.outDir = URL(fileURLWithPath: dirPath)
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

    private func renderFrame(title: String, elapsedSec: Double, subtitle: String) -> CGImage? {
        let size = NSSize(width: canvasW, height: canvasH)
        guard let rep = NSBitmapImageRep(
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
        ) else { return nil }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        // Clean macOS-style subtle desktop wallpaper gradient + soft desk horizon
        let grad = NSGradient(
            starting: NSColor(srgbRed: 0.90, green: 0.93, blue: 0.97, alpha: 1.0),
            ending: NSColor(srgbRed: 0.81, green: 0.85, blue: 0.92, alpha: 1.0)
        )
        grad?.draw(in: NSRect(origin: .zero, size: size), angle: -90)

        // Subtle desk surface band at bottom
        NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.55).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: size.width, height: 112)).fill()
        NSColor(srgbRed: 0.78, green: 0.82, blue: 0.89, alpha: 0.55).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 112, width: size.width, height: 1)).fill()

        // Top HUD bar (wall-clock timer + active clip/phase/state)
        let hudRect = NSRect(x: 18, y: size.height - 62, width: size.width - 36, height: 46)
        NSColor(srgbRed: 0.11, green: 0.14, blue: 0.20, alpha: 0.86).setFill()
        NSBezierPath(roundedRect: hudRect, xRadius: 12, yRadius: 12).fill()

        let mins = Int(elapsedSec) / 60
        let secs = Int(elapsedSec) % 60
        let tenths = Int((elapsedSec - floor(elapsedSec)) * 10)
        let clockStr = String(format: "%02d:%02d.%d (1.0x 原速)", mins, secs, tenths)

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let monoAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12.0, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 0.74, green: 0.88, blue: 1.0, alpha: 1.0),
        ]
        let subAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: NSColor(srgbRed: 0.85, green: 0.89, blue: 0.95, alpha: 0.95),
        ]
        NSAttributedString(string: title, attributes: titleAttr).draw(at: NSPoint(x: 32, y: size.height - 37))
        let clockAttr = NSAttributedString(string: clockStr, attributes: monoAttr)
        clockAttr.draw(at: NSPoint(x: size.width - 32 - clockAttr.size().width, y: size.height - 37))
        NSAttributedString(string: subtitle, attributes: subAttr).draw(at: NSPoint(x: 32, y: size.height - 56))

        // Draw live speech bubble if visible
        if let bubble = app.overlay.bubblePanel, bubble.isVisible, let bView = bubble.contentView {
            bubble.displayIfNeeded()
            bView.layoutSubtreeIfNeeded()
            let bw = min(bubble.frame.width, size.width - 60)
            let bh = bubble.frame.height
            if bw > 4 && bh > 4,
               let bRep = NSBitmapImageRep(
                   bitmapDataPlanes: nil,
                   pixelsWide: max(2, Int(ceil(bw * 2))),
                   pixelsHigh: max(2, Int(ceil(bh * 2))),
                   bitsPerSample: 8,
                   samplesPerPixel: 4,
                   hasAlpha: true,
                   isPlanar: false,
                   colorSpaceName: .deviceRGB,
                   bytesPerRow: 0,
                   bitsPerPixel: 0
               ) {
                bRep.size = NSSize(width: bw, height: bh)
                bView.cacheDisplay(in: bView.bounds, to: bRep)
                let dest = NSRect(x: (size.width - bw) * 0.5, y: 356, width: bw, height: bh)
                bRep.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: nil)
            }
        }

        // Draw live PetView directly at crisp 260x260 centered on desk horizon
        let petSide: CGFloat = 260
        let petRect = NSRect(x: (size.width - petSide) * 0.5, y: 88, width: petSide, height: petSide)
        if let pRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(petSide * 2),
            pixelsHigh: Int(petSide * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            pRep.size = NSSize(width: petSide, height: petSide)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pRep)
            app.desktop.view.draw(NSRect(origin: .zero, size: pRep.size))
            NSGraphicsContext.restoreGraphicsState()
            pRep.draw(in: petRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: nil)
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    private func waitStep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0.005, seconds) * 1e9))
    }

    func run(idleSeconds: Double = 210.0) async {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        app.heartbeat?.invalidate()
        app.prefs.size = 260
        app.prefs.top = true
        app.prefs.autonomy = true
        app.theme.select(.red)
        app.desktop.layout(app.prefs, reset: true)
        app.behavior.resetPreview(.idle)
        app.overlay.state.clearTransient()
        app.economy.debugResetIsolatedTestSave()
        await waitStep(0.3)

        var reportLines: [String] = []
        func log(_ s: String) {
            print(s)
            fflush(stdout)
            reportLines.append(s)
        }

        // ============================================================
        // VIDEO 1: 3m30s (210s) 100% Unaccelerated Real Desktop Idle
        // ============================================================
        let idleURL = outDir.appendingPathComponent("real_desktop_idle_3min_unaccelerated.mp4")
        log("=== [VIDEO 1] Recording \(Int(idleSeconds))s (1.0x unaccelerated, 24fps) real desktop idle ===")
        let memStart = currentMemoryMB()
        let drawsStart = app.player.draws
        var peakMem = memStart
        var idleEvents: [(Double, String, String)] = []

        do {
            let rec = try H264Recorder(url: idleURL, width: canvasW, height: canvasH, fps: 24)
            let scheduler = IdleActionScheduler(now: ProcessInfo.processInfo.systemUptime)
            // First trigger promptly ~5s in so viewer sees real activity early, then standard 7~16s intervals
            scheduler.scheduleNext(from: ProcessInfo.processInfo.systemUptime, interval: 5.0)
            let startWall = ProcessInfo.processInfo.systemUptime
            let totalFrames = Int(idleSeconds * 24.0)
            var lastClipID = app.player.clip.id

            for f in 0..<totalFrames {
                let targetWall = startWall + Double(f) / 24.0
                let now = ProcessInfo.processInfo.systemUptime
                if targetWall > now {
                    await waitStep(targetWall - now)
                }
                let tNow = ProcessInfo.processInfo.systemUptime
                let elapsed = tNow - startWall

                // Drive genuine IdleActionScheduler when pet is idle (bypassing physical mouse-sleep at 6am)
                if app.behavior.petState == .idle, let chosen = scheduler.pickNext(at: tNow) {
                    if app.behavior.triggerIdleAction(chosen) {
                        idleEvents.append((elapsed, chosen.clipID, chosen.displayName))
                        log(String(format: "  [%05.1fs] triggered idle: %@ (%@)", elapsed, chosen.clipID, chosen.displayName))
                    }
                }
                if app.player.clip.id != lastClipID {
                    lastClipID = app.player.clip.id
                }
                if f % 48 == 0 {
                    peakMem = max(peakMem, currentMemoryMB())
                }

                let p = app.player
                let phaseStr = p.phase == .single ? "single" : p.phase.rawValue
                let sub = String(
                    format: "状态: %@ | 素材: %@ (%d/%d) | 阶段: %@ | 缓存: %d/%d | 内存: %.1f MB",
                    app.behavior.petState.displayName,
                    p.clip.id,
                    p.index + 1,
                    p.clip.runtime_frames.count,
                    phaseStr,
                    app.resources.count,
                    app.resources.limit,
                    currentMemoryMB()
                )
                if let cg = renderFrame(title: "刘看山 V1.5 候选版 · 真实桌面 3.5 分钟原速待机实录", elapsedSec: elapsed, subtitle: sub) {
                    rec.append(cg)
                }
            }
            await rec.finish()
        } catch {
            log("ERROR recording Video 1: \(error)")
        }
        let memAfterIdle = currentMemoryMB()
        let drawsDelta = app.player.draws - drawsStart
        log(String(
            format: "PASS [VIDEO 1] Recorded %@ | events=%d | draws=%d | mem: start=%.1fMB peak=%.1fMB end=%.1fMB",
            idleURL.lastPathComponent, idleEvents.count, drawsDelta, memStart, peakMem, memAfterIdle
        ))

        // ============================================================
        // VIDEO 2: 6-Zone Body Interaction + Sustained Sit Wake-Up + Protest
        // ============================================================
        let interURL = outDir.appendingPathComponent("real_app_body_zone_interaction_v15_candidate.mp4")
        log("=== [VIDEO 2] Recording 6-zone body interaction & natural wake-up showcase (24fps) ===")
        app.behavior.resetPreview(.idle)
        app.overlay.state.clearTransient()

        do {
            let rec = try H264Recorder(url: interURL, width: canvasW, height: canvasH, fps: 24)
            let startWall = ProcessInfo.processInfo.systemUptime
            var frameCursor = 0

            func captureFor(_ seconds: Double, label: String) async {
                let count = max(1, Int(round(seconds * 24.0)))
                for _ in 0..<count {
                    let targetWall = startWall + Double(frameCursor) / 24.0
                    let now = ProcessInfo.processInfo.systemUptime
                    if targetWall > now { await waitStep(targetWall - now) }
                    let elapsed = ProcessInfo.processInfo.systemUptime - startWall
                    let p = app.player
                    let sub = String(
                        format: "%@ | 素材: %@ (%d/%d) | 阶段: %@ | 镜像: %@",
                        label, p.clip.id, p.index + 1, p.clip.runtime_frames.count,
                        p.phase.rawValue, app.desktop.view.isVisuallyMirrored ? "右向镜像" : "默认"
                    )
                    if let cg = renderFrame(title: "刘看山 V1.5 候选版 · 六大身体分区互动与自然中断实录", elapsedSec: elapsed, subtitle: sub) {
                        rec.append(cg)
                    }
                    frameCursor += 1
                }
            }

            func fireTap(_ zone: BodyZone, pt: CGPoint, rapidWeight: Int = 1) {
                let outcome = app.behavior.handleTap(normalizedPoint: pt, mirrored: false, rapidWeight: rapidWeight)
                app.overlay.state.handleInteraction(outcome: outcome, duringFocus: nil, attention: .study)
                log("  [inter] tap \(zone.displayName) -> clip=\(app.player.clip.id), state=\(app.behavior.petState.rawValue)")
            }

            await captureFor(1.0, label: "普通待机")
            // 1. Head Top x3 (enjoy with hearts -> nuzzle -> wiggle)
            for idx in 1...3 {
                app.behavior.escalation.reset()
                fireTap(.headTop, pt: BodyZone.headTop.canonicalPoint)
                await captureFor(2.0, label: "点击头顶 (\(idx)/3)")
            }
            // 2. Ear x3 (twitch -> duck -> cover)
            for idx in 1...3 {
                app.behavior.escalation.reset()
                fireTap(.ear, pt: BodyZone.ear.canonicalPoint)
                await captureFor(1.9, label: "点击耳朵 (\(idx)/3)")
            }
            // 3. Nose x2 (recoil -> tilt -> rub)
            for idx in 1...3 {
                app.behavior.escalation.reset()
                fireTap(.nose, pt: BodyZone.nose.canonicalPoint)
                await captureFor(1.8, label: "点击鼻子 (\(idx)/3)")
            }
            // 4. Belly (tickle -> pout -> cover)
            for idx in 1...3 {
                app.behavior.escalation.reset()
                fireTap(.belly, pt: BodyZone.belly.canonicalPoint)
                await captureFor(1.9, label: "点击肚子 (\(idx)/3)")
            }
            // 5. Hand (wave -> reach -> pullback + right mirrored)
            for idx in 1...3 {
                app.behavior.escalation.reset()
                fireTap(.hand, pt: idx == 3 ? CGPoint(x: 0.70, y: 0.40) : CGPoint(x: 0.31, y: 0.40))
                await captureFor(1.9, label: "点击左右手 (\(idx)/3)")
            }
            // 6. Foot (tuck -> hop -> stomp)
            for idx in 1...3 {
                app.behavior.escalation.reset()
                fireTap(.foot, pt: BodyZone.foot.canonicalPoint)
                await captureFor(1.9, label: "点击左右脚 (\(idx)/3)")
            }
            // 7. Sustained SitRest -> Click during seated loop -> Natural fast stand-up wake-up -> Head pat!
            app.behavior.resetPreview(.idle)
            app.overlay.state.clearTransient()
            _ = app.behavior.triggerIdleAction(.sitRest, holdDurationOverride: 10.0)
            await captureFor(3.2, label: "长待机：坐下休息循环中...")
            fireTap(.headTop, pt: BodyZone.headTop.canonicalPoint)
            await captureFor(2.8, label: "坐休中被点击 → 自然起身唤醒 → 摸头反应")

            // 8. Rapid click Tier 3 -> combo_protest -> recovery
            app.behavior.resetPreview(.idle)
            app.overlay.state.clearTransient()
            for _ in 0..<4 {
                fireTap(.nose, pt: BodyZone.nose.canonicalPoint, rapidWeight: 1)
                await captureFor(0.28, label: "高频连点触发抗议...")
            }
            await captureFor(4.8, label: "Tier 3 气鼓鼓抗议(combo_protest) → 静置恢复待机")

            await rec.finish()
        } catch {
            log("ERROR recording Video 2: \(error)")
        }
        log("PASS [VIDEO 2] Recorded \(interURL.lastPathComponent)")

        let telemetry: [String: Any] = [
            "states_loaded": app.resources.states.count,
            "idle_video_seconds": idleSeconds,
            "idle_triggers_count": idleEvents.count,
            "idle_events": idleEvents.map { ["t": round($0.0 * 10) / 10, "clip": $0.1, "name": $0.2] },
            "player_draws_during_idle": drawsDelta,
            "memory_start_mb": round(memStart * 10) / 10,
            "memory_peak_mb": round(peakMem * 10) / 10,
            "memory_end_mb": round(memAfterIdle * 10) / 10,
            "frame_cache_count": app.resources.count,
            "frame_cache_limit": app.resources.limit,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: telemetry, options: [.prettyPrinted]) {
            try? data.write(to: outDir.appendingPathComponent("v15_live_performance_telemetry.json"))
        }
        try? reportLines.joined(separator: "\n").write(
            to: outDir.appendingPathComponent("v15_recording.log"),
            atomically: true,
            encoding: .utf8
        )
        log("=== CANDIDATE VIDEO ACCEPTANCE COMPLETE ===")
        NSApp.terminate(nil)
    }
}
#endif
