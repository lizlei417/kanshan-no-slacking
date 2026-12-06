import AppKit
import SwiftUI

// MARK: - Friends Directory (Redesigned Cozy Consumer Address Book)

@MainActor
struct CoStudyFriends: View {
    private enum Dialog: String, Identifiable {
        case login, add, requests, scenes, invite, remove, purchase
        var id: String { rawValue }
        var title: String {
            switch self {
            case .login: return "登录共学账号"
            case .add: return "添加好友"
            case .requests: return "好友申请"
            case .scenes: return "新建自习室"
            case .invite: return "邀请好友共学"
            case .remove: return "删除好友"
            case .purchase: return "购买场景"
            }
        }
    }

    private enum StatusFilter: String, CaseIterable {
        case all = "全部"
        case online = "在线"
        case focusing = "专注中"
        case offline = "离线"
    }

    @EnvironmentObject var client: CoStudyClient
    @EnvironmentObject var theme: ThemeManager
    @State private var dialog: Dialog?
    @State private var login = ""
    @State private var password = ""
    @State private var query = ""
    @State private var searched = false
    @State private var byCode = false
    @State private var filter: StatusFilter = .all
    @State private var search = ""
    @State private var received = true
    @State private var selectedScene = CoStudyClient.freeScene
    @State private var pendingPurchase = CoStudyClient.freeScene
    @ObservedObject private var economy = EconomyStore.shared
    @State private var removeFriend: CoStudyClient.JSON?
    @State private var copiedCode = false
    @State private var hoverAddButton = false
    @State private var hoverRequestsButton = false
    @State private var pinnedFriendIDs: [String] = []

    private var pinnedStorageKey: String {
        AccountSaveStorage.account == nil
            ? "co-study.v07.pinned-friends." + (client.myID.isEmpty ? "default" : client.myID)
            : AccountSaveStorage.pinsKey
    }

    private func loadPinnedFriends() {
        pinnedFriendIDs = AccountSaveStorage.defaults.stringArray(forKey: pinnedStorageKey) ?? []
    }

    private func togglePinFriend(_ id: String) {
        if let idx = pinnedFriendIDs.firstIndex(of: id) {
            pinnedFriendIDs.remove(at: idx)
        } else {
            pinnedFriendIDs.insert(id, at: 0)
        }
        AccountSaveStorage.defaults.set(pinnedFriendIDs, forKey: pinnedStorageKey)
    }

    private func unpinFriend(_ id: String) {
        if let idx = pinnedFriendIDs.firstIndex(of: id) {
            pinnedFriendIDs.remove(at: idx)
            AccountSaveStorage.defaults.set(pinnedFriendIDs, forKey: pinnedStorageKey)
        }
    }

    private var pendingRequests: [CoStudyClient.JSON] {
        client.requests.filter { $0["status"] as? String == "pending" }
    }

    private var incomingRequests: [CoStudyClient.JSON] {
        pendingRequests.filter { $0["to_id"] as? String == client.myID }
    }

    private var outgoingRequests: [CoStudyClient.JSON] {
        pendingRequests.filter { $0["from_id"] as? String == client.myID }
    }

    private var incomingCount: Int { incomingRequests.count }

    private var onlineCount: Int {
        client.allFriends.filter { online($0) }.count
    }

    private var visibleFriends: [CoStudyClient.JSON] {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return client.allFriends.filter { friend in
            let isOnline = online(friend)
            let isFocusing = ["focusing", "distracted", "warning"].contains(friend["phase"] as? String ?? "")
            let matchesText = keyword.isEmpty
                || nickname(friend).localizedCaseInsensitiveContains(keyword)
                || ((friend["is_ai_buddy"] as? Bool == true) && "ai学伴同桌机器人".localizedCaseInsensitiveContains(keyword))
            let matchesStatus: Bool = {
                switch filter {
                case .all: return true
                case .online: return isOnline
                case .focusing: return isOnline && isFocusing
                case .offline: return !isOnline
                }
            }()
            return matchesText && matchesStatus
        }.sorted { lhs, rhs in
            let lAI = lhs["is_ai_buddy"] as? Bool == true
            let rAI = rhs["is_ai_buddy"] as? Bool == true
            if lAI != rAI { return lAI }
            let lp = pinnedFriendIDs.firstIndex(of: lhs.studyUserID)
            let rp = pinnedFriendIDs.firstIndex(of: rhs.studyUserID)
            switch (lp, rp) {
            case let (l?, r?):
                if l != r { return l < r }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }
            let lr = sortRank(lhs), rr = sortRank(rhs)
            if lr != rr { return lr < rr }
            return nickname(lhs).localizedCompare(nickname(rhs)) == .orderedAscending
        }
    }

    private func sortRank(_ user: CoStudyClient.JSON) -> Int {
        guard online(user) else { return 3 }
        let phase = user["phase"] as? String ?? ""
        if ["focusing", "distracted", "warning"].contains(phase) { return 0 }
        if client.canInvite(user) { return 1 }
        return 2
    }

    var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                headerBar(p: p)

                if let me = client.me {
                    controlsBar(p: p)
                    metaStrip(me: me, p: p)
                }

