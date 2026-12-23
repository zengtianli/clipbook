import AppKit

@MainActor
enum KeyboardMemorySelfTest {
    /// Opt-in isolated window test. Sends AppKit events only to this test process.
    static func windowRuntime() -> Int32 {
        guard ProductIdentity.backgroundPreview else { return 2 }
        var failed = false
        func check(_ ok: Bool, _ name: String) { print("\(ok ? "PASS" : "FAIL") \(name)"); failed = failed || !ok }
        func settle() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.18)) }
        do {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            AppSettings.shared.paused = true; AppSettings.shared.copySound = false; AppSettings.shared.fetchLinkTitles = false
            let store = try ClipStore(home: ClipStore.defaultHome())
            for i in 0..<20 {
                _ = try store.ingest(Capture(kind: .text, text: "Keyboard window fixture \(i)", appName: "Test", appBundle: "test"))
            }
            let newest = try store.list().first!.id
            try store.setPinned(store.list().last!.id, true)
            let delegate = AppDelegate(); app.delegate = delegate
            delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
            let window = delegate.prepareOpenWindow()
            defer { window.orderOut(nil) }
            window.displayIfNeeded(); settle()
            guard let grid = GridKeyboard.Responder.find(in: window.contentView),
                  let search = GridSearch.Field.find(in: window.contentView) else { return 1 }
            let model = AppModel.shared!
            check(model.selection == [newest] && model.keyboardID == newest, "开窗选最新非置顶条目")
            var keys = Set<String>()
            for menu in app.mainMenu?.items.compactMap(\.submenu) ?? [] {
                keys.formUnion(menu.items.map(\.keyEquivalent))
            }
            check(keys.contains("f") && keys.contains("s") && ClipShortcuts.defaultBindings.isEmpty, "菜单自带 ⌘F、⌘S，默认自定义绑定为空")
            func key(_ code: UInt16, _ chars: String, to responder: NSResponder) {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
                responder.keyDown(with: event); settle()
            }
            window.makeFirstResponder(grid)
            key(2, "d", to: grid)
            check(search.currentEditor() != nil && model.search == "d", "网格输入的第一个字进入搜索框")
            let commands = search.delegate as? GridSearch.Coordinator
            if let editor = search.currentEditor() as? NSTextView {
                model.search = "fixture 12"; settle()
                let result = model.items.first?.id
                let handled = commands?.control(search, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
                check(handled == true && result != nil && window.firstResponder === grid && model.selection == Set([result].compactMap { $0 }), "搜索框 ↓ 选中第一条并回网格")
            } else { check(false, "搜索框 ↓ 前已取得输入焦点") }
            window.makeFirstResponder(search)
            if let editor = search.currentEditor() as? NSTextView {
                _ = commands?.control(search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
                check(ProductIdentity.pasteboard.string(forType: .string) == "Keyboard window fixture 12", "搜索框回车走第一条的粘贴入口")
                window.makeFirstResponder(search)
                _ = commands?.control(search, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
                check(model.search.isEmpty && window.firstResponder === grid, "搜索框 Esc 清空并回网格")
            } else { check(false, "搜索框回车和 Esc 前已取得输入焦点") }
            let visible = try store.list().first { !$0.pinned }!
            model.click(visible.id, modifiers: [])
            model.changeDraft(visible) { $0.text = "Unsaved keyboard draft" }
            delegate.hideWindow(); settle()
            check(window.contentView == nil && !model.interfaceActive, "关主窗后 HostingView 释放且查询暂停")
            _ = delegate.prepareOpenWindow(); window.displayIfNeeded(); settle()
            check(model.selection == [newest] && model.drafts[visible.id]?.text == "Unsaved keyboard draft", "重新开窗恢复最新选择和同条草稿")
            let kept = Array(try store.list().filter { !$0.pinned }.suffix(2))
            model.selection = Set(kept.map(\.id))
            delegate.hideWindow(); settle()
            ProductIdentity.pasteboard.clearContents()
            delegate.perform(.paste, globally: true)
            let pasted = ProductIdentity.pasteboard.string(forType: .string) ?? ""
            check(kept.count == 2 && kept.allSatisfy { pasted.contains($0.text) } && window.contentView == nil,
                  "窗口收起时全局粘贴用保留的选择，不开窗")
            // Registration domain: this process only, never saved. Keeps the window the action opens off the screen.
            UserDefaults.standard.register(defaults: ["lane_quiet": true])
            delegate.perform(.delete, globally: true); settle()
            UserDefaults.standard.register(defaults: ["lane_quiet": false])
            let left = Set(try store.list().map(\.id))
            check(left.isDisjoint(with: kept.map(\.id)) && left.contains(newest) && model.undoOffer?.count == 2,
                  "窗口收起时全局删除删的是保留的选择，最新一条不动，可撤销")
            let rest = try store.item(id: newest)!
            model.changeDraft(rest) { $0.title = "Quit draft" }
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            let relaunched = try AppModel(home: store.home, settings: AppSettings.shared)
            check(relaunched.drafts[newest]?.title == "Quit draft", "开着窗口直接退出，重启后草稿还在")
            check(!window.isVisible && !app.isActive, "合成按键只进离屏窗口，应用未激活")
            delegate.shortcuts.suspend()
        } catch { check(false, String(describing: error)) }
        return failed ? 1 : 0
    }

    static func run() -> [(Bool, String)] {
        var results: [(Bool, String)] = []
        func check(_ value: Bool, _ name: String) { results.append((value, name)) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-navigation-\(UUID().uuidString)")
        let suite = "clip-navigation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        do {
            let model = try AppModel(home: root, settings: AppSettings(defaults: defaults))
            for i in 0..<8 { _ = try model.store.ingest(Capture(kind: .text, text: "navigation \(i)", appName: "Test", appBundle: "test")) }
            model.reload(); model.gridColumns = 3
            let ids = model.items.map(\.id)
            let responder = GridKeyboard.Responder()
            responder.onKey = { model.navigate(code: $0.keyCode, modifiers: $0.modifierFlags) }
            func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
                responder.keyDown(with: event)
            }
            key(125); check(model.selection == [ids[0]], "网格原生 responder：首次方向键选中第一条")
            key(124); key(125); check(model.selection == [ids[4]], "右移一格、下移一行遵循三列布局")
            key(125, .shift); check(model.selection == Set(ids[4...7]), "Shift 下移扩选至不完整末行")
            key(126, .shift); check(model.selection == [ids[4]], "Shift 反向移动收缩选择")
            key(115); key(123); check(model.selection == [ids[0]], "Home 和左边界不越界")
            key(119); key(125); check(model.selection == [ids[7]], "End 和底边界不越界")
            check(!model.navigate(code: 123, modifiers: [.command]), "带命令修饰键的系统编辑动作不被网格截获")
            key(53); check(model.selection.isEmpty, "Esc 清除网格选择")
            model.click(ids[2], modifiers: [])
            model.changeDraft(model.items[2]) { $0.text = "unsaved"; $0.title = "draft" }
            model.suspendInterface()
            check(model.items.map(\.id) == [ids[2]] && model.drafts[ids[2]]?.text == "unsaved", "隐藏界面只保留所选记录与未保存草稿")
            let relaunched = try AppModel(home: root, settings: model.settings)
            check(relaunched.drafts[ids[2]]?.text == "unsaved" && relaunched.drafts[ids[2]]?.title == "draft",
                  "收起后退出再启动，未保存草稿还在")
            _ = try model.store.ingest(Capture(kind: .text, text: "background capture", appName: "Test", appBundle: "test"))
            model.reload()
            check(model.items.count == 1, "后台数据变化不重建整页界面数据")
            model.resumeInterface()
            check(model.items.count == 9 && model.selection == [ids[2]], "恢复界面读取新记录并保留选择")
            for i in 0...model.pageSize {
                _ = try model.store.ingest(Capture(kind: .text, text: "page fixture \(i)", appName: "Test \(i)", appBundle: "test.\(i)"))
            }
            model.reload()
            model.selectOnOpen()
            let afterSave = try AppModel(home: root, settings: model.settings)
            check(model.drafts.isEmpty && afterSave.drafts.isEmpty, "草稿保存后，下次启动不再恢复旧稿")
            let first = model.items[0]
            _ = model.gridKey(124, [.option], window: nil)
            let next = model.items[0]
            model.click(next.id, modifiers: [.command])
            check(model.page == 1 && model.selection == [first.id, next.id]
                  && model.items.count <= model.pageSize && model.selectedItems.map(\.id) == [first.id, next.id], "⌥→ 翻页保留选择，跨页选中按显示顺序取出")
            check(model.appCounts.count > 12, "来源列表数据包含第 13 个之后的应用")
            model.selectForContextMenu(next.id)
            check(model.selection.count == 2, "右键选中项保留跨页多选")
            let other = model.items[1]
            model.selectForContextMenu(other.id)
            check(model.selection == [other.id], "右键未选项先改为单选")
            let field = NSSearchField(), typing = GridSearch.Coordinator(model: model), beforeTyping = model.items.map(\.id)
            field.stringValue = "navigation 7"
            typing.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            check(model.search == "navigation 7" && model.items.map(\.id) == beforeTyping, "搜索框打字先不查，字已记下")
            let deadline = Date(timeIntervalSinceNow: 5)
            while model.items.map(\.text) != ["navigation 7"], Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
            check(model.items.map(\.text) == ["navigation 7"] && model.total == 1, "停顿后按搜索框里的字查出结果")
            field.stringValue = "navigation 6"
            typing.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            typing.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
            check(model.items.map(\.text) == ["navigation 6"], "离开搜索框时没查的马上查")
            model.search = ""
            func bitmap(_ width: Int, _ height: Int) -> Data {
                NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                    .representation(using: .png, properties: [:])!
            }
            // 10 张卡片约 10 MB，加一张 1600 像素大图约 10 MB：大图不能把卡片的缩略图挤掉。
            var pictures: [ClipItem] = []
            for i in 0..<10 {
                pictures.append(try model.store.ingest(Capture(kind: .image, text: "图片", imagePNG: bitmap(512, 500 + i), width: 512, height: 500 + i, appName: "Test", appBundle: "test")))
            }
            let big = try model.store.ingest(Capture(kind: .image, text: "图片", imagePNG: bitmap(1600, 1600), width: 1600, height: 1600, appName: "Test", appBundle: "test"))
            let cards = pictures.map { model.thumbnail($0) }, large = model.thumbnail(big, maxPixels: 1600)
            check(large != nil && zip(pictures, cards).allSatisfy { $1 != nil && model.thumbnail($0) === $1 }
                  && model.thumbnail(big, maxPixels: 1600) === large, "右栏大图不挤掉卡片缩略图，重绘都命中缓存")
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1200,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let url = root.appendingPathComponent("large.png")
            try rep.representation(using: .png, properties: [:])!.write(to: url)
            let thumb = AppModel.downsample(url, maxPixels: 512)
            check(thumb?.size == NSSize(width: 512, height: 256), "2400×1200 原图按 512×256 解码，保留比例")
            check(NSBitmapImageRep(data: try Data(contentsOf: url))?.pixelsWide == 2400, "预览缩小不改变原图")
        } catch { check(false, "键盘/内存回归失败：\(error)") }
        return results
    }
}
