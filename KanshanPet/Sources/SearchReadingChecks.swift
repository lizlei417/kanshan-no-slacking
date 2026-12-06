#if DEBUG
import AppKit

@MainActor enum SearchReadingChecks {
    static func run(_ app: App) async {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".search-qa") == true else { exit(2) }
        let search = app.search, h = search.history, panel = search.panel
        func pause(_ s: Double) async { try? await Task.sleep(nanoseconds:UInt64(s*1e9)) }
        func check(_ condition: Bool, _ name: String) {
            print(condition ? "PASS \(name)" : "FAIL \(name)"); fflush(stdout)
            if !condition { exit(1) }
        }
        func scroll(in view: NSView?) -> NSScrollView? {
            if let v = view as? NSScrollView, v.documentView != nil, !(v.documentView is NSTextView) { return v }
            return view?.subviews.compactMap { scroll(in:$0) }.first
        }
        h.new()
        search.layout()
        panel.orderFrontRegardless()
        let id = h.current.id
        h.edit(id) { $0.draft = String(repeating:"如何用自己的话解释这个概念？\n",count:75) }
        h.send()
        await pause(0.6)
        guard let scroller = scroll(in:panel.contentView) else { exit(1) }
        check((scroller.documentView?.frame.height ?? 0) > 800,"长消息在原生滚动区换行")
        scroller.contentView.scroll(to:CGPoint(x:0,y:82))
        scroller.reflectScrolledClipView(scroller.contentView)
        await pause(1.7)
        check(abs(scroller.contentView.bounds.minY-82)<3 && !h.current.turns[0].pending,"收到多条结果时保留阅读位置")
        h.new()
        h.select(id)
        await pause(0.4)
        check(abs((scroll(in:panel.contentView)?.contentView.bounds.minY ?? -100)-82)<3,"切回会话恢复滚动位置")
        h.edit(id) { $0.draft="演示无结果" }
        h.send()
        h.stop()
        await pause(2)
        if case .cancelled = h.current.turns.last?.reply { print("PASS 停止后的迟到回复未覆盖") } else { exit(1) }
        h.retry(h.current.turns.last!)
        await pause(2)
        if case .empty = h.current.turns.last?.reply { print("PASS 无结果及重试") } else { exit(1) }
        check(SearchArtwork.shared.avatar(.red,portraitID:"kanshan",frameID:"avatar_frame_blue") != nil,"可独立装配跨主题头像框")
        let origin = app.desktop.panel.frame.origin
        let gestures = app.desktop.view.gestures
        gestures.press(at:origin,windowOrigin:origin)
        gestures.drag(to:CGPoint(x:origin.x-80,y:origin.y+5))
        gestures.release(clickCount:1)
        await pause(0.3)
        let pet = app.desktop.panel.frame
        check(pet.origin != origin && panel.frame == SearchPlacement.place(pet:pet,area:app.desktop.panel.screen!.visibleFrame,desired:CGSize(width:h.archive.width,height:h.archive.height),obstacles:search.reservedFrames())?.frame,"拖动回调后气泡跟随")
        NSApp.terminate(nil)
    }
}
#endif
