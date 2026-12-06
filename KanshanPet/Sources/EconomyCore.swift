import Foundation

// MARK: - Economy Config Models (Loaded from Config/economy_v1.json)

enum ShopFurnitureCategory: String, Codable, Equatable {
    case furniture
    case decoration
}

struct EconomyInitialAssets: Codable, Equatable {
    let coins: Int
    let exp: Int
    let intimacy: Int
    let ownedFurnitureIDs: [String]
    let placedFurnitureIDs: [String]
    let foodInventory: [String: Int]
}

struct FocusRewardRates: Codable, Equatable {
    let perfectCoinsPerMinute: Int
    let normalCoinsPerMinute: Int
    let unmonitoredCoinsPerMinute: Int
    let failedCoinsPerMinute: Int
    let earlyCoinsPerMinute: Int
    let perfectExpPerMinute: Int
    let normalExpPerMinute: Int
    let unmonitoredExpPerMinute: Int
    let failedExpPerMinute: Int
    let earlyExpPerMinute: Int
}

struct GrowthLevelThreshold: Codable, Equatable {
    let level: Int
    let requiredExp: Int
    let title: String
}

struct IntimacyStageThreshold: Codable, Equatable {
    let stage: Int
    let requiredIntimacy: Int
    let title: String
}

struct FurnitureCatalogItem: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let shopCategory: ShopFurnitureCategory
    let group: String
    let price: Int
    let comfort: Int
    let initiallyOwned: Bool
    let assetPath: String
    let sceneAssetPath: String?
}

struct FoodCatalogItem: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let price: Int
    let intimacyGain: Int
    let assetPath: String
    let isDrink: Bool
}

struct SceneShopItem: Codable, Equatable {
    let id: String
    let name: String
    let price: Int
}

/// Central scene prices. The co-study server catalog is the charge authority.
struct SceneShopConfig: Codable, Equatable {
    let priceRevision: String
    /// Local wallet bridge only. This is not a tamper-proof cloud ledger.
    let trust: String
    let items: [SceneShopItem]
}

struct EconomyConfig: Codable, Equatable {
    let schemaVersion: Int
    let specVersion: String
    let initialAssets: EconomyInitialAssets
    let focusRewardRates: FocusRewardRates
    let growthLevels: [GrowthLevelThreshold]
    let intimacyStages: [IntimacyStageThreshold]
    let furnitureCatalog: [FurnitureCatalogItem]
    let foodCatalog: [FoodCatalogItem]
    let sceneShop: SceneShopConfig

    var furnitureByID: [String: FurnitureCatalogItem] {
        Dictionary(uniqueKeysWithValues: furnitureCatalog.map { ($0.id, $0) })
    }

    var foodByID: [String: FoodCatalogItem] {
        Dictionary(uniqueKeysWithValues: foodCatalog.map { ($0.id, $0) })
    }

    static func load(from url: URL) throws -> EconomyConfig {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(EconomyConfig.self, from: data)
    }

    static func loadDefault() throws -> EconomyConfig {
        var candidates: [URL] = []
        if let bundleURL = Bundle.main.url(forResource: "economy_v1", withExtension: "json", subdirectory: "Config") {
            candidates.append(bundleURL)
        }
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Config/economy_v1.json") {
            candidates.append(resURL)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Config/economy_v1.json"))
        candidates.append(cwd.appendingPathComponent("KanshanPet/Config/economy_v1.json"))
        for url in candidates {
            if FileManager.default.fileExists(atPath: url.path) {
                return try load(from: url)
            }
        }
        throw NSError(
            domain: "KanshanEconomy",
            code: 404,
            userInfo: [NSLocalizedDescriptionKey: "未找到经济配置文件 Config/economy_v1.json"]
        )
    }
}

// MARK: - Derived Progression & Reward Models

struct GrowthLevelInfo: Equatable {
    let level: Int
    let title: String
    let totalExp: Int
    let currentLevelMinExp: Int
    let nextLevelExp: Int?

    var isMaxLevel: Bool { nextLevelExp == nil }

    var expIntoCurrentLevel: Int {
        max(0, totalExp - currentLevelMinExp)
    }

    var expRequiredForNextLevel: Int? {
        guard let next = nextLevelExp else { return nil }
        return max(1, next - currentLevelMinExp)
    }

