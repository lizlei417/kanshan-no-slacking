import AppKit
import SwiftUI

struct ZhihuHotItem: Identifiable, Equatable {
    let rank: Int
    let id: String
    let title: String
    let url: URL
    let heat: String
    let answers: Int
    let followers: Int
    let badge: String // "爆" | "热" | "新" | ""

    var metaSummary: String {
        var parts: [String] = []
        if followers > 0 { parts.append("\(Self.compactCount(followers)) 关注") }
        if answers > 0 { parts.append("\(Self.compactCount(answers)) 回答") }
        if !heat.isEmpty { parts.append(heat) }
        return parts.joined(separator: " · ")
    }

    private static func compactCount(_ value: Int) -> String {
        if value >= 10000 {
            return String(format: "%.1f万", Double(value) / 10000.0)
        }
        return "\(value)"
    }
}

@MainActor
final class ZhihuHotStore: ObservableObject {
    static let shared = ZhihuHotStore()

    @Published private(set) var items: [ZhihuHotItem] = []
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String? = nil
    @Published private(set) var lastUpdated: Date? = nil

    private let shownDateKey = "zhihu.hot.dailyGreeting.lastDate"
    private let enabledKey = "zhihu.hot.dailyGreeting.enabled"

    var dailyGreetingEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            objectWillChange.send()
        }
    }

    private static var todayKey: String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    var shouldShowDailyGreetingToday: Bool {
        guard dailyGreetingEnabled else { return false }
        return UserDefaults.standard.string(forKey: shownDateKey) != Self.todayKey
    }

    func markDailyGreetingShownToday() {
        UserDefaults.standard.set(Self.todayKey, forKey: shownDateKey)
    }

    private var pagesEndpoint: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "KanshanPagesSearchURL") as? String,
              var comps = URLComponents(string: raw),
              comps.scheme == "https",
              comps.host?.hasSuffix(".pages.dev") == true else { return nil }
        comps.path = "/api/hot"
        comps.queryItems = [URLQueryItem(name: "limit", value: "10")]
        return comps.url
    }

    func refresh(force: Bool = false) async {
        if loading { return }
        if !force, !items.isEmpty, let last = lastUpdated, Date().timeIntervalSince(last) < 300 {
            return
        }
        loading = true
        errorMessage = nil
        defer { loading = false }

        if let endpoint = pagesEndpoint, let fetched = await fetchFromPages(endpoint), !fetched.isEmpty {
            items = fetched
            lastUpdated = Date()
            return
        }
        if let direct = await fetchDirectlyFromZhihu(), !direct.isEmpty {
            items = direct
            lastUpdated = Date()
            return
        }
        if items.isEmpty {
            errorMessage = "暂时无法获取今日知乎热榜，请检查网络后重试。"
        }
    }

    private struct PagesResponse: Decodable {
        struct Row: Decodable {
            let rank: Int
            let id: String
            let title: String
            let url: String
            let heat: String
            let answers: Int
            let followers: Int
            let badge: String
        }
        let Code: Int?
        let items: [Row]?
    }

    private func fetchFromPages(_ url: URL) async -> [ZhihuHotItem]? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.timeoutInterval = 6.0
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        cfg.timeoutIntervalForResource = 7.0
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let decoded = try JSONDecoder().decode(PagesResponse.self, from: data)
            guard decoded.Code == 0, let rows = decoded.items else { return nil }
            return rows.prefix(10).compactMap { row in
                guard let u = URL(string: row.url) else { return nil }
                return ZhihuHotItem(
                    rank: row.rank,
                    id: row.id,
                    title: row.title,
                    url: u,
                    heat: row.heat,
                    answers: row.answers,
                    followers: row.followers,
                    badge: row.badge
                )
            }
        } catch {
            return nil
        }
    }

    private func fetchDirectlyFromZhihu() async -> [ZhihuHotItem]? {
        guard let url = URL(string: "https://api.zhihu.com/topstory/hot-list?limit=10") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.timeoutInterval = 6.5
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.5
        cfg.timeoutIntervalForResource = 7.5
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = root["data"] as? [[String: Any]] else { return nil }
            var out: [ZhihuHotItem] = []
            for entry in arr {
                if out.count >= 10 { break }
                guard let target = entry["target"] as? [String: Any],
                      let title = (target["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty else { continue }
                let idStr: String = {
                    if let n = target["id"] as? Int64 { return String(n) }
                    if let n = target["id"] as? Int { return String(n) }
                    if let s = target["id"] as? String { return s }
                    return ""
                }()
                let typeStr = (target["type"] as? String) ?? "question"
                let urlStr = idStr.isEmpty
                    ? "https://www.zhihu.com/hot"
                    : (typeStr == "article" ? "https://zhuanlan.zhihu.com/p/\(idStr)" : "https://www.zhihu.com/question/\(idStr)")
                guard let itemURL = URL(string: urlStr) else { continue }
                let heat = (entry["detail_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let answers = (target["answer_count"] as? Int) ?? 0
                let followers = (target["follower_count"] as? Int) ?? 0
                let isNew = (entry["debut"] as? Bool) == true
                let rank = out.count + 1
                let badge = Self.classifyBadge(rank: rank, heat: heat, isNew: isNew)
                out.append(ZhihuHotItem(
                    rank: rank,
                    id: idStr.isEmpty ? "\(rank)" : idStr,
                    title: title,
                    url: itemURL,
                    heat: heat,
                    answers: answers,
                    followers: followers,
                    badge: badge
                ))
            }
            return out
        } catch {
            return nil
        }
    }

    private static func classifyBadge(rank: Int, heat: String, isNew: Bool) -> String {
        let digits = heat.filter { $0.isNumber }
        let num = Int(digits) ?? 0
        if rank == 1 || num >= 800 { return "爆" }
        if isNew { return "新" }
        if rank <= 5 || num >= 150 { return "热" }
        return ""
    }
}

// MARK: - Shared Badge Pill & Soft Card Palette

struct HotBadgeTag: View {
    let text: String

    private var bgColor: Color {
        switch text {
        case "爆": return Color(red: 0.88, green: 0.24, blue: 0.22)
        case "热": return Color(red: 0.93, green: 0.49, blue: 0.16)
        case "新": return Color(red: 0.84, green: 0.60, blue: 0.14)
        default: return Color.clear
        }
    }

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(bgColor))
                .fixedSize()
        }
    }
}

