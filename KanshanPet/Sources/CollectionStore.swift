import AppKit
import Foundation
import SwiftUI

/// Persistent, observable collection gallery store.
/// Separates user save state from static `collection_v1.json`, shares the single `EconomyStore` coin balance,
/// and coalesces lightweight unlock notifications without interrupting focus.
final class CollectionStore: ObservableObject {
    static let shared = CollectionStore()

    let config: CollectionConfig

    @Published private(set) var state: CollectionSaveData
    @Published var latestUnlockNotice: CollectionUnlockNotice? = nil

    var latestUnlockToast: String? { latestUnlockNotice?.plainText }

    /// Invoked with coalesced rich-text unlock notice (for desktop bubble when not violating).
    var onUnlockedNotice: ((CollectionUnlockNotice) -> Void)?

    private let baseStore: UserDefaults
    private var store: UserDefaults { baseStore === UserDefaults.standard ? AccountSaveStorage.defaults : baseStore }
    private var isPurchasing = false
    private var pendingUnlockBatch: [CollectionActionEntry] = []
    private var coalesceTimer: Timer?
    private var toastDismissTimer: Timer?
    private var thumbnailCache: [String: NSImage] = [:]
    private var grayscaleThumbnailCache: [String: NSImage] = [:]

    var storageKey: String {
        #if DEBUG
        if CommandLine.arguments.contains("--v06-collection-verify") {
            return "kanshan.collection.v1.verify.test"
        }
        if CommandLine.arguments.contains("--v06-collection-fresh") {
            return "kanshan.collection.v1.fresh.test"
        }
        if CommandLine.arguments.contains("--v06-collection-migration") {
            return "kanshan.collection.v1.migration.test"
        }
        if CommandLine.arguments.contains("--v04-fresh-verify")
            || CommandLine.arguments.contains("--v04-migration-verify")
            || CommandLine.arguments.contains("--v05-verify")
        {
            return "kanshan.collection.v1.test"
        }
        #endif
        return "kanshan.collection.v1"
    }

    init(store: UserDefaults = .standard) {
        self.baseStore = store
        do {
            self.config = try CollectionConfig.loadDefault()
        } catch {
            fatalError("加载图鉴配置 collection_v1.json 失败: \(error)")
        }
        self.state = CollectionEngine.makeFreshState(config: config)
        loadOrInitialize()
    }

    // MARK: - Derived Read Properties

    var allActionEntries: [CollectionActionEntry] {
        config.sortedActions
    }

    var actionChapters: [CollectionActionChapter] {
        config.groupedChapters
    }

    var collectedActionCount: Int {
        config.actionEntries.reduce(0) { $0 + (state.isUnlocked($1.id) ? 1 : 0) }
    }

    var totalActionCount: Int {
        config.actionEntries.count
    }

    var collectionProgressFraction: Double {
        guard totalActionCount > 0 else { return 0 }
        return Double(collectedActionCount) / Double(totalActionCount)
    }

    func isUnlocked(_ entryID: String) -> Bool {
        state.isUnlocked(entryID)
    }

    func unlockedAt(_ entryID: String) -> Date? {
        state.unlockedAt(entryID)
    }

    func isClipAllowedInRandomPool(_ clipID: String) -> Bool {
        CollectionEngine.isClipAllowedInRandomPool(clipID, state: state, config: config)
    }

    func conditionProgress(
        for entry: CollectionActionEntry,
        intimacyStage: Int
    ) -> CollectionConditionProgress {
        CollectionEngine.evaluateCondition(
            entry.unlockCondition,
            stats: state.stats,
            intimacyStage: intimacyStage,
            collectedCount: collectedActionCount
        )
    }