                if client.room != nil && !client.hasSeat {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11.5))
                        Text("当前账号正在其他设备的自习室中。")
                            .font(.system(size: 11.5))
                    }
                    .foregroundStyle(p.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.bgCardSubtle))
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 20)
            .padding(.bottom, 10)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)

            if client.me == nil {
                signedOutView(p: p)
            } else if client.allFriends.isEmpty {
                emptyFriendsView(p: p)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if visibleFriends.isEmpty {
                            filteredEmptyView(p: p)
                        } else {
                            friendListContainer(p: p)
                        }
                        if client.friends.isEmpty && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "person.2")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textMuted)
                                Text("已内置 AI 学伴随时陪你自习，也可以添加真人好友一起共学。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textMuted)
                                Spacer(minLength: 6)
                                Button("添加好友") { open(.add) }
                                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.bgCardSubtle.opacity(0.65)))
                        }
                        feedbackBanner(p: p)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 4)
                    .padding(.bottom, 22)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }

            if client.me == nil || client.allFriends.isEmpty {
                feedbackBanner(p: p)
                    .padding(.horizontal, 26)
                    .padding(.bottom, 16)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(p.textPrimary)
        .onAppear {
            client.theme = theme
            client.restore()
            loadPinnedFriends()
        }
        .sheet(item: $dialog) { item in
            dialogShell(item)
                .environmentObject(theme)
        }
        .onChange(of: client.myID) { id in
            if !id.isEmpty && dialog == .login { dialog = nil }
            loadPinnedFriends()
        }
        .onChange(of: client.hasSeat) { seated in
            if seated && (dialog == .invite || dialog == .scenes) { dialog = nil }
        }
    }

    // MARK: - Top Header

    private func headerBar(p: ThemePalette) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("我的好友")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(p.textPrimary)

            Spacer()

            Button {
                open(client.me == nil ? .login : .add)
            } label: {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(hoverAddButton ? p.accentPrimary : p.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(hoverAddButton ? p.accentSoft.opacity(0.9) : p.bgCard.opacity(0.92))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(hoverAddButton ? p.accentPrimary.opacity(0.35) : p.borderSubtle, lineWidth: p.isCozySim ? 1.3 : 1)
                    )
            }
            .buttonStyle(.plain)
            .onHover { hoverAddButton = $0 }
            .help("添加好友")
            .accessibilityLabel("添加好友")

            Button {
                if client.me == nil {
                    open(.login)
                } else if client.hasSeat {
                    client.raiseRoom()
                } else {
                    selectedScene = CoStudyClient.freeScene
                    open(.scenes)
                }
            } label: {
                HStack(spacing: 5) {
                    if client.hasSeat {
                        Circle()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 6, height: 6)
                        Text("返回自习室")
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("新建自习室")
                    }
                }
            }
            .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
            .fixedSize()
        }
    }

    // MARK: - Search & Compact Filter

    private func controlsBar(p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(p.textMuted)
                TextField("搜索已有好友…", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.textPrimary)
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                    .fill(p.bgCard.opacity(0.9))
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                    .stroke(p.borderSubtle, lineWidth: p.isCozySim ? 1.3 : 1)
            )

            if !client.allFriends.isEmpty {
                Menu {
                    ForEach(StatusFilter.allCases, id: \.self) { option in
                        Button {
                            filter = option
                        } label: {
                            if filter == option {
                                Label(option.rawValue, systemImage: "checkmark")
                            } else {
                                Text(option.rawValue)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(filter == .all ? "全部状态" : filter.rawValue)
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .opacity(0.75)
                    }
                    .foregroundStyle(filter == .all ? p.textSecondary : p.accentPrimary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                        .fill(filter == .all ? p.bgCard.opacity(0.9) : p.accentSoft.opacity(0.8))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                        .strokeBorder(filter == .all ? p.borderSubtle : p.accentPrimary.opacity(0.32), lineWidth: 1)
                )
                .accessibilityLabel("筛选好友状态")
            }
        }
    }

    // MARK: - Subtle Directory Meta Strip

    private func metaStrip(me: CoStudyClient.JSON, p: ThemePalette) -> some View {
        HStack(spacing: 10) {
            if me["avatar_url"] is String {
                avatar(me, size: 22)
                    .accessibilityLabel(nickname(me))
            }
            HStack(spacing: 6) {
                Text("好友 \(client.allFriends.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                if onlineCount > 0 {
                    Circle()
                        .fill(p.statusFocus)
                        .frame(width: 5.5, height: 5.5)
                    Text("\(onlineCount) 人在线")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textMuted)
                }
            }

            Spacer()

            // Friend Requests Entry with Compact Badge
            Button {
                received = true
                open(.requests)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "tray")
                        .font(.system(size: 11, weight: .medium))
                    Text("好友申请")
                        .font(.system(size: 11.5, weight: .medium))
                    if incomingCount > 0 {
                        Text("\(incomingCount)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(p.textOnAccent)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(p.accentPrimary))
                    }
                }
                .foregroundStyle(incomingCount > 0 ? p.accentPrimary : p.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(hoverRequestsButton || incomingCount > 0 ? p.accentSoft.opacity(0.75) : p.bgCard.opacity(0.7))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(incomingCount > 0 ? p.accentPrimary.opacity(0.28) : p.borderSubtle, lineWidth: 0.9)
                )
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hoverRequestsButton = $0 }

            // Compact My Code Copy Pill
            if let code = me["friend_code"] as? String, !code.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    withAnimation(.easeOut(duration: 0.15)) { copiedCode = true }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        withAnimation(.easeIn(duration: 0.15)) { copiedCode = false }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copiedCode ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10))
                        Text(copiedCode ? "已复制编号" : "编号 \(code)")
                            .font(.system(size: 11, weight: .medium).monospaced())
                    }
                    .foregroundStyle(copiedCode ? p.statusFocus : p.textMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(p.bgCardSubtle.opacity(0.7)))
                }
                .buttonStyle(.plain)
                .help("点击复制我的好友编号（\(nickname(me))）")
            }

            // Quiet Account Sign-Out Trigger
            Button {
                client.logout()
            } label: {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textMuted)
                    .padding(5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("退出共学账号（\(nickname(me))）")
            .accessibilityLabel("退出共学账号")
        }
    }

    // MARK: - Friend List Container

    private func friendListContainer(p: ThemePalette) -> some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            VStack(spacing: 0) {
                ForEach(Array(visibleFriends.enumerated()), id: \.element.studyUserID) { idx, friend in
                    let isAI = friend["is_ai_buddy"] as? Bool == true
                    CoStudyFriendRow(
                        friend: friend,
                        nickname: nickname(friend),
                        statusText: isAI ? (client.isAIBuddyRoom ? "正在自习室陪你共学 · \(client.aiBuddyPersona.title)" : "在线 · \(client.aiBuddyPersona.statusLine)") : friendStatus(friend, at: timeline.date),
                        statusKind: isAI ? (client.isAIBuddyRoom ? .inRoom : .online) : friendStatusKind(friend),
                        isPinned: !isAI && pinnedFriendIDs.contains(friend.studyUserID),
                        isAIBuddy: isAI,
                        aiPersona: client.aiBuddyPersona,
                        canInvite: client.canInvite(friend),
                        busy: client.busy,
                        inSameRoom: client.peerID == friend.studyUserID,
                        avatarView: isAI ? AnyView(aiBuddyAvatar(size: 40)) : AnyView(avatar(friend, size: 40)),
                        onTogglePin: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                togglePinFriend(friend.studyUserID)
                            }
                        },
                        onInvite: {
                            if let id = friend["user_id"] as? String {
                                client.sendInvite(id)
                            }
                        },
                        onRemove: {
                            removeFriend = friend
                            open(.remove)
                        },
                        onSelectPersona: { persona in
                            client.setAIBuddyPersona(persona)
                        }
                    )
                    if idx < visibleFriends.count - 1 {
                        Rectangle()
                            .fill(p.borderSubtle.opacity(0.75))
                            .frame(height: 0.75)
                            .padding(.leading, 64)
                            .padding(.trailing, 14)
                    }
                }
            }
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .fill(p.bgCard.opacity(p.isCozySim ? 0.94 : 0.9))
                    .shadow(color: p.shadowCardColor.opacity(0.65), radius: p.isCozySim ? 0 : 6, x: 0, y: p.isCozySim ? 2 : 3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .stroke(p.borderSubtle, lineWidth: p.isCozySim ? 1.4 : 1)
            )
        }
    }

    // MARK: - Empty & Signed-Out States (Clean, Airy, No Heavy Card)

    private func emptyFriendsView(p: ThemePalette) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 18)
            kanshanIllustration(p: p, state: "idle")
            VStack(spacing: 5) {
                Text("还没有学习搭子，去认识一位新朋友吧。")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                open(.add)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 12))
                    Text("添加一位新朋友")
                }
            }
            .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
            .padding(.top, 2)
            Spacer(minLength: 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    private func signedOutView(p: ThemePalette) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 18)
            kanshanIllustration(p: p, state: "reading")
            VStack(spacing: 5) {
                Text("和朋友一起静静自习")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text("登录共学账号后，即可添加好友并开启桌面小窗自习室。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Button("登录共学账号") {
                open(.login)
            }
            .buttonStyle(ThemedButtonStyle(kind: .primary))
            .padding(.top, 4)
            Spacer(minLength: 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    private func filteredEmptyView(p: ThemePalette) -> some View {
        VStack(spacing: 8) {
            Text("没有找到匹配的好友")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(p.textSecondary)
            if filter != .all || !search.isEmpty {
                Button("显示全部好友") {
                    search = ""
                    filter = .all
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.accentPrimary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private func kanshanIllustration(p: ThemePalette, state: String) -> some View {
        ZStack {
            Circle()
                .fill(p.isCozySim ? p.clothSage.opacity(0.65) : p.accentSoft.opacity(0.55))
                .frame(width: 92, height: 92)
            Circle()
                .stroke(p.borderSubtle, lineWidth: 1)
                .frame(width: 92, height: 92)
            if let img = theme.petStaticImage(state) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 72, height: 72)
            } else {
                fallbackAvatar.frame(width: 68, height: 68)
            }
        }
    }

    @ViewBuilder
    private func feedbackBanner(p: ThemePalette) -> some View {
        if !client.message.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "sparkle")
                    .font(.system(size: 11))
                    .foregroundStyle(p.accentPrimary)
                Text(client.message)
                    .font(.system(size: 12))
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 4)
                Button {
                    client.message = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(p.bgCardSubtle.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(p.borderSubtle, lineWidth: 0.8)
            )
        }
    }

    // MARK: - Lightweight Modal Dialogs

    private func dialogShell(_ item: Dialog) -> some View {
        let p = theme.palette
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(item.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Spacer()
                Button {
                    dialog = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(p.bgCardSubtle.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }

            dialogContent(item, p: p)

            if !client.message.isEmpty {
                Text(client.message)
                    .font(.system(size: 12))
                    .foregroundStyle(p.accentPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: item == .scenes ? 560 : 390)
        .foregroundStyle(p.textPrimary)
        .background(p.bgPanel)
    }

    @ViewBuilder
    private func dialogContent(_ item: Dialog, p: ThemePalette) -> some View {
        switch item {
        case .login:
            VStack(alignment: .leading, spacing: 10) {
                Text("使用候选测试账号（如 demo01 / demo02）登录。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.textSecondary)
                themedField(placeholder: "共学账号", text: $login, p: p)
                themedSecureField(placeholder: "密码", text: $password, p: p, onSubmit: submitLogin)
                HStack {
                    Spacer()
                    Button("取消") { dialog = nil }
                        .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                    Button(client.busy ? "登录中…" : "登录", action: submitLogin)
                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                        .disabled(client.busy || login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                }
                .padding(.top, 4)
            }

        case .add:
            VStack(alignment: .leading, spacing: 12) {
                // Separate mode picker: Nickname vs Friend Code / User ID
                HStack(spacing: 6) {
                    modeChip("按昵称搜索", selected: !byCode, p: p) {
                        byCode = false
                        searched = false
                    }
                    modeChip("按编号 / ID", selected: byCode, p: p) {
                        byCode = true
                        searched = false
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    themedField(
                        placeholder: byCode ? "输入好友编号或完整用户 ID" : "输入对方完整昵称",
                        text: $query,
                        p: p,
                        icon: "magnifyingglass",
                        onSubmit: submitSearch
                    )
                    Button("搜索", action: submitSearch)
                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                        .disabled(client.busy || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if client.busy && searched {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在查找用户…")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(p.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                        } else if searched && client.hits.isEmpty && client.message.isEmpty {
                            VStack(spacing: 6) {
                                Text("没有找到匹配的用户")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(p.textSecondary)
                                Text(byCode ? "请核对好友编号或用户 ID 是否完整。" : "请确认输入了对方完整的昵称，或切换为按编号搜索。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textMuted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        } else if !searched {
                            VStack(spacing: 6) {
                                Text("输入昵称或好友编号寻找学习搭子")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(p.textMuted)
                                if let code = client.me?["friend_code"] as? String, !code.isEmpty {
                                    Text("我的好友编号：\(code)")
                                        .font(.system(size: 11.5).monospaced())
                                        .foregroundStyle(p.textSecondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                        } else {
                            ForEach(client.hits, id: \.studyUserID) { hit in
                                let id = hit.studyUserID
                                let status = requestLabel(id)
                                HStack(spacing: 10) {
                                    avatar(hit, size: 38)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(nickname(hit))
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .lineLimit(1)
                                        if let code = hit["friend_code"] as? String, !code.isEmpty {
                                            Text("编号 \(code)")
                                                .font(.system(size: 11).monospaced())
                                                .foregroundStyle(p.textMuted)
                                        }
                                    }
                                    Spacer()
                                    if status == "去处理申请" {
                                        Button("去处理") {
                                            received = true
                                            open(.requests)
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                                    } else {
                                        Button(status) {
                                            client.request(id)
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: status == "添加好友" ? .primary : .cancel, compact: true))
                                        .disabled(status != "添加好友" || client.busy)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(p.bgCard)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(p.borderSubtle, lineWidth: 0.9)
                                )
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 184)
            }

        case .requests:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    modeChip(incomingCount > 0 ? "收到的申请 (\(incomingCount))" : "收到的申请", selected: received, p: p) {
                        received = true
                    }
                    modeChip(outgoingRequests.isEmpty ? "已发出的申请" : "已发出的申请 (\(outgoingRequests.count))", selected: !received, p: p) {
                        received = false
                    }
                    Spacer()
                }

                let rows = received ? incomingRequests : outgoingRequests
                ScrollView {
                    VStack(spacing: 8) {
                        if rows.isEmpty {
                            Text(received ? "暂无收到的好友申请" : "暂无发出的好友申请")
                                .font(.system(size: 12.5))
                                .foregroundStyle(p.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 44)
                        } else {
                            ForEach(rows, id: \.studyRecordID) { row in
                                let profile = row[received ? "requester" : "recipient"] as? CoStudyClient.JSON ?? [:]
                                HStack(spacing: 10) {
                                    avatar(profile, size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(nickname(profile))
                                            .font(.system(size: 13.5, weight: .semibold))
                                        if let code = profile["friend_code"] as? String, !code.isEmpty {
                                            Text("编号 \(code)")
                                                .font(.system(size: 11).monospaced())
                                                .foregroundStyle(p.textMuted)
                                        }
                                    }
                                    Spacer()
                                    if received {
                                        Button("拒绝") {
                                            client.decideRequest(row.studyRecordID, accept: false)
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                                        Button("接受") {
                                            client.decideRequest(row.studyRecordID, accept: true)
                                        }
                                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                                    } else {
                                        Text("等待对方通过")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                                .disabled(client.busy)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(p.bgCard))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(p.borderSubtle, lineWidth: 0.9))
                            }
                        }
                    }
                }
                .frame(height: 196)
            }

        case .scenes:
            VStack(alignment: .leading, spacing: 14) {
                Text("选择一个自习场景，创建桌面陪伴自习室小窗。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.textSecondary)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(CoStudyArt.scenes, id: \.0) { id, name in
                        let unlocked = id == CoStudyClient.freeScene || client.ownedScenes.contains(id)
                        let quote = client.sceneQuote(id)
                        let active = selectedScene == id
                        Button {
                            selectedScene = id
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                ZStack(alignment: .topTrailing) {
                                    if let image = CoStudyArt.shared.image("scenes/" + id + "/thumbnail.webp") {
                                        Image(nsImage: image)
                                            .resizable()
                                            .aspectRatio(16 / 9, contentMode: .fill)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    Text(sceneBadge(id, unlocked: unlocked, quote: quote))
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(unlocked ? Color(red: 0.25, green: 0.2, blue: 0.18) : Color.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule().fill(unlocked ? Color.white.opacity(0.88) : Color.black.opacity(0.5))
                                        )
                                        .padding(5)
                                }
                                Text(name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                if !unlocked, let quote, quote.enabled {
                                    Text("\(quote.price) 看山币")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(p.textSecondary)
                                }
                            }
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(active ? p.accentSoft.opacity(0.55) : p.bgCard)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(active ? p.accentPrimary : p.borderSubtle, lineWidth: active ? 1.8 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Spacer()
                    if !canEnter, let quote = client.sceneQuote(selectedScene), quote.enabled, quote.price > 0 {
                        Button("购买场景") {
                            pendingPurchase = selectedScene
                            open(.purchase)
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                        .disabled(client.busy)
                    }
                    Button("邀请好友一起") {
                        open(.invite)
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                    .disabled(!canEnter)

                    Button("进入自习室") {
                        client.create(scene: selectedScene)
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                    .disabled(!canEnter)
                }
            }

        case .purchase:
            purchaseConfirm(sceneID: pendingPurchase, p: p, onCancel: { open(.scenes) }) {
                let scene = pendingPurchase
                client.purchaseScene(scene)
                open(.scenes)
            }

        case .invite:
            VStack(alignment: .leading, spacing: 10) {
                let eligible = client.friends.filter(client.canInvite)
                if eligible.isEmpty {
                    Text("暂时没有可邀请的在线好友，你可以先独自进入自习室等待。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(p.textSecondary)
                        .padding(.vertical, 16)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(eligible, id: \.studyUserID) { friend in
                                HStack(spacing: 10) {
                                    avatar(friend, size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(nickname(friend))
                                            .font(.system(size: 13.5, weight: .semibold))
                                        Text(friendStatus(friend, at: Date()))
                                            .font(.system(size: 11))
                                            .foregroundStyle(p.textSecondary)
                                    }
                                    Spacer()
                                    Button("邀请") {
                                        client.sendInvite(friend.studyUserID, scene: selectedScene)
                                    }
                                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                                }
                                .disabled(client.busy)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(p.bgCard))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(p.borderSubtle, lineWidth: 0.9))
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
                HStack {
                    Spacer()
                    Button("先自己进房") {
                        client.create(scene: selectedScene)
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                    .disabled(!canEnter)
                }
            }

        case .remove:
            VStack(alignment: .leading, spacing: 14) {
                Text("确定要删除好友「\(nickname(removeFriend ?? [:]))」吗？删除后将解除你们的共学好友关系。")
                    .font(.system(size: 13))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("取消") { dialog = nil }
                        .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                    Button("删除好友") {
                        if let id = removeFriend?["user_id"] as? String {
                            unpinFriend(id)
                            client.delete(id)
                        }
                        dialog = nil
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .danger, compact: true))
                }
            }
        }
    }

    // MARK: - Helpers

    private func modeChip(_ title: String, selected: Bool, p: ThemePalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? p.textOnAccent : p.textSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(selected ? p.accentPrimary : p.bgCardSubtle)
                )
        }
        .buttonStyle(.plain)
    }

    private func themedField(
        placeholder: String,
        text: Binding<String>,
        p: ThemePalette,
        icon: String? = nil,
        onSubmit: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(p.textMuted)
            }
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(p.textPrimary)
                .onSubmit { onSubmit?() }
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous).fill(p.bgInput))
        .overlay(RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous).stroke(p.borderDefault, lineWidth: 1))
    }

    private func themedSecureField(
        placeholder: String,
        text: Binding<String>,
        p: ThemePalette,
        onSubmit: (() -> Void)? = nil
    ) -> some View {
        SecureField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(p.textPrimary)
            .onSubmit { onSubmit?() }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous).fill(p.bgInput))
            .overlay(RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous).stroke(p.borderDefault, lineWidth: 1))
    }

    private var canEnter: Bool {
        !client.busy && client.room == nil && (selectedScene == CoStudyClient.freeScene || client.ownedScenes.contains(selectedScene))
    }

    private func sceneBadge(_ id: String, unlocked: Bool, quote: (price: Int, revision: String, enabled: Bool)?) -> String {
        if id == CoStudyClient.freeScene { return "免费" }
        if unlocked { return "已拥有" }
        if let quote, quote.enabled { return "未解锁" }
        return "未解锁"
    }

    @ViewBuilder
    private func purchaseConfirm(sceneID: String, p: ThemePalette, onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) -> some View {
        let name = CoStudyArt.scenes.first { $0.0 == sceneID }?.1 ?? "场景"
        let price = client.sceneQuote(sceneID)?.price ?? EconomyStore.shared.config.sceneShop.items.first { $0.id == sceneID }?.price ?? 0
        let balance = economy.coins
        let affordable = balance >= price && price > 0
        VStack(alignment: .leading, spacing: 12) {
            if let image = CoStudyArt.shared.image("scenes/" + sceneID + "/thumbnail.webp") {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .frame(height: 148)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text("购买「\(name)」后永久解锁。好友可以免费进入你已解锁的房间，但不会因此拥有这套场景。")
                .font(.system(size: 12.5))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("价格")
                Spacer()
                Text("\(price) 看山币")
                    .fontWeight(.semibold)
            }
            .font(.system(size: 13))
            HStack {
                Text("当前余额")
                Spacer()
                Text("\(balance) 看山币")
                    .fontWeight(.semibold)
                    .foregroundStyle(affordable ? p.textPrimary : Color(red: 0.72, green: 0.28, blue: 0.24))
            }
            .font(.system(size: 13))
            if !affordable {
                Text("看山币不足，这次不会扣款。")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 0.72, green: 0.28, blue: 0.24))
            }
            Text("看山币记在这台设备上，用于本次测试。它不是云端支付账本。")
                .font(.system(size: 11))
                .foregroundStyle(p.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                Button("确认购买", action: onConfirm)
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                    .disabled(!affordable || client.busy)
            }
        }
    }

    private func open(_ value: Dialog) {
        client.message = ""
        if value == .add { searched = false; query = "" }
        dialog = value
    }

    private func submitLogin() {
        let clean = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !client.busy, !clean.isEmpty, !password.isEmpty else { return }
        client.candidateLogin(clean, password: password)
        password = ""
    }

    private func submitSearch() {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !client.busy else { return }
        searched = true
        client.search(text: clean, byCode: byCode)
    }

    private func requestLabel(_ id: String) -> String {
        if id == client.myID { return "你自己" }
        if client.friends.contains(where: { $0.studyUserID == id }) { return "已是好友" }
        if pendingRequests.contains(where: { $0["to_id"] as? String == id }) { return "已申请" }
        if pendingRequests.contains(where: { $0["from_id"] as? String == id }) { return "去处理申请" }
        return "添加好友"
    }

    @ViewBuilder
    private func aiBuddyAvatar(size: CGFloat) -> some View {
        let p = theme.palette
        ZStack {
            Circle()
                .fill(p.accentSoft)
            if let img = theme.petStaticImage("reading") {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size * 0.84, height: size * 0.84)
            } else {
                chatAvatar(size: size)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(p.accentPrimary.opacity(0.32), lineWidth: 1.1))
    }

    private func avatar(_ user: CoStudyClient.JSON, size: CGFloat = 40) -> some View {
        Group {
            if let raw = user["avatar_url"] as? String, let url = URL(string: raw), url.scheme == "https" {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: size, height: size)
                            .background(theme.palette.bgCardSubtle)
                            .clipShape(Circle())
                    } else {
                        chatAvatar(size: size)
                    }
                }
            } else {
                chatAvatar(size: size)
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func chatAvatar(size: CGFloat) -> some View {
        if let image = SearchArtwork.shared.avatar(theme.currentID) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            fallbackAvatar
                .frame(width: size, height: size)
                .background(theme.palette.bgCardSubtle)
                .clipShape(Circle())
        }
    }

    private var fallbackAvatar: some View {
        Group {
            if let path = ((CoStudyArt.shared.clip("anim.idle.seated", seat: 0)?["layers"] as? [String: [String]])?["body"])?.first,
               let image = CoStudyArt.shared.image(path) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .scaleEffect(1.24)
            }
        }
    }

    private func nickname(_ user: CoStudyClient.JSON) -> String { user["nickname"] as? String ?? "好友" }
    private func online(_ user: CoStudyClient.JSON) -> Bool { user["presence"] as? String == "online" }

    private func friendStatusKind(_ user: CoStudyClient.JSON) -> FriendStatusKind {
        guard online(user) else { return .offline }
        let phase = user["phase"] as? String ?? ""
        if ["focusing", "distracted", "warning"].contains(phase) { return .focusing }
        if user["in_room"] as? Bool == true { return .inRoom }
        return .online
    }

    private func friendStatus(_ user: CoStudyClient.JSON, at now: Date) -> String {
        if !online(user) { return "离线" }
        let phase = user["phase"] as? String
        if let mins = client.focusElapsedMinutes(for: user, at: now) {
            let label = (phase == "distracted" || phase == "warning") ? "分心中" : (phase == "break" ? "休息中" : "专注中")
            return "\(label) · 已专注 \(mins) 分钟"
        }
        if let phase, phase != "ready" {
            let text = coStudyPhase(phase)
            return user["in_room"] as? Bool == true ? "\(text) · 共学中" : text
        }
        if user["in_room"] as? Bool == true { return "共学中" }
        return "在线"
    }
}

private enum FriendStatusKind {
    case focusing, inRoom, online, offline
}

@MainActor
private struct CoStudyFriendRow: View {
    @EnvironmentObject var theme: ThemeManager
    let friend: CoStudyClient.JSON
    let nickname: String
    let statusText: String
    let statusKind: FriendStatusKind
    let isPinned: Bool
    var isAIBuddy: Bool = false
    var aiPersona: AIBuddyPersona = .gentle
    let canInvite: Bool
    let busy: Bool
    let inSameRoom: Bool
    let avatarView: AnyView
    let onTogglePin: () -> Void
    let onInvite: () -> Void
    let onRemove: () -> Void
    var onSelectPersona: ((AIBuddyPersona) -> Void)? = nil

    @State private var hovering = false
    @State private var hoverMore = false

    private var dotColor: Color {
        let p = theme.palette
        switch statusKind {
        case .focusing: return p.statusFocus
        case .inRoom: return p.accentPrimary
        case .online: return Color(red: 0.36, green: 0.67, blue: 0.49)
        case .offline: return p.textMuted.opacity(0.45)
        }
    }

    var body: some View {
        let p = theme.palette
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                avatarView
                    .opacity(statusKind == .offline ? 0.72 : 1)
                Circle()
                    .fill(dotColor)
                    .frame(width: 10, height: 10)
                    .overlay(
                        Circle()
                            .stroke(hovering ? p.bgCardSubtle : p.bgCard, lineWidth: 1.8)
                    )
                    .offset(x: -2, y: -2)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    Text(nickname)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(statusKind == .offline ? p.textSecondary : p.textPrimary)
                        .lineLimit(1)
                    if isAIBuddy {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                            Text("AI 学伴")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(p.accentPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(p.accentSoft))
                        .overlay(Capsule().stroke(p.accentPrimary.opacity(0.28), lineWidth: 0.8))
                    } else if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(p.accentPrimary.opacity(0.85))
                            .help("已置顶")
                    }
                }
                Text(statusText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(statusKind == .focusing ? p.statusFocus : (statusKind == .offline ? p.textMuted : p.textSecondary))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if inSameRoom {
                Text("正在同房")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.accentPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(p.accentSoft.opacity(0.75)))
            } else {
                Button(isAIBuddy ? "一起自习" : "邀请共学", action: onInvite)
                    .buttonStyle(ThemedButtonStyle(kind: (isAIBuddy && canInvite) ? .primary : (canInvite ? .secondary : .cancel), compact: true))
                    .disabled(!canInvite || busy)
                    .opacity(canInvite ? 1 : 0.55)
            }

            Menu {
                if isAIBuddy {
                    Text("切换 AI 同桌性格")
                    ForEach(AIBuddyPersona.allCases) { persona in
                        Button {
                            onSelectPersona?(persona)
                        } label: {
                            if persona == aiPersona {
                                Label("\(persona.title)（\(persona.nickname)）", systemImage: "checkmark")
                            } else {
                                Text("\(persona.title)（\(persona.nickname)）")
                            }
                        }
                    }
                } else {
                    Button(isPinned ? "取消置顶" : "置顶好友", action: onTogglePin)
                    Divider()
                    Button("删除好友", role: .destructive, action: onRemove)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(hoverMore ? p.textPrimary : p.textMuted)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(hoverMore ? p.bgCardSubtle : Color.clear)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26, height: 26)
            .onHover { hoverMore = $0 }
            .accessibilityLabel("更多操作")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? p.bgCardSubtle.opacity(0.55) : Color.clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

private extension Dictionary where Key == String, Value == Any {
    var studyUserID: String { self["user_id"] as? String ?? "" }
    var studyRecordID: String { self["id"] as? String ?? "" }
}

// MARK: - Top Invite Banner (Main Window)

@MainActor
struct CoStudyInviteBanner: View {
    @EnvironmentObject private var client: CoStudyClient
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        let p = theme.palette
        if let invite = client.invite, let id = invite["id"] as? String {
            let profile = invite["creator"] as? CoStudyClient.JSON
            HStack(spacing: 10) {
                Circle()
                    .fill(p.accentPrimary)
                    .frame(width: 7, height: 7)
                Text("\((profile?["nickname"] as? String ?? "好友")) 邀请你一起进入自习室")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Spacer()
                Button("婉拒") { client.decideInvite(id, accept: false) }
                    .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                Button("一起自习") { client.decideInvite(id, accept: true) }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
            }
            .disabled(client.busy)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(p.bgCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(p.accentPrimary.opacity(0.32), lineWidth: 1)
            )
            .padding(.horizontal, 20)
            .padding(.top, 10)
        }
    }
}

private func coStudyPhase(_ phase: String?) -> String {
    switch phase {
    case "focusing": return "专注中"
    case "distracted": return "分心中"
    case "warning": return "专注警告"
    case "break": return "休息中"
    case "succeeded": return "专注完成"
    case "failed": return "专注失败"
    default: return "准备学习"
    }
}

// MARK: - Shared RC.9 Co-Study Art Asset Loader

@MainActor
final class CoStudyArt {
    static let shared = CoStudyArt()
    static let scenes = [
        (CoStudyClient.freeScene, "山间自习室"), ("scene.quiet_library", "静谧图书馆"),
        ("scene.corner_cafe", "街角咖啡厅"), ("scene.rainy_study", "雨夜书房"),
        ("scene.sakura_courtyard", "樱花庭院"), ("scene.snow_cabin", "雪山木屋")
    ]

    func seatRect(scene: String, index: Int) -> [CGFloat] {
        let scenes = manifest["scenes"] as? [String: CoStudyClient.JSON]
        let seats = (scenes?[scene] ?? scenes?[CoStudyClient.freeScene])?["seats"] as? [CoStudyClient.JSON]
        if let seats, seats.indices.contains(index), let rect = seats[index]["actor_rect"] as? [CGFloat], rect.count == 4 {
            return rect
        }
        return [index == 0 ? 0.155 : 0.555, 0.263, 0.29, 0.51556]
    }

    private let cache = NSCache<NSString, NSImage>()
    let root = Bundle.main.resourceURL?.appendingPathComponent("CoStudy")
    lazy var manifest: CoStudyClient.JSON = {
        guard let url = root?.appendingPathComponent("manifest.json"),
              let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? CoStudyClient.JSON ?? [:]
    }()

    func image(_ path: String) -> NSImage? {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        guard !path.contains(".."), let file = root?.appendingPathComponent(path), let image = NSImage(contentsOf: file) else { return nil }
        cache.totalCostLimit = 28 * 1024 * 1024
        let cost = (path.hasPrefix("scenes/") ? 1280 * 720 : 300 * 300) * 4
        cache.setObject(image, forKey: path as NSString, cost: cost)
        return image
    }

    func path(scene: String, layer: String) -> String? {
        let scenes = manifest["scenes"] as? [String: CoStudyClient.JSON]
        let layers = (scenes?[scene] ?? scenes?[CoStudyClient.freeScene])?["layers"] as? [String: String]
        return layers?[layer]
    }

    func clip(_ name: String, seat: Int) -> CoStudyClient.JSON? {
        let animations = manifest["animations"] as? [String: [String: CoStudyClient.JSON]]
        let variants = animations?[name] ?? animations?["anim.idle.seated"]
        return variants?["common"] ?? variants?[seat == 0 ? "left_seat" : "right_seat"]
    }
}

// MARK: - Standalone Floating Desktop Study Room View (Frameless Desktop Companion)

private struct PhraseBubbleShape: Shape {
    let cornerRadius: CGFloat
    let tailWidth: CGFloat
    let tailHeight: CGFloat

    func path(in rect: CGRect) -> Path {
        let bodyH = max(12, rect.height - tailHeight)
        let r = min(cornerRadius, min(rect.width, bodyH) / 2)
        let midX = rect.midX
        let halfTail = tailWidth / 2

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: bodyH - r))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: bodyH - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: midX + halfTail, y: bodyH))
        p.addQuadCurve(to: CGPoint(x: midX, y: rect.maxY), control: CGPoint(x: midX + halfTail * 0.25, y: rect.maxY - tailHeight * 0.25))
        p.addQuadCurve(to: CGPoint(x: midX - halfTail, y: bodyH), control: CGPoint(x: midX - halfTail * 0.25, y: rect.maxY - tailHeight * 0.25))
        p.addLine(to: CGPoint(x: rect.minX + r, y: bodyH))
        p.addArc(center: CGPoint(x: rect.minX + r, y: bodyH - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

@MainActor
private struct CoStudyPhraseBubble: View {
    let text: String
    let scale: CGFloat
    @State private var phase: Int = 0 // 0 = enter, 1 = hold, 2 = exit

    var body: some View {
        let tailH = max(5, 6 * scale)
        let tailW = max(9, 11 * scale)
        let corner = max(10, 12 * scale)
        let maxW = max(170, 220 * scale)
        let fontSize = max(10.5, min(14, 12.2 * scale))
        let padH = max(9, 11 * scale)
        let padV = max(4.5, 5.5 * scale)
        let holdNanos: UInt64 = text.count > 10 ? 3_800_000_000 : 1_900_000_000
        let bubbleShape = PhraseBubbleShape(cornerRadius: corner, tailWidth: tailW, tailHeight: tailH)

        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(Color(red: 0.24, green: 0.18, blue: 0.15))
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .frame(maxWidth: maxW)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, padH)
            .padding(.top, padV)
            .padding(.bottom, padV + tailH)
            .background(
                bubbleShape
                    .fill(Color(red: 1.0, green: 0.992, blue: 0.975, opacity: 0.96))
                    .shadow(color: Color.black.opacity(0.18), radius: 6, x: 0, y: 2)
            )
            .overlay(
                bubbleShape
                    .stroke(Color(red: 0.42, green: 0.31, blue: 0.24, opacity: 0.22), lineWidth: 0.8)
            )
            .opacity(phase == 1 ? 1 : 0)
            .offset(y: phase == 0 ? 10 : (phase == 1 ? 0 : -11))
            .scaleEffect(phase == 0 ? 0.92 : 1.0)
            .onAppear {
                withAnimation(.easeOut(duration: 0.24)) { phase = 1 }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: holdNanos)
                    withAnimation(.easeIn(duration: 0.36)) { phase = 2 }
                }
            }
    }
}

@MainActor
private struct CoStudyEmoteFloat: View {
    let contentID: String
    let scale: CGFloat
    @State private var phase: Int = 0 // 0 = enter, 1 = hold, 2 = exit

    var body: some View {
        let artSize = max(34, min(58, 44 * scale))
        Group {
            if let image = CoStudyArt.shared.image("emotes/" + contentID + ".webp") {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: artSize, height: artSize)
                    .shadow(color: Color.black.opacity(0.24), radius: 5, x: 0, y: 2)
            }
        }
        .opacity(phase == 1 ? 1 : 0)
        .offset(y: phase == 0 ? 12 : (phase == 1 ? 0 : -10))
        .scaleEffect(phase == 0 ? 0.72 : (phase == 1 ? 1.0 : 0.94))
        .onAppear {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) { phase = 1 }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_950_000_000)
                withAnimation(.easeIn(duration: 0.35)) { phase = 2 }
            }
        }
    }
}

