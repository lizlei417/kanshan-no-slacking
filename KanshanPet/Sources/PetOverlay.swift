import AppKit
import SwiftUI

// MARK: - Bubble & Overlay State Model

enum TransientBubble: Equatable {
    case daily(String)
    case collectionUnlock(CollectionUnlockNotice)
    case encourage(String)
    case focusComplete(title: String, detail: String, perfect: Bool)
    case taskFailComfort(title: String, detail: String)
}

enum ResolvedBubbleKind: Equatable {
    case daily(String)
    case collectionUnlock(CollectionUnlockNotice)
    case encourage(String)
    case distractionWarning(stage: Int, text: String, remain: Double)
    case temporaryLookup(site: SiteRule, quota: Double, researchAllowed: Bool, debt: Double, limit: Double)
    case urgent30s(text: String, remain: Double, debt: Double, limit: Double)
    case urgent10s(text: String, remain: Double, debt: Double, limit: Double)
    case focusComplete(title: String, detail: String, perfect: Bool)
    case taskFailComfort(title: String, detail: String)

    var isSupervisionAlert: Bool {
        switch self {
        case .distractionWarning, .temporaryLookup, .urgent30s, .urgent10s:
            return true
        default:
            return false
        }
    }
}

final class PetOverlayState: ObservableObject {
    @Published var transient: TransientBubble? = nil
    @Published var tailEdge: BubbleTailEdge = .bottom
    @Published var tailX: CGFloat = 40
    @Published var expandWhitelistOptions: Bool = false
    @Published var coStudySupervisionOnly: Bool = false

    #if DEBUG
    /// Optional debug override used exclusively by V0.3 visual acceptance screenshots.
    @Published var debugBubbleOverride: ResolvedBubbleKind? = nil
    #endif

    private var dismissTimer: Timer?
    private var lastEncourageBucket: Int = 0
    private var lastTaskID: UUID? = nil

    static let dailyLines = [
        "谢邀，今天想和看山一起专注攻克什么问题呢？",
        "我就在桌面陪着你，双击我可以打开主面板哦。",
        "遇到不懂的知识，随时点「问问看山」查知乎干货～",
        "喝口水伸个懒腰，状态好了我们再出发吧～"
    ]

    static let encourageLines = [
        "谢邀，状态很稳！一节一节推进，很快就会有收获。",
        "保持这个节奏，看山在旁边安安静静陪你学。",
        "专注的样子真棒，这篇干货看完你就是高赞选手～"
    ]

    var onLayoutNeeded: (() -> Void)?

    func showDaily(_ text: String? = nil, duration: TimeInterval = 4.8) {
        let copy = text ?? Self.dailyLines.randomElement()!
        showTransient(.daily(copy), duration: duration)
    }

    func showCollectionUnlock(_ notice: CollectionUnlockNotice, duration: TimeInterval = 3.8) {
        showTransient(.collectionUnlock(notice), duration: duration)
    }

    func showEncourage(_ text: String, duration: TimeInterval = 5.5) {
        showTransient(.encourage(text), duration: duration)
    }

    func showSettlement(_ run: FocusRun, grant: FocusRewardGrant? = nil) {
        let eff = clockText(run.effective)
        let rewardSuffix: String = {
            guard let g = grant, g.coinsAwarded > 0 || g.expAwarded > 0 else { return "" }
            var parts = "获得 +\(g.coinsAwarded) 看山币、+\(g.expAwarded) EXP"
            if g.didLevelUp {
                parts += "，升至 Lv.\(g.levelAfter)！"
            }
            return " " + parts
        }()
        switch run.result {
        case .perfect:
            showTransient(
                .focusComplete(
                    title: grant?.didLevelUp == true ? "完美专注 · 升级啦！" : "完美专注达成！",
                    detail: "「\(run.name)」全程零分心完成（有效 \(eff)）。\(rewardSuffix) 本题满分，去知乎放松逛一圈吧～",
                    perfect: true
                ),
                duration: 7.5
            )
        case .success:
            showTransient(
                .focusComplete(
                    title: grant?.didLevelUp == true ? "专注完成 · 升级啦！" : "专注任务完成啦",
                    detail: "「\(run.name)」已完成（有效 \(eff)）。\(rewardSuffix) 本题已答完，可以安心休息一下啦～",
                    perfect: false
                ),
                duration: 7.5
            )
        case .failed:
            showTransient(
                .taskFailComfort(
                    title: "没关系，休息一下再出发",
                    detail: "刚才已经坚持专注 \(eff)，已有的看山币、经验、亲密度与家具都不会扣除。"
                ),
                duration: 8.0
            )
        case .early, .none:
            showTransient(
                .taskFailComfort(
                    title: "本次专注已记录",
                    detail: "已保存 \(eff) 有效专注时间，调整好状态后再继续吧。"
                ),
                duration: 6.0
            )
        }
    }

    func handlePat(duringFocus: FocusRun?, attention: Attention) {
        if let r = duringFocus {
            if attention == .violation {
                return
            }
            let mins = max(1, Int(r.effective / 60))
            if r.effective >= 60 {
                showEncourage("已经稳稳专注 \(mins) 分钟啦，我陪你把这一段看完～")
            } else {
                showEncourage(Self.encourageLines.randomElement()!)
            }
        } else {
            showDaily()
        }
    }

