import AppKit
import SwiftUI

final class App: NSObject, NSApplicationDelegate {
    private let hadLegacySave = [AccountSaveStorage.economyKey, AccountSaveStorage.focusKey,
                                 AccountSaveStorage.layoutKey, AccountSaveStorage.collectionKey]
        .contains { UserDefaults.standard.data(forKey: $0) != nil }
    let resources: Resources, player: Player, behavior: Behavior, desktop: Desktop, autonomy: Autonomy
    let prefs = Preferences(), panels = Panels()
    lazy var theme = ThemeManager(prefs: prefs)
    lazy var services = ServiceEvents(behavior, prefs)
    lazy var controls = Controls(prefs)
    let router = MainRouter()
    let focus = FocusManager()
    let economy = EconomyStore.shared
    let collection = CollectionStore.shared
    let roomLayout = RoomLayoutStore.shared
    lazy var overlay = PetOverlayCoordinator(focus: focus, theme: theme, desktop: desktop, prefs: prefs)
    @MainActor private lazy var dailyHotBubble = DailyHotBubbleController()

    private var activeSearch: SearchWindow?
    var search: SearchWindow {
        if let activeSearch { return activeSearch }
        let window = SearchWindow(desktop: desktop, theme: theme)
        window.reservedFrames = { [weak self] in
            guard let self else { return [] }
            return [self.overlay.bubblePanel, self.overlay.timerPanel]
                .compactMap { $0 }.filter(\.isVisible).map { $0.frame.insetBy(dx: -3, dy: -3) }
        }
        window.suppressHover = { [weak self] in
            MainActor.assumeIsolated { self?.dailyHotBubble.isVisible == true }
        }
        activeSearch = window
        return window
    }
    @MainActor private lazy var loginWindow = DesktopLoginWindow(resources: resources, palette: theme.palette(for: .monochrome), coStudy: coStudy)
    private var didStartDesktop = false
    private var desktopUnlocked = false
    private var didAutoOpenHomeForSession = false
    @MainActor private lazy var coStudy = CoStudyClient()
    @MainActor private lazy var cloudSave = AccountCloudSave(
        signedInAccount: { [weak self] in self?.coStudy.myID ?? "" },
        isValid: { snapshot in
            guard snapshot.version == 1,
                  (try? EconomyEngine.decodeSave(snapshot.economy).initialized) == true,
                  (try? JSONDecoder().decode(CollectionSaveData.self, from: snapshot.collection).initialized) == true else {
                return false
            }
            return snapshot.focus.map(FocusManager.isValidAccountLedger) ?? true
        },
        exchange: { [weak self] operation, device, revision, writeID, snapshot in
            guard let self else { throw CancellationError() }
            return try await self.coStudy.accountSave(operation, device: device, expected: revision,
                                                      writeID: writeID, snapshot: snapshot)
        }
    )
    private var accountSuspended = false
    private var quittingAccount = false
    @MainActor private lazy var coStudyWindows = CoStudyWindows()
    private var coStudyVisibleRoom = false
    private var desktopBeforeRoom = false
    private var coStudyEpoch = UUID().uuidString
    private var currentProjectionRun: UUID?
    private var coStudySettledRun: (run: FocusRun, until: Date)?

    var badge: NSPanel? { overlay.primaryVisiblePanel }

    func home() {
        guard desktopUnlocked else {
            MainActor.assumeIsolated { loginWindow.start() }
            return
        }
        panels.open(
            "刘看山",
            FocusHome(
                model: focus,
                controls: controls,
                router: router,
                resources: resources,
                onPreviewCollectionAction: { [weak self] entry in
                    guard let self else { return .clipMissing }
                    guard !self.coStudyVisibleRoom else { return .clipMissing }
                    self.desktop.ensureVisibleForPreview(relativeTo: self.panels.window(named: "刘看山"))
                    return self.behavior.playGalleryPreview(
                        clipID: entry.animationID,
                        holdSeconds: entry.previewHoldSeconds
                    )
                }
            )
                .environmentObject(theme)
                .environmentObject(economy)
                .environmentObject(collection)
                .environmentObject(MainActor.assumeIsolated { coStudy }),
            displayTitle: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString").map { "看山不摸鱼 · V\($0)" },
            replaceContent: false,
            resizable: true,
            initialSize: NSSize(width: 940, height: 650),
            minSize: NSSize(width: 720, height: 540)
        )
        panels.applyThemeAppearance(theme.palette)
    }

