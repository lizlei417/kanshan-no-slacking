import AppKit
import ImageIO
import SwiftUI

enum AppThemeID: String, CaseIterable, Codable, Identifiable {
    case red = "red"
    case yellow = "yellow"
    case green = "green"
    case blue = "blue"
    case cozySimulation = "cozy_simulation"
    case monochrome = "monochrome"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .red: return "草莓奶霜"
        case .yellow: return "奶油布丁"
        case .green: return "抹茶森林"
        case .blue: return "云朵苏打"
        case .cozySimulation: return "看山的小屋"
        case .monochrome: return "看山本色"
        }
    }

    var subtitle: String {
        switch self {
        case .red: return "低饱和红 · 日系手账"
        case .yellow: return "低饱和黄 · 日系手账"
        case .green: return "低饱和绿 · 日系手账"
        case .blue: return "低饱和蓝 · 日系手账"
        case .cozySimulation: return "模拟经营 · 治愈小屋"
        case .monochrome: return "黑白银灰 · 极简原生"
        }
    }

    var code: String {
        switch self {
        case .red: return "Theme 01"
        case .yellow: return "Theme 02"
        case .green: return "Theme 03"
        case .blue: return "Theme 04"
        case .cozySimulation: return "Theme 05"
        case .monochrome: return "Theme 06"
        }
    }
}

struct ThemeSpec: Decodable {
    struct Surface: Decodable {
        let texture: String
        let accent_motif: String
        let motif_color: String
        let card_border_width: Double
        let panel_border_width: Double
        let bubble_border_width: Double
        let inner_highlight: String
        let bevel_bottom: Double?
        let stitch_accent: Bool
    }
    struct Radii: Decodable {
        let panel: Double
        let card: Double
        let modal: Double
        let bubble: Double
        let button: Double
        let button_pill: Double
        let input: Double
        let tag: Double
        let progress: Double
    }
    struct ShadowSpec: Decodable {
        let x: Double
        let y: Double
        let blur: Double
        let spread: Double
        let color: String
    }
    struct Shadows: Decodable {
        let card: ShadowSpec
        let panel: ShadowSpec
        let bubble: ShadowSpec
        let floating: ShadowSpec
    }
    struct BubbleSpec: Decodable {
        let min_width: Double
        let max_width: Double
        let lookup_width: Double
        let tail_height: Double
        let tail_width: Double
        let tail_inset_x: Double
        let pet_clearance_px: Double
        let mirror_threshold_right_px: Double
    }

    let id: String
    let code: String
    let name_zh: String
    let name_en: String
    let family: String
    let icon_style: String
    let description: String
    let palette_reference: [String]
    let colors: [String: String]
    let surface: Surface
    let radii: Radii
    let shadows: Shadows
    let bubble_spec: BubbleSpec
}

struct ThemePalette {
    let themeID: AppThemeID
    let spec: ThemeSpec

    var isCozySim: Bool { themeID == .cozySimulation }
    var isMonochrome: Bool { themeID == .monochrome }
    var isJournal: Bool { !isCozySim && !isMonochrome }
    var iconStyle: String { spec.icon_style }

    func hex(_ key: String, fallback: String = "#523D40") -> String {
        spec.colors[key] ?? fallback
    }

    func color(_ key: String, fallback: String = "#523D40") -> Color {
        Self.parseColor(hex(key, fallback: fallback))
    }

    func nsColor(_ key: String, fallback: String = "#523D40") -> NSColor {
        Self.parseNSColor(hex(key, fallback: fallback))
    }

    var paletteSwatches: [Color] { spec.palette_reference.map(Self.parseColor) }

    // Backgrounds
    var bgCanvas: Color { color("bg_canvas", fallback: "#FBF2EF") }
    var bgPanel: Color { color("bg_panel", fallback: "#FFF9F7") }
    var bgCard: Color { color("bg_card", fallback: "#FFFFFF") }
    var bgCardSubtle: Color { color("bg_card_subtle", fallback: "#F8EBE8") }
    var bgElevated: Color { color("bg_elevated", fallback: "#FFFFFF") }
    var bgInput: Color { color("bg_input", fallback: "#FFFFFF") }
    var bgNav: Color { color("bg_nav", fallback: "#F6E5E2") }

