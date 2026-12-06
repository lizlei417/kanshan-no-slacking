import Foundation

struct SearchHover {
    enum Phase { case hidden, preview, active, fading }
    private(set) var phase = Phase.hidden
    private var entered: TimeInterval?
    private var left: TimeInterval?
    mutating func sample(at time: TimeInterval, body: Bool, inside: Bool, pressed: Bool) {
        switch phase {
        case .hidden:
            guard body && !pressed else { entered = nil; return }
            if entered == nil { entered = time }
            if time - (entered ?? time) >= 0.4 { phase = .preview; entered = nil }
        case .preview:
            if inside { left = nil }
            else if let left { if time - left >= 3 { hide() } }
            else { left = time }
        default: break
        }
    }
    mutating func activate() { phase = .active; entered = nil; left = nil }
    mutating func hide() { if phase != .hidden { phase = .fading }; entered = nil; left = nil }
    mutating func faded() { if phase == .fading { phase = .hidden } }
}
