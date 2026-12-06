import AppKit
import QuartzCore
import SwiftUI

private final class DraftText: NSTextView {
    var submit: (() -> Void)?
    var onComposingChange: ((Bool) -> Void)?
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onComposingChange?(hasMarkedText())
    }
    override func unmarkText() {
        super.unmarkText()
        onComposingChange?(hasMarkedText())
    }
    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(Int(event.keyCode)), !hasMarkedText() {
            if event.modifierFlags.contains(.shift) { insertNewline(nil) }
            else { submit?() }
        } else { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "a": selectAll(nil)
            case "c": copy(nil)
            case "x": cut(nil)
            case "v": pasteAsPlainText(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct SearchEditor: NSViewRepresentable {
    let value: String
    let color: NSColor
    let change: (String) -> Void
    let composing: (Bool) -> Void
    let submit: () -> Void
    class Coordinator: NSObject, NSTextViewDelegate {
        var owner: SearchEditor
        init(_ owner: SearchEditor) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            owner.composing(view.hasMarkedText())
            guard !view.hasMarkedText() else { return }
            owner.change(view.string)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let text = DraftText()
        text.delegate = context.coordinator
        text.isRichText = false
        text.drawsBackground = false
        text.font = .systemFont(ofSize: 14)
        text.textContainerInset = NSSize(width: 0, height: 3)
        text.isVerticallyResizable = true
        text.autoresizingMask = .width
        text.textContainer?.widthTracksTextView = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.owner = self
        guard let text = scroll.documentView as? DraftText else { return }
        text.submit = submit
        text.onComposingChange = composing
        text.textColor = color
        text.insertionPointColor = color
        if !text.hasMarkedText(), text.string != value { text.string = value }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let rect = ((value + " ") as NSString).boundingRect(with: NSSize(width: max(1, width - 12), height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 14)])
        return CGSize(width: width, height: min(92, max(29, ceil(rect.height) + 10)))
    }
}

// AppKit's clip origin gives a precise per-conversation position, including inside long replies.
struct SearchTranscript<Content: View>: NSViewRepresentable {
    let session: UUID
    let offset: CGFloat
    let viewport: CGSize
    let scrollToBottomToken: UUID?
    let moved: (CGFloat) -> Void
    let content: Content

    class Coordinator {
        var session: UUID?
        var lastScrollToken: UUID?
        var moved: ((CGFloat) -> Void)?
        var observer: NSObjectProtocol?
        var layingOut = false
        var animatingScroll = false
        var controller: NSHostingController<Content>?
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        let controller = NSHostingController(rootView: content)
        controller.sizingOptions = []
        scroll.documentView = controller.view
        let coordinator = context.coordinator
        coordinator.controller = controller
        scroll.contentView.postsBoundsChangedNotifications = true
        coordinator.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) { [weak scroll, weak coordinator] _ in
            guard let scroll, let coordinator, !coordinator.layingOut, !coordinator.animatingScroll else { return }
            coordinator.moved?(scroll.contentView.bounds.minY)
        }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        guard let controller = c.controller else { return }
        let host = controller.view
        c.layingOut = true
        defer { c.layingOut = false }
        let changed = c.session != session
        let sentNewMessage = !changed && scrollToBottomToken != nil && scrollToBottomToken != c.lastScrollToken
        c.session = session
        c.lastScrollToken = scrollToBottomToken
        c.moved = moved
        let y = scroll.contentView.bounds.minY
        let previousHeight = host.frame.height
        let atEnd = (previousHeight <= viewport.height + 1) || (y + viewport.height >= previousHeight - 24)
        controller.rootView = content
        let width = max(1, viewport.width)
        host.frame.size.width = width
        let height = controller.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)).height
        let grew = height > previousHeight + 1
        host.frame.size = CGSize(width: width, height: height)
        let bottom = max(0, host.frame.height - viewport.height)
        if changed {
            c.animatingScroll = false
            let target = min(max(0, offset), bottom)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: target))
            scroll.reflectScrolledClipView(scroll.contentView)
        } else if sentNewMessage || (atEnd && grew) {
            let target = bottom
            if abs(target - y) > 1 {
                c.animatingScroll = true
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.26
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    scroll.contentView.animator().setBoundsOrigin(CGPoint(x: 0, y: target))
                } completionHandler: { [weak scroll, weak c] in
                    guard let scroll, let c else { return }
                    scroll.reflectScrolledClipView(scroll.contentView)
                    c.animatingScroll = false
                    c.moved?(scroll.contentView.bounds.minY)
                }
            }
        } else {
            let clamped = min(max(0, y), bottom)
            if abs(clamped - y) > 1 {
                scroll.contentView.scroll(to: CGPoint(x: 0, y: clamped))
                scroll.reflectScrolledClipView(scroll.contentView)
                moved(scroll.contentView.bounds.minY)
            }
        }
    }
}