    func records() {
        router.section = .records
        home()
    }

    func settings() {
        router.section = .settings
        home()
    }

    func collectionGallery() {
        router.section = .collection
        home()
    }

    func updateBadge() {
        overlay.state.observeFocusTick(focus)
        overlay.layout()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if desktopUnlocked {
            if coStudyVisibleRoom { MainActor.assumeIsolated { coStudyWindows.raiseRoom() } }
            else if !desktop.panel.isVisible { show(true) }
            home()
        } else {
            loginWindow.start()
        }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AccountSaveStorage.account != nil else { return .terminateNow }
        guard !quittingAccount else { return .terminateLater }
        quittingAccount = true
        focus.suspendAccountLedger()
        focus.save()
        AccountSaveStorage.defaults.synchronize()
        suspendAccountDesktop()
        Task { @MainActor in
            try? await cloudSave.close()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        activeSearch?.shutdown()
        guard didStartDesktop, !quittingAccount else { return }
        focus.save()
        roomLayout.save()
        economy.persist()
        collection.persist()
    }

    var menus: Menus?, heartbeat: Timer?

    override init() {
        do { resources = try Resources() } catch { fatalError("素材清单读取失败 \(error)") }
        player = Player(resources)
        behavior = Behavior(player)
        desktop = Desktop(player)
        autonomy = Autonomy(behavior)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        let args = Set(CommandLine.arguments)
        if args.contains("--login-visual-check"), let destination = CommandLine.arguments.last {
            loginWindow.show()
            Task { @MainActor in await loginWindow.recordVisualCheck(to: destination) }
            return
        }
        let existingChecks = [
            "--v06-collection-verify", "--v06-collection-migration", "--v06-collection-demo-video",
            "--search-reading", "--search-art", "--search-acceptance",
            "--v05-verify", "--v15-record-acceptance", "--v04-fresh-verify", "--v04-migration-verify",
            "--v04-ux-verify", "--v04-chrome-picker-verify", "--v03-verify", "--v03-app-flow",
            "--v03-modal-verify", "--v03-room-verify", "--v03-room-persist-check", "--v03-grace-verify",
            "--v03-theme-persist-check", "--focus-recovery", "--focus-acceptance", "--pointer-fixture",
            "--switch-fixture", "--visual-fixture", "--write-fixture", "--verify-fixture", "--acceptance",
        ]
        if existingChecks.contains(where: args.contains) {
            desktopUnlocked = true
            startDesktop()
            return
        }
        #endif
        coStudy.openAccountSave = { [weak self] id in
            guard let self else { throw CancellationError() }
            do {
                try await self.cloudSave.open(account: id, hasTrialSave: self.hadLegacySave, chooseLegacy: { [weak self] sources in
                    self?.chooseLegacyImport(sources)
                }, useCloudAfterConflict: { [weak self] in
                    self?.confirmCloudConflict() == true
                }, initialize: { [weak self] in self?.reloadAccountStores() })
            } catch {
                self.reloadAccountStores()
                throw error
            }
        }
        coStudy.closeAccountSave = { [weak self] in
            guard let self else { return }
            self.suspendAccountDesktop()
            do { try await self.cloudSave.close() }
            catch {
                let alert = NSAlert(error: error)
                alert.buttons.first?.title = "继续使用账号"
                alert.addButton(withTitle: "保留本机改动并退出")
                guard alert.runModal() == .alertSecondButtonReturn else {
                    self.resumeAccountDesktop()
                    throw error
                }
                try await self.cloudSave.close(keepPending: true)
            }
        }
        coStudy.beforeSceneCommit = { [weak self] in
            guard let self else { throw CancellationError() }
            try await self.cloudSave.flush()
            guard self.cloudSave.canWrite else { throw AccountSaveError(code: "SAVE_LEASE_EXPIRED") }
        }
        coStudy.accountSaveCanWrite = { [weak self] in self?.cloudSave.canWrite == true }
        coStudy.onAccountSaveSessionLost = { [weak self] in
            guard let self, AccountSaveStorage.account != nil else { return }
            self.loginWindow.accountSessionLost()
        }
        cloudSave.onAvailability = { [weak self] usable in
            guard let self, !self.quittingAccount else { return }
            self.controls.cloudSaveMessage = usable ? "" : "云存档暂未同步，进度已保留在这台 Mac。"
            if usable { self.resumeAccountDesktop() }
        }
        loginWindow.onEnterDesktop = { [weak self] entry in
            guard let self else { return }
            accountSuspended = false
            desktopUnlocked = true
            switch entry {
            case let .authenticated(session):
                controls.zhihuAccountName = session.displayName.isEmpty ? "知乎用户" : session.displayName
                controls.signOutOfZhihu = { [weak self] in self?.signOutOfZhihu() }
            case let .coStudy(nickname):
                controls.zhihuAccountName = nickname
                controls.signOutOfZhihu = { [weak self] in self?.signOutOfZhihu() }
            }
            if didStartDesktop {
                menus?.item.isVisible = true
                if coStudy.room != nil { coStudy.onRoom?(coStudy.room) }
                else { show(true) }
            } else {
                startDesktop()
            }
            if !didAutoOpenHomeForSession {
                didAutoOpenHomeForSession = true
                router.section = .home
                home()
            } else if focus.awaitingRecovery {
                home()
            }
            maybePresentDailyHotGreeting()
        }
        loginWindow.onLogoutFailed = { [weak self] in
            guard let self, self.cloudSave.canWrite else { return }
            self.resumeAccountDesktop()
        }
        loginWindow.onLoggedOut = { [weak self] in
            guard let self else { return }
            desktopUnlocked = false
            accountSuspended = false
            didAutoOpenHomeForSession = false
            dailyHotBubble.dismiss()
            activeSearch?.shutdown()
            activeSearch?.panel.close()
            activeSearch = nil
            panels.discardWindows()
            cloudSave.reset()
            reloadAccountStores()
            controls.cloudSaveMessage = ""
            controls.zhihuAccountName = nil
            controls.signOutOfZhihu = nil
            menus?.item.isVisible = false
            show(false)
            for window in NSApp.windows where window !== loginWindow.window { window.orderOut(nil) }
        }
        loginWindow.start()
    }

    @MainActor private func chooseLegacyImport(_ sources: [AccountCloudSave.LegacySource]) -> AccountCloudSave.LegacySource? {
        let alert = NSAlert()
        alert.messageText = "将这台 Mac 的旧进度导入当前知乎账号？"
        alert.informativeText = "请选择一个本地存档。只有当前账号尚无云存档时才能导入。"
        alert.addButton(withTitle: "使用新存档")
        for source in sources { alert.addButton(withTitle: source.label) }
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue - 1
        return sources.indices.contains(index) ? sources[index] : nil
    }

    @MainActor private func confirmCloudConflict() -> Bool {
        let alert = NSAlert()
        alert.messageText = "云端和这台 Mac 都有新进度"
        alert.informativeText = "可以载入云端进度并保留一份本机改动备份，或返回登录页以保留当前状态。"
        alert.addButton(withTitle: "返回")
        alert.addButton(withTitle: "保留本机备份并载入云端")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @MainActor private func reloadAccountStores() {
        economy.loadOrMigrate()
        focus.reloadAccountLedger()
        roomLayout.reload()
        roomLayout.syncOwnership(economy.ownedFurnitureSet)
        collection.loadOrInitialize()
        collection.syncFromExistingProgress(focusHistory: focus.history, intimacyStage: economy.intimacyStage.stage)
        theme.syncFromPreferences()
        coStudySettledRun = nil
        currentProjectionRun = nil
        coStudyEpoch = UUID().uuidString
    }

    @MainActor private func suspendAccountDesktop() {
        guard desktopUnlocked else { return }
        accountSuspended = true
        desktopUnlocked = false
        menus?.item.isVisible = false
        focus.suspendAccountLedger()
        show(false)
        for window in NSApp.windows { window.orderOut(nil) }
    }

    @MainActor private func resumeAccountDesktop() {
        guard accountSuspended, !quittingAccount else { return }
        accountSuspended = false
        desktopUnlocked = true
        menus?.item.isVisible = true
        if coStudy.room != nil { coStudy.onRoom?(coStudy.room) }
        else { show(true) }
        home()
    }

    @MainActor private func signOutOfZhihu() {
        guard focus.current == nil else {
            let alert = NSAlert()
            alert.messageText = "请先结束当前专注任务"
            alert.informativeText = "这能保留本次专注和结算记录。"
            alert.runModal()
            return
        }
        loginWindow.logout()
    }

    private func startDesktop() {
        didStartDesktop = true
        desktop.layout(prefs)
        MainActor.assumeIsolated { configureCoStudy() }
        menus = Menus(self)
        theme.onChange = { [weak self] in
            guard let self else { return }
            self.panels.applyThemeAppearance(self.theme.palette)
            self.overlay.layout()
        }

        controls.apply = { [unowned self] in
            desktop.layout(prefs)
            overlay.layout()
            autonomy.reset()
            if !prefs.autonomy {
                behavior.send(.sleep(false))
                if behavior.petState == .idleAction
                    || ["blink", "curious", "sway", "yawn"].contains(player.clip.id)
                {
                    behavior.send(.mode(.idle))
                }
            }
        }

        behavior.onMirrorChanged = { [weak self] mirrored in
            self?.desktop.view.isVisuallyMirrored = mirrored
        }
        behavior.onDeferredTapOutcome = { [weak self] outcome in
            guard let self else { return }
            self.recordTapOutcomeForCollection(outcome)
            self.overlay.state.handleInteraction(
                outcome: outcome,
                duringFocus: self.focus.current,
                attention: self.focus.attention
            )
        }
        behavior.isFullProvider = { [weak self] in
            self?.economy.isFullRecently ?? false
        }
        // Collection Gallery pool gating, real gameplay trigger capture, and isolated preview coordination
        autonomy.scheduler.isClipAllowed = { [weak self] clipID in
            self?.collection.isClipAllowedInRandomPool(clipID) ?? true
        }
        behavior.escalation.isClipAllowed = { [weak self] clipID in
            self?.collection.isClipAllowedInRandomPool(clipID) ?? true
        }
        behavior.isGalleryVisibleProvider = { [weak self] in
            guard let self else { return false }
            return self.router.section == .collection && (self.panels.window(named: "刘看山")?.isVisible == true)
        }
        behavior.onPreviewStateChanged = { [weak self] clipID in
            DispatchQueue.main.async {
                self?.router.activePreviewClipID = clipID
            }
        }
        behavior.onRealAnimationPlayed = { [weak self] clipID, source in
            self?.collection.recordRealAnimation(clipID, source: source)
        }
        collection.onUnlockedNotice = { [weak self] notice in
            guard let self else { return }
            guard self.focus.attention != .violation else { return }
            self.overlay.state.showCollectionUnlock(notice, duration: 3.8)
        }
        economy.onFed = { [weak self] food in
            guard let self else { return }
            let isDrink = food.id == "food_milk"
            self.behavior.startFeeding(isDrink: isDrink)
            self.collection.recordFeeding(
                foodID: food.id,
                isDrink: isDrink,
                intimacyStage: self.economy.intimacyStage.stage
            )
            self.overlay.state.showDaily("好香呀！正在享用\(food.name)～", duration: 3.2)
        }

        desktop.view.gestures.move = { [weak self] point in
            guard let self else { return }
            self.behavior.setDragging(true)
            self.desktop.panel.setFrameOrigin(point)
        }
        desktop.view.gestures.singleAt = { [unowned self] localPoint in
            let norm = desktop.view.normalizedPoint(from: localPoint)
            let outcome = behavior.handleTap(
                normalizedPoint: norm,
                mirrored: desktop.view.isVisuallyMirrored,
                rapidWeight: 1
            )
            recordTapOutcomeForCollection(outcome)
            autonomy.reset()
            overlay.state.handleInteraction(
                outcome: outcome,
                duringFocus: focus.current,
                attention: focus.attention
            )
        }
        desktop.view.gestures.rapidTapAt = { [unowned self] localPoint, clickCount in
            let norm = desktop.view.normalizedPoint(from: localPoint)
            let weight = clickCount >= 4 ? 2 : 1
            let outcome = behavior.handleTap(
                normalizedPoint: norm,
                mirrored: desktop.view.isVisuallyMirrored,
                rapidWeight: weight
            )
            recordTapOutcomeForCollection(outcome)
            autonomy.reset()
            overlay.state.handleInteraction(
                outcome: outcome,
                duringFocus: focus.current,
                attention: focus.attention
            )
        }
        desktop.view.gestures.double = { [unowned self] in home() }
        desktop.view.onMenu = { [unowned self] event in
            let menu = NSMenu()
            menus?.fill(menu, bar: false)
            NSMenu.popUpContextMenu(menu, with: event, for: desktop.view)
        }
        desktop.view.gestures.dropped = { [unowned self] in
            behavior.setDragging(false)
            prefs.point = desktop.panel.frame.origin
            desktop.layout(prefs)
            overlay.layout()
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            if let app = self {
                app.desktop.layout(app.prefs)
                app.overlay.layout()
                MainActor.assumeIsolated { app.coStudyWindows.reclampToVisibleScreen() }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: desktop.panel,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.overlay.layout()
            MainActor.assumeIsolated {
                let visible = self.desktop.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? self.desktop.panel.frame
                self.dailyHotBubble.reposition(anchorFrame: self.desktop.panel.frame, screenVisible: visible)
            }
        }

        // Synchronize room ownership, derived comfort, and existing collection achievements on launch
        roomLayout.syncOwnership(economy.ownedFurnitureSet, shouldPersist: false)
        economy.syncComfort(with: roomLayout.placedItems.map(\.id))
        collection.syncFromExistingProgress(
            focusHistory: focus.history,
            intimacyStage: economy.intimacyStage.stage
        )

        // Idempotent FocusSettled observer (guarantees single settlement even if posted externally)
        NotificationCenter.default.addObserver(
            forName: FocusRewardEvent.notification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let event = note.object as? FocusRewardEvent else { return }
            if let run = self.focus.history.first(where: { $0.id == event.taskID }) {
                _ = self.economy.settleFocusRun(run)
            }
        }

        focus.behavior = behavior
        focus.soundEnabled = { [weak self] in self?.prefs.sound == true }
        focus.updated = { [weak self] in self?.updateBadge() }
        focus.onSemanticAllowed = { [weak self] decision in
            guard let self, self.desktopUnlocked else { return }
            self.overlay.state.showEncourage("AI 识别放行 · \(decision.bubble)", duration: 4.5)
        }
        focus.settled = { [weak self] r in
            guard let self else { return }
            self.coStudySettledRun = (r, Date().addingTimeInterval(8))
            let grant = self.economy.settleFocusRun(r)
            self.collection.recordFocusSettlement(r, intimacyStage: self.economy.intimacyStage.stage)
            if grant?.didLevelUp == true {
                self.behavior.announce(r.result ?? .success, leveledUp: true)
            }
            guard self.desktopUnlocked else { return }
            self.overlay.state.showSettlement(r, grant: grant)
            self.panels.open(
                "专注结算",
                ResultView(
                    r: r,
                    grant: grant,
                    onRetry: { [weak self] prev in
                        self?.router.openCreate(reusing: prev)
                        self?.home()
                    },
                    onClose: { [weak self] in
                        self?.panels.window(named: "专注结算")?.close()
                    }
                )
                .environmentObject(self.theme)
                .environmentObject(self.economy)
            )
            self.panels.applyThemeAppearance(self.theme.palette)
        }

        if focus.awaitingRecovery {
            router.section = .home
            home()
        }
        focus.listen()
        show(true)

        #if DEBUG
        if CommandLine.arguments.contains("--v06-collection-verify"), let path = CommandLine.arguments.last {
            let persistOnly = CommandLine.arguments.contains("--persist-only")
            Task { @MainActor in await CollectionAcceptance(self, path).run(persistOnly: persistOnly) }
        }
        if CommandLine.arguments.contains("--v06-collection-migration"), let path = CommandLine.arguments.last {
            Task { @MainActor in await CollectionAcceptance(self, path).runMigrationCheck() }
        }
        if CommandLine.arguments.contains("--v06-collection-demo-video"), let path = CommandLine.arguments.last {
            Task { @MainActor in await CollectionAcceptance(self, path).recordDemoVideo() }
        }
        if CommandLine.arguments.contains("--v05-verify"), let path = CommandLine.arguments.last {
            let soakSeconds = CommandLine.arguments.contains("--soak-180") ? 185.0 : 25.0
            Task { @MainActor in await InteractionAcceptance(self, path).run(soakSeconds: soakSeconds) }
        }
        if CommandLine.arguments.contains("--v15-record-acceptance"), let path = CommandLine.arguments.last {
            Task { @MainActor in await CandidateVideoAcceptance(self, path).run(idleSeconds: 210.0) }
        }
        if CommandLine.arguments.contains("--v04-fresh-verify"), let path = CommandLine.arguments.last {
            let persistOnly = CommandLine.arguments.contains("--persist-only")
            Task { @MainActor in await EconomyAcceptance(self, path).runFreshUserFlow(verifyPersistedOnly: persistOnly) }
        }
        if CommandLine.arguments.contains("--v04-migration-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await EconomyAcceptance(self, path).runMigrationFlow() }
        }
        if CommandLine.arguments.contains("--v04-ux-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await EconomyAcceptance(self, path).runUXPolishFlow() }
        }
        if CommandLine.arguments.contains("--v04-chrome-picker-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await EconomyAcceptance(self, path).runChromePickerFlow() }
        }
        if CommandLine.arguments.contains("--v03-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await ThemeAcceptance(self, path).run() }
        }
        if CommandLine.arguments.contains("--v03-app-flow"), let path = CommandLine.arguments.last {
            Task { @MainActor in await ThemeAcceptance(self, path).runRealAppSupervision() }
        }
        if CommandLine.arguments.contains("--v03-modal-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await ThemeAcceptance(self, path).runOptionalWhitelistAndModalChecks() }
        }
        if CommandLine.arguments.contains("--v03-room-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await ThemeAcceptance(self, path).runRoomUnifiedAndDragChecks(verifyPersistedOnly: false) }
        }
        if CommandLine.arguments.contains("--v03-room-persist-check"), let path = CommandLine.arguments.last {
            Task { @MainActor in await ThemeAcceptance(self, path).runRoomUnifiedAndDragChecks(verifyPersistedOnly: true) }
        }
        if CommandLine.arguments.contains("--v03-grace-verify"), let path = CommandLine.arguments.last {
            Task { @MainActor in await ThemeAcceptance(self, path).runSilentGraceRealMacChecks() }
        }
        if CommandLine.arguments.contains("--v03-theme-persist-check") {
            let expected = CommandLine.arguments.last ?? ""
            let ok = theme.currentID.rawValue == expected
            print(ok ? "PASS theme persisted across restart: \(theme.currentID.rawValue)" : "FAIL expected \(expected), got \(theme.currentID.rawValue)")
            NSApp.terminate(nil)
            exit(ok ? 0 : 1)
        }
        if CommandLine.arguments.contains("--focus-recovery"), let path = CommandLine.arguments.last {
            Task { @MainActor in await FocusRecoveryChecks.run(self, URL(fileURLWithPath: path)) }
        }
        if CommandLine.arguments.contains("--focus-acceptance"), let path = CommandLine.arguments.last {
            Task { @MainActor in await FocusAcceptance(self, path).run() }
        }
        if CommandLine.arguments.contains("--search-reading") {
            Task { @MainActor in await SearchReadingChecks.run(self) }
        }
        if CommandLine.arguments.contains("--search-art"), let path = CommandLine.arguments.last {
            Task { @MainActor in await SearchArtAcceptance.run(self, URL(fileURLWithPath:path)) }
        }
        if CommandLine.arguments.contains("--search-acceptance"), let path = CommandLine.arguments.last {
            Task { @MainActor in await SearchAcceptance.run(self, directory: URL(fileURLWithPath: path)) }
        }
        if CommandLine.arguments.contains("--pointer-fixture") { WindowInputChecks(self).start() }
        if CommandLine.arguments.contains("--switch-fixture"), let path = CommandLine.arguments.last { SwitchChecks(self, path).start() }
        if CommandLine.arguments.contains("--visual-fixture"), let path = CommandLine.arguments.last { VisualChecks(self, path).start() }
        if CommandLine.arguments.contains("--write-fixture") { Acceptance(self).persistence(write: true) }
        if CommandLine.arguments.contains("--verify-fixture") { Acceptance(self).persistence(write: false) }
        if CommandLine.arguments.contains("--acceptance") { Acceptance(self).start() }
        #endif
    }

    func recordTapOutcomeForCollection(_ outcome: TapHandlingOutcome) {
        switch outcome {
        case .reacted(let decision):
            collection.recordBodyTouch(
                zone: decision.zone,
                tier: decision.tier,
                animationID: decision.reaction.clipID,
                intimacyStage: economy.intimacyStage.stage
            )
        case .wakingFromIdle(_, let fromAction, _):
            if fromAction == .dozeStartle {
                collection.recordDozeWakeup()
            }
        case .busyEating, .busyFull, .suppressedByPriority:
            break
        }
    }

    @MainActor private func claimDailyCheckInAndGreet() {
        if economy.claimDailyCheckIn(bonus: 100) {
            overlay.state.showEncourage("叮！今日打卡已完成，看山币 +100～", duration: 5.5)
        }
    }

    @MainActor private func maybePresentDailyHotGreeting() {
        let store = ZhihuHotStore.shared
        guard focus.current == nil else { return }
        if !store.shouldShowDailyGreetingToday {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                MainActor.assumeIsolated { self?.claimDailyCheckInAndGreet() }
            }
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            await store.refresh(force: false)
            guard let self,
                  self.desktopUnlocked,
                  self.focus.current == nil,
                  !self.coStudyVisibleRoom,
                  self.desktop.panel.isVisible else { return }
            guard store.shouldShowDailyGreetingToday, !store.items.isEmpty else {
                self.claimDailyCheckInAndGreet()
                return
            }
            let screenVisible = self.desktop.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            store.markDailyGreetingShownToday()
            self.dailyHotBubble.show(
                items: Array(store.items.prefix(3)),
                anchorFrame: self.desktop.panel.frame,
                screenVisible: screenVisible,
                theme: self.theme,
                topMost: self.prefs.top,
                onStartFocus: { [weak self] in
                    guard let self else { return }
                    self.router.openCreate()
                    self.home()
                },
                onOpenFullList: { [weak self] in
                    guard let self else { return }
                    self.router.section = .hotList
                    self.home()
                },
                onDismissed: { [weak self] in
                    self?.claimDailyCheckInAndGreet()
                }
            )
        }
    }

    @MainActor private func configureCoStudy() {
        coStudy.theme = theme
        overlay.coStudyAnchor = { [weak self] in
            guard let self, self.coStudyVisibleRoom else { return nil }
            return MainActor.assumeIsolated {
                guard let window = self.coStudyWindows.activeRoomWindow else { return nil }
                let seatFraction: CGFloat = self.coStudy.mySeatIndex == 1 ? 0.725 : 0.275
                return (window, seatFraction)
            }
        }
        coStudyWindows.onRoomLayoutChanged = { [weak self] in
            self?.overlay.layout()
        }
        coStudy.openFocus = { [weak self] in
            guard let self else { return }
            if self.focus.current == nil { self.router.openCreate() }
            else { self.router.section = .home }
            self.home()
        }
        coStudy.onRoom = { [weak self] room in
            guard let self else { return }
            if room != nil {
                guard self.desktopUnlocked else { return }
                if !self.coStudyVisibleRoom { self.desktopBeforeRoom = self.desktop.panel.isVisible }
                self.coStudyVisibleRoom = true
                self.show(false)
                self.coStudyWindows.showInvite(nil, desktop: self.desktop.panel, client: self.coStudy)
                self.coStudyWindows.display(room: room, client: self.coStudy)
                self.overlay.layout()
            } else {
                let wasInRoom = self.coStudyVisibleRoom
                self.coStudyWindows.display(room: nil, client: self.coStudy)
                self.coStudyVisibleRoom = false
                if self.desktopUnlocked {
                    self.show(self.desktopBeforeRoom)
                    if wasInRoom {
                        self.home()
                    }
                }
                self.overlay.layout()
            }
        }
        coStudy.onRaiseRoom = { [weak self] in self?.coStudyWindows.raiseRoom() }
        coStudy.onInvite = { [weak self] invite in
            guard let self else { return }
            guard self.desktopUnlocked else { return }
            self.coStudyWindows.showInvite(invite, desktop: self.desktop.panel, client: self.coStudy)
        }
        coStudy.focusSnapshot = { [weak self] in self?.coStudyFocus() ??
            CoStudyFocus(epoch: "00000000-0000-0000-0000-000000000000", phase: "ready", seconds: 0,
                         advancing: false, quality: nil, animation: nil) }
        coStudy.activeTaskNameProvider = { [weak self] in self?.focus.current?.name }
        coStudy.restore()
        if let room = coStudy.room { coStudy.onRoom?(room) }
    }

    private func coStudyFocus() -> CoStudyFocus {
        let ended = coStudySettledRun.flatMap { $0.until > Date() ? $0.run : nil }
        let run = focus.current ?? ended
        if currentProjectionRun != run?.id {
            currentProjectionRun = run?.id
            coStudyEpoch = UUID().uuidString
        }
        return CoStudyFocus.project(run: run, attention: focus.attention, epoch: coStudyEpoch)
    }

    func show(_ yes: Bool) {
        let yes = yes && !coStudyVisibleRoom
        desktop.visible(yes)
        updateBadge()
        heartbeat?.invalidate()
        heartbeat = nil
        if yes {
            _ = search
            autonomy.reset()
            heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                if let app = self {
                    app.autonomy.tick(enabled: app.prefs.autonomy, interactionBusy: app.desktop.view.gestures.held)
                }
            }
        }
    }

    #if DEBUG
    func debugPanel() { panels.open("动画验收", Inspector(app: self)) }
    #endif
}

// Launch Services normally reuses the running bundle. Also serialize direct executable launches.
let instanceLockPath = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.kanshan.pet") + ".focus-v2.lock").path
let instanceLock = open(instanceLockPath, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
if instanceLock < 0 || flock(instanceLock, LOCK_EX | LOCK_NB) != 0 { exit(1) }
let app = NSApplication.shared
let delegate = App()
if Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool == true {
    app.setActivationPolicy(.accessory)
} else {
    app.setActivationPolicy(.regular)
    app.mainMenu = Menus.applicationMenu()
}
app.delegate = delegate
app.run()
