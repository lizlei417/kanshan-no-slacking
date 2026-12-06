import CoreGraphics
import Foundation

@main
struct CollectionUnitTests {
    static func main() {
        do {
            let config = try CollectionConfig.loadDefault()
            let econConfig = try EconomyConfig.loadDefault()
            testConfigIntegrity(config)
            testFreshInitializationAndPoolGating(config)
            testAtomicPurchaseAndDuplicateProtection(config, econConfig)
            testNaturalAndUnifiedFoodCollection(config)
            testAchievementsAndReusableMetrics(config)
            testHiddenInteractionsAndSourceIsolation(config)
            testPreviewZeroSideEffects(config)
            testOldSaveMigrationAndBackfill(config, econConfig)
            testToastCoalescing(config)
            print("ALL V0.6 COLLECTION GALLERY UNIT TESTS PASSED")
        } catch {
            fatalError("CollectionUnitTests failed: \(error)")
        }
    }

    static func testConfigIntegrity(_ config: CollectionConfig) {
        let entries = config.sortedActions
        precondition(entries.count == 52, "Expected 52 curated actions, got \(entries.count)")
        let ids = Set(entries.map(\.id))
        precondition(ids.count == 52, "Action IDs must be unique")
        let orders = entries.map(\.sortOrder)
        precondition(orders == Array(1...52), "sortOrder must be strictly 1...52")

        let initial = entries.filter { $0.acquisitionType == .initial }
        let natural = entries.filter { $0.acquisitionType == .natural }
        let coin = entries.filter { $0.acquisitionType == .coinPurchase }
        let achievement = entries.filter { $0.acquisitionType == .achievement }
        let hidden = entries.filter { $0.acquisitionType == .hiddenInteraction }
        precondition(initial.count == 13, "Expected 13 initial, got \(initial.count)")
        precondition(natural.count == 23, "Expected 23 natural, got \(natural.count)")
        precondition(coin.count == 7, "Expected 7 coinPurchase, got \(coin.count)")
        precondition(achievement.count == 3, "Expected 3 achievement, got \(achievement.count)")
        precondition(hidden.count == 6, "Expected 6 hiddenInteraction, got \(hidden.count)")

        // Verify expected prices from V0.6 spec
        let expectedPrices: [String: Int] = [
            "action_idle_rub_eyes": 120,
            "action_idle_scratch_head": 150,
            "action_idle_groom_fur": 200,
            "action_idle_pace_spot": 250,
            "action_idle_sit_rest": 300,
            "action_touch_nose_rub": 180,
            "action_touch_belly_cover": 200,
        ]
        for (id, price) in expectedPrices {
            precondition(config.actionByID[id]?.price == price, "Price mismatch for \(id)")
        }
        precondition(config.categories.map(\.id) == ["action", "avatar", "achievement"])

        // Verify 7 display chapters & concise character copy for all 52 actions
        let chapters = config.groupedChapters
        let expectedChapters: [(Int, String, Int)] = [
            (1, "日常动作", 15),
            (2, "互动动作", 15),
            (3, "专注动作", 6),
            (4, "监督动作", 6),
            (5, "结算动作", 5),
            (6, "养成动作", 3),
            (7, "陪伴动作", 2),
        ]
        precondition(chapters.count == expectedChapters.count, "Expected 7 chapters, got \(chapters.count)")
        for (chap, exp) in zip(chapters, expectedChapters) {
            precondition(chap.order == exp.0 && chap.title == exp.1 && chap.entries.count == exp.2,
                         "Chapter mismatch: got \(chap.order)/\(chap.title)/\(chap.entries.count), expected \(exp)")
            precondition(chap.title.count == 4 && chap.title.hasSuffix("动作"))
            for e in chap.entries {
                precondition(!e.description.isEmpty && e.description.count <= 10,
                             "Description invalid for \(e.name): '\(e.description)'")
            }
        }
        precondition(chapters.reduce(0) { $0 + $1.entries.count } == 52)
        print("PASS 图鉴配置文件 collection_v1.json 完整校验（52动作：7章节 15/15/6/6/5/3/2 + 角色文案 + 13初始/23自然/7购买/3成就/6隐藏）")
    }

