import AppKit
import QuartzCore

final class PetView: NSView {
    let player: Player
    let gestures = Gestures()
    var onMenu: ((NSEvent) -> Void)?

    /// Visually-correct horizontal mirror used ONLY for structurally symmetric left/right limb reactions.
    var isVisuallyMirrored: Bool = false {
        didSet {
            if oldValue != isVisuallyMirrored { needsDisplay = true }
        }
    }

    #if DEBUG
    var debugShowBodyZones: Bool = false {
        didSet { needsDisplay = true }
    }
    #endif

    private var character: Frame?
    private var effects = [(Frame, CGRect, Double)]()

    init(_ player: Player) {
        self.player = player
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }

    func update() {
        let c = player.clip, i = player.index
        let paths = c.baseFrames ?? c.runtime_frames
        guard i < paths.count, let image = player.assets.image(paths[i]) else { return }
        // No CATransition fade ghosting: all clips now transition via real solid frames back to idle!
        character = image
        effects = (c.overlays?[i] ?? []).compactMap { item in
            guard item.opacity > 0, let im = player.assets.image(item.asset) else { return nil }
            let w = Double(im.cgImage.width), h = Double(im.cgImage.height)
            let scale = item.size / max(w, h) / 1024
            return (
                im,
                CGRect(
                    x: item.center[0] / 1024 - w * scale / 2,
                    y: 1 - item.center[1] / 1024 - h * scale / 2,
                    width: w * scale,
                    height: h * scale
                ),
                item.opacity
            )
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill(using: .copy)
        guard let ctx = NSGraphicsContext.current?.cgContext, let cg = character?.cgImage else { return }
        ctx.interpolationQuality = .high

        ctx.saveGState()
        if isVisuallyMirrored {
            ctx.translateBy(x: bounds.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        ctx.draw(cg, in: bounds)
        if !effects.isEmpty {
            ctx.saveGState()
            ctx.scaleBy(x: bounds.width, y: bounds.height)
            for (rep, rect, alpha) in effects {
                ctx.setAlpha(alpha)
                ctx.draw(rep.cgImage, in: rect)
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()

        #if DEBUG
        if debugShowBodyZones {
            drawDebugBodyZones(in: ctx)
        }
        #endif
    }

    #if DEBUG
    private func drawDebugBodyZones(in ctx: CGContext) {
        let zones: [(String, CGRect, NSColor)] = [
            ("左耳", CGRect(x: 0.33, y: 0.77, width: 0.13, height: 0.13), NSColor.systemTeal),
            ("右耳", CGRect(x: 0.53, y: 0.77, width: 0.13, height: 0.12), NSColor.systemTeal),
            ("头顶", CGRect(x: 0.34, y: 0.71, width: 0.25, height: 0.06), NSColor.systemPink),
            ("鼻子", CGRect(x: 0.36, y: 0.54, width: 0.44, height: 0.19), NSColor.systemOrange),
            ("肚子", CGRect(x: 0.37, y: 0.27, width: 0.28, height: 0.27), NSColor.systemGreen),
            ("左手", CGRect(x: 0.22, y: 0.27, width: 0.15, height: 0.34), NSColor.systemBlue),
            ("右手", CGRect(x: 0.65, y: 0.27, width: 0.15, height: 0.27), NSColor.systemBlue),
            ("左右脚", CGRect(x: 0.36, y: 0.05, width: 0.32, height: 0.22), NSColor.systemPurple)
        ]
        ctx.saveGState()
        for (_, normRect, color) in zones {
            let rect = CGRect(
                x: normRect.origin.x * bounds.width,
                y: normRect.origin.y * bounds.height,
                width: normRect.width * bounds.width,
                height: normRect.height * bounds.height
            )
            ctx.setFillColor(color.withAlphaComponent(0.22).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(color.withAlphaComponent(0.88).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(rect)
        }
        ctx.restoreGState()
    }
    #endif

    func normalizedPoint(from localPoint: CGPoint) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(
            x: min(max(localPoint.x / bounds.width, 0), 1),
            y: min(max(localPoint.y / bounds.height, 0), 1)
        )
    }

    func updateHit(at screenPoint: CGPoint = NSEvent.mouseLocation) {
        guard !gestures.held, let window else { return }
        let p = window.convertPoint(fromScreen: screenPoint)
        var hit = false
        if bounds.contains(p), let rep = character {
            let normX = p.x / bounds.width
            let sampleNormX = isVisuallyMirrored ? (1.0 - normX) : normX
            let x = min(max(Int(sampleNormX * Double(rep.cgImage.width)), 0), rep.cgImage.width - 1)
            let y = min(max(rep.cgImage.height - 1 - Int(p.y / bounds.height * Double(rep.cgImage.height)), 0), rep.cgImage.height - 1)
            hit = (rep.bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.08
        }
        if window.ignoresMouseEvents == hit { window.ignoresMouseEvents = !hit }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let local = convert(event.locationInWindow, from: nil)
        gestures.press(at: NSEvent.mouseLocation, windowOrigin: window.frame.origin, localPoint: local)
    }
    override func mouseDragged(with event: NSEvent) { gestures.drag(to: NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { gestures.release(clickCount: event.clickCount) }
    override func rightMouseDown(with event: NSEvent) { gestures.cancelClick(); onMenu?(event) }
}

private final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Desktop {
    let panel: NSPanel, view: PetView
    var hitTimer: Timer?
    init(_ player: Player) {
        panel = CompanionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        view = PetView(player)
        view.gestures.move = { [weak panel] point in panel?.setFrameOrigin(point) }
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        player.render = { [weak self] in self?.view.update() }
    }
    func visible(_ yes: Bool) {
        hitTimer?.invalidate()
        hitTimer = nil
        view.player.visibility(yes)
        if yes {
            panel.orderFrontRegardless()
            view.updateHit()
            hitTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.view.updateHit() }
        } else {
            panel.orderOut(nil)
            view.gestures.cancelClick()
            view.isVisuallyMirrored = false
            view.player.assets.purge()
        }
    }
    func layout(_ prefs: Preferences, reset: Bool = false) {
        guard let main = NSScreen.screens.first else { return }
        let side = Double(prefs.size)
        let old = panel.frame
        var point = CGPoint(x: main.visibleFrame.maxX - side - 16, y: main.visibleFrame.minY + 8)
        if !reset, let saved = prefs.point {
            point = saved
            if old.width > 0, old.width != side {
                point.x += (old.width - side) / 2
                point.y += (old.height - side) / 16
            }
        }
        let proposed = CGRect(origin: point, size: CGSize(width: side, height: side))
        let screen = NSScreen.screens.max {
            $0.visibleFrame.intersection(proposed).area < $1.visibleFrame.intersection(proposed).area
        }
        let frame = ((screen?.visibleFrame.intersects(proposed) == true) ? screen : main)!.visibleFrame
        point.x = min(max(point.x, frame.minX), frame.maxX - side)
        point.y = min(max(point.y, frame.minY), frame.maxY - side)
        panel.setFrame(CGRect(origin: point, size: proposed.size), display: true)
        panel.level = prefs.top ? .floating : .normal
        prefs.point = point
    }

    /// Ensures the desktop pet is visible above the main panel during gallery preview
    /// without relocating the pet or closing the main panel.
    func ensureVisibleForPreview(relativeTo mainWindow: NSWindow?) {
        if view.player.paused {
            visible(true)
        }
        if let mainWindow {
            panel.order(.above, relativeTo: mainWindow.windowNumber)
        } else {
            panel.orderFrontRegardless()
        }
    }
}

private extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }
