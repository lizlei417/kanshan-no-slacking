import AppKit
import SwiftUI

// MARK: - Cottage Data Interfaces

enum RoomItemCategory: String, Codable, CaseIterable {
    case furniture
    case wallDecoration
    case floorDecoration
    case deskProp
    case food
    case environment
}

/// Visual layering group used for default initial order only (no movement/placement restriction).
enum RoomPlacementZone: String, Codable {
    case wall
    case floorRug
    case floorFurniture
    case smallProp
}

enum RoomItemPerspective: String, Codable, Equatable {
    case angled
    case front
}

struct RoomPlacement: Identifiable, Codable, Equatable {
    let id: String
    /// Showcase thumbnail & original angled asset (used in Furniture Warehouse, lists, and angled room view)
    let assetPath: String
    /// Front-view / weak-perspective scene asset (optional; when present, item supports full 4-state perspective + mirror switching)
    let sceneAssetPath: String?
    let displayName: String
    let category: RoomItemCategory
    let zone: RoomPlacementZone
    /// Normalized center position (0...1) within the room stage
    var x: Double
    var y: Double
    /// Normalized width relative to stage width
    let widthRatio: Double
    /// Vertical offset from center to floor contact baseline (used for default initial rank)
    let footOffset: Double
    let opacity: Double

    var supportsDualPerspective: Bool {
        sceneAssetPath != nil
    }

    func stageAssetPath(for perspective: RoomItemPerspective) -> String {
        switch perspective {
        case .angled: return assetPath
        case .front: return sceneAssetPath ?? assetPath
        }
    }

    init(
        id: String,
        assetPath: String,
        sceneAssetPath: String? = nil,
        displayName: String,
        category: RoomItemCategory,
        zone: RoomPlacementZone,
        x: Double,
        y: Double,
        widthRatio: Double,
        footOffset: Double = 0.08,
        opacity: Double = 1.0
    ) {
        self.id = id
        self.assetPath = assetPath
        self.sceneAssetPath = sceneAssetPath
        self.displayName = displayName
        self.category = category
        self.zone = zone
        self.x = x
        self.y = y
        self.widthRatio = widthRatio
        self.footOffset = footOffset
        self.opacity = opacity
    }

    var defaultLayerRank: Double {
        switch zone {
        case .wall: return 10.0
        case .floorRug: return 14.0
        case .floorFurniture: return 20.0 + min(1.0, max(0.0, y + footOffset)) * 40.0
        case .smallProp: return 38.0 + min(1.0, max(0.0, y + footOffset * 0.5)) * 40.0
        }
    }
}

enum RoomAtmosphere: String, CaseIterable {
    case day = "日间阳光"
    case night = "夜晚星月"

    /// Automatic rule: 06:00–17:59 -> Daytime, 18:00–05:59 -> Nighttime
    static func forDate(_ date: Date = Date()) -> RoomAtmosphere {
        let hour = Calendar.current.component(.hour, from: date)
        return (hour >= 6 && hour < 18) ? .day : .night
    }

    var previewHour: Double {
        switch self {
        case .day: return 11.5
        case .night: return 22.0
        }
    }
}

enum RoomTrayTab: String, CaseIterable {
    case snacks = "零食"
    case warehouse = "家具"
}

// MARK: - Continuous 24-Hour Atmosphere Gradient Interpolation Engine

struct RGBA {
    let r: Double
    let g: Double
    let b: Double
    let a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1.0) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    var color: Color {
        Color(nsColor: NSColor(srgbRed: r, green: g, blue: b, alpha: a))
    }

    static func lerp(_ c0: RGBA, _ c1: RGBA, t: Double) -> RGBA {
        RGBA(
            c0.r + (c1.r - c0.r) * t,
            c0.g + (c1.g - c0.g) * t,
            c0.b + (c1.b - c0.b) * t,
            c0.a + (c1.a - c0.a) * t
        )
    }
}

struct RoomTimeAtmosphere {
    let hourFraction: Double
    let skyTop: RGBA
    let skyMid: RGBA
    let skyBottom: RGBA
    let foliageLeft: RGBA
    let foliageRight: RGBA
    let starOpacity: Double
    let moonOpacity: Double
    let sunbeamOpacity: Double
    let sunbeamTint: RGBA
    let interiorTint: RGBA
    let furnitureMultiply: RGBA
    let lampGlowOpacity: Double

    /// Convenience flag for subtle dark-mode contrast tweaks (e.g. clock face & pet contact shadow)
    var darkness: Double {
        min(1.0, max(0.0, lampGlowOpacity))
    }

    private struct Keyframe {
        let hour: Double
        let skyTop: RGBA
        let skyMid: RGBA
        let skyBottom: RGBA
        let foliageLeft: RGBA
        let foliageRight: RGBA
        let starOpacity: Double
        let moonOpacity: Double
        let sunbeamOpacity: Double
        let sunbeamTint: RGBA
        let interiorTint: RGBA
        let furnitureMultiply: RGBA
        let lampGlowOpacity: Double
    }

    // 7 continuous keyframes across the 24-hour cycle (wrapping smoothly at 00:00 == 24:00)
    private static let keyframes: [Keyframe] = [
        // 00:00 Deep Night
        Keyframe(
            hour: 0.0,
            skyTop: RGBA(0.08, 0.12, 0.24),
            skyMid: RGBA(0.13, 0.19, 0.35),
            skyBottom: RGBA(0.18, 0.26, 0.42),
            foliageLeft: RGBA(0.07, 0.12, 0.19, 0.92),
            foliageRight: RGBA(0.09, 0.15, 0.22, 0.92),
            starOpacity: 1.0, moonOpacity: 1.0,
            sunbeamOpacity: 0.0, sunbeamTint: RGBA(1.0, 0.95, 0.85),
            interiorTint: RGBA(0.10, 0.14, 0.27, 0.35),
            furnitureMultiply: RGBA(0.79, 0.82, 0.92),
            lampGlowOpacity: 1.0
        ),
        // 05:00 Pre-Dawn Twilight (beginning to brighten)
        Keyframe(
            hour: 5.0,
            skyTop: RGBA(0.14, 0.19, 0.36),
            skyMid: RGBA(0.27, 0.30, 0.48),
            skyBottom: RGBA(0.49, 0.41, 0.54),
            foliageLeft: RGBA(0.14, 0.20, 0.27, 0.88),
            foliageRight: RGBA(0.17, 0.24, 0.30, 0.88),
            starOpacity: 0.55, moonOpacity: 0.65,
            sunbeamOpacity: 0.05, sunbeamTint: RGBA(1.0, 0.85, 0.72),
            interiorTint: RGBA(0.18, 0.19, 0.32, 0.24),
            furnitureMultiply: RGBA(0.85, 0.86, 0.92),
            lampGlowOpacity: 0.72
        ),
        // 06:45 Early Morning / Dawn (soft peach sunrise & brightening sky)
        Keyframe(
            hour: 6.75,
            skyTop: RGBA(0.44, 0.66, 0.84),
            skyMid: RGBA(0.79, 0.77, 0.81),
            skyBottom: RGBA(0.98, 0.82, 0.66),
            foliageLeft: RGBA(0.46, 0.60, 0.44, 0.78),
            foliageRight: RGBA(0.52, 0.66, 0.46, 0.78),
            starOpacity: 0.05, moonOpacity: 0.08,
            sunbeamOpacity: 0.30, sunbeamTint: RGBA(1.0, 0.90, 0.76),
            interiorTint: RGBA(0.98, 0.84, 0.68, 0.09),
            furnitureMultiply: RGBA(0.99, 0.96, 0.93),
            lampGlowOpacity: 0.18
        ),
        // 11:30 Bright Daytime
        Keyframe(
            hour: 11.5,
            skyTop: RGBA(0.52, 0.78, 0.94),
            skyMid: RGBA(0.74, 0.88, 0.97),
            skyBottom: RGBA(0.91, 0.96, 0.99),
            foliageLeft: RGBA(0.58, 0.74, 0.48, 0.72),
            foliageRight: RGBA(0.64, 0.79, 0.52, 0.72),
            starOpacity: 0.0, moonOpacity: 0.0,
            sunbeamOpacity: 0.48, sunbeamTint: RGBA(1.0, 0.98, 0.92),
            interiorTint: RGBA(1.0, 0.98, 0.92, 0.0),
            furnitureMultiply: RGBA(1.0, 1.0, 1.0),
            lampGlowOpacity: 0.0
        ),
        // 16:30 Golden Afternoon
        Keyframe(
            hour: 16.5,
            skyTop: RGBA(0.52, 0.73, 0.89),
            skyMid: RGBA(0.80, 0.84, 0.86),
            skyBottom: RGBA(0.96, 0.85, 0.67),
            foliageLeft: RGBA(0.50, 0.63, 0.39, 0.76),
            foliageRight: RGBA(0.57, 0.68, 0.42, 0.76),
            starOpacity: 0.0, moonOpacity: 0.0,
            sunbeamOpacity: 0.42, sunbeamTint: RGBA(1.0, 0.86, 0.62),
            interiorTint: RGBA(0.95, 0.76, 0.48, 0.08),
            furnitureMultiply: RGBA(1.0, 0.96, 0.90),
            lampGlowOpacity: 0.14
        ),
        // 18:15 Sunset / Dusk (warm coral-amber sky transitioning into evening)
        Keyframe(
            hour: 18.25,
            skyTop: RGBA(0.30, 0.33, 0.55),
            skyMid: RGBA(0.73, 0.45, 0.49),
            skyBottom: RGBA(0.95, 0.65, 0.42),
            foliageLeft: RGBA(0.24, 0.25, 0.28, 0.86),
            foliageRight: RGBA(0.29, 0.29, 0.31, 0.86),
            starOpacity: 0.24, moonOpacity: 0.26,
            sunbeamOpacity: 0.18, sunbeamTint: RGBA(1.0, 0.62, 0.35),
            interiorTint: RGBA(0.55, 0.33, 0.34, 0.20),
            furnitureMultiply: RGBA(0.93, 0.84, 0.82),
            lampGlowOpacity: 0.58
        ),
        // 20:00 Cozy Night
        Keyframe(
            hour: 20.0,
            skyTop: RGBA(0.09, 0.14, 0.27),
            skyMid: RGBA(0.15, 0.22, 0.39),
            skyBottom: RGBA(0.20, 0.28, 0.45),
            foliageLeft: RGBA(0.08, 0.14, 0.21, 0.92),
            foliageRight: RGBA(0.10, 0.17, 0.24, 0.92),
            starOpacity: 0.95, moonOpacity: 0.95,
            sunbeamOpacity: 0.0, sunbeamTint: RGBA(1.0, 0.95, 0.85),
            interiorTint: RGBA(0.11, 0.15, 0.28, 0.34),
            furnitureMultiply: RGBA(0.80, 0.83, 0.92),
            lampGlowOpacity: 0.95
        )
    ]

    static func hourFraction(for date: Date) -> Double {
        let comps = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        let h = Double(comps.hour ?? 12)
        let m = Double(comps.minute ?? 0)
        let s = Double(comps.second ?? 0)
        return h + m / 60.0 + s / 3600.0
    }

    static func evaluate(hourFraction rawHour: Double) -> RoomTimeAtmosphere {
        var h = rawHour.truncatingRemainder(dividingBy: 24.0)
        if h < 0 { h += 24.0 }

        var k0 = keyframes.last!
        var k1 = keyframes.first!
        var span = (24.0 - k0.hour) + k1.hour
        var local = h >= k0.hour ? (h - k0.hour) : (h + 24.0 - k0.hour)

        for i in 0..<(keyframes.count - 1) {
            if h >= keyframes[i].hour && h < keyframes[i + 1].hour {
                k0 = keyframes[i]
                k1 = keyframes[i + 1]
                span = k1.hour - k0.hour
                local = h - k0.hour
                break
            }
        }

        let u = span > 0 ? min(1.0, max(0.0, local / span)) : 0.0
        // Smoothstep easing for natural, organic brightness & color transition
        let t = u * u * (3.0 - 2.0 * u)

        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }

        return RoomTimeAtmosphere(
            hourFraction: h,
            skyTop: RGBA.lerp(k0.skyTop, k1.skyTop, t: t),
            skyMid: RGBA.lerp(k0.skyMid, k1.skyMid, t: t),
            skyBottom: RGBA.lerp(k0.skyBottom, k1.skyBottom, t: t),
            foliageLeft: RGBA.lerp(k0.foliageLeft, k1.foliageLeft, t: t),
            foliageRight: RGBA.lerp(k0.foliageRight, k1.foliageRight, t: t),
            starOpacity: mix(k0.starOpacity, k1.starOpacity),
            moonOpacity: mix(k0.moonOpacity, k1.moonOpacity),
            sunbeamOpacity: mix(k0.sunbeamOpacity, k1.sunbeamOpacity),
            sunbeamTint: RGBA.lerp(k0.sunbeamTint, k1.sunbeamTint, t: t),
            interiorTint: RGBA.lerp(k0.interiorTint, k1.interiorTint, t: t),
            furnitureMultiply: RGBA.lerp(k0.furnitureMultiply, k1.furnitureMultiply, t: t),
            lampGlowOpacity: mix(k0.lampGlowOpacity, k1.lampGlowOpacity)
        )
    }
}

// MARK: - Cached Alpha Channel Mask for Pixel-Accurate Hit-Testing

final class RoomAlphaMask {
    let width: Int
    let height: Int
    let aspectRatio: CGFloat
    let alphaBytes: [UInt8]
    let opaqueBoundsNorm: CGRect
    let sampleOpaqueNorm: CGPoint
    let contourSegments: [(CGPoint, CGPoint)]

    static let alphaThreshold: UInt8 = 16

    init?(image: NSImage) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.width > 0, cgImage.height > 0
        else {
            return nil
        }

        let srcW = cgImage.width
        let srcH = cgImage.height
        self.aspectRatio = CGFloat(srcW) / CGFloat(srcH)

        let maxDim = 256
        let scale = min(1.0, Double(maxDim) / Double(max(srcW, srcH)))
        let mw = max(1, Int((Double(srcW) * scale).rounded()))
        let mh = max(1, Int((Double(srcH) * scale).rounded()))

