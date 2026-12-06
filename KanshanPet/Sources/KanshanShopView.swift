import AppKit
import SwiftUI

enum ShopFilterTab: String, CaseIterable, Hashable {
    case all = "全部"
    case furniture = "家具"
    case decoration = "装饰"
    case food = "零食"
}

/// Independent 6-theme modal shop overlay (no extra sidebar tab; preserves cottage state on close).
struct KanshanShopOverlay: View {
    @Binding var isPresented: Bool
    @ObservedObject var layoutStore: RoomLayoutStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var economy: EconomyStore

    @State private var filter: ShopFilterTab = .all
    @State private var pendingFurnitureConfirm: FurnitureCatalogItem? = nil
    @State private var confirmingPurchase = false
    @State private var feedbackMessage: String? = nil
    @State private var feedbackTimer: Timer? = nil

    #if DEBUG
    static let debugControlNotification = Notification.Name("KanshanShopDebugControl")
    #endif

    private var activeFilter: ShopFilterTab { filter }
    private var activePendingConfirm: FurnitureCatalogItem? { pendingFurnitureConfirm }

    private var filteredFurniture: [FurnitureCatalogItem] {
        switch activeFilter {
        case .all:
            return economy.config.furnitureCatalog
        case .furniture:
            return economy.config.furnitureCatalog.filter { $0.shopCategory == .furniture }
        case .decoration:
            return economy.config.furnitureCatalog.filter { $0.shopCategory == .decoration }
        case .food:
            return []
        }
    }

    private var filteredFood: [FoodCatalogItem] {
        switch activeFilter {
        case .all, .food:
            return economy.config.foodCatalog
        case .furniture, .decoration:
            return []
        }
    }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        let p = theme.palette
        let radius = p.radiusModal

