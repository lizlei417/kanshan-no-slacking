import AppKit

enum Mode: String { case idle, focus, supervision, result, feeding, ai, growth }
enum PetEvent { case mode(Mode), action(String), pat, random(String), sleep(Bool) }

enum TapHandlingOutcome: Equatable {
    case reacted(TapDecision)
    case wakingFromIdle(zone: BodyZone, fromAction: IdleActionKind, bubbleText: String)
    case busyEating(zone: BodyZone, bubbleText: String)
    case busyFull(zone: BodyZone, bubbleText: String)
    case suppressedByPriority
}

enum GalleryPreviewResult: Equatable {
    case started(clipID: String)
    case queued(clipID: String, reason: String)
    case blocked(reason: String)
    case clipMissing
}

final class Behavior {
    let player: Player
    let escalation = ClickEscalationEngine()

    private(set) var mode = Mode.idle
    private(set) var petState: PetLifecycleState = .idle
    private(set) var activeIdleAction: IdleActionKind? = nil
    private(set) var activeTouchReaction: TouchReactionKind? = nil
    private(set) var lastBodyZone: BodyZone? = nil
    private(set) var lastClickTier: ClickTier? = nil
    private(set) var isDraggingPet: Bool = false
    private(set) var isGalleryPreviewing: Bool = false
    private(set) var activePreviewClipID: String? = nil

    /// Supplies whether Liu Kanshan is currently satisfied / recently fed.
    var isFullProvider: (() -> Bool)?
    /// Sets visually-correct horizontal mirror ONLY for symmetric left/right limb feedback.
    var onMirrorChanged: ((Bool) -> Void)?
    /// Notifies observers/debug panels whenever lifecycle state changes.
    var onStateChanged: ((PetLifecycleState) -> Void)?
    /// Notifies UI overlay when a queued tap completes right after a natural posture wake-up exit.
    var onDeferredTapOutcome: ((TapHandlingOutcome) -> Void)?
    /// Reports real (non-preview) gameplay animations to the collection system. Never fires for gallery previews.
    var onRealAnimationPlayed: ((String, PetAnimationTriggerSource) -> Void)?
    /// Checks whether the user is still viewing the Collection Gallery before playing a deferred preview request.
    var isGalleryVisibleProvider: (() -> Bool)?
    /// Notifies the Collection Gallery UI when preview playback starts/ends.
    var onPreviewStateChanged: ((String?) -> Void)?

    private struct PendingGalleryPreview {
        let clipID: String
        let holdSeconds: Double?
    }
    private var pendingPreviewRequest: PendingGalleryPreview?

    private struct PendingTapInterrupt {
        let point: CGPoint
        let mirrored: Bool
        let rapidWeight: Int
        let timestamp: Double
    }
    private var pendingTapInterrupt: PendingTapInterrupt?

    private var resultFollowUp: String?
    private var feedingFollowUp: String?
    private var studyBase = "reading"
    private var supervisionCue: String?
    private var sleeping = false
    private var priority = 0
    private var suspended = [(String, Int, (Int, Double))]()
    private var annoyedRecoveryTimer: Timer?
    private var transitionToken = 0
    private var recentlyFedUntil: Double = 0

    var isFullNow: Bool {
        if petState == .full || ProcessInfo.processInfo.systemUptime < recentlyFedUntil {
            return true
        }
        return isFullProvider?() ?? false
    }

    var activeMode: Mode {
        switch player.clip.category {
        case "学习专注": return .focus
        case "分心监督": return .supervision
        case "任务结果": return .result
        case "喂养互动": return .feeding
        case "特殊状态": return player.clip.id == "ai_reply" ? .ai : .growth
        default: return mode
        }
    }

    #if DEBUG
    func resetPreview(_ context: Mode) {
        clearTransientState(resetEscalation: true)
        feedingFollowUp = nil
        mode = context
        sleeping = false
        suspended.removeAll()
        restore()
    }
    func preview(_ id: String) {
        clearTransientState(resetEscalation: false)
        feedingFollowUp = nil
        suspended.removeAll()
        priority = 3
        player.play(id, once: false)
    }
    #endif

