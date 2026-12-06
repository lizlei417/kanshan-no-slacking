import AppKit
import SwiftUI

func clockText(_ value: Double) -> String {
    let n = max(0, Int(ceil(value)))
    return String(format: "%02d:%02d", n / 60, n % 60)
}

func hourMinuteText(_ seconds: Double) -> String {
    let totalMins = max(0, Int(seconds / 60))
    let h = totalMins / 60
    let m = totalMins % 60
    if h > 0 {
        return String(format: "%dh %02dm", h, m)
    }
    return clockText(seconds)
}

// MARK: - Main Navigation Router

enum MainSection: String, CaseIterable, Identifiable {
    case home = "专注首页"
    case create = "新建任务"
    case records = "学习记录"
    case room = "看山小屋"
    case collection = "收集图鉴"
    case friends = "好友列表"
    case hotList = "今日热榜"
    case settings = "设置与主题"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .home: return "focus"
        case .create: return "task"
        case .records: return "stats"
        case .room: return "room"
        case .collection: return "gallery"
        case .friends: return "friends"
        case .hotList: return "lookup"
        case .settings: return "settings"
        }
    }
}

final class MainRouter: ObservableObject {
    @Published var section: MainSection = .home
    @Published var reuseTemplate: FocusRun? = nil
    @Published var confirmModal: ConfirmModalConfig? = nil
    @Published var showShop: Bool = false
    @Published var activePreviewClipID: String? = nil

    func openCreate(reusing template: FocusRun? = nil) {
        reuseTemplate = template
        section = .create
    }

    func presentConfirm(_ config: ConfirmModalConfig) {
        withAnimation(.easeOut(duration: 0.14)) {
            confirmModal = config
        }
    }

    func dismissConfirm() {
        withAnimation(.easeOut(duration: 0.12)) {
            confirmModal = nil
        }
    }
}

// MARK: - Unified Main Panel (6-Theme Sidebar Architecture)

