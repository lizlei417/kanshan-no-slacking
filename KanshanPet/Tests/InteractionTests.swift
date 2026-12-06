import CoreGraphics
import Foundation

@main
struct InteractionUnitTests {
    static func main() {
        testDedicatedIdleActions()
        testIdleSchedulerIntervalAndRichnessOver5Minutes()
        testSixBodyZonesAndMirroring()
        testPerZoneRotatingReactionsAndSatiety()
        testDifferentBodyPartsStartNewClickBursts()
        testClickEscalationTiersAndAnnoyedRecovery()
        testSustainedThreePhaseIdleAndNaturalInterruption()
        print("ALL V0.5 SUPPLEMENTAL INTERACTION UNIT TESTS PASSED")
    }

    static func testDedicatedIdleActions() {
        let allIdle = IdleActionKind.allCases
        precondition(allIdle.count == 14, "Expected 14 real frame-by-frame idle actions (12 V1.5 + 2 V1.0), got \(allIdle.count)")
        let validClips: Set<String> = [
            "idle_breathe_blink", "idle_look_around", "idle_head_tilt_curious",
            "idle_stretch", "idle_rub_eyes", "idle_scratch_head",
            "idle_happy_hop", "idle_groom_fur", "idle_look_feet",
            "idle_pace_spot", "idle_sit_rest", "idle_doze_startle",
            "sway", "yawn"
        ]
        for action in allIdle {
            precondition(validClips.contains(action.clipID), "Unexpected clip \(action.clipID)")
            precondition(!action.displayName.isEmpty)
        }
        let expectedNewTouchClips: [TouchReactionKind: String] = [
            .headEnjoy: "touch_head_enjoy",
            .headNuzzle: "touch_head_nuzzle",
            .headWiggle: "touch_head_wiggle",
            .earTwitch: "touch_ear_twitch",
            .earDuck: "touch_ear_duck",
            .earCover: "touch_ear_cover",
            .noseRecoil: "touch_nose_recoil",
            .noseRub: "touch_nose_rub",
            .bellyTickle: "touch_belly_tickle",
            .bellyCover: "touch_belly_cover",
            .handPullback: "touch_hand_pullback",
            .footTuck: "idle_look_feet",
            .comboConfusedTilt: "combo_confused",
            .comboConfusedRub: "combo_confused",
            .footStomp: "touch_foot_stomp",
            .protestFoldArms: "combo_protest",
        ]
        for (kind, expectedClip) in expectedNewTouchClips {
            precondition(kind.clipID == expectedClip, "Expected \(kind) -> \(expectedClip), got \(kind.clipID)")
        }
        for reaction in TouchReactionKind.allCases {
            precondition(!reaction.clipID.isEmpty && !reaction.bubbleText.isEmpty)
        }
        print("PASS 14组实体逐帧待机动作（12专属+2官方）与28组6分区/连点反应映射校验")
    }

    static func testIdleSchedulerIntervalAndRichnessOver5Minutes() {
        let scheduler = IdleActionScheduler(now: 100.0)
        let firstDelta = scheduler.nextTriggerTime - 100.0
        precondition(firstDelta >= 7.0 && firstDelta <= 16.0, "First interval out of range: \(firstDelta)")

        var now = 100.0
        var triggers: [(Double, IdleActionKind)] = []
        var lastTriggerTime = 100.0
        while now <= 400.0 {
            if let picked = scheduler.pickNext(at: now) {
                let gap = now - lastTriggerTime
                precondition(gap >= 7.0 - 0.001 && gap <= 17.0, "Idle gap out of expected 7-16s range: \(gap)")
                if let prev = triggers.last?.1 {
                    precondition(picked != prev, "Consecutive duplicate idle action: \(picked)")
                }
                triggers.append((now, picked))
                lastTriggerTime = now
            }
            now += 0.5
        }
        let unique = Set(triggers.map(\.1))
        precondition(triggers.count >= 18 && triggers.count <= 45, "Expected 18-45 idle triggers in 5 min, got \(triggers.count)")
        precondition(unique.count >= 8, "Expected rich variety (>=8 unique) in 5 min, got \(unique.count)")
        print("PASS 5分钟待机调度模拟（触发 \(triggers.count) 次、覆盖 \(unique.count)/14 种实体动作、零连续重复、7~16s 间隔）")
    }

