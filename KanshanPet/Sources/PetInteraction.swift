import CoreGraphics
import Foundation

// MARK: - V0.5 Lifecycle State

/// Explicit high-level pet state machine for V0.5 dynamic idle & 6-zone body interaction.
enum PetLifecycleState: String, Equatable, CaseIterable {
    case idle
    case idleAction
    case touched
    case happy
    case annoyed
    case eating
    case full
    case sleeping
    case focus
    case supervision
    case result

    var displayName: String {
        switch self {
        case .idle: return "普通待机"
        case .idleAction: return "随机待机动作"
        case .touched: return "被点击反应"
        case .happy: return "开心反馈"
        case .annoyed: return "轻微抗议"
        case .eating: return "投喂中"
        case .full: return "吃饱满足"
        case .sleeping: return "打盹休息"
        case .focus: return "专注陪伴"
        case .supervision: return "分心监督"
        case .result: return "任务结算"
        }
    }
}

// MARK: - 6 Body Zones & Normalized Hit Testing

enum ClickHorizontalSide: String, Equatable {
    case left
    case center
    case right
}

enum BodyZone: String, CaseIterable, Equatable {
    case headTop
    case ear
    case nose
    case belly
    case hand
    case foot

    var displayName: String {
        switch self {
        case .headTop: return "头顶"
        case .ear: return "耳朵"
        case .nose: return "鼻子"
        case .belly: return "肚子"
        case .hand: return "左右手"
        case .foot: return "左右脚"
        }
    }

    /// Canonical normalized hit point (bottom-left origin, 0...1) for testing & debug overlays.
    var canonicalPoint: CGPoint {
        switch self {
        case .headTop: return CGPoint(x: 0.49, y: 0.75)
        case .ear: return CGPoint(x: 0.40, y: 0.82)
        case .nose: return CGPoint(x: 0.69, y: 0.66)
        case .belly: return CGPoint(x: 0.51, y: 0.40)
        case .hand: return CGPoint(x: 0.31, y: 0.40)
        case .foot: return CGPoint(x: 0.45, y: 0.16)
        }
    }

    /// Classifies a view-normalized point (x: 0 left -> 1 right, y: 0 bottom -> 1 top)
    /// into one of the six anatomical zones on Liu Kanshan's 300x300 sprite silhouette.
    /// Automatically adapts when the sprite is horizontally mirrored.
    static func classify(
        normalizedPoint point: CGPoint,
        mirrored: Bool = false
    ) -> (zone: BodyZone, side: ClickHorizontalSide) {
        let clampedX = min(max(Double(point.x), 0.0), 1.0)
        let clampedY = min(max(Double(point.y), 0.0), 1.0)
        let visualSide: ClickHorizontalSide = clampedX < 0.48 ? .left : (clampedX > 0.54 ? .right : .center)
        let x = mirrored ? (1.0 - clampedX) : clampedX
        let y = clampedY

        // 1. Left / Right Feet (y < 0.27)
        if y < 0.27 {
            let footSide: ClickHorizontalSide = clampedX < 0.51 ? .left : .right
            return (.foot, footSide)
        }

        // 2. Pointed White Ears (upper left ear & upper right ear tips)
        if y >= 0.77 && (x <= 0.46 || (x >= 0.53 && x <= 0.66)) {
            let earSide: ClickHorizontalSide = clampedX < 0.50 ? .left : .right
            return (.ear, earSide)
        }

        // 3. Head Top (crown between ears & forehead band above eye)
        if y >= 0.71 && x >= 0.33 && x <= 0.60 {
            return (.headTop, visualSide)
        }

        // 4. Big Black Nose & Front Face
        if (x >= 0.57 && y >= 0.54 && y <= 0.77)
            || (x >= 0.36 && x < 0.57 && y >= 0.54 && y < 0.71)
        {
            return (.nose, visualSide)
        }

        // 5. Center Round White Belly
        if x > 0.37 && x < 0.65 && y >= 0.27 && y < 0.54 {
            return (.belly, visualSide)
        }

        // 6. Left / Right Hands & Arms (plus side silhouette)
        let handSide: ClickHorizontalSide = clampedX < 0.50 ? .left : .right
        return (.hand, handSide)
    }
}

