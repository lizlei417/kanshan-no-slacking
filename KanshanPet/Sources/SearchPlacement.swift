import Foundation
import CoreGraphics

enum SearchTip: Equatable { case bottom, top, left, right }

struct SearchPlacement {
    let frame: CGRect
    let tip: SearchTip
    let anchor: CGFloat
    static func place(pet: CGRect, area: CGRect, desired: CGSize, obstacles: [CGRect]) -> SearchPlacement? {
        let head = CGPoint(x: pet.midX, y: pet.minY + pet.height * 0.87)
        func clamp(_ v: CGFloat,_ lo: CGFloat,_ hi: CGFloat) -> CGFloat { min(max(v,lo),hi) }
        var best: (CGFloat,SearchPlacement)?
        for (rank,edge) in [SearchTip.bottom,.left,.right,.top].enumerated() {
            var room = area
            switch edge {
            case .bottom: room.origin.y = head.y + 14; room.size.height = area.maxY-room.minY
            case .top: room.size.height = pet.minY-14-area.minY
            case .left: room.origin.x = pet.maxX+8; room.size.width = area.maxX-room.minX
            case .right: room.size.width = pet.minX-8-area.minX
            }
            let w = min(desired.width,room.size.width), h = min(desired.height,room.size.height)
            guard w >= min(310,area.width), h >= min(280,area.height) else { continue }
            var x = clamp(head.x-w/2,room.minX,room.maxX-w)
            var y = clamp(head.y-h/2,room.minY,room.maxY-h)
            switch edge {
            case .bottom: y = room.minY
            case .top: y = room.maxY-h
            case .left: x = room.minX
            case .right: x = room.maxX-w
            }
            let initial = CGRect(x:x,y:y,width:w,height:h)
            var f = initial
            // Keep the pointer facing the pet when an existing focus bubble occupies the gap.
            for _ in obstacles.indices {
                guard let obstacle = obstacles.first(where: { $0.intersects(f) }) else { break }
                switch edge {
                case .bottom: f.origin.y = obstacle.maxY + 4
                case .top: f.origin.y = obstacle.minY - h - 4
                case .left: f.origin.x = obstacle.maxX + 4
                case .right: f.origin.x = obstacle.minX - w - 4
                }
            }
            guard area.contains(f), !obstacles.contains(where: { $0.intersects(f) }) else { continue }
            let side = edge == .left || edge == .right
            let anchor = side ? f.maxY-head.y : head.x-f.minX
            let score: CGFloat = min(w/desired.width,h/desired.height) - CGFloat(rank)*0.055 - hypot(f.minX-initial.minX,f.minY-initial.minY)/2000
            if best == nil || score > best!.0 { best = (score,Self(frame:f,tip:edge,anchor:anchor)) }
        }
        return best?.1
    }
}