    var progress: Double {
        guard let needed = expRequiredForNextLevel, needed > 0 else { return 1.0 }
        return min(1.0, max(0.0, Double(expIntoCurrentLevel) / Double(needed)))
    }
}

struct IntimacyStageInfo: Equatable {
    let stage: Int
    let title: String
    let totalIntimacy: Int
    let nextStageIntimacy: Int?

    var isMaxStage: Bool { nextStageIntimacy == nil }
}

enum FocusRewardTier: String, Codable, Equatable {
    case perfect
    case normal
    case unmonitored
    case failed
    case early

    var displayLabel: String {
        switch self {
        case .perfect: return "完美专注"
        case .normal: return "普通完成"
        case .unmonitored: return "纯计时完成"
        case .failed: return "超时失败"
        case .early: return "提前结束"
        }
    }
}

struct FocusRewardGrant: Codable, Equatable {
    let taskID: UUID
    let outcome: Outcome
    let tier: FocusRewardTier
    let effectiveMinutes: Int
    let coinsAwarded: Int
    let expAwarded: Int
    let levelBefore: Int
    let levelAfter: Int
    let grantedAt: Date

    var didLevelUp: Bool { levelAfter > levelBefore }
    var levelsGained: Int { max(0, levelAfter - levelBefore) }
}

enum SaveOrigin: String, Codable, Equatable {
    case freshNewUserV04 = "fresh_new_user_v04"
    case migratedFromV03Dev = "migrated_from_v03_dev"
}

struct EconomySaveData: Codable, Equatable {
    var schemaVersion: Int
    var initialized: Bool
    var saveOrigin: SaveOrigin
    var coins: Int
    var totalExp: Int
    var intimacy: Int
    var ownedFurnitureIDs: [String]
    var foodInventory: [String: Int]
    var settledTaskIDs: [String]
    var rewardGrantsByTaskID: [String: FocusRewardGrant]
    var historicalMaxComfort: Int
    var migrationBackupKey: String?
    var migratedAt: Date?
    /// Stable local wallet bound to one co-study account. Not a cloud balance.
    var walletID: String = ""
    var sceneHolds: [SceneCoinHold] = []
}

struct SceneCoinHold: Codable, Equatable {
    var purchaseID: String
    var sceneID: String
    var priceCoins: Int
    var priceRevision: String
    /// `frozen` reserves coins, `debited` is the one-time charge, `released` returns the reserve.
    var phase: String
}

enum SceneHoldResult: Equatable {
    case frozen(spendable: Int)
    case alreadyFrozen(spendable: Int)
    case alreadyDebited(spendable: Int)
    case insufficientCoins(required: Int, current: Int)
    case committed(spendable: Int)
    case released(spendable: Int)
    case unchanged(spendable: Int)
    case busy
}

// MARK: - Transaction Results

enum PurchaseFurnitureResult: Equatable {
    case success(item: FurnitureCatalogItem, remainingCoins: Int)
    case itemNotFound
    case alreadyOwned
    case insufficientCoins(required: Int, current: Int)
}

enum PurchaseFoodResult: Equatable {
    case success(item: FoodCatalogItem, newCount: Int, remainingCoins: Int)
    case itemNotFound
    case insufficientCoins(required: Int, current: Int)
}

enum FeedFoodResult: Equatable {
    case success(item: FoodCatalogItem, remainingCount: Int, intimacyGained: Int, newIntimacy: Int)
    case itemNotFound
    case outOfStock
    case duplicateEvent
}

enum SpendCoinsResult: Equatable {
    case success(remainingCoins: Int)
    case insufficientCoins(required: Int, current: Int)
    case busy
}

// MARK: - Pure Economy & Progression Engine

enum EconomyEngine {
    static let currentSaveSchemaVersion = 1

