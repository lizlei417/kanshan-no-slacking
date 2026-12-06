import Foundation
import SwiftUI

struct EconomyMigrationBackup: Codable {
    let createdAt: Date
    let sourceVersion: String
    let roomStorageKey: String
    let focusLedgerKey: String
    let roomLayoutDataBase64: String?
    let focusLedgerDataBase64: String?
    let theme: String?
    let size: Int?
    let position: [Double]?
}

struct LevelUpNotice: Identifiable, Equatable {
    let id = UUID()
    let levelBefore: Int
    let levelAfter: Int
    let newTitle: String
}

struct CoinLedgerEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: String // yyyy-MM-dd
    let title: String
    let delta: Int

    init(id: UUID = UUID(), date: String = Self.todayString(), title: String, delta: Int) {
        self.id = id
        self.date = date
        self.title = title
        self.delta = delta
    }

    static func todayString() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}

/// Persistent, transactional economy & nurture store (coins, EXP/level, intimacy, comfort, inventory, migration).
final class EconomyStore: ObservableObject {
    static let shared = EconomyStore()

    let config: EconomyConfig

    @Published private(set) var state: EconomySaveData
    @Published private(set) var currentComfort: Int = 0
    @Published var latestLevelUp: LevelUpNotice? = nil
    @Published private(set) var lastFedAt: Date? = nil
    @Published private(set) var lastFedFoodID: String? = nil

    var onLevelUp: ((FocusRewardGrant) -> Void)?
    var onFed: ((FoodCatalogItem) -> Void)?

    /// True for 10 minutes after feeding a snack so body-zone interactions reflect satiety.
    var isFullRecently: Bool {
        guard let lastFedAt else { return false }
        return Date().timeIntervalSince(lastFedAt) < 600
    }

    private let baseStore: UserDefaults
    private var store: UserDefaults { baseStore === UserDefaults.standard ? AccountSaveStorage.defaults : baseStore }
    private var isTransacting = false
    private var processedFeedTokens: Set<UUID> = []

    var storageKey: String {
        #if DEBUG
        if CommandLine.arguments.contains("--v06-collection-verify") {
            return "kanshan.economy.v1.v06verify.test"
        }
        if CommandLine.arguments.contains("--v06-collection-fresh") {
            return "kanshan.economy.v1.v06fresh.test"
        }
        if CommandLine.arguments.contains("--v06-collection-migration") {
            return "kanshan.economy.v1.v06migration.test"
        }
        if CommandLine.arguments.contains("--v04-fresh-verify") {
            return "kanshan.economy.v1.fresh.test"
        }
        if CommandLine.arguments.contains("--v04-migration-verify") {
            return "kanshan.economy.v1.migration.test"
        }
        if CommandLine.arguments.contains("--v04-economy-verify")
            || CommandLine.arguments.contains("--v04-ux-verify")
            || CommandLine.arguments.contains("--v04-chrome-picker-verify")
            || CommandLine.arguments.contains("--v05-verify")
            || CommandLine.arguments.contains("--v03-room-verify")
            || CommandLine.arguments.contains("--v03-room-persist-check")
        {
            return "kanshan.economy.v1.test"
        }
        #endif
        return "kanshan.economy.v1"
    }

    var backupKey: String {
        #if DEBUG
        if CommandLine.arguments.contains("--v04-migration-verify") {
            return "kanshan.migration.backup.v03.test"
        }
        #endif
        return "kanshan.migration.backup.v03"
    }

    private var activeRoomStorageKey: String {
        RoomLayoutStore.activeStorageKey
    }

    private var activeFocusLedgerKey: String {
        #if DEBUG
        if CommandLine.arguments.contains("--focus-recovery") { return "focus.recovery.test" }
        if CommandLine.arguments.contains("--focus-acceptance") { return "focus.acceptance.ledger" }
        if CommandLine.arguments.contains("--v04-fresh-verify") { return "focus.v04.fresh.ledger" }
        if CommandLine.arguments.contains("--v04-migration-verify") { return "focus.v04.migration.ledger" }
        if CommandLine.arguments.contains("--v04-economy-verify") { return "focus.v04.verify.ledger" }
        if CommandLine.arguments.contains("--v03-verify")
            || CommandLine.arguments.contains("--v03-app-flow")
            || CommandLine.arguments.contains("--v03-modal-verify")
            || CommandLine.arguments.contains("--v03-grace-verify")
        {
            return "focus.v03.verify.ledger"
        }
        #endif
        return "focus.ledger.v2"
    }