    init(_ player: Player) {
        self.player = player
        player.finished = { [weak self] in self?.complete() }
    }

    private var base: String {
        switch mode {
        case .idle: return sleeping ? "sleep" : "idle"
        case .focus: return studyBase
        case .supervision: return "stern"
        case .feeding: return "hungry"
        case .result, .ai, .growth: return "idle"
        }
    }

    private func setState(_ next: PetLifecycleState) {
        if petState != next {
            petState = next
            onStateChanged?(next)
        }
    }

    private func clearGalleryPreviewState(clearPending: Bool) {
        let wasPreviewing = isGalleryPreviewing || activePreviewClipID != nil
        isGalleryPreviewing = false
        activePreviewClipID = nil
        if clearPending {
            pendingPreviewRequest = nil
        }
        if wasPreviewing {
            onPreviewStateChanged?(nil)
        }
    }

    private func clearTransientState(resetEscalation: Bool, clearPendingPreview: Bool = true) {
        annoyedRecoveryTimer?.invalidate()
        annoyedRecoveryTimer = nil
        transitionToken += 1
        activeIdleAction = nil
        activeTouchReaction = nil
        pendingTapInterrupt = nil
        clearGalleryPreviewState(clearPending: clearPendingPreview)
        onMirrorChanged?(false)
        if resetEscalation {
            escalation.reset()
        }
    }

    /// Plays a collected action on the real desktop pet in strict visual-preview isolation:
    /// - Never invokes real business events (no economy, focus, feeding, sound, or unlock mutations).
    /// - Lower priority than urgent supervision, focus settlement, and active feeding.
    /// - Immediately preempted by any real supervision alarm or higher-priority event.
    @discardableResult
    func playGalleryPreview(clipID: String, holdSeconds: Double? = nil) -> GalleryPreviewResult {
        guard let clip = player.assets.byID[clipID] else { return .clipMissing }

        // Emergency supervision, active distraction warnings, or task settlement always take precedence.
        if petState == .supervision || supervisionCue != nil || priority >= 4 {
            pendingPreviewRequest = nil
            return .blocked(reason: "正在进行专注监督或任务结算，稍后再演示吧～")
        }

        // Feeding or dragging cannot be interrupted mid-sequence; retain only the latest preview request.
        if petState == .eating || petState == .full || priority == 3 || isDraggingPet {
            pendingPreviewRequest = PendingGalleryPreview(clipID: clipID, holdSeconds: holdSeconds)
            return .queued(clipID: clipID, reason: "看山正在忙，完成后立刻为你演示～")
        }

        // Safe to preview immediately (idle, idleAction, sleeping, calm focus base, casual touch, or replacing an existing preview).
        clearTransientState(resetEscalation: false, clearPendingPreview: true)
        priority = 2
        isGalleryPreviewing = true
        activePreviewClipID = clipID
        onPreviewStateChanged?(clipID)

        if clip.sustainedLoopRange != nil {
            let hold = holdSeconds ?? min(2.4, clip.sustainedHoldRangeSeconds?.lowerBound ?? 2.2)
            player.playSustained(clipID, holdDuration: max(0.6, hold))
        } else {
            player.play(clipID, once: true)
        }
        return .started(clipID: clipID)
    }

    func setDragging(_ dragging: Bool) {
        isDraggingPet = dragging
        if dragging && (petState == .idleAction || isGalleryPreviewing) {
            // Settle cleanly back to idle when picked up for dragging so animations don't fight drag
            restore()
        }
    }

    func focusCue(_ id: String, active: Bool = true) {
        clearTransientState(resetEscalation: false, clearPendingPreview: true)
        feedingFollowUp = nil
        suspended.removeAll()
        resultFollowUp = nil
        if ["typing", "reading", "writing", "timer", "checklist"].contains(id) { studyBase = id }
        supervisionCue = ["alarm", "stern", "clock_warn", "remind", "notice"].contains(id) ? id : nil
        mode = active ? .focus : .idle
        priority = id == "alarm" ? 6 : 0
        if supervisionCue != nil {
            setState(.supervision)
        } else {
            setState(active ? .focus : (sleeping ? .sleeping : .idle))
        }
        player.play(id, once: id == "refocus")
        if id != "idle" {
            onRealAnimationPlayed?(id, .focusSupervision)
        }
    }

