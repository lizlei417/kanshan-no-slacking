import AppKit
import SwiftUI

// MARK: - Shared Rich-Text Unlock Notice Renderer (6-Theme Accent Highlight)

struct CollectionUnlockNoticeText: View {
    let notice: CollectionUnlockNotice
    let palette: ThemePalette
    var fontSize: CGFloat = 12

    var body: some View {
        composedText
            .font(.system(size: fontSize, weight: .regular))
    }

    private var composedText: Text {
        var result = Text(notice.prefix)
            .foregroundColor(palette.textPrimary)

        for (idx, name) in notice.highlightedNames.enumerated() {
            if idx > 0 {
                result = result + Text(notice.separator).foregroundColor(palette.textPrimary)
            }
            if notice.highlightSuffixOnSingle && notice.highlightedNames.count == 1 {
                result = result + Text(name + notice.suffix)
                    .fontWeight(.semibold)
                    .foregroundColor(palette.accentPrimary)
            } else {
                result = result + Text(name)
                    .fontWeight(.semibold)
                    .foregroundColor(palette.accentPrimary)
            }
        }

        if !(notice.highlightSuffixOnSingle && notice.highlightedNames.count == 1) {
            result = result + Text(notice.suffix)
                .foregroundColor(palette.textPrimary)
        }
        return result
    }
}

// MARK: - Preference Keys for Boundary-Safe Popover Placement & Viewport Tracking

private struct ActionCardFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ScrollViewportFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

// MARK: - Collection Gallery Main View (7 Chapters, Persistent Selection, Single-Click Popover Switch)

struct CollectionGallerySection: View {
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var economy: EconomyStore
    @EnvironmentObject var collection: CollectionStore

    /// Active playback clip ID from Behavior (independent from persistent `selectedActionID`).
    let activePreviewClipID: String?
    let onPreviewAction: (CollectionActionEntry) -> GalleryPreviewResult

    @State private var selectedCategory: CollectionCategoryID = .action
    /// Persistent selected card ID (kept even after preview animation finishes; never auto-loops).
    @State private var selectedActionID: String? = nil
    /// Currently inspected uncollected card ID whose floating condition popover is open.
    @State private var inspectedEntryID: String? = nil
    @State private var confirmingPurchaseID: String? = nil
    @State private var purchaseFeedback: String? = nil
    @State private var previewHintBanner: String? = nil
    @State private var cardFrames: [String: CGRect] = [:]
    @State private var scrollViewportFrame: CGRect = .zero
    @State private var pressedCardID: String? = nil
    @State private var keyMonitor: Any? = nil
    @State private var previewBannerTimer: Timer? = nil

    private let containerSpaceName = "CollectionGalleryContainer"

