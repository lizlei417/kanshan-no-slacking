import Foundation

@main struct ScenePurchaseTests {
    static func main() throws {
        let configURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Config/economy_v1.json")
        let config = try EconomyConfig.load(from: configURL)
        let expected = [
            "scene.mountain_study": 0, "scene.quiet_library": 240, "scene.corner_cafe": 300,
            "scene.rainy_study": 300, "scene.sakura_courtyard": 360, "scene.snow_cabin": 360
        ]
        precondition(config.sceneShop.priceRevision == "scene-prices-20261205")
        precondition(config.sceneShop.trust == "limited-local-wallet")
        precondition(Dictionary(uniqueKeysWithValues: config.sceneShop.items.map { ($0.id, $0.price) }) == expected)
        precondition(config.sceneShop.items.first { $0.id == "scene.quiet_library" }?.name == "静谧图书馆")
        precondition(config.focusRewardRates.normalCoinsPerMinute == 2)
        precondition(config.focusRewardRates.perfectCoinsPerMinute == 3)

        var state = EconomyEngine.makeFreshState(config: config)
        state.coins = 500
        let library = UUID().uuidString
        let first = EconomyEngine.freezeScenePurchase(
            purchaseID: library, sceneID: "scene.quiet_library", priceCoins: 240,
            priceRevision: config.sceneShop.priceRevision, state: &state)
        guard case .frozen(let afterFreeze) = first else { preconditionFailure("freeze") }
        precondition(afterFreeze == 260 && state.coins == 500)
        precondition(EconomyEngine.purchaseFood("food_milk", state: &state, config: config) == .success(
            item: config.foodByID["food_milk"]!, newCount: 2, remainingCoins: 250))
        precondition(state.coins == 490)
        let again = EconomyEngine.freezeScenePurchase(
            purchaseID: library, sceneID: "scene.quiet_library", priceCoins: 240,
            priceRevision: config.sceneShop.priceRevision, state: &state)
        guard case .alreadyFrozen(let still) = again else { preconditionFailure("replay freeze") }
        precondition(still == 250 && state.sceneHolds.filter { $0.phase == "frozen" }.count == 1)

        let broke = EconomyEngine.freezeScenePurchase(
            purchaseID: UUID().uuidString, sceneID: "scene.snow_cabin", priceCoins: 360,
            priceRevision: config.sceneShop.priceRevision, state: &state)
        guard case .insufficientCoins(let required, let current) = broke else { preconditionFailure("insufficient") }
        precondition(required == 360 && current == 250 && state.coins == 490)

        let committed = EconomyEngine.commitScenePurchase(purchaseID: library, state: &state)
        guard case .committed(let left) = committed else { preconditionFailure("commit") }
        precondition(left == 250 && state.coins == 250)
        let committedAgain = EconomyEngine.commitScenePurchase(purchaseID: library, state: &state)
        guard case .alreadyDebited = committedAgain else { preconditionFailure("double commit") }
        precondition(state.coins == 250)
        let noRefund = EconomyEngine.releaseScenePurchase(purchaseID: library, state: &state)
        guard case .alreadyDebited = noRefund else { preconditionFailure("no refund") }
        precondition(state.coins == 250)

        let rainy = UUID().uuidString
        state.coins = 250
        let frozenRain = EconomyEngine.freezeScenePurchase(
            purchaseID: rainy, sceneID: "scene.rainy_study", priceCoins: 300,
            priceRevision: config.sceneShop.priceRevision, state: &state)
        guard case .insufficientCoins = frozenRain else { preconditionFailure("300 > 250") }
        precondition(state.coins == 250)
        state.coins = 300
        guard case .frozen(let reserved) = EconomyEngine.freezeScenePurchase(
            purchaseID: rainy, sceneID: "scene.rainy_study", priceCoins: 300,
            priceRevision: config.sceneShop.priceRevision, state: &state) else { preconditionFailure("rain freeze") }
        precondition(reserved == 0 && state.coins == 300)
        let snapshot = state
        var recovered = snapshot
        guard case .committed(let spent) = EconomyEngine.commitScenePurchase(purchaseID: rainy, state: &recovered) else {
            preconditionFailure("recover commit")
        }
        precondition(spent == 0 && recovered.coins == 0)
        guard case .alreadyDebited = EconomyEngine.commitScenePurchase(purchaseID: rainy, state: &recovered) else {
            preconditionFailure("recover replay")
        }
        precondition(recovered.coins == 0)
        var canceled = snapshot
        guard case .released(let returned) = EconomyEngine.releaseScenePurchase(purchaseID: rainy, state: &canceled) else {
            preconditionFailure("cancel")
        }
        precondition(returned == 300 && canceled.coins == 300)

        let encoded = try JSONEncoder().encode(state)
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "walletID")
        object.removeValue(forKey: "sceneHolds")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try EconomyEngine.decodeSave(legacy)
        let sanitized = EconomyEngine.sanitize(decoded, config: config)
        precondition(sanitized.coins == state.coins)
        precondition(!sanitized.walletID.isEmpty)
        precondition(sanitized.sceneHolds.isEmpty)
        print("scene purchase wallet checks passed")
    }
}
