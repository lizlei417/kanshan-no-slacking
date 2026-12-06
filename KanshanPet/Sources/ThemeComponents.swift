import AppKit
import SwiftUI

// MARK: - Vector SVG Icon View

struct ThemedIcon: View {
    @EnvironmentObject var theme: ThemeManager
    let name: String
    var colorKey: String? = nil
    var rawHex: String? = nil
    var size: CGFloat = 16

    var body: some View {
        let hex = rawHex ?? colorKey.map { theme.palette.hex($0) }
        if let nsImage = theme.icon(name, hexColor: hex) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: fallbackSystemImage)
                .font(.system(size: size * 0.85, weight: .medium))
                .foregroundStyle(colorKey.map { theme.palette.color($0) } ?? theme.palette.accentPrimary)
                .frame(width: size, height: size)
        }
    }

    private var fallbackSystemImage: String {
        switch name {
        case "focus": return "target"
        case "task": return "checklist"
        case "stats", "history": return "chart.bar"
        case "settings", "theme": return "gearshape"
        case "room": return "house"
        case "friends": return "person.2"
        case "gallery": return "photo.on.rectangle.angled"
        case "ai": return "sparkles"
        case "timer": return "timer"
        case "distraction": return "exclamationmark.triangle"
        case "recovery": return "arrow.counterclockwise"
        case "lookup": return "magnifyingglass"
        case "pause": return "pause.fill"
        case "start": return "play.fill"
        case "stop": return "stop.fill"
        case "close": return "xmark"
        case "confirm": return "checkmark"
        case "app": return "square.grid.2x2"
        case "website": return "globe"
        case "whitelist": return "checkmark.shield"
        case "reward": return "gift"
        case "remind": return "bell"
        default: return "circle"
        }
    }
}

// MARK: - Tiled Hand-Painted Texture View (Cozy Simulation)

struct TiledTextureView: View {
    let image: NSImage
    var opacity: Double = 1.0

    var body: some View {
        GeometryReader { geo in
            Image(nsImage: image)
                .resizable(resizingMode: .tile)
                .frame(width: geo.size.width, height: geo.size.height)
                .opacity(opacity)
        }
        .allowsHitTesting(false)
    }
}

private enum DotPatternCache {
    private static var tiles: [String: NSImage] = [:]

    static func tile(hex: String) -> NSImage {
        if let hit = tiles[hex] { return hit }
        let size = NSSize(width: 20, height: 20)
        let img = NSImage(size: size)
        img.lockFocus()
        let color = ThemePalette.parseNSColor(hex).withAlphaComponent(0.45)
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 9, y: 9, width: 1.8, height: 1.8)).fill()
        img.unlockFocus()
        tiles[hex] = img
        return img
    }
}

// MARK: - Window Canvas Background (6-Theme Distinct Material)

struct ThemedCanvasBackground: View {
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let p = theme.palette
        ZStack {
            if p.isCozySim {
                p.bgCanvas
                if let linen = theme.cozyTexture("tex_linen_cream") {
                    TiledTextureView(image: linen, opacity: 0.72)
                }
            } else if p.isMonochrome {
                LinearGradient(
                    colors: [p.silverGradTop, p.silverGradBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                p.bgPanel
                TiledTextureView(image: DotPatternCache.tile(hex: p.hex("border_subtle")), opacity: 0.85)
            }
        }
    }
}

struct ThemedOuterWindowFrame<Content: View>: View {
    @EnvironmentObject var theme: ThemeManager
    @ViewBuilder let content: () -> Content

    var body: some View {
        let p = theme.palette
        ZStack {
            if p.isCozySim {
                ZStack {
                    p.woodLight
                    if let oak = theme.cozyTexture("tex_wood_oak") {
                        TiledTextureView(image: oak, opacity: 0.92)
                    }
                }
                content()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(p.woodDark.opacity(0.65), lineWidth: 1.5)
                    )
                    .padding(7)
            } else {
                content()
            }
        }
        .background(p.bgCanvas)
    }
}