    // Borders
    var borderSubtle: Color { color("border_subtle", fallback: "#EFE0DC") }
    var borderDefault: Color { color("border_default", fallback: "#E6CBC6") }
    var borderStrong: Color { color("border_strong", fallback: "#D4A3A0") }
    var borderFocus: Color { color("border_focus", fallback: "#B96F76") }

    // Typography
    var textPrimary: Color { color("text_primary", fallback: "#523D40") }
    var textSecondary: Color { color("text_secondary", fallback: "#7D6468") }
    var textMuted: Color { color("text_muted", fallback: "#A89093") }
    var textOnAccent: Color { color("text_on_accent", fallback: "#FFFFFF") }

    // Accents & Controls
    var accentPrimary: Color { color("accent_primary", fallback: "#B96F76") }
    var accentHover: Color { color("accent_hover", fallback: "#A85E65") }
    var accentPressed: Color { color("accent_pressed", fallback: "#924E55") }
    var accentSoft: Color { color("accent_soft", fallback: "#F2DAD6") }
    var accentMedium: Color { color("accent_medium", fallback: "#DBA5A3") }

    var secondaryBg: Color { color("secondary_bg", fallback: "#F4E3E0") }
    var secondaryHover: Color { color("secondary_hover", fallback: "#ECD4CF") }
    var secondaryPressed: Color { color("secondary_pressed", fallback: "#E0C0BA") }
    var cancelBg: Color { color("cancel_bg", fallback: "#F7F1F0") }
    var cancelBorder: Color { color("cancel_border", fallback: "#E3D6D4") }
    var disabledBg: Color { color("disabled_bg", fallback: "#F1EAE9") }
    var disabledText: Color { color("disabled_text", fallback: "#B9AAAB") }

    // Status semantics
    var statusFocus: Color { color("status_focus", fallback: "#7FA07A") }
    var statusFocusSoft: Color { color("status_focus_soft", fallback: "#EBF2E8") }
    var statusRecovery: Color { color("status_recovery", fallback: "#789EB2") }
    var statusRecoverySoft: Color { color("status_recovery_soft", fallback: "#E9F2F7") }
    var statusLookup: Color { color("status_lookup", fallback: "#C79658") }
    var statusLookupSoft: Color { color("status_lookup_soft", fallback: "#FBF1E3") }
    var statusWarning: Color { color("status_warning", fallback: "#D4886A") }
    var statusWarningSoft: Color { color("status_warning_soft", fallback: "#FCECE5") }
    var statusUrgent30s: Color { color("status_urgent_30s", fallback: "#CC655E") }
    var statusUrgent30sSoft: Color { color("status_urgent_30s_soft", fallback: "#FCE6E4") }
    var statusUrgent10s: Color { color("status_urgent_10s", fallback: "#B83B3B") }
    var statusUrgent10sSoft: Color { color("status_urgent_10s_soft", fallback: "#FBDAD8") }
    var statusSuccess: Color { color("status_success", fallback: "#749A74") }
    var statusPerfect: Color { color("status_perfect", fallback: "#C9934E") }
    var statusFail: Color { color("status_fail", fallback: "#9A8488") }
    var statusPaused: Color { color("status_paused", fallback: "#998B8D") }

    // Progress bars
    var progressTrack: Color { color("progress_track", fallback: "#F2E2DF") }
    var progressFocus: Color { color("progress_focus", fallback: "#B96F76") }
    var progressExp: Color { color("progress_exp", fallback: "#D69E5E") }
    var progressDistraction: Color { color("progress_distraction", fallback: "#D26D66") }

    // Cozy simulation specials
    var woodLight: Color { color("wood_light", fallback: "#E8CFA6") }
    var woodMid: Color { color("wood_mid", fallback: "#C99F73") }
    var woodDark: Color { color("wood_dark", fallback: "#9E734E") }
    var woodOutline: Color { color("wood_outline", fallback: "#6E4F3A") }
    var clothCream: Color { color("cloth_cream", fallback: "#FAF1E2") }
    var clothSage: Color { color("cloth_sage", fallback: "#DCE7D4") }
    var slotBg: Color { color("slot_bg", fallback: "#EFE1C9") }
    var slotInner: Color { color("slot_inner", fallback: "#E2CEAE") }