        ZStack {
            Color.black.opacity(p.isMonochrome ? 0.28 : 0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    if activePendingConfirm != nil {
                        pendingFurnitureConfirm = nil
                    } else {
                        isPresented = false
                    }
                }

            VStack(spacing: 0) {
                // Shop Header
                HStack(spacing: 12) {
                    HStack(spacing: 7) {
                        ThemedIcon(name: "backpack", colorKey: "accent_primary", size: 17)
                        Text("看山商店")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                    }

                    Spacer()

                    // Live Coin Balance Pill
                    HStack(spacing: 5) {
                        if let coinImg = theme.rewardImage("icon_reward_coin") {
                            Image(nsImage: coinImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 17, height: 17)
                        } else {
                            ThemedIcon(name: "coin", colorKey: "accent_primary", size: 14)
                        }
                        Text("\(economy.coins)")
                            .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(p.textPrimary)
                        Text("看山币")
                            .font(.system(size: 11))
                            .foregroundStyle(p.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(p.isCozySim ? p.slotBg : p.bgCardSubtle))
                    .overlay(Capsule().stroke(p.borderDefault, lineWidth: 1))

                    Button {
                        isPresented = false
                    } label: {
                        ThemedIcon(name: "close", colorKey: "text_secondary", size: 13)
                            .padding(6)
                            .background(Circle().fill(p.bgCardSubtle))
                            .overlay(Circle().stroke(p.borderSubtle, lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭商店")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(p.bgPanel)

                Divider().overlay(p.borderSubtle)

                // Category Filter Bar & Compact Toast
                HStack(spacing: 10) {
                    ThemedSegmentedPicker(
                        options: ShopFilterTab.allCases,
                        selection: $filter,
                        label: { $0.rawValue },
                        compact: true
                    )
                    Spacer()
                    if let toast = feedbackMessage {
                        ThemedBadge(
                            text: toast,
                            iconName: "confirm",
                            fg: p.statusFocus,
                            bg: p.statusFocusSoft,
                            iconColorKey: "status_focus"
                        )
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(p.bgPanel.opacity(0.65))

                // Product Grid
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !filteredFurniture.isEmpty {
                            if activeFilter == .all {
                                sectionTitle("家具与装饰（\(filteredFurniture.count)）", icon: "room", p: p)
                            }
                            LazyVGrid(columns: gridColumns, spacing: 10) {
                                ForEach(filteredFurniture) { item in
                                    furnitureCard(item, p: p)
                                }
                            }
                        }

                        if !filteredFood.isEmpty {
                            if activeFilter == .all {
                                sectionTitle("零食投喂（\(filteredFood.count)）", icon: "feed", p: p)
                            }
                            LazyVGrid(columns: gridColumns, spacing: 10) {
                                ForEach(filteredFood) { food in
                                    foodCard(food, p: p)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            }
            .frame(width: 710, height: 520)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(p.isCozySim ? p.bgCard : p.bgElevated)
                        .shadow(color: p.shadowFloatingColor, radius: 20, x: 0, y: 10)
                    if p.isCozySim, let tex = theme.cozyTexture("tex_linen_cream") {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color.clear)
                            .background(TiledTextureView(image: tex, opacity: 0.24))
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(p.isCozySim ? p.woodDark : p.borderDefault, lineWidth: p.isCozySim ? 2.2 : 1.25)
            )

            // Custom 6-Theme Furniture Purchase Confirmation Overlay (no system alert)
            if let item = activePendingConfirm {
                furnitureConfirmModal(item, p: p)
                    .zIndex(20)
            }
        }
        .onDisappear {
            feedbackTimer?.invalidate()
            feedbackTimer = nil
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Self.debugControlNotification)) { note in
            if let tab = note.userInfo?["filter"] as? ShopFilterTab {
                filter = tab
            }
            if note.userInfo?.keys.contains("confirmItem") == true {
                pendingFurnitureConfirm = note.userInfo?["confirmItem"] as? FurnitureCatalogItem
            }
        }
        #endif
    }

    private func sectionTitle(_ title: String, icon: String, p: ThemePalette) -> some View {
        HStack(spacing: 6) {
            ThemedIcon(name: icon, colorKey: "accent_primary", size: 13)
            Text(title)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(p.textSecondary)
        }
    }

    private func furnitureCard(_ item: FurnitureCatalogItem, p: ThemePalette) -> some View {
        let owned = economy.ownsFurniture(item.id)
        let affordable = economy.coins >= item.price

        return ThemedCard(padding: 11) {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: max(8, p.radiusTag + 2), style: .continuous)
                        .fill(p.isCozySim ? p.slotBg : p.bgCardSubtle)
                        .frame(height: 82)
                        .overlay(
                            Group {
                                if let img = theme.roomImage(item.assetPath) {
                                    Image(nsImage: img)
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .padding(8)
                                }
                            }
                        )

                    if owned {
                        Text("已拥有")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(p.statusFocus)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(p.statusFocusSoft))
                            .overlay(Capsule().stroke(p.statusFocus.opacity(0.35), lineWidth: 0.8))
                            .padding(5)
                    }
                }

                VStack(spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            ThemedIcon(name: "room", colorKey: "status_focus", size: 11)
                            Text("舒适度 +\(item.comfort)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.statusFocus)
                        }
                        Spacer()
                        if item.price == 0 {
                            Text("初始家具")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(p.textMuted)
                        } else {
                            HStack(spacing: 3) {
                                ThemedIcon(name: "coin", colorKey: "accent_primary", size: 11)
                                Text("\(item.price)")
                                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(affordable || owned ? p.textPrimary : p.statusUrgent30s)
                            }
                        }
                    }
                }

                if owned {
                    Text("已拥有")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: p.radiusButton).fill(p.disabledBg))
                } else {
                    Button {
                        pendingFurnitureConfirm = item
                    } label: {
                        Text(affordable ? "购买" : "余额不足")
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true, fullWidth: true))
                    .disabled(!affordable)
                }
            }
        }
    }

    private func foodCard(_ food: FoodCatalogItem, p: ThemePalette) -> some View {
        let count = economy.foodCount(for: food.id)
        let affordable = economy.coins >= food.price

        return ThemedCard(padding: 11) {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: max(8, p.radiusTag + 2), style: .continuous)
                        .fill(p.isCozySim ? p.slotBg : p.bgCardSubtle)
                        .frame(height: 82)
                        .overlay(
                            Group {
                                if let img = theme.roomImage(food.assetPath) {
                                    Image(nsImage: img)
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .padding(10)
                                }
                            }
                        )

                    Text("库存 ×\(count)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(count > 0 ? p.textOnAccent : p.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(count > 0 ? p.accentPrimary.opacity(0.9) : p.bgCard))
                        .padding(5)
                }

                VStack(spacing: 4) {
                    Text(food.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            ThemedIcon(name: "companion", colorKey: "accent_primary", size: 11)
                            Text("亲密度 +\(food.intimacyGain)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.accentPrimary)
                        }
                        Spacer()
                        HStack(spacing: 3) {
                            ThemedIcon(name: "coin", colorKey: "accent_primary", size: 11)
                            Text("\(food.price)")
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(affordable ? p.textPrimary : p.statusUrgent30s)
                        }
                    }
                }

                // Low-price consumable snacks purchase directly without confirmation modal
                Button {
                    let result = economy.purchaseFood(food.id)
                    if case .success(let item, let newCount, _) = result {
                        showFeedback("已购买「\(item.name)」（当前 ×\(newCount)）")
                    }
                } label: {
                    Text(affordable ? "购买（\(food.price) 币）" : "余额不足")
                }
                .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true, fullWidth: true))
                .disabled(!affordable)
            }
        }
    }

    private func furnitureConfirmModal(_ item: FurnitureCatalogItem, p: ThemePalette) -> some View {
        let radius = p.radiusModal
        let affordable = economy.coins >= item.price && !economy.ownsFurniture(item.id)

        return ZStack {
            Color.black.opacity(0.26)
                .ignoresSafeArea()
                .onTapGesture {
                    guard !confirmingPurchase else { return }
                    pendingFurnitureConfirm = nil
                }

            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(p.isCozySim ? p.slotBg : p.accentSoft.opacity(0.65))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(p.isCozySim ? p.woodMid.opacity(0.6) : p.borderDefault, lineWidth: p.isCozySim ? 1.5 : 1)
                        )
                    if let img = theme.roomImage(item.assetPath) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 68, height: 68)
                    }
                }
                .frame(width: 84, height: 84)

                VStack(spacing: 6) {
                    Text("确认购买「\(item.name)」？")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            ThemedIcon(name: "coin", colorKey: "accent_primary", size: 12)
                            Text("售价 \(item.price) 看山币")
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.textPrimary)
                        }
                        HStack(spacing: 4) {
                            ThemedIcon(name: "room", colorKey: "status_focus", size: 12)
                            Text("摆放舒适度 +\(item.comfort)")
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.statusFocus)
                        }
                    }
                    Text("购买后自动放入家具仓库，摆放后增加小屋舒适度。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                }

                HStack(spacing: 10) {
                    Button("取消") {
                        guard !confirmingPurchase else { return }
                        pendingFurnitureConfirm = nil
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, fullWidth: true))

                    Button("确认购买") {
                        guard !confirmingPurchase, affordable else { return }
                        confirmingPurchase = true
                        let res = economy.purchaseFurniture(item.id, layoutStore: layoutStore)
                        pendingFurnitureConfirm = nil
                        confirmingPurchase = false
                        if case .success(let bought, _) = res {
                            showFeedback("已购买「\(bought.name)」，已进入家具仓库")
                        }
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .primary, fullWidth: true))
                    .disabled(confirmingPurchase || !affordable)
                }
            }
            .padding(20)
            .frame(width: 360)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(p.isCozySim ? p.bgCard : p.bgElevated)
                        .shadow(color: p.shadowFloatingColor, radius: 18, x: 0, y: 10)
                    if p.isCozySim, let tex = theme.cozyTexture("tex_linen_cream") {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color.clear)
                            .background(TiledTextureView(image: tex, opacity: 0.24))
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(p.isCozySim ? p.woodDark : p.borderDefault, lineWidth: p.isCozySim ? 2.2 : 1.25)
            )
        }
    }

    private func showFeedback(_ message: String) {
        feedbackTimer?.invalidate()
        withAnimation(.easeOut(duration: 0.16)) {
            feedbackMessage = message
        }
        feedbackTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: false) { _ in
            withAnimation(.easeOut(duration: 0.2)) {
                feedbackMessage = nil
            }
        }
    }
}