        var bytes = [UInt8](repeating: 0, count: mw * mh)
        let ok: Bool = bytes.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: mw,
                      height: mh,
                      bitsPerComponent: 8,
                      bytesPerRow: mw,
                      space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
                  )
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: mw, height: mh))
            return true
        }
        guard ok else { return nil }

        self.width = mw
        self.height = mh
        self.alphaBytes = bytes

        var minX = mw, maxX = -1, minY = mh, maxY = -1
        var sumX: Double = 0, sumY: Double = 0, count: Double = 0
        for y in 0..<mh {
            let row = y * mw
            for x in 0..<mw {
                if bytes[row + x] >= Self.alphaThreshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                    sumX += Double(x)
                    sumY += Double(y)
                    count += 1
                }
            }
        }

        if count > 0, maxX >= minX, maxY >= minY {
            self.opaqueBoundsNorm = CGRect(
                x: CGFloat(minX) / CGFloat(mw),
                y: CGFloat(minY) / CGFloat(mh),
                width: CGFloat(maxX - minX + 1) / CGFloat(mw),
                height: CGFloat(maxY - minY + 1) / CGFloat(mh)
            )
            let cx = sumX / count
            let cy = sumY / count
            let icx = min(mw - 1, max(0, Int(cx.rounded())))
            let icy = min(mh - 1, max(0, Int(cy.rounded())))
            if bytes[icy * mw + icx] >= Self.alphaThreshold {
                self.sampleOpaqueNorm = CGPoint(x: (Double(icx) + 0.5) / Double(mw), y: (Double(icy) + 0.5) / Double(mh))
            } else {
                var bestDist = Double.greatestFiniteMagnitude
                var bestPt = CGPoint(x: 0.5, y: 0.5)
                for y in minY...maxY {
                    let row = y * mw
                    for x in minX...maxX where bytes[row + x] >= Self.alphaThreshold {
                        let d = hypot(Double(x) - cx, Double(y) - cy)
                        if d < bestDist {
                            bestDist = d
                            bestPt = CGPoint(x: (Double(x) + 0.5) / Double(mw), y: (Double(y) + 0.5) / Double(mh))
                        }
                    }
                }
                self.sampleOpaqueNorm = bestPt
            }
        } else {
            self.opaqueBoundsNorm = CGRect(x: 0, y: 0, width: 1, height: 1)
            self.sampleOpaqueNorm = CGPoint(x: 0.5, y: 0.5)
        }

        let gw = min(mw, 64)
        let gh = min(mh, 64)
        var grid = [Bool](repeating: false, count: gw * gh)
        for gy in 0..<gh {
            let sy = min(mh - 1, Int((Double(gy) + 0.5) * Double(mh) / Double(gh)))
            for gx in 0..<gw {
                let sx = min(mw - 1, Int((Double(gx) + 0.5) * Double(mw) / Double(gw)))
                grid[gy * gw + gx] = bytes[sy * mw + sx] >= Self.alphaThreshold
            }
        }
        var segs: [(CGPoint, CGPoint)] = []
        let dx = 1.0 / CGFloat(gw)
        let dy = 1.0 / CGFloat(gh)
        for gy in 0..<gh {
            for gx in 0..<gw where grid[gy * gw + gx] {
                let x0 = CGFloat(gx) * dx
                let y0 = CGFloat(gy) * dy
                let x1 = x0 + dx
                let y1 = y0 + dy
                if gy == 0 || !grid[(gy - 1) * gw + gx] { segs.append((CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0))) }
                if gy == gh - 1 || !grid[(gy + 1) * gw + gx] { segs.append((CGPoint(x: x0, y: y1), CGPoint(x: x1, y: y1))) }
                if gx == 0 || !grid[gy * gw + (gx - 1)] { segs.append((CGPoint(x: x0, y: y0), CGPoint(x: x0, y: y1))) }
                if gx == gw - 1 || !grid[gy * gw + (gx + 1)] { segs.append((CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1))) }
            }
        }
        self.contourSegments = segs
    }

    func isOpaque(u: CGFloat, v: CGFloat) -> Bool {
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return false }
        let px = min(width - 1, max(0, Int(u * CGFloat(width))))
        let py = min(height - 1, max(0, Int(v * CGFloat(height))))
        return alphaBytes[py * width + px] >= Self.alphaThreshold
    }
}

final class RoomAlphaMaskCache {
    static let shared = RoomAlphaMaskCache()
    private var masks: [String: RoomAlphaMask] = [:]

    func mask(for assetPath: String, image: NSImage) -> RoomAlphaMask? {
        if let cached = masks[assetPath] { return cached }
        guard let built = RoomAlphaMask(image: image) else { return nil }
        masks[assetPath] = built
        return built
    }
}

// MARK: - Shared Exact Geometry Helper

enum RoomStageGeometry {
    static func renderedRect(
        centerX: Double,
        centerY: Double,
        widthRatio: Double,
        aspectRatio: CGFloat,
        stageSize: CGSize
    ) -> CGRect {
        let box = stageSize.width * widthRatio
        let safeAspect = max(0.05, aspectRatio)
        let drawW: CGFloat
        let drawH: CGFloat
        if safeAspect >= 1.0 {
            drawW = box
            drawH = box / safeAspect
        } else {
            drawH = box
            drawW = box * safeAspect
        }
        let cx = stageSize.width * centerX
        let cy = stageSize.height * centerY
        return CGRect(x: cx - drawW * 0.5, y: cy - drawH * 0.5, width: drawW, height: drawH)
    }
}

// MARK: - Default Room Layout & Local Persistence Store

enum RoomDefaultLayout {
    /// Original 16 item IDs present in V0.3 dev saves (used strictly for lossless V0.3 -> V0.4 migration).
    static let legacyV03ItemIDs: [String] = [
        "deco_curtain", "deco_wall_art", "furniture_rug", "furniture_bookshelf",
        "furniture_sofa", "furniture_bed", "furniture_desk", "furniture_chair",
        "prop_schoolbag", "deco_potted_plant", "deco_pillow", "deco_vase",
        "prop_alarm_clock", "furniture_lamp", "prop_laptop", "prop_notebook"
    ]

    /// All 18 placeable furniture & room decorations (food/snacks are strictly separated into `snackShowcase`).
    static let items: [RoomPlacement] = [
        // Wall decorations
        RoomPlacement(id: "deco_curtain", assetPath: "decorations/deco_curtain.png", displayName: "布艺窗帘", category: .wallDecoration, zone: .wall, x: 0.287, y: 0.285, widthRatio: 0.34, footOffset: 0.0),
        RoomPlacement(id: "deco_wall_art", assetPath: "decorations/deco_wall_art.png", displayName: "风景挂画", category: .wallDecoration, zone: .wall, x: 0.675, y: 0.265, widthRatio: 0.135, footOffset: 0.0),

        // Floor rug (front-view horizontal scene asset in room; angled thumbnail in warehouse)
        RoomPlacement(id: "furniture_rug", assetPath: "furniture/furniture_rug.png", sceneAssetPath: "scene_furniture/furniture_rug_scene.png", displayName: "编织地毯", category: .floorDecoration, zone: .floorRug, x: 0.505, y: 0.855, widthRatio: 0.34, footOffset: 0.0),

        // Floor standing furniture (front-view / weak-perspective scene assets in room; angled thumbnails in warehouse)
        RoomPlacement(id: "furniture_bookshelf", assetPath: "furniture/furniture_bookshelf.png", sceneAssetPath: "scene_furniture/furniture_bookshelf_scene.png", displayName: "实木书架", category: .furniture, zone: .floorFurniture, x: 0.145, y: 0.62, widthRatio: 0.185, footOffset: 0.09),
        RoomPlacement(id: "furniture_sofa", assetPath: "furniture/furniture_sofa.png", sceneAssetPath: "scene_furniture/furniture_sofa_scene.png", displayName: "奶油沙发", category: .furniture, zone: .floorFurniture, x: 0.485, y: 0.64, widthRatio: 0.24, footOffset: 0.09),
        RoomPlacement(id: "furniture_bed", assetPath: "furniture/furniture_bed.png", sceneAssetPath: "scene_furniture/furniture_bed_scene.png", displayName: "暖木单人床", category: .furniture, zone: .floorFurniture, x: 0.80, y: 0.68, widthRatio: 0.275, footOffset: 0.10),
        RoomPlacement(id: "furniture_desk", assetPath: "furniture/furniture_desk.png", sceneAssetPath: "scene_furniture/furniture_desk_scene.png", displayName: "橡木书桌", category: .furniture, zone: .floorFurniture, x: 0.235, y: 0.79, widthRatio: 0.245, footOffset: 0.10),
        RoomPlacement(id: "furniture_chair", assetPath: "furniture/furniture_chair.png", sceneAssetPath: "scene_furniture/furniture_chair_scene.png", displayName: "木质椅子", category: .furniture, zone: .floorFurniture, x: 0.34, y: 0.835, widthRatio: 0.105, footOffset: 0.09),
        RoomPlacement(id: "prop_schoolbag", assetPath: "decorations/prop_schoolbag.png", displayName: "棕色书包", category: .deskProp, zone: .floorFurniture, x: 0.085, y: 0.84, widthRatio: 0.09, footOffset: 0.06),
        RoomPlacement(id: "deco_potted_plant", assetPath: "decorations/deco_potted_plant.png", sceneAssetPath: "scene_furniture/deco_potted_plant_scene.png", displayName: "绿植盆栽", category: .floorDecoration, zone: .floorFurniture, x: 0.915, y: 0.79, widthRatio: 0.13, footOffset: 0.10),

        // Small decorations & study props
        RoomPlacement(id: "deco_pillow", assetPath: "decorations/deco_pillow.png", displayName: "格纹抱枕", category: .furniture, zone: .smallProp, x: 0.44, y: 0.63, widthRatio: 0.072, footOffset: 0.02),
        RoomPlacement(id: "deco_vase", assetPath: "decorations/deco_vase.png", displayName: "鲜花花瓶", category: .deskProp, zone: .smallProp, x: 0.125, y: 0.49, widthRatio: 0.076, footOffset: 0.02),
        RoomPlacement(id: "prop_alarm_clock", assetPath: "decorations/prop_alarm_clock.png", displayName: "小闹钟", category: .deskProp, zone: .smallProp, x: 0.195, y: 0.51, widthRatio: 0.055, footOffset: 0.02),
        RoomPlacement(id: "furniture_lamp", assetPath: "furniture/furniture_lamp.png", sceneAssetPath: "scene_furniture/furniture_lamp_scene.png", displayName: "暖光台灯", category: .deskProp, zone: .smallProp, x: 0.155, y: 0.665, widthRatio: 0.085, footOffset: 0.02),
        RoomPlacement(id: "prop_laptop", assetPath: "decorations/prop_laptop.png", displayName: "笔记本电脑", category: .deskProp, zone: .smallProp, x: 0.245, y: 0.71, widthRatio: 0.092, footOffset: 0.02),
        RoomPlacement(id: "prop_notebook", assetPath: "decorations/prop_notebook.png", displayName: "笔记本", category: .deskProp, zone: .smallProp, x: 0.315, y: 0.728, widthRatio: 0.066, footOffset: 0.02),
        RoomPlacement(id: "prop_book", assetPath: "decorations/prop_book.png", displayName: "书本", category: .deskProp, zone: .smallProp, x: 0.205, y: 0.735, widthRatio: 0.068, footOffset: 0.02),
        RoomPlacement(id: "prop_pencil", assetPath: "decorations/prop_pencil.png", displayName: "铅笔", category: .deskProp, zone: .smallProp, x: 0.345, y: 0.738, widthRatio: 0.048, footOffset: 0.02),
    ]

    /// Food items ONLY (never placed in room)
    static let snackShowcase: [(id: String, path: String, label: String)] = [
        ("food_milk", "food/food_milk.png", "热牛奶"),
        ("food_strawberry_cake", "food/food_strawberry_cake.png", "草莓蛋糕"),
        ("food_pudding", "food/food_pudding.png", "布丁"),
        ("food_cookie", "food/food_cookie.png", "曲奇"),
        ("food_onigiri", "food/food_onigiri.png", "饭团"),
        ("food_sandwich", "food/food_sandwich.png", "三明治"),
        ("food_bread", "food/food_bread.png", "面包"),
        ("food_apple", "food/food_apple.png", "红苹果"),
    ]
}

final class RoomLayoutStore: ObservableObject {
    static let shared = RoomLayoutStore()

    struct SavedPosition: Codable, Equatable {
        let x: Double
        let y: Double
    }

    struct SavedLayout: Codable, Equatable {
        let positions: [String: SavedPosition]
        let furnitureLayerOrder: [String]
        let storedItemIDs: [String]?
        let flippedItemIDs: [String]?
        let itemPerspectives: [String: RoomItemPerspective]?
        let petPosition: SavedPosition?
    }

    static let defaultPetPosition = SavedPosition(x: 0.505, y: 0.745)

    @Published private(set) var items: [RoomPlacement]
    /// Persistent bottom-to-top rendering & hit-testing order of movable furniture/decorations.
    @Published private(set) var furnitureLayerOrder: [String]
    /// Persistent ordered list of furniture/decoration IDs currently stowed in the Furniture Warehouse.
    @Published private(set) var storedItemIDs: [String]
    /// Persistent set of horizontally mirrored furniture/decoration IDs.
    @Published private(set) var flippedItemIDs: Set<String>
    /// Persistent appearance variant (angled vs front/weak-perspective) per item ID.
    @Published private(set) var itemPerspectives: [String: RoomItemPerspective]
    /// Persistent Liu Kanshan position inside the cottage (independent of furniture warehouse/rotation).
    @Published private(set) var petPosition: SavedPosition
    /// Owned furniture IDs synchronized from EconomyStore (only owned items may appear in room or warehouse).
    @Published private(set) var ownedItemIDs: Set<String>

    private var store: UserDefaults { AccountSaveStorage.defaults }

    static var activeStorageKey: String {
        #if DEBUG
        if CommandLine.arguments.contains("--v04-fresh-verify") {
            return "kanshan.room.placements.v1.fresh.test"
        }
        if CommandLine.arguments.contains("--v04-migration-verify") {
            return "kanshan.room.placements.v1.migration.test"
        }
        if CommandLine.arguments.contains("--v04-economy-verify") || CommandLine.arguments.contains("--v04-ux-verify") || CommandLine.arguments.contains("--v04-chrome-picker-verify") {
            return "kanshan.room.placements.v1.v04test"
        }
        if CommandLine.arguments.contains("--v03-room-verify") || CommandLine.arguments.contains("--v03-room-persist-check") {
            return "kanshan.room.placements.v1.test"
        }
        #endif
        return "kanshan.room.placements.v1"
    }

    private var storageKey: String { Self.activeStorageKey }

    static var defaultLayerOrder: [String] {
        RoomDefaultLayout.items
            .enumerated()
            .sorted { a, b in
                if a.element.defaultLayerRank != b.element.defaultLayerRank {
                    return a.element.defaultLayerRank < b.element.defaultLayerRank
                }
                return a.offset < b.offset
            }
            .map { $0.element.id }
    }

    init() {
        self.items = RoomDefaultLayout.items
        self.furnitureLayerOrder = Self.defaultLayerOrder
        self.storedItemIDs = []
        self.flippedItemIDs = []
        self.itemPerspectives = [:]
        self.petPosition = Self.defaultPetPosition
        self.ownedItemIDs = Set(EconomyStore.shared.state.ownedFurnitureIDs)
        reload()
    }

    /// Owned items currently placed in the room (not stowed in warehouse)
    var placedItems: [RoomPlacement] {
        let stowed = Set(storedItemIDs)
        return items.filter { ownedItemIDs.contains($0.id) && !stowed.contains($0.id) }
    }

    /// Owned items currently stowed in the Furniture Warehouse (preserving stow/purchase order, newest first)
    var warehouseItems: [RoomPlacement] {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return storedItemIDs.compactMap { id in
            guard ownedItemIDs.contains(id) else { return nil }
            return byID[id]
        }
    }

    func syncOwnership(_ owned: Set<String>, shouldPersist: Bool = false) {
        ownedItemIDs = owned
        storedItemIDs = storedItemIDs.filter { owned.contains($0) }
        if shouldPersist { save() }
        EconomyStore.shared.syncComfort(with: placedItems.map(\.id))
    }

    /// Registers a newly purchased furniture item into the Furniture Warehouse (not placed yet -> comfort unchanged).
    func registerPurchasedFurniture(_ id: String, ownedIDs: Set<String>) {
        ownedItemIDs = ownedIDs
        if items.contains(where: { $0.id == id }) && !storedItemIDs.contains(id) {
            storedItemIDs.insert(id, at: 0)
        }
        save()
        EconomyStore.shared.syncComfort(with: placedItems.map(\.id))
    }

    func isStored(_ id: String) -> Bool {
        storedItemIDs.contains(id)
    }

    func isFlipped(_ id: String) -> Bool {
        flippedItemIDs.contains(id)
    }

    func perspective(for id: String) -> RoomItemPerspective {
        itemPerspectives[id] ?? .angled
    }

