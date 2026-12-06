import SwiftUI

/// Canonical bottom pointer, rotated as a whole so the stroke never crosses the tail.
struct SearchOutline: Shape {
    var edge: SearchTip
    var anchor: CGFloat
    var depth: CGFloat = 16
    var half: CGFloat = 13
    var radius: CGFloat = 18
    func path(in rect: CGRect) -> Path {
        let sideways = edge == .left || edge == .right
        let w = sideways ? rect.height : rect.width, h = sideways ? rect.width : rect.height
        let base = h - depth, r = max(0, min(radius, w / 3, base / 2))
        let a = min(max(anchor, r + half), max(r + half, w - r - half))
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let point: CGPoint
            switch edge {
            case .bottom: point = CGPoint(x:x,y:y)
            case .top: point = CGPoint(x:x,y:h-y)
            case .left: point = CGPoint(x:h-y,y:x)
            case .right: point = CGPoint(x:y,y:x)
            }
            return CGPoint(x: rect.minX + point.x, y: rect.minY + point.y)
        }
        var p = Path()
        p.move(to:pt(r,0)); p.addLine(to:pt(w-r,0)); p.addQuadCurve(to:pt(w,r),control:pt(w,0))
        p.addLine(to:pt(w,base-r)); p.addQuadCurve(to:pt(w-r,base),control:pt(w,base))
        p.addLine(to:pt(a+half,base)); p.addQuadCurve(to:pt(a+half-3,base+2),control:pt(a+half-1,base))
        p.addLine(to:pt(a+1,h-1)); p.addQuadCurve(to:pt(a-1,h-1),control:pt(a,h))
        p.addLine(to:pt(a-half+3,base+2)); p.addQuadCurve(to:pt(a-half,base),control:pt(a-half+1,base))
        p.addLine(to:pt(r,base)); p.addQuadCurve(to:pt(0,base-r),control:pt(0,base))
        p.addLine(to:pt(0,r)); p.addQuadCurve(to:pt(r,0),control:pt(0,0)); p.closeSubpath()
        return p
    }
}

private struct SearchCatalog: Decodable {
    struct Look: Decodable { let avatar, portrait, frame: String }
    let avatars, portraits, frames: [String:String]
    let themes: [String:Look]
}

final class SearchArtwork {
    static let shared = SearchArtwork()
    private let root = Bundle.main.resourceURL?.appendingPathComponent("ui/search")
    private let catalog: SearchCatalog?
    private let cache = NSCache<NSString,NSImage>()
    init() {
        catalog = root.flatMap { try? Data(contentsOf:$0.appendingPathComponent("catalog.json")) }.flatMap { try? JSONDecoder().decode(SearchCatalog.self,from:$0) }
    }
    private func image(_ path: String?) -> NSImage? {
        guard let path, let root else { return nil }
        if let cached = cache.object(forKey:path as NSString) { return cached }
        guard let image = NSImage(contentsOf:root.appendingPathComponent(path)) else { return nil }
        cache.setObject(image,forKey:path as NSString); return image
    }
    func avatar(_ theme: AppThemeID, portraitID: String? = nil, frameID: String? = nil) -> NSImage? {
        guard let catalog, let look = catalog.themes[theme.rawValue] else { return nil }
        if portraitID == nil, frameID == nil, let approved = image(catalog.avatars[look.avatar]) { return approved }
        let portraitKey = portraitID ?? look.portrait, frameKey = frameID ?? look.frame
        let key = "assembled/\(portraitKey)/\(frameKey)" as NSString
        if let cached = cache.object(forKey:key) { return cached }
        guard let face = portrait(portraitKey), let rim = frame(frameKey) else { return nil }
        let composite = NSImage(size: NSSize(width:256,height:256), flipped:false) { rect in
            NSGraphicsContext.saveGraphicsState()
            let opening = rect.insetBy(dx:24,dy:24)
            NSBezierPath(ovalIn:opening).addClip()
            face.draw(in:opening)
            NSGraphicsContext.restoreGraphicsState()
            rim.draw(in:rect)
            return true
        }
        cache.setObject(composite,forKey:key)
        return composite
    }
    func portrait(_ id:String) -> NSImage? { image(catalog?.portraits[id]) }
    func frame(_ id:String) -> NSImage? { image(catalog?.frames[id]) }
}

struct SearchShell<Content:View>: View {
    @EnvironmentObject var theme: ThemeManager
    @ObservedObject var presentation: SearchPresentation
    @ViewBuilder let content: () -> Content
    var body: some View {
        let p = theme.palette, edge = presentation.edge
        let shape = SearchOutline(edge:edge,anchor:presentation.anchor)
        let inner: CGFloat = p.isCozySim ? 7 : 3
        let insetShape = SearchOutline(edge:edge,anchor:presentation.anchor-inner,depth:13,half:10,radius:15)
        ZStack {
            ZStack {
                if p.isCozySim, let oak = theme.cozyTexture("tex_wood_oak") { TiledTextureView(image:oak) }
                else { p.bgPanel }
                ThemedCanvasBackground().clipShape(insetShape).padding(inner)
                if p.themeID == .yellow || p.themeID == .blue {
                    Canvas { ctx,size in
                        let grid = p.themeID == .yellow
                        let step: CGFloat = grid ? 18 : 30
                        var path = Path()
                        for x in stride(from:0,to:size.width,by:step) {
                            if grid { path.move(to:CGPoint(x:x,y:0));path.addLine(to:CGPoint(x:x,y:size.height)) }
                            else { for y in stride(from:0,to:size.height,by:step) { path.addEllipse(in:CGRect(x:x+6,y:y+8,width:4,height:4)) } }
                        }
                        if grid { for y in stride(from:0,to:size.height,by:step) { path.move(to:CGPoint(x:0,y:y));path.addLine(to:CGPoint(x:size.width,y:y)) } }
                        ctx.stroke(path,with:.color(p.accentPrimary.opacity(0.18)),lineWidth:0.7)
                    }
                }
                insetShape.stroke(p.borderStrong.opacity(0.55),style:StrokeStyle(lineWidth:0.8,dash:p.isJournal ? [4,4] : [])).padding(inner)
            }
            content().padding(EdgeInsets(top:inner+(edge == .top ? 16:0),leading:inner+(edge == .left ? 16:0),bottom:inner+(edge == .bottom ? 16:0),trailing:inner+(edge == .right ? 16:0)))
            if p.isCozySim {
                GeometryReader { g in
                    let l:CGFloat = edge == .left ? 28 : 12, t:CGFloat = edge == .top ? 28 : 12
                    let r = g.size.width - (edge == .right ? 28:12), b = g.size.height - (edge == .bottom ? 28:12)
                    ForEach(0..<4,id:\.self) { i in
                        Circle().fill(Color(red:0.85,green:0.67,blue:0.36)).overlay(Circle().stroke(p.woodDark,lineWidth:1))
                            .frame(width:5,height:5).position(x:i%2==0 ? l:r,y:i<2 ? t:b)
                    }
                }.allowsHitTesting(false)
            }
        }.clipShape(shape).overlay(shape.stroke(p.isCozySim ? p.woodOutline:p.borderStrong,lineWidth:2).allowsHitTesting(false)).padding(1)
    }
}