// MARK: - Dedicated Frame-by-Frame Idle Actions (Zero Fake Whole-Image Transforms)

/// Explicit playback phase for 3-phase sustained idle animations (enter -> loop -> exit).
enum IdlePlaybackPhase: String, Equatable {
    case none
    case single
    case enter
    case loop
    case exit
}

/// Pure deterministic state machine for 3-phase sustained animations (enter -> loop -> exit)
/// and natural interruption transitions, shared by runtime Player and unit tests.
struct SustainedPhaseStep: Equatable {
    let nextIndex: Int
    let nextPhase: IdlePlaybackPhase
    let finished: Bool
    let speedMultiplier: Double
}

final class SustainedPhaseTracker {
    let frameCount: Int
    let loopRange: ClosedRange<Int>?
    private(set) var phase: IdlePlaybackPhase
    private(set) var holdDeadline: Double = 0
    private(set) var exitRequested: Bool = false
    private(set) var exitSpeedMultiplier: Double = 1.0
    private(set) var loopCyclesCompleted: Int = 0
    private let holdDuration: Double

    init(frameCount: Int, loopRange: ClosedRange<Int>?, holdDuration: Double) {
        self.frameCount = max(1, frameCount)
        if let lr = loopRange, lr.lowerBound >= 0, lr.upperBound > lr.lowerBound, lr.upperBound < frameCount - 1 {
            self.loopRange = lr
            self.phase = lr.lowerBound == 0 ? .loop : .enter
        } else {
            self.loopRange = nil
            self.phase = .single
        }
        self.holdDuration = max(0.0, holdDuration)
    }

    var isInterruptibleSustained: Bool {
        loopRange != nil && (phase == .enter || phase == .loop)
    }

    func beginLoopClock(at now: Double) {
        if phase == .loop && holdDeadline == 0 {
            holdDeadline = now + holdDuration
        }
    }

    /// Requests a natural early exit (e.g. user tap during sit/doze) with snappy speedMultiplier.
    /// Returns an immediate frame jump index if we are already inside the loop and can transition right into exit.
    @discardableResult
    func requestEarlyExit(speedMultiplier: Double = 1.8) -> Int? {
        exitRequested = true
        exitSpeedMultiplier = max(1.0, speedMultiplier)
        guard let lr = loopRange else { return nil }
        if phase == .loop {
            phase = .exit
            return min(frameCount - 1, lr.upperBound + 1)
        }
        if phase == .enter {
            // Still entering posture: smoothly jump into exit tail so we stand back up promptly
            phase = .exit
            return min(frameCount - 1, lr.upperBound + 1)
        }
        return nil
    }