    // Monochrome specials
    var silverGradTop: Color { color("silver_grad_top", fallback: "#FFFFFF") }
    var silverGradBottom: Color { color("silver_grad_bottom", fallback: "#F3F4F6") }

    // Surface & Geometry
    var motifColor: Color { Self.parseColor(spec.surface.motif_color) }
    var innerHighlight: Color { Self.parseColor(spec.surface.inner_highlight) }
    var cardBorderWidth: CGFloat { CGFloat(spec.surface.card_border_width) }
    var panelBorderWidth: CGFloat { CGFloat(spec.surface.panel_border_width) }
    var bubbleBorderWidth: CGFloat { CGFloat(spec.surface.bubble_border_width) }
    var bevelBottom: CGFloat { CGFloat(spec.surface.bevel_bottom ?? 0) }
    var stitchAccent: Bool { spec.surface.stitch_accent }

    var radiusPanel: CGFloat { CGFloat(spec.radii.panel) }
    var radiusCard: CGFloat { CGFloat(spec.radii.card) }
    var radiusModal: CGFloat { CGFloat(spec.radii.modal) }
    var radiusBubble: CGFloat { CGFloat(spec.radii.bubble) }
    var radiusButton: CGFloat { CGFloat(spec.radii.button) }
    var radiusInput: CGFloat { CGFloat(spec.radii.input) }
    var radiusTag: CGFloat { CGFloat(spec.radii.tag) }

    var shadowCardColor: Color { Self.parseColor(spec.shadows.card.color) }
    var shadowCardBlur: CGFloat { CGFloat(spec.shadows.card.blur) }
    var shadowCardY: CGFloat { CGFloat(spec.shadows.card.y) }
    var shadowBubbleColor: Color { Self.parseColor(spec.shadows.bubble.color) }
    var shadowBubbleBlur: CGFloat { CGFloat(spec.shadows.bubble.blur) }
    var shadowBubbleY: CGFloat { CGFloat(spec.shadows.bubble.y) }
    var shadowFloatingColor: Color { Self.parseColor(spec.shadows.floating.color) }
    var shadowFloatingBlur: CGFloat { CGFloat(spec.shadows.floating.blur) }
    var shadowFloatingY: CGFloat { CGFloat(spec.shadows.floating.y) }

    var bubbleMinWidth: CGFloat { CGFloat(spec.bubble_spec.min_width) }
    var bubbleMaxWidth: CGFloat { CGFloat(spec.bubble_spec.max_width) }
    var bubbleLookupWidth: CGFloat { CGFloat(spec.bubble_spec.lookup_width) }
    var tailHeight: CGFloat { CGFloat(spec.bubble_spec.tail_height) }
    var tailWidth: CGFloat { CGFloat(spec.bubble_spec.tail_width) }
    var tailInsetX: CGFloat { CGFloat(spec.bubble_spec.tail_inset_x) }
    var petClearance: CGFloat { max(14, CGFloat(spec.bubble_spec.pet_clearance_px)) }
    var mirrorThresholdRight: CGFloat { CGFloat(spec.bubble_spec.mirror_threshold_right_px) }

    static func parseColor(_ raw: String) -> Color {
        Color(nsColor: parseNSColor(raw))
    }

    static func parseNSColor(_ raw: String) -> NSColor {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            var value: UInt64 = 0
            Scanner(string: hex).scanHexInt64(&value)
            if hex.count == 6 {
                let r = CGFloat((value >> 16) & 0xFF) / 255.0
                let g = CGFloat((value >> 8) & 0xFF) / 255.0
                let b = CGFloat(value & 0xFF) / 255.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
            } else if hex.count == 8 {
                let r = CGFloat((value >> 24) & 0xFF) / 255.0
                let g = CGFloat((value >> 16) & 0xFF) / 255.0
                let b = CGFloat((value >> 8) & 0xFF) / 255.0
                let a = CGFloat(value & 0xFF) / 255.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
            }
        } else if trimmed.lowercased().hasPrefix("rgba(") && trimmed.hasSuffix(")") {
            let body = trimmed.dropFirst(5).dropLast()
            let parts = body.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 4 {
                return NSColor(
                    srgbRed: CGFloat(parts[0]) / 255.0,
                    green: CGFloat(parts[1]) / 255.0,
                    blue: CGFloat(parts[2]) / 255.0,
                    alpha: CGFloat(parts[3])
                )
            }
        }
        return NSColor(srgbRed: 0.32, green: 0.24, blue: 0.25, alpha: 1.0)
    }
}