    /// Creates a brand-new official user save strictly matching `economy_v1.json`.
    static func makeFreshState(config: EconomyConfig) -> EconomySaveData {
        let validFurniture = config.furnitureByID
        var owned: [String] = []
        var seen = Set<String>()
        for id in config.initialAssets.ownedFurnitureIDs where validFurniture[id] != nil && !seen.contains(id) {
            owned.append(id)
            seen.insert(id)
        }
        var foodInv: [String: Int] = [:]
        for food in config.foodCatalog {
            let qty = max(0, config.initialAssets.foodInventory[food.id] ?? 0)
            foodInv[food.id] = qty
        }
        let initialComfort = computeComfort(
            placedItemIDs: config.initialAssets.placedFurnitureIDs,
            ownedFurnitureIDs: Set(owned),
            config: config
        )
        return EconomySaveData(
            schemaVersion: currentSaveSchemaVersion,
            initialized: true,
            saveOrigin: .freshNewUserV04,
            coins: max(0, config.initialAssets.coins),
            totalExp: max(0, config.initialAssets.exp),
            intimacy: max(0, config.initialAssets.intimacy),
            ownedFurnitureIDs: owned,
            foodInventory: foodInv,
            settledTaskIDs: [],
            rewardGrantsByTaskID: [:],
            historicalMaxComfort: initialComfort,
            migrationBackupKey: nil,
            migratedAt: nil,
            walletID: UUID().uuidString,
            sceneHolds: []
        )
    }

    /// Creates a migrated save from an existing V0.3 dev/test save without erasing layouts or back-paying old tasks.
    static func makeMigratedV03State(
        config: EconomyConfig,
        legacyOwnedFurnitureIDs: [String],
        placedItemIDs: [String],
        legacyFoodInventory: [String: Int],
        preV04HistoricalTaskIDs: [UUID],
        backupKey: String,
        now: Date = Date()
    ) -> EconomySaveData {
        let validFurniture = config.furnitureByID
        var owned: [String] = []
        var seen = Set<String>()
        // Always include initial free furniture plus all legacy dev furniture that existed in V0.3
        for id in (config.initialAssets.ownedFurnitureIDs + legacyOwnedFurnitureIDs) {
            if validFurniture[id] != nil && !seen.contains(id) {
                owned.append(id)
                seen.insert(id)
            }
        }
        var foodInv: [String: Int] = [:]
        for food in config.foodCatalog {
            let qty = max(0, legacyFoodInventory[food.id] ?? 0)
            foodInv[food.id] = qty
        }
        var settled: [String] = []
        var seenTask = Set<String>()
        for tid in preV04HistoricalTaskIDs {
            let s = tid.uuidString
            if !seenTask.contains(s) {
                settled.append(s)
                seenTask.insert(s)
            }
        }
        let comfort = computeComfort(
            placedItemIDs: placedItemIDs,
            ownedFurnitureIDs: Set(owned),
            config: config
        )
        return EconomySaveData(
            schemaVersion: currentSaveSchemaVersion,
            initialized: true,
            saveOrigin: .migratedFromV03Dev,
            coins: max(0, config.initialAssets.coins),
            totalExp: max(0, config.initialAssets.exp),
            intimacy: max(0, config.initialAssets.intimacy),
            ownedFurnitureIDs: owned,
            foodInventory: foodInv,
            settledTaskIDs: settled,
            rewardGrantsByTaskID: [:],
            historicalMaxComfort: comfort,
            migrationBackupKey: backupKey,
            migratedAt: now,
            walletID: UUID().uuidString,
            sceneHolds: []
        )
    }

    static func decodeSave(_ data: Data) throws -> EconomySaveData {
        let raw = try JSONSerialization.jsonObject(with: data)
        guard var object = raw as? [String: Any] else {
            throw NSError(domain: "KanshanEconomy", code: 422, userInfo: [NSLocalizedDescriptionKey: "经济存档格式无效"])
        }
        if object["walletID"] == nil { object["walletID"] = "" }
        if object["sceneHolds"] == nil { object["sceneHolds"] = [] }
        let normalized = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(EconomySaveData.self, from: normalized)
    }

    static func spendableCoins(_ state: EconomySaveData) -> Int {
        max(0, state.coins - reservedSceneCoins(state))
    }

    static func reservedSceneCoins(_ state: EconomySaveData) -> Int {
        state.sceneHolds.reduce(0) { partial, hold in
            hold.phase == "frozen" ? partial + max(0, hold.priceCoins) : partial
        }
    }

    static func normalizedSceneHolds(_ holds: [SceneCoinHold]) -> [SceneCoinHold] {
        var kept: [String: SceneCoinHold] = [:]
        let rank = ["released": 0, "frozen": 1, "debited": 2]
        for hold in holds where !hold.purchaseID.isEmpty && hold.priceCoins >= 0 && rank[hold.phase] != nil {
            if let existing = kept[hold.purchaseID] {
                if (rank[hold.phase] ?? 0) >= (rank[existing.phase] ?? 0) {
                    kept[hold.purchaseID] = hold
                }
            } else {
                kept[hold.purchaseID] = hold
            }
        }
        return kept.values.sorted { $0.purchaseID < $1.purchaseID }
    }