@MainActor
final class CoStudyRoomBridge: ObservableObject {
    @Published var isTop: Bool
    @Published var showCloseConfirm: Bool = false

    init(isTop: Bool) {
        self.isTop = isTop
    }
}

@MainActor
struct CoStudyRoomView: View {
    static let cornerRadius: CGFloat = 16

    @ObservedObject var client: CoStudyClient
    @ObservedObject var bridge: CoStudyRoomBridge
    let onToggleTop: (Bool) -> Void
    let onMinimize: () -> Void
    let onRequestClose: () -> Void
    @EnvironmentObject private var theme: ThemeManager

    @State private var hoveringRoom = false
    @State private var hideEdgeControls = false
    @State private var showInvitations = false
    @State private var showPhrases = false
    @State private var showEmotes = false
    @State private var showScenes = false
    @State private var showAINote = false
    @State private var showAIPersona = false
    @State private var aiNoteDraft = ""
    @State private var purchaseSceneID: String?
    @ObservedObject private var economy = EconomyStore.shared

    // Separate slots so nickname, phrase bubble, and hand-drawn emote never collide
    @State private var activePhrases: [String: (text: String, token: String)] = [:]
    @State private var phraseExpiry: [String: Date] = [:]
    @State private var activeEmotes: [String: (id: String, token: String)] = [:]
    @State private var emoteExpiry: [String: Date] = [:]
    @State private var socialAnimClips: [String: (clip: String, until: Date)] = [:]