final class ThemeManager: ObservableObject {
    @Published private(set) var currentID: AppThemeID
    @Published private(set) var palette: ThemePalette

    let prefs: Preferences
    private let uiRoot: URL?
    private var specs: [AppThemeID: ThemeSpec] = [:]
    private var svgTextCache: [String: String] = [:]
    private var iconImageCache: [String: NSImage] = [:]
    private var thumbnailCache: [AppThemeID: NSImage] = [:]
    private var rewardImageCache: [String: NSImage] = [:]
    private var cozyTextureCache: [String: NSImage] = [:]
    private var petImageCache: [String: NSImage] = [:]
    private var roomImageCache: [String: NSImage] = [:]

    var onChange: (() -> Void)?

    init(prefs: Preferences) {
        self.prefs = prefs
        self.uiRoot = Bundle.main.resourceURL?.appendingPathComponent("ui")
        var loaded: [AppThemeID: ThemeSpec] = [:]
        for themeID in AppThemeID.allCases {
            if let url = Bundle.main.resourceURL?.appendingPathComponent("ui/themes/\(themeID.rawValue)/theme.json"),
               let data = try? Data(contentsOf: url),
               let spec = try? JSONDecoder().decode(ThemeSpec.self, from: data)
            {
                loaded[themeID] = spec
            }
        }
        self.specs = loaded
        let savedID = AppThemeID(rawValue: prefs.theme) ?? .red
        self.currentID = savedID
        let spec = loaded[savedID] ?? Self.fallbackSpec(for: savedID)
        self.palette = ThemePalette(themeID: savedID, spec: spec)
        if savedID == .cozySimulation {
            preloadCozyTextures()
        }
    }

    func spec(for id: AppThemeID) -> ThemeSpec {
        specs[id] ?? Self.fallbackSpec(for: id)
    }

    func palette(for id: AppThemeID) -> ThemePalette {
        ThemePalette(themeID: id, spec: spec(for: id))
    }

    func select(_ id: AppThemeID) {
        guard id != currentID else { return }
        prefs.theme = id.rawValue
        currentID = id
        palette = ThemePalette(themeID: id, spec: spec(for: id))
        // Evict previous theme's rendered icons & unused textures to keep RSS minimal
        iconImageCache.removeAll()
        if id == .cozySimulation {
            preloadCozyTextures()
        } else {
            cozyTextureCache.removeAll()
        }
        onChange?()
    }

    func syncFromPreferences() {
        let target = AppThemeID(rawValue: prefs.theme) ?? .red
        if target != currentID {
            select(target)
        }
    }

    func icon(_ name: String, hexColor: String? = nil) -> NSImage? {
        let style = palette.iconStyle
        let effectiveHex = style == "simulation" ? "orig" : (hexColor ?? palette.hex("accent_primary"))
        let cacheKey = "\(style):\(name):\(effectiveHex)"
        if let cached = iconImageCache[cacheKey] {
            return cached
        }
        let svgKey = "\(style)/icon_\(name)"
        let rawSVG: String
        if let cachedText = svgTextCache[svgKey] {
            rawSVG = cachedText
        } else if let url = uiRoot?.appendingPathComponent("icons/\(style)/icon_\(name).svg"),
                  let text = try? String(contentsOf: url, encoding: .utf8)
        {
            svgTextCache[svgKey] = text
            rawSVG = text
        } else {
            return nil
        }

        let processed = style == "simulation"
            ? rawSVG
            : rawSVG.replacingOccurrences(of: "currentColor", with: effectiveHex)
        guard let image = NSImage(data: Data(processed.utf8)) else { return nil }
        image.isTemplate = false
        if iconImageCache.count > 220 {
            iconImageCache.removeAll()
        }
        iconImageCache[cacheKey] = image
        return image
    }