    static func sanitize(_ raw: EconomySaveData, config: EconomyConfig) -> EconomySaveData {
        var next = raw
        next.schemaVersion = currentSaveSchemaVersion
        next.coins = max(0, next.coins)
        if next.walletID.isEmpty { next.walletID = UUID().uuidString }
        next.sceneHolds = normalizedSceneHolds(next.sceneHolds)
        next.totalExp = max(0, next.totalExp)
        next.intimacy = max(0, next.intimacy)
        next.historicalMaxComfort = max(0, next.historicalMaxComfort)

        let validFurniture = config.furnitureByID
        var cleanOwned: [String] = []
        var seen = Set<String>()
        for id in next.ownedFurnitureIDs where validFurniture[id] != nil && !seen.contains(id) {
            cleanOwned.append(id)
            seen.insert(id)
        }
        // Guarantee initial free furniture ownership is never lost
        for freeID in config.initialAssets.ownedFurnitureIDs where validFurniture[freeID] != nil && !seen.contains(freeID) {
            cleanOwned.append(freeID)
            seen.insert(freeID)
        }
        next.ownedFurnitureIDs = cleanOwned

        var cleanFood: [String: Int] = [:]
        for food in config.foodCatalog {
            cleanFood[food.id] = max(0, next.foodInventory[food.id] ?? 0)
        }
        next.foodInventory = cleanFood
        return next
    }

    static func levelInfo(for rawExp: Int, config: EconomyConfig) -> GrowthLevelInfo {
        let exp = max(0, rawExp)
        let sorted = config.growthLevels.sorted { $0.requiredExp < $1.requiredExp }
        guard !sorted.isEmpty else {
            return GrowthLevelInfo(level: 1, title: "初次见面", totalExp: exp, currentLevelMinExp: 0, nextLevelExp: nil)
        }
        var currentIndex = 0
        for i in sorted.indices {
            if exp >= sorted[i].requiredExp {
                currentIndex = i
            } else {
                break
            }
        }
        let cur = sorted[currentIndex]
        let nextExp: Int? = (currentIndex + 1 < sorted.count) ? sorted[currentIndex + 1].requiredExp : nil
        return GrowthLevelInfo(
            level: cur.level,
            title: cur.title,
            totalExp: exp,
            currentLevelMinExp: cur.requiredExp,
            nextLevelExp: nextExp
        )
    }

    static func intimacyStage(for rawIntimacy: Int, config: EconomyConfig) -> IntimacyStageInfo {
        let value = max(0, rawIntimacy)
        let sorted = config.intimacyStages.sorted { $0.requiredIntimacy < $1.requiredIntimacy }
        guard !sorted.isEmpty else {
            return IntimacyStageInfo(stage: 1, title: "初次认识", totalIntimacy: value, nextStageIntimacy: nil)
        }
        var currentIndex = 0
        for i in sorted.indices {
            if value >= sorted[i].requiredIntimacy {
                currentIndex = i
            } else {
                break
            }
        }
        let cur = sorted[currentIndex]
        let nextVal: Int? = (currentIndex + 1 < sorted.count) ? sorted[currentIndex + 1].requiredIntimacy : nil
        return IntimacyStageInfo(
            stage: cur.stage,
            title: cur.title,
            totalIntimacy: value,
            nextStageIntimacy: nextVal
        )
    }

    /// Always derived directly from the unique set of currently placed AND owned furniture items.
    /// Never incremented cumulatively by placement events, never double-counts perspectives/duplicates.
    static func computeComfort(
        placedItemIDs: [String],
        ownedFurnitureIDs: Set<String>,
        config: EconomyConfig
    ) -> Int {
        let catalog = config.furnitureByID
        var seen = Set<String>()
        var total = 0
        for id in placedItemIDs {
            guard ownedFurnitureIDs.contains(id), !seen.contains(id), let item = catalog[id] else {
                continue
            }
            seen.insert(id)
            total += max(0, item.comfort)
        }
        return total
    }

    /// Recomputes current comfort from real placed items and updates `historicalMaxComfort` monotonically.
    @discardableResult
    static func syncComfort(
        placedItemIDs: [String],
        state: inout EconomySaveData,
        config: EconomyConfig
    ) -> Int {
        let current = computeComfort(
            placedItemIDs: placedItemIDs,
            ownedFurnitureIDs: Set(state.ownedFurnitureIDs),
            config: config
        )
        if current > state.historicalMaxComfort {
            state.historicalMaxComfort = current
        }
        return current
    }