    /// Short Chinese label describing the item's current 4-state (or 2-state) orientation.
    func orientationLabel(for id: String) -> String {
        guard let item = items.first(where: { $0.id == id }) else { return "旋转" }
        let flipped = isFlipped(id)
        if item.supportsDualPerspective {
            let p = perspective(for: id)
            switch (p, flipped) {
            case (.angled, false): return "原角度"
            case (.angled, true): return "原镜像"
            case (.front, false): return "平视"
            case (.front, true): return "平镜像"
            }
        } else {
            return flipped ? "已镜像" : "原朝向"
        }
    }

    /// Reloads saved positions, layer order, warehouse items, perspective variants, flipped states, and Liu Kanshan position verbatim.
    func reload() {
        var base = RoomDefaultLayout.items
        var order = Self.defaultLayerOrder
        var stowed: [String] = []
        var flipped = Set<String>()
        var perspectives: [String: RoomItemPerspective] = [:]
        var petPos = Self.defaultPetPosition
        let validIDs = Set(base.map { $0.id })

        if let data = store.data(forKey: storageKey) {
            if let saved = try? JSONDecoder().decode(SavedLayout.self, from: data) {
                for idx in base.indices {
                    if let pos = saved.positions[base[idx].id], pos.x.isFinite, pos.y.isFinite {
                        base[idx].x = clampToVisibleStage(pos.x, minVal: 0.02, maxVal: 0.98)
                        base[idx].y = clampToVisibleStage(pos.y, minVal: 0.03, maxVal: 0.97)
                    }
                }
                var normalized: [String] = []
                var seen = Set<String>()
                for id in saved.furnitureLayerOrder where validIDs.contains(id) && !seen.contains(id) {
                    normalized.append(id)
                    seen.insert(id)
                }
                for id in Self.defaultLayerOrder where !seen.contains(id) {
                    normalized.append(id)
                }
                order = normalized

                if let savedStored = saved.storedItemIDs {
                    var seenStowed = Set<String>()
                    for id in savedStored where validIDs.contains(id) && !seenStowed.contains(id) {
                        stowed.append(id)
                        seenStowed.insert(id)
                    }
                }
                if let savedFlipped = saved.flippedItemIDs {
                    flipped = Set(savedFlipped.filter { validIDs.contains($0) })
                }
                if let savedPersp = saved.itemPerspectives {
                    for (k, v) in savedPersp where validIDs.contains(k) {
                        perspectives[k] = v
                    }
                }
                if let savedPet = saved.petPosition, savedPet.x.isFinite, savedPet.y.isFinite {
                    petPos = SavedPosition(
                        x: clampToVisibleStage(savedPet.x, minVal: 0.07, maxVal: 0.93),
                        y: clampToVisibleStage(savedPet.y, minVal: 0.14, maxVal: 0.88)
                    )
                }
            } else if let legacy = try? JSONDecoder().decode([String: SavedPosition].self, from: data) {
                for idx in base.indices {
                    if let pos = legacy[base[idx].id], pos.x.isFinite, pos.y.isFinite {
                        base[idx].x = clampToVisibleStage(pos.x, minVal: 0.02, maxVal: 0.98)
                        base[idx].y = clampToVisibleStage(pos.y, minVal: 0.03, maxVal: 0.97)
                    }
                }
            }
        }
        items = base
        furnitureLayerOrder = order
        storedItemIDs = stowed.filter { ownedItemIDs.contains($0) }
        flippedItemIDs = flipped
        itemPerspectives = perspectives
        petPosition = petPos
        EconomyStore.shared.syncComfort(with: placedItems.map(\.id))
    }

    func clampedPetToStage(proposedX: Double, proposedY: Double) -> (Double, Double) {
        (
            clampToVisibleStage(proposedX, minVal: 0.07, maxVal: 0.93),
            clampToVisibleStage(proposedY, minVal: 0.14, maxVal: 0.88)
        )
    }

    /// Commits Liu Kanshan's dragged position and auto-saves immediately.
    func commitPetPosition(x rawX: Double, y rawY: Double) {
        let clamped = clampedPetToStage(proposedX: rawX, proposedY: rawY)
        petPosition = SavedPosition(x: clamped.0, y: clamped.1)
        save()
    }

    func snackCount(for id: String) -> Int {
        EconomyStore.shared.foodCount(for: id)
    }

    func layerIndex(of id: String) -> Int {
        furnitureLayerOrder.firstIndex(of: id) ?? 0
    }

    func bringToFront(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        if furnitureLayerOrder.last == id { return }
        var next = furnitureLayerOrder.filter { $0 != id }
        next.append(id)
        furnitureLayerOrder = next
    }

    /// Stows an owned item from the room into the Furniture Warehouse, auto-saves, and recomputes comfort immediately.
    func stowItem(_ id: String) {
        guard ownedItemIDs.contains(id), items.contains(where: { $0.id == id }) else { return }
        if !storedItemIDs.contains(id) {
            storedItemIDs.insert(id, at: 0)
            save()
            EconomyStore.shared.syncComfort(with: placedItems.map(\.id))
        }
    }

    /// Places a stowed owned item from the Furniture Warehouse into the room on top, auto-saves, and recomputes comfort immediately.
    func placeFromWarehouse(_ id: String) {
        guard ownedItemIDs.contains(id), let idx = items.firstIndex(where: { $0.id == id }) else { return }
        storedItemIDs.removeAll { $0 == id }
        let clamped = clampedToStage(proposedX: items[idx].x, proposedY: items[idx].y)
        items[idx].x = clamped.0
        items[idx].y = clamped.1
        bringToFront(id)
        save()
        EconomyStore.shared.syncComfort(with: placedItems.map(\.id))
    }

    /// Cycles orientation:
    /// - For dual-perspective items: 原角度 -> 原角度·镜像 -> 平视 -> 平视·镜像 -> 原角度
    /// - For single-variant items: 原朝向 <-> 镜像
    /// Immediately auto-saves to UserDefaults.
    func cycleRotate(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let curFlip = flippedItemIDs.contains(id)
        if item.supportsDualPerspective {
            let curPersp = itemPerspectives[id] ?? .angled
            switch (curPersp, curFlip) {
            case (.angled, false):
                itemPerspectives[id] = .angled
                flippedItemIDs.insert(id)
            case (.angled, true):
                itemPerspectives[id] = .front
                flippedItemIDs.remove(id)
            case (.front, false):
                itemPerspectives[id] = .front
                flippedItemIDs.insert(id)
            case (.front, true):
                itemPerspectives[id] = .angled
                flippedItemIDs.remove(id)
            }
        } else {
            if curFlip {
                flippedItemIDs.remove(id)
            } else {
                flippedItemIDs.insert(id)
            }
        }
        save()
    }

    func clampedToStage(proposedX: Double, proposedY: Double) -> (Double, Double) {
        (
            clampToVisibleStage(proposedX, minVal: 0.03, maxVal: 0.97),
            clampToVisibleStage(proposedY, minVal: 0.04, maxVal: 0.96)
        )
    }

    func commitPosition(for id: String, x rawX: Double, y rawY: Double) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let clamped = clampedToStage(proposedX: rawX, proposedY: rawY)
        items[idx].x = clamped.0
        items[idx].y = clamped.1
        save()
    }

    func position(of id: String) -> (Double, Double)? {
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        return (item.x, item.y)
    }

    func save() {
        var dict: [String: SavedPosition] = [:]
        for item in items {
            dict[item.id] = SavedPosition(x: item.x, y: item.y)
        }
        let payload = SavedLayout(
            positions: dict,
            furnitureLayerOrder: furnitureLayerOrder,
            storedItemIDs: storedItemIDs,
            flippedItemIDs: Array(flippedItemIDs).sorted(),
            itemPerspectives: itemPerspectives,
            petPosition: petPosition
        )
        if let data = try? JSONEncoder().encode(payload) {
            store.set(data, forKey: storageKey)
            store.synchronize()
        }
    }

    func resetToDefault() {
        items = RoomDefaultLayout.items
        furnitureLayerOrder = Self.defaultLayerOrder
        storedItemIDs = []
        flippedItemIDs = []
        itemPerspectives = [:]
        petPosition = Self.defaultPetPosition
        ownedItemIDs = Set(EconomyStore.shared.state.ownedFurnitureIDs)
        store.removeObject(forKey: storageKey)
        store.synchronize()
        EconomyStore.shared.syncComfort(with: placedItems.map(\.id))
    }

    private func clampToVisibleStage(_ v: Double, minVal: Double, maxVal: Double) -> Double {
        min(max(v, minVal), maxVal)
    }
}

// MARK: - Render Entry Snapshot & Native AppKit Pixel-Accurate Mouse Overlay

struct RoomRenderEntry: Identifiable {
    let item: RoomPlacement
    let originalIndex: Int
    let image: NSImage
    let mask: RoomAlphaMask?
    let centerX: Double
    let centerY: Double
    let rect: CGRect
    let zIndex: Double
    let isDragging: Bool
    let isFlipped: Bool

    var id: String { item.id }
}

final class RoomStageInteractionState: ObservableObject {
    @Published var hoveredID: String? = nil
    @Published var selectedID: String? = nil
    @Published var draggingID: String? = nil
    @Published var dragPoint: (x: Double, y: Double)? = nil

    // Liu Kanshan character drag state (strictly isolated from furniture drag & snack drag)
    @Published var isDraggingPet: Bool = false
    @Published var petDragPoint: (x: Double, y: Double)? = nil

    // Snack drag-to-feed state (strictly isolated from furniture drag & pet drag)
    @Published var draggingSnackID: String? = nil
    @Published var draggingSnackPath: String? = nil
    @Published var draggingSnackLabel: String? = nil
    @Published var draggingSnackToken: UUID? = nil
    @Published var draggingSnackLocationInRoot: CGPoint = .zero
    @Published var isSnackOverPet: Bool = false
    @Published var snackApproachProximity: Double = 0.0
    @Published var snackFacingLeft: Bool = false

    // Short feeding speech bubble above Liu Kanshan
    @Published var feedBubbleText: String? = nil

    #if DEBUG
    @Published var debugCursorPoint: CGPoint? = nil
    @Published var debugHitSummary: String = "未指向物品"
    #endif
}

final class RoomStageNSView: NSView {
    #if DEBUG
    static weak var activeDebugView: RoomStageNSView?
    #endif

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var stageSize: CGSize = .zero
    var renderEntries: [RoomRenderEntry] = []
    var petRect: CGRect = .zero
    var petCenterNorm: (x: Double, y: Double) = (0.505, 0.745)
    var petMask: RoomAlphaMask? = nil
    var petZIndex: Double = 70.0

    weak var interaction: RoomStageInteractionState?
    weak var layoutStore: RoomLayoutStore?
    var onTapPet: (() -> Void)?
    var onPetDragBegan: (() -> Void)?
    var onPetDragEnded: (() -> Void)?

    private enum ActiveDragTarget {
        case none
        case furniture(String)
        case pet
    }

    private var activeTarget: ActiveDragTarget = .none
    private var mouseDownPointPx: CGPoint = .zero
    private var hasStartedDrag: Bool = false
    private var dragOffsetPx: CGPoint = .zero
    private var trackingAreaRef: NSTrackingArea?
    private let dragStartThresholdPx: CGFloat = 2.0

