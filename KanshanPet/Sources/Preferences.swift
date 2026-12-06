import AppKit
import ServiceManagement

final class Preferences {
    static let sizes = [100,150,200,250,300]
    let store = UserDefaults.standard
    init() { store.register(defaults:["size":150,"top":true,"autonomy":true,"sound":true,"theme":"red"]) }
    var size: Int { get { let n = store.integer(forKey:"size"); return Self.sizes.contains(n) ? n:150 } set { if Self.sizes.contains(newValue) { store.set(newValue,forKey:"size") } } }
    var top: Bool { get { store.bool(forKey:"top") } set { store.set(newValue,forKey:"top") } }
    var autonomy: Bool { get { store.bool(forKey:"autonomy") } set { store.set(newValue,forKey:"autonomy") } }
    var sound: Bool { get { store.bool(forKey:"sound") } set { store.set(newValue,forKey:"sound") } }
    var theme: String { get { AccountSaveStorage.defaults.string(forKey:"theme") ?? "red" } set { AccountSaveStorage.defaults.set(newValue,forKey:"theme") } }
    var point: CGPoint? {
        get { guard let a = store.array(forKey:"position") as? [Double], a.count == 2 else { return nil }; return CGPoint(x:a[0],y:a[1]) }
        set { if let p = newValue { store.set([p.x,p.y],forKey:"position") } else { store.removeObject(forKey:"position") } }
    }
    var login: Bool { [.enabled,.requiresApproval].contains(SMAppService.mainApp.status) }
    func login(_ value: Bool) throws {
        if value != login {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        }
    }
    func reset() throws { size = 150; top = true; sound = true; autonomy = true; theme = "red"; point = nil; try login(false) }
}