    private func restore() {
        let queuedPreview = pendingPreviewRequest
        clearTransientState(resetEscalation: false, clearPendingPreview: false)
        priority = supervisionCue == "alarm" ? 6 : 0
        if supervisionCue != nil {
            pendingPreviewRequest = nil
            setState(.supervision)
        } else {
            switch mode {
            case .idle: setState(sleeping ? .sleeping : .idle)
            case .focus: setState(.focus)
            case .supervision: setState(.supervision)
            case .feeding: setState(.eating)
            case .result: setState(.result)
            case .ai, .growth: setState(.idle)
            }
        }
        // If a single preview request was queued while busy and the user is still in the gallery, play it now.
        if let queued = queuedPreview,
           supervisionCue == nil,
           priority <= 1,
           !isDraggingPet,
           isGalleryVisibleProvider?() == true
        {
            pendingPreviewRequest = nil
            _ = playGalleryPreview(clipID: queued.clipID, holdSeconds: queued.holdSeconds)
            return
        }
        pendingPreviewRequest = nil
        player.play(supervisionCue ?? base, once: false)
    }

    func announce(_ result: Outcome, leveledUp: Bool = false) {
        focusCue("idle", active: false)
        if leveledUp {
            resultFollowUp = "level_up"
        } else {
            resultFollowUp = result == .failed ? "comfort" : result == .early ? nil : "reward"
        }
        setState(.result)
        send(.action(result == .perfect ? "perfect" : result == .success ? "success" : result == .failed ? "fail" : "comfort"))
    }

    /// Triggers priority-3 feeding sequence (`eating` -> `full` -> restore) cleanly.
    func startFeeding(isDrink: Bool = false, satietyDuration: Double = 600) {
        guard priority < 4 else { return }
        clearTransientState(resetEscalation: true)
        sleeping = false
        recentlyFedUntil = ProcessInfo.processInfo.systemUptime + satietyDuration
        feedingFollowUp = "full"
        priority = 3
        setState(.eating)
        let clipID = isDrink && player.assets.byID["drink"] != nil ? "drink" : "eat"
        player.play(clipID, once: true)
    }

    /// Plays one of the dedicated frame-by-frame idle animations end-to-end (idle -> action -> idle),
    /// using 3-phase sustained enter -> loop -> exit playback when configured.
    @discardableResult
    func triggerIdleAction(_ action: IdleActionKind, holdDurationOverride: Double? = nil) -> Bool {
        guard !isDraggingPet, mode == .idle, !sleeping, priority == 0, petState == .idle else { return false }
        guard let clip = player.assets.byID[action.clipID] else { return false }

        clearTransientState(resetEscalation: false)
        priority = 1
        activeIdleAction = action
        setState(.idleAction)

        if clip.sustainedLoopRange != nil {
            let range = clip.sustainedHoldRangeSeconds ?? action.holdDurationRange ?? (2.0 ... 3.0)
            let hold = holdDurationOverride ?? Double.random(in: range)
            player.playSustained(action.clipID, holdDuration: max(0.05, hold))
        } else {
            player.play(action.clipID, once: true)
        }
        onRealAnimationPlayed?(action.clipID, .idleAutonomous)
        return true
    }