    /// Determines reward tier strictly following Section 3.1 & 3.4:
    /// - Perfect requires: valid whitelist active (`!isUnmonitored`), successful completion,
    ///   zero actual violations (`violations <= 0`), and verified supervision (`!hadUnverifiedSupervision`).
    /// - Unmonitored pure timer, tasks with any violation (even if debt recovered to 0), or
    ///   tasks with unverified supervision permission fall back to normal completion reward.
    /// - Failed or early-ended tasks receive 0 coins and 0 EXP.
    static func rewardTier(for run: FocusRun) -> FocusRewardTier {
        guard let outcome = run.result else { return .early }
        switch outcome {
        case .failed:
            return .failed
        case .early:
            return .early
        case .success:
            return run.isUnmonitored ? .unmonitored : .normal
        case .perfect:
            if run.isUnmonitored { return .unmonitored }
            if run.hadUnverifiedSupervision || run.violations > 0 { return .normal }
            return .perfect
        }
    }

    /// Computes effective reward minutes strictly from real monotonic focus timer (`min(effective, duration)`),
    /// completely immune to wall-clock (`start`/`end`) tampering.
    static func previewFocusReward(
        for run: FocusRun,
        config: EconomyConfig
    ) -> (tier: FocusRewardTier, minutes: Int, coins: Int, exp: Int) {
        let tier = rewardTier(for: run)
        let boundedSeconds = max(0.0, min(run.effective, run.duration))
        let minutes = Int(floor((boundedSeconds + 1e-6) / 60.0))
        let rates = config.focusRewardRates

        switch tier {
        case .perfect:
            return (tier, minutes, minutes * rates.perfectCoinsPerMinute, minutes * rates.perfectExpPerMinute)
        case .normal:
            return (tier, minutes, minutes * rates.normalCoinsPerMinute, minutes * rates.normalExpPerMinute)
        case .unmonitored:
            return (tier, minutes, minutes * rates.unmonitoredCoinsPerMinute, minutes * rates.unmonitoredExpPerMinute)
        case .failed:
            return (tier, minutes, minutes * rates.failedCoinsPerMinute, minutes * rates.failedExpPerMinute)
        case .early:
            return (tier, minutes, minutes * rates.earlyCoinsPerMinute, minutes * rates.earlyExpPerMinute)
        }
    }

    /// Idempotent task reward settlement keyed by unique `run.id`.
    /// Never grants twice for the same task UUID; never deducts existing assets on fail/early.
    static func settleFocusRun(
        _ run: FocusRun,
        state: inout EconomySaveData,
        config: EconomyConfig,
        now: Date = Date()
    ) -> (grant: FocusRewardGrant?, alreadySettled: Bool) {
        guard let outcome = run.result else { return (nil, false) }
        let key = run.id.uuidString
        if state.settledTaskIDs.contains(key) {
            return (state.rewardGrantsByTaskID[key], true)
        }

        let preview = previewFocusReward(for: run, config: config)
        let levelBefore = levelInfo(for: state.totalExp, config: config).level

        let coinsToAdd = max(0, preview.coins)
        let expToAdd = max(0, preview.exp)

        state.coins += coinsToAdd
        state.totalExp += expToAdd
        let levelAfter = levelInfo(for: state.totalExp, config: config).level

        let grant = FocusRewardGrant(
            taskID: run.id,
            outcome: outcome,
            tier: preview.tier,
            effectiveMinutes: preview.minutes,
            coinsAwarded: coinsToAdd,
            expAwarded: expToAdd,
            levelBefore: levelBefore,
            levelAfter: levelAfter,
            grantedAt: now
        )
        state.settledTaskIDs.append(key)
        state.rewardGrantsByTaskID[key] = grant
        return (grant, false)
    }

    /// Atomic furniture purchase transaction: validates ownership & balance, deducts coins, grants permanent ownership.
    static func purchaseFurniture(
        _ itemID: String,
        state: inout EconomySaveData,
        config: EconomyConfig
    ) -> PurchaseFurnitureResult {
        guard let item = config.furnitureByID[itemID] else { return .itemNotFound }
        if state.ownedFurnitureIDs.contains(itemID) {
            return .alreadyOwned
        }
        let price = max(0, item.price)
        let available = spendableCoins(state)
        guard available >= price else {
            return .insufficientCoins(required: price, current: available)
        }
        state.coins -= price
        state.ownedFurnitureIDs.append(itemID)
        return .success(item: item, remainingCoins: spendableCoins(state))
    }