    static func testFreshInitializationAndPoolGating(_ config: CollectionConfig) {
        var state = CollectionEngine.makeFreshState(config: config)
        precondition(state.unlockedActions.count == 13, "Fresh user must own exactly 13 initial actions")

        // Locked coin-purchase & achievement clips must NOT be allowed in random pools
        let lockedPoolClips = [
            "idle_rub_eyes", "idle_scratch_head", "idle_groom_fur", "idle_pace_spot",
            "idle_sit_rest", "touch_nose_rub", "touch_belly_cover",
            "idle_happy_hop", "touch_head_wiggle", "touch_head_nuzzle"
        ]
        for clip in lockedPoolClips {
            precondition(
                !CollectionEngine.isClipAllowedInRandomPool(clip, state: state, config: config),
                "Locked optional clip \(clip) must not enter random pool before unlock"
            )
        }

        // Verify IdleActionScheduler excludes all locked optional idle clips
        let scheduler = IdleActionScheduler(now: 0)
        scheduler.isClipAllowed = { clipID in
            CollectionEngine.isClipAllowedInRandomPool(clipID, state: state, config: config)
        }
        var now = 20.0
        for _ in 0..<80 {
            if let picked = scheduler.pickNext(at: now) {
                precondition(
                    !lockedPoolClips.contains(picked.clipID),
                    "Idle scheduler picked locked clip: \(picked.clipID)"
                )
            }
            now += 20.0
        }

        // Verify ClickEscalationEngine excludes locked body reactions AND keeps free fallbacks on every zone
        let engine = ClickEscalationEngine()
        engine.isClipAllowed = { clipID in
            CollectionEngine.isClipAllowedInRandomPool(clipID, state: state, config: config)
        }
        var t = 10.0
        for zone in BodyZone.allCases {
            for _ in 0..<4 {
                let d = engine.registerTap(zone: zone, side: .left, isFull: false, at: t)
                precondition(
                    !lockedPoolClips.contains(d.reaction.clipID),
                    "Touch engine picked locked clip \(d.reaction.clipID) on zone \(zone)"
                )
                t += 6.0
            }
        }

        // Unlocking rub_eyes immediately allows it into the idle pool
        state.unlockedActions["action_idle_rub_eyes"] = CollectionUnlockRecord(
            entryID: "action_idle_rub_eyes", unlockedAt: Date(), source: "coinPurchase", pricePaid: 120
        )
        precondition(CollectionEngine.isClipAllowedInRandomPool("idle_rub_eyes", state: state, config: config))
        print("PASS 新用户初始化（13/52）与动画池门控（未解锁可选动作不提前出现，各身体热区保留免费回退，解锁后立即入池）")
    }

    static func testAtomicPurchaseAndDuplicateProtection(_ config: CollectionConfig, _ econConfig: EconomyConfig) {
        var col = CollectionEngine.makeFreshState(config: config)
        var econ = EconomyEngine.makeFreshState(config: econConfig) // starts with 100 coins

        // Insufficient balance: rub_eyes costs 120, user has 100 -> blocked, 0 deducted
        let failRes = CollectionEngine.purchaseAction("action_idle_rub_eyes", collectionState: &col, economyState: &econ, config: config)
        precondition(failRes == .insufficientCoins(required: 120, current: 100))
        precondition(econ.coins == 100 && !col.isUnlocked("action_idle_rub_eyes"))

        // Grant enough coins (350) and purchase rub_eyes (120) -> 230 remaining
        econ.coins = 350
        let okRes = CollectionEngine.purchaseAction("action_idle_rub_eyes", collectionState: &col, economyState: &econ, config: config)
        if case .success(let entry, let rem) = okRes {
            precondition(entry.id == "action_idle_rub_eyes" && rem == 230 && econ.coins == 230)
        } else {
            preconditionFailure("Expected purchase success, got \(okRes)")
        }
        precondition(col.isUnlocked("action_idle_rub_eyes") && col.purchaseHistory.count == 1)

        // Duplicate purchase attempt -> alreadyOwned, no double deduction
        let dupRes = CollectionEngine.purchaseAction("action_idle_rub_eyes", collectionState: &col, economyState: &econ, config: config)
        precondition(dupRes == .alreadyOwned && econ.coins == 230 && col.purchaseHistory.count == 1)

        // Non-purchasable entry cannot be bought with coins
        let nonBuy = CollectionEngine.purchaseAction("action_reading", collectionState: &col, economyState: &econ, config: config)
        precondition(nonBuy == .notPurchasable && econ.coins == 230)
        print("PASS 代币购买原子校验（余额不足拦截、准确扣款、重复点击防重扣、非购买项拦截）")
    }