    private var isDraggingAnything: Bool {
        if case .none = activeTarget { return false }
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        #if DEBUG
        if window != nil {
            RoomStageNSView.activeDebugView = self
        }
        #endif
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    enum HitResult {
        case item(RoomRenderEntry)
        case pet
        case none
    }

    /// Top-to-bottom Alpha-Mask hit-test. Liu Kanshan sits at foreground `petZIndex` (70.0), so clicking his visible body
    /// always prioritizes him over furniture behind him, while his transparent pixels pass through to furniture underneath.
    func hitTestStage(at point: CGPoint) -> HitResult {
        let descending = renderEntries.reversed()
        var testedPet = false

        for entry in descending {
            if !testedPet && entry.zIndex < petZIndex {
                testedPet = true
                if hitTestsPet(at: point) {
                    return .pet
                }
            }
            if hitTestsEntry(entry, at: point) {
                return .item(entry)
            }
        }
        if !testedPet && hitTestsPet(at: point) {
            return .pet
        }
        return .none
    }

    private func hitTestsEntry(_ entry: RoomRenderEntry, at point: CGPoint) -> Bool {
        guard entry.rect.width > 0, entry.rect.height > 0, entry.rect.contains(point) else {
            return false
        }
        let rawU = (point.x - entry.rect.minX) / entry.rect.width
        let u = entry.isFlipped ? (1.0 - rawU) : rawU
        let v = (point.y - entry.rect.minY) / entry.rect.height
        if let mask = entry.mask {
            return mask.isOpaque(u: u, v: v)
        }
        return true
    }

    private func hitTestsPet(at point: CGPoint) -> Bool {
        guard petRect.width > 0, petRect.height > 0, petRect.contains(point) else {
            return false
        }
        if let mask = petMask {
            let u = (point.x - petRect.minX) / petRect.width
            let v = (point.y - petRect.minY) / petRect.height
            return mask.isOpaque(u: u, v: v)
        }
        return true
    }

    private func localPoint(from event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func updateHover(at point: CGPoint) {
        guard !isDraggingAnything, interaction?.draggingSnackID == nil else { return }
        let hit = hitTestStage(at: point)
        switch hit {
        case .item(let entry):
            if interaction?.hoveredID != entry.id {
                interaction?.hoveredID = entry.id
            }
            NSCursor.openHand.set()
            #if DEBUG
            interaction?.debugCursorPoint = point
            interaction?.debugHitSummary = "命中: \(entry.item.displayName) (\(entry.id)) · z=\(String(format: "%.0f", entry.zIndex))"
            #endif
        case .pet:
            if interaction?.hoveredID != nil {
                interaction?.hoveredID = nil
            }
            NSCursor.openHand.set()
            #if DEBUG
            interaction?.debugCursorPoint = point
            interaction?.debugHitSummary = "命中: 刘看山 (pet · 可拖动/点击)"
            #endif
        case .none:
            if interaction?.hoveredID != nil {
                interaction?.hoveredID = nil
            }
            NSCursor.arrow.set()
            #if DEBUG
            interaction?.debugCursorPoint = point
            interaction?.debugHitSummary = "命中: 无（透明区域/背景）"
            #endif
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: localPoint(from: event))
    }

    override func mouseExited(with event: NSEvent) {
        guard !isDraggingAnything else { return }
        interaction?.hoveredID = nil
        #if DEBUG
        interaction?.debugCursorPoint = nil
        interaction?.debugHitSummary = "未指向物品"
        #endif
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        // Isolate: never hijack stage events while a snack is being dragged
        guard interaction?.draggingSnackID == nil else { return }
        let p = localPoint(from: event)
        let hit = hitTestStage(at: p)
        switch hit {
        case .pet:
            // Lock onto Liu Kanshan (cannot be stowed/rotated; clears furniture selection)
            activeTarget = .pet
            mouseDownPointPx = p
            hasStartedDrag = false
            dragOffsetPx = CGPoint(x: petRect.midX - p.x, y: petRect.midY - p.y)
            interaction?.hoveredID = nil
            interaction?.selectedID = nil
            interaction?.petDragPoint = petCenterNorm
            NSCursor.closedHand.set()
            #if DEBUG
            interaction?.debugCursorPoint = p
            interaction?.debugHitSummary = "按下锁定: 刘看山 (pet)"
            #endif
        case .item(let entry):
            activeTarget = .furniture(entry.id)
            mouseDownPointPx = p
            hasStartedDrag = false
            dragOffsetPx = CGPoint(x: entry.rect.midX - p.x, y: entry.rect.midY - p.y)
            interaction?.hoveredID = entry.id
            interaction?.selectedID = entry.id
            interaction?.dragPoint = (entry.centerX, entry.centerY)
            NSCursor.closedHand.set()
            #if DEBUG
            interaction?.debugCursorPoint = p
            interaction?.debugHitSummary = "选中: \(entry.item.displayName) (\(entry.id))"
            #endif
        case .none:
            activeTarget = .none
            hasStartedDrag = false
            interaction?.hoveredID = nil
            interaction?.selectedID = nil
            #if DEBUG
            interaction?.debugCursorPoint = p
            interaction?.debugHitSummary = "点击空区域（取消选中）"
            #endif
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let store = layoutStore, stageSize.width > 1, stageSize.height > 1 else { return }
        let p = localPoint(from: event)

        switch activeTarget {
        case .none:
            return
        case .pet:
            if !hasStartedDrag {
                let moved = hypot(p.x - mouseDownPointPx.x, p.y - mouseDownPointPx.y)
                guard moved >= dragStartThresholdPx else { return }
                hasStartedDrag = true
                interaction?.isDraggingPet = true
                onPetDragBegan?()
                #if DEBUG
                interaction?.debugHitSummary = "拖动中: 刘看山 (被拎起)"
                #endif
            }
            let targetX = Double((p.x + dragOffsetPx.x) / stageSize.width)
            let targetY = Double((p.y + dragOffsetPx.y) / stageSize.height)
            let clamped = store.clampedPetToStage(proposedX: targetX, proposedY: targetY)
            interaction?.petDragPoint = clamped
            NSCursor.closedHand.set()
            #if DEBUG
            interaction?.debugCursorPoint = p
            #endif
        case .furniture(let id):
            if !hasStartedDrag {
                let moved = hypot(p.x - mouseDownPointPx.x, p.y - mouseDownPointPx.y)
                guard moved >= dragStartThresholdPx else { return }
                hasStartedDrag = true
                store.bringToFront(id)
                interaction?.draggingID = id
                #if DEBUG
                interaction?.debugHitSummary = "拖动置顶: \(id)"
                #endif
            }
            let targetX = Double((p.x + dragOffsetPx.x) / stageSize.width)
            let targetY = Double((p.y + dragOffsetPx.y) / stageSize.height)
            let clamped = store.clampedToStage(proposedX: targetX, proposedY: targetY)
            interaction?.dragPoint = clamped
            NSCursor.closedHand.set()
            #if DEBUG
            interaction?.debugCursorPoint = p
            #endif
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = localPoint(from: event)
        switch activeTarget {
        case .none:
            break
        case .pet:
            if hasStartedDrag, let store = layoutStore {
                if let finalPt = interaction?.petDragPoint {
                    store.commitPetPosition(x: finalPt.x, y: finalPt.y)
                } else if stageSize.width > 1, stageSize.height > 1 {
                    let targetX = Double((p.x + dragOffsetPx.x) / stageSize.width)
                    let targetY = Double((p.y + dragOffsetPx.y) / stageSize.height)
                    store.commitPetPosition(x: targetX, y: targetY)
                }
                interaction?.isDraggingPet = false
                interaction?.petDragPoint = nil
                onPetDragEnded?()
            } else {
                interaction?.isDraggingPet = false
                interaction?.petDragPoint = nil
                onTapPet?()
            }
        case .furniture(let id):
            if hasStartedDrag, let store = layoutStore {
                if let finalPt = interaction?.dragPoint {
                    store.commitPosition(for: id, x: finalPt.x, y: finalPt.y)
                } else if stageSize.width > 1, stageSize.height > 1 {
                    let targetX = Double((p.x + dragOffsetPx.x) / stageSize.width)
                    let targetY = Double((p.y + dragOffsetPx.y) / stageSize.height)
                    store.commitPosition(for: id, x: targetX, y: targetY)
                }
            }
            interaction?.draggingID = nil
            interaction?.dragPoint = nil
        }

        activeTarget = .none
        hasStartedDrag = false
        dragOffsetPx = .zero
        updateHover(at: p)
    }
}

private struct RoomStageMouseOverlay: NSViewRepresentable {
    let stageSize: CGSize
    let renderEntries: [RoomRenderEntry]
    let petRect: CGRect
    let petCenterNorm: (x: Double, y: Double)
    let petMask: RoomAlphaMask?
    let petZIndex: Double
    let interaction: RoomStageInteractionState
    let layoutStore: RoomLayoutStore
    let onTapPet: () -> Void
    let onPetDragBegan: () -> Void
    let onPetDragEnded: () -> Void

    func makeNSView(context: Context) -> RoomStageNSView {
        let view = RoomStageNSView(frame: .zero)
        sync(view)
        return view
    }

    func updateNSView(_ nsView: RoomStageNSView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: RoomStageNSView) {
        view.stageSize = stageSize
        view.renderEntries = renderEntries
        view.petRect = petRect
        view.petCenterNorm = petCenterNorm
        view.petMask = petMask
        view.petZIndex = petZIndex
        view.interaction = interaction
        view.layoutStore = layoutStore
        view.onTapPet = onTapPet
        view.onPetDragBegan = onPetDragBegan
        view.onPetDragEnded = onPetDragEnded
    }
}

#if DEBUG
private struct RoomHitboxDebugOverlay: View {
    let entries: [RoomRenderEntry]
    let hoveredID: String?
    let draggingID: String?
    let hitSummary: String
    let cursorPoint: CGPoint?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                for entry in entries {
                    let isActive = entry.id == draggingID || entry.id == hoveredID
                    let rect = entry.rect

                    var boxPath = Path()
                    boxPath.addRect(rect)
                    ctx.stroke(
                        boxPath,
                        with: .color(isActive ? Color.yellow.opacity(0.95) : Color.cyan.opacity(0.45)),
                        style: StrokeStyle(lineWidth: isActive ? 1.4 : 0.8, dash: [4, 3])
                    )

                    if let mask = entry.mask {
                        var contour = Path()
                        for (a, b) in mask.contourSegments {
                            let ax = entry.isFlipped ? (1.0 - a.x) : a.x
                            let bx = entry.isFlipped ? (1.0 - b.x) : b.x
                            let pa = CGPoint(x: rect.minX + ax * rect.width, y: rect.minY + a.y * rect.height)
                            let pb = CGPoint(x: rect.minX + bx * rect.width, y: rect.minY + b.y * rect.height)
                            contour.move(to: pa)
                            contour.addLine(to: pb)
                        }
                        ctx.stroke(
                            contour,
                            with: .color(isActive ? Color.red : Color.green.opacity(0.85)),
                            lineWidth: isActive ? 2.0 : 1.1
                        )
                    }
                }

                if let pt = cursorPoint {
                    var cross = Path()
                    cross.move(to: CGPoint(x: pt.x - 6, y: pt.y))
                    cross.addLine(to: CGPoint(x: pt.x + 6, y: pt.y))
                    cross.move(to: CGPoint(x: pt.x, y: pt.y - 6))
                    cross.addLine(to: CGPoint(x: pt.x, y: pt.y + 6))
                    ctx.stroke(cross, with: .color(.red), lineWidth: 1.5)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("HITBOX DEBUG · \(hitSummary)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                Text("绿/红线 = 实际 Alpha 判定轮廓 · 虚线框 = 原始 PNG 范围")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.72)))
            .padding(10)
        }
        .allowsHitTesting(false)
    }
}
#endif

// MARK: - Floating Selection Action Bar ("旋转" / "收起")

private struct RoomItemActionBar: View {
    @EnvironmentObject var theme: ThemeManager
    let displayName: String
    let isModified: Bool
    let onRotate: () -> Void
    let onStow: () -> Void

    var body: some View {
        let p = theme.palette
        HStack(spacing: 6) {
            Text(displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(p.textSecondary)
                .lineLimit(1)
                .padding(.leading, 4)

            Rectangle()
                .fill(p.borderSubtle)
                .frame(width: 1, height: 14)

            Button(action: onRotate) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("旋转")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(isModified ? p.textOnAccent : p.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: max(6, p.radiusTag - 1), style: .continuous)
                        .fill(isModified ? p.accentPrimary : p.bgCardSubtle)
                )
            }
            .buttonStyle(.plain)

            Button(action: onStow) {
                HStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("收起")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(p.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: max(6, p.radiusTag - 1), style: .continuous)
                        .fill(p.bgCardSubtle)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: max(10, p.radiusTag + 2), style: .continuous)
                .fill(p.bgCard)
                .shadow(color: Color.black.opacity(0.14), radius: 6, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: max(10, p.radiusTag + 2), style: .continuous)
                .stroke(p.borderSubtle, lineWidth: 1.2)
        )
    }
}

// MARK: - Real-Time Wall Clock (Fixed Default Room Fixture)

private struct RoomWallClockView: View {
    let date: Date
    let diameter: CGFloat
    let darkness: Double

    var body: some View {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let sec = Double(comps.second ?? 0)
        let minVal = Double(comps.minute ?? 0) + sec / 60.0
        let hourVal = Double((comps.hour ?? 0) % 12) + minVal / 60.0

        let hourAngle = Angle.degrees(hourVal * 30.0)
        let minuteAngle = Angle.degrees(minVal * 6.0)
        let secondAngle = Angle.degrees(sec * 6.0)

        let woodOuter = Color(nsColor: NSColor(srgbRed: 0.365, green: 0.275, blue: 0.220, alpha: 1))
        let woodRim = Color(nsColor: NSColor(srgbRed: 0.785, green: 0.615, blue: 0.440, alpha: 1))
        let faceColor = RGBA.lerp(RGBA(1.0, 0.985, 0.95), RGBA(0.94, 0.90, 0.80), t: darkness).color
        let handColor = Color(nsColor: NSColor(srgbRed: 0.33, green: 0.24, blue: 0.18, alpha: 1))
        let secondColor = Color(nsColor: NSColor(srgbRed: 0.76, green: 0.42, blue: 0.34, alpha: 1))

        ZStack {
            Circle()
                .fill(Color.black.opacity(0.12 + 0.12 * darkness))
                .frame(width: diameter, height: diameter)
                .offset(x: 1, y: 2.5)

            Circle()
                .fill(woodRim)
                .frame(width: diameter, height: diameter)
                .overlay(Circle().stroke(woodOuter, lineWidth: max(1.4, diameter * 0.032)))

            Circle()
                .fill(faceColor)
                .frame(width: diameter * 0.82, height: diameter * 0.82)
                .overlay(Circle().stroke(woodOuter.opacity(0.45), lineWidth: 0.8))

            ForEach(0..<12, id: \.self) { tick in
                let isMajor = tick % 3 == 0
                Capsule()
                    .fill(handColor.opacity(isMajor ? 0.88 : 0.48))
                    .frame(width: isMajor ? max(1.6, diameter * 0.034) : max(1.0, diameter * 0.02),
                           height: isMajor ? diameter * 0.095 : diameter * 0.055)
                    .offset(y: -diameter * 0.33)
                    .rotationEffect(.degrees(Double(tick) * 30.0))
            }

            Capsule()
                .fill(handColor)
                .frame(width: max(2.2, diameter * 0.048), height: diameter * 0.22)
                .offset(y: -diameter * 0.095)
                .rotationEffect(hourAngle)

            Capsule()
                .fill(handColor)
                .frame(width: max(1.7, diameter * 0.034), height: diameter * 0.30)
                .offset(y: -diameter * 0.13)
                .rotationEffect(minuteAngle)

            Capsule()
                .fill(secondColor)
                .frame(width: max(1.0, diameter * 0.018), height: diameter * 0.32)
                .offset(y: -diameter * 0.135)
                .rotationEffect(secondAngle)

            Circle()
                .fill(woodRim)
                .frame(width: max(4.5, diameter * 0.10), height: max(4.5, diameter * 0.10))
                .overlay(Circle().stroke(handColor, lineWidth: 1.0))
        }
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
    }
}

// MARK: - Continuous Time-of-Day Window Sky Overlay (Masked Inside scene_room_day.jpg Glass Panes)

private struct DynamicWindowSkyOverlay: View {
    @EnvironmentObject var theme: ThemeManager
    let timeAtmo: RoomTimeAtmosphere
    let stageWidth: CGFloat
    let stageHeight: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            windowPane(x: 0.175, y: 0.105, w: 0.101, h: 0.332, showMoon: true)
            windowPane(x: 0.292, y: 0.105, w: 0.107, h: 0.332, showMoon: false)
        }
        .frame(width: stageWidth, height: stageHeight, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func windowPane(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, showMoon: Bool) -> some View {
        let pw = stageWidth * w
        let ph = stageHeight * h
        return ZStack {
            // Smoothly interpolated 3-stop sky gradient (dawn -> day -> afternoon -> dusk -> night -> dawn)
            LinearGradient(
                colors: [timeAtmo.skyTop.color, timeAtmo.skyMid.color, timeAtmo.skyBottom.color],
                startPoint: .top,
                endPoint: .bottom
            )

            // Subtle clouds during bright daytime/morning/dusk
            if timeAtmo.starOpacity < 0.7 {
                let cloudAlpha = max(0.0, (1.0 - timeAtmo.starOpacity * 1.4) * 0.42)
                Canvas { ctx, size in
                    let c = Color.white.opacity(cloudAlpha)
                    ctx.fill(Path(ellipseIn: CGRect(x: size.width * 0.12, y: size.height * 0.24, width: size.width * 0.56, height: size.height * 0.12)), with: .color(c))
                    ctx.fill(Path(ellipseIn: CGRect(x: size.width * 0.38, y: size.height * 0.42, width: size.width * 0.54, height: size.height * 0.10)), with: .color(c.opacity(0.85)))
                }
            }

            // Distant stars fading in smoothly during dusk & fading out at dawn
            if timeAtmo.starOpacity > 0.01 {
                Canvas { ctx, size in
                    let pts: [(CGFloat, CGFloat, CGFloat, Double)] = [
                        (0.20, 0.18, 2.0, 0.85), (0.76, 0.22, 1.6, 0.75), (0.45, 0.34, 1.5, 0.65),
                        (0.82, 0.44, 2.1, 0.82), (0.28, 0.56, 1.4, 0.58), (0.64, 0.14, 1.4, 0.70),
                        (0.55, 0.52, 1.7, 0.60), (0.16, 0.40, 1.3, 0.55)
                    ]
                    for (ux, uy, r, op) in pts {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: size.width * ux, y: size.height * uy, width: r, height: r)),
                            with: .color(Color(nsColor: NSColor(srgbRed: 1.0, green: 0.96, blue: 0.82, alpha: op * timeAtmo.starOpacity)))
                        )
                    }
                }
            }

            // Moon & accent star fading smoothly with night factor
            if showMoon, timeAtmo.moonOpacity > 0.01, let moon = theme.roomImage("decorations/env_moon.png") {
                Image(nsImage: moon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: pw * 0.46, height: pw * 0.46)
                    .opacity(timeAtmo.moonOpacity)
                    .position(x: pw * 0.52, y: ph * 0.26)
            } else if !showMoon, timeAtmo.starOpacity > 0.01, let star = theme.roomImage("decorations/env_star.png") {
                Image(nsImage: star)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: pw * 0.26, height: pw * 0.26)
                    .opacity(0.9 * timeAtmo.starOpacity)
                    .position(x: pw * 0.62, y: ph * 0.32)
            }

            // Exterior foliage silhouette tinted smoothly from sunlit green -> dusk olive -> moonlit navy
            VStack {
                Spacer()
                HStack(spacing: -pw * 0.15) {
                    Circle().fill(timeAtmo.foliageLeft.color).frame(width: pw * 0.62, height: pw * 0.55)
                    Circle().fill(timeAtmo.foliageRight.color).frame(width: pw * 0.70, height: pw * 0.62)
                }
                .offset(y: pw * 0.25)
            }
            .clipped()
        }
        .frame(width: pw, height: ph)
        .clipped()
        .offset(x: stageWidth * x, y: stageHeight * y)
    }
}

