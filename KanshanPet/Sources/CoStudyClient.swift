import Foundation
import SwiftUI
import Security

private struct CoStudyCredentials: Codable {
    let url: String
    let key: String
    var access: String
    var refresh: String
    var device: String?
}

struct CoStudyFailure: LocalizedError {
    let code: String
    var errorDescription: String? {
        [
            "UNAUTHENTICATED": "登录失效或账号密码错误。",
            "OFFLINE": "好友当前离线或正在重连。",
            "ALREADY_IN_ROOM": "当前账号或对方已在自习室。",
            "ROOM_FULL": "自习室已满。",
            "INVITE_EXPIRED": "邀请已过期。",
            "INVITE_PENDING": "房间还有一条邀请等待回应。",
            "ALREADY_FRIENDS": "你们已经是好友。",
            "REQUEST_PENDING": "好友申请已发送。",
            "FEATURE_DISABLED": "正式购买暂未开放。",
            "SCENE_UNAVAILABLE": "还没有解锁这个场景。",
            "SCENE_FREE": "这个场景不需要购买。",
            "PRICE_REVISION_MISMATCH": "场景价格已更新，请重新确认。",
            "WALLET_MISMATCH": "这个共学账号已经绑定了另一份看山币钱包。",
            "PURCHASE_COMMITTED": "订单已经完成，不会重复扣款。",
            "PURCHASE_PENDING": "这笔购买还在原设备上处理，请先完成或取消。",
            "PURCHASE_UNKNOWN": "购买结果还在核对。看山币已暂时冻结，恢复网络后会自动处理，不会直接退款。",
            "INSUFFICIENT_COINS": "看山币不足，这次没有扣款。",
            "INTERACTION_COOLDOWN": "请稍后再互动。",
            "RATE_LIMITED": "操作较频繁，请稍后重试。",
            "STALE_FOCUS": "需要重新同步专注状态。",
            "DEVICE_NOT_CONTROLLER": "此房间由其他设备控制。"
        ][code] ?? code
    }
}

@MainActor
final class CoStudyClient: ObservableObject {
    typealias JSON = [String: Any]
    static let phrases: [(String, String)] = [
        ("phrase.cheer", "一起加油！"), ("phrase.no_slacking", "不许摸鱼哦！"),
        ("phrase.take_break", "休息一下吧！"), ("phrase.keep_going", "再坚持一下！"),
        ("phrase.well_done", "你好厉害！"), ("phrase.good_work", "今天也辛苦啦！")
    ]
    static let emotes: [(String, String)] = [("emote.cheer","加油"),("emote.spark","星星"),
        ("emote.wave","招呼"),("emote.rest","休息"),("emote.blush","害羞"),("emote.applause","鼓掌"),
        ("emote.heart","爱心"),("emote.sleepy","困困"),("emote.sad","委屈"),("emote.celebrate","庆祝"),
        ("emote.peek","盯盯"),("emote.remind","提醒"),("emote.well_done","真棒"),("emote.flower","送花")]
    nonisolated static let freeScene = "scene.mountain_study"
    nonisolated static let aiBuddyUserID = "ai-buddy-kanshan"
    nonisolated static let aiBuddyRoomID = "ai-buddy-local"
    static var assetVersion: String {
        CoStudyArt.shared.manifest["asset_pack_version"] as? String ?? "1.0.0"
    }

    @Published private(set) var me: JSON?
    @Published private(set) var friends: [JSON] = []
    @Published private(set) var requests: [JSON] = []
    @Published private(set) var invites: [JSON] = []
    @Published private(set) var hits: [JSON] = []
    @Published private(set) var room: JSON?
    @Published private(set) var scenes: [JSON] = []
    @Published private(set) var ownedScenes: Set<String> = []
    @Published private(set) var interaction: JSON?
    @Published private(set) var reconnecting = false
    @Published var aiBuddyPersona: AIBuddyPersona = {
        let raw = AccountSaveStorage.defaults.string(forKey: "co-study.v07.ai-buddy-persona") ?? ""
        return AIBuddyPersona(rawValue: raw) ?? .gentle
    }()
    @Published private(set) var aiBuddyThinking = false
    @Published var message = ""
    @Published var busy = false
    var openFocus: (() -> Void)?
    var theme: ThemeManager?
    private var outgoingID: String?
    var onRoom: ((JSON?) -> Void)?
    var onRaiseRoom: (() -> Void)?
    var onInvite: ((JSON?) -> Void)?
    var focusSnapshot: (() -> CoStudyFocus)?
    var activeTaskNameProvider: (() -> String?)?
    private var aiBuddyTask: Task<Void, Never>?
    private var aiBuddyLastUserPhase = "ready"
    private var aiBuddyLastMilestoneBucket = 0
    private var aiBuddyLastProactiveAt = Date.distantPast
    private var aiBuddySeq = 0
    private var aiBuddyStudyStartedAt: Date?
    var isAIBuddyRoom: Bool { roomID == Self.aiBuddyRoomID }

    /// Always includes the built-in AI study buddy at the top of the friend list for every account.
    var allFriends: [JSON] {
        guard me != nil else { return friends }
        return [aiBuddyFriendJSON] + friends
    }

    var aiBuddyFriendJSON: JSON {
        [
            "user_id": Self.aiBuddyUserID,
            "nickname": aiBuddyPersona.nickname,
            "presence": "online",
            "phase": isAIBuddyRoom ? "focusing" : "ready",
            "in_room": isAIBuddyRoom,
            "is_ai_buddy": true,
        ]
    }
    var openAccountSave: ((UUID) async throws -> Void)?
    var closeAccountSave: (() async throws -> Void)?
    var beforeSceneCommit: (() async throws -> Void)?
    var accountSaveCanWrite: (() -> Bool)?
    var onAccountSaveSessionLost: (() -> Void)?
    private var purchasingScene = false
    private var credentials: CoStudyCredentials?
    private var usesZhihuVault = false
    private let session = URLSession(configuration: .ephemeral)
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var refreshTask: Task<JSON, Error>?
    private var cursor: String?
    private var eventIDs: [String] = []
    private var eventSet: Set<String> = []
    private var syncActive = false
    private var needsSync = false
    private var roomID: String? { room?["room_id"] as? String }
    private var acknowledgedRoom: String?
    private var suppressedInvite: String?
    private let leaveKey = "co-study.v07.pending-leave"
    private var leavePending: (room: String, generation: Int, key: String)?
    private var nextHeartbeat = Date.distantPast
    private var nextPoll = Date.distantPast
    private var nextSocket = Date.distantPast
    private var nextPing = Date.distantPast
    private var nextFocus = Date.distantPast
    private var lastFocus: CoStudyFocus?
    private var seq = Int(Date().timeIntervalSince1970 * 1000)
    private var wsRef = 0
    private var joinedSocket = false
    private var socketFailures = 0
    private var roomAction = false
    private var lastInvite: String?
    private var serviceName: String { (Bundle.main.bundleIdentifier ?? "local.kanshan.pet.v07") + ".co-study" }

