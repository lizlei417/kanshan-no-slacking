import Foundation

// MARK: - Extensible Collection Catalog Models (Loaded from Config/collection_v1.json)

enum CollectionCategoryID: String, Codable, CaseIterable, Identifiable, Equatable {
    case action
    case avatar
    case achievement

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .action: return "动作"
        case .avatar: return "头像"
        case .achievement: return "成就"
        }
    }
}

struct CollectionCategoryDescriptor: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let available: Bool
    let comingSoonText: String?
}

enum CollectionAcquisitionType: String, Codable, Equatable {
    case initial
    case natural
    case coinPurchase
    case achievement
    case hiddenInteraction

    var displayTag: String {
        switch self {
        case .initial: return "初始拥有"
        case .natural: return "自然收集"
        case .coinPurchase: return "看山币解锁"
        case .achievement: return "成就解锁"
        case .hiddenInteraction: return "隐藏互动"
        }
    }
}

enum CollectionPoolKind: String, Codable, Equatable {
    case idle
    case bodyInteraction
    case none
}

enum CollectionConditionType: String, Codable, Equatable {
    case initial
    case naturalAnimation
    case feedingAnyFood
    case coinPurchase
    // Reusable achievement & progression condition metrics (extensible for future full achievement system)
    case completedFocusTasks
    case perfectFocusTasks
    case totalEffectiveFocusSeconds
    case maxSingleEffectiveFocusSeconds
    case headTouchCount
    case totalBodyTouchCount
    case feedingCount
    case intimacyStage
    case collectedActionCount
    // Hidden body/idle interaction triggers
    case hiddenFootTouch
    case hiddenDozeWake
    case hiddenEarCover
    case hiddenEarDuck
    case hiddenComboProtest
    case hiddenComboConfused
}

struct CollectionUnlockCondition: Codable, Equatable {
    let type: CollectionConditionType
    let targetCount: Int?
    let description: String
    let hint: String?
}

struct CollectionActionEntry: Codable, Equatable, Identifiable {
    let id: String
    let sortOrder: Int
    let name: String
    let category: String
    let displayCategory: String
    let categoryOrder: Int
    let displayOrderInCategory: Int
    let description: String
    let animationID: String
    let previewHoldSeconds: Double?
    let thumbnailPath: String
    let acquisitionType: CollectionAcquisitionType
    let unlockCondition: CollectionUnlockCondition
    let price: Int
    let initiallyOwned: Bool
    let joinsRandomPool: Bool
    let poolKind: CollectionPoolKind
    let dependencyNote: String?
}

struct CollectionActionChapter: Identifiable, Equatable {
    let order: Int
    let title: String
    let entries: [CollectionActionEntry]

    var id: Int { order }
}

struct CollectionUnlockNotice: Equatable {
    let prefix: String
    let highlightedNames: [String]
    let separator: String
    let suffix: String
    let highlightSuffixOnSingle: Bool

    var plainText: String {
        prefix + highlightedNames.joined(separator: separator) + suffix
    }
}

struct CollectionConfig: Codable, Equatable {
    let schemaVersion: Int
    let specVersion: String
    let categories: [CollectionCategoryDescriptor]
    let actionEntries: [CollectionActionEntry]

    var sortedActions: [CollectionActionEntry] {
        actionEntries.sorted { $0.sortOrder < $1.sortOrder }
    }

    var groupedChapters: [CollectionActionChapter] {
        let grouped = Dictionary(grouping: actionEntries, by: \.categoryOrder)
        return grouped.keys.sorted().compactMap { order in
            guard let raw = grouped[order], !raw.isEmpty else { return nil }
            let sorted = raw.sorted {
                if $0.displayOrderInCategory != $1.displayOrderInCategory {
                    return $0.displayOrderInCategory < $1.displayOrderInCategory
                }
                return $0.sortOrder < $1.sortOrder
            }
            let title = sorted[0].displayCategory
            return CollectionActionChapter(order: order, title: title, entries: sorted)
        }
    }