    func advance(from currentIndex: Int, now: Double, loopSingleClip: Bool) -> SustainedPhaseStep {
        guard let lr = loopRange else {
            let next = currentIndex + 1
            if next >= frameCount {
                if loopSingleClip {
                    return SustainedPhaseStep(nextIndex: 0, nextPhase: .single, finished: false, speedMultiplier: 1.0)
                }
                return SustainedPhaseStep(nextIndex: frameCount - 1, nextPhase: .single, finished: true, speedMultiplier: 1.0)
            }
            return SustainedPhaseStep(nextIndex: next, nextPhase: .single, finished: false, speedMultiplier: 1.0)
        }

        switch phase {
        case .enter:
            let next = currentIndex + 1
            if exitRequested {
                phase = .exit
                return SustainedPhaseStep(nextIndex: min(frameCount - 1, lr.upperBound + 1), nextPhase: .exit, finished: false, speedMultiplier: exitSpeedMultiplier)
            }
            if next >= lr.lowerBound {
                phase = .loop
                holdDeadline = now + holdDuration
                return SustainedPhaseStep(nextIndex: lr.lowerBound, nextPhase: .loop, finished: false, speedMultiplier: 1.0)
            }
            return SustainedPhaseStep(nextIndex: next, nextPhase: .enter, finished: false, speedMultiplier: 1.0)

        case .loop:
            if holdDeadline == 0 {
                holdDeadline = now + holdDuration
            }
            if exitRequested {
                phase = .exit
                return SustainedPhaseStep(nextIndex: min(frameCount - 1, lr.upperBound + 1), nextPhase: .exit, finished: false, speedMultiplier: exitSpeedMultiplier)
            }
            if currentIndex >= lr.upperBound {
                loopCyclesCompleted += 1
                if now < holdDeadline {
                    return SustainedPhaseStep(nextIndex: lr.lowerBound, nextPhase: .loop, finished: false, speedMultiplier: 1.0)
                }
                phase = .exit
                return SustainedPhaseStep(nextIndex: min(frameCount - 1, lr.upperBound + 1), nextPhase: .exit, finished: false, speedMultiplier: exitSpeedMultiplier)
            }
            return SustainedPhaseStep(nextIndex: currentIndex + 1, nextPhase: .loop, finished: false, speedMultiplier: 1.0)

        case .exit, .single, .none:
            let next = currentIndex + 1
            if next >= frameCount {
                return SustainedPhaseStep(nextIndex: frameCount - 1, nextPhase: .exit, finished: true, speedMultiplier: exitSpeedMultiplier)
            }
            return SustainedPhaseStep(nextIndex: next, nextPhase: .exit, finished: false, speedMultiplier: exitSpeedMultiplier)
        }
    }
}

enum IdleActionKind: String, CaseIterable, Equatable {
    // 12 dedicated 3x3 frame-by-frame limb animations (V1.5: original 9 + candidate batch 3)
    case breatheBlink
    case lookAround
    case headTiltCurious
    case stretch
    case rubEyes
    case scratchHead
    case happyHop
    case groomFur
    case lookFeet
    case paceSpot
    case sitRest
    case dozeStartle
    // 2 repaired official V1.0 frame-by-frame idle animations
    case happySway
    case sleepyYawn

    var displayName: String {
        switch self {
        case .breatheBlink: return "自然呼吸与眨眼"
        case .lookAround: return "左右张望"
        case .headTiltCurious: return "歪头好奇"
        case .stretch: return "伸懒腰"
        case .rubEyes: return "揉眼睛"
        case .scratchHead: return "挠脑袋"
        case .happyHop: return "开心小跳"
        case .groomFur: return "整理毛发"
        case .lookFeet: return "低头看脚"
        case .paceSpot: return "原地踱步"
        case .sitRest: return "坐下休息"
        case .dozeStartle: return "打瞌睡惊醒"
        case .happySway: return "开心摇晃"
        case .sleepyYawn: return "打哈欠困困"
        }
    }

    /// Real frame-by-frame clip ID in manifest.json (100% solid limb frames, zero fake transforms).
    var clipID: String {
        switch self {
        case .breatheBlink: return "idle_breathe_blink"
        case .lookAround: return "idle_look_around"
        case .headTiltCurious: return "idle_head_tilt_curious"
        case .stretch: return "idle_stretch"
        case .rubEyes: return "idle_rub_eyes"
        case .scratchHead: return "idle_scratch_head"
        case .happyHop: return "idle_happy_hop"
        case .groomFur: return "idle_groom_fur"
        case .lookFeet: return "idle_look_feet"
        case .paceSpot: return "idle_pace_spot"
        case .sitRest: return "idle_sit_rest"
        case .dozeStartle: return "idle_doze_startle"
        case .happySway: return "sway"
        case .sleepyYawn: return "yawn"
        }
    }

    /// Subtle daily actions carry higher weight; bigger actions (hop/stretch/sit/doze/yawn) stay light & non-distracting.
    var weight: Int {
        switch self {
        case .breatheBlink: return 5
        case .lookAround, .headTiltCurious, .lookFeet, .groomFur: return 3
        case .rubEyes, .scratchHead, .paceSpot, .happySway: return 2
        case .stretch, .happyHop, .sitRest, .dozeStartle, .sleepyYawn: return 1
        }
    }