// MARK: - Themed Card Container

struct ThemedCard<Content: View>: View {
    @EnvironmentObject var theme: ThemeManager
    var subtle: Bool = false
    var accentTint: Color? = nil
    var borderColor: Color? = nil
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        let p = theme.palette
        let radius = p.radiusCard
        let fillColor = accentTint ?? (subtle ? p.bgCardSubtle : p.bgCard)
        let strokeColor = borderColor ?? (p.isCozySim ? p.borderDefault : p.borderSubtle)

        content()
            .padding(padding)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(fillColor)
                        .shadow(
                            color: p.shadowCardColor,
                            radius: p.isCozySim ? 0 : p.shadowCardBlur * 0.5,
                            x: 0,
                            y: p.isCozySim ? 3 : p.shadowCardY * 0.6
                        )
                    if p.isCozySim, let tex = theme.cozyTexture(subtle ? "tex_kraft_peach" : "tex_linen_cream") {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color.clear)
                            .background(TiledTextureView(image: tex, opacity: subtle ? 0.22 : 0.16))
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(strokeColor, lineWidth: p.cardBorderWidth)
            )
            .overlay(
                Group {
                    if p.isCozySim {
                        // Subtle inner cream highlight
                        RoundedRectangle(cornerRadius: max(4, radius - 1.5), style: .continuous)
                            .stroke(p.innerHighlight.opacity(0.55), lineWidth: 1)
                            .padding(1.5)
                    } else if p.isJournal && !subtle {
                        RoundedRectangle(cornerRadius: max(4, radius - 2), style: .continuous)
                            .stroke(p.innerHighlight.opacity(0.7), lineWidth: 0.75)
                            .padding(1)
                    }
                }
            )
    }
}

// MARK: - Cozy Recessed Slot (for Stats / Reward Items)

struct ThemedSlot<Content: View>: View {
    @EnvironmentObject var theme: ThemeManager
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        let p = theme.palette
        let radius = max(10, p.radiusCard - 2)
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(p.isCozySim ? p.slotBg : p.bgCardSubtle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(p.isCozySim ? p.woodMid.opacity(0.55) : p.borderSubtle, lineWidth: p.isCozySim ? 1.5 : 1)
            )
    }
}

// MARK: - Themed Button Style (Primary / Secondary / Cancel / Danger)

enum ThemedButtonKind {
    case primary
    case secondary
    case cancel
    case danger
    case urgent
}

struct ThemedButtonStyle: ButtonStyle {
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.isEnabled) private var isEnabled
    let kind: ThemedButtonKind
    var compact: Bool = false
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        ThemedButtonBody(
            configuration: configuration,
            kind: kind,
            compact: compact,
            fullWidth: fullWidth,
            isEnabled: isEnabled
        )
    }
}

private struct ThemedButtonBody: View {
    @EnvironmentObject var theme: ThemeManager
    let configuration: ButtonStyle.Configuration
    let kind: ThemedButtonKind
    let compact: Bool
    let fullWidth: Bool
    let isEnabled: Bool
    @State private var hovering = false