struct FocusHome: View {
    @ObservedObject var model: FocusManager
    @ObservedObject var controls: Controls
    @ObservedObject var router: MainRouter
    let resources: Resources
    var onPreviewCollectionAction: ((CollectionActionEntry) -> GalleryPreviewResult)? = nil
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let p = theme.palette
        ZStack {
            ThemedOuterWindowFrame {
                HStack(spacing: 0) {
                    sidebar(p: p)
                    Rectangle()
                        .fill(p.borderSubtle)
                        .frame(width: 1)
                    ZStack {
                        ThemedCanvasBackground()
                        VStack(spacing: 0) {
                            topBar(p: p)
                            Divider().overlay(p.borderSubtle.opacity(0.6))
                            CoStudyInviteBanner()
                            if router.section == .collection {
                                CollectionGallerySection(
                                    activePreviewClipID: router.activePreviewClipID,
                                    onPreviewAction: { entry in
                                        onPreviewCollectionAction?(entry) ?? .clipMissing
                                    }
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if router.section == .friends {
                                CoStudyFriends()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                ScrollView {
                                    sectionContent(p: p)
                                        .padding(20)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
            }

            if router.showShop {
                KanshanShopOverlay(isPresented: $router.showShop, layoutStore: RoomLayoutStore.shared)
                    .zIndex(40)
            }

            if let modal = router.confirmModal {
                ThemedConfirmModalOverlay(config: modal) {
                    router.dismissConfirm()
                }
                .zIndex(50)
            }
        }
        .frame(minWidth: 720, idealWidth: 940, maxWidth: .infinity, minHeight: 540, idealHeight: 650, maxHeight: .infinity)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("FocusAcceptancePicker"))) { notification in
            if router.section != .create {
                router.section = .create
            }
            _ = notification
        }
        #endif
    }

    private func sidebar(p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Brand Header with original black-and-white Liu Kanshan
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(p.bgCard)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(p.borderDefault, lineWidth: p.isCozySim ? 1.5 : 1)
                        )
                    if let img = theme.petStaticImage("idle") {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 34, height: 34)
                    }
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("看山陪你学")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("macOS 桌宠 V0.7 候选")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textMuted)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)

            // Navigation items
            VStack(spacing: 4) {
                ForEach(MainSection.allCases) { item in
                    let active = router.section == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            router.section = item
                        }
                    } label: {
                        HStack(spacing: 9) {
                            ThemedIcon(
                                name: item.iconName,
                                colorKey: active ? "accent_primary" : "text_secondary",
                                size: 15
                            )
                            Text(item.rawValue)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                            Spacer()
                            if item == .home && model.current != nil {
                                Circle()
                                    .fill(model.attention == .violation ? p.statusUrgent30s : p.statusFocus)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8.5)
                        .background(
                            RoundedRectangle(cornerRadius: p.radiusButton, style: .continuous)
                                .fill(active ? p.bgCard : Color.clear)
                                .shadow(color: active ? p.shadowCardColor : .clear, radius: p.isCozySim ? 0 : 4, x: 0, y: active ? 2 : 0)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: p.radiusButton, style: .continuous)
                                .stroke(active ? (p.isCozySim ? p.woodMid : p.borderDefault) : Color.clear, lineWidth: p.isCozySim ? 1.5 : 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            // Current Theme Quick Card
            Button {
                withAnimation(.easeInOut(duration: 0.14)) {
                    router.section = .settings
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("当前主题")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                        ThemedIcon(name: "theme", colorKey: "accent_primary", size: 12)
                    }
                    Text(theme.currentID.shortName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                        .fill(p.bgCard)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                        .stroke(p.borderSubtle, lineWidth: p.isCozySim ? 1.5 : 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 194)
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                p.bgNav
                if p.isCozySim, let tex = theme.cozyTexture("tex_kraft_peach") {
                    TiledTextureView(image: tex, opacity: 0.2)
                }
            }
        )
    }

    private func topBar(p: ThemePalette) -> some View {
        HStack {
            HStack(spacing: 7) {
                ThemedIcon(name: router.section.iconName, colorKey: "accent_primary", size: 15)
                Text("看山不摸鱼 · \(router.section.rawValue)")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
            }
            Spacer()
            if p.isJournal {
                // Signature subtle washi tape motif pill
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(p.motifColor.opacity(0.75))
                    .frame(width: 44, height: 7)
                Spacer()
            }
            Text("\(theme.currentID.code) · \(theme.currentID.shortName)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(p.bgCard))
                .overlay(Capsule().stroke(p.borderSubtle, lineWidth: 1))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(p.bgPanel.opacity(0.85))
    }

    @ViewBuilder
    private func sectionContent(p: ThemePalette) -> some View {
        switch router.section {
        case .home:
            HomeOverviewSection(model: model, router: router)
        case .create:
            TaskCreationSection(model: model, router: router)
        case .records:
            HistoryContentView(model: model, router: router)
        case .room:
            KanshanRoomView(
                focus: model,
                resources: resources,
                onOpenShop: { router.showShop = true }
            )
        case .hotList:
            ZhihuHotListView(router: router)
        case .settings:
            SettingsContentView(model: controls)
        case .collection, .friends:
            EmptyView()
        }
    }
}

// MARK: - Section 1: Home Overview (Real Local Data Only)

private struct HomeOverviewSection: View {
    @ObservedObject var model: FocusManager
    @ObservedObject var router: MainRouter
    @EnvironmentObject var theme: ThemeManager

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return "早上好，今天也和看山一起专注吧"
        case 11..<14: return "中午好，保持节奏稳稳推进吧"
        case 14..<19: return "下午好，今天也和看山一起专注吧"
        default: return "晚上好，静下心来陪看山学一会儿"
        }
    }

    private var todayRuns: [FocusRun] {
        let cal = Calendar.current
        return model.history.filter { cal.isDateInToday($0.start) }
    }

    private var todayEffective: Double { todayRuns.reduce(0) { $0 + $1.effective } }
    private var todayViolations: Double { todayRuns.reduce(0) { $0 + $1.violations } }
    private var todayEpisodes: Int { todayRuns.reduce(0) { $0 + $1.episodes } }
    private var todayCompletedCount: Int { todayRuns.filter { $0.result == .perfect || $0.result == .success }.count }
    private var todayPerfectCount: Int { todayRuns.filter { $0.result == .perfect }.count }
    private var totalEffective: Double { model.history.reduce(0) { $0 + $1.effective } }
    private var totalCompletedCount: Int { model.history.filter { $0.result == .perfect || $0.result == .success }.count }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 16) {
            if let r = model.current {
                activeTaskHero(run: r, p: p)
            } else {
                idleHero(p: p)
            }

            // 3 Real Local Stat Cards (strictly derived from FocusManager.history)
            HStack(spacing: 12) {
                statCard(
                    title: "今日有效专注",
                    value: hourMinuteText(todayEffective),
                    sub: "已完成 \(todayCompletedCount) 轮 · \(todayPerfectCount) 轮完美",
                    icon: "timer",
                    p: p
                )
                statCard(
                    title: "累计有效专注",
                    value: hourMinuteText(totalEffective),
                    sub: "共完成 \(totalCompletedCount) 轮 · 记录 \(model.history.count) 条",
                    icon: "achievement",
                    p: p
                )
                statCard(
                    title: "今日累计分心",
                    value: clockText(todayViolations),
                    sub: "今日分心 \(todayEpisodes) 次 · 独立记录不减少",
                    icon: "distraction",
                    p: p
                )
            }

            // Recent Real Tasks Card
            ThemedCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("最近学习记录")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        if !model.history.isEmpty {
                            Button {
                                router.section = .records
                            } label: {
                                Text("查看全部 →")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(p.accentPrimary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if model.history.isEmpty {
                        HStack(alignment: .center, spacing: 14) {
                            if let img = theme.rewardImage("illus_empty_tasks") {
                                Image(nsImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 54, height: 54)
                            }
                            Text("还没有专注记录")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(Array(model.history.prefix(4))) { run in
                                recentRow(run: run, p: p)
                            }
                        }
                    }
                }
            }
        }
    }

    private func idleHero(p: ThemePalette) -> some View {
        ThemedCard(
            accentTint: p.isCozySim ? p.clothSage.opacity(0.45) : p.bgCard,
            borderColor: p.isCozySim ? p.borderDefault : p.borderDefault,
            padding: 16
        ) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ThemedBadge(
                            text: "随时准备陪你学习",
                            iconName: "focus",
                            fg: p.statusFocus,
                            bg: p.statusFocusSoft,
                            iconColorKey: "status_focus"
                        )
                        Text("本地零费用监督")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.textMuted)
                    }
                    Text(greeting)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    HStack(spacing: 10) {
                        Button {
                            router.openCreate()
                        } label: {
                            HStack(spacing: 6) {
                                ThemedIcon(name: "start", colorKey: "text_on_accent", size: 13)
                                Text("创建专注任务")
                            }
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .primary))

                        Button {
                            router.section = .records
                        } label: {
                            HStack(spacing: 6) {
                                ThemedIcon(name: "history", colorKey: "text_primary", size: 13)
                                Text("学习记录")
                            }
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .secondary))
                    }
                    .padding(.top, 2)
                }

                Spacer(minLength: 8)

                // Original B&W Liu Kanshan (never tinted)
                if let img = theme.petStaticImage("reading") {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 96, height: 96)
                }
            }
        }
    }

    private func activeTaskHero(run r: FocusRun, p: ThemePalette) -> some View {
        let petState: String = {
            if model.attention == .violation { return r.stage >= 5 ? "alarm" : "remind" }
            if model.attention == .study && r.debt > 0 { return "refocus" }
            return "reading"
        }()

        return ThemedCard(
            accentTint: p.isCozySim ? p.clothCream : p.bgCard,
            borderColor: model.attention == .violation ? p.statusWarning : p.accentMedium,
            padding: 18
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            ThemedBadge(
                                text: model.awaitingRecovery ? "等待恢复监督" : model.status,
                                iconName: model.attention == .violation ? "distraction" : "focus",
                                fg: model.attention == .violation ? p.statusWarning : p.statusFocus,
                                bg: model.attention == .violation ? p.statusWarningSoft : p.statusFocusSoft
                            )
                            Text(r.isUnmonitored ? r.effectiveSupervisionLabel : "\(r.effectiveSupervisionLabel) · 容忍 \(Int(r.limit / 60)) 分钟")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.textMuted)
                        }
                        Text(r.name)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        if !r.isUnmonitored {
                            Text("累计分心 \(clockText(r.violations))（\(r.episodes) 次）· 资料查阅已用 \(clockText(r.research)) · 剩余查阅额度 \(clockText(r.quota))")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(p.textSecondary)
                        }
                        if r.aiSemanticJudge {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(p.accentPrimary)
                                if let decision = model.activeSemanticDecision {
                                    Text(decision.verdict == .study
                                        ? "AI 语义放行：\(decision.reason)"
                                        : "AI 识别分心：\(decision.reason)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(decision.verdict == .study ? p.statusFocus : p.statusWarning)
                                        .lineLimit(1)
                                } else {
                                    Text("AI 语义防摸鱼已开启，自动识别 Chrome 网页是否与任务相关")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(p.textMuted)
                                        .lineLimit(1)
                                }
                            }
                        } else {
                            Text("当前为无白名单纯专注计时模式，切换任意应用或网页均不累积分心。")
                                .font(.system(size: 12))
                                .foregroundStyle(p.textSecondary)
                        }
                    }
                    Spacer()
                    if let img = theme.petStaticImage(petState) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 82, height: 82)
                    }
                }

                FocusFloatingTimerView(model: model, embeddedInMainPanel: true)

                HStack(spacing: 10) {
                    if !model.awaitingRecovery && model.attention == .violation {
                        Button("返回学习") { model.goBack() }
                            .buttonStyle(ThemedButtonStyle(kind: .primary))
                    }
                    Spacer()
                    Button("提前结束任务") {
                        router.presentConfirm(
                            ConfirmModalConfig(
                                title: "提前结束本次任务？",
                                message: "结束前已完成的专注时间会被保存进学习记录。",
                                petState: "comfort",
                                cancelTitle: "继续专注",
                                confirmTitle: "结束任务",
                                confirmKind: .danger,
                                onConfirm: { model.endEarly() }
                            )
                        )
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .danger, compact: true))
                }
            }
        }
    }

    private func statCard(title: String, value: String, sub: String, icon: String, p: ThemePalette) -> some View {
        ThemedCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    ThemedIcon(name: icon, colorKey: "accent_primary", size: 14)
                }
                Text(value)
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.textPrimary)
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recentRow(run: FocusRun, p: ThemePalette) -> some View {
        let outcome = run.result ?? .early
        let (badgeFG, badgeBG): (Color, Color) = {
            switch outcome {
            case .perfect: return (p.statusPerfect, p.statusFocusSoft)
            case .success: return (p.statusSuccess, p.statusFocusSoft)
            case .failed: return (p.statusWarning, p.statusWarningSoft)
            case .early: return (p.statusPaused, p.bgCardSubtle)
            }
        }()

        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(badgeFG)
                .frame(width: 3.5, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                Text("\(Int(run.duration / 60)) 分钟 · \(run.effectiveSupervisionLabel) · 有效 \(clockText(run.effective))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            ThemedBadge(text: outcome.rawValue, fg: badgeFG, bg: badgeBG)
            if model.current == nil {
                Button("复用") {
                    router.openCreate(reusing: run)
                }
                .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                .fill(p.bgCardSubtle.opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                .stroke(p.borderSubtle, lineWidth: 1)
        )
    }
}

// MARK: - Reactive Chrome Tab Picker Model & Popover View

final class ChromeTabPickerModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case notRunning
        case permissionDenied
        case failed(String)
    }

    @Published private(set) var tabs: [ChromeTabItem] = []
    @Published private(set) var state: LoadState = .idle
    @Published private(set) var isRefreshing: Bool = false
    @Published var search: String = ""
    @Published var pickedIDs: Set<String> = []

    static var debugActiveModel: ChromeTabPickerModel? = nil

    private var requestGeneration: Int = 0

    var hasCachedTabs: Bool { !tabs.isEmpty }

    var distinctWindowCount: Int {
        Set(tabs.map(\.windowIndex)).count
    }

    var filteredTabs: [ChromeTabItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tabs }
        return tabs.filter { ($0.title + " " + $0.url).localizedCaseInsensitiveContains(q) }
    }

    func openAndRefresh(resetSelection: Bool = true) {
        if resetSelection {
            search = ""
            pickedIDs.removeAll()
        }
        refresh()
    }

    func refresh() {
        requestGeneration += 1
        let gen = requestGeneration
        isRefreshing = true
        if tabs.isEmpty {
            state = .loading
        }

        ChromeReader.fetchTabsAsync { [weak self] result in
            guard let self, gen == self.requestGeneration else { return }
            self.isRefreshing = false
            switch result {
            case .success(let fetched):
                self.tabs = fetched
                let validIDs = Set(fetched.map(\.id))
                self.pickedIDs = self.pickedIDs.intersection(validIDs)
                self.state = .loaded
            case .failure(let err):
                self.tabs = []
                self.pickedIDs.removeAll()
                switch err {
                case .notRunning:
                    self.state = .notRunning
                case .permissionDenied:
                    self.state = .permissionDenied
                case .scriptFailed(_, let detail):
                    self.state = .failed(detail)
                }
            }
        }
    }

    func toggle(_ id: String) {
        if pickedIDs.contains(id) {
            pickedIDs.remove(id)
        } else {
            pickedIDs.insert(id)
        }
    }

    func selectedTabs() -> [ChromeTabItem] {
        tabs.filter { pickedIDs.contains($0.id) }
    }
}