    /// Loads the dedicated lightweight 220px WebP thumbnail on demand (never decodes the 2,401 animation frames).
    /// When `grayscale == true`, returns a cached pixel-level desaturated & softened NSImage so colorful props
    /// (stars, hearts, books, clocks) render in genuine grayscale across all themes and Retina snapshots.
    func thumbnailImage(for entry: CollectionActionEntry, grayscale: Bool = false) -> NSImage? {
        if grayscale, let grayHit = grayscaleThumbnailCache[entry.id] {
            return grayHit
        }
        let colorImg: NSImage
        if let hit = thumbnailCache[entry.id] {
            colorImg = hit
        } else {
            guard let url = Bundle.main.resourceURL?.appendingPathComponent(entry.thumbnailPath),
                  let image = NSImage(contentsOf: url)
            else {
                return nil
            }
            thumbnailCache[entry.id] = image
            colorImg = image
        }
        guard grayscale else { return colorImg }

        let gray = Self.makeGrayscaleThumbnail(from: colorImg) ?? colorImg
        grayscaleThumbnailCache[entry.id] = gray
        return gray
    }

    /// Lightweight pure-CPU RGBA desaturation (zero Metal/CIContext GPU memory overhead).
    private static func makeGrayscaleThumbnail(from image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok: Bool = pixels.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: cs,
                      bitmapInfo: bitmapInfo
                  )
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }

        // Desaturate in-place (Rec.709 luma) with gentle brightness/contrast softening while preserving premultiplied alpha.
        let count = pixels.count
        var i = 0
        while i < count {
            let a = pixels[i + 3]
            if a > 0 {
                let af = Float(a) / 255.0
                let r = Float(pixels[i]) / af
                let g = Float(pixels[i + 1]) / af
                let b = Float(pixels[i + 2]) / af
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                // Gentle contrast 0.88 around midpoint 128 + slight darkening -10
                let softened = max(0, min(255, (luma - 128.0) * 0.88 + 128.0 - 10.0))
                let premul = UInt8(max(0, min(255, (softened * af).rounded())))
                pixels[i] = premul
                pixels[i + 1] = premul
                pixels[i + 2] = premul
            }
            i += 4
        }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let outCG = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: cs,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else { return nil }
        return NSImage(cgImage: outCG, size: image.size)
    }

    // MARK: - Persistence & Migration

    func loadOrInitialize() {
        coalesceTimer?.invalidate()
        toastDismissTimer?.invalidate()
        pendingUnlockBatch.removeAll()
        latestUnlockNotice = nil
        if let data = store.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(CollectionSaveData.self, from: data),
           decoded.initialized
        {
            state = CollectionEngine.sanitize(decoded, config: config)
            persist()
            return
        }
        state = CollectionEngine.makeFreshState(config: config)
        persist()
    }

    func persist() {
        if let data = try? JSONEncoder().encode(state) {
            store.set(data, forKey: storageKey)
            store.synchronize()
        }
    }

    /// Backfills real focus history & intimacy stage on launch (e.g. upgrading from V0.5 -> V0.6) without toast spam.
    func syncFromExistingProgress(focusHistory: [FocusRun], intimacyStage: Int) {
        var next = state
        let unlocked = CollectionEngine.syncFromHistoricalData(
            focusHistory: focusHistory,
            intimacyStage: intimacyStage,
            state: &next,
            config: config
        )
        if next != state {
            state = next
            persist()
        }
        _ = unlocked
    }

    // MARK: - Real Gameplay Event Hooks (Never Invoked by Gallery Preview)

    func recordRealAnimation(_ animationID: String, source: PetAnimationTriggerSource) {
        guard source != .preview else { return }
        var next = state
        let unlocked = CollectionEngine.recordRealAnimation(
            animationID: animationID,
            source: source,
            state: &next,
            config: config
        )
        if next != state {
            state = next
            persist()
            enqueueUnlockNotifications(unlocked)
        }
    }

    func recordBodyTouch(zone: BodyZone, tier: ClickTier, animationID: String, intimacyStage: Int) {
        var next = state
        let unlocked = CollectionEngine.recordBodyTouch(
            zone: zone,
            tier: tier,
            animationID: animationID,
            intimacyStage: intimacyStage,
            state: &next,
            config: config
        )
        if next != state {
            state = next
            persist()
            enqueueUnlockNotifications(unlocked)
        }
    }

    func recordDozeWakeup() {
        recordRealAnimation("idle_doze_startle", source: .dozeWakeup)
    }

    func recordFeeding(foodID: String, isDrink: Bool, intimacyStage: Int) {
        var next = state
        let unlocked = CollectionEngine.recordFeeding(
            foodID: foodID,
            isDrink: isDrink,
            intimacyStage: intimacyStage,
            state: &next,
            config: config
        )
        if next != state {
            state = next
            persist()
            enqueueUnlockNotifications(unlocked)
        }
    }

    func recordFocusSettlement(_ run: FocusRun, intimacyStage: Int) {
        var next = state
        let unlocked = CollectionEngine.recordFocusSettlement(
            run,
            intimacyStage: intimacyStage,
            state: &next,
            config: config
        )
        if next != state {
            state = next
            persist()
            enqueueUnlockNotifications(unlocked)
        }
    }

    func evaluateAchievements(intimacyStage: Int) {
        var next = state
        let unlocked = CollectionEngine.evaluateAchievements(
            state: &next,
            config: config,
            intimacyStage: intimacyStage
        )
        if next != state {
            state = next
            persist()
            enqueueUnlockNotifications(unlocked)
        }
    }

    // MARK: - Atomic Coin Purchase (Single EconomyStore Currency Balance)

    @discardableResult
    func purchaseAction(_ entryID: String, economy: EconomyStore) -> PurchaseActionResult {
        guard !isPurchasing else { return .busy }
        isPurchasing = true
        defer { isPurchasing = false }

        guard let entry = config.actionByID[entryID] else { return .entryNotFound }
        guard entry.acquisitionType == .coinPurchase else { return .notPurchasable }
        if state.isUnlocked(entryID) { return .alreadyOwned }

        let price = max(0, entry.price)
        let spendResult = economy.spendCoins(price)
        switch spendResult {
        case .success(let remaining):
            var next = state
            let now = Date()
            next.unlockedActions[entryID] = CollectionUnlockRecord(
                entryID: entryID,
                unlockedAt: now,
                source: "coinPurchase",
                pricePaid: price
            )
            next.purchaseHistory.append(
                CollectionPurchaseRecord(entryID: entryID, pricePaid: price, purchasedAt: now)
            )
            state = next
            persist()
            let notice = CollectionEngine.makePurchaseNotice(for: entry)
            showUnlockNoticeNow(notice)
            return .success(entry: entry, remainingCoins: remaining)
        case .insufficientCoins(let required, let current):
            return .insufficientCoins(required: required, current: current)
        case .busy:
            return .busy
        }
    }

    // MARK: - Coalesced Lightweight Toast Notifications

    private func enqueueUnlockNotifications(_ entries: [CollectionActionEntry]) {
        guard !entries.isEmpty else { return }
        for e in entries where !pendingUnlockBatch.contains(where: { $0.id == e.id }) {
            pendingUnlockBatch.append(e)
        }
        coalesceTimer?.invalidate()
        coalesceTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.flushUnlockNotifications()
        }
    }

    private func flushUnlockNotifications() {
        coalesceTimer?.invalidate()
        coalesceTimer = nil
        let batch = pendingUnlockBatch
        pendingUnlockBatch.removeAll()
        guard let notice = CollectionEngine.makeUnlockNotice(for: batch) else { return }
        showUnlockNoticeNow(notice)
        onUnlockedNotice?(notice)
    }

    func showUnlockNoticeNow(_ notice: CollectionUnlockNotice, duration: TimeInterval = 3.8) {
        toastDismissTimer?.invalidate()
        withAnimation(.easeOut(duration: 0.18)) {
            latestUnlockNotice = notice
        }
        toastDismissTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            withAnimation(.easeIn(duration: 0.2)) {
                self?.latestUnlockNotice = nil
            }
        }
    }

    #if DEBUG
    func debugResetIsolatedTestSave() {
        guard storageKey.hasSuffix(".test") else { return }
        store.removeObject(forKey: storageKey)
        store.synchronize()
        pendingUnlockBatch.removeAll()
        coalesceTimer?.invalidate()
        latestUnlockNotice = nil
        loadOrInitialize()
    }
    #endif
}