    func thumbnail(for id: AppThemeID) -> NSImage? {
        if let cached = thumbnailCache[id] { return cached }
        guard let url = uiRoot?.appendingPathComponent("themes/\(id.rawValue)/theme_thumbnail.png") else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 420,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        {
            let img = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2))
            thumbnailCache[id] = img
            return img
        }
        guard let img = NSImage(contentsOf: url) else { return nil }
        thumbnailCache[id] = img
        return img
    }

    func rewardImage(_ name: String) -> NSImage? {
        if let cached = rewardImageCache[name] { return cached }
        guard let url = uiRoot?.appendingPathComponent("rewards/\(name).png"),
              let img = NSImage(contentsOf: url)
        else { return nil }
        rewardImageCache[name] = img
        return img
    }

    func cozyTexture(_ name: String) -> NSImage? {
        guard currentID == .cozySimulation else { return nil }
        if let cached = cozyTextureCache[name] { return cached }
        guard let url = uiRoot?.appendingPathComponent("themes/cozy_simulation/textures/\(name).png"),
              let img = NSImage(contentsOf: url)
        else { return nil }
        cozyTextureCache[name] = img
        return img
    }

    func roomImage(_ relativePath: String) -> NSImage? {
        if let cached = roomImageCache[relativePath] { return cached }
        guard let url = uiRoot?.appendingPathComponent("room/\(relativePath)"),
              let img = NSImage(contentsOf: url)
        else { return nil }
        if roomImageCache.count > 48 { roomImageCache.removeAll() }
        roomImageCache[relativePath] = img
        return img
    }

    /// Loads original black-and-white Liu Kanshan character frame without tinting or redrawing.
    func petStaticImage(_ stateID: String = "reading") -> NSImage? {
        if let cached = petImageCache[stateID] { return cached }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("\(stateID)/runtime/frame_000.webp"),
              let img = NSImage(contentsOf: url)
        else { return nil }
        petImageCache[stateID] = img
        return img
    }

    private func preloadCozyTextures() {
        for name in ["tex_wood_oak", "tex_linen_cream", "tex_cloth_sage", "tex_kraft_peach"] {
            _ = cozyTexture(name)
        }
    }

    private static func fallbackSpec(for id: AppThemeID) -> ThemeSpec {
        ThemeSpec(
            id: id.rawValue,
            code: id.code,
            name_zh: id.shortName,
            name_en: id.rawValue,
            family: id == .cozySimulation ? "cozy_simulation_game" : (id == .monochrome ? "japanese_minimal_macos" : "japanese_journal"),
            icon_style: id == .cozySimulation ? "simulation" : (id == .monochrome ? "monochrome" : "journal"),
            description: id.subtitle,
            palette_reference: ["#FBF2EF", "#F2DAD6", "#DBA5A3", "#B96F76", "#624B4E"],
            colors: [:],
            surface: .init(
                texture: "washi",
                accent_motif: "washi",
                motif_color: "#EBC8C3",
                card_border_width: 1.25,
                panel_border_width: 1.5,
                bubble_border_width: 1.5,
                inner_highlight: "rgba(255,255,255,0.75)",
                bevel_bottom: id == .cozySimulation ? 3.0 : nil,
                stitch_accent: id != .monochrome
            ),
            radii: .init(panel: 20, card: 14, modal: 18, bubble: 18, button: 11, button_pill: 999, input: 10, tag: 8, progress: 999),
            shadows: .init(
                card: .init(x: 0, y: 4, blur: 12, spread: 0, color: "rgba(0,0,0,0.08)"),
                panel: .init(x: 0, y: 10, blur: 24, spread: -2, color: "rgba(0,0,0,0.12)"),
                bubble: .init(x: 0, y: 6, blur: 16, spread: 0, color: "rgba(0,0,0,0.14)"),
                floating: .init(x: 0, y: 8, blur: 20, spread: -2, color: "rgba(0,0,0,0.15)")
            ),
            bubble_spec: .init(
                min_width: 160,
                max_width: 300,
                lookup_width: 292,
                tail_height: 12,
                tail_width: 22,
                tail_inset_x: 32,
                pet_clearance_px: 14,
                mirror_threshold_right_px: 320
            )
        )
    }
}