    func handleInteraction(
        outcome: TapHandlingOutcome,
        duringFocus: FocusRun?,
        attention: Attention
    ) {
        // Never override active distraction alerts during focus violation
        if duringFocus != nil && attention == .violation {
            return
        }
        switch outcome {
        case .reacted(let decision):
            if let r = duringFocus, decision.tier == .single {
                let mins = max(1, Int(r.effective / 60))
                if r.effective >= 60 {
                    showEncourage("\(decision.reaction.bubbleText) 已经专注 \(mins) 分钟啦～", duration: 4.2)
                } else {
                    showEncourage(decision.reaction.bubbleText, duration: 4.0)
                }
            } else {
                let duration: TimeInterval = decision.tier == .annoyed ? 4.2 : 3.6
                showDaily(decision.reaction.bubbleText, duration: duration)
            }
        case .wakingFromIdle(_, _, let text):
            showDaily(text, duration: 2.2)
        case .busyEating(_, let text), .busyFull(_, let text):
            showDaily(text, duration: 3.2)
        case .suppressedByPriority:
            break
        }
    }

    func observeFocusTick(_ focus: FocusManager) {
        guard let r = focus.current else {
            lastTaskID = nil
            lastEncourageBucket = 0
            expandWhitelistOptions = false
            return
        }
        if lastTaskID != r.id {
            lastTaskID = r.id
            lastEncourageBucket = 0
            expandWhitelistOptions = false
            showEncourage("「\(r.name)」开始啦！我会在旁边陪你守住注意力。", duration: 5.0)
        }
        if focus.attention != .violation {
            expandWhitelistOptions = false
        }
        // Trigger gentle encouragement every 15 minutes of effective focus
        let bucket = Int(r.effective / 900)
        if focus.attention == .study && r.debt == 0 && bucket > lastEncourageBucket && bucket > 0 {
            lastEncourageBucket = bucket
            let mins = bucket * 15
            showEncourage("已经稳稳专注 \(mins) 分钟啦，我在旁边陪你把这一节看完。", duration: 6.0)
        }
    }

    func clearTransient() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        if transient != nil {
            transient = nil
            onLayoutNeeded?()
        }
    }

    private func showTransient(_ bubble: TransientBubble, duration: TimeInterval) {
        dismissTimer?.invalidate()
        transient = bubble
        onLayoutNeeded?()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            self?.transient = nil
            self?.onLayoutNeeded?()
        }
    }

    func resolveBubble(for focus: FocusManager) -> ResolvedBubbleKind? {
        #if DEBUG
        if let forced = debugBubbleOverride { return forced }
        #endif

        if let r = focus.current, focus.attention == .violation {
            let remain = max(0, r.limit - r.debt)
            if r.stage >= 6 {
                let copy = focus.reminder.isEmpty ? "就剩几秒了，快回来！" : focus.reminder
                return .urgent10s(text: copy, remain: remain, debt: r.debt, limit: r.limit)
            }
            if r.stage == 5 {
                let copy = focus.reminder.isEmpty ? "快回来！时间不多啦！" : focus.reminder
                return .urgent30s(text: copy, remain: remain, debt: r.debt, limit: r.limit)
            }
            if let site = SiteRule(focus.url, exact: true), focus.shouldPrompt(for: site) {
                return .temporaryLookup(
                    site: site,
                    quota: r.quota,
                    researchAllowed: r.researchAllowed,
                    debt: r.debt,
                    limit: r.limit
                )
            }
            let copy = focus.reminder.isEmpty ? "咦，你是不是走神啦？先回到刚才的任务吧。" : focus.reminder
            return .distractionWarning(stage: max(1, r.stage), text: copy, remain: remain)
        }

        if coStudySupervisionOnly {
            return nil
        }

        if let t = transient {
            switch t {
            case .daily(let text): return .daily(text)
            case .collectionUnlock(let notice): return .collectionUnlock(notice)
            case .encourage(let text): return .encourage(text)
            case .focusComplete(let title, let detail, let perfect):
                return .focusComplete(title: title, detail: detail, perfect: perfect)
            case .taskFailComfort(let title, let detail):
                return .taskFailComfort(title: title, detail: detail)
            }
        }
        return nil
    }
}

// MARK: - Non-Activating Overlay Panel

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Speech Bubble View (All 8 Types × 6 Themes)