    var actionByID: [String: CollectionActionEntry] {
        Dictionary(uniqueKeysWithValues: actionEntries.map { ($0.id, $0) })
    }

    var actionsByAnimationID: [String: [CollectionActionEntry]] {
        Dictionary(grouping: actionEntries, by: \.animationID)
    }

    static func load(from url: URL) throws -> CollectionConfig {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(CollectionConfig.self, from: data)
    }

    static func loadDefault() throws -> CollectionConfig {
        var candidates: [URL] = []
        if let bundleURL = Bundle.main.url(forResource: "collection_v1", withExtension: "json", subdirectory: "Config") {
            candidates.append(bundleURL)
        }
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Config/collection_v1.json") {
            candidates.append(resURL)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Config/collection_v1.json"))
        candidates.append(cwd.appendingPathComponent("KanshanPet/Config/collection_v1.json"))
        for url in candidates {
            if FileManager.default.fileExists(atPath: url.path) {
                return try load(from: url)
            }
        }
        throw NSError(
            domain: "KanshanCollection",
            code: 404,
            userInfo: [NSLocalizedDescriptionKey: "未找到图鉴配置文件 Config/collection_v1.json"]
        )
    }
}

// MARK: - Trigger Source Isolation (Separates Real Gameplay from Gallery Preview & Idle)

enum PetAnimationTriggerSource: Equatable {
    case preview
    case idleAutonomous
    case bodyTouch(zone: BodyZone, tier: ClickTier)
    case dozeWakeup
    case focusSupervision
    case focusSettlement
    case feeding(foodID: String)
    case growthLevelUp
    case giftEvent
    case aiCompanion
    case other
}

// MARK: - User Persistent Collection Data (Separated from Static Config)

struct CollectionUnlockRecord: Codable, Equatable {
    let entryID: String
    let unlockedAt: Date
    let source: String
    let pricePaid: Int?
}

struct CollectionPurchaseRecord: Codable, Equatable {
    let entryID: String
    let pricePaid: Int
    let purchasedAt: Date
}

struct CollectionPlayerStats: Codable, Equatable {
    var totalEffectiveFocusSeconds: Double = 0
    var maxSingleEffectiveFocusSeconds: Double = 0
    var completedFocusTasks: Int = 0
    var perfectFocusTasks: Int = 0
    var headTouchCount: Int = 0
    var earTouchCount: Int = 0
    var footTouchCount: Int = 0
    var totalBodyTouchCount: Int = 0
    var feedingCount: Int = 0
    var recordedFocusRunIDs: [String] = []
}

struct CollectionSaveData: Codable, Equatable {
    var schemaVersion: Int
    var initialized: Bool
    var unlockedActions: [String: CollectionUnlockRecord]
    var purchaseHistory: [CollectionPurchaseRecord]
    var stats: CollectionPlayerStats

    func isUnlocked(_ entryID: String) -> Bool {
        unlockedActions[entryID] != nil
    }

    func unlockedAt(_ entryID: String) -> Date? {
        unlockedActions[entryID]?.unlockedAt
    }
}

// MARK: - Condition Progress & Purchase Results

struct CollectionConditionProgress: Equatable {
    let current: Int
    let target: Int
    let isMet: Bool
    let progressText: String

    var fraction: Double {
        guard target > 0 else { return isMet ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(current) / Double(target)))
    }
}

enum PurchaseActionResult: Equatable {
    case success(entry: CollectionActionEntry, remainingCoins: Int)
    case entryNotFound
    case notPurchasable
    case alreadyOwned
    case insufficientCoins(required: Int, current: Int)
    case busy
}

// MARK: - Pure Collection & Achievement Condition Engine

enum CollectionEngine {
    static let currentSchemaVersion = 1