// MARK: - Live Animated Liu Kanshan Inside the Cottage (Official 30-State WebP + Dynamic Feeding & 8-Food Prop Synthesis)

enum FoodConsumeStyle: Equatable {
    case drink      // 热牛奶：端瓶倾倒喝奶 + 柔和热气
    case dessert    // 草莓蛋糕 / 布丁：捧甜品轻摆享用 + 星光微粒
    case handheld   // 曲奇 / 饭团 / 三明治 / 面包 / 红苹果：双手拿着逐口啃咬

    static func forFoodID(_ id: String) -> FoodConsumeStyle {
        switch id {
        case "food_milk":
            return .drink
        case "food_strawberry_cake", "food_pudding":
            return .dessert
        default:
            return .handheld
        }
    }

    var propScaleRatio: CGFloat {
        switch self {
        case .drink: return 0.37
        case .dessert: return 0.35
        case .handheld: return 0.34
        }
    }
}

struct ActiveHeldFoodVisual: Equatable {
    let foodID: String
    let assetPath: String
    let style: FoodConsumeStyle
    let phase: FeedConsumePhase
    /// 0...1 progress inside current phase
    let progress: Double
    /// Bite / sip step counter (0, 1, 2) for particle bursts
    let biteIndex: Int
}

enum FeedConsumePhase: Equatable {
    case receiving
    case consuming
}

private final class RoomPetAnimator: ObservableObject {
    enum SpecialPhase: Equatable {
        case none
        case pickup
        case airWave(Int)
        case landRecover
        case feedReceive
        case feedConsume
    }

    @Published private(set) var currentImage: NSImage? = nil
    @Published private(set) var currentStateID: String = "idle"
    @Published private(set) var specialPhase: SpecialPhase = .none
    @Published private(set) var airSwingDegrees: Double = 0.0

    // Dynamic posture parameters driven by snack approach & active feeding
    @Published private(set) var facingLeft: Bool = false
    @Published private(set) var bodyLeanDegrees: Double = 0.0
    @Published private(set) var bodyHopOffsetY: CGFloat = 0.0
    @Published private(set) var bodyScaleX: CGFloat = 1.0
    @Published private(set) var bodyScaleY: CGFloat = 1.0
    @Published private(set) var isEagerlyExpecting: Bool = false
    @Published private(set) var approachProximity: Double = 0.0
    @Published private(set) var heldFood: ActiveHeldFoodVisual? = nil
    @Published private(set) var motionPhase: Double = 0.0

    private let resources: Resources
    private var timer: Timer?
    private var motionTimer: Timer?
    private var frameIndex = 0
    private var playingOnce = false
    private var queuedNextStateID: String? = nil
    private var baseStateID = "idle"
    private var isApproachingSnack = false
    private var approachEager = false
    private var approachFacingLeft = false
    private var feedElapsed: Double = 0.0
    private var activeFeedFoodID: String = ""
    private var activeFeedAssetPath: String = ""
    private var activeFeedStyle: FoodConsumeStyle = .handheld
    private var activeFeedFacingLeft: Bool = false
    private var spriteCache: [String: NSImage] = [:]

    private let receiveDuration: Double = 0.36
    private let consumeDuration: Double = 1.85

    init(resources: Resources) {
        self.resources = resources
        setBaseState("idle")
    }

    deinit { stop() }

    private func loadCottageSprite(_ filename: String) -> NSImage? {
        if let cached = spriteCache[filename] { return cached }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("ui/room/pet_states/\(filename)"),
              let img = NSImage(contentsOf: url)
        else { return nil }
        spriteCache[filename] = img
        return img
    }

    func start() {
        guard timer == nil else { return }
        if specialPhase == .none {
            renderCurrentFrame()
            scheduleNext()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        motionTimer?.invalidate()
        motionTimer = nil
    }

    func setBaseState(_ id: String) {
        guard resources.byID[id] != nil else { return }
        baseStateID = id
        if specialPhase == .none && !playingOnce && !isApproachingSnack && currentStateID != id {
            switchTo(id, once: false)
        }
    }

    func playReaction(_ id: String) {
        guard specialPhase == .none, resources.byID[id] != nil else { return }
        queuedNextStateID = nil
        resetDynamicPosture()
        switchTo(id, once: true)
    }

    /// Updates Liu Kanshan's live anticipation posture while user drags food near him:
    /// turns to face the snack, leans forward eagerly, hops/sways, and reaches hands out.
    func updateSnackApproach(active: Bool, proximity: Double, facingLeft: Bool, eager: Bool) {
        guard specialPhase == .none else { return }
        if !active {
            if isApproachingSnack {
                isApproachingSnack = false
                approachEager = false
                approachProximity = 0.0
                isEagerlyExpecting = false
                stopMotionDriver()
                resetDynamicPosture()
                if !playingOnce {
                    switchTo(baseStateID, once: false)
                }
            }
            return
        }

        let clampedProx = min(1.0, max(0.22, proximity))
        let newlyEntered = !isApproachingSnack
        isApproachingSnack = true
        approachProximity = clampedProx
        approachEager = eager
        isEagerlyExpecting = eager
        approachFacingLeft = facingLeft
        self.facingLeft = facingLeft

        if newlyEntered {
            motionPhase = 0.0
            if !playingOnce, resources.byID["hungry"] != nil {
                switchTo("hungry", once: false)
            }
            startApproachMotionDriver()
        }
        applyApproachPostureStep()
    }

    private func startApproachMotionDriver() {
        motionTimer?.invalidate()
        motionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self, self.isApproachingSnack, self.specialPhase == .none else { return }
            let speed = self.approachEager ? 0.34 : (0.18 + 0.12 * self.approachProximity)
            self.motionPhase += speed
            self.applyApproachPostureStep()
        }
    }

    private func applyApproachPostureStep() {
        let p = approachProximity
        let sway = sin(motionPhase) * (2.5 + 3.2 * p)
        // Forward lean in local (unflipped) space: positive degrees leans forward toward hands/nose
        let forwardLean = 3.2 + 5.0 * p + (approachEager ? 2.0 : 0.0)
        bodyLeanDegrees = forwardLean + sway
        let hopAmp: CGFloat = CGFloat(2.4 + 5.2 * p + (approachEager ? 2.4 : 0.0))
        bodyHopOffsetY = -CGFloat(abs(sin(motionPhase * 1.15))) * hopAmp
        let squash = CGFloat(sin(motionPhase * 2.3)) * 0.022 * CGFloat(p)
        bodyScaleX = 1.0 + squash
        bodyScaleY = 1.0 - squash
    }

    /// Plays the complete 4-stage dedicated feeding sequence with the exact food asset prop:
    /// receive (catch in palms) -> consume (drink / dessert / handheld bite progression) -> official `full` happy satisfied -> idle.
    func playFeedSequence(foodID: String, assetPath: String, facingLeft: Bool) {
        timer?.invalidate()
        timer = nil
        motionTimer?.invalidate()
        motionTimer = nil

        isApproachingSnack = false
        approachEager = false
        isEagerlyExpecting = false
        approachProximity = 0.0
        playingOnce = false
        queuedNextStateID = nil
        airSwingDegrees = 0.0

        activeFeedFoodID = foodID
        activeFeedAssetPath = assetPath
        activeFeedStyle = FoodConsumeStyle.forFoodID(foodID)
        activeFeedFacingLeft = facingLeft
        self.facingLeft = facingLeft
        feedElapsed = 0.0
        specialPhase = .feedReceive
        currentStateID = "feed_receive_\(foodID)"

        updateFeedAnimationStep(dt: 0.0)

        motionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.updateFeedAnimationStep(dt: 1.0 / 30.0)
        }
    }

    private func renderHungryFrame(_ targetIndex: Int) {
        guard let clip = resources.byID["hungry"], !clip.runtime_frames.isEmpty else { return }
        let idx = min(max(0, targetIndex), clip.runtime_frames.count - 1)
        if let frame = resources.image(clip.runtime_frames[idx]) {
            currentImage = NSImage(cgImage: frame.cgImage, size: NSSize(width: 300, height: 300))
        }
    }

    private func updateFeedAnimationStep(dt: Double) {
        feedElapsed += dt
        let total = receiveDuration + consumeDuration

        if feedElapsed < receiveDuration {
            let u = min(1.0, max(0.0, feedElapsed / receiveDuration))
            specialPhase = .feedReceive
            currentStateID = "feed_receive_\(activeFeedFoodID)"
            // Catch pose: hands open -> slight lift (hungry frames 0..7)
            let hFrame = Int(round(u * 7.0))
            renderHungryFrame(hFrame)
            // Soft catch bounce
            let bounce = sin(u * .pi)
            bodyLeanDegrees = 3.5 * (1.0 - u)
            bodyHopOffsetY = CGFloat(bounce * 3.5)
            bodyScaleX = 1.0 + CGFloat(bounce * 0.045)
            bodyScaleY = 1.0 - CGFloat(bounce * 0.045)
            heldFood = ActiveHeldFoodVisual(
                foodID: activeFeedFoodID,
                assetPath: activeFeedAssetPath,
                style: activeFeedStyle,
                phase: .receiving,
                progress: u,
                biteIndex: 0
            )
            return
        }

        if feedElapsed < total {
            let u = min(1.0, max(0.0, (feedElapsed - receiveDuration) / consumeDuration))
            specialPhase = .feedConsume
            currentStateID = "feed_consume_\(activeFeedFoodID)"

            switch activeFeedStyle {
            case .drink:
                // Raise milk bottle cleanly to mouth, tilt to sip in 2 cozy gulps
                let sipCycle = sin(u * .pi * 4.0)
                let hFrame = u < 0.2 ? Int(round(7.0 + (u / 0.2) * 7.0)) : (13 + (sipCycle > 0 ? 1 : 0))
                renderHungryFrame(hFrame)
                // Gentle head-back sip nod
                let sipNod = (u > 0.22 && u < 0.86) ? (-5.5 - 3.0 * max(0.0, sipCycle)) : 0.0
                bodyLeanDegrees = sipNod
                bodyHopOffsetY = -CGFloat(max(0.0, sipCycle)) * 2.0
                bodyScaleX = 1.0
                bodyScaleY = 1.0 + CGFloat(max(0.0, sipCycle)) * 0.02
                let gulpIdx = u < 0.52 ? 0 : 1
                heldFood = ActiveHeldFoodVisual(
                    foodID: activeFeedFoodID,
                    assetPath: activeFeedAssetPath,
                    style: .drink,
                    phase: .consuming,
                    progress: u,
                    biteIndex: gulpIdx
                )

            case .dessert:
                // Hold cake/pudding happily, sway side to side & savor in 3 delicate bites
                let sway = sin(u * .pi * 6.0)
                let bitePulse = abs(sin(u * .pi * 3.0))
                let hFrame = u < 0.18 ? Int(round(7.0 + (u / 0.18) * 7.0)) : (11 + Int(round(bitePulse * 4.0)))
                renderHungryFrame(hFrame)
                bodyLeanDegrees = sway * 4.8 + 1.5
                bodyHopOffsetY = -CGFloat(bitePulse) * 3.8
                bodyScaleX = 1.0 + CGFloat(bitePulse * 0.025)
                bodyScaleY = 1.0 - CGFloat(bitePulse * 0.02)
                let biteIdx = min(2, Int(u * 3.0))
                heldFood = ActiveHeldFoodVisual(
                    foodID: activeFeedFoodID,
                    assetPath: activeFeedAssetPath,
                    style: .dessert,
                    phase: .consuming,
                    progress: u,
                    biteIndex: biteIdx
                )

            case .handheld:
                // Hold cookie/onigiri/sandwich/bread/apple up to mouth, 3 energetic munch bites
                let chew = sin(u * .pi * 6.0)
                let biteDip = max(0.0, sin(u * .pi * 3.0))
                let hFrame = u < 0.16 ? Int(round(7.0 + (u / 0.16) * 7.0)) : (12 + Int(round(biteDip * 3.0)))
                renderHungryFrame(hFrame)
                bodyLeanDegrees = 3.0 + chew * 3.4
                bodyHopOffsetY = -CGFloat(abs(chew)) * 2.8
                bodyScaleX = 1.0 + CGFloat(biteDip * 0.03)
                bodyScaleY = 1.0 - CGFloat(biteDip * 0.03)
                let biteIdx = min(2, Int(u * 3.0))
                heldFood = ActiveHeldFoodVisual(
                    foodID: activeFeedFoodID,
                    assetPath: activeFeedAssetPath,
                    style: .handheld,
                    phase: .consuming,
                    progress: u,
                    biteIndex: biteIdx
                )
            }
            return
        }

        // Finished consuming -> transition cleanly into official `full` (happy belly-rub) -> idle
        stopMotionDriver()
        heldFood = nil
        specialPhase = .none
        resetDynamicPosture(keepFacing: true)
        if resources.byID["full"] != nil {
            switchTo("full", once: true)
        } else {
            facingLeft = false
            switchTo(baseStateID, once: false)
        }
    }

    private func stopMotionDriver() {
        motionTimer?.invalidate()
        motionTimer = nil
    }

    private func resetDynamicPosture(keepFacing: Bool = false) {
        if !keepFacing {
            facingLeft = false
        }
        bodyLeanDegrees = 0.0
        bodyHopOffsetY = 0.0
        bodyScaleX = 1.0
        bodyScaleY = 1.0
    }

    #if DEBUG
    /// Deterministic snapshot helper for automated visual acceptance screenshots of any food at any stage.
    func debugSnapFeedPreview(foodID: String, assetPath: String, stage: String, facingLeft: Bool = false) {
        timer?.invalidate()
        timer = nil
        stopMotionDriver()
        isApproachingSnack = false
        playingOnce = false
        queuedNextStateID = nil
        self.facingLeft = facingLeft
        let style = FoodConsumeStyle.forFoodID(foodID)

        switch stage {
        case "approach":
            specialPhase = .none
            heldFood = nil
            isApproachingSnack = true
            approachProximity = 0.85
            approachEager = true
            isEagerlyExpecting = true
            motionPhase = 1.15
            renderHungryFrame(10)
            applyApproachPostureStep()
            currentStateID = "hungry"
        case "receive":
            activeFeedFoodID = foodID
            activeFeedAssetPath = assetPath
            activeFeedStyle = style
            feedElapsed = receiveDuration * 0.55
            updateFeedAnimationStep(dt: 0.0)
        case "consume":
            activeFeedFoodID = foodID
            activeFeedAssetPath = assetPath
            activeFeedStyle = style
            feedElapsed = receiveDuration + consumeDuration * 0.36
            updateFeedAnimationStep(dt: 0.0)
        case "full":
            specialPhase = .none
            heldFood = nil
            isEagerlyExpecting = false
            resetDynamicPosture(keepFacing: false)
            if let clip = resources.byID["full"], clip.runtime_frames.count > 12,
               let frame = resources.image(clip.runtime_frames[12])
            {
                currentImage = NSImage(cgImage: frame.cgImage, size: NSSize(width: 300, height: 300))
                currentStateID = "full"
            }
        default:
            specialPhase = .none
            heldFood = nil
            isEagerlyExpecting = false
            resetDynamicPosture(keepFacing: false)
            switchTo(baseStateID, once: false)
        }
    }
    #endif

    /// Transitions into newly generated `pickup` -> loops `air_wave_1` / `air_wave_2` while dragged.
    func beginPickupDrag() {
        timer?.invalidate()
        timer = nil
        stopMotionDriver()
        heldFood = nil
        playingOnce = false
        queuedNextStateID = nil
        isApproachingSnack = false
        isEagerlyExpecting = false
        resetDynamicPosture()
        specialPhase = .pickup
        currentStateID = "pickup"
        airSwingDegrees = -2.0
        if let img = loadCottageSprite("pet_pickup.png") {
            currentImage = img
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
            self?.stepAirWave(0)
        }
    }

    private func stepAirWave(_ frame: Int) {
        guard case .pickup = specialPhase else {
            if case .airWave = specialPhase {
                runAirWaveFrame(frame)
            }
            return
        }
        runAirWaveFrame(frame)
    }

    private func runAirWaveFrame(_ frame: Int) {
        let idx = frame % 2
        specialPhase = .airWave(idx)
        currentStateID = idx == 0 ? "air_wave_1" : "air_wave_2"
        airSwingDegrees = idx == 0 ? 5.0 : -5.0
        if let img = loadCottageSprite(idx == 0 ? "pet_air_wave_1.png" : "pet_air_wave_2.png") {
            currentImage = img
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.26, repeats: false) { [weak self] _ in
            self?.runAirWaveFrame(idx + 1)
        }
    }

    /// Plays `land_recover` squash-and-bounce landing pose, then smoothly restores normal animation.
    func endPickupDrag() {
        timer?.invalidate()
        timer = nil
        specialPhase = .landRecover
        currentStateID = "land_recover"
        airSwingDegrees = 0.0
        if let img = loadCottageSprite("pet_land_recover.png") {
            currentImage = img
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.specialPhase = .none
            self.switchTo(self.baseStateID, once: false)
        }
    }

    private func switchTo(_ id: String, once: Bool) {
        guard resources.byID[id] != nil else { return }
        timer?.invalidate()
        timer = nil
        currentStateID = id
        playingOnce = once
        frameIndex = 0
        renderCurrentFrame()
        scheduleNext()
    }

    private func renderCurrentFrame() {
        guard let clip = resources.byID[currentStateID], !clip.runtime_frames.isEmpty else { return }
        let idx = min(frameIndex, clip.runtime_frames.count - 1)
        let path = clip.runtime_frames[idx]
        if let frame = resources.image(path) {
            currentImage = NSImage(cgImage: frame.cgImage, size: NSSize(width: 300, height: 300))
        }
    }

    private func scheduleNext() {
        guard let clip = resources.byID[currentStateID], !clip.durations_ms.isEmpty else { return }
        let idx = min(frameIndex, clip.durations_ms.count - 1)
        let baseDelay = max(0.03, Double(clip.durations_ms[idx]) / 1000.0)
        // Speed up `hungry` arm-reaching rhythm when food approaches closely
        let delay = (currentStateID == "hungry" && isApproachingSnack)
            ? max(0.028, baseDelay * (approachEager ? 0.55 : 0.72))
            : baseDelay
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.advance()
        }
    }

    private func advance() {
        guard specialPhase == .none, let clip = resources.byID[currentStateID], !clip.runtime_frames.isEmpty else { return }
        frameIndex += 1
        if frameIndex >= clip.runtime_frames.count {
            if playingOnce || !clip.loop {
                if let nextQueued = queuedNextStateID, resources.byID[nextQueued] != nil {
                    queuedNextStateID = nil
                    switchTo(nextQueued, once: true)
                    return
                }
                playingOnce = false
                if !isApproachingSnack {
                    facingLeft = false
                }
                switchTo(isApproachingSnack && resources.byID["hungry"] != nil ? "hungry" : baseStateID, once: false)
                return
            }
            frameIndex = 0
        }
        renderCurrentFrame()
        scheduleNext()
    }
}