    var body: some View {
        let p = theme.palette
        GeometryReader { outerGeo in
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    // Fixed Header + Category Tabs + Compact Summary (Never scrolls away)
                    galleryHeader(p: p)

                    if selectedCategory == .action {
                        actionSummaryStrip(p: p)
                        actionChaptersGridArea(p: p)
                    } else {
                        comingSoonPlaceholder(category: selectedCategory, p: p)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 14)
                .contentShape(Rectangle())
                .onTapGesture {
                    // Clicking blank space in header/margins closes popover without swallowing card clicks
                    if inspectedEntryID != nil {
                        dismissPopover(clearSelection: true)
                    }
                }

                // Lightweight floating toast (rich-text unlock notice or plain preview status hint)
                if previewHintBanner != nil || collection.latestUnlockNotice != nil {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            HStack(spacing: 7) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(p.accentPrimary)
                                if let hint = previewHintBanner {
                                    Text(hint)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                } else if let notice = collection.latestUnlockNotice {
                                    CollectionUnlockNoticeText(notice: notice, palette: p, fontSize: 12)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(p.bgElevated)
                                    .shadow(color: p.shadowFloatingColor, radius: 12, x: 0, y: 4)
                            )
                            .overlay(
                                Capsule()
                                    .stroke(p.borderStrong.opacity(0.8), lineWidth: 1.1)
                            )
                            Spacer()
                        }
                        .padding(.bottom, 18)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .zIndex(25)
                }

                // Floating popover near clicked uncollected card (NO fullscreen hit-blocking mask!
                // Clicking another card switches directly in 1 click; clicking blank space dismisses.)
                if let entryID = inspectedEntryID,
                   let entry = collection.config.actionByID[entryID],
                   !collection.isUnlocked(entryID)
                {
                    uncollectedPopover(
                        entry: entry,
                        anchorRect: cardFrames[entryID],
                        containerSize: outerGeo.size,
                        p: p
                    )
                    .id(entry.id)
                    .zIndex(35)
                    .transition(.opacity)
                }
            }
            .coordinateSpace(name: containerSpaceName)
            .onPreferenceChange(ActionCardFramePreferenceKey.self) { frames in
                cardFrames = frames
                validateInspectedCardVisibility()
            }
            .onPreferenceChange(ScrollViewportFramePreferenceKey.self) { rect in
                if scrollViewportFrame != rect {
                    let resized = scrollViewportFrame.size != .zero && scrollViewportFrame.size != rect.size
                    scrollViewportFrame = rect
                    if resized {
                        validateInspectedCardVisibility()
                    }
                }
            }
            .onAppear { installEscapeMonitor() }
            .onDisappear {
                removeEscapeMonitor()
                previewBannerTimer?.invalidate()
                dismissPopover()
                selectedActionID = nil
            }
            .onChange(of: selectedCategory) { _ in
                dismissPopover()
                selectedActionID = nil
            }
            .onChange(of: theme.currentID) { _ in
                dismissPopover()
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .init("V06CollectionInspectEntry"))) { note in
                if let id = note.object as? String {
                    selectedCategory = .action
                    confirmingPurchaseID = nil
                    purchaseFeedback = nil
                    inspectedEntryID = id
                    selectedActionID = id
                } else {
                    dismissPopover()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .init("V06CollectionTapCard"))) { note in
                if let id = note.object as? String, let entry = collection.config.actionByID[id] {
                    selectedCategory = .action
                    handleCardTap(entry: entry, unlocked: collection.isUnlocked(id))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .init("V06CollectionTapBlank"))) { _ in
                if inspectedEntryID != nil {
                    dismissPopover(clearSelection: true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .init("V06CollectionSelectCategory"))) { note in
                if let raw = note.object as? String, let cat = CollectionCategoryID(rawValue: raw) {
                    dismissPopover()
                    selectedActionID = nil
                    selectedCategory = cat
                }
            }
            #endif
        }
    }

    // MARK: - Pinned Header & Category Switcher

    private func galleryHeader(p: ThemePalette) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("收集图鉴")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                Text("收集看山的可爱瞬间。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ForEach(CollectionCategoryID.allCases) { cat in
                    categoryPill(cat, p: p)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            HStack(spacing: 5) {
                ThemedIcon(name: "coin", colorKey: "status_perfect", size: 14)
                Text("\(economy.coins)")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(p.isCozySim ? p.slotBg : p.bgCard)
            )
            .overlay(
                Capsule()
                    .stroke(p.borderDefault, lineWidth: 1)
            )
            .help("当前看山币余额")
        }
    }

    private func categoryPill(_ cat: CollectionCategoryID, p: ThemePalette) -> some View {
        let isSelected = selectedCategory == cat
        let iconName: String = {
            switch cat {
            case .action: return "figure.walk"
            case .avatar: return "face.smiling"
            case .achievement: return "trophy"
            }
        }()

        return Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                selectedCategory = cat
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text(cat.displayName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isSelected ? p.textOnAccent : p.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(isSelected ? p.accentPrimary : p.bgCard.opacity(0.9))
                    .shadow(color: isSelected ? p.accentPrimary.opacity(0.22) : .clear, radius: 4, x: 0, y: 2)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? p.accentPrimary : p.borderDefault, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Compact Action Summary Strip (Pinned)

    private func actionSummaryStrip(p: ThemePalette) -> some View {
        let collected = collection.collectedActionCount
        let total = collection.totalActionCount
        let fraction = collection.collectionProgressFraction

        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("动作图鉴")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                Text("\(collected) / \(total)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(p.accentPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(p.accentSoft.opacity(0.85)))
            }

            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(p.progressTrack)
                    Capsule()
                        .fill(p.accentPrimary)
                        .frame(width: max(6, barGeo.size.width * CGFloat(fraction)))
                        .animation(.easeInOut(duration: 0.25), value: fraction)
                }
            }
            .frame(maxWidth: 210, maxHeight: 6)

            Spacer()

            Text("单击已收集可桌面演示")
                .font(.system(size: 11))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: max(10, p.radiusCard - 3), style: .continuous)
                .fill(p.bgCard.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: max(10, p.radiusCard - 3), style: .continuous)
                .stroke(p.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Single-Layer Scrollable 7-Chapter Action Book Layout

    private func actionChaptersGridArea(p: ThemePalette) -> some View {
        GeometryReader { gridGeo in
            let innerPadding: CGFloat = 12
            let spacing: CGFloat = 9
            let usableWidth = max(320, gridGeo.size.width - innerPadding * 2)
            // Responsive column count: 6 columns at default panel width (~680-720pt),
            // 7-8 columns on wider windows, 4-5 columns when narrowed.
            let rawColumns = Int(floor((usableWidth + spacing) / (102 + spacing)))
            let columnCount = max(3, min(8, rawColumns))
            let computedCardWidth = floor((usableWidth - spacing * CGFloat(columnCount - 1)) / CGFloat(columnCount))
            let cardWidth = min(126, max(92, computedCardWidth))
            let cardHeight = round(cardWidth * 1.30) // Compact vertical ratio: ~69% image + ~31% two-line text
            let columns = Array(
                repeating: GridItem(.fixed(cardWidth), spacing: spacing, alignment: .top),
                count: columnCount
            )
            let chapters = collection.actionChapters

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { chapterIdx, chapter in
                        VStack(alignment: .leading, spacing: 8) {
                            chapterHeader(title: chapter.title, isFirst: chapterIdx == 0, p: p)

                            LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
                                ForEach(chapter.entries) { entry in
                                    actionCard(
                                        entry: entry,
                                        width: cardWidth,
                                        height: cardHeight,
                                        p: p
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(innerPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    // Clicking blank chapter headers, row gaps, or trailing empty slots dismisses popover
                    if inspectedEntryID != nil {
                        dismissPopover(clearSelection: true)
                    }
                }
            }
            .background(
                GeometryReader { vpGeo in
                    Color.clear.preference(
                        key: ScrollViewportFramePreferenceKey.self,
                        value: vpGeo.frame(in: .named(containerSpaceName))
                    )
                }
            )
            .background(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .fill(p.bgPanel.opacity(p.isCozySim ? 0.65 : 0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .stroke(p.borderSubtle, lineWidth: p.cardBorderWidth)
            )
            .clipShape(RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous))
        }
    }

    private func chapterHeader(title: String, isFirst: Bool, p: ThemePalette) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
            Rectangle()
                .fill(p.borderDefault.opacity(0.65))
                .frame(height: 1)
        }
        .padding(.top, isFirst ? 1 : 4)
    }

    private func actionCard(
        entry: CollectionActionEntry,
        width: CGFloat,
        height: CGFloat,
        p: ThemePalette
    ) -> some View {
        let unlocked = collection.isUnlocked(entry.id)
        let isInspecting = inspectedEntryID == entry.id
        let isSelected = selectedActionID == entry.id || isInspecting
        let isActivelyPlaying = unlocked && activePreviewClipID == entry.animationID && selectedActionID == entry.id
        let isPressed = pressedCardID == entry.id
        let imageHeight = round(height * 0.69)
        let labelHeight = height - imageHeight

        let cardFill: Color = {
            if unlocked {
                return p.bgCard
            }
            return p.isCozySim
                ? p.slotBg.opacity(0.88)
                : (p.isMonochrome ? Color(nsColor: NSColor(white: 0.90, alpha: 1.0)) : p.bgCardSubtle.opacity(0.95))
        }()

        let stageWellFill: Color = {
            if unlocked {
                return p.bgCardSubtle.opacity(p.isMonochrome ? 0.35 : 0.28)
            }
            return Color.black.opacity(p.isMonochrome ? 0.065 : 0.055)
        }()

        let borderColor: Color = {
            if isSelected {
                return p.accentPrimary
            }
            if unlocked {
                return p.isCozySim ? p.borderDefault : p.borderDefault.opacity(0.9)
            }
            return p.borderSubtle.opacity(0.95)
        }()

        let borderWidth: CGFloat = isSelected ? 1.85 : (unlocked ? 1.15 : 0.9)

        return Button {
            handleCardTap(entry: entry, unlocked: unlocked)
        } label: {
            VStack(spacing: 0) {
                // Top ~69%: Representative character thumbnail
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: max(8, p.radiusInput - 1), style: .continuous)
                        .fill(stageWellFill)
                        .padding(.horizontal, 5)
                        .padding(.top, 5)

                    if let img = collection.thumbnailImage(for: entry, grayscale: !unlocked) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: width - 16, height: imageHeight - 10)
                            .opacity(unlocked ? 1.0 : 0.78)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.top, 4)
                    }

                    // Minimal corner affordance only (tiny lock when locked, tiny playing dot only while playing)
                    if !unlocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(p.textMuted.opacity(0.75))
                            .padding(.top, 7)
                            .padding(.trailing, 7)
                    } else if isActivelyPlaying {
                        Circle()
                            .fill(p.accentPrimary)
                            .frame(width: 6.5, height: 6.5)
                            .padding(.top, 8)
                            .padding(.trailing, 8)
                    }
                }
                .frame(width: width, height: imageHeight)

                // Bottom ~31%: Action name + compact softer character line
                VStack(spacing: 1.5) {
                    Text(entry.name)
                        .font(.system(size: width >= 112 ? 11.5 : 11, weight: unlocked ? .semibold : .medium))
                        .foregroundStyle(unlocked ? p.textPrimary : p.textSecondary.opacity(0.86))
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)

                    Text(entry.description)
                        .font(.system(size: width >= 112 ? 9.0 : 8.5, weight: .regular))
                        .foregroundStyle(unlocked ? p.textSecondary.opacity(0.82) : p.textMuted.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.80)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .frame(width: width, height: labelHeight, alignment: .center)
            }
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: max(11, p.radiusCard - 2), style: .continuous)
                    .fill(cardFill)
                    .shadow(
                        color: unlocked ? p.shadowCardColor.opacity(isSelected ? 1.25 : 0.75) : .clear,
                        radius: unlocked ? (p.isCozySim ? 0 : 4) : 0,
                        x: 0,
                        y: unlocked ? (p.isCozySim ? 2 : 1.5) : 0
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: max(11, p.radiusCard - 2), style: .continuous)
                    .stroke(borderColor, lineWidth: borderWidth)
            )
            .scaleEffect(isPressed ? 0.95 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isPressed)
            .contentShape(RoundedRectangle(cornerRadius: max(11, p.radiusCard - 2), style: .continuous))
            .background(
                GeometryReader { cardGeo in
                    Color.clear.preference(
                        key: ActionCardFramePreferenceKey.self,
                        value: [entry.id: cardGeo.frame(in: .named(containerSpaceName))]
                    )
                }
            )
        }
        .buttonStyle(.plain)
    }

    private func handleCardTap(entry: CollectionActionEntry, unlocked: Bool) {
        pressedCardID = entry.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            if pressedCardID == entry.id { pressedCardID = nil }
        }

        if unlocked {
            // Single click closes any open uncollected popover, transfers persistent selection, and plays once
            dismissPopover(clearSelection: false)
            selectedActionID = entry.id
            let result = onPreviewAction(entry)
            switch result {
            case .started:
                break
            case .queued(_, let reason), .blocked(let reason):
                showPreviewBanner(reason)
            case .clipMissing:
                showPreviewBanner("该动作演示素材暂未就绪")
            }
        } else {
            // Single click immediately fades out previous popover in place and fades in new popover in place
            withAnimation(.easeInOut(duration: 0.16)) {
                if inspectedEntryID == entry.id {
                    dismissPopover(clearSelection: false)
                    selectedActionID = entry.id
                } else {
                    inspectedEntryID = entry.id
                    selectedActionID = entry.id
                    confirmingPurchaseID = nil
                    purchaseFeedback = nil
                }
            }
        }
    }

    // MARK: - Boundary-Safe Floating Popover (No Close "×" Button, Absorbs Internal Clicks)

    private func uncollectedPopover(
        entry: CollectionActionEntry,
        anchorRect: CGRect?,
        containerSize: CGSize,
        p: ThemePalette
    ) -> some View {
        let popWidth: CGFloat = 268
        let estimatedHeight: CGFloat = entry.acquisitionType == .coinPurchase ? 196 : 158
        let margin: CGFloat = 14

        let anchor = anchorRect ?? CGRect(
            x: containerSize.width * 0.5 - 50,
            y: containerSize.height * 0.45 - 60,
            width: 100,
            height: 130
        )

        let idealCenterX = anchor.midX
        let clampedCenterX = min(
            max(margin + popWidth / 2, idealCenterX),
            max(margin + popWidth / 2, containerSize.width - margin - popWidth / 2)
        )

        let spaceBelow = containerSize.height - anchor.maxY - margin
        let spaceAbove = anchor.minY - margin
        let centerY: CGFloat
        if spaceBelow >= estimatedHeight + 8 {
            centerY = anchor.maxY + 8 + estimatedHeight / 2
        } else if spaceAbove >= estimatedHeight + 8 {
            centerY = anchor.minY - 8 - estimatedHeight / 2
        } else {
            centerY = min(
                max(margin + estimatedHeight / 2, anchor.midY),
                max(margin + estimatedHeight / 2, containerSize.height - margin - estimatedHeight / 2)
            )
        }

        return VStack(alignment: .leading, spacing: 10) {
            // Header without close "×" button or blank trailing spacer
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(p.bgCardSubtle)
                    if let img = collection.thumbnailImage(for: entry, grayscale: true) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 44, height: 44)
                            .opacity(0.84)
                    }
                }
                .frame(width: 50, height: 50)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(p.borderSubtle, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                    Text(entry.acquisitionType.displayTag)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.accentPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.accentSoft.opacity(0.9)))
                }

                Spacer(minLength: 0)
            }

            Divider().overlay(p.borderSubtle)

            switch entry.acquisitionType {
            case .coinPurchase:
                coinPurchasePopoverBody(entry: entry, p: p)
            case .achievement:
                achievementPopoverBody(entry: entry, p: p)
            case .natural, .hiddenInteraction, .initial:
                discoveryPopoverBody(entry: entry, p: p)
            }
        }
        .padding(14)
        .frame(width: popWidth)
        .background(
            RoundedRectangle(cornerRadius: p.radiusModal, style: .continuous)
                .fill(p.bgElevated)
                .shadow(color: p.shadowFloatingColor, radius: 18, x: 0, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: p.radiusModal, style: .continuous)
                .stroke(p.isCozySim ? p.woodMid : p.borderStrong, lineWidth: p.isCozySim ? 1.6 : 1.2)
        )
        .contentShape(RoundedRectangle(cornerRadius: p.radiusModal, style: .continuous))
        .onTapGesture {
            // Absorb taps on non-interactive space inside popover so popover stays open
        }
        .position(x: clampedCenterX, y: centerY)
    }

    @ViewBuilder
    private func coinPurchasePopoverBody(entry: CollectionActionEntry, p: ThemePalette) -> some View {
        let canAfford = economy.coins >= entry.price
        let isConfirming = confirmingPurchaseID == entry.id

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                HStack(spacing: 4) {
                    ThemedIcon(name: "coin", colorKey: "status_perfect", size: 13)
                    Text("所需看山币")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
                Text("\(entry.price) 币")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(p.textPrimary)
            }

            HStack {
                Text("当前余额")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Text("\(economy.coins) 币")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(canAfford ? p.statusFocus : p.statusWarning)
            }

            if let hint = entry.unlockCondition.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let feedback = purchaseFeedback {
                Text(feedback)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isConfirming {
                VStack(alignment: .leading, spacing: 6) {
                    Text("确认花费 \(entry.price) 看山币解锁「\(entry.name)」？")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    HStack(spacing: 8) {
                        Button("取消") {
                            confirmingPurchaseID = nil
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true, fullWidth: true))

                        Button("确认购买") {
                            executePurchase(entry)
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true, fullWidth: true))
                    }
                }
            } else {
                Button {
                    if canAfford {
                        purchaseFeedback = nil
                        confirmingPurchaseID = entry.id
                    } else {
                        let shortfall = max(1, entry.price - economy.coins)
                        purchaseFeedback = "看山币不足，还差 \(shortfall) 币，完成专注任务即可获得。"
                    }
                } label: {
                    HStack(spacing: 5) {
                        ThemedIcon(name: "coin", rawHex: canAfford ? p.hex("text_on_accent") : p.hex("text_muted"), size: 13)
                        Text(canAfford ? "购买解锁（\(entry.price) 币）" : "看山币不足（需 \(entry.price) 币）")
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: canAfford ? .primary : .secondary, compact: true, fullWidth: true))
            }
        }
    }

    private func executePurchase(_ entry: CollectionActionEntry) {
        let result = collection.purchaseAction(entry.id, economy: economy)
        switch result {
        case .success:
            dismissPopover(clearSelection: false)
            selectedActionID = entry.id
        case .insufficientCoins(let required, let current):
            confirmingPurchaseID = nil
            purchaseFeedback = "看山币不足，需要 \(required) 币，当前 \(current) 币。"
        case .alreadyOwned:
            dismissPopover(clearSelection: false)
        case .busy, .entryNotFound, .notPurchasable:
            confirmingPurchaseID = nil
        }
    }

    @ViewBuilder
    private func achievementPopoverBody(entry: CollectionActionEntry, p: ThemePalette) -> some View {
        let progress = collection.conditionProgress(for: entry, intimacyStage: economy.intimacyStage.stage)

        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("解锁条件")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.textMuted)
                Text(entry.unlockCondition.description)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("当前进度")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Text(progress.progressText)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(p.accentPrimary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(p.progressTrack)
                        Capsule()
                            .fill(p.accentPrimary)
                            .frame(width: max(progress.fraction > 0 ? 6 : 0, geo.size.width * CGFloat(progress.fraction)))
                    }
                }
                .frame(height: 6)
            }

            if let hint = entry.unlockCondition.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func discoveryPopoverBody(entry: CollectionActionEntry, p: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 3) {
                Text("获取方式")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.textMuted)
                Text(entry.unlockCondition.description)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let hint = entry.unlockCondition.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(p.bgCardSubtle.opacity(0.85))
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let dep = entry.dependencyNote, !dep.isEmpty {
                Text(dep)
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Clean Coming-Soon States for Avatar & Achievement Tabs

    private func comingSoonPlaceholder(category: CollectionCategoryID, p: ThemePalette) -> some View {
        let title = category == .avatar ? "头像图鉴 · 敬请期待" : "成就图鉴 · 敬请期待"
        let subtitle: String = {
            if let desc = collection.config.categories.first(where: { $0.id == category.rawValue })?.comingSoonText {
                return desc
            }
            return category == .avatar
                ? "正在整理看山的可爱表情与主题头像，后续版本开放收集。"
                : "完整成就徽章展示册正在整理中，当前已在本地同步记录你的专注与互动进度。"
        }()
        let petState = category == .avatar ? "idle_head_tilt_curious" : "reward"

        return VStack {
            Spacer()
            ThemedCard(padding: 28) {
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(p.accentSoft.opacity(0.65))
                            .frame(width: 96, height: 96)
                        if let entry = collection.config.actionsByAnimationID[petState]?.first,
                           let img = collection.thumbnailImage(for: entry)
                        {
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 82, height: 82)
                        }
                    }

                    Text(title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(p.textPrimary)

                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(p.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)

                    Text("待开放分类")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.accentPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(p.accentSoft.opacity(0.85)))
                }
                .frame(maxWidth: 380)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private func dismissPopover(clearSelection: Bool = false) {
        withAnimation(.easeOut(duration: 0.14)) {
            if let openID = inspectedEntryID, clearSelection, selectedActionID == openID {
                selectedActionID = nil
            }
            inspectedEntryID = nil
            confirmingPurchaseID = nil
            purchaseFeedback = nil
        }
    }

    private func validateInspectedCardVisibility() {
        guard let id = inspectedEntryID, scrollViewportFrame != .zero else { return }
        guard let rect = cardFrames[id] else {
            dismissPopover()
            return
        }
        // Dismiss popover if scrolling or window resizing moved the anchor card out of the visible scroll viewport
        if rect.maxY < scrollViewportFrame.minY + 18 || rect.minY > scrollViewportFrame.maxY - 18 {
            dismissPopover()
        }
    }

    private func showPreviewBanner(_ text: String) {
        previewBannerTimer?.invalidate()
        withAnimation(.easeOut(duration: 0.16)) {
            previewHintBanner = text
        }
        previewBannerTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: false) { _ in
            withAnimation(.easeIn(duration: 0.18)) {
                previewHintBanner = nil
            }
        }
    }

    private func installEscapeMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, inspectedEntryID != nil {
                dismissPopover()
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