    /// Initializes a fresh user save with all `initiallyOwned == true` actions unlocked (13 actions).
    static func makeFreshState(config: CollectionConfig, now: Date = Date()) -> CollectionSaveData {
        var unlocked: [String: CollectionUnlockRecord] = [:]
        for entry in config.sortedActions where entry.initiallyOwned {
            unlocked[entry.id] = CollectionUnlockRecord(
                entryID: entry.id,
                unlockedAt: now,
                source: "initial",
                pricePaid: nil
            )
        }
        return CollectionSaveData(
            schemaVersion: currentSchemaVersion,
            initialized: true,
            unlockedActions: unlocked,
            purchaseHistory: [],
            stats: CollectionPlayerStats()
        )
    }

    /// Keeps saved unlocks intact while guaranteeing all initial entries remain unlocked and removing invalid IDs.
    static func sanitize(
        _ raw: CollectionSaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> CollectionSaveData {
        var next = raw
        next.schemaVersion = currentSchemaVersion
        next.initialized = true

        let validIDs = Set(config.actionEntries.map(\.id))
        var cleanUnlocked = next.unlockedActions.filter { validIDs.contains($0.key) }
        for entry in config.sortedActions where entry.initiallyOwned && cleanUnlocked[entry.id] == nil {
            cleanUnlocked[entry.id] = CollectionUnlockRecord(
                entryID: entry.id,
                unlockedAt: now,
                source: "initial",
                pricePaid: nil
            )
        }
        next.unlockedActions = cleanUnlocked
        next.stats.totalEffectiveFocusSeconds = max(0, next.stats.totalEffectiveFocusSeconds)
        next.stats.maxSingleEffectiveFocusSeconds = max(0, next.stats.maxSingleEffectiveFocusSeconds)
        next.stats.completedFocusTasks = max(0, next.stats.completedFocusTasks)
        next.stats.perfectFocusTasks = max(0, next.stats.perfectFocusTasks)
        next.stats.headTouchCount = max(0, next.stats.headTouchCount)
        next.stats.earTouchCount = max(0, next.stats.earTouchCount)
        next.stats.footTouchCount = max(0, next.stats.footTouchCount)
        next.stats.totalBodyTouchCount = max(0, next.stats.totalBodyTouchCount)
        next.stats.feedingCount = max(0, next.stats.feedingCount)
        return next
    }

    /// Reusable local condition evaluator shared by Phase 1 action gallery & future full Achievement system.
    static func evaluateCondition(
        _ condition: CollectionUnlockCondition,
        stats: CollectionPlayerStats,
        intimacyStage: Int,
        collectedCount: Int
    ) -> CollectionConditionProgress {
        let target = max(1, condition.targetCount ?? 1)
        switch condition.type {
        case .completedFocusTasks:
            let cur = stats.completedFocusTasks
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target)) / \(target) 次"
            )
        case .perfectFocusTasks:
            let cur = stats.perfectFocusTasks
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target)) / \(target) 次"
            )
        case .totalEffectiveFocusSeconds:
            let cur = Int(stats.totalEffectiveFocusSeconds)
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target) / 60) / \(target / 60) 分钟"
            )
        case .maxSingleEffectiveFocusSeconds:
            let cur = Int(stats.maxSingleEffectiveFocusSeconds)
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target) / 60) / \(target / 60) 分钟"
            )
        case .headTouchCount:
            let cur = stats.headTouchCount
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target)) / \(target) 次"
            )
        case .totalBodyTouchCount:
            let cur = stats.totalBodyTouchCount
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target)) / \(target) 次"
            )
        case .feedingCount:
            let cur = stats.feedingCount
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target)) / \(target) 次"
            )
        case .intimacyStage:
            let cur = max(1, intimacyStage)
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "当前第 \(cur) 阶段 / 目标第 \(target) 阶段"
            )
        case .collectedActionCount:
            let cur = collectedCount
            return CollectionConditionProgress(
                current: min(cur, target),
                target: target,
                isMet: cur >= target,
                progressText: "\(min(cur, target)) / \(target) 个"
            )
        default:
            return CollectionConditionProgress(current: 0, target: 1, isMet: false, progressText: "")
        }
    }

    /// Evaluates all achievement-gated action entries and auto-unlocks any newly satisfied ones.
    @discardableResult
    static func evaluateAchievements(
        state: inout CollectionSaveData,
        config: CollectionConfig,
        intimacyStage: Int,
        now: Date = Date()
    ) -> [CollectionActionEntry] {
        var unlockedNow: [CollectionActionEntry] = []
        let collectedCount = state.unlockedActions.count
        for entry in config.sortedActions where entry.acquisitionType == .achievement {
            guard !state.isUnlocked(entry.id) else { continue }
            let progress = evaluateCondition(
                entry.unlockCondition,
                stats: state.stats,
                intimacyStage: intimacyStage,
                collectedCount: collectedCount + unlockedNow.count
            )
            if progress.isMet {
                state.unlockedActions[entry.id] = CollectionUnlockRecord(
                    entryID: entry.id,
                    unlockedAt: now,
                    source: "achievement:\(entry.unlockCondition.type.rawValue)",
                    pricePaid: nil
                )
                unlockedNow.append(entry)
            }
        }
        return unlockedNow
    }

    /// Backfills real focus history and intimacy stage from existing user saves without fabricating any touch/animation history.
    @discardableResult
    static func syncFromHistoricalData(
        focusHistory: [FocusRun],
        intimacyStage: Int,
        state: inout CollectionSaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> [CollectionActionEntry] {
        var seen = Set(state.stats.recordedFocusRunIDs)
        for run in focusHistory {
            guard let outcome = run.result else { continue }
            let key = run.id.uuidString
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            state.stats.recordedFocusRunIDs.append(key)

            let effective = max(0, min(run.effective, run.duration))
            state.stats.totalEffectiveFocusSeconds += effective
            if effective > state.stats.maxSingleEffectiveFocusSeconds {
                state.stats.maxSingleEffectiveFocusSeconds = effective
            }
            if outcome == .success || outcome == .perfect {
                state.stats.completedFocusTasks += 1
            }
            if outcome == .perfect && !run.isUnmonitored && run.violations <= 0 && !run.hadUnverifiedSupervision {
                state.stats.perfectFocusTasks += 1
            }
        }
        return evaluateAchievements(state: &state, config: config, intimacyStage: intimacyStage, now: now)
    }

    /// Records a real focus run settlement (idempotent per `run.id`) and evaluates achievements.
    @discardableResult
    static func recordFocusSettlement(
        _ run: FocusRun,
        intimacyStage: Int,
        state: inout CollectionSaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> [CollectionActionEntry] {
        syncFromHistoricalData(
            focusHistory: [run],
            intimacyStage: intimacyStage,
            state: &state,
            config: config,
            now: now
        )
    }

    /// Records a real desktop body touch interaction (NEVER called by gallery preview).
    @discardableResult
    static func recordBodyTouch(
        zone: BodyZone,
        tier: ClickTier,
        animationID: String,
        intimacyStage: Int,
        state: inout CollectionSaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> [CollectionActionEntry] {
        state.stats.totalBodyTouchCount += 1
        switch zone {
        case .headTop: state.stats.headTouchCount += 1
        case .ear: state.stats.earTouchCount += 1
        case .foot: state.stats.footTouchCount += 1
        default: break
        }
        var newlyUnlocked = recordRealAnimation(
            animationID: animationID,
            source: .bodyTouch(zone: zone, tier: tier),
            state: &state,
            config: config,
            now: now
        )
        let ach = evaluateAchievements(state: &state, config: config, intimacyStage: intimacyStage, now: now)
        newlyUnlocked.append(contentsOf: ach)
        return deduplicate(newlyUnlocked)
    }

    /// Records real feeding of ANY of the 8 foods (unifies all foods under the single "享用美食" gallery entry).
    @discardableResult
    static func recordFeeding(
        foodID: String,
        isDrink: Bool,
        intimacyStage: Int,
        state: inout CollectionSaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> [CollectionActionEntry] {
        state.stats.feedingCount += 1
        var newlyUnlocked: [CollectionActionEntry] = []

        // All 8 foods map to the unified "享用美食" (`action_eat`) gallery entry.
        if let eatEntry = config.actionByID["action_eat"], !state.isUnlocked(eatEntry.id) {
            state.unlockedActions[eatEntry.id] = CollectionUnlockRecord(
                entryID: eatEntry.id,
                unlockedAt: now,
                source: "feeding:\(foodID)",
                pricePaid: nil
            )
            newlyUnlocked.append(eatEntry)
        }

        if isDrink {
            newlyUnlocked.append(
                contentsOf: recordRealAnimation(
                    animationID: "drink",
                    source: .feeding(foodID: foodID),
                    state: &state,
                    config: config,
                    now: now
                )
            )
        }

        let ach = evaluateAchievements(state: &state, config: config, intimacyStage: intimacyStage, now: now)
        newlyUnlocked.append(contentsOf: ach)
        return deduplicate(newlyUnlocked)
    }

    /// Records a real (non-preview) animation play and checks natural & hidden-interaction unlock rules.
    /// Preview playback is strictly ignored so previewing never triggers collection unlocks or stats.
    @discardableResult
    static func recordRealAnimation(
        animationID: String,
        source: PetAnimationTriggerSource,
        state: inout CollectionSaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> [CollectionActionEntry] {
        if source == .preview {
            return []
        }

        var newlyUnlocked: [CollectionActionEntry] = []
        let matching = config.actionsByAnimationID[animationID] ?? []

        for entry in matching {
            guard !state.isUnlocked(entry.id) else { continue }
            switch entry.acquisitionType {
            case .natural:
                state.unlockedActions[entry.id] = CollectionUnlockRecord(
                    entryID: entry.id,
                    unlockedAt: now,
                    source: "natural:\(animationID)",
                    pricePaid: nil
                )
                newlyUnlocked.append(entry)

            case .hiddenInteraction:
                if matchesHiddenInteraction(entry.unlockCondition.type, animationID: animationID, source: source) {
                    state.unlockedActions[entry.id] = CollectionUnlockRecord(
                        entryID: entry.id,
                        unlockedAt: now,
                        source: "hidden:\(entry.unlockCondition.type.rawValue)",
                        pricePaid: nil
                    )
                    newlyUnlocked.append(entry)
                }

            case .initial, .coinPurchase, .achievement:
                break
            }
        }
        return newlyUnlocked
    }

    private static func matchesHiddenInteraction(
        _ condition: CollectionConditionType,
        animationID: String,
        source: PetAnimationTriggerSource
    ) -> Bool {
        switch condition {
        case .hiddenFootTouch:
            if case .bodyTouch(let zone, _) = source {
                return zone == .foot && animationID == "idle_look_feet"
            }
            return false
        case .hiddenDozeWake:
            return source == .dozeWakeup && animationID == "idle_doze_startle"
        case .hiddenEarCover:
            if case .bodyTouch(let zone, _) = source {
                return zone == .ear && animationID == "touch_ear_cover"
            }
            return false
        case .hiddenEarDuck:
            if case .bodyTouch(let zone, _) = source {
                return zone == .ear && animationID == "touch_ear_duck"
            }
            return false
        case .hiddenComboProtest:
            if case .bodyTouch(_, let tier) = source {
                return tier == .annoyed && animationID == "combo_protest"
            }
            return false
        case .hiddenComboConfused:
            if case .bodyTouch(_, let tier) = source {
                return tier == .consecutive && animationID == "combo_confused"
            }
            return false
        default:
            return false
        }
    }

    /// Checks whether a clip ID is currently allowed to appear in normal random idle or body-interaction pools.
    /// Optional coin-purchase and achievement animations stay out of random pools until unlocked!
    static func isClipAllowedInRandomPool(
        _ clipID: String,
        state: CollectionSaveData,
        config: CollectionConfig
    ) -> Bool {
        let entries = config.actionsByAnimationID[clipID] ?? []
        let gatedEntries = entries.filter {
            $0.joinsRandomPool && ($0.acquisitionType == .coinPurchase || $0.acquisitionType == .achievement)
        }
        if gatedEntries.isEmpty {
            return true
        }
        return gatedEntries.contains { state.isUnlocked($0.id) }
    }

    /// Atomic transaction combining existing `EconomySaveData` coins with `CollectionSaveData` ownership.
    static func purchaseAction(
        _ entryID: String,
        collectionState: inout CollectionSaveData,
        economyState: inout EconomySaveData,
        config: CollectionConfig,
        now: Date = Date()
    ) -> PurchaseActionResult {
        guard let entry = config.actionByID[entryID] else {
            return .entryNotFound
        }
        guard entry.acquisitionType == .coinPurchase else {
            return .notPurchasable
        }
        if collectionState.isUnlocked(entryID) {
            return .alreadyOwned
        }
        let price = max(0, entry.price)
        guard economyState.coins >= price else {
            return .insufficientCoins(required: price, current: economyState.coins)
        }
        economyState.coins -= price
        collectionState.unlockedActions[entryID] = CollectionUnlockRecord(
            entryID: entryID,
            unlockedAt: now,
            source: "coinPurchase",
            pricePaid: price
        )
        collectionState.purchaseHistory.append(
            CollectionPurchaseRecord(entryID: entryID, pricePaid: price, purchasedAt: now)
        )
        return .success(entry: entry, remainingCoins: economyState.coins)
    }

    /// Builds a structured rich-text unlock notice so UI & desktop bubbles highlight action names
    /// in the active theme's accent color across all 6 themes.
    static func makeUnlockNotice(for entries: [CollectionActionEntry]) -> CollectionUnlockNotice? {
        guard !entries.isEmpty else { return nil }
        if entries.count == 1 {
            return CollectionUnlockNotice(
                prefix: "发现了新的动作：",
                highlightedNames: [entries[0].name],
                separator: "、",
                suffix: "！",
                highlightSuffixOnSingle: true
            )
        }
        if entries.count == 2 {
            return CollectionUnlockNotice(
                prefix: "发现了 2 个新动作：",
                highlightedNames: [entries[0].name, entries[1].name],
                separator: "、",
                suffix: "！",
                highlightSuffixOnSingle: false
            )
        }
        return CollectionUnlockNotice(
            prefix: "发现了 \(entries.count) 个新动作：",
            highlightedNames: [entries[0].name, entries[1].name],
            separator: "、",
            suffix: " 等！",
            highlightSuffixOnSingle: false
        )
    }

    static func makePurchaseNotice(for entry: CollectionActionEntry) -> CollectionUnlockNotice {
        CollectionUnlockNotice(
            prefix: "已解锁新动作：",
            highlightedNames: [entry.name],
            separator: "、",
            suffix: "！",
            highlightSuffixOnSingle: true
        )
    }

    /// Formats a gentle, non-intrusive toast message for 1 or multiple newly unlocked actions.
    static func formatUnlockToast(for entries: [CollectionActionEntry]) -> String? {
        makeUnlockNotice(for: entries)?.plainText
    }

    private static func deduplicate(_ entries: [CollectionActionEntry]) -> [CollectionActionEntry] {
        var seen = Set<String>()
        var out: [CollectionActionEntry] = []
        for e in entries where seen.insert(e.id).inserted {
            out.append(e)
        }
        return out
    }
}