    static func testSixBodyZonesAndMirroring() {
        precondition(BodyZone.classify(normalizedPoint: CGPoint(x: 0.49, y: 0.75)).zone == .headTop)
        let leftEar = BodyZone.classify(normalizedPoint: CGPoint(x: 0.40, y: 0.82))
        precondition(leftEar.zone == .ear && leftEar.side == .left)
        let rightEar = BodyZone.classify(normalizedPoint: CGPoint(x: 0.58, y: 0.81))
        precondition(rightEar.zone == .ear && rightEar.side == .right)
        precondition(BodyZone.classify(normalizedPoint: CGPoint(x: 0.70, y: 0.66)).zone == .nose)
        precondition(BodyZone.classify(normalizedPoint: CGPoint(x: 0.51, y: 0.40)).zone == .belly)
        let leftHand = BodyZone.classify(normalizedPoint: CGPoint(x: 0.30, y: 0.40))
        precondition(leftHand.zone == .hand && leftHand.side == .left)
        let rightHand = BodyZone.classify(normalizedPoint: CGPoint(x: 0.71, y: 0.40))
        precondition(rightHand.zone == .hand && rightHand.side == .right)
        let leftFoot = BodyZone.classify(normalizedPoint: CGPoint(x: 0.44, y: 0.16))
        precondition(leftFoot.zone == .foot && leftFoot.side == .left)
        let rightFoot = BodyZone.classify(normalizedPoint: CGPoint(x: 0.58, y: 0.16))
        precondition(rightFoot.zone == .foot && rightFoot.side == .right)

        // Mirrored sprite: nose shifts to left side (x=0.30, y=0.66)
        let mirroredNose = BodyZone.classify(normalizedPoint: CGPoint(x: 0.30, y: 0.66), mirrored: true)
        precondition(mirroredNose.zone == .nose)
        for zone in BodyZone.allCases {
            precondition(BodyZone.classify(normalizedPoint: zone.canonicalPoint).zone == zone)
        }
        print("PASS 六大身体热区（头顶/左右耳/鼻子/肚子/左右手/左右脚）及镜像坐标分类精确校验")
    }

    static func testPerZoneRotatingReactionsAndSatiety() {
        let engine = ClickEscalationEngine(burstWindow: 4.0, annoyedHoldSeconds: 4.0)
        var t = 10.0

        for zone in BodyZone.allCases {
            var seen: [TouchReactionKind] = []
            for _ in 0..<3 {
                let d = engine.registerTap(zone: zone, side: .left, isFull: false, at: t)
                precondition(d.tier == .single && d.zone == zone)
                seen.append(d.reaction)
                t += 6.0
            }
            precondition(Set(seen).count == 3, "Zone \(zone) should rotate 3 unique reactions, got \(seen)")
        }

        // Directional mirror check for hands & feet
        let lh = engine.registerTap(zone: .hand, side: .left, isFull: false, at: t); t += 6.0
        let rh = engine.registerTap(zone: .hand, side: .right, isFull: false, at: t); t += 6.0
        precondition(!lh.shouldMirror && rh.shouldMirror, "Right hand click should mirror directional hand animation")

        let leftTuck = ClickEscalationEngine().registerTap(zone: .foot, side: .left, isFull: false, at: t)
        let rightTuck = ClickEscalationEngine().registerTap(zone: .foot, side: .right, isFull: false, at: t)
        precondition(leftTuck.reaction == .footTuck && !leftTuck.shouldMirror)
        precondition(rightTuck.reaction == .footTuck && rightTuck.shouldMirror)

        // Belly satiety check
        var hungrySet: Set<TouchReactionKind> = []
        var fullSet: Set<TouchReactionKind> = []
        for _ in 0..<3 {
            let h = engine.registerTap(zone: .belly, side: .center, isFull: false, at: t)
            precondition(h.state == .touched)
            hungrySet.insert(h.reaction); t += 6.0
        }
        for _ in 0..<3 {
            let f = engine.registerTap(zone: .belly, side: .center, isFull: true, at: t)
            precondition(f.state == .happy)
            fullSet.insert(f.reaction); t += 6.0
        }
        precondition(hungrySet.isDisjoint(with: fullSet))
        print("PASS 6分区3态轮换 + 左右手脚方向镜像 + 肚子饱腹差异反馈校验")
    }

    static func testDifferentBodyPartsStartNewClickBursts() {
        let engine = ClickEscalationEngine()
        let taps: [(BodyZone, ClickHorizontalSide, TouchReactionKind)] = [
            (.headTop, .center, .headEnjoy),
            (.ear, .left, .earTwitch),
            (.nose, .right, .noseRecoil),
            (.belly, .center, .bellyTickle),
            (.hand, .left, .handWave),
            (.hand, .right, .handReach),
            (.foot, .left, .footTuck),
            (.foot, .right, .footHop)
        ]

        for (i, (zone, side, reaction)) in taps.enumerated() {
            let decision = engine.registerTap(zone: zone, side: side, isFull: false, at: Double(i) * 0.5)
            precondition(decision.tier == .single && decision.recentTapCount == 1 && decision.reaction == reaction,
                         "Switching to \(zone)/\(side) should play its own reaction, got \(decision.reaction)")
        }

        let sameFoot = engine.registerTap(zone: .foot, side: .right, isFull: false, at: 4)
        precondition(sameFoot.tier == .consecutive && sameFoot.reaction.clipID == "combo_confused")
        let otherFoot = engine.registerTap(zone: .foot, side: .left, isFull: false, at: 4.5)
        precondition(otherFoot.tier == .single && otherFoot.reaction == .footStomp)
        print("PASS 快速轮点不同部位时各自播放单击动作，同一侧连点仍触发困惑互动")
    }