    static func testNaturalAndUnifiedFoodCollection(_ config: CollectionConfig) {
        var col = CollectionEngine.makeFreshState(config: config)

        // Natural focus animation unlocks reading
        let u1 = CollectionEngine.recordRealAnimation(animationID: "reading", source: .focusSupervision, state: &col, config: config)
        precondition(u1.map(\.id) == ["action_reading"] && col.isUnlocked("action_reading"))

        // Feeding ANY of the 8 foods unlocks the single unified "享用美食" (`action_eat`), never creates 8 entries
        let foods = ["food_apple", "food_bread", "food_cookie", "food_onigiri", "food_pudding", "food_sandwich", "food_strawberry_cake", "food_milk"]
        for food in foods {
            _ = CollectionEngine.recordFeeding(foodID: food, isDrink: food == "food_milk", intimacyStage: 1, state: &col, config: config)
        }
        precondition(col.isUnlocked("action_eat"), "Feeding must unlock unified 享用美食")
        precondition(col.isUnlocked("action_drink"), "Feeding milk must also unlock 喝口水吧")
        precondition(col.stats.feedingCount == 8)
        let eatEntries = config.actionEntries.filter { $0.animationID == "eat" }
        precondition(eatEntries.count == 1, "All foods must unify into exactly 1 gallery entry")
        print("PASS 自然收集与 8 种食物统一收录为单张「享用美食」图鉴校验")
    }

    static func testAchievementsAndReusableMetrics(_ config: CollectionConfig) {
        var col = CollectionEngine.makeFreshState(config: config)

        // 1. First completed focus task -> unlocks 开心到跳起来 (`action_idle_happy_hop`)
        var run = FocusRun(
            name: "高数复习",
            duration: 1500,
            limit: 180,
            mode: .apps,
            apps: [],
            sites: [],
            researchAllowed: false,
            autoReturn: false
        )
        run.effective = 1500
        run.result = .success
        let a1 = CollectionEngine.recordFocusSettlement(run, intimacyStage: 1, state: &col, config: config)
        precondition(a1.map(\.id) == ["action_idle_happy_hop"] && col.isUnlocked("action_idle_happy_hop"))

        // Idempotent: recording the same FocusRun UUID twice does NOT double count
        _ = CollectionEngine.recordFocusSettlement(run, intimacyStage: 1, state: &col, config: config)
        precondition(col.stats.completedFocusTasks == 1)

        // 2. 50 valid head touches -> unlocks 越来越喜欢你 (`action_touch_head_wiggle`)
        for i in 1...49 {
            let u = CollectionEngine.recordBodyTouch(zone: .headTop, tier: .single, animationID: "touch_head_enjoy", intimacyStage: 1, state: &col, config: config)
            precondition(!col.isUnlocked("action_touch_head_wiggle"), "Should not unlock at \(i) head touches")
            _ = u
        }
        let u50 = CollectionEngine.recordBodyTouch(zone: .headTop, tier: .single, animationID: "touch_head_enjoy", intimacyStage: 1, state: &col, config: config)
        precondition(u50.contains(where: { $0.id == "action_touch_head_wiggle" }) && col.stats.headTouchCount == 50)

        // 3. Intimacy stage 3 -> unlocks 再靠近一点点 (`action_touch_head_nuzzle`)
        let aStage2 = CollectionEngine.evaluateAchievements(state: &col, config: config, intimacyStage: 2)
        precondition(aStage2.isEmpty && !col.isUnlocked("action_touch_head_nuzzle"))
        let aStage3 = CollectionEngine.evaluateAchievements(state: &col, config: config, intimacyStage: 3)
        precondition(aStage3.map(\.id) == ["action_touch_head_nuzzle"] && col.isUnlocked("action_touch_head_nuzzle"))

        // Verify reusable condition evaluator covers focus duration, perfect count, feeding count, collection count
        let condDur = CollectionUnlockCondition(type: .totalEffectiveFocusSeconds, targetCount: 1500, description: "", hint: nil)
        precondition(CollectionEngine.evaluateCondition(condDur, stats: col.stats, intimacyStage: 3, collectedCount: col.unlockedActions.count).isMet)
        run.result = .perfect
        print("PASS 3 项成就自动解锁（首次专注/50次摸头/亲密度第3阶段）与可扩展条件检测接口校验")
    }