/// Renders the exact food prop held in Liu Kanshan's paws / brought to his mouth, with per-category animations
/// (drink tilt + steam for milk, dessert sway + sparkles for cake/pudding, bite-and-shrink + crumbs for handheld snacks).
private struct HeldFoodPropOverlay: View {
    @EnvironmentObject var theme: ThemeManager
    let visual: ActiveHeldFoodVisual
    let petBox: CGFloat

    var body: some View {
        if let img = theme.roomImage(visual.assetPath) {
            let baseSize = petBox * visual.style.propScaleRatio
            let metrics = computeMetrics()

            ZStack {
                // Dedicated per-category micro effects (warm steam / sparkles / bite crumbs)
                microEffects(baseSize: baseSize, xOffset: metrics.x, yOffset: metrics.y)

                if metrics.scale > 0.04 && metrics.opacity > 0.02 {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: baseSize, height: baseSize)
                        .scaleEffect(metrics.scale)
                        .rotationEffect(.degrees(metrics.rotation))
                        .opacity(metrics.opacity)
                        .shadow(color: Color.black.opacity(0.16), radius: 2.5, y: 1.5)
                        .offset(x: metrics.x, y: metrics.y)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private struct PropMetrics {
        let x: CGFloat
        let y: CGFloat
        let scale: CGFloat
        let rotation: Double
        let opacity: Double
    }

    private func computeMetrics() -> PropMetrics {
        // Coordinates aligned to Liu Kanshan's paws in `hungry` (300x300, facing right):
        // Palms catch at (+0.135, +0.025) * petBox; mouth/raised paws at (+0.125, -0.055) * petBox.
        let palmX = petBox * 0.135
        let palmY = petBox * 0.025
        let mouthX = petBox * 0.125
        let mouthY = -petBox * 0.055

        switch visual.phase {
        case .receiving:
            let u = visual.progress
            let dropOffset = CGFloat((1.0 - u) * (1.0 - u)) * (-petBox * 0.10)
            let popScale: CGFloat = 0.86 + CGFloat(sin(u * .pi)) * 0.18 + CGFloat(u) * 0.14
            return PropMetrics(
                x: palmX,
                y: palmY + dropOffset,
                scale: min(1.06, popScale),
                rotation: (1.0 - u) * 8.0,
                opacity: 1.0
            )

        case .consuming:
            let u = visual.progress
            switch visual.style {
            case .drink:
                let liftU = min(1.0, u / 0.22)
                let curX = palmX + (mouthX - palmX) * CGFloat(liftU) + petBox * 0.015
                let curY = palmY + (mouthY - palmY) * CGFloat(liftU) - petBox * 0.01
                let sipWave = (u > 0.22 && u < 0.86) ? (0.5 + 0.5 * sin((u - 0.22) * .pi * 5.0)) : 0.0
                let tilt = -28.0 * liftU - 10.0 * sipWave
                let shrink = u > 0.72 ? max(0.0, 1.0 - (u - 0.72) / 0.28) : (1.0 - 0.18 * u)
                let fade = u > 0.84 ? max(0.0, 1.0 - (u - 0.84) / 0.16) : 1.0
                return PropMetrics(
                    x: curX,
                    y: curY - CGFloat(sipWave) * 3.0,
                    scale: CGFloat(shrink),
                    rotation: tilt,
                    opacity: fade
                )

            case .dessert:
                let liftU = min(1.0, u / 0.20)
                let curX = palmX + (mouthX - palmX) * CGFloat(liftU)
                let curY = palmY + (mouthY - palmY) * CGFloat(liftU) + CGFloat(sin(u * .pi * 6.0)) * 2.5
                let biteStep: Double = u < 0.34 ? 1.0 : (u < 0.62 ? 0.76 : (u < 0.86 ? 0.48 : max(0.0, 0.48 * (1.0 - (u - 0.86) / 0.14))))
                let wobble = sin(u * .pi * 6.0) * 7.5
                let fade = u > 0.86 ? max(0.0, 1.0 - (u - 0.86) / 0.14) : 1.0
                return PropMetrics(
                    x: curX,
                    y: curY,
                    scale: CGFloat(biteStep),
                    rotation: wobble,
                    opacity: fade
                )

            case .handheld:
                let liftU = min(1.0, u / 0.16)
                let bitePulse = sin(u * .pi * 3.0)
                let curX = palmX + (mouthX - palmX) * CGFloat(liftU) - CGFloat(max(0.0, bitePulse)) * 3.0
                let curY = palmY + (mouthY - palmY) * CGFloat(liftU) - CGFloat(abs(bitePulse)) * 3.2
                let biteStep: Double = u < 0.32 ? 1.0 : (u < 0.60 ? 0.72 : (u < 0.85 ? 0.44 : max(0.0, 0.44 * (1.0 - (u - 0.85) / 0.15))))
                let tilt = -8.0 * liftU + sin(u * .pi * 6.0) * 9.0
                let fade = u > 0.85 ? max(0.0, 1.0 - (u - 0.85) / 0.15) : 1.0
                return PropMetrics(
                    x: curX,
                    y: curY,
                    scale: CGFloat(biteStep),
                    rotation: tilt,
                    opacity: fade
                )
            }
        }
    }

    @ViewBuilder
    private func microEffects(baseSize: CGFloat, xOffset: CGFloat, yOffset: CGFloat) -> some View {
        if visual.phase == .consuming, visual.progress > 0.15, visual.progress < 0.92 {
            let u = visual.progress
            switch visual.style {
            case .drink:
                // Soft rising warm milk steam wisps
                let rise = CGFloat((u * 2.0).truncatingRemainder(dividingBy: 1.0))
                ZStack {
                    Capsule()
                        .fill(Color.white.opacity(0.65 * (1.0 - Double(rise))))
                        .frame(width: 2.5, height: 10)
                        .offset(x: xOffset - 4, y: yOffset - baseSize * 0.45 - rise * 14)
                    Capsule()
                        .fill(Color.white.opacity(0.55 * (1.0 - Double(rise))))
                        .frame(width: 2.2, height: 8)
                        .offset(x: xOffset + 5, y: yOffset - baseSize * 0.40 - rise * 18)
                }

            case .dessert:
                // Warm celebratory sparkles while enjoying strawberry cake / pudding
                let twinkle = 0.55 + 0.45 * sin(u * .pi * 8.0)
                ZStack {
                    Image(systemName: "sparkle")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(nsColor: NSColor(srgbRed: 0.96, green: 0.76, blue: 0.34, alpha: twinkle)))
                        .offset(x: xOffset + baseSize * 0.55, y: yOffset - baseSize * 0.48)
                    Image(systemName: "sparkle")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color(nsColor: NSColor(srgbRed: 0.95, green: 0.56, blue: 0.58, alpha: twinkle)))
                        .offset(x: -petBox * 0.18, y: -petBox * 0.24)
                }

            case .handheld:
                // Tiny crisp munch crumbs near paws during bites
                let burst = (u * 3.0).truncatingRemainder(dividingBy: 1.0)
                let crumbAlpha = max(0.0, 1.0 - burst) * 0.85
                ZStack {
                    Circle()
                        .fill(Color(nsColor: NSColor(srgbRed: 0.85, green: 0.66, blue: 0.42, alpha: crumbAlpha)))
                        .frame(width: 3.5, height: 3.5)
                        .offset(x: xOffset + 8 + CGFloat(burst * 11), y: yOffset + 4 + CGFloat(burst * 9))
                    Circle()
                        .fill(Color(nsColor: NSColor(srgbRed: 0.85, green: 0.66, blue: 0.42, alpha: crumbAlpha)))
                        .frame(width: 2.8, height: 2.8)
                        .offset(x: xOffset + 12 + CGFloat(burst * 14), y: yOffset - 3 + CGFloat(burst * 6))
                }
            }
        }
    }
}

private struct RoomStageFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 10 && next.height > 10 {
            value = next
        }
    }
}

private struct PetFeedBubbleView: View {
    @EnvironmentObject var theme: ThemeManager
    let text: String

    private static let highlightMarkers = ["亲密度 +", "舒适度 +", "看山币 +", "经验 +", "Lv."]

    var body: some View {
        let p = theme.palette
        composedText(palette: p)
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: max(10, p.radiusTag + 3), style: .continuous)
                    .fill(p.bgCard)
                    .shadow(color: Color.black.opacity(0.12), radius: 5, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: max(10, p.radiusTag + 3), style: .continuous)
                    .stroke(p.accentPrimary.opacity(0.55), lineWidth: 1.2)
            )
    }

    private func composedText(palette p: ThemePalette) -> Text {
        for marker in Self.highlightMarkers {
            if let range = text.range(of: marker) {
                let prefix = String(text[..<range.lowerBound])
                let highlight = String(text[range.lowerBound...])
                return Text(prefix)
                    .foregroundColor(p.textPrimary)
                + Text(highlight)
                    .fontWeight(.bold)
                    .foregroundColor(p.accentPrimary)
            }
        }
        return Text(text)
            .fontWeight(.semibold)
            .foregroundColor(p.textPrimary)
    }
}

// MARK: - Kanshan Cottage Live Visual Scene

struct KanshanRoomView: View {
    @ObservedObject var focus: FocusManager
    @ObservedObject var layoutStore: RoomLayoutStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var economy: EconomyStore
    @StateObject private var animator: RoomPetAnimator
    @StateObject private var interaction = RoomStageInteractionState()
    var onOpenShop: (() -> Void)? = nil

    /// nil = driven continuously by real system clock; non-nil = manual Day/Night preview override
    @State private var manualAtmosphere: RoomAtmosphere? = nil
    @State private var activeTrayTab: RoomTrayTab = .snacks
    @State private var stageFrameInRoot: CGRect = .zero
    @State private var feedBubbleTimer: Timer? = nil
    @State private var showCoinLedger: Bool = false
    #if DEBUG
    @State private var showHitboxDebug: Bool = false
    #endif

    init(
        focus: FocusManager,
        resources: Resources,
        layoutStore: RoomLayoutStore = .shared,
        onOpenShop: (() -> Void)? = nil
    ) {
        self.focus = focus
        self.layoutStore = layoutStore
        self.onOpenShop = onOpenShop
        _animator = StateObject(wrappedValue: RoomPetAnimator(resources: resources))
    }

    private var desiredPetState: String {
        if let r = focus.current {
            if focus.attention == .violation { return r.stage >= 5 ? "alarm" : "remind" }
            if focus.attention == .study && r.debt > 0 { return "refocus" }
            if ["代码", "编程", "开发"].contains(where: r.name.contains) { return "typing" }
            if ["写", "作业", "报告"].contains(where: r.name.contains) { return "writing" }
            return "reading"
        }
        return "idle"
    }

    private func effectiveHourFraction(at date: Date) -> Double {
        #if DEBUG
        if let simHour = Self.debugSimulatedHour { return simHour }
        if let forced = Self.debugAtmosphereOverride { return forced.previewHour }
        #endif
        if let manual = manualAtmosphere { return manual.previewHour }
        return RoomTimeAtmosphere.hourFraction(for: date)
    }

    private func effectivePickerAtmosphere(for hourFraction: Double) -> RoomAtmosphere {
        (hourFraction >= 6.0 && hourFraction < 18.0) ? .day : .night
    }

    private func feedPhrase(for snackID: String, label: String) -> String {
        switch snackID {
        case "food_milk": return "暖呼呼的热牛奶，好满足～"
        case "food_strawberry_cake": return "草莓蛋糕好香呀，谢谢你！"
        case "food_pudding": return "布丁滑溜溜的，我喜欢这个！"
        case "food_cookie": return "咔嚓咔嚓，曲奇真好吃！"
        case "food_apple": return "脆甜的红苹果，元气满满！"
        default: return "\(label)好香呀，谢谢你～"
        }
    }

    private func showFeedBubble(_ text: String) {
        feedBubbleTimer?.invalidate()
        interaction.feedBubbleText = text
        feedBubbleTimer = Timer.scheduledTimer(withTimeInterval: 3.4, repeats: false) { _ in
            withAnimation(.easeOut(duration: 0.25)) {
                interaction.feedBubbleText = nil
            }
        }
    }