    /// Per-action minimum cooldown in seconds to avoid repetitive spam.
    var cooldown: Double {
        switch self {
        case .breatheBlink: return 16.0
        case .happyHop, .stretch, .sitRest, .dozeStartle, .sleepyYawn: return 48.0
        default: return 28.0
        }
    }

    /// Natural lifelike hold duration range (seconds) for sustained 3-phase (enter -> loop -> exit) idle actions.
    /// Quick reactions & brief micro-actions return nil and play once cleanly end-to-end.
    var holdDurationRange: ClosedRange<Double>? {
        switch self {
        case .sitRest: return 8.0 ... 20.0
        case .dozeStartle: return 5.0 ... 12.0
        case .paceSpot: return 2.0 ... 4.0
        case .lookAround: return 2.0 ... 3.0
        case .stretch: return 2.0 ... 3.0
        case .groomFur: return 2.0 ... 4.0
        default: return nil
        }
    }

    /// Whether tapping during this sustained posture should play a fast natural stand-up/wake-up exit
    /// before executing the touch reaction (prevents jarring seated/dozing-to-standing snaps).
    var requiresPostureExitOnTap: Bool {
        switch self {
        case .sitRest, .dozeStartle: return true
        default: return false
        }
    }

    /// Immediate lifelike wake-up acknowledgement copy when user clicks during a long sit or doze.
    var wakeBubbleText: String {
        switch self {
        case .sitRest: return "唔～休息得真舒服，我这就站起来陪你！"
        case .dozeStartle: return "呀！醒啦醒啦～差点就睡着了呢！"
        default: return "我在这儿呢～"
        }
    }
}

/// Schedules random dedicated idle actions every 7~16 seconds with strong anti-repetition & low-distraction weights.
final class IdleActionScheduler {
    static let intervalRange: ClosedRange<Double> = 7.0 ... 16.0

    /// Optional collection gate: when set, locked coin-purchase / achievement idle clips are excluded until unlocked.
    var isClipAllowed: ((String) -> Bool)? = nil

    private(set) var nextTriggerTime: Double = 0
    private(set) var recentHistory: [IdleActionKind] = []
    private var cooldownUntil: [IdleActionKind: Double] = [:]
    private var playCounts: [IdleActionKind: Int] = [:]
    private let historyLimit = 4

    init(now: Double = ProcessInfo.processInfo.systemUptime) {
        scheduleNext(from: now)
    }

    @discardableResult
    func scheduleNext(from now: Double, interval: Double? = nil) -> Double {
        let delta = interval ?? Double.random(in: Self.intervalRange)
        nextTriggerTime = now + delta
        return delta
    }

    func reset(now: Double = ProcessInfo.processInfo.systemUptime) {
        scheduleNext(from: now)
    }

    func pickNext(at now: Double) -> IdleActionKind? {
        guard now >= nextTriggerTime else { return nil }
        scheduleNext(from: now)

        let all: [IdleActionKind]
        if let filter = isClipAllowed {
            let filtered = IdleActionKind.allCases.filter { filter($0.clipID) }
            all = filtered.isEmpty ? IdleActionKind.allCases : filtered
        } else {
            all = IdleActionKind.allCases
        }
        var candidates = all.filter { !recentHistory.contains($0) && (cooldownUntil[$0] ?? 0) <= now }
        if candidates.isEmpty {
            let last = recentHistory.last
            candidates = all.filter { $0 != last }
            if candidates.isEmpty {
                candidates = all
            }
        }

        let minPlays = candidates.map { playCounts[$0, default: 0] }.min() ?? 0
        var weightedPool: [IdleActionKind] = []
        for item in candidates {
            let plays = playCounts[item, default: 0]
            let fairnessBonus = max(1, 3 - (plays - minPlays))
            let slots = max(1, item.weight + fairnessBonus)
            weightedPool.append(contentsOf: repeatElement(item, count: slots))
        }

        guard let chosen = weightedPool.randomElement() else { return nil }
        recentHistory.append(chosen)
        if recentHistory.count > historyLimit {
            recentHistory.removeFirst(recentHistory.count - historyLimit)
        }
        cooldownUntil[chosen] = now + chosen.cooldown
        playCounts[chosen, default: 0] += 1
        return chosen
    }
}