private enum HotCardPalette {
    // 10 distinct low-saturation warm/Morandi pastel tints for the 10 hot-list rows
    static let tints: [Color] = [
        Color(red: 0.985, green: 0.942, blue: 0.935), // 01 柔樱粉
        Color(red: 0.985, green: 0.957, blue: 0.916), // 02 暖杏奶
        Color(red: 0.980, green: 0.969, blue: 0.910), // 03 浅鹅黄
        Color(red: 0.937, green: 0.961, blue: 0.933), // 04 雾抹茶
        Color(red: 0.925, green: 0.961, blue: 0.957), // 05 薄荷青
        Color(red: 0.933, green: 0.955, blue: 0.980), // 06 晴空蓝
        Color(red: 0.949, green: 0.941, blue: 0.980), // 07 淡薰衣
        Color(red: 0.969, green: 0.937, blue: 0.965), // 08 藕荷紫
        Color(red: 0.965, green: 0.949, blue: 0.925), // 09 奶油沙
        Color(red: 0.941, green: 0.953, blue: 0.937), // 10 浅苔灰
    ]

    static func color(for index: Int) -> Color {
        tints[index % tints.count]
    }
}

// MARK: - Sidebar Full View (10 Hot Items)

struct ZhihuHotListView: View {
    @ObservedObject var store = ZhihuHotStore.shared
    @ObservedObject var router: MainRouter
    @EnvironmentObject var theme: ThemeManager
    @State private var hoveredID: String? = nil

    private var p: ThemePalette { theme.palette }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                if store.loading && store.items.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在获取今日知乎热榜…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.textMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                } else if let err = store.errorMessage, store.items.isEmpty {
                    VStack(spacing: 10) {
                        Text(err)
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.textSecondary)
                        Button("重新加载") {
                            Task { await store.refresh(force: true) }
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 52)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(store.items.prefix(10).enumerated()), id: \.element.id) { idx, item in
                            hotRowCard(item: item, index: idx)
                        }
                    }

                    HStack {
                        Text("看完啦？回到手头的任务继续加油～")
                            .font(.system(size: 12))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                        Button("开始今日专注") {
                            router.openCreate()
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                    }
                    .padding(.top, 6)
                }
            }
            .padding(20)
        }
        .task {
            await store.refresh(force: false)
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("今日热榜")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Text("知乎实时热门 Top 10 · 点击任意一条直达知乎原文")
                    .font(.system(size: 12))
                    .foregroundStyle(p.textMuted)
            }
            Spacer()
            Button {
                Task { await store.refresh(force: true) }
            } label: {
                HStack(spacing: 5) {
                    if store.loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    Text("刷新")
                }
            }
            .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
            .disabled(store.loading)
        }
    }

    private func hotRowCard(item: ZhihuHotItem, index: Int) -> some View {
        let isHovered = hoveredID == item.id
        let tint = HotCardPalette.color(for: index)
        return Button {
            NSWorkspace.shared.open(item.url)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(String(format: "%02d", item.rank))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(index < 3 ? p.accentPrimary : p.textMuted)
                    .frame(width: 24, alignment: .leading)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HotBadgeTag(text: item.badge)
                        Text(item.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !item.metaSummary.isEmpty {
                        Text(item.metaSummary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.textSecondary)
                    }
                }

                Spacer(minLength: 6)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovered ? p.accentPrimary : p.textMuted.opacity(0.7))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .fill(tint)
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .stroke(isHovered ? p.accentPrimary.opacity(0.45) : p.borderSubtle, lineWidth: isHovered ? 1.2 : 0.9)
            )
            .contentShape(RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
    }
}

// MARK: - Daily First-Login Floating Bubble (Top 3 Items, Ask-Kanshan Style)