    @State private var started: [Int: Date] = [:]
    @State private var previous: [Int: String] = [:]
    @State private var exits: [Int: String] = [:]
    @State private var toastText: String = ""
    @State private var toastTask: Task<Void, Never>?

    private var isHost: Bool { client.room?["host_user_id"] as? String == client.myID }
    private var scene: String { client.room?["scene_id"] as? String ?? CoStudyClient.freeScene }
    private var sceneName: String { CoStudyArt.scenes.first { $0.0 == scene }?.1 ?? "自习室" }
    private var myPhase: String { client.focusSnapshot?().phase ?? "ready" }
    private var isFocusingNow: Bool { ["focusing", "distracted", "warning", "break"].contains(myPhase) }
    private var controlsVisibleOpacity: Double {
        (hoveringRoom || showInvitations || showPhrases || showEmotes || showScenes || showAINote || showAIPersona || bridge.showCloseConfirm) ? 1.0 : 0.74
    }

    var body: some View {
        let p = theme.palette
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
                stage(timeline.date)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Integrated corner floating controls (icon-only compact bottom-left + clean-mode toggle)
            VStack {
                HStack(alignment: .center, spacing: 6) {
                    if client.reconnecting {
                        reconnectingBadge
                    }
                    Spacer(minLength: 8)
                    topRightControls(p: p)
                }
                Spacer(minLength: 8)
                if !hideEdgeControls {
                    HStack(alignment: .center, spacing: 6) {
                        bottomLeftControls(p: p)
                        Spacer(minLength: 8)
                        bottomRightFocusChip(p: p)
                    }
                    .transition(.opacity)
                }
            }
            .padding(10)
            .opacity(hideEdgeControls ? (hoveringRoom ? 0.92 : 0.30) : controlsVisibleOpacity)
            .animation(.easeInOut(duration: 0.18), value: controlsVisibleOpacity)
            .animation(.easeInOut(duration: 0.18), value: hideEdgeControls)
            .animation(.easeInOut(duration: 0.18), value: hoveringRoom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .overlay {
            if bridge.showCloseConfirm {
                closeConfirmOverlay(p: p)
                    .transition(.opacity)
            } else if let purchaseSceneID {
                roomPurchaseOverlay(purchaseSceneID, p: p)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .onHover { hoveringRoom = $0 }
        .onChange(of: client.interaction?["event_id"] as? String) { eventID in
            guard let eventID,
                  let data = client.interaction?["data"] as? CoStudyClient.JSON,
                  let sender = data["sender_user_id"] as? String,
                  let contentID = data["content_id"] as? String else { return }
            let kind = data["kind"] as? String ?? (contentID.hasPrefix("emote.") ? "emote" : (contentID.hasPrefix("poke.") ? "poke" : "phrase"))
            let target = data["target_user_id"] as? String
            let companionEmote = data["companion_emote"] as? String
            presentExpression(sender: sender, target: target, kind: kind, contentID: contentID, token: eventID, companionEmote: companionEmote)
        }
        .onChange(of: client.message) { text in
            guard !text.isEmpty else { return }
            toastTask?.cancel()
            withAnimation(.easeOut(duration: 0.16)) { toastText = text }
            toastTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.2)) { toastText = "" }
            }
        }
    }