// MARK: - 6-Zone Touch Reactions & Consecutive Click Escalation

enum ClickTier: Int, Equatable {
    case single = 1
    case consecutive = 2
    case annoyed = 3

    var displayName: String {
        switch self {
        case .single: return "单次互动"
        case .consecutive: return "连续互动"
        case .annoyed: return "高频连点抗议"
        }
    }
}

enum TouchReactionKind: String, CaseIterable, Equatable {
    // 头顶 (3 variants)
    case headEnjoy
    case headNuzzle
    case headWiggle

    // 耳朵 (3 variants)
    case earTwitch
    case earDuck
    case earCover

    // 鼻子 (3 variants)
    case noseRecoil
    case noseTilt
    case noseRub

    // 肚子 - 饱腹 / 普通 (6 variants total)
    case bellyFullRub
    case bellyFullSway
    case bellyFullGroom
    case bellyTickle
    case bellyHungryPout
    case bellyCover

    // 左右手 (3 variants, mirrored cleanly when opposite side clicked)
    case handWave
    case handReach
    case handPullback

    // 左右脚 (3 variants, directional mirror supported)
    case footTuck
    case footHop
    case footStomp

    // Consecutive Tier 2 (happy & confused)
    case comboHappyHop
    case comboHappyPat
    case comboConfusedTilt
    case comboConfusedRub

    // Rapid Tier 3 - Cute Mild Protest (3 variants)
    case protestFoldArms
    case protestDroopEars
    case protestLookAway

    var targetState: PetLifecycleState {
        switch self {
        case .headEnjoy, .headNuzzle, .headWiggle,
             .bellyFullRub, .bellyFullSway, .bellyFullGroom,
             .comboHappyHop, .comboHappyPat:
            return .happy
        case .protestFoldArms, .protestDroopEars, .protestLookAway:
            return .annoyed
        default:
            return .touched
        }
    }

    /// Real frame-by-frame clip ID in manifest.json (all repaired for seamless return to idle).
    var clipID: String {
        switch self {
        case .headEnjoy: return "touch_head_enjoy"
        case .headNuzzle: return "touch_head_nuzzle"
        case .headWiggle: return "touch_head_wiggle"
        case .earTwitch: return "touch_ear_twitch"
        case .earDuck: return "touch_ear_duck"
        case .earCover: return "touch_ear_cover"
        case .noseRecoil: return "touch_nose_recoil"
        case .noseTilt: return "curious"
        case .noseRub: return "touch_nose_rub"
        case .bellyFullRub: return "full"
        case .bellyFullSway: return "sway"
        case .bellyFullGroom: return "idle_groom_fur"
        case .bellyTickle: return "touch_belly_tickle"
        case .bellyHungryPout: return "fail"
        case .bellyCover: return "touch_belly_cover"
        case .handWave: return "remind"
        case .handReach: return "comfort"
        case .handPullback: return "touch_hand_pullback"
        case .footTuck: return "idle_look_feet"
        case .footHop: return "idle_happy_hop"
        case .footStomp: return "touch_foot_stomp"
        case .comboHappyHop: return "idle_happy_hop"
        case .comboHappyPat: return "pat"
        case .comboConfusedTilt, .comboConfusedRub: return "combo_confused"
        case .protestFoldArms: return "combo_protest"
        case .protestDroopEars: return "fail"
        case .protestLookAway: return "idle_look_around"
        }
    }

