import AppKit
import ImageIO
import SwiftUI

enum LoginScene: String {
    case entering, idle, tracking, interacting, sleeping, authorizing, success, error, transitioning

    var dialogue: (String, String) {
        switch self {
        case .entering, .idle: ("咦？你来啦！", "我是看山，请多多关照。")
        case .tracking: ("准备好出发了吗？", "带我去你的桌面看看吧！")
        case .interacting: ("嘿嘿，好舒服！", "小小的开心，送给你。")
        case .sleeping: ("呼噜……Zzz", "看山偷偷休息一下。")
        case .authorizing: ("我乖乖等你。", "先读一会儿书吧～")
        case .success: ("太好啦！", "以后请多多关照！")
        case .error: ("没关系呀。", "准备好了再出发吧。")
        case .transitioning: ("找到新家啦！", "我们桌面上见。")
        }
    }
}

@MainActor final class LoginCharacter: ObservableObject {
    @Published private(set) var image: NSImage?
    private let resources: Resources
    private let player: Player
    private let retinaFrames = NSCache<NSString, NSImage>()

    init(resources: Resources) {
        self.resources = resources
        player = Player(resources)
        retinaFrames.totalCostLimit = 24 * 1024 * 1024
        player.render = { [weak self] in self?.render() }
        render()
    }

    func play(_ scene: LoginScene, reduced: Bool) {
        let clip: String
        switch scene {
        case .entering, .success, .transitioning: clip = "idle_happy_hop"
        case .idle: clip = "idle_breathe_blink"
        case .tracking: clip = "idle_head_tilt_curious"
        case .interacting: clip = "touch_head_enjoy"
        case .sleeping: clip = "sleep"
        case .authorizing: clip = "reading"
        case .error: clip = "comfort"
        }
        player.visibility(false)
        player.play(clip, once: ![.idle, .sleeping, .authorizing].contains(scene))
        render()
        if !reduced { player.visibility(true) }
    }

    func stop() { player.visibility(false) }

    private func render() {
        let path = (player.clip.baseFrames ?? player.clip.runtime_frames)[player.index]
        let key = path as NSString
        if let cached = retinaFrames.object(forKey: key) {
            image = cached
            return
        }

        let url = resources.root.appendingPathComponent("login-retina", isDirectory: true)
            .appendingPathComponent(path)
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let frame = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
            let decoded = NSImage(cgImage: frame, size: .zero)
            retinaFrames.setObject(decoded, forKey: key, cost: frame.bytesPerRow * frame.height)
            image = decoded
        } else if let frame = resources.image(path) {
            image = NSImage(cgImage: frame.cgImage, size: .zero)
        }
    }
}

enum DesktopLoginEntry {
    case authenticated(DesktopLoginSession)
    case coStudy(String)
    case skipped
}