    init(store: UserDefaults = .standard) {
        self.baseStore = store
        do {
            self.config = try EconomyConfig.loadDefault()
        } catch {
            fatalError("加载经济配置 economy_v1.json 失败: \(error)")
        }
        self.state = EconomyEngine.makeFreshState(config: config)
        loadOrMigrate()
    }

    // MARK: - Derived Read Properties

    /// Spendable balance. Frozen scene purchases are reserved and cannot be spent again.
    var coins: Int { EconomyEngine.spendableCoins(state) }
    var walletID: String { state.walletID }
    var frozenSceneHolds: [SceneCoinHold] { state.sceneHolds.filter { $0.phase == "frozen" } }
    var totalExp: Int { state.totalExp }
    var intimacy: Int { state.intimacy }
    var historicalMaxComfort: Int { state.historicalMaxComfort }
    var ownedFurnitureSet: Set<String> { Set(state.ownedFurnitureIDs) }

    var levelInfo: GrowthLevelInfo {
        EconomyEngine.levelInfo(for: state.totalExp, config: config)
    }

    var intimacyStage: IntimacyStageInfo {
        EconomyEngine.intimacyStage(for: state.intimacy, config: config)
    }

    func ownsFurniture(_ id: String) -> Bool {
        state.ownedFurnitureIDs.contains(id)
    }

    func foodCount(for id: String) -> Int {
        max(0, state.foodInventory[id] ?? 0)
    }

    func rewardGrant(for taskID: UUID) -> FocusRewardGrant? {
        state.rewardGrantsByTaskID[taskID.uuidString]
    }

    func isTaskSettled(_ taskID: UUID) -> Bool {
        state.settledTaskIDs.contains(taskID.uuidString)
    }

    // MARK: - Load & Safe Migration

    func loadOrMigrate() {
        processedFeedTokens.removeAll()
        latestLevelUp = nil
        if let data = store.data(forKey: storageKey),
           let decoded = try? EconomyEngine.decodeSave(data),
           decoded.initialized
        {
            state = EconomyEngine.sanitize(decoded, config: config)
            persist()
            return
        }

        let roomData = store.data(forKey: activeRoomStorageKey)
        let focusData = store.data(forKey: activeFocusLedgerKey)
        let hasLegacySave = (roomData != nil) || (focusData != nil)

        if hasLegacySave {
            createPreMigrationBackup(roomData: roomData, focusData: focusData)
            let legacyHistoryIDs = extractLegacyFocusTaskIDs(from: focusData)
            let legacyPlacedIDs = extractLegacyPlacedItemIDs(from: roomData)
            let legacyFood = Dictionary(uniqueKeysWithValues: config.foodCatalog.map { ($0.id, 3) })

            state = EconomyEngine.makeMigratedV03State(
                config: config,
                legacyOwnedFurnitureIDs: RoomDefaultLayout.legacyV03ItemIDs,
                placedItemIDs: legacyPlacedIDs,
                legacyFoodInventory: legacyFood,
                preV04HistoricalTaskIDs: legacyHistoryIDs,
                backupKey: backupKey
            )
            currentComfort = EconomyEngine.computeComfort(
                placedItemIDs: legacyPlacedIDs,
                ownedFurnitureIDs: ownedFurnitureSet,
                config: config
            )
            persist()
        } else {
            state = EconomyEngine.makeFreshState(config: config)
            currentComfort = EconomyEngine.computeComfort(
                placedItemIDs: config.initialAssets.placedFurnitureIDs,
                ownedFurnitureIDs: ownedFurnitureSet,
                config: config
            )
            persist()
        }
    }

    private func createPreMigrationBackup(roomData: Data?, focusData: Data?) {
        if store.data(forKey: backupKey) == nil {
            let backup = EconomyMigrationBackup(
                createdAt: Date(),
                sourceVersion: "V0.3",
                roomStorageKey: activeRoomStorageKey,
                focusLedgerKey: activeFocusLedgerKey,
                roomLayoutDataBase64: roomData?.base64EncodedString(),
                focusLedgerDataBase64: focusData?.base64EncodedString(),
                theme: store.string(forKey: "theme"),
                size: store.object(forKey: "size") as? Int,
                position: store.array(forKey: "position") as? [Double]
            )
            if let encoded = try? JSONEncoder().encode(backup) {
                store.set(encoded, forKey: backupKey)
                store.synchronize()
                writeDiskBackup(encoded, isTest: backupKey.hasSuffix(".test"))
            }
        }
    }