    private func petHitRectInRoot(petX: Double, petY: Double) -> CGRect {
        guard stageFrameInRoot.width > 10, stageFrameInRoot.height > 10 else { return .zero }
        let petBox = stageFrameInRoot.width * 0.22
        let cx = stageFrameInRoot.minX + stageFrameInRoot.width * petX
        let cy = stageFrameInRoot.minY + stageFrameInRoot.height * petY
        return CGRect(x: cx - petBox * 0.58, y: cy - petBox * 0.58, width: petBox * 1.16, height: petBox * 1.16)
    }

    private func updateSnackApproach(at rootPoint: CGPoint, petX: Double, petY: Double) {
        guard stageFrameInRoot.width > 10, stageFrameInRoot.height > 10 else { return }
        let petCenter = CGPoint(
            x: stageFrameInRoot.minX + stageFrameInRoot.width * petX,
            y: stageFrameInRoot.minY + stageFrameInRoot.height * petY
        )
        let dx = Double((rootPoint.x - petCenter.x) / stageFrameInRoot.width)
        let dy = Double((rootPoint.y - petCenter.y) / stageFrameInRoot.height)
        let dist = hypot(dx, dy)
        let over = petHitRectInRoot(petX: petX, petY: petY).contains(rootPoint)
        // Respond dynamically as soon as food is dragged across the cottage toward Liu Kanshan
        let proximity = min(1.0, max(0.24, 1.0 - dist / 0.72))
        let facingLeft = dx < -0.02

        interaction.isSnackOverPet = over
        interaction.snackApproachProximity = proximity
        interaction.snackFacingLeft = facingLeft
        animator.updateSnackApproach(active: true, proximity: proximity, facingLeft: facingLeft, eager: over)
    }

    private func completeSnackDrop(
        snackID: String,
        label: String,
        dragToken: UUID,
        at rootPoint: CGPoint,
        petX: Double,
        petY: Double
    ) {
        let hitPet = petHitRectInRoot(petX: petX, petY: petY).contains(rootPoint)
        let dropFacingLeft = interaction.snackFacingLeft
        interaction.draggingSnackID = nil
        interaction.draggingSnackPath = nil
        interaction.draggingSnackLabel = nil
        interaction.draggingSnackToken = nil
        interaction.isSnackOverPet = false
        interaction.snackApproachProximity = 0.0

        if hitPet {
            let result = economy.feedFood(snackID, dragToken: dragToken)
            if case .success(let food, _, let gain, _) = result {
                animator.playFeedSequence(
                    foodID: food.id,
                    assetPath: food.assetPath,
                    facingLeft: dropFacingLeft
                )
                showFeedBubble("\(feedPhrase(for: snackID, label: label)) 亲密度 +\(gain)")
            } else {
                animator.updateSnackApproach(active: false, proximity: 0, facingLeft: false, eager: false)
            }
        } else {
            animator.updateSnackApproach(active: false, proximity: 0, facingLeft: false, eager: false)
        }
    }

    #if DEBUG
    static var debugAtmosphereOverride: RoomAtmosphere? = nil
    static var debugSimulatedHour: Double? = nil
    static var debugShowHitboxOverride: Bool? = nil
    static var debugTrayTabOverride: RoomTrayTab? = nil
    static var debugSnackDragHandler: ((_ snackID: String, _ path: String, _ label: String, _ normX: Double, _ normY: Double, _ drop: Bool) -> Void)? = nil
    static var debugFeedSnapshotHandler: ((_ foodID: String, _ assetPath: String, _ stage: String, _ facingLeft: Bool, _ bubble: String?) -> Void)? = nil
    static var debugAnimatorStateQuery: (() -> String)? = nil
    #endif

    private func buildRenderEntries(stageSize: CGSize) -> [RoomRenderEntry] {
        var entries: [RoomRenderEntry] = []
        let activeItems = layoutStore.placedItems
        entries.reserveCapacity(activeItems.count)

        for (idx, item) in activeItems.enumerated() {
            let stagePath = item.stageAssetPath(for: layoutStore.perspective(for: item.id))
            guard let img = theme.roomImage(stagePath) ?? theme.roomImage(item.assetPath) else { continue }
            let mask = RoomAlphaMaskCache.shared.mask(for: stagePath, image: img)
            let isDragging = interaction.draggingID == item.id
            let cx = isDragging ? (interaction.dragPoint?.x ?? item.x) : item.x
            let cy = isDragging ? (interaction.dragPoint?.y ?? item.y) : item.y
            let aspect = mask?.aspectRatio ?? (img.size.height > 0 ? img.size.width / img.size.height : 1.0)
            let rect = RoomStageGeometry.renderedRect(
                centerX: cx,
                centerY: cy,
                widthRatio: item.widthRatio,
                aspectRatio: aspect,
                stageSize: stageSize
            )
            let z: Double = 20.0 + Double(layoutStore.layerIndex(of: item.id))
            entries.append(
                RoomRenderEntry(
                    item: item,
                    originalIndex: idx,
                    image: img,
                    mask: mask,
                    centerX: cx,
                    centerY: cy,
                    rect: rect,
                    zIndex: z,
                    isDragging: isDragging,
                    isFlipped: layoutStore.isFlipped(item.id)
                )
            )
        }

        entries.sort {
            if $0.zIndex != $1.zIndex { return $0.zIndex < $1.zIndex }
            return $0.originalIndex < $1.originalIndex
        }
        return entries
    }