    var body: some View {
        let p = theme.palette
        let pressed = configuration.isPressed && isEnabled
        let radius = p.radiusButton
        let bevel: CGFloat = p.isCozySim ? (compact ? 2.0 : 3.0) : 0

        let bg: Color = {
            if !isEnabled { return p.disabledBg }
            switch kind {
            case .primary:
                return pressed ? p.accentPressed : (hovering ? p.accentHover : p.accentPrimary)
            case .secondary:
                return pressed ? p.secondaryPressed : (hovering ? p.secondaryHover : p.secondaryBg)
            case .cancel:
                return pressed ? p.secondaryBg : (hovering ? p.bgCardSubtle : p.cancelBg)
            case .danger:
                return pressed ? p.statusUrgent10s : (hovering ? p.statusUrgent30s : p.statusUrgent30sSoft)
            case .urgent:
                return pressed ? p.statusUrgent10s.opacity(0.88) : (hovering ? p.statusUrgent30s : p.statusUrgent10s)
            }
        }()

        let fg: Color = {
            if !isEnabled { return p.disabledText }
            switch kind {
            case .primary, .urgent:
                return p.textOnAccent
            case .danger:
                return (hovering || pressed) ? Color.white : p.statusUrgent30s
            case .secondary, .cancel:
                return p.textPrimary
            }
        }()

        let border: Color = {
            if !isEnabled { return p.borderSubtle }
            switch kind {
            case .primary:
                return p.isCozySim ? p.woodOutline : p.accentPrimary.opacity(0.25)
            case .secondary:
                return p.isCozySim ? p.woodDark : p.borderDefault
            case .cancel:
                return p.cancelBorder
            case .danger:
                return p.statusUrgent30s.opacity(0.6)
            case .urgent:
                return p.statusUrgent10s
            }
        }()

        let bevelColor: Color = {
            switch kind {
            case .primary: return p.accentPressed
            case .urgent: return p.statusUrgent10s.opacity(0.75)
            case .danger: return p.statusUrgent30s.opacity(0.45)
            case .secondary, .cancel: return p.woodMid.opacity(0.65)
            }
        }()

        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, compact ? 10 : 15)
            .padding(.vertical, compact ? 5.5 : 8)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                ZStack {
                    if bevel > 0 && !pressed && isEnabled {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(bevelColor)
                            .offset(y: bevel)
                    }
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(bg)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(border, lineWidth: p.isCozySim ? 1.5 : 1)
            )
            .offset(y: (bevel > 0 && pressed) ? bevel * 0.7 : 0)
            .padding(.bottom, bevel)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: pressed)
    }
}

// MARK: - Themed Segmented Control

struct ThemedSegmentedPicker<Option: Hashable>: View {
    @EnvironmentObject var theme: ThemeManager
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var compact: Bool = false

    var body: some View {
        let p = theme.palette
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection = option
                    }
                } label: {
                    Text(label(option))
                        .font(.system(size: compact ? 11.5 : 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? p.textOnAccent : p.textSecondary)
                        .padding(.horizontal, compact ? 8 : 11)
                        .padding(.vertical, compact ? 4.5 : 6)
                        .frame(minWidth: compact ? 32 : 42)
                        .background(
                            RoundedRectangle(cornerRadius: max(6, p.radiusButton - 2), style: .continuous)
                                .fill(isSelected ? p.accentPrimary : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: p.radiusButton, style: .continuous)
                .fill(p.isCozySim ? p.slotBg : p.bgCardSubtle)
        )
        .overlay(
            RoundedRectangle(cornerRadius: p.radiusButton, style: .continuous)
                .stroke(p.borderSubtle, lineWidth: p.isCozySim ? 1.5 : 1)
        )
    }
}

// MARK: - Themed Toggle Switch

struct ThemedSwitch: View {
    @EnvironmentObject var theme: ThemeManager
    @Binding var isOn: Bool