    private func writeDiskBackup(_ data: Data, isTest: Bool) {
        guard !isTest else { return }
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let bundleID = Bundle.main.bundleIdentifier ?? "local.kanshan.pet"
        let folder: String
        if bundleID == "local.kanshan.pet" {
            folder = "KanshanPet/backups"
        } else if bundleID.contains(".v07.candidate") {
            folder = "KanshanPet-V07-Candidate/backups"
        } else {
            folder = "\(bundleID)/backups"
        }
        let dir = appSupport.appendingPathComponent(folder, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("v03_pre_migration_backup.json")
        if !fm.fileExists(atPath: file.path) {
            try? data.write(to: file, options: .atomic)
        }
    }

    private struct MinimalLegacyLedger: Decodable {
        struct RunID: Decodable { let id: UUID }
        let history: [RunID]?
    }

    private func extractLegacyFocusTaskIDs(from data: Data?) -> [UUID] {
        guard let data,
              let decoded = try? JSONDecoder().decode(MinimalLegacyLedger.self, from: data),
              let history = decoded.history
        else { return [] }
        return history.map(\.id)
    }

    private struct MinimalLegacyRoomLayout: Decodable {
        let storedItemIDs: [String]?
    }

    private func extractLegacyPlacedItemIDs(from data: Data?) -> [String] {
        let legacyAll = RoomDefaultLayout.legacyV03ItemIDs
        guard let data,
              let decoded = try? JSONDecoder().decode(MinimalLegacyRoomLayout.self, from: data),
              let stored = decoded.storedItemIDs
        else {
            return legacyAll
        }
        let stowedSet = Set(stored)
        return legacyAll.filter { !stowedSet.contains($0) }
    }

    // MARK: - Comfort Sync (Derived Only)

    @discardableResult
    func syncComfort(with placedItemIDs: [String]) -> Int {
        let prevMax = state.historicalMaxComfort
        let computed = EconomyEngine.syncComfort(
            placedItemIDs: placedItemIDs,
            state: &state,
            config: config
        )
        if currentComfort != computed {
            currentComfort = computed
        }
        if state.historicalMaxComfort != prevMax {
            persist()
        }
        return computed
    }

    // MARK: - Atomic Transactions

    @discardableResult
    func settleFocusRun(_ run: FocusRun) -> FocusRewardGrant? {
        var next = state
        let (grant, alreadySettled) = EconomyEngine.settleFocusRun(run, state: &next, config: config)
        guard !alreadySettled, let grant else {
            return grant
        }
        state = next
        persist()
        if grant.coinsAwarded > 0 {
            let label = run.name.trimmingCharacters(in: .whitespacesAndNewlines)
            recordCoinLedger(title: label.isEmpty ? "完成专注任务" : "完成专注 · \(label)", delta: grant.coinsAwarded)
        }
        if grant.didLevelUp {
            let info = EconomyEngine.levelInfo(for: state.totalExp, config: config)
            latestLevelUp = LevelUpNotice(
                levelBefore: grant.levelBefore,
                levelAfter: grant.levelAfter,
                newTitle: info.title
            )
            onLevelUp?(grant)
        }
        return grant
    }

    @discardableResult
    func purchaseFurniture(_ itemID: String, layoutStore: RoomLayoutStore) -> PurchaseFurnitureResult {
        guard !isTransacting else { return .alreadyOwned }
        isTransacting = true
        defer { isTransacting = false }

        var next = state
        let beforeCoins = state.coins
        let result = EconomyEngine.purchaseFurniture(itemID, state: &next, config: config)
        if case .success(let item, _) = result {
            state = next
            persist()
            recordCoinLedger(title: "购买家具 · \(item.name)", delta: next.coins - beforeCoins)
            // Purchased furniture enters the Furniture Warehouse automatically (not placed yet -> comfort unchanged)
            layoutStore.registerPurchasedFurniture(itemID, ownedIDs: Set(state.ownedFurnitureIDs))
            syncComfort(with: layoutStore.placedItems.map(\.id))
        }
        return result
    }

    @discardableResult
    func purchaseFood(_ foodID: String) -> PurchaseFoodResult {
        guard !isTransacting else { return .insufficientCoins(required: 0, current: state.coins) }
        isTransacting = true
        defer { isTransacting = false }

        var next = state
        let beforeCoins = state.coins
        let result = EconomyEngine.purchaseFood(foodID, state: &next, config: config)
        if case .success(let food, _, _) = result {
            state = next
            persist()
            recordCoinLedger(title: "购买零食 · \(food.name)", delta: next.coins - beforeCoins)
        }
        return result
    }

    @discardableResult
    func feedFood(_ foodID: String, dragToken: UUID) -> FeedFoodResult {
        if processedFeedTokens.contains(dragToken) {
            return .duplicateEvent
        }
        guard !isTransacting else { return .duplicateEvent }
        isTransacting = true
        defer { isTransacting = false }

        var next = state
        let result = EconomyEngine.feedFood(foodID, state: &next, config: config)
        if case .success(let food, _, _, _) = result {
            processedFeedTokens.insert(dragToken)
            if processedFeedTokens.count > 256 {
                processedFeedTokens.removeAll()
                processedFeedTokens.insert(dragToken)
            }
            state = next
            lastFedAt = Date()
            lastFedFoodID = food.id
            persist()
            onFed?(food)
        }
        return result
    }

    @discardableResult
    func spendCoins(_ amount: Int) -> SpendCoinsResult {
        guard !isTransacting else { return .busy }
        isTransacting = true
        defer { isTransacting = false }

        let cost = max(0, amount)
        let available = EconomyEngine.spendableCoins(state)
        guard available >= cost else {
            return .insufficientCoins(required: cost, current: available)
        }
        var next = state
        next.coins -= cost
        state = next
        persist()
        recordCoinLedger(title: "看山币支出", delta: -cost)
        return .success(remainingCoins: EconomyEngine.spendableCoins(state))
    }

    @discardableResult
    func claimDailyCheckIn(bonus: Int = 100) -> Bool {
        let key = "kanshan.dailyCheckIn.lastDate"
        let today = CoinLedgerEntry.todayString()
        guard AccountSaveStorage.defaults.string(forKey: key) != today else { return false }
        guard !isTransacting else { return false }
        isTransacting = true
        defer { isTransacting = false }
        var next = state
        next.coins += max(0, bonus)
        state = next
        AccountSaveStorage.defaults.set(today, forKey: key)
        persist()
        recordCoinLedger(title: "每日登录打卡", delta: bonus)
        return true
    }

    private static let coinLedgerKey = "kanshan.coin.ledger.v1"

    var coinLedger: [CoinLedgerEntry] {
        guard let data = AccountSaveStorage.defaults.data(forKey: Self.coinLedgerKey),
              let entries = try? JSONDecoder().decode([CoinLedgerEntry].self, from: data) else {
            return []
        }
        return entries
    }

    func recordCoinLedger(title: String, delta: Int) {
        guard delta != 0 else { return }
        var list = coinLedger
        list.insert(CoinLedgerEntry(title: title, delta: delta), at: 0)
        if list.count > 200 { list = Array(list.prefix(200)) }
        if let data = try? JSONEncoder().encode(list) {
            AccountSaveStorage.defaults.set(data, forKey: Self.coinLedgerKey)
        }
        objectWillChange.send()
    }

    @discardableResult
    func freezeSceneHold(purchaseID: String, sceneID: String, priceCoins: Int, priceRevision: String) -> SceneHoldResult {
        guard !isTransacting else { return .busy }
        isTransacting = true
        defer { isTransacting = false }
        var next = state
        let result = EconomyEngine.freezeScenePurchase(
            purchaseID: purchaseID, sceneID: sceneID, priceCoins: priceCoins,
            priceRevision: priceRevision, state: &next)
        if case .frozen = result {
            state = next
            persist()
        }
        return result
    }

    @discardableResult
    func commitSceneHold(_ purchaseID: String) -> SceneHoldResult {
        guard !isTransacting else { return .busy }
        isTransacting = true
        defer { isTransacting = false }
        var next = state
        let result = EconomyEngine.commitScenePurchase(purchaseID: purchaseID, state: &next)
        if case .committed = result {
            state = next
            persist()
        }
        return result
    }

    @discardableResult
    func releaseSceneHold(_ purchaseID: String) -> SceneHoldResult {
        guard !isTransacting else { return .busy }
        isTransacting = true
        defer { isTransacting = false }
        var next = state
        let result = EconomyEngine.releaseScenePurchase(purchaseID: purchaseID, state: &next)
        if case .released = result, state.sceneHolds != next.sceneHolds {
            state = next
            persist()
        }
        return result
    }

    func persist() {
        if let data = try? JSONEncoder().encode(state) {
            store.set(data, forKey: storageKey)
            store.synchronize()
        }
    }

    #if DEBUG
    func debugResetIsolatedTestSave() {
        guard storageKey.hasSuffix(".test") else { return }
        store.removeObject(forKey: storageKey)
        store.removeObject(forKey: backupKey)
        store.synchronize()
        processedFeedTokens.removeAll()
        latestLevelUp = nil
        loadOrMigrate()
    }
    #endif
}