@MainActor final class DesktopLoginWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var scene: LoginScene = .entering
    @Published private(set) var notice: String?
    @Published private(set) var restoring = false
    @Published private(set) var welcome = false
    @Published private(set) var dialogueOverride: String?

    let character: LoginCharacter
    let allowLoginSkip: Bool
    private var pendingEntry: DesktopLoginEntry?
    var isSkipping: Bool {
        if case .skipped = pendingEntry { return true }
        return false
    }
    private let palette: ThemePalette
    private let service: DesktopLoginService?
    private let coStudy: CoStudyClient?
    private var coStudyLoggedIn = false
    private var session: DesktopLoginSession?
    private var task: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var sceneTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var attempt: DesktopLoginService.Attempt?
    private var generation = UUID()
    private var lastTouch = Date.distantPast
    private var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private(set) var window: NSWindow?
    var onEnterDesktop: ((DesktopLoginEntry) -> Void)?
    var onLoggedOut: (() -> Void)?
    var onLogoutFailed: (() -> Void)?

    init(resources: Resources, palette: ThemePalette, coStudy: CoStudyClient? = nil) {
        character = LoginCharacter(resources: resources)
        self.palette = palette
        allowLoginSkip = Bundle.main.object(forInfoDictionaryKey: "KanshanAllowLoginSkip") as? Bool ?? false
        self.coStudy = coStudy
        service = coStudy == nil ? (allowLoginSkip ? nil : .configured) : CoStudyClient.zhihuService
    }

    private var vault: DesktopLoginVault? {
        service.map { DesktopLoginVault(account: $0.base.absoluteString) }
    }

    func show() {
        if window == nil {
            let size = NSSize(width: 800, height: 520)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "看山不摸鱼 · 登录"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 640, height: 450)
            if let visible = NSScreen.main?.visibleFrame {
                window.setContentSize(NSSize(width: min(size.width, visible.width - 24),
                                             height: min(size.height, visible.height - 54)))
            }
            window.backgroundColor = palette.nsColor("bg_panel")
            window.contentView = NSHostingView(rootView: LoginView(model: self, palette: palette))
            window.delegate = self
            window.center()
            self.window = window
        }
        window?.alphaValue = 1
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        move(.entering)
        delayIdle(after: 1)
    }

    func start() {
        if pendingEntry != nil || task != nil || window?.isVisible == true || window?.isMiniaturized == true {
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            window?.makeKeyAndOrderFront(nil)
            return
        }
        show()
        if let coStudy {
            restoring = true
            let run = generation
            task = Task { [weak self] in
                guard let self else { return }
                defer { if generation == run { restoring = false; task = nil } }
                do {
                    if let nickname = try await coStudy.restoreZhihu(), generation == run {
                        enterDesktop(.coStudy(nickname), animated: false)
                    }
                } catch {
                    if generation == run, !Task.isCancelled { fail(error) }
                }
            }
            return
        }
        guard let service, let vault else { return }
        let saved: DesktopLoginSession
        do {
            guard let record = try vault.load() else { return }
            saved = record
        } catch {
            fail(error)
            return
        }
        restoring = true
        let run = generation
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == run { restoring = false; task = nil } }
            do {
                let fresh = try await service.restore(saved)
                guard generation == run else { return }
                try validate(fresh, matching: saved.userID)
                try vault.save(fresh)
                enterDesktop(.authenticated(fresh), animated: false)
            } catch DesktopLoginError.service {
                guard generation == run else { return }
                if saved.isUsable { enterDesktop(.authenticated(saved), animated: false) }
                else { fail(DesktopLoginError.service) }
            } catch DesktopLoginError.rejected {
                guard generation == run else { return }
                do { try vault.clear() } catch { fail(error); return }
                fail(DesktopLoginError.rejected)
            } catch DesktopLoginError.expired {
                guard generation == run else { return }
                do { try vault.clear() } catch { fail(error); return }
                fail(DesktopLoginError.expired)
            } catch {
                if generation == run, !Task.isCancelled { fail(error) }
            }
        }
    }

    func authorize() {
        guard pendingEntry == nil, window?.isVisible == true, task == nil, scene != .authorizing else { return }
        guard let service, let vault else {
            notice = DesktopLoginError.configuration.errorDescription
            return
        }
        sceneTask?.cancel()
        sceneTask = nil
        notice = nil
        move(.authorizing)
        let run = generation
        task = Task { [weak self] in
            guard let self else { return }
            var current: DesktopLoginService.Attempt?
            defer {
                if let current { Task { await service.cancel(current) } }
                if generation == run { attempt = nil; task = nil }
            }
            do {
                if let coStudy, let nickname = try await coStudy.retryAccountSave() {
                    guard generation == run, !Task.isCancelled else { return }
                    enterDesktop(.coStudy(nickname), animated: true)
                    return
                }
                let pending = try await service.start()
                current = pending
                guard generation == run else { return }
                attempt = pending
                guard NSWorkspace.shared.open(pending.authorizationURL) else { throw DesktopLoginError.service }

                let clock = ContinuousClock()
                let deadline = clock.now + .seconds(180)
                while clock.now < deadline {
                    try await Task.sleep(for: .seconds(2))
                    if let coStudy {
                        let response = try await service.pollCoStudy(pending)
                        guard generation == run else { return }
                        switch response.status {
                        case .pending: continue
                        case .denied: throw DesktopLoginError.rejected
                        case .expired: throw DesktopLoginError.expired
                        case .authorized:
                            guard let session = response.session else { throw DesktopLoginError.invalidResponse }
                            let nickname = try await coStudy.acceptZhihu(session)
                            guard generation == run, !Task.isCancelled else {
                                try? await coStudy.signOut()
                                return
                            }
                            current = nil
                            enterDesktop(.coStudy(nickname), animated: true)
                            return
                        }
                    }
                    let response = try await service.poll(pending)
                    guard generation == run else { return }
                    switch response.status {
                    case .pending: continue
                    case .denied: throw DesktopLoginError.rejected
                    case .expired: throw DesktopLoginError.expired
                    case .authorized:
                        guard let credential = response.session else { throw DesktopLoginError.invalidResponse }
                        try validate(credential)
                        try vault.save(credential)
                        current = nil
                        enterDesktop(.authenticated(credential), animated: true)
                        return
                    }
                }
                throw DesktopLoginError.expired
            } catch {
                if generation == run, !Task.isCancelled { fail(error) }
            }
        }
    }

    func cancel() {
        guard pendingEntry == nil else { return }
        stopTasks()
        notice = nil
        move(.error)
        delayIdle(after: 3)
    }

    func logout() {
        if coStudyLoggedIn, let coStudy {
            guard task == nil else { return }
            task = Task { [weak self] in
                guard let self else { return }
                defer { task = nil }
                do {
                    try await coStudy.signOut()
                    coStudyLoggedIn = false
                    onLoggedOut?()
                    show()
                } catch {
                    onLogoutFailed?()
                    NSAlert(error: error).runModal()
                }
            }
            return
        }
        guard let session, let vault else { return }
        do { try vault.clear() }
        catch {
            NSAlert(error: error).runModal()
            return
        }
        self.session = nil
        expiryTask?.cancel()
        expiryTask = nil
        onLoggedOut?()
        show()
        if let service { Task { try? await service.logout(session) } }
    }

    func accountSessionLost() {
        coStudyLoggedIn = false
        onLoggedOut?()
        show()
    }

    private func validate(_ session: DesktopLoginSession, matching userID: String? = nil) throws {
        guard session.isUsable, userID == nil || session.userID == userID
        else { throw DesktopLoginError.invalidResponse }
    }

    func skipLogin() {
        guard allowLoginSkip, window?.isVisible == true, task == nil, pendingEntry == nil else { return }
        coStudy?.skipAccountSave()
        enterDesktop(.skipped, animated: true)
    }

    private func enterDesktop(_ entry: DesktopLoginEntry, animated: Bool) {
        pendingEntry = entry
        sceneTask?.cancel()
        notice = nil
        guard animated else { finishEntry(); return }
        move(.success)
        if isSkipping { dialogueOverride = "一起回家咯！" }
        sceneTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1050))
            guard let self, !Task.isCancelled else { return }
            move(.transitioning)
            if !reduced { window?.animator().alphaValue = 0 }
            try? await Task.sleep(for: .milliseconds(460))
            if !Task.isCancelled { finishEntry() }
        }
    }

    private func finishEntry() {
        guard let entry = pendingEntry else { return }
        pendingEntry = nil
        window?.delegate = nil
        window?.close()
        window = nil
        idleTask?.cancel()
        character.stop()
        if case let .authenticated(session) = entry {
            self.session = session
            scheduleExpiry(session)
        }
        if case .coStudy = entry { coStudyLoggedIn = true }
        onEnterDesktop?(entry)
    }

    private func scheduleExpiry(_ session: DesktopLoginSession) {
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            let seconds = max(0, session.expiresAt.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, let service, let vault else { return }
            do {
                let renewed = try await service.restore(session)
                guard !Task.isCancelled else { return }
                try validate(renewed, matching: session.userID)
                try vault.save(renewed)
                self.session = renewed
                scheduleExpiry(renewed)
            } catch {
                guard !Task.isCancelled else { return }
                if case DesktopLoginError.rejected = error { try? vault.clear() }
                if case DesktopLoginError.expired = error { try? vault.clear() }
                self.session = nil
                onLoggedOut?()
                show()
                fail(error)
            }
        }
    }

    private func fail(_ error: Error) {
        sceneTask?.cancel()
        sceneTask = nil
        notice = (error as? AccountSaveError)?.errorDescription ?? (error as? DesktopLoginError)?.errorDescription ?? DesktopLoginError.invalidResponse.errorDescription
        move(.error)
    }

    private func move(_ next: LoginScene) {
        idleTask?.cancel()
        scene = next
        welcome = false
        dialogueOverride = nil
        character.play(next, reduced: reduced || window?.isMiniaturized == true || window?.isVisible != true
                       || window?.occlusionState.contains(.visible) != true)
    }

    private func delayIdle(after seconds: Double) {
        sceneTask?.cancel()
        sceneTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            let firstAppearance = scene == .entering
            move(.idle)
            if !firstAppearance {
                dialogueOverride = ["今天也一起加油吧～", "有看山陪着你。", "很高兴遇见你！"].randomElement()
            }
            resetRest()
        }
    }

    private func resetRest() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(16))
            guard let self, !Task.isCancelled, window?.isVisible == true,
                  [.idle, .tracking, .error].contains(scene) else { return }
            move(.sleeping)
        }
    }

    func activity() {
        if scene == .sleeping {
            move(.idle)
            welcome = true
        }
        if [.idle, .tracking, .error].contains(scene) { resetRest() }
    }

    func hoverLogin(_ active: Bool) {
        guard [.idle, .tracking, .sleeping].contains(scene) else { return }
        activity()
        move(active ? .tracking : .idle)
        resetRest()
    }

    func pet() {
        guard [.idle, .tracking, .interacting, .sleeping, .error].contains(scene),
              Date().timeIntervalSince(lastTouch) > 0.75 else { return }
        lastTouch = Date()
        if scene == .sleeping { activity(); return }
        move(.interacting)
        dialogueOverride = ["嘿嘿，好舒服！", "再摸一下也可以哦。", "被你发现啦！"].randomElement()
        delayIdle(after: 2)
    }

    func updateReducedMotion(_ value: Bool) {
        guard value != reduced else { return }
        reduced = value
        if window?.isVisible == true { character.play(scene, reduced: value) }
    }

    private func stopTasks() {
        generation = UUID()
        if let attempt, let service { Task { await service.cancel(attempt) } }
        attempt = nil
        task?.cancel()
        task = nil
        restoring = false
        idleTask?.cancel()
        sceneTask?.cancel()
    }

    func windowWillClose(_ notification: Notification) {
        stopTasks()
        character.stop()
        window?.delegate = nil
        window = nil
        if pendingEntry != nil { finishEntry() }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if window?.occlusionState.contains(.visible) == true, window?.isMiniaturized == false {
            character.play(scene, reduced: reduced)
            if [.idle, .tracking, .error].contains(scene) { resetRest() }
        } else {
            idleTask?.cancel()
            character.stop()
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        idleTask?.cancel()
        character.stop()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        character.play(scene, reduced: reduced)
        if [.idle, .tracking, .error].contains(scene) { resetRest() }
    }

    #if DEBUG
    func preview(_ scene: LoginScene) {
        stopTasks()
        notice = "本地视觉验收 · 未连接知乎"
        move(scene)
    }
    #endif
}