    /// Structurally symmetric left/right limb reactions may mirror horizontally for directional feedback.
    func shouldMirror(for side: ClickHorizontalSide) -> Bool {
        switch self {
        case .handWave, .handReach, .handPullback, .footTuck, .footHop, .footStomp:
            return side == .right
        default:
            return false
        }
    }

    var bubbleText: String {
        switch self {
        case .headEnjoy: return "嘿嘿，摸摸头顶最舒服啦～"
        case .headNuzzle: return "蹭蹭你～被摸头充能完成！"
        case .headWiggle: return "唔～好温暖，开心得想晃一晃！"
        case .earTwitch: return "呀！尖耳朵动了一下，有点痒痒的～"
        case .earDuck: return "呜～别捏耳朵啦，我要缩头躲一下！"
        case .earCover: return "咦？偷偷碰我耳朵干嘛呀～"
        case .noseRecoil: return "哇！别突然戳我大黑鼻子呀～"
        case .noseTilt: return "咦？戳鼻子是有什么暗号吗？"
        case .noseRub: return "揉揉鼻子～这里可是很敏感的哦。"
        case .bellyFullRub: return "吃饱饱啦～摸起来是不是圆滚滚的？"
        case .bellyFullSway: return "肚子里装满零食，开心摇摇～"
        case .bellyFullGroom: return "刚吃过小零食，顺顺毛好满足！"
        case .bellyTickle: return "哎呀好痒！别挠我肚子啦～"
        case .bellyHungryPout: return "咕噜……肚子有点空，想去小屋吃零食～"
        case .bellyCover: return "喂喂，小肚子不可以随便乱戳哦！"
        case .handWave: return "嗨～我在这儿呢，挥挥手回应你！"
        case .handReach: return "伸手击个掌？今天也一起加油吧！"
        case .handPullback: return "哎呀，小黑手被你抓到啦，收回来～"
        case .footTuck: return "呀！脚底板好痒～"
        case .footHop: return "咻——轻轻跳起来躲过踩脚！"
        case .footStomp: return "嗒！不可以欺负我的小脚丫哦～"
        case .comboHappyHop: return "哇～连着互动好开心，原地跳一下！"
        case .comboHappyPat: return "嘿嘿嘿，心情满格啦～"
        case .comboConfusedTilt: return "咦？怎么一直点我呀，发生什么事了？"
        case .comboConfusedRub: return "咦……你是在找我玩吗？"
        case .protestFoldArms: return "哼～抱手抗议三秒钟，先别连戳啦！"
        case .protestDroopEars: return "耳朵都快垂下来啦，手下留情嘛～"
        case .protestLookAway: return "左看右看……假装没被你连点哦！"
        }
    }
}

struct TapDecision: Equatable {
    let zone: BodyZone
    let side: ClickHorizontalSide
    let tier: ClickTier
    let reaction: TouchReactionKind
    let state: PetLifecycleState
    let recentTapCount: Int
    let annoyedHoldDuration: Double
    let shouldMirror: Bool
}

/// Tracks sliding-window clicks on the same body part, escalates Tier 1 -> Tier 2 -> Tier 3 (cute annoyed),
/// and rotates per-zone reactions without immediate repeats.
final class ClickEscalationEngine {
    let burstWindow: Double
    let annoyedHoldSeconds: Double

    /// Optional collection gate: when set, locked coin-purchase / achievement body reactions are excluded
    /// while preserving free fallback reactions on every body zone.
    var isClipAllowed: ((String) -> Bool)? = nil

    private struct TapRegion: Equatable {
        let zone: BodyZone
        let side: ClickHorizontalSide
    }

    private var tapRegion: TapRegion?
    private var timestamps: [Double] = []
    private var lastReactionByBucket: [String: TouchReactionKind] = [:]
    private var bucketCursor: [String: Int] = [:]
    private(set) var annoyedUntil: Double = 0

    init(burstWindow: Double = 4.5, annoyedHoldSeconds: Double = 4.2) {
        self.burstWindow = burstWindow
        self.annoyedHoldSeconds = annoyedHoldSeconds
    }