struct DailyHotGreetingBubbleView: View {
    let items: [ZhihuHotItem]
    let onStartFocus: () -> Void
    let onOpenFullList: () -> Void
    let onDismiss: () -> Void
    @EnvironmentObject var theme: ThemeManager
    @State private var hoveredID: String? = nil

    private var p: ThemePalette { theme.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Greeting Header
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hi 你来了，看看大家今天都在关心什么吧～")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("今日知乎热榜 · 精选 3 条")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textMuted)
                }
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(p.bgCardSubtle.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .help("先收起")
            }

            // Top 3 spacious hot items
            VStack(spacing: 8) {
                ForEach(Array(items.prefix(3).enumerated()), id: \.element.id) { idx, item in
                    let isHovered = hoveredID == item.id
                    Button {
                        NSWorkspace.shared.open(item.url)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                HotBadgeTag(text: item.badge)
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !item.metaSummary.isEmpty {
                                Text(item.metaSummary)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(p.textMuted)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(HotCardPalette.color(for: idx))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(isHovered ? p.accentPrimary.opacity(0.45) : p.borderSubtle, lineWidth: isHovered ? 1.1 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
                    }
                }
            }

            // Ritual Footer
            HStack(spacing: 8) {
                Button(action: onOpenFullList) {
                    Text("更多热榜 ›")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button(action: onStartFocus) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        Text("看完啦，开始今日专注")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
            }
        }
        .padding(16)
        .frame(width: 344)
        .background(
            SpeechBubbleShape(cornerRadius: 18, tailEdge: .bottom, tailX: 172, tailWidth: 16, tailHeight: 8)
                .fill(p.bgPanel)
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
        )
        .overlay(
            SpeechBubbleShape(cornerRadius: 18, tailEdge: .bottom, tailX: 172, tailWidth: 16, tailHeight: 8)
                .stroke(p.borderDefault, lineWidth: 1)
        )
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 16)
    }
}

@MainActor
final class DailyHotBubbleController {
    private var panel: NSPanel?

    var isVisible: Bool { panel?.isVisible == true }

    func show(
        items: [ZhihuHotItem],
        anchorFrame: NSRect,
        screenVisible: NSRect,
        theme: ThemeManager,
        topMost: Bool,
        onStartFocus: @escaping () -> Void,
        onOpenFullList: @escaping () -> Void,
        onDismissed: @escaping () -> Void = {}
    ) {
        dismiss()
        let content = DailyHotGreetingBubbleView(
            items: items,
            onStartFocus: { [weak self] in
                self?.dismiss()
                onDismissed()
                onStartFocus()
            },
            onOpenFullList: { [weak self] in
                self?.dismiss()
                onDismissed()
                onOpenFullList()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
                onDismissed()
            }
        )
        .environmentObject(theme)

        let host = NSHostingController(rootView: AnyView(content))
        let fitting = host.sizeThatFits(in: NSSize(width: 368, height: 520))
        let w = max(368, fitting.width)
        let h = max(280, min(460, fitting.height))

        var x = anchorFrame.midX - w / 2
        x = max(screenVisible.minX + 10, min(screenVisible.maxX - w - 10, x))
        var y = anchorFrame.maxY + 2
        if y + h > screenVisible.maxY - 10 {
            y = max(screenVisible.minY + 10, anchorFrame.minY - h - 2)
        }

        let p = NSPanel(
            contentRect: NSRect(x: x, y: y, width: w, height: h),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.contentViewController = host
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.level = topMost ? .floating : .normal
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.orderFrontRegardless()
        panel = p
    }

    func reposition(anchorFrame: NSRect, screenVisible: NSRect) {
        guard let p = panel, p.isVisible else { return }
        let w = p.frame.width
        let h = p.frame.height
        var x = anchorFrame.midX - w / 2
        x = max(screenVisible.minX + 10, min(screenVisible.maxX - w - 10, x))
        var y = anchorFrame.maxY + 2
        if y + h > screenVisible.maxY - 10 {
            y = max(screenVisible.minY + 10, anchorFrame.minY - h - 2)
        }
        p.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - Coin Ledger Popover (看山币收支明细 · 精确到日)

struct CoinLedgerPopoverView: View {
    @ObservedObject var economy: EconomyStore
    @EnvironmentObject var theme: ThemeManager

    private var p: ThemePalette { theme.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("看山币明细")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("记录每一笔收入与支出")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textMuted)
                }
                Spacer()
                Text("\(economy.coins) 币")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.accentPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(p.accentSoft))
            }

            Divider().overlay(p.borderSubtle)

            if economy.coinLedger.isEmpty {
                VStack(spacing: 6) {
                    Text("暂无收支记录")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                    Text("每日登录打卡、完成专注或购买物品后会自动记在这里")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(economy.coinLedger) { entry in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(1)
                                    Text(entry.date)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(p.textMuted)
                                }
                                Spacer(minLength: 8)
                                Text(entry.delta > 0 ? "+\(entry.delta)" : "\(entry.delta)")
                                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                                    .foregroundStyle(entry.delta > 0 ? Color(red: 0.24, green: 0.56, blue: 0.34) : Color(red: 0.80, green: 0.34, blue: 0.28))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.bgCardSubtle))
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(p.bgPanel)
    }
}