    var body: some View {
        let p = theme.palette
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? p.accentPrimary : p.borderDefault.opacity(0.85))
                    .frame(width: 40, height: 22)
                    .overlay(
                        Capsule()
                            .stroke(p.isCozySim ? p.woodOutline.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
                Circle()
                    .fill(Color.white)
                    .frame(width: 17, height: 17)
                    .shadow(color: Color.black.opacity(0.14), radius: 1.5, x: 0, y: 1)
                    .padding(2.5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Themed Input Field Container

struct ThemedTextField: View {
    @EnvironmentObject var theme: ThemeManager
    let placeholder: String
    @Binding var text: String
    var iconName: String? = nil

    var body: some View {
        let p = theme.palette
        HStack(spacing: 8) {
            if let iconName {
                ThemedIcon(name: iconName, colorKey: "text_muted", size: 14)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(p.textPrimary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                .fill(p.bgInput)
        )
        .overlay(
            RoundedRectangle(cornerRadius: p.radiusInput, style: .continuous)
                .stroke(p.borderDefault, lineWidth: p.isCozySim ? 1.5 : 1)
        )
    }
}

// MARK: - Themed Progress Bar

struct ThemedProgressBar: View {
    @EnvironmentObject var theme: ThemeManager
    let value: Double
    let total: Double
    var fillColor: Color? = nil
    var height: CGFloat = 7

    var body: some View {
        let p = theme.palette
        let fraction = total > 0 ? min(1, max(0, value / total)) : 0
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(p.progressTrack)
                    .overlay(
                        Capsule()
                            .stroke(p.isCozySim ? p.woodMid.opacity(0.35) : Color.clear, lineWidth: 0.75)
                    )
                Capsule()
                    .fill(fillColor ?? p.progressFocus)
                    .frame(width: max(fraction > 0 ? height : 0, geo.size.width * fraction))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Themed Pill Badge

struct ThemedBadge: View {
    @EnvironmentObject var theme: ThemeManager
    let text: String
    var iconName: String? = nil
    var fg: Color? = nil
    var bg: Color? = nil
    var border: Color? = nil
    var iconColorKey: String? = nil

    var body: some View {
        let p = theme.palette
        HStack(spacing: 4) {
            if let iconName {
                ThemedIcon(name: iconName, colorKey: iconColorKey, size: 12)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(fg ?? p.accentPrimary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            Capsule().fill(bg ?? p.accentSoft)
        )
        .overlay(
            Capsule().stroke(border ?? (fg ?? p.accentPrimary).opacity(0.25), lineWidth: p.isCozySim ? 1.2 : 0.8)
        )
    }
}

// MARK: - Custom 6-Theme Confirmation Modal (Replaces System NSAlert / .alert)

struct ConfirmModalConfig: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let petState: String
    let cancelTitle: String
    let confirmTitle: String
    let confirmKind: ThemedButtonKind
    let onConfirm: () -> Void
}

struct ThemedConfirmModalOverlay: View {
    @EnvironmentObject var theme: ThemeManager
    let config: ConfirmModalConfig
    let onDismiss: () -> Void
    @State private var confirmed = false

    var body: some View {
        let p = theme.palette
        let radius = p.radiusModal

        ZStack {
            // Soft dimmed backdrop (tapping dismisses cleanly without clearing form)
            Color.black.opacity(p.isMonochrome ? 0.24 : 0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    guard !confirmed else { return }
                    onDismiss()
                }

            VStack(spacing: 14) {
                HStack {
                    Spacer()
                    Button {
                        guard !confirmed else { return }
                        onDismiss()
                    } label: {
                        ThemedIcon(name: "close", colorKey: "text_muted", size: 12)
                            .padding(5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭弹窗")
                }
                .padding(.bottom, -10)

                // Original B&W Liu Kanshan avatar badge (never tinted)
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(p.isCozySim ? p.clothSage.opacity(0.65) : p.accentSoft.opacity(0.75))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(p.isCozySim ? p.woodMid.opacity(0.6) : p.borderDefault, lineWidth: p.isCozySim ? 1.5 : 1)
                        )
                    if let img = theme.petStaticImage(config.petState) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 70, height: 70)
                    }
                }
                .frame(width: 82, height: 82)

                VStack(spacing: 7) {
                    Text(config.title)
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(config.message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(p.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 6)

                HStack(spacing: 10) {
                    Button(config.cancelTitle) {
                        guard !confirmed else { return }
                        onDismiss()
                    }
                    .buttonStyle(ThemedButtonStyle(kind: .secondary, fullWidth: true))

                    Button(config.confirmTitle) {
                        guard !confirmed else { return }
                        confirmed = true
                        onDismiss()
                        config.onConfirm()
                    }
                    .buttonStyle(ThemedButtonStyle(kind: config.confirmKind, fullWidth: true))
                    .disabled(confirmed)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 20)
            .frame(width: 372)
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
            .overlay(
                Group {
                    if p.isCozySim {
                        RoundedRectangle(cornerRadius: max(6, radius - 2), style: .continuous)
                            .stroke(p.innerHighlight.opacity(0.6), lineWidth: 1)
                            .padding(2)
                    }
                }
            )
        }
        .transition(.opacity)
    }
}

// MARK: - Adaptive Speech Bubble Shape (Left/Right Mirror + Top/Bottom Flip)

enum BubbleTailEdge {
    case bottom // Bubble sits ABOVE pet, tail points DOWN to pet
    case top    // Bubble sits BELOW pet, tail points UP to pet
}

struct SpeechBubbleShape: InsettableShape {
    var cornerRadius: CGFloat
    var tailEdge: BubbleTailEdge
    var tailX: CGFloat // Horizontal center of tail tip in local coordinates
    var tailWidth: CGFloat
    var tailHeight: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let bodyRect = tailEdge == .bottom
            ? CGRect(x: insetRect.minX, y: insetRect.minY, width: max(20, insetRect.width), height: max(20, insetRect.height - tailHeight))
            : CGRect(x: insetRect.minX, y: insetRect.minY + tailHeight, width: max(20, insetRect.width), height: max(20, insetRect.height - tailHeight))

        let r = max(2, min(cornerRadius - insetAmount * 0.5, min(bodyRect.width, bodyRect.height) / 2))
        let halfTail = max(4, tailWidth / 2 - insetAmount * 0.4)
        let clampedTailX = min(max(bodyRect.minX + r + halfTail + 4, tailX), bodyRect.maxX - r - halfTail - 4)

        var path = Path()

        // Start top-left after corner
        path.move(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY))

        if tailEdge == .top {
            path.addLine(to: CGPoint(x: clampedTailX - halfTail, y: bodyRect.minY))
            path.addQuadCurve(
                to: CGPoint(x: clampedTailX, y: insetRect.minY),
                control: CGPoint(x: clampedTailX - halfTail * 0.25, y: insetRect.minY + tailHeight * 0.22)
            )
            path.addQuadCurve(
                to: CGPoint(x: clampedTailX + halfTail, y: bodyRect.minY),
                control: CGPoint(x: clampedTailX + halfTail * 0.25, y: insetRect.minY + tailHeight * 0.22)
            )
        }

        // Top-right corner
        path.addLine(to: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY))
        path.addArc(
            center: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )

        // Right edge & bottom-right corner
        path.addLine(to: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY - r))
        path.addArc(
            center: CGPoint(x: bodyRect.maxX - r, y: bodyRect.maxY - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )

        if tailEdge == .bottom {
            path.addLine(to: CGPoint(x: clampedTailX + halfTail, y: bodyRect.maxY))
            path.addQuadCurve(
                to: CGPoint(x: clampedTailX, y: insetRect.maxY),
                control: CGPoint(x: clampedTailX + halfTail * 0.25, y: insetRect.maxY - tailHeight * 0.22)
            )
            path.addQuadCurve(
                to: CGPoint(x: clampedTailX - halfTail, y: bodyRect.maxY),
                control: CGPoint(x: clampedTailX - halfTail * 0.25, y: insetRect.maxY - tailHeight * 0.22)
            )
        }

        // Bottom-left corner
        path.addLine(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY))
        path.addArc(
            center: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )

        // Left edge & top-left corner
        path.addLine(to: CGPoint(x: bodyRect.minX, y: bodyRect.minY + r))
        path.addArc(
            center: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )

        path.closeSubpath()
        return path
    }
}