    // MARK: - Local Solo & Synced Duo Expressions

    private func triggerExpression(kind: String, contentID: String) {
        if client.peerID != nil {
            // Duo mode: use real synced backend event so server echo renders once without duplicates
            client.sendInteraction(kind, contentID)
        } else {
            // Solo mode: play full local bubble/emote & companion animation directly over own Kanshan
            let uid = client.myID.isEmpty ? "local-self" : client.myID
            presentExpression(sender: uid, target: nil, kind: kind, contentID: contentID, token: UUID().uuidString)
        }
    }

    private func presentExpression(sender: String, target: String?, kind: String, contentID: String, token: String, companionEmote: String? = nil) {
        let now = Date()
        let socialUntil = now.addingTimeInterval(2.3)

        if kind == "poke" || contentID.hasPrefix("poke.") {
            socialAnimClips[sender] = ("anim.social.look_peer", socialUntil)
            if let target {
                socialAnimClips[target] = (contentID == "poke.nudge" ? "anim.social.nudged" : "anim.social.startled", socialUntil)
            }
            let text = contentID == "poke.nudge" ? "别开小差哦！" : "你好呀！"
            activePhrases[sender] = (text, token)
            phraseExpiry[sender] = now.addingTimeInterval(2.35)
            schedulePhraseClear(for: sender, delaySeconds: 2.4)
        } else if kind == "emote" || contentID.hasPrefix("emote.") {
            if let clip = socialReactionClip(for: contentID) {
                socialAnimClips[sender] = (clip, socialUntil)
            }
            activeEmotes[sender] = (contentID, token)
            emoteExpiry[sender] = now.addingTimeInterval(2.4)
            scheduleEmoteClear(for: sender)
        } else {
            let clipSource = companionEmote ?? contentID
            if let clip = socialReactionClip(for: clipSource) {
                socialAnimClips[sender] = (clip, socialUntil)
            }
            let text = CoStudyClient.phrases.first { $0.0 == contentID }?.1 ?? contentID
            let holdSec: Double = text.count > 10 ? 4.25 : 2.35
            activePhrases[sender] = (text, token)
            phraseExpiry[sender] = now.addingTimeInterval(holdSec)
            schedulePhraseClear(for: sender, delaySeconds: holdSec + 0.08)
            if let companionEmote, companionEmote.hasPrefix("emote.") {
                activeEmotes[sender] = (companionEmote, token + "-em")
                emoteExpiry[sender] = now.addingTimeInterval(2.4)
                scheduleEmoteClear(for: sender)
            }
        }
    }

    private func socialReactionClip(for contentID: String) -> String? {
        switch contentID {
        case "emote.applause", "phrase.well_done": return "anim.social.clap"
        case "emote.blush": return "anim.social.blush"
        case "emote.heart", "emote.well_done", "emote.flower": return "anim.social.pat_happy"
        default: return nil
        }
    }