    static func testClickEscalationTiersAndAnnoyedRecovery() {
        let engine = ClickEscalationEngine(burstWindow: 4.5, annoyedHoldSeconds: 4.0)
        let d1 = engine.registerTap(zone: .headTop, side: .center, isFull: false, at: 100.0)
        precondition(d1.tier == .single && d1.state == .happy)
        let d2 = engine.registerTap(zone: .headTop, side: .center, isFull: false, at: 100.8)
        precondition(d2.tier == .consecutive && d2.state == .happy)
        let d3 = engine.registerTap(zone: .headTop, side: .center, isFull: false, at: 101.5)
        precondition(d3.tier == .consecutive && d3.state == .happy && d3.recentTapCount == 3)
        let d4 = engine.registerTap(zone: .headTop, side: .center, isFull: false, at: 102.1)
        precondition(d4.tier == .annoyed && d4.state == .annoyed)
        let d5 = engine.registerTap(zone: .foot, side: .left, isFull: false, at: 103.0)
        precondition(d5.tier == .annoyed && d5.reaction != d4.reaction)
        precondition(!engine.isCurrentlyAnnoyed(at: 108.0))
        let d6 = engine.registerTap(zone: .headTop, side: .center, isFull: false, at: 108.5)
        precondition(d6.tier == .single && d6.state == .happy)
        print("PASS 连续点击分级（单次→2~3次开心/困惑→4+次轻微抗议轮换→静置恢复）校验")
    }

    static func testSustainedThreePhaseIdleAndNaturalInterruption() {
        // 1. Verify natural lifelike hold duration ranges required by V1.5 spec
        precondition(IdleActionKind.sitRest.holdDurationRange == (8.0 ... 20.0))
        precondition(IdleActionKind.dozeStartle.holdDurationRange == (5.0 ... 12.0))
        precondition(IdleActionKind.paceSpot.holdDurationRange == (2.0 ... 4.0))
        precondition(IdleActionKind.lookAround.holdDurationRange == (2.0 ... 3.0))
        precondition(IdleActionKind.stretch.holdDurationRange == (2.0 ... 3.0))
        precondition(IdleActionKind.groomFur.holdDurationRange == (2.0 ... 4.0))
        precondition(IdleActionKind.sitRest.requiresPostureExitOnTap)
        precondition(IdleActionKind.dozeStartle.requiresPostureExitOnTap)
        precondition(!IdleActionKind.paceSpot.requiresPostureExitOnTap)
        precondition(IdleActionKind.happyHop.holdDurationRange == nil)

        // 2. Full enter -> multi-cycle loop -> exit progression (e.g., 10s sit rest at 24fps)
        let tracker = SustainedPhaseTracker(frameCount: 30, loopRange: 10 ... 19, holdDuration: 10.0)
        precondition(tracker.phase == .enter && tracker.isInterruptibleSustained)
        var idx = 0
        var now = 100.0
        var sawEnter = false, sawLoop = false, sawExit = false, finished = false
        for _ in 0..<400 {
            let step = tracker.advance(from: idx, now: now, loopSingleClip: false)
            if step.nextPhase == .enter { sawEnter = true }
            if step.nextPhase == .loop { sawLoop = true }
            if step.nextPhase == .exit { sawExit = true }
            idx = step.nextIndex
            now += 1.0 / 24.0
            if step.finished {
                finished = true
                break
            }
        }
        precondition(sawEnter && sawLoop && sawExit && finished, "3-phase lifecycle incomplete")
        precondition(tracker.loopCyclesCompleted >= 20, "Expected multi-cycle loop during 10s sit rest, got \(tracker.loopCyclesCompleted)")

        // 3. Natural tap interruption during loop -> immediate jump to exit at snappy speedMultiplier
        let interruptTracker = SustainedPhaseTracker(frameCount: 30, loopRange: 10 ... 19, holdDuration: 15.0)
        var i2 = 0
        var t2 = 200.0
        while interruptTracker.phase != .loop {
            let s = interruptTracker.advance(from: i2, now: t2, loopSingleClip: false)
            i2 = s.nextIndex
            t2 += 1.0 / 24.0
        }
        let jumpIdx = interruptTracker.requestEarlyExit(speedMultiplier: 1.85)
        precondition(jumpIdx == 20 && interruptTracker.phase == .exit && !interruptTracker.isInterruptibleSustained)
        var exitSteps = 0
        var exitDone = false
        i2 = jumpIdx!
        for _ in 0..<20 {
            let s = interruptTracker.advance(from: i2, now: t2, loopSingleClip: false)
            precondition(s.speedMultiplier == 1.85)
            i2 = s.nextIndex
            exitSteps += 1
            if s.finished {
                exitDone = true
                break
            }
        }
        precondition(exitDone && exitSteps == 10, "Expected crisp 10-frame exit after tap interrupt, got \(exitSteps)")
        print("PASS 三段式持续待机（enter→自然循环→exit）与真实生活时长/自然点击中断状态机校验")
    }
}
