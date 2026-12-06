import AppKit
import ServiceManagement
import SwiftUI

final class Controls: ObservableObject {
    let prefs: Preferences
    var apply: (() -> Void)?
    @Published var message = ""
    @Published var zhihuAccountName: String?
    @Published var cloudSaveMessage = ""
    var signOutOfZhihu: (() -> Void)?
    init(_ prefs: Preferences) { self.prefs = prefs }
    func update(_ body: () throws -> Void) {
        do {
            try body()
            message = SMAppService.mainApp.status == .requiresApproval ? "请在系统设置的登录项中允许看山不摸鱼启动。" : ""
        } catch {
            message = "登录项更新失败：" + error.localizedDescription
        }
        objectWillChange.send()
        apply?()
    }
    func binding<T>(_ key: ReferenceWritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(
            get: { self.prefs[keyPath: key] },
            set: { v in self.update { self.prefs[keyPath: key] = v } }
        )
    }
}

struct SettingsContentView: View {
    @ObservedObject var model: Controls
    @EnvironmentObject var theme: ThemeManager

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("设置与主题切换")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Text("支持六套独立视觉主题即时切换 · 刘看山角色始终保持官方黑白形象")
                        .font(.system(size: 12))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
                Button("恢复默认设置") {
                    model.update {
                        try model.prefs.reset()
                        theme.syncFromPreferences()
                    }
                }
                .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
            }

            if let account = model.zhihuAccountName {
                ThemedCard(padding: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("知乎账号").font(.system(size: 14, weight: .semibold))
                            Text(account).font(.system(size: 12))
                            Text(model.cloudSaveMessage.isEmpty ? "已登录" : model.cloudSaveMessage)
                                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Button("退出登录") { model.signOutOfZhihu?() }
                            .buttonStyle(ThemedButtonStyle(kind: .cancel, compact: true))
                    }
                }
            }

            // 6-Theme Visual Switcher Card with Real Thumbnails
            ThemedCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        ThemedIcon(name: "theme", colorKey: "accent_primary", size: 15)
                        Text("外观主题（6 套可选）")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        Text("即时生效 · 不重置专注进度与存档")
                            .font(.system(size: 11))
                            .foregroundStyle(p.textMuted)
                    }

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(AppThemeID.allCases) { id in
                            themeOptionCard(id: id, activePalette: p)
                        }
                    }
                }
            }

            // Desktop Pet Preferences Card
            ThemedCard(padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("刘看山桌面尺寸")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Text("调整桌宠在屏幕上的显示大小（100–300 px）")
                                .font(.system(size: 11))
                                .foregroundStyle(p.textMuted)
                        }
                        Spacer()
                        ThemedSegmentedPicker(
                            options: Preferences.sizes,
                            selection: model.binding(\.size),
                            label: { "\($0)px" },
                            compact: true
                        )
                    }

                    Divider().overlay(p.borderSubtle)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        toggleTile("始终置顶悬浮", "保持角色在窗口上方可见", isOn: model.binding(\.top), p: p)
                        toggleTile(
                            "开机自动启动",
                            "登录 macOS 后自动打开看山",
                            isOn: Binding(
                                get: { model.prefs.login },
                                set: { v in model.update { try model.prefs.login(v) } }
                            ),
                            p: p
                        )
                        toggleTile("待机自主动作", "空闲时眨眼、摇尾巴或小睡", isOn: model.binding(\.autonomy), p: p)
                        toggleTile("分级声音提醒", "专注分心与完成时播放提示音", isOn: model.binding(\.sound), p: p)
                        toggleTile(
                            "每日热榜问候",
                            "每天首次进入桌面推送 3 条知乎热榜",
                            isOn: Binding(
                                get: { ZhihuHotStore.shared.dailyGreetingEnabled },
                                set: { ZhihuHotStore.shared.dailyGreetingEnabled = $0 }
                            ),
                            p: p
                        )
                    }

                    if !model.message.isEmpty {
                        Text(model.message)
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.statusWarning)
                    }
                }
            }
        }
    }

    private func themeOptionCard(id: AppThemeID, activePalette p: ThemePalette) -> some View {
        let isCurrent = theme.currentID == id
        let itemPalette = theme.palette(for: id)

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                theme.select(id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                // Real theme thumbnail preview
                ZStack(alignment: .topTrailing) {
                    if let thumb = theme.thumbnail(for: id) {
                        Image(nsImage: thumb)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(16 / 10, contentMode: .fill)
                            .frame(height: 82)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(itemPalette.bgCanvas)
                            .frame(height: 82)
                    }
                    if isCurrent {
                        Text("使用中")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(itemPalette.textOnAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(itemPalette.accentPrimary))
                            .padding(5)
                    }
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack {
                        Text(id.shortName)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(itemPalette.textPrimary)
                        Spacer()
                        Text(id.code)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(itemPalette.textMuted)
                    }
                    Text(id.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(itemPalette.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .fill(itemPalette.bgPanel)
                    .shadow(color: isCurrent ? itemPalette.accentPrimary.opacity(0.18) : .clear, radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.radiusCard, style: .continuous)
                    .stroke(isCurrent ? itemPalette.accentPrimary : itemPalette.borderDefault, lineWidth: isCurrent ? 2.2 : 1.1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleTile(_ title: String, _ sub: String, isOn: Binding<Bool>, p: ThemePalette) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            Spacer()
            ThemedSwitch(isOn: isOn)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                .fill(p.bgCardSubtle.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                .stroke(p.borderSubtle, lineWidth: 1)
        )
    }
}

struct SettingsView: View {
    @ObservedObject var model: Controls
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        ThemedOuterWindowFrame {
            ZStack {
                ThemedCanvasBackground()
                ScrollView {
                    SettingsContentView(model: model)
                        .padding(20)
                }
            }
        }
        .frame(width: 660, height: 560)
    }
}

final class Panels {
    private var windows = [String: NSWindow]()

    func open<V: View>(
        _ title: String,
        _ view: V,
        displayTitle: String? = nil,
        replaceContent: Bool = true,
        resizable: Bool = false,
        initialSize: NSSize? = nil,
        minSize: NSSize? = nil
    ) {
        if let existing = windows[title] {
            if replaceContent {
                existing.contentViewController = NSHostingController(rootView: view)
            }
            if resizable {
                existing.styleMask.insert(.resizable)
            }
            if let minSize {
                existing.contentMinSize = minSize
            }
            existing.title = displayTitle ?? title
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = resizable
            ? [.titled, .closable, .miniaturizable, .resizable]
            : [.titled, .closable, .miniaturizable]
        if let minSize {
            window.contentMinSize = minSize
        }
        if let initialSize {
            window.setContentSize(initialSize)
        }
        window.title = displayTitle ?? title
        window.isReleasedWhenClosed = false
        window.center()
        windows[title] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func discardWindows() {
        for window in windows.values { window.close() }
        windows.removeAll()
    }

    func window(named title: String) -> NSWindow? {
        windows[title]
    }

    func applyThemeAppearance(_ palette: ThemePalette) {
        let bg = palette.nsColor("bg_canvas", fallback: "#FBF2EF")
        for window in windows.values {
            window.backgroundColor = bg
        }
    }
}