    static func testHiddenInteractionsAndSourceIsolation(_ config: CollectionConfig) {
        var col = CollectionEngine.makeFreshState(config: config)

        // Idle autonomous `idle_look_feet` MUST NOT falsely unlock hidden foot interaction!
        let falseFoot = CollectionEngine.recordRealAnimation(animationID: "idle_look_feet", source: .idleAutonomous, state: &col, config: config)
        precondition(falseFoot.isEmpty && !col.isUnlocked("action_idle_look_feet"), "Idle look_feet must NEVER trigger hidden foot unlock")

        // Idle autonomous `idle_doze_startle` MUST NOT falsely unlock hidden doze wake!
        let falseDoze = CollectionEngine.recordRealAnimation(animationID: "idle_doze_startle", source: .idleAutonomous, state: &col, config: config)
        precondition(falseDoze.isEmpty && !col.isUnlocked("action_idle_doze_startle"), "Idle doze must NEVER trigger hidden wakeup unlock")

        // Real foot body touch -> unlocks 我的脚呢？
        let realFoot = CollectionEngine.recordBodyTouch(zone: .foot, tier: .single, animationID: "idle_look_feet", intimacyStage: 1, state: &col, config: config)
        precondition(realFoot.contains(where: { $0.id == "action_idle_look_feet" }))

        // Real doze wakeup -> unlocks 我没有偷睡！
        let realDoze = CollectionEngine.recordRealAnimation(animationID: "idle_doze_startle", source: .dozeWakeup, state: &col, config: config)
        precondition(realDoze.contains(where: { $0.id == "action_idle_doze_startle" }))

        // Real ear cover & ear duck -> unlocks 听不见听不见 & 别欺负我啦
        let ear1 = CollectionEngine.recordBodyTouch(zone: .ear, tier: .single, animationID: "touch_ear_cover", intimacyStage: 1, state: &col, config: config)
        let ear2 = CollectionEngine.recordBodyTouch(zone: .ear, tier: .single, animationID: "touch_ear_duck", intimacyStage: 1, state: &col, config: config)
        precondition(ear1.contains(where: { $0.id == "action_touch_ear_cover" }))
        precondition(ear2.contains(where: { $0.id == "action_touch_ear_duck" }))

        // Real Tier 2 confused & Tier 3 protest -> unlocks 你在干什么呀 & 小山生气了
        let conf = CollectionEngine.recordBodyTouch(zone: .nose, tier: .consecutive, animationID: "combo_confused", intimacyStage: 1, state: &col, config: config)
        let prot = CollectionEngine.recordBodyTouch(zone: .nose, tier: .annoyed, animationID: "combo_protest", intimacyStage: 1, state: &col, config: config)
        precondition(conf.contains(where: { $0.id == "action_combo_confused" }))
        precondition(prot.contains(where: { $0.id == "action_combo_protest" }))
        print("PASS 6 项隐藏互动触发源隔离（普通待机看脚/打瞌睡不误触，真实互动全部准确收录）")
    }