    private func schedulePhraseClear(for uid: String, delaySeconds: Double = 2.4) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            if (phraseExpiry[uid] ?? .distantPast) <= Date() {
                activePhrases.removeValue(forKey: uid)
            }
        }
    }

    private func scheduleEmoteClear(for uid: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_450_000_000)
            if (emoteExpiry[uid] ?? .distantPast) <= Date() {
                activeEmotes.removeValue(forKey: uid)
            }
        }
    }

    // MARK: - Translucent Integrated Corner Controls

    private var hudFill: Color { Color(red: 0.16, green: 0.125, blue: 0.105, opacity: 0.56) }
    private var hudStroke: Color { Color.white.opacity(0.20) }
    private var hudText: Color { Color(red: 1.0, green: 0.985, blue: 0.965) }

    private var reconnectingBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color(red: 0.95, green: 0.67, blue: 0.36))
                .frame(width: 6, height: 6)
            Text("重连中…")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.62))
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(hudFill))
        .overlay(Capsule().strokeBorder(hudStroke, lineWidth: 0.7))
        .clipShape(Capsule())
        .allowsHitTesting(false)
    }

    private func topRightControls(p: ThemePalette) -> some View {
        HStack(spacing: 5) {
            floatingIconButton(
                systemName: hideEdgeControls ? "eye" : "eye.slash",
                active: false,
                activeTint: hudText,
                tooltip: hideEdgeControls ? "显示边角按钮" : "隐藏边角按钮（纯净画面）"
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    hideEdgeControls.toggle()
                    if hideEdgeControls {
                        showPhrases = false
                        showEmotes = false
                        showScenes = false
                        showAINote = false
                        showAIPersona = false
                    }
                }
            }

            if !hideEdgeControls {
                floatingIconButton(
                    systemName: bridge.isTop ? "pin.fill" : "pin",
                    active: bridge.isTop,
                    activeTint: Color(red: 1.0, green: 0.84, blue: 0.58),
                    tooltip: bridge.isTop ? "取消置顶" : "始终置顶"
                ) {
                    bridge.isTop.toggle()
                    onToggleTop(bridge.isTop)
                }

                floatingIconButton(
                    systemName: "minus",
                    active: false,
                    activeTint: hudText,
                    tooltip: "最小化（保留席位与专注）",
                    action: onMinimize
                )

                floatingIconButton(
                    systemName: "xmark",
                    active: false,
                    activeTint: hudText,
                    tooltip: "关闭自习室",
                    action: onRequestClose
                )
            }
        }
    }

    private func floatingIconButton(
        systemName: String,
        active: Bool,
        activeTint: Color,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? activeTint : hudText.opacity(0.92))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(active ? Color(red: 0.28, green: 0.21, blue: 0.17, opacity: 0.78) : hudFill)
                )
                .overlay(
                    Circle()
                        .strokeBorder(active ? activeTint.opacity(0.45) : hudStroke, lineWidth: 0.75)
                )
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }

    private func bottomLeftControls(p: ThemePalette) -> some View {
        HStack(spacing: 5) {
            // 1. Quick Phrases (Icon-only compact circle, always enabled in solo & duo mode)
            floatingCompactIcon(icon: "text.bubble", active: showPhrases, tooltip: "快捷短语") {
                showPhrases.toggle()
            }
            .popover(isPresented: $showPhrases, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(CoStudyClient.phrases, id: \.0) { id, title in
                        Button {
                            triggerExpression(kind: "phrase", contentID: id)
                            showPhrases = false
                        } label: {
                            Text(title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.bgCard))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .frame(width: 158)
                .background(p.bgPanel)
            }

            // 2. Hand-Drawn Emotes (Icon-only compact circle, always enabled in solo & duo mode)
            floatingCompactIcon(icon: "face.smiling", active: showEmotes, tooltip: "手绘表情") {
                showEmotes.toggle()
            }
            .popover(isPresented: $showEmotes, arrowEdge: .top) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 5), count: 5), spacing: 5) {
                    ForEach(CoStudyClient.emotes, id: \.0) { id, title in
                        Button {
                            triggerExpression(kind: "emote", contentID: id)
                            showEmotes = false
                        } label: {
                            if let image = CoStudyArt.shared.image("emotes/" + id + ".webp") {
                                Image(nsImage: image)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .frame(width: 30, height: 30)
                                    .padding(5)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.bgCardSubtle))
                            }
                        }
                        .buttonStyle(.plain)
                        .help(title)
                        .accessibilityLabel(title)
                    }
                }
                .padding(10)
                .background(p.bgPanel)
            }

            // 3. Switch Owned Study Scene (Icon-only compact circle)
            floatingCompactIcon(icon: "photo", active: showScenes, tooltip: "切换场景") {
                showScenes.toggle()
            }
            .popover(isPresented: $showScenes, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isHost ? "切换自习室场景" : "当前场景（由房主切换）")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .padding(.horizontal, 4)
                    ForEach(CoStudyArt.scenes, id: \.0) { id, name in
                        let owned = id == CoStudyClient.freeScene || client.ownedScenes.contains(id)
                        let quote = client.sceneQuote(id)
                        let current = id == scene
                        Button {
                            if owned {
                                client.changeScene(id)
                                showScenes = false
                            } else if isHost, quote?.enabled == true {
                                purchaseSceneID = id
                                showScenes = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if let thumb = CoStudyArt.shared.image("scenes/" + id + "/thumbnail.webp") {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(16 / 9, contentMode: .fill)
                                        .frame(width: 38, height: 22)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(name)
                                        .font(.system(size: 12, weight: current ? .semibold : .medium))
                                        .foregroundStyle(p.textPrimary)
                                    if !owned, let quote, quote.enabled {
                                        Text("\(quote.price) 看山币")
                                            .font(.system(size: 10))
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                                Spacer(minLength: 6)
                                if current {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(p.accentPrimary)
                                } else if !owned {
                                    Text(isHost && quote?.enabled == true ? "购买" : "未解锁")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(p.textMuted)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(current ? p.accentSoft.opacity(0.65) : p.bgCard)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!isHost || current || client.reconnecting || (!owned && quote?.enabled != true))
                    }
                }
                .padding(10)
                .frame(width: 248)
                .background(p.bgPanel)
            }

            if client.isAIBuddyRoom {
                // 4. Pass a Note / Free-text AI Chat
                floatingCompactIcon(icon: "paperplane", active: showAINote, tooltip: "给 AI 同桌递纸条聊天") {
                    showAINote.toggle()
                }
                .popover(isPresented: $showAINote, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(p.accentPrimary)
                            Text("给\(client.aiBuddyPersona.nickname)递张纸条")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Spacer()
                            Text(client.aiBuddyPersona.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(p.accentPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(p.accentSoft))
                        }

                        HStack(spacing: 6) {
                            ThemedTextField(placeholder: "想聊点什么、求助或打气…", text: $aiNoteDraft)
                            Button("发送") {
                                let msg = aiNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !msg.isEmpty else { return }
                                client.sendAIBuddyNote(msg)
                                aiNoteDraft = ""
                                showAINote = false
                            }
                            .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                            .disabled(aiNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("快捷纸条")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(p.textMuted)
                            ForEach(CoStudyAIBuddyService.quickNotes, id: \.self) { note in
                                Button {
                                    client.sendAIBuddyNote(note)
                                    showAINote = false
                                } label: {
                                    Text(note)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5.5)
                                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(p.bgCard))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(11)
                    .frame(width: 264)
                    .background(p.bgPanel)
                }

                // 5. Switch AI Buddy Persona
                floatingCompactIcon(icon: "sparkles", active: showAIPersona, tooltip: "切换 AI 同桌性格（当前：\(client.aiBuddyPersona.title)）") {
                    showAIPersona.toggle()
                }
                .popover(isPresented: $showAIPersona, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("切换 AI 同桌性格")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.textMuted)
                            .padding(.horizontal, 4)
                        ForEach(AIBuddyPersona.allCases) { persona in
                            let selected = persona == client.aiBuddyPersona
                            Button {
                                client.setAIBuddyPersona(persona)
                                showAIPersona = false
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(persona.title) · \(persona.nickname)")
                                            .font(.system(size: 12, weight: selected ? .bold : .medium))
                                            .foregroundStyle(p.textPrimary)
                                        Text(persona.subtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(p.textMuted)
                                    }
                                    Spacer(minLength: 6)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(p.accentPrimary)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? p.accentSoft.opacity(0.68) : p.bgCard)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .frame(width: 224)
                    .background(p.bgPanel)
                }
            }
        }
    }

    private func bottomRightFocusChip(p: ThemePalette) -> some View {
        Button {
            client.openFocus?()
        } label: {
            HStack(spacing: 5) {
                if isFocusingNow {
                    Circle()
                        .fill(myPhase == "warning" ? Color(red: 0.96, green: 0.48, blue: 0.45) : (myPhase == "break" ? Color(red: 0.65, green: 0.80, blue: 0.94) : Color(red: 0.52, green: 0.85, blue: 0.60)))
                        .frame(width: 6, height: 6)
                    Text(myPhase == "break" ? "已暂停" : coStudyPhase(myPhase))
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("开始专注")
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(hudText)
            .padding(.horizontal, 10)
            .frame(height: 25)
            .background(
                Capsule()
                    .fill(isFocusingNow ? hudFill : p.accentPrimary.opacity(0.86))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isFocusingNow ? hudStroke : Color.white.opacity(0.28), lineWidth: 0.75)
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(isFocusingNow ? "查看当前专注任务" : "打开主面板开始专注")
    }

    private func floatingCompactIcon(
        icon: String,
        active: Bool,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hudText)
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(active ? Color(red: 0.28, green: 0.21, blue: 0.17, opacity: 0.84) : hudFill)
                )
                .overlay(
                    Circle()
                        .strokeBorder(active ? Color.white.opacity(0.45) : hudStroke, lineWidth: 0.75)
                )
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }

    // MARK: - Inline Close Confirmation Overlay

    private func roomPurchaseOverlay(_ sceneID: String, p: ThemePalette) -> some View {
        let name = CoStudyArt.scenes.first { $0.0 == sceneID }?.1 ?? "场景"
        let price = client.sceneQuote(sceneID)?.price ?? 0
        let affordable = economy.coins >= price && price > 0
        return ZStack {
            Color.black.opacity(0.38)
                .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
                .onTapGesture { purchaseSceneID = nil }
            VStack(alignment: .leading, spacing: 8) {
                Text("购买「\(name)」")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Text("价格 \(price) 看山币 · 当前余额 \(economy.coins)")
                    .font(.system(size: 12))
                    .foregroundStyle(p.textSecondary)
                Text(affordable ? "购买后会立即切换到这个场景，并同步给房间里的好友。不会重复扣款。" : "看山币不足，这次不会扣款。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(affordable ? p.textSecondary : Color(red: 0.72, green: 0.28, blue: 0.24))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("取消") { purchaseSceneID = nil }
                        .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                    Button("确认购买") {
                        let id = sceneID
                        purchaseSceneID = nil
                        client.purchaseScene(id, activateInRoom: true)
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                    .disabled(!affordable || client.busy)
                }
            }
            .padding(16)
            .frame(width: 320)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.bgPanel))
        }
    }

    private func closeConfirmOverlay(p: ThemePalette) -> some View {
        ZStack {
            Color.black.opacity(0.38)
                .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.14)) { bridge.showCloseConfirm = false }
                }

            VStack(spacing: 10) {
                Text("关闭自习室窗口")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Text("最小化可保留席位与当前专注；离开将退出本次共学并恢复桌面刘看山。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 7) {
                    Button("取消") {
                        withAnimation(.easeOut(duration: 0.14)) { bridge.showCloseConfirm = false }
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))

                    Button("最小化") {
                        bridge.showCloseConfirm = false
                        onMinimize()
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))

                    Button("离开自习室") {
                        bridge.showCloseConfirm = false
                        client.leave()
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .danger, compact: true))
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .frame(maxWidth: 300)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(p.bgElevated)
                    .shadow(color: Color.black.opacity(0.24), radius: 14, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(p.borderDefault, lineWidth: 1)
            )
            .padding(14)
        }
    }

    // MARK: - Invite Popover (Empty Seat)

    private var invitePicker: some View {
        let p = theme.palette
        let eligible = client.friends.filter(client.canInvite)
        return VStack(alignment: .leading, spacing: 7) {
            Text("邀请在线好友")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(p.textMuted)
            if eligible.isEmpty {
                Text("暂无可邀请的在线好友")
                    .font(.system(size: 12))
                    .foregroundStyle(p.textSecondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(eligible, id: \.studyUserID) { friend in
                    Button {
                        client.sendInvite(friend.studyUserID)
                        showInvitations = false
                    } label: {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(p.statusFocus)
                                .frame(width: 6, height: 6)
                            Text(friend["nickname"] as? String ?? "好友")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Spacer(minLength: 8)
                            Text("邀请")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(p.accentPrimary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(minWidth: 185)
        .background(p.bgPanel)
    }

    // MARK: - RC.9 Stage Rendering (Untinted Original Artwork, Full Bleed 16:9)

    private func artName(_ member: CoStudyClient.JSON?, _ date: Date) -> String {
        let focus = member?["focus"] as? CoStudyClient.JSON
        if focus?["phase"] as? String == "warning" {
            return focus?["animation_id"] as? String ?? "anim.warning.urgent"
        }
        if let uid = member?["user_id"] as? String,
           let social = socialAnimClips[uid],
           social.until > date {
            return social.clip
        }
        let phaseAge = (focus?["sampled_at"] as? String).flatMap(CoStudyClient.date)
            .map { max(0, date.timeIntervalSince($0)) } ?? 0
        switch focus?["phase"] as? String {
        case "focusing": return focus?["animation_id"] as? String ?? "anim.study.write"
        case "distracted": return ["anim.distracted.look_around", "anim.distracted.daydream", "anim.distracted.phone"][Int(phaseAge / 8) % 3]
        case "break": return phaseAge < 5 ? "anim.break.stretch" : "anim.break.nap"
        case "succeeded": return focus?["quality"] as? String == "perfect" ? "anim.result.perfect" : "anim.result.success"
        case "failed": return "anim.result.failed"
        default: return "anim.idle.seated"
        }
    }

    private func stage(_ date: Date) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let seats = client.room?["seats"] as? [CoStudyClient.JSON] ?? []
            ZStack {
                sceneLayer(scene, "background", w, h)
                sceneLayer(scene, "chairs", w, h)
                ForEach(0..<2, id: \.self) { i in
                    let member = seats.indices.contains(i) ? seats[i]["member"] as? CoStudyClient.JSON : nil
                    if member != nil { actorLayer("body", i, member, w, h, date) }
                }
                sceneLayer(scene, "desktop", w, h)
                sceneLayer(scene, "desk_front", w, h)
                ForEach(0..<2, id: \.self) { i in
                    if seats.indices.contains(i), let member = seats[i]["member"] as? CoStudyClient.JSON {
                        actorLayer("props", i, member, w, h, date)
                        actorLayer("hands", i, member, w, h, date)
                        tags(i, member, w, h, date)
                    } else {
                        emptySeatBadge(seatIndex: i, w: w, h: h)
                    }
                }

                if !toastText.isEmpty {
                    Text(toastText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(Color.black.opacity(0.62)))
                        .position(x: w / 2, y: h * 0.88)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .onAppear {
                for i in 0..<2 {
                    started[i] = date
                    if seats.indices.contains(i) {
                        previous[i] = artName(seats[i]["member"] as? CoStudyClient.JSON, date)
                    }
                }
            }
            .onChange(of: seats.map { artName($0["member"] as? CoStudyClient.JSON, date) }) { names in
                for (i, name) in names.enumerated() where previous[i] != name {
                    exits[i] = previous[i]
                    started[i] = Date()
                    previous[i] = name
                }
            }
        }
    }

    private func emptySeatBadge(seatIndex: Int, w: CGFloat, h: CGFloat) -> some View {
        let x = w * (seatIndex == 0 ? 0.30 : 0.70)
        let fontSize = max(10.5, min(13, w * 0.021))
        return Group {
            if client.hasOutgoingInvite {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini).colorScheme(.dark)
                    Text("等待好友回应…")
                }
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(hudText)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Capsule().fill(hudFill))
                .overlay(Capsule().strokeBorder(hudStroke, lineWidth: 0.75))
            } else {
                Button {
                    showInvitations.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: fontSize * 0.88, weight: .bold))
                        Text("邀请好友")
                            .font(.system(size: fontSize, weight: .semibold))
                    }
                    .foregroundStyle(hudText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .background(Capsule().fill(hudFill))
                    .overlay(Capsule().strokeBorder(hudStroke, lineWidth: 0.75))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!isHost || client.reconnecting)
                .popover(isPresented: $showInvitations, arrowEdge: .bottom) {
                    invitePicker
                }
            }
        }
        .position(x: x, y: h * 0.50)
    }

    private func sceneLayer(_ scene: String, _ layer: String, _ w: CGFloat, _ h: CGFloat) -> some View {
        Group {
            if let path = CoStudyArt.shared.path(scene: scene, layer: layer),
               let image = CoStudyArt.shared.image(path) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: w, height: h)
            }
        }
        .allowsHitTesting(false)
    }

    private func actorLayer(_ layer: String, _ i: Int, _ member: CoStudyClient.JSON?, _ w: CGFloat, _ h: CGFloat, _ date: Date) -> some View {
        let animID = artName(member, date)
        let current = CoStudyArt.shared.clip(animID, seat: i) ?? [:]
        let entry = current["entry"] as? CoStudyClient.JSON
        let isWarning = (member?["focus"] as? CoStudyClient.JSON)?["phase"] as? String == "warning"
        let exit = isWarning ? nil : exits[i].flatMap {
            CoStudyArt.shared.clip($0, seat: i)?["entry"] as? CoStudyClient.JSON
        }
        let elapsed = max(0, date.timeIntervalSince(started[i] ?? date))
        let exitTime = Double((exit?["durations_ms"] as? [Int] ?? []).reduce(0, +)) / 1000
        let entryTime = Double((entry?["durations_ms"] as? [Int] ?? []).reduce(0, +)) / 1000
        let isMainClip = elapsed >= exitTime + entryTime
        let clip = elapsed < exitTime ? exit ?? current : elapsed < exitTime + entryTime ? entry ?? current : current
        let paths = (clip["layers"] as? [String: [String]])?[layer] ?? []
        let time = elapsed < exitTime ? exitTime - elapsed : elapsed < exitTime + entryTime ? elapsed - exitTime : elapsed - exitTime - entryTime
        let durations = clip["durations_ms"] as? [Int] ?? []
        let total = Double(durations.reduce(0, +))
        let isLoopingState = animID.hasPrefix("anim.study.")
            || animID.hasPrefix("anim.distracted.")
            || animID.hasPrefix("anim.warning.")
            || animID.hasPrefix("anim.idle.")
            || animID == "anim.break.nap"
        let shouldLoop = isMainClip && ((clip["loop"] is [Int]) || isLoopingState)
        var remaining = max(0, time * 1000)
        if total > 0, shouldLoop {
            remaining.formTruncatingRemainder(dividingBy: total)
        }
        var idx = 0
        for duration in durations.dropLast() {
            if remaining < Double(duration) { break }
            remaining -= Double(duration)
            idx += 1
        }
        let rect = CoStudyArt.shared.seatRect(scene: scene, index: i)
        return Group {
            if paths.indices.contains(idx), let image = CoStudyArt.shared.image(paths[idx]) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: w * rect[2], height: h * rect[3])
                    .position(x: w * (rect[0] + rect[2] / 2), y: h * (rect[1] + rect[3] / 2))
            }
        }
        .allowsHitTesting(false)
    }

    private func tags(_ i: Int, _ member: CoStudyClient.JSON, _ w: CGFloat, _ h: CGFloat, _ date: Date) -> some View {
        let uid = member["user_id"] as? String ?? ""
        let focus = member["focus"] as? CoStudyClient.JSON
        let phase = focus?["phase"] as? String
        let frozen = member["connection"] as? String == "reconnecting" || client.reconnecting
        let base = focus?["elapsed_seconds"] as? Int ?? 0
        let stamp = (focus?["sampled_at"] as? String).flatMap(CoStudyClient.date) ?? date
        let delta = !frozen && (focus?["advancing"] as? Bool) == true ? Int(max(0, min(35, date.timeIntervalSince(stamp)))) : 0
        let mins = max(0, (base + delta) / 60)
        let x = w * (i == 0 ? 0.30 : 0.70)
        let scale = max(0.76, min(1.25, w / 544.0))
        let nameSize = max(10, min(13.5, 11.2 * scale))
        let timerSize = max(9.5, min(12.5, 10.5 * scale))

        // On-demand timer visibility: hidden when no focus task is running (phase == nil / "ready")
        let showTimer: Bool = {
            guard let phase else { return false }
            return ["focusing", "distracted", "warning", "break", "succeeded", "failed"].contains(phase)
        }()

        let timerLabel: String = {
            let reconnectSuffix = frozen ? " · 重连中" : ""
            switch phase {
            case "focusing":
                let extra = focus?["activity"] as? String == "research" ? " · 查阅中" : ""
                return "已专注 \(mins) 分钟\(extra)\(reconnectSuffix)"
            case "break":
                return "已专注 \(mins) 分钟 · 已暂停\(reconnectSuffix)"
            case "distracted":
                return "已专注 \(mins) 分钟 · 分心中\(reconnectSuffix)"
            case "warning":
                return "已专注 \(mins) 分钟 · 提醒中\(reconnectSuffix)"
            case "succeeded":
                let tag = focus?["quality"] as? String == "perfect" ? "完美专注" : "已完成"
                return "\(tag) · \(mins) 分钟"
            case "failed":
                return "专注结束"
            default:
                return ""
            }
        }()

        let dotColor: Color = {
            if frozen { return Color(red: 0.95, green: 0.67, blue: 0.36) }
            switch phase {
            case "focusing": return Color(red: 0.52, green: 0.85, blue: 0.60)
            case "distracted": return Color(red: 0.96, green: 0.72, blue: 0.44)
            case "warning": return Color(red: 0.98, green: 0.48, blue: 0.45)
            case "break": return Color(red: 0.64, green: 0.82, blue: 0.96)
            case "succeeded": return Color(red: 0.96, green: 0.80, blue: 0.44)
            default: return Color(white: 0.78)
            }
        }()

        let isAlert = phase == "warning" || phase == "distracted"
        let emoteX = x + (i == 0 ? w * 0.115 : -w * 0.115)

        return ZStack {
            // Peer poke hit area (only when another user is seated)
            if uid != client.myID {
                Button {
                    client.sendInteraction("poke", "poke.auto")
                } label: {
                    Rectangle().fill(.clear).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: w * 0.20, height: h * 0.44)
                .position(x: x, y: h * 0.51)
                .help("点击戳一戳 / 提醒 \(member["nickname"] as? String ?? "好友")")
                .accessibilityLabel("戳戳 " + (member["nickname"] as? String ?? "好友"))
            }

            // 1. Persistent User Nickname Badge (warm dark translucent plate, distinct from chat bubbles)
            Text(member["nickname"] as? String ?? "好友")
                .font(.system(size: nameSize, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(Color(red: 1.0, green: 0.978, blue: 0.95))
                .padding(.horizontal, 8.5)
                .padding(.vertical, 2.8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(red: 0.20, green: 0.15, blue: 0.12, opacity: 0.68))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.65)
                )
                .frame(maxWidth: w * 0.30)
                .position(x: x, y: h * 0.235)
                .allowsHitTesting(false)

            // 2. On-Demand Focus Timer Badge (only visible when user has an active/settling focus task)
            if showTimer {
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: max(5, 5.8 * scale), height: max(5, 5.8 * scale))
                    Text(timerLabel)
                        .font(.system(size: timerSize, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                }
                .foregroundStyle(Color(red: 1.0, green: 0.985, blue: 0.965))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            isAlert
                            ? Color(red: 0.66, green: 0.20, blue: 0.18, opacity: 0.80)
                            : Color(red: 0.18, green: 0.14, blue: 0.12, opacity: 0.64)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isAlert ? Color(red: 1.0, green: 0.72, blue: 0.68, opacity: 0.42) : Color.white.opacity(0.18),
                            lineWidth: 0.65
                        )
                )
                .position(x: x, y: h * 0.83)
                .allowsHitTesting(false)
            }

            // 3. Chat Phrase Speech Bubble (light bubble with pointer tail, positioned above nickname)
            if let phrase = activePhrases[uid] {
                CoStudyPhraseBubble(text: phrase.text, scale: scale)
                    .id(phrase.token)
                    .position(x: x, y: h * 0.115)
                    .allowsHitTesting(false)
            }

            // 4. Bare Hand-Drawn Emote Sticker (no white plate, drops beside ear when a phrase bubble is visible)
            if let emote = activeEmotes[uid] {
                CoStudyEmoteFloat(contentID: emote.id, scale: scale)
                    .id(emote.token)
                    .position(x: emoteX, y: activePhrases[uid] != nil ? h * 0.27 : h * 0.155)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Standalone Companion Window Controller (Frameless, Transparent Rounded 16:9, Non-Activating)

private final class CoStudyRoomPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CoStudyWindows: NSObject, NSWindowDelegate {
    private static let boundsKey = "co-study.v07.room-window.v3"
    private static let defaultWidth: CGFloat = 544
    private static let minWidth: CGFloat = 400
    private static let maxWidth: CGFloat = 960

    private var roomWindow: NSPanel?
    private var bridge: CoStudyRoomBridge?
    private var inviteWindow: NSPanel?
    private var client: CoStudyClient?
    private var presenting = false

    var onRoomLayoutChanged: (() -> Void)?
    var activeRoomWindow: NSWindow? {
        guard presenting, let window = roomWindow, window.isVisible, !window.isMiniaturized else { return nil }
        return window
    }

    private static func height(forWidth width: CGFloat) -> CGFloat {
        round(width * 9.0 / 16.0)
    }

    private func loadSavedState() -> (frame: NSRect?, isTop: Bool) {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.boundsKey) else {
            return (nil, true)
        }
        let isTop = saved["isTop"] as? Bool ?? true
        guard let x = saved["x"] as? Double,
              let y = saved["y"] as? Double,
              let rawW = saved["width"] as? Double else {
            return (nil, isTop)
        }
        let width = min(Self.maxWidth, max(Self.minWidth, CGFloat(rawW)))
        let height = Self.height(forWidth: width)
        let candidate = NSRect(x: CGFloat(x), y: CGFloat(y), width: width, height: height)
        return (validatedFrame(candidate), isTop)
    }

    private func saveWindowState() {
        guard let window = roomWindow else { return }
        let frame = window.frame
        UserDefaults.standard.set([
            "x": Double(frame.origin.x),
            "y": Double(frame.origin.y),
            "width": Double(frame.size.width),
            "isTop": bridge?.isTop ?? true
        ], forKey: Self.boundsKey)
    }

    private func validatedFrame(_ candidate: NSRect) -> NSRect? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        for screen in screens {
            let visible = screen.visibleFrame
            let intersection = visible.intersection(candidate)
            if intersection.width >= 140 && intersection.height >= 90 {
                let clampedX = min(visible.maxX - 80, max(visible.minX - candidate.width + 80, candidate.origin.x))
                let clampedY = min(visible.maxY - 60, max(visible.minY, candidate.origin.y))
                return NSRect(x: clampedX, y: clampedY, width: candidate.width, height: candidate.height)
            }
        }
        return nil
    }

    private func defaultCompanionFrame() -> NSRect {
        let width = Self.defaultWidth
        let height = Self.height(forWidth: width)
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let x = visible.maxX - width - 24
        let y = visible.minY + 24
        return NSRect(x: max(visible.minX + 12, x), y: max(visible.minY + 12, y), width: width, height: height)
    }

    func display(room: CoStudyClient.JSON?, client: CoStudyClient) {
        guard room != nil else {
            saveWindowState()
            presenting = false
            roomWindow?.orderOut(nil)
            roomWindow = nil
            bridge = nil
            onRoomLayoutChanged?()
            return
        }
        guard roomWindow == nil, let theme = client.theme else { return }
        self.client = client

        let saved = loadSavedState()
        let initialFrame = saved.frame ?? defaultCompanionFrame()
        let roomBridge = CoStudyRoomBridge(isTop: saved.isTop)
        self.bridge = roomBridge

        let panel = CoStudyRoomPanel(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = ""
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = saved.isTop ? .floating : .normal
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentAspectRatio = NSSize(width: 16, height: 9)
        panel.minSize = NSSize(width: Self.minWidth, height: Self.height(forWidth: Self.minWidth))
        panel.maxSize = NSSize(width: Self.maxWidth, height: Self.height(forWidth: Self.maxWidth))
        panel.delegate = self

        let rootView = CoStudyRoomView(
            client: client,
            bridge: roomBridge,
            onToggleTop: { [weak self, weak panel] yes in
                panel?.level = yes ? .floating : .normal
                self?.saveWindowState()
            },
            onMinimize: { [weak panel] in
                panel?.miniaturize(nil)
            },
            onRequestClose: { [weak roomBridge] in
                withAnimation(.easeOut(duration: 0.14)) {
                    roomBridge?.showCloseConfirm = true
                }
            }
        ).environmentObject(theme)

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        panel.setFrame(initialFrame, display: true)

        roomWindow = panel
        presenting = true
        panel.orderFront(nil)
        onRoomLayoutChanged?()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender === roomWindow else { return frameSize }
        let clampedW = min(Self.maxWidth, max(Self.minWidth, frameSize.width))
        return NSSize(width: clampedW, height: Self.height(forWidth: clampedW))
    }

    func windowDidResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === roomWindow else { return }
        onRoomLayoutChanged?()
    }

    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === roomWindow else { return }
        saveWindowState()
        onRoomLayoutChanged?()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === roomWindow else { return }
        saveWindowState()
        onRoomLayoutChanged?()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === roomWindow else { return }
        onRoomLayoutChanged?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === roomWindow else { return }
        onRoomLayoutChanged?()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard presenting, sender === roomWindow else { return true }
        withAnimation(.easeOut(duration: 0.14)) {
            bridge?.showCloseConfirm = true
        }
        return false
    }

    func showInvite(_ invite: CoStudyClient.JSON?, desktop: NSPanel, client: CoStudyClient) {
        if let old = inviteWindow {
            old.parent?.removeChildWindow(old)
            old.orderOut(nil)
        }
        inviteWindow = nil
        guard let invite, let id = invite["id"] as? String, desktop.isVisible, let theme = client.theme else { return }
        let name = (invite["creator"] as? CoStudyClient.JSON)?["nickname"] as? String ?? "好友"
        let p = theme.palette
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 248, height: 88),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: VStack(spacing: 8) {
            Text("\(name) 邀请你一起自习")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
            HStack(spacing: 8) {
                Button("婉拒") { client.decideInvite(id, accept: false) }
                    .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                Button("一起自习") { client.decideInvite(id, accept: true) }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: 244, height: 84)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(p.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(p.borderDefault, lineWidth: 1)
        )
        .environmentObject(theme))

        let visible = desktop.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? desktop.frame
        let x = min(visible.maxX - 248, max(visible.minX, desktop.frame.midX - 124))
        let y = min(visible.maxY - 88, desktop.frame.maxY + 6)
        panel.setFrameOrigin(NSPoint(x: x, y: y - 8))
        panel.alphaValue = 0
        inviteWindow = panel
        desktop.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    func raiseRoom() {
        guard let window = roomWindow else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        reclampToVisibleScreen()
        window.orderFront(nil)
    }

    func reclampToVisibleScreen() {
        guard let window = roomWindow, !window.isMiniaturized else { return }
        let target = validatedFrame(window.frame) ?? defaultCompanionFrame()
        if target != window.frame {
            window.setFrame(target, display: true)
            saveWindowState()
        }
    }
}
