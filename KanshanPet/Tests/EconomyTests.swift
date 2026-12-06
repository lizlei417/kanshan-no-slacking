import Foundation

@main struct EconomyTests {
  static func main() throws {
    let configURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent("Config/economy_v1.json")
    let config = try EconomyConfig.load(from: configURL)

    // 1. Config integrity & arithmetic verification (Section 4, 5, 6, 7)
    precondition(config.schemaVersion == 1)
    precondition(config.initialAssets.coins == 100)
    precondition(config.initialAssets.exp == 0)
    precondition(config.initialAssets.intimacy == 0)
    precondition(Set(config.initialAssets.ownedFurnitureIDs) == Set(["furniture_desk", "furniture_chair", "furniture_bed"]))
    precondition(config.initialAssets.foodInventory["food_milk"] == 1)
    precondition(config.initialAssets.foodInventory["food_cookie"] == 1)

    precondition(config.furnitureCatalog.count == 18)
    let freeItems = config.furnitureCatalog.filter { $0.initiallyOwned }
    let paidItems = config.furnitureCatalog.filter { !$0.initiallyOwned }
    precondition(freeItems.count == 3)
    precondition(paidItems.count == 15)
    precondition(freeItems.reduce(0) { $0 + $1.comfort } == 60)
    precondition(paidItems.reduce(0) { $0 + $1.comfort } == 339)
    precondition(config.furnitureCatalog.reduce(0) { $0 + $1.comfort } == 399)
    precondition(paidItems.reduce(0) { $0 + $1.price } == 3390)

    let basicDecoSum = config.furnitureCatalog.filter { $0.group == "basic_decoration" }.reduce(0) { $0 + $1.price }
    let practicalSum = config.furnitureCatalog.filter { $0.group == "practical_furniture" }.reduce(0) { $0 + $1.price }
    let largeSum = config.furnitureCatalog.filter { $0.group == "large_furniture" }.reduce(0) { $0 + $1.price }
    let studySum = config.furnitureCatalog.filter { $0.group == "study_prop" }.reduce(0) { $0 + $1.price }
    precondition(basicDecoSum == 520 && practicalSum == 800 && largeSum == 1130 && studySum == 940)

    precondition(config.foodCatalog.count == 8)
    for food in config.foodCatalog {
      precondition(food.price == food.intimacyGain * 5, "Food ratio mismatch for \(food.id)")
    }
    precondition(config.growthLevels.count == 10)
    precondition(config.intimacyStages.count == 6)
    print("PASS 经济配置文件 economy_v1.json 完整性与全量数值校验（18家具/399舒适度/3390总价/8零食/10等级/6亲密阶段）")

    // 2. Focus Rewards: standard lookup table + edge cases (Section 3 & 13)
    func makeSupervisedRun(minutes: Int, outcome: Outcome, violations: Double = 0, research: Double = 0, unverified: Bool = false) -> FocusRun {
      var r = FocusRun(
        name: "专注测试",
        duration: Double(minutes * 60),
        limit: 180,
        mode: .apps,
        apps: ["com.apple.TextEdit"],
        sites: [],
        researchAllowed: true,
        autoReturn: false
      )
      r.effective = Double(minutes * 60)
      r.violations = violations
      r.research = research
      r.hadUnverifiedSupervision = unverified
      r.result = outcome
      return r
    }

    let table: [(Int, Int, Int, Int)] = [
      (10, 20, 30, 10),
      (15, 30, 45, 15),
      (25, 50, 75, 25),
      (30, 60, 90, 30),
      (45, 90, 135, 45),
      (60, 120, 180, 60),
      (90, 180, 270, 90),
      (120, 240, 360, 120),
      (180, 360, 540, 180),
      (240, 480, 720, 240),
    ]
    for (mins, normalCoins, perfectCoins, exp) in table {
      let n = EconomyEngine.previewFocusReward(for: makeSupervisedRun(minutes: mins, outcome: .success, violations: 12), config: config)
      precondition(n.tier == .normal && n.coins == normalCoins && n.exp == exp)
      let p = EconomyEngine.previewFocusReward(for: makeSupervisedRun(minutes: mins, outcome: .perfect), config: config)
      precondition(p.tier == .perfect && p.coins == perfectCoins && p.exp == exp)
    }

    // Floor to whole minutes & cap at target duration
    var floorRun = makeSupervisedRun(minutes: 25, outcome: .perfect)
    floorRun.effective = 25 * 60 + 59.9 // cannot exceed target duration
    let capped = EconomyEngine.previewFocusReward(for: floorRun, config: config)
    precondition(capped.minutes == 25 && capped.coins == 75 && capped.exp == 25)

    var subMinRun = makeSupervisedRun(minutes: 25, outcome: .perfect)
    subMinRun.effective = 24 * 60 + 59.0 // floors to 24 minutes
    let floored = EconomyEngine.previewFocusReward(for: subMinRun, config: config)
    precondition(floored.minutes == 24 && floored.coins == 72 && floored.exp == 24)

    // Unmonitored 25m -> 50 coins, 25 EXP
    var unmonitoredRun = FocusRun(
      name: "纯计时", duration: 1500, limit: 180, mode: .both, apps: [], sites: [],
      researchAllowed: true, autoReturn: false
    )
    unmonitoredRun.tick(.study, 1500)
    precondition(unmonitoredRun.result == .success)
    let unmonReward = EconomyEngine.previewFocusReward(for: unmonitoredRun, config: config)
    precondition(unmonReward.tier == .unmonitored && unmonReward.coins == 50 && unmonReward.exp == 25)

    // Allowed temp research without violations preserves Perfect
    let researchPerfect = makeSupervisedRun(minutes: 25, outcome: .perfect, violations: 0, research: 90)
    let rp = EconomyEngine.previewFocusReward(for: researchPerfect, config: config)
    precondition(rp.tier == .perfect && rp.coins == 75 && rp.exp == 25)

    // Recovered violation (debt == 0, violations > 0) falls back to normal
    var recoveredViolation = makeSupervisedRun(minutes: 25, outcome: .perfect, violations: 15)
    recoveredViolation.debt = 0
    let rv = EconomyEngine.previewFocusReward(for: recoveredViolation, config: config)
    precondition(rv.tier == .normal && rv.coins == 50 && rv.exp == 25)

    // Unverified supervision permission falls back to normal
    let unverifiedRun = makeSupervisedRun(minutes: 25, outcome: .perfect, violations: 0, unverified: true)
    let uv = EconomyEngine.previewFocusReward(for: unverifiedRun, config: config)
    precondition(uv.tier == .normal && uv.coins == 50 && uv.exp == 25)

    // Wall-clock tampering immunity: start/end 10 hours apart, but real monotonic effective = 60s -> only 1 minute
    var tampered = makeSupervisedRun(minutes: 60, outcome: .perfect)
    tampered.start = Date().addingTimeInterval(-36000)
    tampered.end = Date()
    tampered.effective = 60.0
    let tampReward = EconomyEngine.previewFocusReward(for: tampered, config: config)
    precondition(tampReward.minutes == 1 && tampReward.coins == 3 && tampReward.exp == 1)

    // Failed & Early: 0 coins, 0 EXP, never deducts existing assets
    var state = EconomyEngine.makeFreshState(config: config)
    precondition(state.coins == 100 && state.totalExp == 0 && state.intimacy == 0)

    let failedRun = makeSupervisedRun(minutes: 25, outcome: .failed, violations: 180)
    let (failGrant, failDup) = EconomyEngine.settleFocusRun(failedRun, state: &state, config: config)
    precondition(!failDup && failGrant?.coinsAwarded == 0 && failGrant?.expAwarded == 0 && state.coins == 100 && state.totalExp == 0)

    let earlyRun = makeSupervisedRun(minutes: 25, outcome: .early)
    let (earlyGrant, earlyDup) = EconomyEngine.settleFocusRun(earlyRun, state: &state, config: config)
    precondition(!earlyDup && earlyGrant?.coinsAwarded == 0 && earlyGrant?.expAwarded == 0 && state.coins == 100 && state.totalExp == 0)

    // Idempotent settlement by unique task UUID
    let perfect25 = makeSupervisedRun(minutes: 25, outcome: .perfect)
    let (g1, dup1) = EconomyEngine.settleFocusRun(perfect25, state: &state, config: config)
    precondition(!dup1 && g1?.coinsAwarded == 75 && g1?.expAwarded == 25 && state.coins == 175 && state.totalExp == 25)
    let (g2, dup2) = EconomyEngine.settleFocusRun(perfect25, state: &state, config: config)
    precondition(dup2 && g2?.taskID == perfect25.id && state.coins == 175 && state.totalExp == 25) // zero double grant!
    print("PASS 专注奖励全对照表、完美判定、纯计时/权限缺失降级、墙钟防篡改、失败不扣资产与 UUID 幂等防重发")

    // 3. Growth Levels (Section 5 & 13)
    let levelCases: [(Int, Int, String)] = [
      (0, 1, "初次见面"),
      (59, 1, "初次见面"),
      (60, 2, "学习搭子"),
      (179, 2, "学习搭子"),
      (180, 3, "熟悉的朋友"),
      (359, 3, "熟悉的朋友"),
      (360, 4, "默契伙伴"),
      (600, 5, "专注同桌"),
      (900, 6, "知心好友"),
      (1500, 7, "自律伙伴"),
      (2400, 8, "星光同伴"),
      (4200, 9, "最佳搭档"),
      (7199, 9, "最佳搭档"),
      (7200, 10, "一路有你"),
      (9999, 10, "一路有你"),
    ]
    for (exp, expectedLvl, expectedTitle) in levelCases {
      let info = EconomyEngine.levelInfo(for: exp, config: config)
      precondition(info.level == expectedLvl && info.title == expectedTitle && info.totalExp == exp)
    }

    // Multi-level jump in a single task (0 -> 200 EXP => Lv.1 -> Lv.3, single grant)
    var jumpState = EconomyEngine.makeFreshState(config: config)
    let hugeRun = makeSupervisedRun(minutes: 200, outcome: .perfect)
    let (jumpGrant, _) = EconomyEngine.settleFocusRun(hugeRun, state: &jumpState, config: config)
    precondition(jumpGrant?.levelBefore == 1 && jumpGrant?.levelAfter == 3 && jumpGrant?.didLevelUp == true)
    precondition(jumpState.totalExp == 200 && jumpState.coins == 100 + 600)
    print("PASS 成长等级门槛（59/60/179/180/7200/超满级累计）与单次跨多级计算")

    // 4. Shop purchases: furniture & food (Section 6, 7, 13)
    var shopState = EconomyEngine.makeFreshState(config: config)
    // Initial 100 coins -> buy potted plant (100) -> 0 coins left
    let buyPlant = EconomyEngine.purchaseFurniture("deco_potted_plant", state: &shopState, config: config)
    precondition(buyPlant == .success(item: config.furnitureByID["deco_potted_plant"]!, remainingCoins: 0))
    precondition(shopState.coins == 0 && shopState.ownedFurnitureIDs.contains("deco_potted_plant"))
    // Duplicate purchase blocked
    precondition(EconomyEngine.purchaseFurniture("deco_potted_plant", state: &shopState, config: config) == .alreadyOwned)
    precondition(shopState.coins == 0)
    // Insufficient coins blocked (no negative balance)
    precondition(EconomyEngine.purchaseFurniture("prop_pencil", state: &shopState, config: config) == .insufficientCoins(required: 40, current: 0))
    precondition(EconomyEngine.purchaseFood("food_milk", state: &shopState, config: config) == .insufficientCoins(required: 10, current: 0))
    precondition(shopState.coins == 0)

    // Grant 100 coins via focus -> buy cake (50) & milk (10) twice
    let (focusGrant, _) = EconomyEngine.settleFocusRun(makeSupervisedRun(minutes: 50, outcome: .success, violations: 10), state: &shopState, config: config)
    precondition(focusGrant?.coinsAwarded == 100 && shopState.coins == 100)
    let buyCake = EconomyEngine.purchaseFood("food_strawberry_cake", state: &shopState, config: config)
    precondition(buyCake == .success(item: config.foodByID["food_strawberry_cake"]!, newCount: 1, remainingCoins: 50))
    let buyMilk1 = EconomyEngine.purchaseFood("food_milk", state: &shopState, config: config)
    precondition(buyMilk1 == .success(item: config.foodByID["food_milk"]!, newCount: 2, remainingCoins: 40))
    let buyMilk2 = EconomyEngine.purchaseFood("food_milk", state: &shopState, config: config)
    precondition(buyMilk2 == .success(item: config.foodByID["food_milk"]!, newCount: 3, remainingCoins: 30))
    print("PASS 商店购买（余额扣减、已拥有防重买、余额不足拦截、消耗品重复购买与零负数校验）")

    // 5. Intimacy & Feeding (Section 6 & 13)
    let feedMilk = EconomyEngine.feedFood("food_milk", state: &shopState, config: config)
    precondition(feedMilk == .success(item: config.foodByID["food_milk"]!, remainingCount: 2, intimacyGained: 2, newIntimacy: 2))
    let feedCake = EconomyEngine.feedFood("food_strawberry_cake", state: &shopState, config: config)
    precondition(feedCake == .success(item: config.foodByID["food_strawberry_cake"]!, remainingCount: 0, intimacyGained: 10, newIntimacy: 12))
    // Out-of-stock cake blocked
    precondition(EconomyEngine.feedFood("food_strawberry_cake", state: &shopState, config: config) == .outOfStock)
    precondition(shopState.foodInventory["food_strawberry_cake"] == 0 && shopState.intimacy == 12)

    let stageCases: [(Int, Int, String)] = [
      (0, 1, "初次认识"),
      (19, 1, "初次认识"),
      (20, 2, "开始熟悉"),
      (60, 3, "喜欢和你待在一起"),
      (120, 4, "亲密伙伴"),
      (240, 5, "最信任的朋友"),
      (480, 6, "永远的学习搭子"),
      (999, 6, "永远的学习搭子"),
    ]
    for (val, expectedStage, expectedTitle) in stageCases {
      let s = EconomyEngine.intimacyStage(for: val, config: config)
      precondition(s.stage == expectedStage && s.title == expectedTitle)
    }
    print("PASS 零食投喂事务（热牛奶+2、草莓蛋糕+10、零库存拦截、六阶段亲密度称号与无上限累计）")

    // 6. Cottage Comfort & Historical Max Comfort (Section 8 & 13)
    var comfortState = EconomyEngine.makeFreshState(config: config)
    var placed = config.initialAssets.placedFurnitureIDs // desk(20) + chair(10) + bed(30)
    precondition(EconomyEngine.syncComfort(placedItemIDs: placed, state: &comfortState, config: config) == 60)
    precondition(comfortState.historicalMaxComfort == 60)

    // Earn enough coins to buy lamp(220) + sofa(650)
    _ = EconomyEngine.settleFocusRun(makeSupervisedRun(minutes: 300, outcome: .perfect), state: &comfortState, config: config)
    precondition(EconomyEngine.purchaseFurniture("furniture_lamp", state: &comfortState, config: config) == .success(item: config.furnitureByID["furniture_lamp"]!, remainingCoins: 780))
    // Purchased but in warehouse -> still 60
    precondition(EconomyEngine.syncComfort(placedItemIDs: placed, state: &comfortState, config: config) == 60)

    // Place lamp -> 82
    placed.append("furniture_lamp")
    precondition(EconomyEngine.syncComfort(placedItemIDs: placed, state: &comfortState, config: config) == 82)
    precondition(comfortState.historicalMaxComfort == 82)

    // Buy & place sofa -> 147
    _ = EconomyEngine.purchaseFurniture("furniture_sofa", state: &comfortState, config: config)
    placed.append("furniture_sofa")
    precondition(EconomyEngine.syncComfort(placedItemIDs: placed, state: &comfortState, config: config) == 147)
    precondition(comfortState.historicalMaxComfort == 147)

    // Repeated stow/place & duplicate perspective IDs NEVER inflate comfort
    let duplicated = placed + ["furniture_lamp", "furniture_sofa", "furniture_desk"]
    precondition(EconomyEngine.syncComfort(placedItemIDs: duplicated, state: &comfortState, config: config) == 147)

    // Stow lamp -> 125; historicalMaxComfort remains 147
    placed.removeAll { $0 == "furniture_lamp" }
    precondition(EconomyEngine.syncComfort(placedItemIDs: placed, state: &comfortState, config: config) == 125)
    precondition(comfortState.historicalMaxComfort == 147)

    // Stow sofa -> 60; historicalMaxComfort remains 147
    placed.removeAll { $0 == "furniture_sofa" }
    precondition(EconomyEngine.syncComfort(placedItemIDs: placed, state: &comfortState, config: config) == 60)
    precondition(comfortState.historicalMaxComfort == 147)

    // Stow ALL -> 0; historicalMaxComfort remains 147
    precondition(EconomyEngine.syncComfort(placedItemIDs: [], state: &comfortState, config: config) == 0)
    precondition(comfortState.historicalMaxComfort == 147)

    // Unowned furniture passed into placed list MUST NOT count
    precondition(EconomyEngine.syncComfort(placedItemIDs: ["furniture_bookshelf", "prop_laptop"], state: &comfortState, config: config) == 0)

    // Own and place ALL 18 items -> 399
    comfortState.ownedFurnitureIDs = config.furnitureCatalog.map(\.id)
    let allComfort = EconomyEngine.syncComfort(placedItemIDs: config.furnitureCatalog.map(\.id), state: &comfortState, config: config)
    precondition(allComfort == 399 && comfortState.historicalMaxComfort == 399)
    print("PASS 小屋舒适度派生计算（初始60/未摆放不加/台灯82/沙发147/收起125→60→0/历史最高不降/防重复计算/全18件399）")

    // 7. V0.3 Legacy Migration Safety (Section 10)
    let oldTaskID = UUID()
    let legacy16 = config.furnitureCatalog.map(\.id).filter { $0 != "prop_pencil" && $0 != "prop_book" }
    var migrated = EconomyEngine.makeMigratedV03State(
      config: config,
      legacyOwnedFurnitureIDs: legacy16,
      placedItemIDs: legacy16,
      legacyFoodInventory: Dictionary(uniqueKeysWithValues: config.foodCatalog.map { ($0.id, 3) }),
      preV04HistoricalTaskIDs: [oldTaskID],
      backupKey: "kanshan.migration.backup.v03"
    )
    precondition(migrated.saveOrigin == .migratedFromV03Dev)
    precondition(migrated.ownedFurnitureIDs.count == 16)
    precondition(!migrated.ownedFurnitureIDs.contains("prop_pencil") && !migrated.ownedFurnitureIDs.contains("prop_book"))
    precondition(migrated.coins == 100 && migrated.totalExp == 0)
    // Historical V0.3 task must NOT be retroactively paid
    var oldRun = makeSupervisedRun(minutes: 60, outcome: .perfect)
    oldRun.id = oldTaskID
    let (retroGrant, retroDup) = EconomyEngine.settleFocusRun(oldRun, state: &migrated, config: config)
    precondition(retroDup && retroGrant == nil && migrated.coins == 100 && migrated.totalExp == 0)
    print("PASS V0.3 旧存档迁移保护（保留16件旧家具、历史任务不补发、区分迁移标记与正式新用户存档）")
  }
}