    var body: some View {
        let p = theme.palette
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let now = context.date
            let hourFrac = effectiveHourFraction(at: now)
            let timeAtmo = RoomTimeAtmosphere.evaluate(hourFraction: hourFrac)
            let pickerSelection = effectivePickerAtmosphere(for: hourFrac)
            #if DEBUG
            let hitboxDebugOn = Self.debugShowHitboxOverride ?? showHitboxDebug
            let currentTrayTab = Self.debugTrayTabOverride ?? activeTrayTab
            #else
            let currentTrayTab = activeTrayTab
            #endif

            let livePetX = interaction.isDraggingPet ? (interaction.petDragPoint?.x ?? layoutStore.petPosition.x) : layoutStore.petPosition.x
            let livePetY = interaction.isDraggingPet ? (interaction.petDragPoint?.y ?? layoutStore.petPosition.y) : layoutStore.petPosition.y

            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    // Header: Title + Shop Entry + Atmosphere Switcher
                    HStack(alignment: .center, spacing: 10) {
                        Text("看山的小屋")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        #if DEBUG
                        Button {
                            showHitboxDebug.toggle()
                        } label: {
                            Text(hitboxDebugOn ? "Hitbox Debug: 开" : "Hitbox Debug")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(hitboxDebugOn ? p.textOnAccent : p.textSecondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(hitboxDebugOn ? p.accentPrimary : p.bgCardSubtle))
                                .overlay(Capsule().stroke(p.borderSubtle, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        #endif

                        Button {
                            onOpenShop?()
                        } label: {
                            HStack(spacing: 5) {
                                ThemedIcon(name: "backpack", colorKey: "text_on_accent", size: 13)
                                Text("商店")
                            }
                        }
                        .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))

                        ThemedSegmentedPicker(
                            options: RoomAtmosphere.allCases,
                            selection: Binding(
                                get: { pickerSelection },
                                set: { next in
                                    withAnimation(.easeInOut(duration: 0.65)) {
                                        manualAtmosphere = next
                                    }
                                }
                            ),
                            label: { $0.rawValue },
                            compact: true
                        )
                    }

                    // Compact 4-Attribute Nurture Status Bar (Coins / Growth Level+EXP / Intimacy / Comfort)
                    cottageResourceBar(p: p)

                    // Unified Single-Architecture Room Stage (1280:714)
                    ThemedCard(padding: 8) {
                        GeometryReader { geo in
                            let w = geo.size.width
                            let h = geo.size.height
                            let stageSize = geo.size
                            let petDepthZ: Double = interaction.isDraggingPet ? 96.0 : 70.0
                            let entries = buildRenderEntries(stageSize: stageSize)
                            let petImg = animator.currentImage ?? theme.petStaticImage(desiredPetState)
                            let petBox = w * 0.21
                            let petRect = CGRect(x: w * livePetX - petBox * 0.5, y: h * livePetY - petBox * 0.5, width: petBox, height: petBox)
                            let petMask = petImg.flatMap { RoomAlphaMaskCache.shared.mask(for: "pet_live_\(animator.currentStateID)", image: $0) }
                            let selectedEntry = (interaction.draggingID == nil && !interaction.isDraggingPet)
                                ? entries.first(where: { $0.id == interaction.selectedID })
                                : nil

                            ZStack {
                                // Layer 0: Unified single-architecture room base
                                if let bg = theme.roomImage("scenes/scene_room_day.jpg") {
                                    Image(nsImage: bg)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: w, height: h)
                                        .allowsHitTesting(false)
                                } else {
                                    Color(nsColor: NSColor(srgbRed: 0.96, green: 0.92, blue: 0.85, alpha: 1))
                                        .allowsHitTesting(false)
                                }

                                // Layer 1: Smooth 24-hour window sky & interior lighting atmosphere
                                DynamicWindowSkyOverlay(timeAtmo: timeAtmo, stageWidth: w, stageHeight: h)
                                    .zIndex(2)

                                if timeAtmo.interiorTint.a > 0.005 {
                                    timeAtmo.interiorTint.color
                                        .allowsHitTesting(false)
                                        .zIndex(3)
                                }

                                if timeAtmo.sunbeamOpacity > 0.01, let sun = theme.roomImage("decorations/env_sunlight.png") {
                                    Image(nsImage: sun)
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: w * 0.46, height: w * 0.46)
                                        .colorMultiply(timeAtmo.sunbeamTint.color)
                                        .opacity(timeAtmo.sunbeamOpacity)
                                        .position(x: w * 0.36, y: h * 0.35)
                                        .allowsHitTesting(false)
                                        .zIndex(4)
                                }

                                // Layer 2: Fixed default real-time wall clock
                                RoomWallClockView(date: now, diameter: w * 0.088, darkness: timeAtmo.darkness)
                                    .position(x: w * 0.50, y: h * 0.245)
                                    .zIndex(11)

                                // Layer 3: Placed furniture & decorations (persistent dynamic layer order + horizontal flip)
                                ForEach(entries) { entry in
                                    let isHovered = interaction.hoveredID == entry.id && interaction.draggingID == nil && !interaction.isDraggingPet
                                    let isSelected = interaction.selectedID == entry.id && interaction.draggingID == nil && !interaction.isDraggingPet
                                    let isDraggingThis = entry.isDragging

                                    Image(nsImage: entry.image)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: entry.rect.width, height: entry.rect.height)
                                        .scaleEffect(x: entry.isFlipped ? -1.0 : 1.0, y: 1.0)
                                        .opacity(entry.item.opacity)
                                        .colorMultiply(timeAtmo.furnitureMultiply.color)
                                        .scaleEffect(isDraggingThis ? 1.035 : 1.0)
                                        .shadow(
                                            color: isDraggingThis
                                                ? p.accentPrimary.opacity(0.60)
                                                : (isSelected ? p.accentPrimary.opacity(0.55) : (isHovered ? p.accentPrimary.opacity(0.40) : .clear)),
                                            radius: (isDraggingThis || isSelected) ? 3.5 : 2.2
                                        )
                                        .position(x: entry.rect.midX, y: entry.rect.midY)
                                        .zIndex(entry.zIndex)
                                        .allowsHitTesting(false)
                                }

                                // Layer 4: Draggable & feedable live animated Liu Kanshan (with dynamic food approach & 8-food held prop)
                                ZStack {
                                    // Contact shadow shrinks & drops slightly when Liu Kanshan is lifted or hops excitedly
                                    let lifted = interaction.isDraggingPet || animator.bodyHopOffsetY < -3.0
                                    Ellipse()
                                        .fill(Color.black.opacity((0.13 + 0.13 * timeAtmo.darkness) * (interaction.isDraggingPet ? 0.55 : (lifted ? 0.80 : 1.0))))
                                        .frame(
                                            width: w * (interaction.isDraggingPet ? 0.082 : 0.115),
                                            height: h * (interaction.isDraggingPet ? 0.030 : 0.042)
                                        )
                                        .offset(y: w * (interaction.isDraggingPet ? 0.118 : 0.088))

                                    ZStack {
                                        if let petImg {
                                            Image(nsImage: petImg)
                                                .resizable()
                                                .interpolation(.high)
                                                .aspectRatio(contentMode: .fit)
                                                .frame(width: petBox, height: petBox)
                                                .transaction { $0.animation = nil }
                                        }

                                        // Exact corresponding food prop held in Liu Kanshan's paws / brought to mouth
                                        if let held = animator.heldFood {
                                            HeldFoodPropOverlay(visual: held, petBox: petBox)
                                        }

                                        // Subtle animated anticipation sparkles when food hovers nearby
                                        if animator.isEagerlyExpecting {
                                            Image(systemName: "sparkle")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(p.accentPrimary.opacity(0.9))
                                                .offset(x: petBox * 0.24, y: -petBox * 0.34)
                                            Image(systemName: "sparkle")
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(Color(nsColor: NSColor(srgbRed: 0.95, green: 0.74, blue: 0.30, alpha: 0.92)))
                                                .offset(x: -petBox * 0.20, y: -petBox * 0.30)
                                        }
                                    }
                                    .scaleEffect(x: animator.bodyScaleX, y: animator.bodyScaleY)
                                    .scaleEffect(interaction.isDraggingPet ? 1.04 : (interaction.isSnackOverPet ? 1.04 : 1.0))
                                    .rotationEffect(.degrees(interaction.isDraggingPet ? animator.airSwingDegrees : animator.bodyLeanDegrees))
                                    .scaleEffect(x: animator.facingLeft ? -1.0 : 1.0, y: 1.0)
                                    .offset(y: interaction.isDraggingPet ? -8 : animator.bodyHopOffsetY)
                                    .shadow(
                                        color: interaction.isSnackOverPet
                                            ? p.accentPrimary.opacity(0.55)
                                            : (interaction.isDraggingPet ? p.accentPrimary.opacity(0.40) : .clear),
                                        radius: interaction.isSnackOverPet ? 6 : 4
                                    )
                                }
                                .position(x: w * livePetX, y: h * livePetY)
                                .zIndex(petDepthZ)
                                .allowsHitTesting(false)

                                // Short feeding speech bubble right above Liu Kanshan
                                if let bubble = interaction.feedBubbleText {
                                    let bx = min(max(w * livePetX, 96), max(96, w - 96))
                                    let by = max(26, h * livePetY - petBox * 0.52)
                                    PetFeedBubbleView(text: bubble)
                                        .position(x: bx, y: by)
                                        .zIndex(125)
                                        .allowsHitTesting(false)
                                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                                }

                                // Layer 5: Warm lamp glow smoothly fading in during dusk/night
                                if timeAtmo.lampGlowOpacity > 0.02,
                                   let lampEntry = entries.first(where: { $0.id == "furniture_lamp" })
                                {
                                    RadialGradient(
                                        colors: [
                                            Color(nsColor: NSColor(srgbRed: 1.0, green: 0.84, blue: 0.50, alpha: 0.34 * timeAtmo.lampGlowOpacity)),
                                            Color(nsColor: NSColor(srgbRed: 1.0, green: 0.78, blue: 0.42, alpha: 0.12 * timeAtmo.lampGlowOpacity)),
                                            Color.clear
                                        ],
                                        center: .center,
                                        startRadius: 4,
                                        endRadius: w * 0.24
                                    )
                                    .frame(width: w * 0.48, height: w * 0.48)
                                    .position(x: w * lampEntry.centerX, y: h * (lampEntry.centerY - 0.02))
                                    .blendMode(.screen)
                                    .allowsHitTesting(false)
                                    .zIndex(85)
                                }

                                #if DEBUG
                                if hitboxDebugOn {
                                    RoomHitboxDebugOverlay(
                                        entries: entries,
                                        hoveredID: interaction.hoveredID,
                                        draggingID: interaction.draggingID,
                                        hitSummary: interaction.debugHitSummary,
                                        cursorPoint: interaction.debugCursorPoint
                                    )
                                    .frame(width: w, height: h)
                                    .zIndex(105)
                                }
                                #endif

                                // Layer 6: Native AppKit pixel-accurate Alpha Mask hit-test & free-drag overlay (Furniture + Liu Kanshan)
                                RoomStageMouseOverlay(
                                    stageSize: stageSize,
                                    renderEntries: entries,
                                    petRect: petRect,
                                    petCenterNorm: (livePetX, livePetY),
                                    petMask: petMask,
                                    petZIndex: petDepthZ,
                                    interaction: interaction,
                                    layoutStore: layoutStore,
                                    onTapPet: {
                                        animator.playReaction(focus.current == nil ? ["pat", "sway", "curious"].randomElement()! : "pat")
                                    },
                                    onPetDragBegan: {
                                        animator.beginPickupDrag()
                                    },
                                    onPetDragEnded: {
                                        animator.endPickupDrag()
                                    }
                                )
                                .frame(width: w, height: h)
                                .zIndex(120)

                                // Layer 7: Floating themed "旋转 / 收起" toolbar near the selected furniture (never shown for Liu Kanshan)
                                if let sel = selectedEntry {
                                    let barHalfW: CGFloat = 108
                                    let barX = min(max(sel.rect.midX, barHalfW + 10), max(barHalfW + 10, w - barHalfW - 10))
                                    let preferAboveY = sel.rect.minY - 22
                                    let barY = preferAboveY >= 24 ? preferAboveY : min(h - 24, sel.rect.maxY + 22)
                                    let curPersp = layoutStore.perspective(for: sel.id)

                                    RoomItemActionBar(
                                        displayName: sel.item.displayName,
                                        isModified: sel.isFlipped || curPersp != .angled,
                                        onRotate: {
                                            layoutStore.cycleRotate(sel.id)
                                        },
                                        onStow: {
                                            layoutStore.stowItem(sel.id)
                                            interaction.selectedID = nil
                                            activeTrayTab = .warehouse
                                        }
                                    )
                                    .position(x: barX, y: barY)
                                    .zIndex(130)
                                }
                            }
                            .frame(width: w, height: h)
                            .clipShape(RoundedRectangle(cornerRadius: max(10, p.radiusCard - 3), style: .continuous))
                            .background(
                                Color.clear.preference(key: RoomStageFrameKey.self, value: geo.frame(in: .named("cottageRoot")))
                            )
                        }
                        .aspectRatio(1280.0 / 714.0, contentMode: .fit)
                    }

                    // Compact Tabbed Bottom Bar: strictly separates 「零食」 (draggable to feed) and 「家具」 (Furniture Warehouse)
                    ThemedCard(subtle: true, padding: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(RoomTrayTab.allCases, id: \.self) { tab in
                                    let isActive = currentTrayTab == tab
                                    let count = tab == .warehouse ? layoutStore.warehouseItems.count : 0
                                    Button {
                                        activeTrayTab = tab
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: tab == .snacks ? "fork.knife" : "archivebox")
                                                .font(.system(size: 10.5, weight: .semibold))
                                            Text(tab == .warehouse && count > 0 ? "家具 (\(count))" : tab.rawValue)
                                                .font(.system(size: 11.5, weight: .semibold))
                                        }
                                        .foregroundStyle(isActive ? p.textOnAccent : p.textSecondary)
                                        .frame(width: 82, alignment: .leading)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: p.radiusTag, style: .continuous)
                                                .fill(isActive ? p.accentPrimary : (p.isCozySim ? p.slotBg : p.bgCard))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: p.radiusTag, style: .continuous)
                                                .stroke(isActive ? p.accentPrimary : p.borderSubtle, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Rectangle()
                                .fill(p.borderSubtle)
                                .frame(width: 1, height: 50)

                            if currentTrayTab == .snacks {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(economy.config.foodCatalog) { snack in
                                            if let img = theme.roomImage(snack.assetPath) {
                                                let count = economy.foodCount(for: snack.id)
                                                let isBeingDragged = interaction.draggingSnackID == snack.id
                                                ZStack(alignment: .topTrailing) {
                                                    VStack(spacing: 2) {
                                                        Image(nsImage: img)
                                                            .resizable()
                                                            .interpolation(.high)
                                                            .aspectRatio(contentMode: .fit)
                                                            .frame(width: 34, height: 34)
                                                            .opacity(isBeingDragged ? 0.35 : (count > 0 ? 1.0 : 0.42))
                                                        Text(snack.name)
                                                            .font(.system(size: 9.5))
                                                            .foregroundStyle(count > 0 ? p.textSecondary : p.textMuted)
                                                    }
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 5)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: p.radiusTag, style: .continuous)
                                                            .fill(p.isCozySim ? p.slotBg : p.bgCard)
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: p.radiusTag, style: .continuous)
                                                            .stroke(isBeingDragged ? p.accentPrimary : p.borderSubtle, lineWidth: 1)
                                                    )

                                                    Text("×\(count)")
                                                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                                        .foregroundStyle(count > 0 ? p.textOnAccent : p.textMuted)
                                                        .padding(.horizontal, 4)
                                                        .padding(.vertical, 1)
                                                        .background(
                                                            Capsule().fill(count > 0 ? p.accentPrimary.opacity(0.88) : p.bgCardSubtle)
                                                        )
                                                        .offset(x: 2, y: -2)
                                                }
                                                .contentShape(Rectangle())
                                                .help(count > 0 ? "拖到刘看山身上投喂（亲密度 +\(snack.intimacyGain)）" : "库存为 0，可在商店购买")
                                                .gesture(
                                                    DragGesture(minimumDistance: 3, coordinateSpace: .named("cottageRoot"))
                                                        .onChanged { value in
                                                            guard count > 0 else { return }
                                                            interaction.selectedID = nil
                                                            if interaction.draggingSnackID != snack.id || interaction.draggingSnackToken == nil {
                                                                interaction.draggingSnackToken = UUID()
                                                            }
                                                            interaction.draggingSnackID = snack.id
                                                            interaction.draggingSnackPath = snack.assetPath
                                                            interaction.draggingSnackLabel = snack.name
                                                            interaction.draggingSnackLocationInRoot = value.location
                                                            updateSnackApproach(at: value.location, petX: livePetX, petY: livePetY)
                                                        }
                                                        .onEnded { value in
                                                            guard interaction.draggingSnackID == snack.id,
                                                                  let token = interaction.draggingSnackToken
                                                            else { return }
                                                            completeSnackDrop(
                                                                snackID: snack.id,
                                                                label: snack.name,
                                                                dragToken: token,
                                                                at: value.location,
                                                                petX: livePetX,
                                                                petY: livePetY
                                                            )
                                                        }
                                                )
                                            }
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .frame(height: 62)
                            } else {
                                let stowed = layoutStore.warehouseItems
                                if stowed.isEmpty {
                                    HStack(spacing: 8) {
                                        ThemedIcon(name: "room", colorKey: "accent_primary", size: 14)
                                        Text("家具仓库为空 · 点击房间内家具可收起，或在商店购买新家具")
                                            .font(.system(size: 12))
                                            .foregroundStyle(p.textSecondary)
                                        Spacer()
                                    }
                                    .frame(height: 62)
                                } else {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(stowed) { item in
                                                if let img = theme.roomImage(item.assetPath) {
                                                    let comfortVal = economy.config.furnitureByID[item.id]?.comfort ?? 0
                                                    Button {
                                                        layoutStore.placeFromWarehouse(item.id)
                                                        interaction.selectedID = item.id
                                                    } label: {
                                                        ZStack(alignment: .topTrailing) {
                                                            VStack(spacing: 2) {
                                                                Image(nsImage: img)
                                                                    .resizable()
                                                                    .interpolation(.high)
                                                                    .aspectRatio(contentMode: .fit)
                                                                    .frame(width: 34, height: 34)
                                                                Text(item.displayName)
                                                                    .font(.system(size: 9.5))
                                                                    .foregroundStyle(p.textPrimary)
                                                                    .lineLimit(1)
                                                            }
                                                            .padding(.horizontal, 8)
                                                            .padding(.vertical, 5)
                                                            .background(
                                                                RoundedRectangle(cornerRadius: p.radiusTag, style: .continuous)
                                                                    .fill(p.isCozySim ? p.slotBg : p.bgCard)
                                                            )
                                                            .overlay(
                                                                RoundedRectangle(cornerRadius: p.radiusTag, style: .continuous)
                                                                    .stroke(p.accentPrimary.opacity(0.45), lineWidth: 1)
                                                            )

                                                            if comfortVal > 0 {
                                                                Text("+\(comfortVal)")
                                                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                                                    .foregroundStyle(p.statusFocus)
                                                                    .padding(.horizontal, 4)
                                                                    .padding(.vertical, 1)
                                                                    .background(Capsule().fill(p.statusFocusSoft))
                                                                    .offset(x: 2, y: -2)
                                                            }
                                                        }
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help("点击摆放至小屋（舒适度 +\(comfortVal)）")
                                                }
                                            }
                                        }
                                    }
                                    .frame(height: 62)
                                }
                            }
                        }
                    }
                }

                // Floating dragged snack sprite across the entire cottage (snaps away cleanly on invalid drop)
                if let snackPath = interaction.draggingSnackPath,
                   let snackImg = theme.roomImage(snackPath)
                {
                    Image(nsImage: snackImg)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 48, height: 48)
                        .scaleEffect(interaction.isSnackOverPet ? 1.14 : 1.04)
                        .shadow(color: Color.black.opacity(0.22), radius: 5, y: 3)
                        .position(interaction.draggingSnackLocationInRoot)
                        .allowsHitTesting(false)
                        .zIndex(200)
                }
            }
            .coordinateSpace(name: "cottageRoot")
            .onPreferenceChange(RoomStageFrameKey.self) { frame in
                stageFrameInRoot = frame
            }
        }
        .onAppear {
            layoutStore.syncOwnership(economy.ownedFurnitureSet, shouldPersist: false)
            animator.setBaseState(desiredPetState)
            animator.start()
            #if DEBUG
            Self.debugAnimatorStateQuery = { [weak animator] in
                animator?.currentStateID ?? "unknown"
            }
            Self.debugSnackDragHandler = { snackID, path, label, normX, normY, drop in
                let px = stageFrameInRoot.minX + stageFrameInRoot.width * normX
                let py = stageFrameInRoot.minY + stageFrameInRoot.height * normY
                let pt = CGPoint(x: px, y: py)
                let curPetX = layoutStore.petPosition.x
                let curPetY = layoutStore.petPosition.y
                if drop {
                    let token = interaction.draggingSnackToken ?? UUID()
                    completeSnackDrop(snackID: snackID, label: label, dragToken: token, at: pt, petX: curPetX, petY: curPetY)
                } else {
                    interaction.selectedID = nil
                    if interaction.draggingSnackID != snackID || interaction.draggingSnackToken == nil {
                        interaction.draggingSnackToken = UUID()
                    }
                    interaction.draggingSnackID = snackID
                    interaction.draggingSnackPath = path
                    interaction.draggingSnackLabel = label
                    interaction.draggingSnackLocationInRoot = pt
                    updateSnackApproach(at: pt, petX: curPetX, petY: curPetY)
                }
            }
            Self.debugFeedSnapshotHandler = { foodID, assetPath, stage, facingLeft, bubble in
                interaction.draggingSnackID = nil
                interaction.draggingSnackPath = nil
                interaction.isSnackOverPet = false
                animator.debugSnapFeedPreview(foodID: foodID, assetPath: assetPath, stage: stage, facingLeft: facingLeft)
                if let bubble {
                    showFeedBubble(bubble)
                } else {
                    interaction.feedBubbleText = nil
                }
            }
            #endif
        }
        .onDisappear {
            animator.stop()
            feedBubbleTimer?.invalidate()
            feedBubbleTimer = nil
            #if DEBUG
            Self.debugSnackDragHandler = nil
            Self.debugFeedSnapshotHandler = nil
            Self.debugAnimatorStateQuery = nil
            #endif
        }
        .onChange(of: desiredPetState) { next in
            animator.setBaseState(next)
        }
        .onChange(of: economy.latestLevelUp) { notice in
            guard let notice else { return }
            animator.playReaction("level_up")
            showFeedBubble("升级啦！Lv.\(notice.levelAfter) · \(notice.newTitle)")
        }
    }

    private func cottageResourceBar(p: ThemePalette) -> some View {
        let lvl = economy.levelInfo
        let intimacyStage = economy.intimacyStage

        return ThemedCard(subtle: true, padding: 8) {
            HStack(spacing: 10) {
                // 1. Coins (clickable -> coin income/expense ledger)
                Button {
                    showCoinLedger.toggle()
                } label: {
                    HStack(spacing: 6) {
                        if let coinImg = theme.rewardImage("icon_reward_coin") {
                            Image(nsImage: coinImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 20, height: 20)
                        } else {
                            ThemedIcon(name: "coin", colorKey: "accent_primary", size: 15)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("看山币")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(p.textMuted)
                            Text("\(economy.coins)")
                                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(p.textPrimary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.isCozySim ? p.slotBg : p.bgCard))
                    .overlay(RoundedRectangle(cornerRadius: p.radiusTag).stroke(p.borderSubtle, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("点击查看看山币收支明细")
                .popover(isPresented: $showCoinLedger, arrowEdge: .bottom) {
                    CoinLedgerPopoverView(economy: economy)
                        .environmentObject(theme)
                }

                // 2. Growth Level & EXP Progress
                HStack(spacing: 7) {
                    if let expImg = theme.rewardImage("icon_reward_exp") {
                        Image(nsImage: expImg)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 19, height: 19)
                    } else {
                        ThemedIcon(name: "achievement", colorKey: "accent_primary", size: 15)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text("Lv.\(lvl.level)")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundStyle(p.accentPrimary)
                            Text(lvl.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let nextExp = lvl.nextLevelExp {
                                Text("\(lvl.totalExp)/\(nextExp)")
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(p.textMuted)
                            } else {
                                Text("EXP \(lvl.totalExp)")
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(p.textMuted)
                            }
                        }
                        ThemedProgressBar(
                            value: lvl.isMaxLevel ? 1 : Double(lvl.expIntoCurrentLevel),
                            total: lvl.isMaxLevel ? 1 : Double(lvl.expRequiredForNextLevel ?? 1),
                            fillColor: p.progressExp,
                            height: 5
                        )
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.isCozySim ? p.slotBg : p.bgCard))
                .overlay(RoundedRectangle(cornerRadius: p.radiusTag).stroke(p.borderSubtle, lineWidth: 1))

                // 3. Intimacy
                HStack(spacing: 6) {
                    ThemedIcon(name: "companion", colorKey: "accent_primary", size: 15)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(intimacyStage.title)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                        HStack(spacing: 3) {
                            Text("亲密度")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(p.textSecondary)
                            Text("\(economy.intimacy)")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundStyle(p.textPrimary)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.isCozySim ? p.slotBg : p.bgCard))
                .overlay(RoundedRectangle(cornerRadius: p.radiusTag).stroke(p.borderSubtle, lineWidth: 1))

                // 4. Cottage Comfort
                HStack(spacing: 6) {
                    ThemedIcon(name: "room", colorKey: "status_focus", size: 15)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("舒适度")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(p.textMuted)
                        Text("\(economy.currentComfort)")
                            .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(p.statusFocus)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: p.radiusTag).fill(p.isCozySim ? p.slotBg : p.bgCard))
                .overlay(RoundedRectangle(cornerRadius: p.radiusTag).stroke(p.borderSubtle, lineWidth: 1))
            }
        }
    }
}