    var hasSeat: Bool { roomID != nil && room?["controlled_elsewhere"] as? Bool != true }
    var myID: String { me?["user_id"] as? String ?? "" }
    var invite: JSON? {
        invites.first {
            ($0["recipient_id"] as? String)==myID && $0["status"] as? String=="pending"
            && ($0["id"] as? String) != suppressedInvite
            && ($0["expires_at"] as? String).flatMap(Self.date)?.timeIntervalSinceNow ?? -1 > 0
        }
    }
    var myMember: JSON? { members.first { $0["user_id"] as? String == myID } }
    var mySeatIndex: Int? {
        guard let seats = room?["seats"] as? [JSON] else { return nil }
        return seats.first { ($0["member"] as? JSON)?["user_id"] as? String == myID }?["seat_index"] as? Int
    }
    var members: [JSON] { (room?["seats"] as? [JSON] ?? []).compactMap { $0["member"] as? JSON } }
    var peerID: String? { members.first { $0["user_id"] as? String != myID }?["user_id"] as? String }
    var hasOutgoingInvite: Bool {
        invites.contains {
            $0["creator_id"] as? String == myID
            && $0["status"] as? String == "pending"
            && ($0["expires_at"] as? String).flatMap(Self.date)?.timeIntervalSinceNow ?? -1 > 0
        }
    }

    func focusElapsedMinutes(for friend: JSON, at now: Date = Date()) -> Int? {
        if let rawSeconds = friend["elapsed_seconds"] as? Int, rawSeconds >= 0 {
            return rawSeconds / 60
        }
        guard let uid = friend["user_id"] as? String,
              let member = members.first(where: { $0["user_id"] as? String == uid }),
              let focus = member["focus"] as? JSON else { return nil }
        let phase = focus["phase"] as? String ?? "ready"
        guard ["focusing", "distracted", "warning", "break"].contains(phase) else { return nil }
        let base = focus["elapsed_seconds"] as? Int ?? 0
        let frozen = member["connection"] as? String == "reconnecting" || reconnecting
        let stamp = (focus["sampled_at"] as? String).flatMap(Self.date) ?? now
        let delta = (!frozen && (focus["advancing"] as? Bool) == true)
            ? Int(max(0, min(35, now.timeIntervalSince(stamp))))
            : 0
        return max(0, (base + delta) / 60)
    }

