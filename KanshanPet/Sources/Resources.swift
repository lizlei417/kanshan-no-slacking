import AppKit
import ImageIO

struct Overlay: Decodable {
    let asset: String, center: [Double], size: Double, opacity: Double
}
struct Clip: Decodable {
    let id: String, name: String, category: String, runtime_frames: [String], durations_ms: [Int]
    let loop: Bool, transition_ms: Int
    let baseFrames: [String]?, overlays: [[Overlay]]?
    /// Optional 3-phase sustained animation metadata:
    /// [0 ..< loopStartFrame] = enter, [loopStartFrame ... loopEndFrame] = natural loop, [(loopEndFrame+1)...] = exit.
    let loopStartFrame: Int?
    let loopEndFrame: Int?
    let holdDurationRangeMs: [Int]?

    var sustainedLoopRange: ClosedRange<Int>? {
        guard let start = loopStartFrame, let end = loopEndFrame,
              start >= 0, end > start, end < runtime_frames.count - 1 else {
            return nil
        }
        return start ... end
    }

    var sustainedHoldRangeSeconds: ClosedRange<Double>? {
        guard let pair = holdDurationRangeMs, pair.count == 2, pair[0] > 0, pair[1] >= pair[0] else {
            return nil
        }
        return (Double(pair[0]) / 1000.0) ... (Double(pair[1]) / 1000.0)
    }
}
struct Catalog: Decodable { let states: [Clip] }
final class Frame {
    let cgImage: CGImage
    lazy var bitmap = NSBitmapImageRep(cgImage:cgImage)
    var bytes: Int { cgImage.bytesPerRow * cgImage.height }
    init(_ image:CGImage) { cgImage = image }
}
final class Resources {
    let limit = 128
    private(set) var bytes = 0
    private(set) var decoded = 0
    private let budget = 48 * 1024 * 1024
    let root = Bundle.main.resourceURL!
    let states: [Clip]
    let byID: [String:Clip]
    private var frames = [String:Frame]()
    private var order = [String]()
    var count: Int { frames.count }
    init() throws {
        states = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json"))).states
        byID = Dictionary(uniqueKeysWithValues: states.map { ($0.id,$0) })
    }
    func purge() {
        frames.removeAll(); order.removeAll(); bytes = 0
    }
    func image(_ path: String) -> Frame? {
        if let hit = frames[path] { return hit }
        guard let source = CGImageSourceCreateWithURL(root.appendingPathComponent(path) as CFURL,nil),
              let cg = CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { return nil }
        let rep = Frame(cg)
        decoded += 1
        while !order.isEmpty && (order.count >= limit || bytes + rep.bytes > budget) {
            if let old = frames.removeValue(forKey:order.removeFirst()) { bytes -= old.bytes }
        }
        bytes += rep.bytes
        frames[path] = rep
        order.append(path)
        return rep
    }
}