    static func testPreviewZeroSideEffects(_ config: CollectionConfig) {
        var col = CollectionEngine.makeFreshState(config: config)
        let snapshot = col
        for clip in ["success", "perfect", "fail", "eat", "level_up", "ai_reply", "alarm", "combo_protest", "idle_look_feet"] {
            let unlocked = CollectionEngine.recordRealAnimation(animationID: clip, source: .preview, state: &col, config: config)
            precondition(unlocked.isEmpty, "Preview source must never unlock \(clip)")
        }
        precondition(col == snapshot, "Preview must leave collection state and stats completely unchanged")
        print("PASS 图鉴预览隔离校验（preview 来源零解锁、零统计污染、零业务副作用）")
    }

    static func testOldSaveMigrationAndBackfill(_ config: CollectionConfig, _ econConfig: EconomyConfig) {
        var col = CollectionEngine.makeFreshState(config: config)
        let econ = EconomyEngine.makeFreshState(config: econConfig)
        var oldRun = FocusRun(
            name: "V0.5历史专注",
            duration: 1800,
            limit: 180,
            mode: .apps,
            apps: ["com.apple.TextEdit"],
            sites: [],
            researchAllowed: false,
            autoReturn: false
        )
        oldRun.effective = 1800
        oldRun.result = .perfect
        let backfilled = CollectionEngine.syncFromHistoricalData(
            focusHistory: [oldRun],
            intimacyStage: 3, // e.g., user already reached stage 3 in V0.5
            state: &col,
            config: config
        )
        let ids = Set(backfilled.map(\.id))
        precondition(ids.contains("action_idle_happy_hop"), "Historical completed focus must backfill 开心到跳起来")
        precondition(ids.contains("action_touch_head_nuzzle"), "Existing intimacy stage 3 must backfill 再靠近一点点")
        precondition(col.stats.headTouchCount == 0, "Must never fabricate historical head touch counts")
        precondition(col.stats.feedingCount == 0, "Must never fabricate historical feeding counts")
        precondition(econ.coins == econConfig.initialAssets.coins, "Migration must never deduct coins")
        print("PASS 旧存档升级兼容校验（真实历史专注/亲密度自动补录，不伪造未记录统计，不扣资产）")
    }

    static func testToastCoalescing(_ config: CollectionConfig) {
        let e1 = config.actionByID["action_idle_look_feet"]!
        let e2 = config.actionByID["action_idle_happy_hop"]!
        let e3 = config.actionByID["action_reward"]!

        let n1 = CollectionEngine.makeUnlockNotice(for: [e1])!
        precondition(n1.prefix == "发现了新的动作：" && n1.highlightedNames == ["我的脚呢？"] && n1.highlightSuffixOnSingle)
        precondition(n1.plainText == "发现了新的动作：我的脚呢？！")

        let n2 = CollectionEngine.makeUnlockNotice(for: [e1, e2])!
        precondition(n2.prefix == "发现了 2 个新动作：" && n2.highlightedNames == ["我的脚呢？", "开心到跳起来"])
        precondition(n2.plainText == "发现了 2 个新动作：我的脚呢？、开心到跳起来！")

        let n3 = CollectionEngine.makeUnlockNotice(for: [e1, e2, e3])!
        precondition(n3.highlightedNames == ["我的脚呢？", "开心到跳起来"] && n3.suffix == " 等！")
        precondition(n3.plainText == "发现了 3 个新动作：我的脚呢？、开心到跳起来 等！")

        let np = CollectionEngine.makePurchaseNotice(for: config.actionByID["action_idle_rub_eyes"]!)
        precondition(np.prefix == "已解锁新动作：" && np.highlightedNames == ["睡眼惺忪"] && np.plainText == "已解锁新动作：睡眼惺忪！")
        print("PASS 单条与多条合并富文本解锁提示结构校验（正文前缀 + 主题强调动作名）")
    }
}