    static func date(_ value: String) -> Date? {
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from:value) ?? ISO8601DateFormatter().date(from:value)
    }

    private func vault(_ wipe: Bool = false) {
        let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:serviceName, kSecAttrAccount as String:usesZhihuVault ? "zhihu-v1" : "staging"]
        if wipe {
            SecItemDelete(query as CFDictionary)
        } else if let credentials, let data = try? JSONEncoder().encode(credentials) {
            let attrs = [kSecValueData as String:data]
            let status = SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
            if status == errSecItemNotFound {
                SecItemAdd(query.merging(attrs) { _, value in value } as CFDictionary,nil)
            }
        } else {
            var result: CFTypeRef?
            let read = query.merging([kSecReturnData as String:true]) { _, value in value }
            if SecItemCopyMatching(read as CFDictionary,&result)==errSecSuccess, let data=result as? Data {
                credentials=try? JSONDecoder().decode(CoStudyCredentials.self,from:data)
            }
        }
    }

    private static let staging: (url: String, key: String)? = {
        guard let file = Bundle.main.url(forResource: "staging", withExtension: "json", subdirectory: "CoStudy"),
              let data = try? Data(contentsOf: file),
              let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
              let url = config["url"], let key = config["publicKey"], isPublicKey(key) else { return nil }
        return (url.trimmingCharacters(in: CharacterSet(charactersIn: "/")), key)
    }()

    func restore() {
        guard credentials == nil else { return }
        vault()
        guard let credentials else { return }
        guard credentials.url == Self.staging?.url, credentials.key == Self.staging?.key else { clear(); return }
        run { try await self.activate() }
    }

    static var zhihuService: DesktopLoginService? {
        guard let staging, let url = URL(string: staging.url) else { return nil }
        return DesktopLoginService(base: url.appendingPathComponent("functions/v1/zhihu-oauth"), isCoStudy: true)
    }

    func restoreZhihu() async throws -> String? {
        usesZhihuVault = true
        if credentials == nil { vault() }
        guard let credentials else { usesZhihuVault = false; return nil }
        guard credentials.url == Self.staging?.url, credentials.key == Self.staging?.key else {
            clear()
            return nil
        }
        try await activate()
        try await prepareAccountSave()
        return me?["nickname"] as? String ?? "知乎用户"
    }

    func acceptZhihu(_ session: DesktopLoginService.CoStudySession) async throws -> String {
        guard let staging = Self.staging else { throw DesktopLoginError.configuration }
        usesZhihuVault = true
        credentials = CoStudyCredentials(url: staging.url, key: staging.key, access: session.accessToken,
                                         refresh: session.refreshToken, device: nil)
        do {
            try await activate()
            vault()
        } catch {
            clear()
            throw error
        }
        try await prepareAccountSave()
        return me?["nickname"] as? String ?? "知乎用户"
    }

    private func prepareAccountSave() async throws {
        guard let account = UUID(uuidString: myID) else { throw AccountSaveError(code: "UNAUTHENTICATED") }
        try await openAccountSave?(account)
        await recoverScenePurchases()
    }

    func retryAccountSave() async throws -> String? {
        guard usesZhihuVault, credentials != nil, me != nil else { return nil }
        try await prepareAccountSave()
        return me?["nickname"] as? String ?? "知乎用户"
    }

    func signOut() async throws {
        guard !purchasingScene else { throw CoStudyFailure(code: "请等场景订单处理完成后再退出。") }
        if usesZhihuVault { try await closeAccountSave?() }
        do {
            if credentials != nil { _ = try await call("POST", "auth/logout", [:]) }
        } catch {
            if usesZhihuVault, let account = UUID(uuidString: myID) { try? await openAccountSave?(account) }
            throw error
        }
        clear()
    }

    func candidateLogin(_ login: String, password: String) {
        guard let staging = Self.staging else {
            message = "候选测试服务暂不可用。"
            return
        }
        self.login(url: staging.url, key: staging.key, login: login, password: password)
    }

    private static func isPublicKey(_ key: String) -> Bool {
        if key.hasPrefix("sb_publishable_") { return true }
        let parts = key.split(separator: ".")
        guard parts.count == 3 else { return false }
        var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded),
              let claims = (try? JSONSerialization.jsonObject(with: data)) as? JSON else { return false }
        return claims["role"] as? String == "anon"
    }

    private func login(url: String, key: String, login: String, password: String) {
        run {
            let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let u=URLComponents(string:raw),
                  let host=u.host, u.user==nil, u.password==nil, u.query==nil, u.fragment==nil,
                  u.path.isEmpty || u.path=="/",
                  u.scheme=="https", host.hasSuffix(".supabase.co"), u.port==nil,
                  Self.isPublicKey(key)
            else { throw CoStudyFailure(code:"候选测试服务暂不可用。") }
            self.credentials=CoStudyCredentials(url:raw.trimmingCharacters(in:CharacterSet(charactersIn:"/")),
                key:key.trimmingCharacters(in:.whitespacesAndNewlines),access:"",refresh:"",device:nil)
            do {
                let payload=try await self.call("POST","auth/login",["login":login,"password":password], authenticate:false)
                try self.applyCredentials(payload)
                try await self.activate()
            } catch {
                self.clear()
                throw error
            }
        }
    }

    private func applyCredentials(_ data: JSON) throws {
        guard let access=data["access_token"] as? String, let refresh=data["refresh_token"] as? String else {
            throw CoStudyFailure(code:"认证响应缺少会话信息。")
        }
        credentials?.access=access
        credentials?.refresh=refresh
        vault()
    }

    private func activate() async throws {
        me=try await call("GET","me")
        if credentials?.device == nil {
            let d=try await call("POST","devices",[:])
            credentials?.device=d["device_session_id"] as? String
            vault()
        }
        if let saved=UserDefaults.standard.dictionary(forKey:leaveKey),
           saved["user"] as? String == myID, let id=saved["room"] as? String,
           let gen=saved["generation"] as? Int, let key=saved["key"] as? String {
            leavePending=(id,gen,key)
            try? await flushLeave()
        }
        try await bootstrap()
        if hasSeat { try await resume() }
        try await loadScenes()
        reconnecting=false
        nextSocket = .distantPast
        nextHeartbeat=Date().addingTimeInterval(1)
        loop?.cancel()
        loop=Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds:1_000_000_000)
            }
        }
    }

    private func clear() {
        stopAIBuddyState()
        loop?.cancel(); loop=nil
        stopSocket()
        vault(true)
        credentials=nil
        usesZhihuVault = false
        me=nil; friends=[]; requests=[]; invites=[]; hits=[]; scenes=[]
        ownedScenes=[]; cursor=nil; lastFocus=nil; eventIDs=[]; eventSet=[]
        outgoingID=nil
        applyRoom(nil); notifyInvite()
    }

    func logout() {
        run {
            try await self.signOut()
        }
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy=true; message=""
        Task {
            defer { busy=false }
            do { try await body() }
            catch { message=error.localizedDescription }
        }
    }

    private func call(_ method: String, _ path: String, _ body: JSON? = nil,
                      authenticate: Bool = true, key: String = UUID().uuidString) async throws -> JSON {
        do { return try await transmit(method,path,body,authenticate:authenticate,key:key) }
        catch let error as CoStudyFailure where authenticate && error.code=="UNAUTHENTICATED" {
            try await refresh()
            return try await transmit(method,path,body,authenticate:true,key:key)
        }
    }

    private func transmit(_ method: String, _ path: String, _ body: JSON?, authenticate: Bool, key: String) async throws -> JSON {
        guard let credentials, let url=URL(string:credentials.url+"/functions/v1/co-study/v1/"+path)
        else { throw CoStudyFailure(code:"UNAUTHENTICATED") }
        var request=URLRequest(url:url,timeoutInterval:12)
        request.httpMethod=method
        request.setValue(credentials.key,forHTTPHeaderField:"apikey")
        if authenticate { request.setValue("Bearer "+credentials.access,forHTTPHeaderField:"Authorization") }
        if method != "GET" {
            request.setValue(key,forHTTPHeaderField:"Idempotency-Key")
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody=try JSONSerialization.data(withJSONObject:body ?? [:],options:.sortedKeys)
        }
        let (data,response)=try await session.data(for:request)
        guard let envelope=(try? JSONSerialization.jsonObject(with:data)) as? JSON,
              let http=response as? HTTPURLResponse else { throw CoStudyFailure(code:"共学服务返回了无效响应。") }
        if !(200...299).contains(http.statusCode) {
            throw CoStudyFailure(code:(envelope["error"] as? JSON)?["code"] as? String ?? "服务请求失败（\(http.statusCode)）")
        }
        return envelope["data"] as? JSON ?? [:]
    }

    func accountSave(_ operation: String, device: UUID, expected: Int? = nil,
                     writeID: UUID? = nil, snapshot: AccountSaveSnapshot? = nil) async throws -> AccountCloudSave.Reply {
        struct Request: Encodable {
            let operation: String
            let device: UUID
            let expected: Int?
            let write_id: UUID?
            let payload: AccountSaveSnapshot?
        }
        struct Failure: Decodable { let error: String }
        let account = myID
        let body = try JSONEncoder().encode(Request(operation: operation, device: device, expected: expected,
                                                     write_id: writeID, payload: snapshot))
        func send() async throws -> AccountCloudSave.Reply {
            try Task.checkCancellation()
            guard usesZhihuVault, !account.isEmpty, account == myID, let credentials,
                  let url = URL(string: credentials.url + "/rest/v1/rpc/co_study_account_save") else {
                throw AccountSaveError(code: "UNAUTHENTICATED")
            }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue(credentials.key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer " + credentials.access, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard account == myID else { throw CancellationError() }
            guard let http = response as? HTTPURLResponse else { throw AccountSaveError(code: "UNAVAILABLE") }
            if http.statusCode == 401 { throw AccountSaveError(code: "UNAUTHENTICATED") }
            if let failure = try? JSONDecoder().decode(Failure.self, from: data) {
                throw AccountSaveError(code: failure.error)
            }
            guard http.statusCode == 200 else { throw AccountSaveError(code: "UNAVAILABLE") }
            return try JSONDecoder().decode(AccountCloudSave.Reply.self, from: data)
        }
        do { return try await send() }
        catch let error as AccountSaveError where error.code == "UNAUTHENTICATED" {
            try await refresh()
            return try await send()
        }
    }

    private func refresh() async throws {
        if let refreshTask { _=try await refreshTask.value; return }
        guard let token=credentials?.refresh,!token.isEmpty else { throw CoStudyFailure(code:"UNAUTHENTICATED") }
        let task=Task { try await self.transmit("POST","auth/refresh",["refresh_token":token],authenticate:false,key:"") }
        refreshTask=task
        defer { refreshTask=nil }
        do {
            try applyCredentials(try await task.value)
            stopSocket()
            nextSocket = .distantPast
        } catch let error as CoStudyFailure where error.code=="UNAUTHENTICATED" {
            let lostAccount = usesZhihuVault
            clear()
            if lostAccount { onAccountSaveSessionLost?() }
            throw error
        }
    }

    func raiseRoom() { onRaiseRoom?() }
    func canInvite(_ friend: JSON) -> Bool {
        if friend["user_id"] as? String == Self.aiBuddyUserID {
            return room == nil
        }
        return friend["presence"] as? String == "online" && friend["in_room"] as? Bool != true
            && (room == nil || (hasSeat && !isAIBuddyRoom && room?["host_user_id"] as? String == myID && peerID == nil))
            && !invites.contains { $0["creator_id"] as? String == myID && $0["status"] as? String == "pending" }
    }

    func refreshLists() { run { try await self.bootstrap(); try await self.loadScenes() } }

    func search(text: String, byCode: Bool) {
        run {
            self.hits=[]
            let field = byCode ? "friend_code" : "nickname"
            let own = (self.me?[field] as? String)?.caseInsensitiveCompare(text) == .orderedSame
                || byCode && self.myID.caseInsensitiveCompare(text) == .orderedSame
            var q=URLComponents()
            q.queryItems=[URLQueryItem(name:"q",value:text),URLQueryItem(name:"by",value:byCode ? "code":"nickname")]
            let data=try await self.call("GET","users/search"+(q.string ?? ""))
            self.hits=(own ? [self.me ?? [:]] : []) + (data["items"] as? [JSON] ?? [])
        }
    }
    func request(_ id: String) { run { _=try await self.call("POST","friend-requests",["target_user_id":id]); try await self.bootstrap() } }
    func decideRequest(_ id: String, accept: Bool) {
        run {
            _=try await self.call("POST","friend-requests/\(id)/decision",["decision":accept ? "accept":"reject"])
            try await self.bootstrap()
        }
    }
    func delete(_ id: String) { run { _=try await self.call("DELETE","friends/\(id)"); try await self.bootstrap() } }

    func create(scene: String = freeScene, thenInvite friend: String? = nil) {
        run {
            guard let device=self.credentials?.device else { throw CoStudyFailure(code:"UNAUTHENTICATED") }
            let formed=try await self.call("POST","rooms",["device_session_id":device,"scene_id":scene,"asset_version":Self.assetVersion])
            self.applyRoom(formed)
            if let friend, let id=self.roomID {
                _=try await self.call("POST","rooms/\(id)/invites",["recipient_id":friend])
                try await self.bootstrap(applyCursor:false)
                self.message="邀请已发送，等待好友回应。"
            }
        }
    }
    func sendInvite(_ friend: String, scene: String = freeScene) {
        if friend == Self.aiBuddyUserID {
            enterAIBuddyRoom(scene: scene)
            return
        }
        if roomID == nil { create(scene:scene,thenInvite:friend); return }
        run {
            guard self.hasSeat,let roomID=self.roomID else { throw CoStudyFailure(code:"DEVICE_NOT_CONTROLLER") }
            _=try await self.call("POST","rooms/\(roomID)/invites",["recipient_id":friend])
            try await self.bootstrap(applyCursor:false)
            self.message="邀请已发送，等待好友回应。"
        }
    }
    func decideInvite(_ id: String, accept: Bool) {
        run {
            var body: JSON=["decision":accept ? "accept":"reject"]
            if let device=self.credentials?.device { body["device_session_id"]=device }
            body["asset_version"]=Self.assetVersion
            let data=try await self.call("POST","room-invites/\(id)/decision",body)
            self.invites.removeAll { $0["id"] as? String==id }
            self.notifyInvite()
            if accept {
                self.stopAIBuddyState()
                self.applyRoom(data)
            }
        }
    }
    func changeScene(_ id: String) {
        if isAIBuddyRoom {
            guard var current = room else { return }
            let nextVer = (current["room_version"] as? Int ?? 1) + 1
            current["scene_id"] = id
            current["room_version"] = nextVer
            self.room = current
            return
        }
        run {
            guard let roomID=self.roomID, let version=self.room?["room_version"] as? Int,
                  var body=self.controller() else { return }
            body["scene_id"]=id; body["expected_version"]=version; body["asset_version"]=Self.assetVersion
            self.applyRoom(try await self.call("POST","rooms/\(roomID)/scene",body))
        }
    }
    func leave() {
        if isAIBuddyRoom {
            stopAIBuddyState()
            applyRoom(nil)
            return
        }
        guard let roomID, let gen=myMember?["generation"] as? Int else { return }
        let key=UUID().uuidString
        leavePending=(roomID,gen,key)
        UserDefaults.standard.set(["user":myID,"room":roomID,"generation":gen,"key":key],forKey:leaveKey)
        applyRoom(nil)
        Task { try? await flushLeave() }
    }
    private func flushLeave() async throws {
        guard !roomAction, let pending=leavePending, let device=credentials?.device else { return }
        roomAction=true; defer { roomAction=false }
        _=try await call("POST","rooms/\(pending.room)/leave",["device_session_id":device,"generation":pending.generation],key:pending.key)
        leavePending=nil
        UserDefaults.standard.removeObject(forKey:leaveKey)
    }
    func sendInteraction(_ kind: String, _ content: String) {
        if isAIBuddyRoom {
            let sender = myID.isEmpty ? "local-self" : myID
            emitLocalInteraction(sender: sender, target: Self.aiBuddyUserID, kind: kind, contentID: content)
            let trigger: AIBuddyTrigger
            let readable: String
            if kind == "poke" || content.hasPrefix("poke.") {
                trigger = .poke
                readable = content == "poke.nudge" ? "轻轻戳了你一下并提醒别开小差" : "轻轻戳了你一下打招呼"
            } else if kind == "emote" || content.hasPrefix("emote.") {
                trigger = .emote
                readable = "发来表情：" + (Self.emotes.first { $0.0 == content }?.1 ?? content)
            } else {
                trigger = .phrase
                readable = Self.phrases.first { $0.0 == content }?.1 ?? content
            }
            triggerAIBuddyReply(trigger, userText: readable)
            return
        }
        run {
            guard let roomID=self.roomID, let target=self.peerID, var data=self.controller() else { return }
            data["kind"]=kind; data["content_id"]=content; data["target_user_id"]=target
            _=try await self.call("POST","rooms/\(roomID)/interactions",data)
            try await self.synchronize()
        }
    }

    // MARK: - Built-in AI Study Buddy (Local Virtual Duo Room + Cloudflare Workers AI)

    func setAIBuddyPersona(_ persona: AIBuddyPersona) {
        aiBuddyPersona = persona
        AccountSaveStorage.defaults.set(persona.rawValue, forKey: "co-study.v07.ai-buddy-persona")
        if isAIBuddyRoom, var current = room, var seats = current["seats"] as? [JSON] {
            for i in seats.indices {
                if var member = seats[i]["member"] as? JSON, member["user_id"] as? String == Self.aiBuddyUserID {
                    member["nickname"] = persona.nickname
                    seats[i]["member"] = member
                }
            }
            current["seats"] = seats
            room = current
            triggerAIBuddyReply(.personaSwitch)
        }
    }

    func enterAIBuddyRoom(scene: String = freeScene) {
        guard me != nil else { return }
        stopAIBuddyState()
        let snap = focusSnapshot?() ?? CoStudyFocus(
            epoch: UUID().uuidString, phase: "ready", seconds: 0,
            advancing: false, quality: nil, animation: nil
        )
        aiBuddyLastUserPhase = snap.phase
        aiBuddyLastMilestoneBucket = Int(snap.seconds / 900)
        aiBuddyLastProactiveAt = Date()
        aiBuddyStudyStartedAt = (snap.phase == "focusing" || snap.phase == "warning") ? Date() : nil

        let myNickname = (me?["nickname"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "我"
        let myMemberJSON: JSON = [
            "user_id": myID,
            "nickname": myNickname,
            "avatar_url": me?["avatar_url"] ?? NSNull(),
            "generation": 1,
            "focus": makeFocusPayload(from: snap, seq: 1),
        ]
        let buddyStudying = ["focusing", "warning", "distracted"].contains(snap.phase)
        let buddyMemberJSON: JSON = [
            "user_id": Self.aiBuddyUserID,
            "nickname": aiBuddyPersona.nickname,
            "is_ai_buddy": true,
            "generation": 1,
            "focus": makeBuddyFocusPayload(studying: buddyStudying, seconds: 0, seq: 1),
        ]
        let aiRoom: JSON = [
            "room_id": Self.aiBuddyRoomID,
            "host_user_id": myID,
            "scene_id": scene,
            "room_version": 1,
            "is_ai_buddy_room": true,
            "seats": [
                ["seat_index": 0, "member": myMemberJSON],
                ["seat_index": 1, "member": buddyMemberJSON],
            ],
        ]
        applyRoom(aiRoom)
        triggerAIBuddyReply(.greet)
    }

    func sendAIBuddyNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAIBuddyRoom, !trimmed.isEmpty else { return }
        let clipped = String(trimmed.prefix(80))
        let sender = myID.isEmpty ? "local-self" : myID
        emitLocalInteraction(sender: sender, target: Self.aiBuddyUserID, kind: "phrase", contentID: clipped)
        triggerAIBuddyReply(.chat, userText: clipped)
    }

    private func stopAIBuddyState() {
        aiBuddyTask?.cancel()
        aiBuddyTask = nil
        aiBuddyThinking = false
        aiBuddyStudyStartedAt = nil
    }

    private func makeFocusPayload(from focus: CoStudyFocus, seq: Int) -> JSON {
        var payload: JSON = [
            "generation": 1,
            "seq": seq,
            "phase": focus.phase,
            "focus_epoch": focus.epoch,
            "elapsed_seconds": focus.seconds,
            "advancing": focus.advancing,
            "updated_at": ISO8601DateFormatter().string(from: Date()),
        ]
        if let animation = focus.animation { payload["animation_id"] = animation }
        if let quality = focus.quality { payload["quality"] = quality }
        if let activity = focus.activity { payload["activity"] = activity }
        return payload
    }

    private func makeBuddyFocusPayload(studying: Bool, seconds: Int, seq: Int) -> JSON {
        let animations = ["anim.study.reading", "anim.study.writing", "anim.study.typing"]
        let anim = studying ? animations[(seconds / 45) % animations.count] : "anim.ready.idle"
        return [
            "generation": 1,
            "seq": seq,
            "phase": studying ? "focusing" : "ready",
            "focus_epoch": "ai-buddy-epoch",
            "elapsed_seconds": seconds,
            "advancing": studying,
            "animation_id": anim,
            "updated_at": ISO8601DateFormatter().string(from: Date()),
        ]
    }

    private func emitLocalInteraction(
        sender: String,
        target: String?,
        kind: String,
        contentID: String,
        companionEmote: String? = nil
    ) {
        var data: JSON = [
            "sender_user_id": sender,
            "kind": kind,
            "content_id": contentID,
        ]
        if let target { data["target_user_id"] = target }
        if let companionEmote { data["companion_emote"] = companionEmote }
        interaction = [
            "event_id": UUID().uuidString,
            "room_id": Self.aiBuddyRoomID,
            "type": "interaction.sent",
            "data": data,
        ]
    }

    private func triggerAIBuddyReply(_ trigger: AIBuddyTrigger, userText: String = "") {
        guard isAIBuddyRoom else { return }
        aiBuddyTask?.cancel()
        aiBuddyThinking = true
        let persona = aiBuddyPersona
        let snap = focusSnapshot?()
        let phase = snap?.phase ?? "ready"
        let minutes = max(0, (snap?.seconds ?? 0) / 60)
        let taskName = activeTaskNameProvider?() ?? ""
        aiBuddyTask = Task { @MainActor [weak self] in
            let result = await CoStudyAIBuddyService.fetchReply(
                persona: persona,
                trigger: trigger,
                userText: userText,
                focusPhase: phase,
                focusMinutes: minutes,
                taskName: taskName
            )
            guard let self, !Task.isCancelled, self.isAIBuddyRoom else { return }
            self.aiBuddyThinking = false
            self.emitLocalInteraction(
                sender: Self.aiBuddyUserID,
                target: self.myID,
                kind: "phrase",
                contentID: result.reply,
                companionEmote: result.emote
            )
        }
    }

    private func syncAIBuddyRoomTick() {
        guard isAIBuddyRoom, var current = room, var seats = current["seats"] as? [JSON] else { return }
        let snap = focusSnapshot?() ?? CoStudyFocus(
            epoch: UUID().uuidString, phase: "ready", seconds: 0,
            advancing: false, quality: nil, animation: nil
        )
        aiBuddySeq += 1
        let studying = ["focusing", "warning", "distracted"].contains(snap.phase)
        if studying {
            if aiBuddyStudyStartedAt == nil { aiBuddyStudyStartedAt = Date() }
        } else {
            aiBuddyStudyStartedAt = nil
        }
        let buddySeconds = aiBuddyStudyStartedAt.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0

        for i in seats.indices {
            guard var member = seats[i]["member"] as? JSON else { continue }
            if member["user_id"] as? String == myID {
                member["focus"] = makeFocusPayload(from: snap, seq: aiBuddySeq)
                seats[i]["member"] = member
            } else if member["user_id"] as? String == Self.aiBuddyUserID {
                member["nickname"] = aiBuddyPersona.nickname
                member["focus"] = makeBuddyFocusPayload(studying: studying, seconds: buddySeconds, seq: aiBuddySeq)
                seats[i]["member"] = member
            }
        }
        current["seats"] = seats
        room = current

        // Proactive AI companion reactions on meaningful focus state transitions
        let prev = aiBuddyLastUserPhase
        let nowPhase = snap.phase
        let now = Date()
        if nowPhase != prev {
            aiBuddyLastUserPhase = nowPhase
            if nowPhase == "focusing" && (prev == "ready" || prev == "completed" || prev == "failed") {
                aiBuddyLastMilestoneBucket = Int(snap.seconds / 900)
                aiBuddyLastProactiveAt = now
                triggerAIBuddyReply(.focusStart)
            } else if (nowPhase == "warning" || nowPhase == "distracted") && now.timeIntervalSince(aiBuddyLastProactiveAt) >= 25 {
                aiBuddyLastProactiveAt = now
                triggerAIBuddyReply(.distracted)
            } else if nowPhase == "focusing" && (prev == "warning" || prev == "distracted") && now.timeIntervalSince(aiBuddyLastProactiveAt) >= 12 {
                aiBuddyLastProactiveAt = now
                triggerAIBuddyReply(.refocus)
            } else if nowPhase == "completed" {
                aiBuddyLastProactiveAt = now
                triggerAIBuddyReply(.completed)
            }
        } else if nowPhase == "focusing" {
            let bucket = Int(snap.seconds / 900)
            if bucket > aiBuddyLastMilestoneBucket && bucket > 0 && now.timeIntervalSince(aiBuddyLastProactiveAt) >= 60 {
                aiBuddyLastMilestoneBucket = bucket
                aiBuddyLastProactiveAt = now
                triggerAIBuddyReply(.milestone)
            }
        }
    }
    private func controller() -> JSON? {
        guard let device=credentials?.device, let member=myMember,
              let gen=member["generation"] as? Int else { return nil }
        return ["device_session_id":device,"generation":gen]
    }

    private func loadScenes() async throws {
        let data=try await call("GET","scenes")
        scenes=data["items"] as? [JSON] ?? []
        ownedScenes=Set(data["owned_scene_ids"] as? [String] ?? [])
    }

    func sceneQuote(_ id: String) -> (price: Int, revision: String, enabled: Bool)? {
        guard let item = scenes.first(where: { $0["scene_id"] as? String == id }) else { return nil }
        guard let price = Self.intValue(item["candidate_price"]),
              let revision = item["price_revision"] as? String else { return nil }
        return (price, revision, item["purchase_enabled"] as? Bool == true || (item["purchase_enabled"] as? NSNumber)?.boolValue == true)
    }

    func purchaseScene(_ id: String, activateInRoom: Bool = false) {
        run {
            guard try await self.performPurchase(id) else { return }
            try await self.loadScenes()
            guard activateInRoom, let roomID = self.roomID, let version = self.room?["room_version"] as? Int,
                  var body = self.controller(), self.room?["host_user_id"] as? String == self.myID else { return }
            body["scene_id"] = id
            body["expected_version"] = version
            body["asset_version"] = Self.assetVersion
            self.applyRoom(try await self.call("POST", "rooms/\(roomID)/scene", body))
        }
    }

    /// Returns true when the scene is now usable by this account. Does not debit unless a local freeze exists.
    private func performPurchase(_ sceneID: String) async throws -> Bool {
        guard sceneID != Self.freeScene else { return true }
        guard !purchasingScene else { throw CoStudyFailure(code: "请等当前场景订单处理完成。") }
        purchasingScene = true
        defer { purchasingScene = false }
        if usesZhihuVault, accountSaveCanWrite?() != true { throw AccountSaveError(code: "SAVE_LEASE_EXPIRED") }
        let buyer = myID
        guard let device = credentials?.device else { throw CoStudyFailure(code: "UNAUTHENTICATED") }
        try await loadScenes()
        guard let quote = sceneQuote(sceneID) else { throw CoStudyFailure(code: "SCENE_UNAVAILABLE") }
        if !quote.enabled { throw CoStudyFailure(code: "FEATURE_DISABLED") }
        if ownedScenes.contains(sceneID) {
            message = "这个场景已经解锁。"
            return true
        }
        let economy = EconomyStore.shared
        if economy.coins < quote.price {
            throw CoStudyFailure(code: "INSUFFICIENT_COINS")
        }
        let prepared = try await call("POST", "scene-purchases", [
            "scene_id": sceneID,
            "price_revision": quote.revision,
            "wallet_id": economy.walletID,
            "device_session_id": device
        ])
        guard buyer == myID, !usesZhihuVault || accountSaveCanWrite?() == true else { throw CancellationError() }
        guard let purchaseID = prepared["purchase_id"] as? String else { throw CoStudyFailure(code: "INVALID_INPUT") }
        let serverPrice = Self.intValue(prepared["price_coins"]) ?? quote.price
        if Self.boolValue(prepared["already_owned"]) || prepared["status"] as? String == "committed" {
            _ = economy.commitSceneHold(purchaseID)
            message = "这个场景已经解锁，不会重复扣款。"
            return true
        }
        guard prepared["status"] as? String == "pending", serverPrice == quote.price else {
            throw CoStudyFailure(code: "PRICE_REVISION_MISMATCH")
        }
        let frozen = economy.freezeSceneHold(
            purchaseID: purchaseID, sceneID: sceneID, priceCoins: serverPrice, priceRevision: quote.revision)
        switch frozen {
        case .insufficientCoins:
            _ = try? await call("POST", "scene-purchases/\(purchaseID)/cancel", [
                "wallet_id": economy.walletID, "device_session_id": device
            ])
            throw CoStudyFailure(code: "INSUFFICIENT_COINS")
        case .alreadyDebited:
            message = "这个场景已经解锁，不会重复扣款。"
            return true
        case .frozen, .alreadyFrozen:
            break
        default:
            throw CoStudyFailure(code: "PURCHASE_UNKNOWN")
        }
        if usesZhihuVault { try await beforeSceneCommit?() }
        guard buyer == myID else { throw CancellationError() }
        do {
            let confirmed = try await call("POST", "scene-purchases/\(purchaseID)/confirm", [
                "wallet_id": economy.walletID, "device_session_id": device
            ])
            guard buyer == myID else { throw CancellationError() }
            return try finishPurchase(purchaseID, confirmed)
        } catch let error as CoStudyFailure where error.code == "PURCHASE_COMMITTED" {
            _ = economy.commitSceneHold(purchaseID)
            message = "购买成功，场景已永久解锁。"
            return true
        } catch {
            guard buyer == myID else { throw CancellationError() }
            if await reconcilePurchase(purchaseID) { return true }
            if let failure = error as? CoStudyFailure { throw failure }
            throw CoStudyFailure(code: "PURCHASE_UNKNOWN")
        }
    }

    private func finishPurchase(_ purchaseID: String, _ receipt: JSON) throws -> Bool {
        switch receipt["status"] as? String {
        case "committed":
            _ = EconomyStore.shared.commitSceneHold(purchaseID)
            message = "购买成功，场景已永久解锁。"
            return true
        case "canceled":
            _ = EconomyStore.shared.releaseSceneHold(purchaseID)
            throw CoStudyFailure(code: "购买已取消，冻结的看山币已退回。")
        default:
            throw CoStudyFailure(code: "PURCHASE_UNKNOWN")
        }
    }

    private func reconcilePurchase(_ purchaseID: String) async -> Bool {
        do {
            let remote = try await call("GET", "scene-purchases/\(purchaseID)")
            return try finishPurchase(purchaseID, remote)
        } catch let error as CoStudyFailure where error.code == "购买已取消，冻结的看山币已退回。" {
            return false
        } catch let error as CoStudyFailure where error.code == "NOT_FOUND" {
            _ = EconomyStore.shared.releaseSceneHold(purchaseID)
            return false
        } catch {
            message = CoStudyFailure(code: "PURCHASE_UNKNOWN").localizedDescription
            return false
        }
    }

    private func recoverScenePurchases() async {
        guard credentials?.device != nil, !purchasingScene,
              !usesZhihuVault || accountSaveCanWrite?() == true else { return }
        purchasingScene = true
        defer { purchasingScene = false }
        let buyer = myID
        for hold in EconomyStore.shared.frozenSceneHolds {
            do {
                let remote = try await call("GET", "scene-purchases/\(hold.purchaseID)")
                guard buyer == myID else { return }
                if remote["status"] as? String == "pending" {
                    if usesZhihuVault { try await beforeSceneCommit?() }
                    guard buyer == myID, let device = credentials?.device else { return }
                    let confirmed = try await call("POST", "scene-purchases/\(hold.purchaseID)/confirm", [
                        "wallet_id": EconomyStore.shared.walletID, "device_session_id": device
                    ])
                    guard buyer == myID else { return }
                    _ = try finishPurchase(hold.purchaseID, confirmed)
                } else {
                    _ = try finishPurchase(hold.purchaseID, remote)
                }
                try? await loadScenes()
            } catch let error as CoStudyFailure where error.code == "NOT_FOUND" {
                if buyer == myID { _ = EconomyStore.shared.releaseSceneHold(hold.purchaseID) }
            } catch let error as CoStudyFailure where error.code == "购买已取消，冻结的看山币已退回。" {
                continue
            } catch let error as CoStudyFailure {
                message = error.localizedDescription
                return
            } catch {
                message = CoStudyFailure(code: "PURCHASE_UNKNOWN").localizedDescription
                return
            }
        }
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return false
    }

    private func applyRoom(_ data: JSON?) {
        if let pending=leavePending, data?["room_id"] as? String==pending.room { return }
        let id=data?["room_id"] as? String
        let controllable=data?["controlled_elsewhere"] as? Bool != true
        if roomID != id { lastFocus=nil; nextFocus = .distantPast }
        room=id == nil ? nil:data
        let opened=controllable ? id:nil
        if acknowledgedRoom != opened {
            acknowledgedRoom=opened
            onRoom?(opened == nil ? nil:data)
        }
        notifyInvite()
    }
    private func notifyInvite() {
        let current=hasSeat ? nil:invite
        let id=current?["id"] as? String
        if id != lastInvite { lastInvite=id; onInvite?(current) }
    }
    func dismissInvite() {
        suppressedInvite=invite?["id"] as? String
        notifyInvite()
    }
    private func bootstrap(applyCursor: Bool = true) async throws {
        let snapshot=try await call("GET","bootstrap")
        if applyCursor { cursor=snapshot["cursor"] as? String }
        friends=snapshot["friends"] as? [JSON] ?? []
        requests=snapshot["friend_requests"] as? [JSON] ?? []
        invites=snapshot["room_invites"] as? [JSON] ?? []
        let outgoing = invites.filter { $0["creator_id"] as? String == myID }
        if let outgoingID, let result = outgoing.first(where: { $0["id"] as? String == outgoingID })?["status"] as? String {
            if result == "rejected" { message = "好友婉拒了这次邀请。" }
            if result == "expired" { message = "邀请已超时，可以重新邀请。" }
            if result == "accepted" { message = "好友已加入自习室。" }
            if result == "canceled" { message = "邀请已取消。" }
        }
        outgoingID = outgoing.first { $0["status"] as? String == "pending" }?["id"] as? String
        let serverRoom = snapshot["room"] as? JSON
        if !isAIBuddyRoom || serverRoom != nil {
            if serverRoom != nil { stopAIBuddyState() }
            applyRoom(serverRoom)
        }
        await recoverScenePurchases()
    }
    private func synchronize() async throws {
        if syncActive { needsSync=true; return }
        syncActive=true
        defer { syncActive=false }
        guard let cursor else { try await bootstrap(); return }
        var next=cursor
        var readState=false
        repeat {
            needsSync=false
            var more=true
            while more {
                let page: JSON
                do { page=try await call("GET","sync?after="+next+"&limit=50") }
                catch let error as CoStudyFailure where error.code=="CURSOR_EXPIRED" {
                    try await bootstrap(); return
                }
                for event in page["events"] as? [JSON] ?? [] {
                    guard let id=event["event_id"] as? String, eventSet.insert(id).inserted else { continue }
                    eventIDs.append(id)
                    if eventIDs.count>512 { eventSet.remove(eventIDs.removeFirst()) }
                    switch event["type"] as? String {
                    case "scene.entitlement_updated":
                        readState = true
                        try? await loadScenes()
                    case "interaction.sent":
                        if let expires=(event["expires_at"] as? String).flatMap(Self.date),expires>Date(),
                           event["room_id"] as? String==roomID { interaction=event }
                    case "focus.updated": applyFocusEvent(event)
                    default: readState=true
                    }
                }
                next=page["next_cursor"] as? String ?? next
                more=page["has_more"] as? Bool == true
                self.cursor=next
            }
        } while needsSync
        if readState { try await bootstrap(applyCursor:false) }
    }
    private func applyFocusEvent(_ event: JSON) {
        guard var room, event["room_id"] as? String==roomID,
              let data=event["data"] as? JSON, let uid=data["user_id"] as? String,
              let focus=data["focus"] as? JSON, var seats=room["seats"] as? [JSON],
              let i=seats.firstIndex(where:{ ($0["member"] as? JSON)?["user_id"] as? String==uid }),
              var member=seats[i]["member"] as? JSON else { return }
        let previous=member["focus"] as? JSON
        if (previous?["generation"] as? Int ?? 0) > (focus["generation"] as? Int ?? 0) { return }
        if previous?["generation"] as? Int == focus["generation"] as? Int,
           (previous?["seq"] as? Int ?? 0) >= (focus["seq"] as? Int ?? 0) { return }
        member["focus"]=focus
        seats[i]["member"]=member
        room["seats"]=seats
        self.room=room
    }
    private func resume() async throws {
        guard let roomID, let body=controller() else { return }
        applyRoom(try await call("POST","rooms/\(roomID)/resume",body))
        nextFocus = .distantPast
    }
    private func tick() async {
        guard me != nil, let device=credentials?.device else { return }
        let now=Date()
        notifyInvite()
        if socket==nil,now>=nextSocket { startSocket() }
        if joinedSocket,now>=nextPing {
            nextPing=now.addingTimeInterval(25)
            try? await sendSocket(topic:"phoenix",event:"heartbeat",payload:[:])
        }
        if isAIBuddyRoom {
            syncAIBuddyRoomTick()
        }
        do {
            if leavePending != nil { try await flushLeave() }
            if now>=nextHeartbeat {
                nextHeartbeat=now.addingTimeInterval(Double(me?["heartbeat_seconds"] as? Int ?? 30))
                var body: JSON=[:]
                if !isAIBuddyRoom, let roomID, let gen=myMember?["generation"] as? Int {
                    body=["room_id":roomID,"generation":gen]
                }
                do { _=try await call("PUT","devices/\(device)/heartbeat",body) }
                catch let error as CoStudyFailure where error.code=="RESUME_REQUIRED" { if !isAIBuddyRoom { try await resume() } }
                catch let error as CoStudyFailure where error.code=="DEVICE_NOT_CONTROLLER" {
                    let d=try await call("POST","devices",[:])
                    credentials?.device=d["device_session_id"] as? String
                    vault()
                    try await bootstrap()
                }
            }
            if now>=nextPoll {
                nextPoll=now.addingTimeInterval(joinedSocket ? 25:6)
                try await synchronize()
            }
            if let data=focusSnapshot?(), data.projection != lastFocus?.projection || now>=nextFocus {
                try await publish(data)
                lastFocus=data; nextFocus=now.addingTimeInterval(28)
            }
            reconnecting=false
        } catch {
            reconnecting=true
            nextPoll=min(nextPoll,now.addingTimeInterval(6))
        }
    }
    private func publish(_ focus: CoStudyFocus) async throws {
        guard let device=credentials?.device else { return }
        seq+=1
        var body: JSON=["device_session_id":device,"seq":seq,"phase":focus.phase,"quality":focus.quality as Any? ?? NSNull()]
        if !isAIBuddyRoom, let roomID, let controller=controller() {
            body.merge(controller) { _, newer in newer }
            body["focus_epoch"]=focus.epoch
            body["elapsed_seconds"]=focus.seconds
            body["advancing"]=focus.advancing
            if let animation=focus.animation { body["animation_id"]=animation }
            if let activity=focus.activity { body["activity"]=activity }
            _=try await call("PUT","rooms/\(roomID)/focus",body)
        } else if roomID == nil || isAIBuddyRoom {
            _=try await call("PUT","presence/focus",body)
        }
    }

    private func startSocket() {
        guard let credentials, var parts=URLComponents(string:credentials.url), !myID.isEmpty else { return }
        parts.scheme=parts.scheme=="https" ? "wss":"ws"
        parts.path="/realtime/v1/websocket"
        parts.queryItems=[URLQueryItem(name:"apikey",value:credentials.key),URLQueryItem(name:"vsn",value:"1.0.0")]
        guard let url=parts.url else { return }
        let connection=session.webSocketTask(with:url)
        socket=connection
        connection.resume()
        receiveTask=Task { [weak self] in
            guard let self else { return }
            do {
                try await sendSocket(topic:"realtime:v1:user:"+myID,event:"phx_join",payload:[
                    "access_token":credentials.access,"config":["private":true,"broadcast":["self":false,"ack":false],"presence":["enabled":false],"postgres_changes":[]]
                ])
                while !Task.isCancelled {
                    let received=try await connection.receive()
                    let text: Data
                    switch received {
                    case .string(let string): text=Data(string.utf8)
                    case .data(let data): text=data
                    @unknown default: continue
                    }
                    guard let message=(try? JSONSerialization.jsonObject(with:text)) as? JSON else { continue }
                    if message["event"] as? String=="phx_reply",message["topic"] as? String=="realtime:v1:user:"+myID {
                        if (message["payload"] as? JSON)?["status"] as? String != "ok" { throw CoStudyFailure(code:"REALTIME_UNAVAILABLE") }
                        joinedSocket=true; socketFailures=0
                        nextPing=Date().addingTimeInterval(25)
                        nextPoll = .distantPast
                        try? await synchronize()
                    } else if message["event"] as? String=="broadcast",
                              (message["payload"] as? JSON)?["event"] as? String=="sync_hint" {
                        try? await synchronize()
                    } else if ["phx_close","phx_error"].contains(message["event"] as? String ?? "") {
                        throw CoStudyFailure(code:"REALTIME_UNAVAILABLE")
                    }
                }
            } catch {
                if !Task.isCancelled, socket === connection {
                    socketFailures+=1
                    nextSocket=Date().addingTimeInterval(min(30,pow(2,Double(socketFailures)))+Double.random(in:0...1))
                    stopSocket()
                }
            }
        }
    }
    private func sendSocket(topic: String, event: String, payload: JSON) async throws {
        wsRef+=1
        let data=try JSONSerialization.data(withJSONObject:["topic":topic,"event":event,"payload":payload,"ref":String(wsRef)])
        try await socket?.send(.string(String(decoding:data,as:UTF8.self)))
    }
    private func stopSocket() {
        receiveTask?.cancel(); receiveTask=nil
        socket?.cancel(with:.goingAway,reason:nil); socket=nil
        joinedSocket=false
    }
}
