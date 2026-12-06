import SwiftUI

struct LoginView: View {
    @ObservedObject var model: DesktopLoginWindow
    let palette: ThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var tracking = CGSize.zero
    @State private var buttonHovered = false
    @State private var lastMovement = Date.distantPast

    private var animation: Animation? { reduced ? nil : .easeOut(duration: 0.24) }

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = geometry.size.width < 730 ? 22 : 32
            let interior = geometry.size.width - inset * 2
            HStack(spacing: 0) {
                hero.frame(width: interior * 0.48)
                credentials.frame(width: interior * 0.52)
            }
            .frame(height: geometry.size.height - inset - 35)
            .background(palette.bgCard, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(palette.borderSubtle))
            .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
            .padding(.horizontal, inset)
            .padding(.top, 35)
            .padding(.bottom, inset)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let now = Date()
                    guard now.timeIntervalSince(lastMovement) > 0.15 else { return }
                    lastMovement = now
                    model.activity()
                    if !reduced {
                        tracking = CGSize(width: (point.x / max(interior, 1) - 0.5) * 11,
                                          height: (point.y / max(geometry.size.height, 1) - 0.5) * 6)
                    }
                case .ended:
                    tracking = .zero
                }
            }
        }
        .background(palette.bgCanvas)
        .environment(\.colorScheme, .light)
        .onAppear { model.updateReducedMotion(reduced) }
        .onChange(of: reduced) { model.updateReducedMotion($0) }
    }

    private var hero: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width * 0.86, geometry.size.height * 0.70)
            let characterSize = size * 0.85
            let line = model.welcome ? ("唔，你回来啦！", "我刚刚只是眯了一小会儿。") : model.scene.dialogue
            ZStack {
                LinearGradient(colors: [palette.bgPanel, palette.bgCardSubtle],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "sparkle")
                    .font(.system(size: 15, weight: .light))
                    .position(x: geometry.size.width * 0.20, y: geometry.size.height * 0.47)
                Image(systemName: model.scene == .sleeping ? "zzz" : "heart")
                    .font(.system(size: 17, weight: .light))
                    .position(x: geometry.size.width * 0.79, y: geometry.size.height * 0.49)
                Ellipse()
                    .fill(palette.textPrimary.opacity(0.12))
                    .frame(width: size * 0.42, height: 15)
                    .blur(radius: 9)
                    .position(x: geometry.size.width * 0.51, y: geometry.size.height * 0.79)
                Button(action: model.pet) {
                    LoginCharacterImage(character: model.character)
                        .frame(width: characterSize, height: characterSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("摸摸刘看山")
                .offset(x: tracking.width, y: reduced ? 0 : tracking.height + characterOffset)
                .position(x: geometry.size.width * 0.51, y: geometry.size.height * 0.59)
                .animation(animation, value: tracking)
                .animation(animation, value: model.scene)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.dialogueOverride ?? line.0).font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text(line.1).font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                }
                .padding(.horizontal, 17).padding(.vertical, 13)
                .background(palette.bgCard, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(palette.borderSubtle))
                .position(x: geometry.size.width * 0.49, y: geometry.size.height * 0.22)

                Label("试试摸摸看山", systemImage: "heart")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .position(x: geometry.size.width * 0.51, y: geometry.size.height * 0.92)
            }
            .foregroundStyle(palette.textMuted)
            .clipShape(RoundedRectangle(cornerRadius: 24))
        }
        .accessibilityElement(children: .contain)
    }

    private var characterOffset: CGFloat {
        switch model.scene {
        case .entering: 16
        case .transitioning: -24
        default: 0
        }
    }

    private var credentials: some View {
        ViewThatFits(in: .vertical) {
            form
            ScrollView { form }
        }
        .padding(.horizontal, 27)
        .padding(.vertical, 20)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("KANSHAN & YOU")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(2.5)
                .foregroundStyle(palette.textSecondary)
            Text("欢迎来到\n看山的世界。")
                .font(.system(size: 35, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 0) {
                loginAction
                if model.allowLoginSkip && !model.restoring && ![.authorizing, .success, .transitioning].contains(model.scene) {
                    Button("跳过登录", action: model.skipLogin)
                        .buttonStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 22)
                } else {
                    Spacer().frame(height: 16)
                }
                loginFooter
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: 340, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var loginAction: some View {
        if model.scene == .authorizing || model.restoring {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.restoring ? "正在检查保存的登录状态…" : "看山等你哦。")
                }
                if !model.restoring {
                    Text("请在浏览器中完成知乎账号授权。")
                        .foregroundStyle(palette.textSecondary)
                }
                Button("取消", action: model.cancel).buttonStyle(.link)
            }
            .font(.system(size: 13))
        } else if [.success, .transitioning].contains(model.scene) {
            Label(model.isSkipping ? "正在进入桌面" : "已完成授权，正在进入桌面",
                  systemImage: model.isSkipping ? "arrow.right" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .medium))
        } else {
            VStack(alignment: .leading, spacing: 9) {
                Button(action: model.authorize) {
                    HStack {
                        Text("使用知乎账号登录")
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 17)
                    .frame(height: 48)
                    .background(ThemePalette.parseColor(buttonHovered ? "#005BE4" : "#0066FF"),
                                in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    buttonHovered = hovering
                    model.hoverLogin(hovering)
                }
                Text("下次打开，无需重复登录")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }

    private var loginFooter: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let notice = model.notice {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("知乎官方授权登录 · 不收集知乎密码")
                HStack(spacing: 9) {
                    Link("知乎用户协议", destination: URL(string: "https://www.zhihu.com/plainterms")!)
                    Text("·")
                    Link("知乎隐私政策", destination: URL(string: "https://www.zhihu.com/term/privacy")!)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(palette.textSecondary)
            .padding(.top, 3)
        }
    }
}

private struct LoginCharacterImage: View {
    @ObservedObject var character: LoginCharacter

    var body: some View {
        if let image = character.image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .accessibilityHidden(true)
        }
    }
}