    /// Handles a 6-zone tap at normalized view coordinates (bottom-left 0...1).
    /// Respects feeding/supervision priorities, naturally wakes long seated/dozing idle poses,
    /// and escalates single -> consecutive -> cute annoyed.
    @discardableResult
    func handleTap(
        normalizedPoint: CGPoint,
        mirrored: Bool = false,
        rapidWeight: Int = 1,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> TapHandlingOutcome {
        let (zone, side) = BodyZone.classify(normalizedPoint: normalizedPoint, mirrored: mirrored)
        lastBodyZone = zone

        // Feeding (`eating` / `full`) has higher priority than casual touch — never deadlock or cut off!
        if petState == .eating {
            return .busyEating(zone: zone, bubbleText: "唔姆唔姆～让我先把嘴里这口吃完呀！")
        }
        if petState == .full {
            return .busyFull(zone: zone, bubbleText: "刚吃饱饱，先让我摸摸圆滚滚的小肚子～")
        }

        // Supervision / alarm / settlement (priority >= 3) take precedence over casual clicks.
        guard priority <= 2 else {
            return .suppressedByPriority
        }

        // Natural interruption for sustained seated/dozing idle postures:
        // smoothly exit posture first (fast natural stand-up / wake-up ~0.35s) then immediately play touch reaction.
        if petState == .idleAction,
           let active = activeIdleAction,
           active.requiresPostureExitOnTap,
           player.isInSustainedLoopOrEnter
        {
            pendingTapInterrupt = PendingTapInterrupt(
                point: normalizedPoint,
                mirrored: mirrored,
                rapidWeight: rapidWeight,
                timestamp: now
            )
            _ = player.requestEarlyExit(speedMultiplier: 1.85)
            return .wakingFromIdle(zone: zone, fromAction: active, bubbleText: active.wakeBubbleText)
        }

        sleeping = false
        let decision = escalation.registerTap(
            zone: zone,
            side: side,
            isFull: isFullNow,
            at: now,
            rapidWeight: rapidWeight
        )
        lastClickTier = decision.tier

        clearTransientState(resetEscalation: false)
        priority = 2
        activeTouchReaction = decision.reaction
        setState(decision.state)
        onMirrorChanged?(decision.shouldMirror)

        let clipID = player.assets.byID[decision.reaction.clipID] != nil ? decision.reaction.clipID : "pat"
        // Every non-looping clip plays its full frame-by-frame lead-in -> action -> lead-out -> idle sequence!
        player.play(clipID, once: true)

        if decision.state == .annoyed {
            scheduleAnnoyedRecovery(after: decision.annoyedHoldDuration, token: transitionToken)
        }
        return .reacted(decision)
    }

    private func scheduleAnnoyedRecovery(after delay: Double, token: Int) {
        annoyedRecoveryTimer?.invalidate()
        let recovery = Timer(timeInterval: max(0.2, delay), repeats: false) { [weak self] _ in
            guard let self, self.transitionToken == token else { return }
            self.annoyedRecoveryTimer = nil
            self.escalation.reset()
            self.restore()
        }
        annoyedRecoveryTimer = recovery
        RunLoop.main.add(recovery, forMode: .common)
    }

    private func complete() {
        // If a user tapped during a sustained seated/dozing idle posture and we just finished standing/waking up,
        // immediately play the queued touch reaction seamlessly!
        if let pending = pendingTapInterrupt {
            pendingTapInterrupt = nil
            activeIdleAction = nil
            priority = 0
            setState(.idle)
            let outcome = handleTap(
                normalizedPoint: pending.point,
                mirrored: pending.mirrored,
                rapidWeight: pending.rapidWeight,
                now: ProcessInfo.processInfo.systemUptime
            )
            onDeferredTapOutcome?(outcome)
            return
        }

        // If annoyed cooldown is still active after the protest clip finished, hold stern gently until cooldown ends
        if petState == .annoyed, escalation.isCurrentlyAnnoyed(at: ProcessInfo.processInfo.systemUptime) {
            if player.assets.byID["stern"] != nil && player.clip.id != "stern" {
                player.play("stern", once: false)
            }
            return
        }

        if let nextFeed = feedingFollowUp {
            feedingFollowUp = nil
            priority = 3
            setState(nextFeed == "full" ? .full : .eating)
            player.play(nextFeed, once: true)
            onRealAnimationPlayed?(nextFeed, .feeding(foodID: "followup"))
            return
        }
        if let next = resultFollowUp {
            resultFollowUp = nil
            send(.action(next))
            return
        }
        // Gallery preview finished its full cycle: restore cleanly to prior state without triggering business logic.
        if isGalleryPreviewing {
            restore()
            return
        }
        // A one-shot reminder holds its last frame until the next business event.
        if supervisionCue == player.clip.id, !player.clip.loop { return }
        if let (id, p, cursor) = suspended.popLast() {
            priority = p
            player.play(id, once: true, from: cursor)
        } else {
            restore()
        }
    }

    func send(_ event: PetEvent) {
        var id: String
        var p: Int
        switch event {
        case .mode(let next):
            clearTransientState(resetEscalation: false)
            feedingFollowUp = nil
            supervisionCue = nil
            mode = next
            sleeping = false
            suspended.removeAll()
            if priority < 4 { restore() }
            return
        case .sleep(let value):
            guard mode == .idle, value != sleeping else { return }
            sleeping = value
            if priority <= 1 { restore() }
            return
        case .pat:
            clearTransientState(resetEscalation: false)
            sleeping = false
            id = "pat"
            p = 2
        case .random(let action):
            guard mode == .idle, !sleeping, priority == 0 else { return }
            id = action
            p = 1
        case .action(let action):
            guard let clip = player.assets.byID[action] else { return }
            id = action
            p = action == "alarm" ? 6 : clip.category == "任务结果" ? 5 : clip.category == "分心监督" ? 4 : 3
        }
        // A completed task must still be announced after an urgent alarm.
        if p == 5 && priority == 6 {
            suspended.removeAll()
            suspended.append((id, p, (0, Double(player.assets.byID[id]!.durations_ms[0]) / 1000)))
            return
        }
        guard p >= priority else { return }
        if p > priority, priority >= 3 {
            suspended.append((player.clip.id, priority, player.cursor))
        }
        clearTransientState(resetEscalation: false)
        priority = p
        switch event {
        case .pat:
            setState(.happy)
        case .random:
            setState(.idleAction)
        case .action(let action):
            if action == "eat" || action == "drink" {
                setState(.eating)
            } else if action == "full" {
                setState(.full)
            } else if p >= 5 {
                setState(.result)
            } else if p == 4 {
                setState(.supervision)
            }
        default:
            break
        }
        player.play(id, once: true)
        let source: PetAnimationTriggerSource
        switch event {
        case .pat:
            source = .bodyTouch(zone: .headTop, tier: .consecutive)
        case .random:
            source = .idleAutonomous
        case .action(let action):
            if action == "level_up" {
                source = .growthLevelUp
            } else if action == "ai_reply" {
                source = .aiCompanion
            } else if action == "gift" {
                source = .giftEvent
            } else if p >= 5 {
                source = .focusSettlement
            } else if p == 4 {
                source = .focusSupervision
            } else {
                source = .other
            }
        default:
            source = .other
        }
        onRealAnimationPlayed?(id, source)
    }
}

final class Autonomy {
    let behavior: Behavior
    let scheduler = IdleActionScheduler()
    private(set) var triggeredHistory: [(time: Double, action: IdleActionKind)] = []

    init(_ behavior: Behavior) {
        self.behavior = behavior
        reset()
    }

    func reset() {
        scheduler.reset(now: ProcessInfo.processInfo.systemUptime)
    }

    func tick(enabled: Bool, interactionBusy: Bool = false) {
        guard enabled, behavior.mode == .idle else {
            behavior.send(.sleep(false))
            return
        }
        let idleSeconds = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: .init(rawValue: UInt32.max)!
        )
        behavior.send(.sleep(idleSeconds >= 300))

        guard !interactionBusy, !behavior.isDraggingPet, behavior.petState == .idle, idleSeconds < 300 else {
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let chosen = scheduler.pickNext(at: now) {
            if behavior.triggerIdleAction(chosen) {
                triggeredHistory.append((time: now, action: chosen))
                if triggeredHistory.count > 120 {
                    triggeredHistory.removeFirst(triggeredHistory.count - 120)
                }
            }
        }
    }
}