    /// Atomic food purchase transaction: validates balance, deducts coins, increments inventory by 1.
    static func purchaseFood(
        _ foodID: String,
        state: inout EconomySaveData,
        config: EconomyConfig
    ) -> PurchaseFoodResult {
        guard let item = config.foodByID[foodID] else { return .itemNotFound }
        let price = max(0, item.price)
        let available = spendableCoins(state)
        guard available >= price else {
            return .insufficientCoins(required: price, current: available)
        }
        state.coins -= price
        let nextCount = max(0, state.foodInventory[foodID] ?? 0) + 1
        state.foodInventory[foodID] = nextCount
        return .success(item: item, newCount: nextCount, remainingCoins: spendableCoins(state))
    }

    /// Reserves coins for one server purchase id. Repeating the same id does not reserve twice.
    static func freezeScenePurchase(
        purchaseID: String,
        sceneID: String,
        priceCoins: Int,
        priceRevision: String,
        state: inout EconomySaveData
    ) -> SceneHoldResult {
        let price = max(0, priceCoins)
        if let existing = state.sceneHolds.first(where: { $0.purchaseID == purchaseID }) {
            switch existing.phase {
            case "debited": return .alreadyDebited(spendable: spendableCoins(state))
            case "frozen": return .alreadyFrozen(spendable: spendableCoins(state))
            default: return .unchanged(spendable: spendableCoins(state))
            }
        }
        let available = spendableCoins(state)
        guard price > 0, available >= price, state.coins - reservedSceneCoins(state) - price >= 0 else {
            return .insufficientCoins(required: price, current: available)
        }
        state.sceneHolds.append(SceneCoinHold(
            purchaseID: purchaseID, sceneID: sceneID, priceCoins: price,
            priceRevision: priceRevision, phase: "frozen"))
        return .frozen(spendable: spendableCoins(state))
    }

    /// Converts one frozen reserve into a permanent deduction. A second call does not charge again.
    static func commitScenePurchase(purchaseID: String, state: inout EconomySaveData) -> SceneHoldResult {
        guard let index = state.sceneHolds.firstIndex(where: { $0.purchaseID == purchaseID }) else {
            return .unchanged(spendable: spendableCoins(state))
        }
        switch state.sceneHolds[index].phase {
        case "debited":
            return .alreadyDebited(spendable: spendableCoins(state))
        case "frozen":
            let price = state.sceneHolds[index].priceCoins
            guard state.coins >= price else {
                return .insufficientCoins(required: price, current: state.coins)
            }
            state.coins -= price
            state.sceneHolds[index].phase = "debited"
            return .committed(spendable: spendableCoins(state))
        default:
            return .unchanged(spendable: spendableCoins(state))
        }
    }

    /// Releases a freeze only. A debited purchase is never refunded here.
    static func releaseScenePurchase(purchaseID: String, state: inout EconomySaveData) -> SceneHoldResult {
        guard let index = state.sceneHolds.firstIndex(where: { $0.purchaseID == purchaseID }) else {
            return .unchanged(spendable: spendableCoins(state))
        }
        switch state.sceneHolds[index].phase {
        case "debited":
            return .alreadyDebited(spendable: spendableCoins(state))
        case "frozen":
            state.sceneHolds[index].phase = "released"
            return .released(spendable: spendableCoins(state))
        default:
            return .released(spendable: spendableCoins(state))
        }
    }

    /// Atomic feeding transaction: validates stock >= 1, decrements inventory by 1, increments intimacy.
    static func feedFood(
        _ foodID: String,
        state: inout EconomySaveData,
        config: EconomyConfig
    ) -> FeedFoodResult {
        guard let item = config.foodByID[foodID] else { return .itemNotFound }
        let cur = state.foodInventory[foodID] ?? 0
        guard cur >= 1 else { return .outOfStock }
        let nextCount = cur - 1
        let gain = max(0, item.intimacyGain)
        state.foodInventory[foodID] = nextCount
        state.intimacy += gain
        return .success(item: item, remainingCount: nextCount, intimacyGained: gain, newIntimacy: state.intimacy)
    }
}