struct PetSpeechBubbleView: View {
    @ObservedObject var focus: FocusManager
    @ObservedObject var overlay: PetOverlayState
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = theme.palette
        if let kind = overlay.resolveBubble(for: focus) {
            bubbleContainer(kind: kind, palette: p)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { overlay.onLayoutNeeded?() }
                            .onChange(of: geo.size) { _ in overlay.onLayoutNeeded?() }
                    }
                )
        }
    }

    @ViewBuilder
    private func bubbleContainer(kind: ResolvedBubbleKind, palette p: ThemePalette) -> some View {
        let style = bubbleVisualStyle(kind: kind, p: p)
        let maxW: CGFloat = {
            switch kind {
            case .temporaryLookup: return p.bubbleLookupWidth
            case .urgent10s, .urgent30s: return min(304, p.bubbleMaxWidth + 4)
            default: return p.bubbleMaxWidth
            }
        }()
        let minW: CGFloat = {
            switch kind {
            case .temporaryLookup: return p.bubbleLookupWidth
            case .urgent10s, .urgent30s: return 268
            default: return p.bubbleMinWidth
            }
        }()

        let shape = SpeechBubbleShape(
            cornerRadius: p.radiusBubble,
            tailEdge: overlay.tailEdge,
            tailX: overlay.tailX,
            tailWidth: p.tailWidth,
            tailHeight: p.tailHeight
        )

        let pulseThick: CGFloat = {
            if case .urgent10s(_, _, let debt, _) = kind {
                return (!reduceMotion && Int(debt) % 2 == 0) ? 3.2 : 2.2
            }
            return style.borderWidth
        }()

        VStack(alignment: .leading, spacing: 8) {
            bubbleContent(kind: kind, p: p)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .padding(.top, overlay.tailEdge == .top ? p.tailHeight : 0)
        .padding(.bottom, overlay.tailEdge == .bottom ? p.tailHeight : 0)
        .frame(minWidth: minW, maxWidth: maxW, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            ZStack {
                shape
                    .fill(style.fill)
                    .shadow(color: style.shadowColor, radius: p.shadowBubbleBlur * 0.45, x: 0, y: 4)
                if p.isCozySim, let tex = theme.cozyTexture(style.cozyTextureName) {
                    shape.fill(Color.clear)
                        .background(TiledTextureView(image: tex, opacity: 0.24))
                        .clipShape(shape)
                }
            }
        )
        .overlay(
            shape.stroke(style.border, lineWidth: pulseThick)
        )
        .overlay(
            Group {
                if style.doubleBorder {
                    shape.inset(by: 3)
                        .stroke(style.border.opacity(0.42), lineWidth: 1)
                } else if p.isJournal && p.stitchAccent {
                    shape.inset(by: 3)
                        .stroke(style.border.opacity(0.28), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                }
            }
        )
    }

    private struct BubbleVisualStyle {
        let fill: Color
        let border: Color
        let borderWidth: CGFloat
        let doubleBorder: Bool
        let shadowColor: Color
        let cozyTextureName: String
    }

    private func bubbleVisualStyle(kind: ResolvedBubbleKind, p: ThemePalette) -> BubbleVisualStyle {
        switch kind {
        case .daily, .collectionUnlock:
            return .init(
                fill: p.isCozySim ? p.clothCream : p.bgElevated,
                border: p.isCozySim ? p.woodDark : p.borderDefault,
                borderWidth: p.bubbleBorderWidth,
                doubleBorder: false,
                shadowColor: p.shadowBubbleColor,
                cozyTextureName: "tex_linen_cream"
            )
        case .encourage:
            return .init(
                fill: p.isCozySim ? p.bgCard : p.bgElevated,
                border: p.statusFocus,
                borderWidth: p.isCozySim ? 2.2 : max(1.5, p.bubbleBorderWidth),
                doubleBorder: false,
                shadowColor: p.shadowBubbleColor,
                cozyTextureName: "tex_cloth_sage"
            )
        case .distractionWarning:
            return .init(
                fill: p.isMonochrome ? p.bgElevated : p.statusWarningSoft,
                border: p.statusWarning,
                borderWidth: p.isCozySim ? 2.2 : 1.6,
                doubleBorder: false,
                shadowColor: p.shadowBubbleColor,
                cozyTextureName: "tex_kraft_peach"
            )
        case .temporaryLookup:
            return .init(
                fill: p.isCozySim ? p.bgCard : p.bgElevated,
                border: p.statusLookup,
                borderWidth: p.isCozySim ? 2.2 : 1.7,
                doubleBorder: false,
                shadowColor: p.shadowBubbleColor,
                cozyTextureName: "tex_linen_cream"
            )
        case .urgent30s:
            return .init(
                fill: p.statusUrgent30sSoft,
                border: p.statusUrgent30s,
                borderWidth: 2.0,
                doubleBorder: true,
                shadowColor: p.statusUrgent30s.opacity(0.24),
                cozyTextureName: "tex_kraft_peach"
            )
        case .urgent10s:
            return .init(
                fill: p.statusUrgent10sSoft,
                border: p.statusUrgent10s,
                borderWidth: 2.6,
                doubleBorder: true,
                shadowColor: p.statusUrgent10s.opacity(0.32),
                cozyTextureName: "tex_kraft_peach"
            )
        case .focusComplete(_, _, let perfect):
            return .init(
                fill: p.isMonochrome ? p.bgElevated : p.statusFocusSoft,
                border: perfect ? p.statusPerfect : p.statusSuccess,
                borderWidth: p.isCozySim ? 2.2 : 1.6,
                doubleBorder: false,
                shadowColor: p.shadowBubbleColor,
                cozyTextureName: "tex_cloth_sage"
            )
        case .taskFailComfort:
            return .init(
                fill: p.isCozySim ? p.clothCream : p.bgElevated,
                border: p.borderStrong,
                borderWidth: p.bubbleBorderWidth,
                doubleBorder: false,
                shadowColor: p.shadowBubbleColor,
                cozyTextureName: "tex_linen_cream"
            )
        }
    }

    @ViewBuilder
    private func bubbleContent(kind: ResolvedBubbleKind, p: ThemePalette) -> some View {
        switch kind {
        case .daily(let text):
            HStack(spacing: 6) {
                ThemedIcon(name: "chat", colorKey: "accent_primary", size: 13)
                Text("刘看山")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 4)
                Button { overlay.clearTransient() } label: {
                    ThemedIcon(name: "close", colorKey: "text_muted", size: 10)
                }.buttonStyle(.plain)
            }
            Text(text)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(p.textPrimary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

        case .collectionUnlock(let notice):
            HStack(spacing: 6) {
                ThemedIcon(name: "chat", colorKey: "accent_primary", size: 13)
                Text("刘看山")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 4)
                Button { overlay.clearTransient() } label: {
                    ThemedIcon(name: "close", colorKey: "text_muted", size: 10)
                }.buttonStyle(.plain)
            }
            CollectionUnlockNoticeText(notice: notice, palette: p, fontSize: 12.5)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

        case .encourage(let text):
            let aiPrefix = "AI 识别放行 · "
            let isAIAllow = text.hasPrefix(aiPrefix)
            let isCheckIn = text.contains("今日打卡已完成")
            let bodyText = isAIAllow ? String(text.dropFirst(aiPrefix.count)) : text
            let deepGold = Color(red: 0.78, green: 0.50, blue: 0.05)
            HStack(spacing: 6) {
                if isAIAllow {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("AI 识别放行")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(p.statusFocus)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(p.statusFocusSoft))
                    .overlay(Capsule().stroke(p.statusFocus.opacity(0.35), lineWidth: 1))
                } else if isCheckIn {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(deepGold)
                    Text("每日打卡")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(deepGold)
                } else {
                    ThemedIcon(name: "companion", colorKey: "status_focus", size: 13)
                    Text("学习鼓励")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.statusFocus)
                }
                Spacer(minLength: 4)
                Button { overlay.clearTransient() } label: {
                    ThemedIcon(name: "close", colorKey: "text_muted", size: 10)
                }.buttonStyle(.plain)
            }
            if let range = bodyText.range(of: #"看山币\s*\+\d+"#, options: .regularExpression) {
                let before = String(bodyText[..<range.lowerBound])
                let goldPart = String(bodyText[range])
                let after = String(bodyText[range.upperBound...])
                (Text(before).foregroundColor(p.textPrimary)
                    + Text(goldPart).foregroundColor(deepGold).fontWeight(.bold)
                    + Text(after).foregroundColor(p.textPrimary))
                    .font(.system(size: 12.5, weight: .medium))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(bodyText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .distractionWarning(let stage, let text, let remain):
            HStack(spacing: 6) {
                ThemedBadge(
                    text: stage >= 4 ? "闹钟警告" : (stage >= 3 ? "严肃监督" : "发现分心"),
                    iconName: "distraction",
                    fg: p.statusWarning,
                    bg: p.statusWarningSoft,
                    border: p.statusWarning.opacity(0.35),
                    iconColorKey: "status_warning"
                )
                Spacer(minLength: 4)
                Text("距超时 \(clockText(remain))")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(p.statusWarning)
            }
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.textPrimary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button {
                    focus.goBack()
                } label: {
                    HStack(spacing: 4) {
                        ThemedIcon(name: "recovery", colorKey: "text_primary", size: 12)
                        Text("返回学习")
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
            }

        case .temporaryLookup(let site, let quota, let researchAllowed, let debt, let limit):
            let semanticSlack = (focus.activeSemanticDecision?.verdict == .slack && focus.activeSemanticDecision?.url == focus.url)
                ? focus.activeSemanticDecision : nil
            HStack(spacing: 6) {
                ThemedBadge(
                    text: semanticSlack != nil ? "AI 识别分心" : "检测到非白名单网页",
                    iconName: "lookup",
                    fg: p.statusLookup,
                    bg: p.statusLookupSoft,
                    border: p.statusLookup.opacity(0.35),
                    iconColorKey: "status_lookup"
                )
                Spacer(minLength: 4)
                Text(site.host)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button {
                    overlay.expandWhitelistOptions = false
                    focus.dismissPrompt(site)
                } label: {
                    ThemedIcon(name: "close", colorKey: "text_muted", size: 11)
                        .padding(3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起查阅提示")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(semanticSlack?.bubble ?? "是在查资料吗？先告诉我你的选择～")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(semanticSlack.map { "判定原因：\($0.reason) · 距超时 \(clockText(max(0, limit - debt)))" }
                     ?? "忽略提示继续浏览将累积分心（距超时 \(clockText(max(0, limit - debt)))）")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 6) {
                // Action 1: 临时查阅
                let grantMax = min(120, quota)
                Button {
                    overlay.expandWhitelistOptions = false
                    focus.research(expected: site)
                } label: {
                    HStack {
                        ThemedIcon(name: "lookup", colorKey: "text_on_accent", size: 13)
                        Text("临时查阅")
                        Spacer()
                        Text(researchAllowed ? (quota > 0 ? "最多 \(clockText(grantMax))" : "额度已用完") : "本次未开启")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .opacity(0.92)
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true, fullWidth: true))
                .disabled(!researchAllowed || quota <= 0)

                // Action 2: 加入本次任务白名单 (inline expand so nonactivatingPanel never steals focus)
                VStack(spacing: 4) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            overlay.expandWhitelistOptions.toggle()
                        }
                        overlay.onLayoutNeeded?()
                    } label: {
                        HStack {
                            ThemedIcon(name: "whitelist", colorKey: "text_primary", size: 13)
                            Text("加入本次任务白名单")
                            Spacer()
                            ThemedIcon(name: "dropdown", colorKey: "text_secondary", size: 11)
                                .rotationEffect(.degrees(overlay.expandWhitelistOptions ? 180 : 0))
                        }
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true, fullWidth: true))

                    if overlay.expandWhitelistOptions {
                        HStack(spacing: 6) {
                            Button {
                                overlay.expandWhitelistOptions = false
                                focus.allow(true, expected: site)
                            } label: {
                                Text("仅此页面")
                            }
                            .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true, fullWidth: true))

                            Button {
                                overlay.expandWhitelistOptions = false
                                focus.allow(false, expected: site)
                            } label: {
                                Text("整个网站")
                            }
                            .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true, fullWidth: true))
                        }
                    }
                }

                // Action 3: 返回学习
                Button {
                    overlay.expandWhitelistOptions = false
                    focus.goBack()
                } label: {
                    HStack(spacing: 5) {
                        ThemedIcon(name: "recovery", colorKey: "text_primary", size: 13)
                        Text("返回学习")
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true, fullWidth: true))
            }

        case .urgent30s(let text, let remain, let debt, let limit):
            HStack(spacing: 6) {
                ThemedBadge(
                    text: "紧急提醒 · 最后 30 秒",
                    iconName: "remind",
                    fg: p.statusUrgent30s,
                    bg: Color.white.opacity(0.85),
                    border: p.statusUrgent30s.opacity(0.45),
                    iconColorKey: "status_urgent_30s"
                )
                Spacer(minLength: 4)
                Text(clockText(remain))
                    .font(.system(size: 18, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.statusUrgent30s)
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            ThemedProgressBar(value: debt, total: limit, fillColor: p.statusUrgent30s, height: 7)
            HStack {
                Text("现在切回学习，还来得及 1:1 回收")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 6)
                Button {
                    focus.goBack()
                } label: {
                    Text("返回学习")
                }
                .buttonStyle(ThemedButtonStyle(kind: .urgent, compact: true))
            }

        case .urgent10s(let text, let remain, let debt, let limit):
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ThemedIcon(name: "distraction", rawHex: "#FFFFFF", size: 12)
                    Text("最后 10 秒 · 强化警报")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(p.statusUrgent10s))

                Spacer(minLength: 4)
                Text(clockText(remain))
                    .font(.system(size: 22, weight: .heavy).monospacedDigit())
                    .foregroundStyle(p.statusUrgent10s)
            }
            Text(text)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(p.statusUrgent10s)
                .fixedSize(horizontal: false, vertical: true)
            ThemedProgressBar(value: debt, total: limit, fillColor: p.statusUrgent10s, height: 8)
            HStack {
                Text("超时将结束本轮（不扣已有成长）")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                Spacer(minLength: 6)
                Button {
                    focus.goBack()
                } label: {
                    Text("立即返回学习")
                }
                .buttonStyle(ThemedButtonStyle(kind: .urgent, compact: true))
            }

        case .focusComplete(let title, let detail, let perfect):
            HStack(spacing: 6) {
                ThemedIcon(name: perfect ? "achievement" : "confirm", colorKey: perfect ? "status_perfect" : "status_success", size: 14)
                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(perfect ? p.statusPerfect : p.statusSuccess)
                Spacer(minLength: 4)
                Button { overlay.clearTransient() } label: {
                    ThemedIcon(name: "close", colorKey: "text_muted", size: 10)
                }.buttonStyle(.plain)
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(p.textPrimary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

        case .taskFailComfort(let title, let detail):
            HStack(spacing: 6) {
                ThemedIcon(name: "companion", colorKey: "status_fail", size: 14)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Spacer(minLength: 4)
                Button { overlay.clearTransient() } label: {
                    ThemedIcon(name: "close", colorKey: "text_muted", size: 10)
                }.buttonStyle(.plain)
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(p.textSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Floating Focus Timer & Status Widget (All 5 States × 6 Themes)

struct FocusFloatingTimerView: View {
    @ObservedObject var model: FocusManager
    @EnvironmentObject var theme: ThemeManager
    var embeddedInMainPanel: Bool = false
    var onSizeChanged: (() -> Void)? = nil

    var body: some View {
        let p = theme.palette
        if let r = model.current {
            content(run: r, p: p)
                .padding(embeddedInMainPanel ? 0 : 8)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { onSizeChanged?() }
                            .onChange(of: geo.size) { _ in onSizeChanged?() }
                    }
                )
        }
    }

    @ViewBuilder
    private func content(run r: FocusRun, p: ThemePalette) -> some View {
        if model.awaitingRecovery || model.attention == .neutral || model.attention == .unknown {
            pausedCard(run: r, p: p)
        } else if model.attention == .research {
            lookupBar(run: r, p: p)
        } else if model.attention == .violation {
            distractionCard(run: r, p: p)
        } else if r.debt > 0 {
            recoveryCard(run: r, p: p)
        } else {
            focusCard(run: r, p: p)
        }
    }

    // 1. 专注计时悬浮窗
    private func focusCard(run r: FocusRun, p: ThemePalette) -> some View {
        floatingCardFrame(borderColor: p.isCozySim ? p.borderDefault : p.borderDefault, dashed: false, fill: p.bgElevated, cozyTex: "tex_linen_cream", p: p) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 5) {
                    ThemedIcon(name: "focus", colorKey: "status_focus", size: 14)
                    Text("专注中")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                }
                Spacer()
                Text(clockText(r.duration - r.effective))
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.textPrimary)
            }
            ThemedProgressBar(value: r.effective, total: r.duration, fillColor: p.statusFocus, height: 6)
            HStack {
                Text(r.name)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text("目标 \(Int(r.duration / 60))m")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(p.textMuted)
            }
        }
    }

    // 2. 注意力回收组件 (1:1 逐秒回收 + 累计分心独立记录)
    private func recoveryCard(run r: FocusRun, p: ThemePalette) -> some View {
        floatingCardFrame(borderColor: p.statusRecovery, dashed: false, fill: p.bgElevated, cozyTex: "tex_linen_cream", p: p) {
            HStack(alignment: .center, spacing: 6) {
                ThemedBadge(
                    text: "注意力回收中 · 1:1",
                    iconName: "recovery",
                    fg: p.statusRecovery,
                    bg: p.statusRecoverySoft,
                    border: p.statusRecovery.opacity(0.35),
                    iconColorKey: "status_recovery"
                )
                Spacer(minLength: 4)
                Text(clockText(r.duration - r.effective))
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.statusRecovery)
            }
            ThemedProgressBar(value: r.effective, total: r.duration, fillColor: p.statusFocus, height: 5)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("待回收 \(clockText(r.debt)) ↓")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(p.statusRecovery)
                    Spacer()
                    Text("累计分心 \(clockText(r.violations))")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(p.textMuted)
                }
                ThemedProgressBar(value: r.debt, total: r.limit, fillColor: p.statusRecovery, height: 5)
            }
        }
    }

    // 3. 分心计时悬浮窗
    private func distractionCard(run r: FocusRun, p: ThemePalette) -> some View {
        let isUrgent10 = r.stage >= 6
        let isUrgent30 = r.stage >= 5
        let tone = isUrgent10 ? p.statusUrgent10s : (isUrgent30 ? p.statusUrgent30s : p.statusWarning)
        let soft = isUrgent10 ? p.statusUrgent10sSoft : (isUrgent30 ? p.statusUrgent30sSoft : p.statusWarningSoft)
        let toneKey = isUrgent10 ? "status_urgent_10s" : (isUrgent30 ? "status_urgent_30s" : "status_warning")

        return floatingCardFrame(borderColor: tone, dashed: false, fill: p.isMonochrome ? p.bgElevated : soft.opacity(0.55), cozyTex: "tex_kraft_peach", p: p) {
            HStack(alignment: .center, spacing: 6) {
                ThemedBadge(
                    text: "\(model.status) · 暂停",
                    iconName: "distraction",
                    fg: tone,
                    bg: Color.white.opacity(0.85),
                    border: tone.opacity(0.35),
                    iconColorKey: toneKey
                )
                Spacer(minLength: 4)
                Text(clockText(r.duration - r.effective))
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.textSecondary)
            }
            HStack {
                Text("距超时 \(clockText(max(0, r.limit - r.debt)))")
                    .font(.system(size: isUrgent10 ? 14 : 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(tone)
                Spacer()
                Text("容忍 \(clockText(r.limit))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(p.textMuted)
            }
            ThemedProgressBar(value: r.debt, total: r.limit, fillColor: tone, height: 6)
            if !model.message.isEmpty {
                Text(model.message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // 4. 临时查阅倒计时悬浮条
    private func lookupBar(run r: FocusRun, p: ThemePalette) -> some View {
        floatingCardFrame(borderColor: p.statusLookup, dashed: false, fill: p.bgElevated, cozyTex: "tex_linen_cream", p: p) {
            HStack(spacing: 6) {
                ThemedIcon(name: "lookup", colorKey: "status_lookup", size: 13)
                Text("临时查阅")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                ThemedBadge(
                    text: "分心冻结中",
                    fg: p.statusLookup,
                    bg: p.statusLookupSoft,
                    border: p.statusLookup.opacity(0.3)
                )
                Spacer(minLength: 4)
                Text(clockText(r.grant))
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.statusLookup)
            }
            ThemedProgressBar(value: r.grant, total: max(1, min(120, r.grant + r.research)), fillColor: p.statusLookup, height: 5.5)
            HStack(alignment: .center) {
                Text("剩余总额 \(clockText(r.quota))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 6)
                Button("结束查阅") {
                    model.stopResearch()
                }
                .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
            }
        }
    }

    // 5. 暂停状态组件
    private func pausedCard(run r: FocusRun, p: ThemePalette) -> some View {
        floatingCardFrame(borderColor: p.statusPaused, dashed: true, fill: p.bgCardSubtle.opacity(0.95), cozyTex: "tex_kraft_peach", p: p) {
            HStack(alignment: .center, spacing: 6) {
                ThemedIcon(name: "pause", colorKey: "status_paused", size: 13)
                Text(model.awaitingRecovery ? "等待恢复监督" : model.status)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(clockText(r.duration - r.effective))
                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                    .foregroundStyle(p.textSecondary)
            }
            Text(
                model.awaitingRecovery
                    ? "上次任务尚未结束，离开期间已暂停计时。"
                    : (model.attention == .unknown
                        ? "当前前台窗口无法读取或暂不支持该浏览器，切回学习窗口自动继续。"
                        : "主倒计时与分心回收已暂停，切回学习窗口自动继续。")
            )
            .font(.system(size: 11))
            .foregroundStyle(p.textSecondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)

            if model.awaitingRecovery {
                Button("恢复监督") {
                    model.awaitingRecovery = false
                    model.listen()
                }
                .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true, fullWidth: true))
            } else if model.attention == .unknown {
                HStack(spacing: 6) {
                    Button("检查自动化权限") {
                        NSWorkspace.shared.open(
                            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
                        )
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                    Button("返回学习") {
                        model.goBack()
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                }
            }
        }
    }

    private func floatingCardFrame<Content: View>(
        borderColor: Color,
        dashed: Bool,
        fill: Color,
        cozyTex: String,
        p: ThemePalette,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let radius = max(12, p.radiusCard)
        return VStack(alignment: .leading, spacing: 7) {
            content()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(width: embeddedInMainPanel ? nil : 246, alignment: .leading)
        .frame(maxWidth: embeddedInMainPanel ? .infinity : 246, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
                    .shadow(
                        color: embeddedInMainPanel ? Color.clear : p.shadowFloatingColor,
                        radius: embeddedInMainPanel ? 0 : p.shadowFloatingBlur * 0.45,
                        x: 0,
                        y: embeddedInMainPanel ? 0 : 4
                    )
                if p.isCozySim, let tex = theme.cozyTexture(cozyTex) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color.clear)
                        .background(TiledTextureView(image: tex, opacity: 0.22))
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                }
            }
        )
        .overlay(
            Group {
                if dashed {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(borderColor.opacity(0.85), style: StrokeStyle(lineWidth: p.isCozySim ? 1.8 : 1.4, dash: [5, 3]))
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(borderColor, lineWidth: p.isCozySim ? 2.0 : 1.4)
                }
            }
        )
    }
}

// MARK: - Overlay Coordinator (Zero-Flicker Window Management & Edge-Adaptive Positioning)

final class PetOverlayCoordinator {
    let state = PetOverlayState()
    let focus: FocusManager
    let theme: ThemeManager
    let desktop: Desktop
    let prefs: Preferences

    private(set) var bubblePanel: NSPanel?
    private(set) var timerPanel: NSPanel?
    var coStudyAnchor: (() -> (window: NSWindow, seatFraction: CGFloat)?)?
    private var bubbleController: NSHostingController<AnyView>?
    private var timerController: NSHostingController<AnyView>?
    private var lastBubbleFrame: NSRect = .zero
    private var lastTimerFrame: NSRect = .zero

    var primaryVisiblePanel: NSPanel? {
        if let b = bubblePanel, b.isVisible { return b }
        if let t = timerPanel, t.isVisible { return t }
        return nil
    }

    init(focus: FocusManager, theme: ThemeManager, desktop: Desktop, prefs: Preferences) {
        self.focus = focus
        self.theme = theme
        self.desktop = desktop
        self.prefs = prefs
        self.state.onLayoutNeeded = { [weak self] in
            DispatchQueue.main.async { self?.layout() }
        }
    }

    private func ensureBubblePanel() -> (NSPanel, NSHostingController<AnyView>) {
        if let existing = bubblePanel, let ctrl = bubbleController { return (existing, ctrl) }
        let ctrl = NSHostingController(
            rootView: AnyView(PetSpeechBubbleView(focus: focus, overlay: state).environmentObject(theme))
        )
        ctrl.sizingOptions = []
        let panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = ctrl
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        bubblePanel = panel
        bubbleController = ctrl
        return (panel, ctrl)
    }

    private func ensureTimerPanel() -> (NSPanel, NSHostingController<AnyView>) {
        if let existing = timerPanel, let ctrl = timerController { return (existing, ctrl) }
        let ctrl = NSHostingController(
            rootView: AnyView(
                FocusFloatingTimerView(
                    model: focus,
                    onSizeChanged: { [weak self] in
                        DispatchQueue.main.async { self?.layout() }
                    }
                ).environmentObject(theme)
            )
        )
        ctrl.sizingOptions = []
        let panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 262, height: 110),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = ctrl
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        timerPanel = panel
        timerController = ctrl
        return (panel, ctrl)
    }

    func layout() {
        let petVisible = desktop.panel.isVisible
        let roomAnchor = petVisible ? nil : coStudyAnchor?()
        let isCoStudyMode = !petVisible && roomAnchor != nil
        if state.coStudySupervisionOnly != isCoStudyMode {
            state.coStudySupervisionOnly = isCoStudyMode
        }

        let anchorFrame: NSRect
        let screen: NSRect
        let anchorPointX: CGFloat
        let targetLevel: NSWindow.Level
        if petVisible {
            guard let visible = desktop.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else {
                bubblePanel?.orderOut(nil)
                timerPanel?.orderOut(nil)
                return
            }
            anchorFrame = desktop.panel.frame
            screen = visible
            anchorPointX = anchorFrame.midX
            targetLevel = (prefs.top || focus.current != nil) ? .floating : .normal
        } else if let anchor = roomAnchor,
                  let visible = anchor.window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            anchorFrame = anchor.window.frame
            screen = visible
            anchorPointX = anchorFrame.minX + anchorFrame.width * anchor.seatFraction
            targetLevel = .floating
        } else {
            bubblePanel?.orderOut(nil)
            timerPanel?.orderOut(nil)
            lastBubbleFrame = .zero
            lastTimerFrame = .zero
            return
        }

        let p = theme.palette

        // 1. Speech Bubble Layout (Desktop pet: above with >= 14pt clearance; Co-Study Room: supervision alerts anchored to user's seat)
        if let kind = state.resolveBubble(for: focus), (!isCoStudyMode || kind.isSupervisionAlert) {
            let (panel, ctrl) = ensureBubblePanel()
            panel.level = targetLevel
            let padX: CGFloat = 12
            let maxContainerW = p.bubbleMaxWidth + padX * 2 + 12
            let measured = ctrl.sizeThatFits(in: CGSize(width: maxContainerW, height: 600))
            let w = min(max(ceil(measured.width), p.bubbleMinWidth + padX * 2), maxContainerW)
            let h = min(max(ceil(measured.height), 56), 520)
            let clearance = isCoStudyMode ? CGFloat(10) : max(14, p.petClearance)

            var bx: CGFloat
            if isCoStudyMode {
                bx = anchorPointX - w / 2
            } else {
                // Determine horizontal alignment (mirror near right screen edge)
                let nearRightEdge = (screen.maxX - anchorFrame.maxX) < p.mirrorThresholdRight || (anchorFrame.midX + w * 0.55 > screen.maxX)
                if nearRightEdge {
                    bx = anchorFrame.maxX - w + padX + 10
                } else {
                    bx = anchorFrame.minX - padX - 10
                }
            }
            bx = min(max(screen.minX + 6, bx), screen.maxX - w - 6)

            // Determine vertical placement
            let aboveY = anchorFrame.maxY + clearance
            let belowY = anchorFrame.minY - clearance - h
            let tailEdge: BubbleTailEdge
            let by: CGFloat
            if isCoStudyMode {
                let preferBelow = anchorFrame.midY >= screen.midY
                if preferBelow && belowY >= screen.minY + 4 {
                    tailEdge = .top
                    by = belowY
                } else if aboveY + h <= screen.maxY - 4 {
                    tailEdge = .bottom
                    by = aboveY
                } else if belowY >= screen.minY + 4 {
                    tailEdge = .top
                    by = belowY
                } else {
                    tailEdge = preferBelow ? .top : .bottom
                    by = min(max(screen.minY + 4, preferBelow ? belowY : aboveY), screen.maxY - h - 4)
                }
            } else if aboveY + h <= screen.maxY - 4 {
                tailEdge = .bottom
                by = aboveY
            } else {
                tailEdge = .top
                by = max(screen.minY + 4, belowY)
            }

            // Compute exact tail X in bubble local coordinates (excluding outer horizontal padding)
            let innerWidth = max(40, w - padX * 2)
            let rawTailX = (anchorPointX - bx) - padX
            let clampedTailX = min(max(24, rawTailX), innerWidth - 24)
            if state.tailEdge != tailEdge { state.tailEdge = tailEdge }
            if abs(state.tailX - clampedTailX) > 0.5 { state.tailX = clampedTailX }

            let nextFrame = NSRect(x: round(bx), y: round(by), width: ceil(w), height: ceil(h))
            if !framesNearlyEqual(lastBubbleFrame, nextFrame) || !panel.isVisible {
                panel.setFrame(nextFrame, display: true)
                lastBubbleFrame = nextFrame
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        } else {
            bubblePanel?.orderOut(nil)
            lastBubbleFrame = .zero
        }

        // 2. Compact Floating Focus Timer Layout (Only while desktop pet is visible & focus.current != nil)
        if petVisible, focus.current != nil {
            let pet = anchorFrame
            let (panel, ctrl) = ensureTimerPanel()
            panel.level = targetLevel
            let measured = ctrl.sizeThatFits(in: CGSize(width: 270, height: 320))
            let w = min(max(ceil(measured.width), 258), 274)
            let h = min(max(ceil(measured.height), 72), 280)
            let gap: CGFloat = 10

            // Prefer placing to the left of pet when pet is on right half of screen, or right of pet when on left half
            let placeOnLeft = pet.midX >= screen.midX
            var tx: CGFloat
            if placeOnLeft && (pet.minX - gap - w >= screen.minX + 4) {
                tx = pet.minX - gap - w
            } else if !placeOnLeft && (pet.maxX + gap + w <= screen.maxX - 4) {
                tx = pet.maxX + gap
            } else if pet.minX - gap - w >= screen.minX + 4 {
                tx = pet.minX - gap - w
            } else if pet.maxX + gap + w <= screen.maxX - 4 {
                tx = pet.maxX + gap
            } else {
                tx = min(max(screen.minX + 6, pet.midX - w / 2), screen.maxX - w - 6)
            }

            var ty = min(max(screen.minY + 4, pet.minY + 4), screen.maxY - h - 4)
            // Ensure zero overlap with bubblePanel if both are visible
            if let b = bubblePanel, b.isVisible {
                let proposed = NSRect(x: tx, y: ty, width: w, height: h)
                if proposed.intersects(b.frame) {
                    if b.frame.minY - h - 4 >= screen.minY + 4 {
                        ty = b.frame.minY - h - 4
                    } else if b.frame.maxY + 4 + h <= screen.maxY - 4 {
                        ty = b.frame.maxY + 4
                    }
                }
            }

            let nextFrame = NSRect(x: round(tx), y: round(ty), width: ceil(w), height: ceil(h))
            if !framesNearlyEqual(lastTimerFrame, nextFrame) || !panel.isVisible {
                panel.setFrame(nextFrame, display: true)
                lastTimerFrame = nextFrame
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        } else {
            timerPanel?.orderOut(nil)
            lastTimerFrame = .zero
        }
    }

    private func framesNearlyEqual(_ a: NSRect, _ b: NSRect) -> Bool {
        abs(a.origin.x - b.origin.x) < 0.6 &&
        abs(a.origin.y - b.origin.y) < 0.6 &&
        abs(a.size.width - b.size.width) < 0.6 &&
        abs(a.size.height - b.size.height) < 0.6
    }
}