private struct ChromeTabPickerPopoverView: View {
    @ObservedObject var picker: ChromeTabPickerModel
    @EnvironmentObject var theme: ThemeManager
    let exact: Bool
    let onAddSelected: ([ChromeTabItem]) -> Void

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ThemedTextField(placeholder: "搜索 Chrome 标签标题或网址", text: $picker.search, iconName: "lookup")
                Button {
                    picker.refresh()
                } label: {
                    HStack(spacing: 4) {
                        if picker.isRefreshing {
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text("刷新")
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                .disabled(picker.isRefreshing)
            }

            if picker.isRefreshing && !picker.tabs.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在刷新 Chrome 网页…")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }

            contentArea(p: p)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(p.borderSubtle.opacity(0.75))

            HStack {
                Text(footerSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Button("添加所选网页") {
                    onAddSelected(picker.selectedTabs())
                }
                .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                .disabled(picker.pickedIDs.isEmpty)
            }
        }
        .onAppear {
            #if DEBUG
            ChromeTabPickerModel.debugActiveModel = picker
            #endif
            if picker.state == .idle && !picker.isRefreshing {
                picker.refresh()
            }
        }
        .padding(14)
        .frame(width: 430, height: 376)
        .background(p.bgPanel)
    }

    private var footerSummary: String {
        if picker.state == .loading && picker.tabs.isEmpty {
            return "正在读取 Chrome 网页…"
        }
        if picker.tabs.isEmpty {
            return "暂无可选标签"
        }
        let winNote = picker.distinctWindowCount > 1 ? "（\(picker.distinctWindowCount) 个窗口共 \(picker.tabs.count) 项）" : "（共 \(picker.tabs.count) 项）"
        return "已勾选 \(picker.pickedIDs.count) 个标签 \(winNote)"
    }

    @ViewBuilder
    private func contentArea(p: ThemePalette) -> some View {
        switch picker.state {
        case .idle where picker.tabs.isEmpty, .loading where picker.tabs.isEmpty:
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在读取 Chrome 网页…")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text("读取完成后将自动展示当前全部已打开标签页")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .notRunning:
            statusStateCard(
                icon: "website",
                title: "Chrome 尚未启动",
                detail: "请先打开 Google Chrome 并访问任意网页，然后点击下方重新读取。",
                primaryTitle: "重新读取",
                primaryAction: { picker.refresh() },
                secondaryTitle: nil,
                secondaryAction: nil,
                p: p
            )

        case .permissionDenied:
            statusStateCard(
                icon: "whitelist",
                title: "未获得 Chrome 读取权限",
                detail: "请在「系统设置 → 隐私与安全性 → 自动化」中允许看山不摸鱼控制 Google Chrome。",
                primaryTitle: "打开系统设置",
                primaryAction: {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                },
                secondaryTitle: "重新读取",
                secondaryAction: { picker.refresh() },
                p: p
            )

        case .failed(let message):
            statusStateCard(
                icon: "distraction",
                title: "读取 Chrome 网页失败",
                detail: message,
                primaryTitle: "重新读取",
                primaryAction: { picker.refresh() },
                secondaryTitle: nil,
                secondaryAction: nil,
                p: p
            )

        case .idle, .loaded, .loading:
            if picker.tabs.isEmpty {
                statusStateCard(
                    icon: "website",
                    title: "Chrome 中暂无可选网页",
                    detail: "当前没有可加入白名单的 HTTP/HTTPS 网页（新标签页与设置页不计入）。打开网页后点击重新读取。",
                    primaryTitle: "重新读取",
                    primaryAction: { picker.refresh() },
                    secondaryTitle: nil,
                    secondaryAction: nil,
                    p: p
                )
            } else {
                let filtered = picker.filteredTabs
                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        ThemedIcon(name: "lookup", colorKey: "text_muted", size: 22)
                        Text("没有匹配的网页")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text("换个关键词试试，或清空搜索条件查看全部 \(picker.tabs.count) 个标签。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let showWindowBadge = picker.distinctWindowCount > 1
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(filtered) { tab in
                                let isPicked = picker.pickedIDs.contains(tab.id)
                                Button {
                                    picker.toggle(tab.id)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: isPicked ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(isPicked ? p.accentPrimary : p.textMuted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(tab.title.isEmpty ? (URL(string: tab.url)?.host ?? "网页") : tab.title)
                                                    .font(.system(size: 12.5, weight: isPicked ? .semibold : .medium))
                                                    .foregroundStyle(p.textPrimary)
                                                    .lineLimit(1)
                                                if showWindowBadge {
                                                    Text("窗口 \(tab.windowIndex)")
                                                        .font(.system(size: 9.5, weight: .medium))
                                                        .foregroundStyle(p.textMuted)
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(Capsule().fill(p.bgCardSubtle))
                                                }
                                            }
                                            Text(tab.url)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(p.textMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(isPicked ? p.accentSoft.opacity(0.65) : Color.clear))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func statusStateCard(
        icon: String,
        title: String,
        detail: String,
        primaryTitle: String,
        primaryAction: @escaping () -> Void,
        secondaryTitle: String?,
        secondaryAction: (() -> Void)?,
        p: ThemePalette
    ) -> some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(p.isCozySim ? p.slotBg : p.bgCardSubtle)
                    .frame(width: 44, height: 44)
                ThemedIcon(name: icon, colorKey: "accent_primary", size: 20)
            }
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(p.textPrimary)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)

            HStack(spacing: 8) {
                if let secondaryTitle, let secondaryAction {
                    Button(secondaryTitle, action: secondaryAction)
                        .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                }
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: p.radiusCard).fill(p.bgCardSubtle.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: p.radiusCard).stroke(p.borderSubtle, lineWidth: 1))
    }
}

// MARK: - Section 2: Task Creation View (Real Installed Apps & Live Chrome Tabs)

struct TaskCreationSection: View {
    @ObservedObject var model: FocusManager
    @ObservedObject var router: MainRouter
    @EnvironmentObject var theme: ThemeManager
    @StateObject private var chromePicker = ChromeTabPickerModel()

    @State private var name = ""
    @State private var custom = "30"
    @State private var duration = 25
    @State private var limit = 3
    @State private var mode = FocusMode.both
    @State private var research = true
    @State private var auto = false
    @State private var semanticAI = true
    @State private var appPicker = false
    @State private var tabPicker = false
    @State private var exact = false
    @State private var apps: [LocalApp] = []
    @State private var selected = Set<String>()
    @State private var rules = Set<SiteRule>()
    @State private var search = ""
    @State private var input = ""
    @State private var error = ""
    @State private var showAdvancedOptions = false

    private var modeTooltip: String {
        switch mode {
        case .apps:
            return "仅监测前台本机应用，白名单软件内可自由使用。"
        case .sites:
            return "在 Chrome 中检查活动网页；使用其他应用时自动暂停计时与回收。"
        case .both:
            return "同时监督应用与 Chrome 网页；Chrome 加入应用白名单不会绕过网站检查。"
        }
    }

    private var advancedSummary: String {
        var parts = ["容忍 \(limit) 分钟"]
        if mode != .apps {
            parts.append(research ? "允许查阅" : "禁止查阅")
        }
        if auto {
            parts.append("自动切回开")
        }
        return parts.joined(separator: " · ")
    }

    private func infoTip(_ text: String, p: ThemePalette) -> some View {
        Image(systemName: "info.circle")
            .font(.system(size: 11.5))
            .foregroundStyle(p.textMuted)
            .help(text)
    }

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 14) {
            if model.current != nil {
                ThemedCard(padding: 18) {
                    HStack(spacing: 14) {
                        ThemedIcon(name: "focus", colorKey: "status_focus", size: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("当前已有进行中的专注任务")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                            Text("请先完成或结束当前任务，再创建新的专注计划。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Button("查看当前任务") { router.section = .home }
                            .buttonStyle(ThemedButtonStyle(kind: .primary))
                    }
                }
            } else {
                // Card 1: Core Task Settings (Highest Priority — Clean & Spacious)
                ThemedCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 16) {
                        // 1. Task Name
                        VStack(alignment: .leading, spacing: 7) {
                            Text("任务名称")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                            ThemedTextField(placeholder: "例如：整理课堂笔记、阅读论文、编写代码…", text: $name, iconName: "study")
                        }

                        // 2. Focus Duration
                        HStack(alignment: .center) {
                            HStack(spacing: 5) {
                                Text("专注时长")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(p.textPrimary)
                                Text("分钟")
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.textMuted)
                            }
                            Spacer()
                            ThemedSegmentedPicker(
                                options: [25, 45, 60, 90, 120, 0],
                                selection: $duration,
                                label: { $0 == 0 ? "自定义" : "\($0)" },
                                compact: true
                            )
                        }
                        if duration == 0 {
                            ThemedTextField(
                                placeholder: "输入 \(FocusRun.minutes.lowerBound)–\(FocusRun.minutes.upperBound) 分钟",
                                text: $custom,
                                iconName: "timer"
                            )
                        }

                        // 3. Supervision Mode (with lightweight tooltip instead of bulky banner)
                        HStack(alignment: .center) {
                            HStack(spacing: 5) {
                                Text("监督方式")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(p.textPrimary)
                                infoTip(modeTooltip, p: p)
                            }
                            Spacer()
                            ThemedSegmentedPicker(
                                options: FocusMode.allCases,
                                selection: $mode,
                                label: { $0.rawValue },
                                compact: true
                            )
                        }

                        Divider().overlay(p.borderSubtle.opacity(0.85))

                        // 4. Whitelist Configuration (Apps & Chrome Websites)
                        VStack(alignment: .leading, spacing: 13) {
                            if mode != .sites {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        HStack(spacing: 5) {
                                            Text("应用白名单")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                            Text("可选")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(p.textMuted)
                                        }
                                        Spacer()
                                        Button {
                                            search = ""
                                            if apps.isEmpty { apps = LocalApp.load() }
                                            appPicker = true
                                        } label: {
                                            HStack(spacing: 5) {
                                                ThemedIcon(name: "app", colorKey: "text_primary", size: 13)
                                                Text(selected.isEmpty ? "选择本机应用" : "已选 \(selected.count) 个应用")
                                            }
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                                        .popover(isPresented: $appPicker) { appList(p: p) }
                                    }

                                    if !selected.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 6) {
                                                ForEach(selected.sorted(), id: \.self) { id in
                                                    let match = apps.first { $0.id == id }
                                                    Button {
                                                        selected.remove(id)
                                                    } label: {
                                                        HStack(spacing: 5) {
                                                            if let icon = match?.icon {
                                                                Image(nsImage: icon)
                                                                    .resizable()
                                                                    .frame(width: 14, height: 14)
                                                            }
                                                            Text(match?.name ?? id)
                                                                .font(.system(size: 11.5, weight: .medium))
                                                            Text("×")
                                                                .font(.system(size: 12, weight: .bold))
                                                                .foregroundStyle(p.textMuted)
                                                        }
                                                        .foregroundStyle(p.textPrimary)
                                                        .padding(.horizontal, 9)
                                                        .padding(.vertical, 4.5)
                                                        .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.accentSoft))
                                                        .overlay(RoundedRectangle(cornerRadius: p.radiusTag).stroke(p.borderDefault, lineWidth: 1))
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            if mode != .apps {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        HStack(spacing: 5) {
                                            Text("Chrome 网站白名单")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                            Text("可选")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(p.textMuted)
                                            infoTip("支持域名或完整链接；联合模式下仅允许白名单网页。", p: p)
                                        }
                                        Spacer()
                                        ThemedSegmentedPicker(
                                            options: [false, true],
                                            selection: $exact,
                                            label: { $0 ? "指定页面" : "整个网站" },
                                            compact: true
                                        )
                                    }

                                    HStack(spacing: 8) {
                                        ThemedTextField(placeholder: "输入域名或网址（如 zhihu.com）", text: $input, iconName: "website")
                                        Button("添加") {
                                            if let site = SiteRule(input, exact: exact) {
                                                rules.insert(site)
                                                input = ""
                                                error = ""
                                            } else {
                                                error = "请输入有效 HTTP 或 HTTPS 地址。"
                                            }
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))

                                        Button {
                                            openTabPicker()
                                        } label: {
                                            HStack(spacing: 4) {
                                                ThemedIcon(name: "website", colorKey: "text_primary", size: 12)
                                                Text("从 Chrome 选择")
                                            }
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                                        .popover(isPresented: $tabPicker, arrowEdge: .bottom) {
                                            ChromeTabPickerPopoverView(
                                                picker: chromePicker,
                                                exact: exact,
                                                onAddSelected: { selectedTabs in
                                                    for tab in selectedTabs {
                                                        if let rule = SiteRule(tab.url, exact: exact) {
                                                            rules.insert(rule)
                                                        }
                                                    }
                                                    tabPicker = false
                                                }
                                            )
                                            .environmentObject(theme)
                                        }
                                    }

                                    if !rules.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 6) {
                                                ForEach(Array(rules).sorted { $0.host < $1.host }, id: \.self) { site in
                                                    Button {
                                                        rules.remove(site)
                                                    } label: {
                                                        HStack(spacing: 5) {
                                                            ThemedIcon(name: "website", colorKey: "accent_primary", size: 12)
                                                            Text(site.page ?? site.host)
                                                                .font(.system(size: 11.5, weight: .medium))
                                                                .lineLimit(1)
                                                            Text("· \(site.rangeLabel)")
                                                                .font(.system(size: 10))
                                                                .foregroundStyle(p.textMuted)
                                                            Text("×")
                                                                .font(.system(size: 12, weight: .bold))
                                                                .foregroundStyle(p.textMuted)
                                                        }
                                                        .foregroundStyle(p.textPrimary)
                                                        .padding(.horizontal, 9)
                                                        .padding(.vertical, 4.5)
                                                        .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.accentSoft))
                                                        .overlay(RoundedRectangle(cornerRadius: p.radiusTag).stroke(p.borderDefault, lineWidth: 1))
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                        }
                                    }

                                    // AI Semantic Anti-Slacking Switch
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Image(systemName: "sparkles")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(p.accentPrimary)
                                                Text("AI 语义防摸鱼")
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(p.textPrimary)
                                                Text("智能识别")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(p.accentPrimary)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1.5)
                                                    .background(Capsule().fill(p.accentSoft))
                                            }
                                            Text("读取 Chrome 网页标题，自动放行 B站/知乎等平台的学习内容，识别摸鱼则温和提醒（断网自动回退白名单）。")
                                                .font(.system(size: 11))
                                                .foregroundStyle(p.textMuted)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 8)
                                        ThemedSwitch(isOn: $semanticAI)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                                            .fill(semanticAI ? p.accentSoft.opacity(0.45) : p.bgCard.opacity(0.65))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                                            .stroke(semanticAI ? p.accentMedium.opacity(0.55) : p.borderSubtle, lineWidth: 1)
                                    )
                                }
                            }
                        }
                    }
                }

                // Card 2: Collapsible Secondary / Auxiliary Settings (Low Visual Weight, Collapsed by Default)
                ThemedCard(subtle: true, padding: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showAdvancedOptions.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                ThemedIcon(name: "settings", colorKey: "text_secondary", size: 13)
                                Text("辅助监督设置")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                Text(advancedSummary)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(1)
                                Spacer()
                                HStack(spacing: 4) {
                                    Text(showAdvancedOptions ? "收起" : "展开")
                                        .font(.system(size: 11, weight: .medium))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .rotationEffect(.degrees(showAdvancedOptions ? 90 : 0))
                                }
                                .foregroundStyle(p.textSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showAdvancedOptions {
                            Divider().overlay(p.borderSubtle)

                            HStack {
                                HStack(spacing: 5) {
                                    Text("分心容忍上限")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                    infoTip("默认 3 分钟，最高 5 分钟；回到学习后按 1:1 逐秒回收分心值。", p: p)
                                }
                                Spacer()
                                ThemedSegmentedPicker(
                                    options: [1, 2, 3, 5],
                                    selection: $limit,
                                    label: { "\($0) 分钟" },
                                    compact: true
                                )
                            }

                            if mode != .apps {
                                Divider().overlay(p.borderSubtle.opacity(0.65))
                                HStack {
                                    HStack(spacing: 5) {
                                        Text("允许临时搜索与资料查阅")
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(p.textPrimary)
                                        infoTip("单次最多 2 分钟，60 分钟任务累计额度 5 分钟，查阅期间冻结分心值。", p: p)
                                    }
                                    Spacer()
                                    ThemedSwitch(isOn: $research)
                                }
                            }

                            Divider().overlay(p.borderSubtle.opacity(0.65))
                            HStack {
                                HStack(spacing: 5) {
                                    Text("紧急时自动切回学习软件")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                    infoTip("默认关闭；无系统权限或原标签已关闭时自动降级为醒目提醒。", p: p)
                                }
                                Spacer()
                                ThemedSwitch(isOn: $auto)
                            }
                        }
                    }
                }

                if !error.isEmpty {
                    Text(error)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.statusUrgent30s)
                }
                if !model.message.isEmpty {
                    Text(model.message)
                        .font(.system(size: 12))
                        .foregroundStyle(p.textSecondary)
                }

                // Prominent Primary Action Footer
                HStack(alignment: .center, spacing: 12) {
                    if let img = theme.petStaticImage("reading") {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 34, height: 34)
                    }
                    Text("不填白名单也可直接开始纯专注计时")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Button {
                        start()
                    } label: {
                        HStack(spacing: 7) {
                            ThemedIcon(name: "start", colorKey: "text_on_accent", size: 14)
                            Text("开始专注")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .primary))
                }
                .padding(.top, 2)
            }
        }
        .onAppear {
            #if DEBUG
            ChromeTabPickerModel.debugActiveModel = chromePicker
            #endif
            if apps.isEmpty {
                DispatchQueue.global(qos: .userInitiated).async {
                    let loaded = LocalApp.load()
                    DispatchQueue.main.async { self.apps = loaded }
                }
            }
            applyReuseTemplateIfNeeded()
        }
        .onChange(of: router.reuseTemplate?.id) { _ in
            applyReuseTemplateIfNeeded()
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("FocusAcceptancePicker"))) { notification in
            if let url = notification.object as? URL,
               let site = SiteRule(url.absoluteString, exact: false)
            {
                name = "阅读资料 · 实机验收"
                duration = CommandLine.arguments.contains("--focus-demo") ? 0 : 25
                custom = "1"
                limit = 1
                mode = .both
                selected = [ChromeReader.id]
                rules = [site]
            } else if notification.object as? String == "submit" {
                start()
            } else if notification.object as? String == "apps" {
                apps = LocalApp.load()
                search = ""
                appPicker = true
            } else if notification.object as? String == "tabs" {
                openTabPicker()
                chromePicker.search = "127.0.0.1"
            } else if notification.object as? String == "tabsLive" {
                openTabPicker()
            } else if notification.object as? String == "tabsRefresh" {
                chromePicker.refresh()
            } else if let query = (notification.object as? [String: Any])?["tabsSearch"] as? String {
                chromePicker.search = query
            } else if notification.object as? String == "tabsSelectFirstAndAdd" {
                if let first = chromePicker.filteredTabs.first {
                    chromePicker.toggle(first.id)
                    if let rule = SiteRule(first.url, exact: exact) {
                        rules.insert(rule)
                    }
                    tabPicker = false
                }
            } else if notification.object as? String == "expandAdvanced" {
                showAdvancedOptions = true
            } else if notification.object as? String == "collapseAdvanced" {
                showAdvancedOptions = false
            } else {
                appPicker = false
                tabPicker = false
            }
        }
        #endif
    }

    private func applyReuseTemplateIfNeeded() {
        guard let tpl = router.reuseTemplate else { return }
        name = tpl.name
        let mins = Int(tpl.duration / 60)
        if [25, 45, 60, 90, 120].contains(mins) {
            duration = mins
        } else {
            duration = 0
            custom = String(max(1, mins))
        }
        let lim = Int(tpl.limit / 60)
        limit = [1, 2, 3, 5].contains(lim) ? lim : 3
        mode = tpl.mode
        selected = tpl.apps
        rules = tpl.sites
        research = tpl.researchAllowed
        auto = tpl.autoReturn
        semanticAI = tpl.aiSemanticJudge
        router.reuseTemplate = nil
    }

    private func appList(p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ThemedTextField(placeholder: "搜索本机应用", text: $search, iconName: "lookup")
                Button("刷新") { apps = LocalApp.load() }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
            }
            ScrollView {
                LazyVStack(spacing: 4) {
                    let filtered = apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                    ForEach(filtered) { app in
                        let isSelected = selected.contains(app.id)
                        Button {
                            if isSelected { selected.remove(app.id) } else { selected.insert(app.id) }
                        } label: {
                            HStack(spacing: 9) {
                                Image(nsImage: app.icon)
                                    .resizable()
                                    .frame(width: 22, height: 22)
                                Text(app.name)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(p.textPrimary)
                                    .help(app.id)
                                Spacer()
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? p.accentPrimary : p.textMuted)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(isSelected ? p.accentSoft.opacity(0.65) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Text("已选 \(selected.count) 个应用")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Button("完成") { appPicker = false }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
            }
        }
        .padding(14)
        .frame(width: 340, height: 360)
        .background(p.bgPanel)
    }

    private func openTabPicker() {
        error = ""
        tabPicker = true
        chromePicker.openAndRefresh(resetSelection: true)
    }

    private func start() {
        guard model.current == nil else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let minutes = duration == 0 ? Int(custom) ?? 0 : duration
        guard !trimmedName.isEmpty, FocusRun.minutes.contains(minutes) else {
            error = "请填写任务名称和有效的专注时长（\(FocusRun.minutes.lowerBound)–\(FocusRun.minutes.upperBound) 分钟）。"
            return
        }
        error = ""

        let effectiveApps: Set<String> = mode == .sites ? [] : selected
        let effectiveSites: Set<SiteRule> = mode == .apps ? [] : rules
        let effectiveSemanticAI = mode != .apps && semanticAI
        let hasApps = !effectiveApps.isEmpty
        let hasSites = !effectiveSites.isEmpty
        let hasSiteSupervision = hasSites || effectiveSemanticAI

        let launchRun = {
            guard model.current == nil else { return }
            model.start(
                FocusRun(
                    name: trimmedName,
                    duration: Double(minutes * 60),
                    limit: Double(limit * 60),
                    mode: mode,
                    apps: effectiveApps,
                    sites: effectiveSites,
                    researchAllowed: research,
                    autoReturn: auto,
                    aiSemanticJudge: effectiveSemanticAI
                )
            )
            if model.current != nil {
                router.section = .home
            }
        }

        // Case 1: Completely no whitelist & no AI semantic supervision -> secondary confirmation modal
        if !hasApps && !hasSiteSupervision {
            router.presentConfirm(
                ConfirmModalConfig(
                    title: "不设置白名单吗？",
                    message: "本次将仅进行专注计时，看山依然会陪着你学习哦～",
                    petState: "curious",
                    cancelTitle: "返回设置",
                    confirmTitle: "直接开始",
                    confirmKind: .primary,
                    onConfirm: launchRun
                )
            )
            return
        }

        // Case 2: Joint mode ("应用＋网站") with only ONE supervision dimension filled -> lightweight confirmation modal
        if mode == .both && (!hasApps || !hasSiteSupervision) {
            if hasApps && !hasSiteSupervision {
                router.presentConfirm(
                    ConfirmModalConfig(
                        title: "仅监督已选应用吗？",
                        message: "当前未设置网站白名单或 AI 语义防摸鱼，本次将仅对已选本机应用进行监督，不限制网页访问。",
                        petState: "checklist",
                        cancelTitle: "返回设置",
                        confirmTitle: "继续开始",
                        confirmKind: .primary,
                        onConfirm: launchRun
                    )
                )
            } else {
                router.presentConfirm(
                    ConfirmModalConfig(
                        title: effectiveSemanticAI && !hasSites ? "开启 Chrome AI 语义监督吗？" : "仅监督已选网站吗？",
                        message: effectiveSemanticAI && !hasSites
                            ? "当前未选本机应用，本次将通过 AI 语义识别 Chrome 网页是学习还是摸鱼，使用其他应用时自动暂停计时。"
                            : "当前未设置应用白名单，本次将仅对 Chrome 网站进行监督，使用其他应用时自动暂停计时。",
                        petState: "checklist",
                        cancelTitle: "返回设置",
                        confirmTitle: "继续开始",
                        confirmKind: .primary,
                        onConfirm: launchRun
                    )
                )
            }
            return
        }

        // Case 3: Required whitelist for the selected mode is filled -> start directly
        launchRun()
    }
}

// MARK: - Section 3: Learning Records & Real Local Statistics

struct HistoryContentView: View {
    @ObservedObject var model: FocusManager
    var router: MainRouter? = nil
    @EnvironmentObject var theme: ThemeManager

    enum PeriodFilter: String, CaseIterable {
        case week = "本周"
        case month = "本月"
        case all = "全部"
    }

    @State private var filter: PeriodFilter = .all
    @State private var selectedItem: FocusRun? = nil
    @State private var deletingID: UUID? = nil

    private var filteredHistory: [FocusRun] {
        let cal = Calendar.current
        let now = Date()
        switch filter {
        case .week:
            guard let start = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: now)) else { return model.history }
            return model.history.filter { $0.start >= start }
        case .month:
            guard let start = cal.date(byAdding: .day, value: -29, to: cal.startOfDay(for: now)) else { return model.history }
            return model.history.filter { $0.start >= start }
        case .all:
            return model.history
        }
    }

    private var last7Days: [(label: String, minutes: Double)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]
        return (0..<7).reversed().map { offset in
            let day = cal.date(byAdding: .day, value: -offset, to: today)!
            let w = cal.component(.weekday, from: day)
            let label = offset == 0 ? "今天" : "周\(weekdaySymbols[max(0, min(6, w - 1))])"
            let mins = model.history
                .filter { cal.isDate($0.start, inSameDayAs: day) }
                .reduce(0.0) { $0 + $1.effective / 60.0 }
            return (label, mins)
        }
    }

    var body: some View {
        let p = theme.palette
        let items = filteredHistory
        let totalEff = items.reduce(0.0) { $0 + $1.effective }
        let completed = items.filter { $0.result == .perfect || $0.result == .success }.count
        let perfect = items.filter { $0.result == .perfect }.count
        let totalViol = items.reduce(0.0) { $0 + $1.violations }

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("学习记录与统计")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("基于本机真实专注账本统计 · 支持查看详情与删除")
                        .font(.system(size: 12))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
                ThemedSegmentedPicker(
                    options: PeriodFilter.allCases,
                    selection: $filter,
                    label: { $0.rawValue },
                    compact: true
                )
            }

            HStack(spacing: 12) {
                summaryBox("累计有效专注", hourMinuteText(totalEff), "筛选区间共 \(items.count) 条", p: p)
                summaryBox("完成 / 完美轮次", "\(completed) 轮", "其中 \(perfect) 轮完美专注", p: p)
                summaryBox("累计分心时长", clockText(totalViol), "独立统计，不随回收减少", p: p)
            }

            if model.history.isEmpty {
                ThemedCard(padding: 24) {
                    HStack(spacing: 16) {
                        if let img = theme.rewardImage("illus_empty_records") {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 82, height: 82)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("完成第一次专注后，在这里查看学习记录")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Text("每次任务的有效时长、分心次数、最高分心与资料查阅都会如实保存在本地。")
                                .font(.system(size: 12))
                                .foregroundStyle(p.textSecondary)
                            if let router {
                                Button("去创建任务") { router.openCreate() }
                                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                                    .padding(.top, 4)
                            }
                        }
                        Spacer()
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    // Left: Real 7-day focus trend chart
                    ThemedCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                ThemedIcon(name: "stats", colorKey: "accent_primary", size: 13)
                                Text("近 7 日专注趋势")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                Spacer()
                                Text("分钟")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(p.textMuted)
                            }
                            let maxVal = max(10.0, last7Days.map(\.minutes).max() ?? 10.0)
                            HStack(alignment: .bottom, spacing: 8) {
                                ForEach(Array(last7Days.enumerated()), id: \.offset) { idx, day in
                                    VStack(spacing: 5) {
                                        if day.minutes > 0 {
                                            Text("\(Int(round(day.minutes)))")
                                                .font(.system(size: 9.5).monospacedDigit())
                                                .foregroundStyle(p.textMuted)
                                        }
                                        ZStack(alignment: .bottom) {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(p.progressTrack)
                                                .frame(width: 22, height: 112)
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(idx == 6 ? p.accentPrimary : p.accentMedium)
                                                .frame(width: 22, height: max(day.minutes > 0 ? 8 : 0, CGFloat(day.minutes / maxVal) * 112))
                                        }
                                        Text(day.label)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(idx == 6 ? p.textPrimary : p.textMuted)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .frame(width: 258)

                    // Right: Task History List
                    ThemedCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                ThemedIcon(name: "history", colorKey: "accent_primary", size: 13)
                                Text("任务流水（\(items.count)）")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                Spacer()
                                Text("点击查看详情")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(p.textMuted)
                            }

                            if items.isEmpty {
                                Text("当前时间区间暂无记录。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.textMuted)
                                    .padding(.vertical, 16)
                            } else {
                                VStack(spacing: 7) {
                                    ForEach(items) { r in
                                        historyRow(r: r, p: p)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $selectedItem) { r in
            VStack(spacing: 0) {
                ResultView(r: r, onClose: { selectedItem = nil })
                    .environmentObject(theme)
                    .environmentObject(EconomyStore.shared)
            }
        }
    }

    private func summaryBox(_ title: String, _ value: String, _ sub: String, p: ThemePalette) -> some View {
        ThemedCard(padding: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 11.5)).foregroundStyle(p.textSecondary)
                Text(value).font(.system(size: 20, weight: .bold).monospacedDigit()).foregroundStyle(p.textPrimary)
                Text(sub).font(.system(size: 10.5)).foregroundStyle(p.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func historyRow(r: FocusRun, p: ThemePalette) -> some View {
        let outcome = r.result ?? .early
        let (fg, bg): (Color, Color) = {
            switch outcome {
            case .perfect: return (p.statusPerfect, p.statusFocusSoft)
            case .success: return (p.statusSuccess, p.statusFocusSoft)
            case .failed: return (p.statusWarning, p.statusWarningSoft)
            case .early: return (p.statusPaused, p.bgCardSubtle)
            }
        }()

        return HStack(spacing: 8) {
            Button {
                selectedItem = r
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                    Text("\(r.start.formatted(date: .abbreviated, time: .shortened)) · 有效 \(clockText(r.effective)) · 分心 \(clockText(r.violations))")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ThemedBadge(text: outcome.rawValue, fg: fg, bg: bg)

            Button {
                if let router {
                    router.presentConfirm(
                        ConfirmModalConfig(
                            title: "删除这条专注记录？",
                            message: "删除后将从本机学习记录中移除，无法撤销。",
                            petState: "notice",
                            cancelTitle: "取消",
                            confirmTitle: "确认删除",
                            confirmKind: .danger,
                            onConfirm: { model.remove(r.id) }
                        )
                    )
                } else {
                    deletingID = r.id
                }
            } label: {
                Text("删除")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: p.radiusInput).fill(p.bgCardSubtle.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: p.radiusInput).stroke(p.borderSubtle, lineWidth: 1))
    }
}

struct HistoryView: View {
    @ObservedObject var model: FocusManager
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        ThemedOuterWindowFrame {
            ZStack {
                ThemedCanvasBackground()
                ScrollView {
                    HistoryContentView(model: model)
                        .padding(20)
                }
            }
        }
        .frame(width: 680, height: 500)
    }
}

// MARK: - Task Settlement Window (Perfect / Normal Success / Failed / Early)

struct ResultView: View {
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var economy: EconomyStore
    let r: FocusRun
    var grant: FocusRewardGrant? = nil
    var onRetry: ((FocusRun) -> Void)? = nil
    var onClose: (() -> Void)? = nil

    private var outcome: Outcome { r.result ?? .early }
    private var resolvedGrant: FocusRewardGrant? {
        grant ?? economy.rewardGrant(for: r.id)
    }

    var body: some View {
        let p = theme.palette
        ThemedOuterWindowFrame {
            ZStack {
                ThemedCanvasBackground()
                VStack(alignment: .leading, spacing: 14) {
                    heroHeader(p: p)
                    if outcome == .failed || outcome == .early {
                        protectionBanner(p: p)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        metricsCard(p: p)
                        rewardSettlementCard(p: p)
                    }
                    footerButtons(p: p)
                }
                .padding(20)
            }
        }
        .frame(width: 640)
    }

    private func heroHeader(p: ThemePalette) -> some View {
        let isPositive = outcome == .perfect || outcome == .success
        let badgeImageName: String = {
            switch outcome {
            case .perfect: return "badge_perfect_focus"
            case .success: return "badge_normal_complete"
            case .failed, .early: return "illus_task_fail_comfort"
            }
        }()
        let petState: String = {
            switch outcome {
            case .perfect: return "perfect"
            case .success: return "success"
            case .failed, .early: return "comfort"
            }
        }()
        let headline: String = {
            switch outcome {
            case .perfect: return "太棒啦！整轮专注全程在线"
            case .success: return "任务完成！回到专注的你很棒"
            case .failed: return "本次专注超出了分心容忍时长"
            case .early: return "本次专注已提前结束并记录"
            }
        }()

        return ThemedCard(
            accentTint: isPositive ? (p.isCozySim ? p.clothSage.opacity(0.45) : p.bgCard) : p.bgCard,
            borderColor: outcome == .perfect ? p.statusPerfect : (outcome == .success ? p.statusSuccess : p.borderDefault),
            padding: 16
        ) {
            HStack(spacing: 14) {
                if let badgeImg = theme.rewardImage(badgeImageName) {
                    Image(nsImage: badgeImg)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 66, height: 66)
                }
                VStack(alignment: .leading, spacing: 5) {
                    ThemedBadge(
                        text: outcome.rawValue,
                        iconName: isPositive ? "achievement" : "companion",
                        fg: outcome == .perfect ? p.statusPerfect : (outcome == .success ? p.statusSuccess : p.textSecondary),
                        bg: isPositive ? p.statusFocusSoft : p.bgCardSubtle
                    )
                    Text(headline)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("任务：\(r.name) · \(outcome.evaluation)")
                        .font(.system(size: 12))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                ZStack {
                    if isPositive, let confetti = theme.rewardImage("fx_celebration_confetti") {
                        Image(nsImage: confetti)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 96, height: 96)
                            .opacity(0.85)
                    }
                    if let petImg = theme.petStaticImage(petState) {
                        Image(nsImage: petImg)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 78, height: 78)
                    }
                }
                .frame(width: 92, height: 92)
            }
        }
    }

    private func protectionBanner(p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            ThemedIcon(name: "whitelist", colorKey: "status_focus", size: 14)
            Text("温柔保护承诺：本次任务未完成不会扣除任何已有的学习记录、看山币、成长经验、亲密度与家具。")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.textPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: p.radiusInput).fill(p.statusFocusSoft))
        .overlay(RoundedRectangle(cornerRadius: p.radiusInput).stroke(p.statusFocus.opacity(0.35), lineWidth: 1))
    }

    private func metricsCard(p: ThemePalette) -> some View {
        let actualElapsed = r.elapsed ?? (r.end ?? Date()).timeIntervalSince(r.start)
        return ThemedCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("本轮专注数据")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Text(r.isUnmonitored ? r.effectiveSupervisionLabel : "\(r.effectiveSupervisionLabel) · 容忍 \(clockText(r.limit))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.textMuted)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricSlot("有效专注", "\(clockText(r.effective)) / \(clockText(r.duration))", p: p)
                    metricSlot("实际经过", clockText(actualElapsed), p: p)
                    metricSlot("累计分心", "\(clockText(r.violations)) · \(r.episodes) 次", p: p)
                    metricSlot("最高分心 / 查阅", "\(clockText(r.peak)) · 查阅 \(clockText(r.research))", p: p)
                }

                if r.additions > 0 {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("本次临时添加白名单 \(r.additions) 项")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                        if let added = r.addedRules, !added.isEmpty {
                            Text(added.map { "\($0.host)（\($0.rangeLabel)）" }.joined(separator: "、"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(2)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func metricSlot(_ label: String, _ value: String, p: ThemePalette) -> some View {
        ThemedSlot(padding: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.textMuted)
                Text(value)
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rewardSettlementCard(p: ThemePalette) -> some View {
        let g = resolvedGrant
        let coinsGain = g?.coinsAwarded ?? 0
        let expGain = g?.expAwarded ?? 0
        let levelInfo = economy.levelInfo
        let isLegacyUnrewarded = (g == nil && (outcome == .perfect || outcome == .success))
        let tierBadge: String = {
            if let g {
                return g.tier.displayLabel
            }
            return isLegacyUnrewarded ? "历史记录" : outcome.rawValue
        }()

        return ThemedCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("结算奖励")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    ThemedBadge(
                        text: tierBadge,
                        fg: (g?.tier == .perfect) ? p.statusPerfect : p.accentPrimary,
                        bg: (g?.tier == .perfect) ? p.statusFocusSoft : p.accentSoft
                    )
                }

                HStack(spacing: 8) {
                    rewardPreviewSlot(
                        "icon_reward_coin",
                        "看山币",
                        isLegacyUnrewarded ? "未补发" : "+\(coinsGain)",
                        highlight: coinsGain > 0,
                        p: p
                    )
                    rewardPreviewSlot(
                        "icon_reward_exp",
                        "成长经验",
                        isLegacyUnrewarded ? "未补发" : "+\(expGain)",
                        highlight: expGain > 0,
                        p: p
                    )
                }

                if let g, g.didLevelUp {
                    HStack(spacing: 6) {
                        ThemedIcon(name: "achievement", colorKey: "status_perfect", size: 13)
                        Text("升级！Lv.\(g.levelBefore) → Lv.\(g.levelAfter) · \(levelInfo.title)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.statusPerfect)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.statusFocusSoft))
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("当前 Lv.\(levelInfo.level) · \(levelInfo.title)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        Text("余额 \(economy.coins)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(p.accentPrimary)
                    }
                    ThemedProgressBar(
                        value: levelInfo.isMaxLevel ? 1 : Double(levelInfo.expIntoCurrentLevel),
                        total: levelInfo.isMaxLevel ? 1 : Double(levelInfo.expRequiredForNextLevel ?? 1),
                        fillColor: p.progressExp,
                        height: 6
                    )
                    HStack {
                        if let nextExp = levelInfo.nextLevelExp {
                            Text("EXP \(levelInfo.totalExp) / \(nextExp)")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(p.textMuted)
                        } else {
                            Text("累计 EXP \(levelInfo.totalExp)（满级）")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(p.textMuted)
                        }
                        Spacer()
                        if let g, g.effectiveMinutes > 0, coinsGain > 0 {
                            Text("\(g.effectiveMinutes) 分钟已入账")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(p.textMuted)
                        }
                    }
                }
            }
        }
        .frame(width: 248)
    }

    private func rewardPreviewSlot(_ imageName: String, _ title: String, _ value: String, highlight: Bool, p: ThemePalette) -> some View {
        ThemedSlot(padding: 8) {
            VStack(spacing: 4) {
                if let img = theme.rewardImage(imageName) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)
                }
                Text(value)
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(highlight ? p.accentPrimary : p.textMuted)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(p.textSecondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func footerButtons(p: ThemePalette) -> some View {
        HStack {
            Spacer()
            if (outcome == .failed || outcome == .early), let onRetry {
                Button("重新配置任务") {
                    onRetry(r)
                    onClose?()
                }
                .buttonStyle(ThemedButtonStyle(kind: .secondary))
            }
            Button("知道了") {
                if let onClose {
                    onClose()
                } else {
                    NSApp.windows.first { $0.title == "专注结算" }?.close()
                }
            }
            .buttonStyle(ThemedButtonStyle(kind: .primary))
        }
    }
}
