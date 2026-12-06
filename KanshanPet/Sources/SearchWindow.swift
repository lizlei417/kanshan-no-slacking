import AppKit
import SwiftUI

private final class SearchFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class SearchWindow: NSObject, NSWindowDelegate {
    let history: SearchHistory
    let presentation = SearchPresentation()
    let panel: NSPanel
    private let desktop: Desktop
    private var hover = SearchHover()
    private var timer: Timer?
    private var monitors: [Any] = []
    private var lastPet = CGRect.null
    private var lastArea = CGRect.null
    var reservedFrames: () -> [CGRect] = { [] }
    var suppressHover: () -> Bool = { false }
    private var lastReserved = [CGRect]()
    private var resizing = false
    private var petPressOrigin: CGPoint?

    init(desktop: Desktop, theme: ThemeManager, file: URL? = nil) {
        self.desktop = desktop
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.kanshan.pet")
        let searchFolder = AccountSaveStorage.account.map {
            folder.appendingPathComponent("Accounts").appendingPathComponent($0.uuidString.lowercased())
        } ?? folder
        let historyFile = file ?? searchFolder.appendingPathComponent("Search/history-v1.json")
        #if DEBUG
        let args = CommandLine.arguments
        if Bundle.main.bundleIdentifier?.hasSuffix(".search-qa") == true,
           args.contains("--search-acceptance"), !args.contains("--live-search") {
            history = SearchHistory(file: historyFile, service: MockSearchService())
        } else {
            history = SearchHistory(file: historyFile, service: ZhihuSearchService(pagesEndpoint: Bundle.main.object(forInfoDictionaryKey: "KanshanPagesSearchURL") as? String))
        }
        #else
        history = SearchHistory(file: historyFile, service: ZhihuSearchService(pagesEndpoint: Bundle.main.object(forInfoDictionaryKey: "KanshanPagesSearchURL") as? String))
        #endif
        panel = SearchFloatingPanel(contentRect: CGRect(x: 0, y: 0, width: 360, height: 520),
                                    styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.title = "问问看山"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: SearchPanel(history: history, presentation: presentation, toggle: { [weak self] in self?.toggleSidebar() }).environmentObject(theme))
        panel.delegate = self
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask.union(.leftMouseUp), handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseUp {
                if let origin = self.petPressOrigin, origin == self.desktop.panel.frame.origin { self.clickedOutside() }
                self.petPressOrigin = nil
                return event
            }
            if event.type == .leftMouseDown, event.window === self.desktop.panel, self.hover.phase == .active {
                self.petPressOrigin = self.desktop.panel.frame.origin
                return event
            }
            if event.window === self.panel || event.window?.parent === self.panel {
                self.hover.activate()
                self.panel.alphaValue = 1
                if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                self.panel.makeKey()
            } else if let window = event.window, window.level == .popUpMenu {
                // AppKit may host an editor context menu in a separate tracking window.
                return event
            } else { self.clickedOutside() }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.clickedOutside() }) { monitors.append(global) }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.012
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func shutdown() {
        history.stopAnswers()
        timer?.invalidate()
        timer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        history.save()
    }

    deinit {
        timer?.invalidate()
        monitors.forEach(NSEvent.removeMonitor)
    }

    private func clickedOutside() {
        if hover.phase == .active { dismiss() }
    }
    private func dismiss() {
        guard hover.phase != .hidden && hover.phase != .fading else { return }
        history.stopAnswers()
        hover.hide()
        fadeOut()
    }

    func windowWillClose(_ notification: Notification) {
        history.stopAnswers()
    }
    private func fadeOut() {
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, self.hover.phase == .fading else { return }
            self.panel.orderOut(nil)
            self.hover.faded()
        }
    }
    private func tick() {
        guard desktop.panel.isVisible, desktop.panel.isOnActiveSpace, !suppressHover() else { dismiss(); return }
        let point = NSEvent.mouseLocation
        let pet = desktop.panel.frame
        let area = desktop.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? pet
        let body = pet.contains(point) && !desktop.panel.ignoresMouseEvents
        let held = desktop.view.gestures.held || NSEvent.pressedMouseButtons != 0
        if hover.phase == .preview && desktop.view.gestures.held { dismiss() }
        if panel.isVisible && !resizing && (lastPet != pet || lastArea != area || lastReserved != reservedFrames()) { layout() }
        let box = panel.frame
        let nearest = CGPoint(x:min(max(pet.midX,box.minX),box.maxX),y:min(max(pet.midY,box.minY),box.maxY))
        let bridge = CGRect(x:min(nearest.x,pet.midX),y:min(nearest.y,pet.midY),width:abs(nearest.x-pet.midX),height:abs(nearest.y-pet.midY)).insetBy(dx:-15,dy:-15)
        let previous = hover.phase
        let exposed = body && (previous != .hidden || NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == desktop.panel.windowNumber)
        hover.sample(at: ProcessInfo.processInfo.systemUptime, body: exposed, inside: body || box.contains(point) || bridge.contains(point), pressed: held)
        if previous == .hidden && hover.phase == .preview {
            guard layout() else { hover.hide(); hover.faded(); return }
            panel.ignoresMouseEvents = false
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in context.duration = 0.2; panel.animator().alphaValue = 1 }
        } else if previous == .preview && hover.phase == .fading { fadeOut() }
    }
    func toggleSidebar() {
        history.sidebar(!history.archive.sidebar)
        layout(animated: true)
    }
    @discardableResult func layout(animated: Bool = false) -> Bool {
        guard let screen = desktop.panel.screen ?? NSScreen.main else { return false }
        let pet = desktop.panel.frame, area = screen.visibleFrame
        lastPet = pet
        lastArea = area
        let side: CGFloat = history.archive.sidebar ? 180 : 0
        let size = CGSize(width: min(area.width, max(320, history.archive.width) + side),
                          height: min(area.height, max(330, history.archive.height)))
        lastReserved = reservedFrames()
        guard let place = SearchPlacement.place(pet:pet,area:area,desired:size,obstacles:lastReserved) else { dismiss(); return false }
        panel.minSize = CGSize(width:min(320+side,place.frame.width),height:min(330,place.frame.height))
        panel.maxSize = area.size
        presentation.edge = place.tip
        presentation.anchor = place.anchor
        panel.setFrame(place.frame,display:true,animate:animated)
        panel.invalidateShadow()
        return true
    }
    func windowWillStartLiveResize(_ notification: Notification) { resizing = true }
    func windowDidEndLiveResize(_ notification: Notification) {
        resizing = false
        history.resized(width: max(320, panel.frame.width - (history.archive.sidebar ? 180 : 0)), height: panel.frame.height)
        layout()
    }
}
