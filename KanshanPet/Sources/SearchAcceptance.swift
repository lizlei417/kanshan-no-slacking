#if DEBUG
import AppKit
import Combine

/// Drives the production panel on a real desktop. Run only with an isolated QA bundle ID.
@MainActor
enum SearchAcceptance {
    static func run(_ app: App, directory: URL) async {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".search-qa") == true else {
            print("Use an isolated .search-qa bundle."); exit(2)
        }
        let args = CommandLine.arguments
        let search = app.search, h = search.history, panel = search.panel
        let screen = NSScreen.screens[0], area = screen.visibleFrame
        let pet = app.desktop.panel
        let pointer = CGEvent(source: nil)?.location
        defer { if let pointer { CGWarpMouseCursorPosition(pointer) } }
        func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        func move(_ point: CGPoint) {
            CGWarpMouseCursorPosition(CGPoint(x: point.x, y: screen.frame.maxY - point.y))
        }
        func check(_ condition: Bool, _ label: String) throws {
            print(condition ? "PASS \(label)" : "FAIL \(label)"); fflush(stdout)
            if !condition { throw NSError(domain: label, code: 1) }
        }
        func shot(_ name: String) async throws {
            await pause(0.28)
            guard panel.isVisible, let view = panel.contentView else { throw NSError(domain: "hidden panel", code: 2) }
            view.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + ".png"))
        }
        func click(_ w: NSWindow, x: CGFloat, y: CGFloat) {
            let pt = CGPoint(x: x, y: y)
            move(w.convertPoint(toScreen: pt))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        func clickTop(_ x: CGFloat, _ y: CGFloat) async {
            let inner: CGFloat = app.theme.palette.isCozySim ? 8 : 4
            let edge = search.presentation.edge
            let top = inner + (edge == .top ? 16:0), bottom = inner + (edge == .bottom ? 16:0)
            let shift = y < 100 ? top : (y > panel.frame.height - 80 ? -bottom : (top-bottom)/2)
            click(panel, x: x+(edge == .left ? 16:0), y: panel.frame.height - y - shift)
            await pause(0.35)
        }
        func editor(in view: NSView?) -> NSTextView? {
            if let text = view as? NSTextView, text.isEditable { return text }
            return view?.subviews.compactMap { editor(in: $0) }.first
        }
        func enter(_ text: NSTextView, shift: Bool = false) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { return }
            text.keyDown(with: event)
        }
        func draft(_ text: String) { h.edit(h.current.id) { $0.draft = text } }
        func showAnswerPanel() {
            pet.setFrameOrigin(CGPoint(x: area.midX, y: area.minY + 42))
            search.shutdown()
            search.layout()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.makeKey()
        }
        func captureAnswerThemes() async throws {
            for theme in AppThemeID.allCases {
                app.theme.select(theme)
                try await shot("answer-" + theme.rawValue)
            }
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if args.contains("--answer-acceptance") {
                if args.contains("--answer-restore") {
                    let answers = h.historySessions.flatMap(\.turns).filter { turn in
                        guard turn.mode == .answer, turn.officialAnswer == true else { return false }
                        if case .answer(let blocks) = turn.reply,
                           case .paragraph(let text)? = blocks.first { return !text.isEmpty }
                        if case .cancelled = turn.reply { return turn.interruptedAnswer?.isEmpty == false }
                        return false
                    }
                    try check(!answers.isEmpty && h.current.turns.isEmpty, "跨进程恢复直答历史并保持空白启动")
                    if args.contains("--answer-snapshot-history"),
                       let session = h.historySessions.first(where: { session in
                           session.turns.contains { turn in
                               if case .answer = turn.reply { return turn.officialAnswer == true }
                               return false
                           }
                       }) {
                        h.select(session.id)
                        showAnswerPanel()
                        try await captureAnswerThemes()
                    }
                    NSApp.terminate(nil)
                    return
                }
                showAnswerPanel()
                h.edit(h.current.id) { $0.mode = .answer }
                draft("用三句话解释费曼学习法。")
                h.send()
                guard let original = h.current.turns.first else { throw CocoaError(.validationMissingMandatoryProperty) }
                try check(original.pending, "发送直答后立即显示等待态")
                var received = false
                let observation = h.$answerDrafts.sink { drafts in
                    if drafts[original.id]?.isEmpty == false { received = true }
                }
                defer { observation.cancel() }
                try await shot("waiting")
                var capturedStream = false
                for _ in 0..<950 {
                    if !capturedStream, h.answerDrafts[original.id]?.isEmpty == false {
                        capturedStream = true
                        try await shot("streaming")
                        if args.contains("--answer-stop") { h.stop(); break }
                    }
                    if h.current.turns.first?.pending == false { break }
                    await pause(0.1)
                }
                try check(received, "完成前收到 SSE 正文")
                guard let turn = h.current.turns.first else { throw CocoaError(.validationMissingMandatoryProperty) }
                if args.contains("--answer-stop") {
                    if case .cancelled = turn.reply {
                        try check(turn.interruptedAnswer?.isEmpty == false, "停止生成并保留已收到文字")
                        try await shot("stopped")
                    } else { throw NSError(domain: "answer cancellation", code: 10) }
                } else if case .answer(let blocks) = turn.reply, case .paragraph(let text)? = blocks.first {
                    try check(turn.officialAnswer == true && !text.isEmpty, "直答完成并写入会话")
                    try await captureAnswerThemes()
                } else {
                    if case .failed(let message) = turn.reply { print("FAIL 直答 · \(message)") }
                    throw NSError(domain: "answer completion", code: 11)
                }
                NSApp.terminate(nil)
                return
            }
            if args.contains("--live-search") {
                if args.contains("--restore-search") {
                    try check(h.archive.sessions.filter { session in
                        session.turns.contains { turn in
                            if case .results(let results) = turn.reply { return results.first?.url != nil }
                            return false
                        }
                    }.count == 2, "跨进程恢复两种真实搜索及原文链接")
                    if args.contains("--inspect-links") {
                        let mode: SearchMode = args.contains("--inspect-web") ? .web : .zhihu
                        if let site = h.archive.sessions.first(where: { $0.mode == mode }) { h.select(site.id) }
                        pet.setFrameOrigin(CGPoint(x: area.midX, y: area.minY + 42))
                        pet.orderFrontRegardless()
                        move(CGPoint(x: pet.frame.midX, y: pet.frame.midY))
                        await pause(1)
                        try check(panel.isVisible, "恢复后的原文卡片可见")
                        click(panel, x: 70, y: 67)
                        await pause(0.4)
                        try check(panel.isKeyWindow, "恢复后激活搜索窗口")
                        if args.contains("--snapshot-history") {
                            let archived = h.current.turns.compactMap { turn -> [SearchResult]? in
                                if case .results(let results) = turn.reply { return results }
                                return nil
                            }.flatMap { $0 }
                            try check(archived.count == 5 && archived.contains { $0.summary.count > 200 },
                                      "恢复五条原始历史，长正文保留")
                            try check(archived.allSatisfy { SearchResultPresentation.snippet($0.summary).count <= 200 },
                                      "五条旧历史的展示摘要均不超过 200 字")
                            for theme in AppThemeID.allCases {
                                app.theme.select(theme)
                                try await shot("history-" + mode.rawValue + "-" + theme.rawValue)
                            }
                        }
                        return
                    }
                    NSApp.terminate(nil)
                    return
                }
                try check(!h.current.meaningful, "隔离测试会话")
                pet.setFrameOrigin(CGPoint(x: area.midX, y: area.minY + 42))
                pet.orderFrontRegardless()
                if args.contains("--render-search") {
                    // Run the real transport and render the real panel without moving the user's pointer.
                    search.shutdown()
                    search.layout()
                    panel.alphaValue = 1
                } else {
                    move(CGPoint(x: pet.frame.midX, y: pet.frame.midY))
                    await pause(1)
                    try check(panel.isVisible, "桌宠悬停打开搜索面板")
                }
                panel.orderFrontRegardless()
                panel.makeKey()
                var siteSession: UUID?
                for (mode, query) in [(SearchMode.zhihu, "费曼学习法"), (.web, "间隔重复 学习方法")] {
                    h.new()
                    h.edit(h.current.id) { $0.mode = mode }
                    draft(query)
                    await pause(0.2)
                    if args.contains("--render-search") {
                        h.send()
                        try check(h.current.turns.count == 1, "搜索会话已提交 \(mode.rawValue)")
                    } else {
                        guard let input = editor(in: panel.contentView) else { throw CocoaError(.validationMissingMandatoryProperty) }
                        enter(input)
                        try check(h.current.turns.count == 1, "原生编辑器提交 \(mode.rawValue)")
                    }
                    for _ in 0..<270 where h.current.turns[0].pending { await pause(0.1) }
                    let turn = h.current.turns[0]
                    if case .failed(let message) = turn.reply {
                        print("FAIL \(mode.rawValue) · \(message)")
                    }
                    guard case .results(let results) = turn.reply, let first = results.first, let url = first.url else {
                        throw NSError(domain: mode.rawValue, code: 7)
                    }
                    print("LIVE \(mode.rawValue) · \(results.count) 条 · \(first.title.prefix(100)) · \(url.host ?? "")\(url.path)")
                    let displayLengths = results.map { SearchResultPresentation.snippet($0.summary).count }
                    try check(results.count == 5 && displayLengths.allSatisfy { $0 <= 200 },
                              "\(mode.rawValue)五条实测摘要字数 \(displayLengths)")
                    if mode == .zhihu { siteSession = h.current.id }
                    try await shot(mode == .zhihu ? "live-zhihu" : "live-web")
                    if mode == .zhihu { await pause(2.2) }
                }
                guard let siteSession else { throw CocoaError(.validationMissingMandatoryProperty) }
                h.select(siteSession)
                try check(h.current.turns.first?.mode == .zhihu, "切换回真实知乎搜索会话")
                for theme in AppThemeID.allCases {
                    app.theme.select(theme)
                    try await shot("live-" + theme.rawValue)
                }
                h.save()
                print("PASS 六主题真实搜索结果卡片已截图")
                NSApp.terminate(nil)
                return
            }
            if args.contains("--restore-search") {
                try check(h.current.draft == "下次继续整理。" && h.current.title == "阅读手记" && !h.current.turns.isEmpty && h.archive.sidebar, "跨进程恢复标题、草稿、消息、侧栏")
                NSApp.terminate(nil); return
            }
            if args.contains("--external-click") {
                let helperID = "local.kanshan.v06.study-pad"
                guard let helper = NSRunningApplication.runningApplications(withBundleIdentifier: helperID).first else {
                    throw NSError(domain: "需要独立的验收阅读窗口", code: 5)
                }
                _ = helper.activate(options: [.activateIgnoringOtherApps])
                await pause(1)
                pet.setFrameOrigin(CGPoint(x: area.minX + 55, y: area.minY + 250))
                pet.orderFrontRegardless()
                let body = CGPoint(x: pet.frame.midX, y: pet.frame.midY)
                let rect = [area.minX + 20, screen.frame.maxY - area.minY - 630, 820, 610].map { String(Int($0)) }.joined(separator: ",")
                try rect.write(to: directory.appendingPathComponent("record-region"), atomically: true, encoding: .utf8)
                app.focus.start(FocusRun(name: "跨应用阅读", duration: 600, limit: 180, mode: .apps, apps: [helperID], sites: [], researchAllowed: false, autoReturn: false))
                move(body)
                await pause(2)
                try check(panel.isVisible && !panel.isKeyWindow && app.focus.rawAttention == .study, "跨进程预览保持学习应用前台")
                click(panel, x: 70, y: 67)
                await pause(2)
                try check(panel.isKeyWindow && app.focus.rawAttention == .neutral, "主动输入进入既有桌宠中立暂停")
                print("READY external click"); fflush(stdout)
                for _ in 0..<1200 where panel.isVisible { await pause(0.1) }
                try check(!panel.isVisible, "跨应用点击隐藏")
                await pause(1.5)
                try check(app.focus.rawAttention == .study, "点击学习应用后监督恢复")
                app.focus.endEarly()
                NSApp.terminate(nil)
                return
            }
            guard h.archive.sessions.count == 1 && !h.current.meaningful else { throw NSError(domain: "requires clean QA history", code: 3) }
            let backdropFrame = CGRect(x: area.minX + 20, y: area.minY + 20, width: min(1100,area.width-40), height: min(790,area.height-40))
            let backdrop = NSPanel(contentRect: backdropFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            backdrop.backgroundColor = NSColor(srgbRed: 0.87, green: 0.89, blue: 0.86, alpha: 1)
            backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
            backdrop.hidesOnDeactivate = false
            backdrop.orderFrontRegardless()
            defer { backdrop.orderOut(nil) }
            pet.setFrameOrigin(CGPoint(x: backdropFrame.minX + 320, y: backdropFrame.minY + 18))
            pet.orderFrontRegardless()
            let body = CGPoint(x: pet.frame.midX, y: pet.frame.midY)
            let away = CGPoint(x: backdropFrame.maxX - 8, y: backdropFrame.maxY - 8)
            move(away)
            let rect = [backdropFrame.minX, screen.frame.maxY - backdropFrame.maxY, backdropFrame.width, backdropFrame.height].map { String(Int($0)) }.joined(separator: ",")
            try rect.write(to: directory.appendingPathComponent("record-region"), atomically: true, encoding: .utf8)
            await pause(2)
            let foreground = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "com.apple.finder"
            app.focus.start(FocusRun(name: "搜索验收", duration: 600, limit: 180, mode: .apps, apps: [foreground], sites: [], researchAllowed: false, autoReturn: false))
            move(body); await pause(1)
            print("HOVER diagnostic", pet.frame, NSEvent.mouseLocation, pet.ignoresMouseEvents, pet.windowNumber, NSWindow.windowNumber(at:NSEvent.mouseLocation, belowWindowWithWindowNumber:0), "key",panel.isKeyWindow,"visible",panel.isVisible,"same foreground",NSWorkspace.shared.frontmostApplication?.bundleIdentifier == foreground, "reserved",search.reservedFrames(), "visibleFrame",area)
            try check(panel.isVisible && !panel.isKeyWindow && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == foreground, "悬停打开且前台应用保持不变")
            print("FOCUS preview", app.focus.rawAttention)
            move(away); await pause(1.3)
            move(CGPoint(x: panel.frame.midX, y: panel.frame.midY)); await pause(2)
            try check(panel.isVisible, "离开后重入取消隐藏")
            move(away); await pause(3.6)
            try check(!panel.isVisible, "离开完整三秒后隐藏")
            move(body); await pause(0.9)
            click(panel, x: 70, y: 67); await pause(0.45)
            move(away); await pause(3.4)
            try check(panel.isVisible && panel.isKeyWindow, "点击输入后离开依然置顶并可输入")
            print("FOCUS active", app.focus.rawAttention)
            guard let text = editor(in: panel.contentView) else { throw NSError(domain: "draft editor", code: 4) }
            text.setMarkedText("阅读", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            enter(text)
            try check(h.current.turns.isEmpty, "带组合文本的回车未触发请求")
            text.unmarkText()
            text.selectAll(nil)
            text.insertText("阅读时，", replacementRange: text.selectedRange())
            enter(text, shift: true)
            try check(h.current.draft.contains("\n") && h.current.turns.isEmpty, "Shift Return 插入换行")
            text.insertText("怎样记住一个新概念？", replacementRange: text.selectedRange())
            enter(text)
            try check(h.current.turns.count == 1, "原生编辑器回车提交")
            try await shot("loading")
            draft("下次继续整理。")
            click(backdrop, x: 10, y: 10); await pause(0.5)
            try check(!panel.isVisible, "点击同进程其他窗口后渐隐")
            await pause(1.8)
            move(body); await pause(1)
            try check(panel.isVisible && !h.current.turns[0].pending && h.current.draft == "下次继续整理。", "隐藏期间完成原请求并恢复草稿")
            print("FOCUS reopened", app.focus.rawAttention)
            // End monitoring without showing a settlement modal above the QA window.
            app.focus.endEarly()
            app.panels.window(named: "专注结算")?.orderOut(nil)
            click(panel, x: 70, y: 67); await pause(0.4)
            let original = h.current.id
            await clickTop(panel.frame.width - 28, 24)
            try check(h.current.id != original, "点击工具栏创建独立对话")
            await clickTop(170, panel.frame.height - 35)
            try check(h.current.mode == .answer, "点击切换到 AI 直答")
            draft("怎样整理阅读笔记？")
            await clickTop(panel.frame.width - 35, panel.frame.height - 35)
            await pause(2)
            h.select(original)
            for theme in AppThemeID.allCases {
                app.theme.select(theme)
                h.new()
                try await shot(theme.rawValue + "-welcome")
                h.select(original)
                try await shot(theme.rawValue + "-results")
                search.toggleSidebar()
                try await shot(theme.rawValue + "-history")
                try check(h.current.id == original && h.current.draft == "下次继续整理。", "主题 \(theme.shortName) 保持会话")
                search.toggleSidebar()
            }
            app.theme.select(.green)
            search.toggleSidebar()
            // Open the row menu using the native history row and themed action buttons.
            move(panel.convertPoint(toScreen: CGPoint(x: 120, y: panel.frame.height - 77)))
            if let event = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: 120, y: panel.frame.height - 77), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { panel.sendEvent(event) }
            await pause(0.45)
            await clickTop(151, 77)
            try check(search.presentation.dialog == .actions, "点击省略号打开会话操作")
            try await shot("actions")
            await clickTop(197, 260)
            try check(search.presentation.dialog == .rename, "打开主题化重命名编辑")
            try await shot("rename")
            await clickTop(188, 294)
            try check(h.current.title != "阅读手记", "取消重命名")
            search.presentation.open(.rename, for: h.current)
            search.presentation.name = "阅读手记"
            await pause(0.8)
            await clickTop(239, 294)
            try check(h.current.title == "阅读手记", "确认保存新名称")
            h.new(); draft("演示失败"); h.send()
            await pause(2)
            try await shot("failed")
            search.presentation.open(.delete, for: h.current)
            try await shot("delete")
            await clickTop(191, 287)
            try check(search.presentation.dialog == nil, "取消删除保留会话")
            let doomed = h.current.id
            await pause(0.6)
            search.presentation.open(.delete, for: h.current)
            await pause(0.6)
            await clickTop(255, 287)
            try check(!h.archive.sessions.contains { $0.id == doomed }, "确认删除当前会话")
            h.select(original)
            for x in [area.minX, area.maxX - pet.frame.width] {
                for y in [area.minY, area.maxY - pet.frame.height] {
                    pet.setFrameOrigin(CGPoint(x: x, y: y))
                    await pause(0.25)
                    try check(area.contains(panel.frame), "边角避让")
                }
            }
            try check(NSApp.windows.filter { $0.title == "问问看山" }.count == 1, "复用单个搜索窗口")
            h.save()
            print("PASS native search desktop flow")
            fflush(stdout)
            NSApp.terminate(nil)
        } catch { fputs("搜索验收失败 \(error)\n", stderr); exit(1) }
    }
}
#endif
