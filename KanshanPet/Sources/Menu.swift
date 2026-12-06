import AppKit

final class Menus: NSObject, NSMenuDelegate {
    let app: App
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    init(_ app: App) {
        self.app = app
        super.init()
        if let button = item.button, let rep = app.resources.image(app.resources.byID["idle"]!.runtime_frames[0]) {
            let image = NSImage(cgImage: rep.cgImage, size: NSSize(width: 21, height: 21))
            button.image = image
            button.toolTip = "看山不摸鱼"
            button.setAccessibilityLabel("看山不摸鱼")
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }
    static func applicationMenu() -> NSMenu {
        let bar = NSMenu()
        let product = NSMenu(title: "看山不摸鱼")
        let item = NSMenuItem()
        bar.addItem(item)
        item.submenu = product
        product.addItem(withTitle: "关于看山不摸鱼", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        product.addItem(.separator())
        product.addItem(withTitle: "隐藏看山不摸鱼", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        product.addItem(withTitle: "退出看山不摸鱼", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = NSMenu(title: "编辑")
        let editItem = NSMenuItem()
        bar.addItem(editItem)
        editItem.submenu = edit
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "窗口")
        let windowItem = NSMenuItem()
        bar.addItem(windowItem)
        windowItem.submenu = window
        window.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return bar
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, bar: true) }
    private func add(_ title: String, _ selector: Selector, to menu: NSMenu) -> NSMenuItem {
        let entry = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
        entry.target = self
        return entry
    }
    func fill(_ menu: NSMenu, bar: Bool) {
        menu.removeAllItems()
        if bar { _ = add(app.desktop.panel.isVisible ? "隐藏刘看山" : "显示刘看山", #selector(toggle), to: menu) }
        _ = add(app.focus.current == nil ? "开始专注" : "查看当前任务", #selector(home), to: menu)
        _ = add("专注记录", #selector(history), to: menu)
        _ = add("收集图鉴…", #selector(collection), to: menu)

        let themesMenu = NSMenu()
        for themeID in AppThemeID.allCases {
            let row = add("\(themeID.shortName)（\(themeID.subtitle)）", #selector(selectTheme(_:)), to: themesMenu)
            row.representedObject = themeID.rawValue
            row.state = app.theme.currentID == themeID ? .on : .off
        }
        let themeParent = NSMenuItem(title: "切换主题", action: nil, keyEquivalent: "")
        themeParent.submenu = themesMenu
        menu.addItem(themeParent)

        let sizes = NSMenu()
        for size in Preferences.sizes {
            let row = add("\(size) px", #selector(resize(_:)), to: sizes)
            row.tag = size
            row.state = app.prefs.size == size ? .on : .off
        }
        let parent = NSMenuItem(title: "桌宠大小", action: nil, keyEquivalent: "")
        parent.submenu = sizes
        menu.addItem(parent)

        _ = add("设置与主题…", #selector(settings), to: menu)
        if !bar { _ = add("暂时隐藏", #selector(toggle), to: menu) }
        #if DEBUG
        if bar { _ = add("监督诊断…", #selector(supervision), to: menu) }
        if bar { _ = add("动画验收…", #selector(debug), to: menu) }
        #endif
        menu.addItem(.separator())
        _ = add("退出看山不摸鱼", #selector(quit), to: menu)
    }
    @objc private func selectTheme(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let id = AppThemeID(rawValue: raw) {
            app.theme.select(id)
        }
    }
    @objc private func resize(_ sender: NSMenuItem) { app.controls.update { app.prefs.size = sender.tag } }
    @objc private func toggle() { app.show(!app.desktop.panel.isVisible) }
    @objc private func home() { app.home() }
    @objc private func history() { app.records() }
    @objc private func collection() { app.collectionGallery() }
    @objc private func settings() { app.settings() }
    @objc private func quit() { NSApp.terminate(nil) }
    #if DEBUG
    @objc private func supervision() { app.panels.open("监督诊断", SupervisionInspector(model: app.focus, player: app.player)) }
    @objc private func debug() { app.debugPanel() }
    #endif
}