    func reset() {
        tapRegion = nil
        timestamps.removeAll()
        annoyedUntil = 0
    }

    func isCurrentlyAnnoyed(at now: Double) -> Bool {
        now < annoyedUntil
    }

    func registerTap(
        zone: BodyZone,
        side: ClickHorizontalSide,
        isFull: Bool,
        at now: Double,
        rapidWeight: Int = 1
    ) -> TapDecision {
        let region = TapRegion(
            zone: zone,
            side: zone == .ear || zone == .hand || zone == .foot ? side : .center
        )
        if tapRegion != region {
            tapRegion = region
            timestamps.removeAll()
        }
        timestamps = timestamps.filter { now - $0 <= burstWindow }
        let weight = max(1, rapidWeight)
        for _ in 0..<weight {
            timestamps.append(now)
        }
        let count = timestamps.count

        let tier: ClickTier
        if now < annoyedUntil || count >= 4 {
            tier = .annoyed
            annoyedUntil = now + annoyedHoldSeconds
        } else if count >= 2 {
            tier = .consecutive
        } else {
            tier = .single
        }

        let reaction = chooseReaction(zone: zone, isFull: isFull, tier: tier)
        return TapDecision(
            zone: zone,
            side: side,
            tier: tier,
            reaction: reaction,
            state: reaction.targetState,
            recentTapCount: count,
            annoyedHoldDuration: tier == .annoyed ? annoyedHoldSeconds : 0,
            shouldMirror: reaction.shouldMirror(for: side)
        )
    }

    private func chooseReaction(zone: BodyZone, isFull: Bool, tier: ClickTier) -> TouchReactionKind {
        let bucketKey: String
        let pool: [TouchReactionKind]

        switch tier {
        case .single:
            switch zone {
            case .headTop:
                bucketKey = "single_headTop"
                pool = [.headEnjoy, .headNuzzle, .headWiggle]
            case .ear:
                bucketKey = "single_ear"
                pool = isClipAllowed != nil ? [.earTwitch, .earCover, .earDuck] : [.earTwitch, .earDuck, .earCover]
            case .nose:
                bucketKey = "single_nose"
                pool = [.noseRecoil, .noseTilt, .noseRub]
            case .belly:
                if isFull {
                    bucketKey = "single_belly_full"
                    pool = [.bellyFullRub, .bellyFullSway, .bellyFullGroom]
                } else {
                    bucketKey = "single_belly_hungry"
                    pool = [.bellyTickle, .bellyHungryPout, .bellyCover]
                }
            case .hand:
                bucketKey = "single_hand"
                pool = [.handWave, .handReach, .handPullback]
            case .foot:
                bucketKey = "single_foot"
                pool = isClipAllowed != nil ? [.footStomp, .footTuck, .footHop] : [.footTuck, .footHop, .footStomp]
            }

        case .consecutive:
            if zone == .headTop || (zone == .belly && isFull) {
                bucketKey = "combo_happy"
                pool = [.comboHappyHop, .comboHappyPat]
            } else {
                bucketKey = "combo_confused"
                pool = [.comboConfusedTilt, .comboConfusedRub]
            }

        case .annoyed:
            bucketKey = "tier3_protest"
            pool = [.protestFoldArms, .protestDroopEars, .protestLookAway]
        }

        let effectivePool: [TouchReactionKind]
        if let filter = isClipAllowed {
            let filtered = pool.filter { filter($0.clipID) }
            effectivePool = filtered.isEmpty ? [pool[0]] : filtered
        } else {
            effectivePool = pool
        }

        let idx = bucketCursor[bucketKey, default: 0] % effectivePool.count
        var picked = effectivePool[idx]
        if picked == lastReactionByBucket[bucketKey], effectivePool.count > 1 {
            picked = effectivePool[(idx + 1) % effectivePool.count]
        }
        bucketCursor[bucketKey] = (idx + 1) % effectivePool.count
        lastReactionByBucket[bucketKey] = picked
        return picked
    }
}
