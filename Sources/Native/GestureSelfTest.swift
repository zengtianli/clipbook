import AppKit

/// 照苹果的直觉来（本人 2026-11-27 定，五件都按推荐）：空格快速查看、⌫ / ⌘⌫ 直接删且能撤、⌘A / ⌘Z / ⌘Y 归网格、
/// 回车贴到前一个 App、拖出去与复制同一份、拖进来与复制同一个判断、照片里复制的图卡片上显示图。
/// 驱动的都是生产函数（`AppModel.gridKey`、`GridKeyboard.Responder` 的菜单动作、`Paster.objects`、`PasteboardWatcher.capture`、
/// `ClipStore` 的废纸篓）。不弹快速查看面板（没有窗口时 `toggle` 不开）、不碰系统剪贴板、不合成 ⌘V：
/// 回车 → 粘贴那一段在隔离的 `--ui-self-test` 里核（那里的剪贴板是演示用的）。
enum GestureSelfTest {
    @MainActor static func run() -> [(Bool, String)] {
        var results: [(Bool, String)] = []
        func check(_ value: Bool, _ name: String) { results.append((value, name)) }
        let kinds: [ClipItem.Kind] = [.image, .file, .link, .code, .text, .color]
        check(kinds.map { $0.groupTone } == [.violet, .teal, .blue, .orange, nil, nil], "卡片与侧栏 · 四种类型配色，文字和颜色保持原底")
        for (name, ok) in QuickPreview.selfTest().sorted(by: { $0.key < $1.key }) { check(ok, "共享快速查看模块 · \(name)") }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-gesture-\(UUID().uuidString)")
        let suite = "clip-navigation-gesture-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite); QuickPreview.clearScratch() }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let model = try AppModel(home: root.appendingPathComponent("home"), settings: AppSettings(defaults: defaults))
            let store = model.store
            func png(_ w: Int, _ h: Int) -> Data { AcceptanceReport.png(w, h, .systemTeal) }
            let picture = root.appendingPathComponent("IMG_6156.png"), note = root.appendingPathComponent("说明.txt")
            try png(9, 4).write(to: picture); try Data("x".utf8).write(to: note)
            let image = try store.ingest(ClipRules.imageCapture(png(7, 5), appName: "WeChat", appBundle: "com.tencent.xinWeChat")!, at: Date(timeIntervalSince1970: 1_700_000_001))
            let text = try store.ingest(Capture(kind: .text, text: "第一行 <b>不是标签</b>\n第二行", appName: "Notes", appBundle: "n"), at: Date(timeIntervalSince1970: 1_700_000_002))
            let link = try store.ingest(Capture(kind: .link, text: "https://talent.example/", appName: "Dia", appBundle: "d",
                                                extra: "浙江省专业技术人才管理服务平台"), at: Date(timeIntervalSince1970: 1_700_000_003))
            let photo = try store.ingest(Capture(kind: .file, text: picture.path, appName: "Photos", appBundle: "com.apple.Photos"), at: Date(timeIntervalSince1970: 1_700_000_004))
            let gone = try store.ingest(Capture(kind: .file, text: root.appendingPathComponent("不在了.pdf").path, appName: "Finder", appBundle: "com.apple.finder"), at: Date(timeIntervalSince1970: 1_700_000_005))
            let color = try store.ingest(Capture(kind: .color, text: "#2E6F5E", appName: "Figma", appBundle: "f"), at: Date(timeIntervalSince1970: 1_700_000_006))
            let code = try store.ingest(Capture(kind: .code, text: "let x = 1", appName: "Xcode", appBundle: "x"), at: Date(timeIntervalSince1970: 1_700_000_007))
            model.reload(); model.gridColumns = 3

            // 空格：快速查看里各是什么
            func preview(_ id: Int64) -> [QuickPreview.Item] { model.selection = [id]; model.keyboardID = id; return model.previewItems() }
            let pImage = preview(image.id), pText = preview(text.id), pLink = preview(link.id), pPhoto = preview(photo.id)
            let pGone = preview(gone.id), pColor = preview(color.id), pCode = preview(code.id)
            func page(_ items: [QuickPreview.Item]) -> String { items.first.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) } ?? "" }
            check(pImage.count == 1 && pImage[0].url == store.blobURL(image) && pImage[0].previewItemTitle == "图片 7×5", "空格 · 图片：库里的原图，标题是卡片上的名字")
            check(page(pText).contains("&lt;b&gt;不是标签") && page(pText).contains("20px") && pText[0].url.pathExtension == "html", "空格 · 文字：大字全文，照原样转义")
            check(page(pLink).contains("浙江省专业技术人才管理服务平台") && page(pLink).contains("https://talent.example/") && !page(pLink).contains("<iframe"),
                  "空格 · 链接：页面标题和地址，不加载网页")
            check(pPhoto.count == 1 && pPhoto[0].url.path == picture.path, "空格 · 图片文件（照片里复制的）：看原片本身")
            check(pGone.count == 1 && page(pGone).contains("不在了.pdf"), "空格 · 文件已经不在：说它不在了")
            check(page(pColor).contains("#2E6F5E") && page(pColor).contains("class=\"sw\""), "空格 · 颜色：一块色")
            check(page(pCode).contains("ui-monospace") && page(pCode).contains("let x = 1"), "空格 · 代码：等宽全文")
            model.selection = [image.id, text.id]; model.keyboardID = text.id
            let pMany = model.previewItems()
            check(pMany.count == 2, "空格 · 选了几条就看几条（显示顺序）")
            check(model.gridKey(49, [], window: nil) && !QuickPreview.shared.isVisible, "空格交给快速查看；没有窗口时不弹面板（自检不上屏）")

            // ④ 照片里复制的图：卡片上显示图；不是图片、文件不在的不显示
            check(model.fileThumbnail(photo) != nil && model.imageFile(photo)?.path == picture.path, "照片里复制的图片文件：卡片缩略图")
            let noteItem = try store.ingest(Capture(kind: .file, text: note.path, appName: "Finder", appBundle: "com.apple.finder"))
            check(model.fileThumbnail(noteItem) == nil && model.fileThumbnail(gone) == nil, "非图片文件、已不在的文件：仍显示文件名")
            model.reload()

            // ⌫ / ⌘⌫ / 前删：直接删、进废纸篓、底部说删了几条；撤销回原 id、原位置
            let before = try store.count()
            model.selection = [text.id, link.id]
            check(try model.gridKey(51, [], window: nil) && (try store.count()) == before - 2 && (try store.item(id: text.id)) == nil
                  && (try store.trash().map(\.item.id)).sorted() == [text.id, link.id].sorted() && model.undoOffer?.count == 2 && model.selection.isEmpty,
                  "⌫：不弹框，两条进废纸篓，底部「已删除 2 条」")
            check(try model.canGridCommand(.undo) && model.undoLast() && (try store.count()) == before && (try store.item(id: text.id))?.createdAt == text.createdAt
                  && model.selection == [text.id, link.id] && (try store.trash()).isEmpty && model.undoOffer == nil,
                  "撤销：回到原 id、原时间，重新选中")
            model.selection = [color.id]
            check(try model.gridKey(51, [.command], window: nil) && (try store.item(id: color.id)) == nil, "⌘⌫ 也删")
            let firstOffer = model.undoOffer
            model.selection = [code.id]
            check(try model.gridKey(117, [], window: nil) && (try store.item(id: code.id)) == nil, "向前删除键也删")
            check(firstOffer?.count == 1 && model.undoOffer?.count == 1 && firstOffer != model.undoOffer, "连着两次各删一条：两次的「撤销」提示不相等，前一次的定时器收不掉后一次的")
            model.selection = [image.id]
            check(try !model.gridKey(51, [.option], window: nil) && (try store.item(id: image.id)) != nil, "⌥⌫ 不删（不是删除记录的键）")

            // ⌘A / ⌘Z / ⌘Y：经 GridKeyboard.Responder 的菜单动作（文本框有焦点时这些归文本框）
            let responder = GridKeyboard.Responder()
            responder.onCommand = { model.gridCommand($0, window: $1) }
            responder.canCommand = { model.canGridCommand($0) }
            func menuItem(_ action: Selector) -> NSMenuItem { NSMenuItem(title: "", action: action, keyEquivalent: "") }
            responder.undo(nil); responder.undo(nil)
            check(try (try store.item(id: code.id)) != nil && (try store.item(id: color.id)) != nil && !responder.validateMenuItem(menuItem(#selector(GridKeyboard.Responder.undo(_:)))),
                  "⌘Z 两次：按顺序撤回后删的、先删的；撤完了菜单变灰")
            model.reload()
            model.selection = []
            check(!responder.validateMenuItem(menuItem(#selector(GridKeyboard.Responder.toggleQuickLook(_:)))), "没选东西时「快速查看」菜单变灰")
            responder.selectAll(nil)
            check(try model.selection == Set(model.items.map(\.id)) && model.selection.count == (try store.count()), "⌘A：全选本页")
            check(responder.validateMenuItem(menuItem(#selector(GridKeyboard.Responder.toggleQuickLook(_:)))), "有选择时「快速查看」菜单可用")

            // 置顶、加入收藏夹也能撤
            let target = try store.item(id: text.id)!
            model.togglePin(target)
            check(try (try store.item(id: text.id))?.pinned == true && model.undoLast() && (try store.item(id: text.id))?.pinned == false, "置顶能撤")
            let folder = try store.createCollection(name: "工作"); model.reload()
            model.add([text.id], to: folder.id)
            check(try (try store.collectionIDs(of: text.id)) == [folder.id] && model.undoLast() && (try store.collectionIDs(of: text.id)).isEmpty, "加入收藏夹能撤")

            // 不是 JSON 的点「JSON 格式化」：说清楚，不写库（富文本不降级）、不进撤销栈
            let richNote = try store.ingest(Capture(kind: .richText, text: "不是 JSON", rtf: Data("{\\rtf1 x}".utf8), appName: "Notes", appBundle: "n"))
            let steps = model.undoSteps.count
            model.apply(.json, to: richNote)
            check(try (try store.item(id: richNote.id)) == richNote && model.notice == "不是有效的 JSON，内容没有改动" && model.undoSteps.count == steps, "非 JSON 点「JSON 格式化」：记录不变，提示不是有效的 JSON")
            try store.delete(richNote.id)

            let mergeIDs = [text.id, link.id]
            let beforeMerge = try store.count()
            model.merge(mergeIDs)
            let mergedID = model.selection.first ?? -1
            check(try (try store.count()) == beforeMerge + 1 && model.undoLast()
                  && (try store.item(id: mergedID)) == nil && model.selection == Set(mergeIDs), "撤销合并只移除新结果，重新选中原记录")
            let existingMerge = try store.merge(mergeIDs)
            let undoCount = model.undoSteps.count
            model.merge(mergeIDs)
            check(model.selection == [existingMerge.id] && model.undoSteps.count == undoCount, "合并命中既有结果，保留它且不加入撤销栈")

            let original = try store.ingest(Capture(kind: .text, text: "切换前的正文", appName: "Test", appBundle: "test"))
            model.reload()
            model.click(original.id, modifiers: [])
            model.changeDraft(original) { $0.text = "新的自动保存内容"; $0.title = "草稿标题" }
            model.click(link.id, modifiers: [])
            check(try (try store.item(id: original.id))?.text == "新的自动保存内容" && (try store.item(id: original.id))?.title == "草稿标题"
                  && model.drafts[original.id] == nil, "换卡时自动保存纯文本和标题")
            let edited = try store.item(id: original.id)!
            model.click(edited.id, modifiers: [])
            model.changeDraft(edited) { $0.text = link.text }
            model.click(link.id, modifiers: [])
            check(try (try store.item(id: link.id)) != nil && model.drafts[edited.id]?.text == link.text, "自动保存遇到重复内容时保留草稿和既有记录")
            let rich = try store.ingest(Capture(kind: .richText, text: "不能静默丢样式", rtf: Data("{\\rtf1 example}".utf8),
                                               appName: "Test", appBundle: "test"))
            model.click(rich.id, modifiers: [])
            model.changeDraft(rich) { $0.text = "暂存的富文本"; $0.rich = true }
            model.click(link.id, modifiers: [])
            check(try (try store.item(id: rich.id))?.kind == .richText && model.drafts[rich.id]?.text == "暂存的富文本",
                  "换卡保留富文本草稿，库中原样式不变")

            // 右栏有没保存的修改时：转换、另存、清空、删除，以及只改标题
            func editing(_ capture: Capture) throws -> ClipItem {
                let it = try store.ingest(capture)
                model.reload(); model.click(it.id, modifiers: [])
                return it
            }
            func words(_ text: String) -> Capture { Capture(kind: .text, text: text, appName: "Test", appBundle: "test") }
            let board = NSPasteboard(name: .init("clip-gesture-\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            let transformed = try editing(words("alpha body"))
            model.changeDraft(transformed) { $0.text = "alpha edited"; $0.title = "转换时的标题" }
            model.apply(.upper, to: transformed, pasteboard: board)
            let afterTransform = try store.item(id: transformed.id)
            check(afterTransform?.text == "ALPHA EDITED" && afterTransform?.title == "转换时的标题"
                  && board.string(forType: .string) == "ALPHA EDITED" && model.drafts[transformed.id] == nil,
                  "转换的是眼前没保存的正文，标题一并保存，草稿清掉")
            let undone = model.undoLast(), afterUndo = try store.item(id: transformed.id)
            check(undone && afterUndo?.text == "alpha body" && afterUndo?.title == "" && model.drafts[transformed.id]?.text == "alpha edited"
                  && model.drafts[transformed.id]?.title == "转换时的标题", "撤销转换：库里回到转换前，没保存的修改回到编辑框")

            let kept = try editing(words("另存前的原文"))
            model.changeDraft(kept) { $0.text = "另存出来的正文"; $0.title = "另存的标题" }
            model.saveAsNew(from: kept)
            let savedID = model.selection.first ?? -1
            let saved = try store.item(id: savedID)
            check(savedID != kept.id && saved?.text == "另存出来的正文" && saved?.title == "另存的标题"
                  && model.drafts[kept.id] == nil && model.notice == "已另存为新条目", "另存带上改过的标题，原条目不再挂草稿")
            try store.updateText(savedID, text: "另存后又改了")
            model.click(kept.id, modifiers: []); model.click(link.id, modifiers: [])
            check(try store.item(id: kept.id)?.text == "另存前的原文", "另存后改了新条目，再经过原条目，原文不变")
            model.click(kept.id, modifiers: [])
            model.changeDraft(kept) { $0.title = "只改了标题" }
            let beforeSame = try store.count()
            model.saveAsNew(from: kept)
            check(try store.count() == beforeSame && model.notice == "已有相同记录" && model.drafts[kept.id]?.title == "只改了标题",
                  "只改标题点另存：没有新记录就不说另存了")

            let full = try editing(words("不能被清空的正文"))
            model.changeDraft(full) { $0.text = " \n" }
            model.click(link.id, modifiers: [])
            check(try store.item(id: full.id)?.text == full.text && model.drafts[full.id]?.text == " \n"
                  && model.notice?.contains("正文不能为空") == true && !model.saveDraft(for: full.id), "清空正文后换卡或保存：不写空内容，草稿留着")

            let removed = try editing(words("带草稿删掉的正文"))
            model.changeDraft(removed) { $0.text = "删之前改的" }
            model.notice = nil
            model.delete([removed.id])
            check(model.notice == nil && model.undoLast() && model.drafts[removed.id]?.text == "删之前改的", "删掉带草稿的记录不报保存失败，撤销后草稿还在")

            let named = try editing(ClipRules.imageCapture(png(9, 4), appName: "CleanShot", appBundle: "c")!)
            model.changeDraft(named) { $0.title = "截图的名字" }
            model.click(link.id, modifiers: [])
            let styled = try editing(Capture(kind: .richText, text: "只改标题的富文本", rtf: Data("{\\rtf1 title}".utf8), appName: "Test", appBundle: "test"))
            model.changeDraft(styled) { $0.title = "富文本的名字" }
            model.click(link.id, modifiers: [])
            let afterStyled = try store.item(id: styled.id)
            check(try store.item(id: named.id)?.title == "截图的名字" && model.drafts[named.id] == nil
                  && afterStyled?.title == "富文本的名字" && afterStyled?.kind == .richText, "图片和富文本只改标题，换卡时自动保存")

            // 废纸篓：收藏夹跟着回来；删后又复制同样内容的并进那一条；启动时清空，文件没人用了才删
            try store.add([text.id], to: folder.id); try store.setPinned(text.id, true)
            try store.moveToTrash([text.id])
            check(try (try store.trash(ids: [text.id])).first?.collections == [folder.id], "废纸篓记着收藏夹")
            let again = try store.ingest(Capture(kind: .text, text: target.text, appName: "Notes", appBundle: "n"))
            let merged = try store.restoreFromTrash([text.id])
            check(try merged == [again.id] && (try store.item(id: again.id))?.pinned == true && (try store.collectionIDs(of: again.id)) == [folder.id]
                  && (try store.trash()).isEmpty, "删后又复制了同样内容：撤销并进那一条（置顶、收藏夹跟过去）")
            let blob = store.blobURL(image)!
            try store.moveToTrash([image.id])
            check(FileManager.default.fileExists(atPath: blob.path), "删了以后原图还在（能撤）")
            check(try (try store.purgeTrash()) == 1 && !FileManager.default.fileExists(atPath: blob.path) && (try store.trash()).isEmpty, "启动时清空废纸篓，原图这时才删")

            // 拖出去：和复制同一份；图片另带一个有名字的文件
            let shot = try store.ingest(ClipRules.imageCapture(png(6, 3), appName: "CleanShot", appBundle: "c")!)
            let dragImage = Paster.objects([shot], store: store, forDrag: true)?.first as? NSPasteboardItem
            let dragURL = dragImage?.string(forType: .fileURL).flatMap(URL.init(string:))
            check(dragImage?.data(forType: .png) == png(6, 3) && dragURL?.lastPathComponent == "图片 6×3.png"
                  && dragURL.map { FileManager.default.fileExists(atPath: $0.path) } == true, "拖出去 · 图片：原图，另带“图片 6×3.png”文件（拖进访达是图片文件）")
            let copyImage = Paster.objects([shot], store: store)?.first as? NSPasteboardItem
            check(copyImage?.data(forType: .png) == png(6, 3) && copyImage?.string(forType: .fileURL) == nil, "复制 · 图片：只有原图（不多出文件）")
            let linkItem = try store.item(id: link.id)!
            let dragLink = Paster.objects([linkItem], store: store, forDrag: true)?.first as? NSPasteboardItem
            check(dragLink?.string(forType: .string) == "https://talent.example/" && dragLink?.string(forType: .URL) == "https://talent.example/", "拖出去 · 链接：文字和网址")
            check((Paster.objects([photo], store: store, forDrag: true)?.first as? NSURL)?.path == picture.path, "拖出去 · 文件：文件本身")
            let many = Paster.objects([try store.item(id: again.id)!, linkItem, photo], store: store, forDrag: true) ?? []
            check(many.count == 2 && (many[0] as? NSPasteboardItem)?.string(forType: .string) == target.text + "\n\n" + linkItem.text && many[1] is NSURL,
                  "拖出去 · 几条一起：文字并成一段、文件是文件（与复制相同）")
            Paster.objects([], store: store).map { _ in check(false, "空选择不该有东西可拖") }
            try? FileManager.default.removeItem(at: Paster.dragDirectory)

            // 拖进来：和复制同一个判断（PasteboardWatcher.capture → extract）
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("clip-gesture-drop-\(UUID().uuidString).png")
            try png(5, 5).write(to: temp); defer { try? FileManager.default.removeItem(at: temp) }
            check(PasteboardWatcher.capture(fileURLs: [temp], appName: "WeChat", appBundle: "com.tencent.xinWeChat")?.kind == .image,
                  "拖进来 · App 临时目录里的一张图：记成图片（与复制相同）")
            check(PasteboardWatcher.capture(fileURLs: [picture, note], appName: "Finder", appBundle: "com.apple.finder")?.text == picture.path + "\n" + note.path,
                  "拖进来 · 几个文件：一条文件记录")
            check(PasteboardWatcher.capture(text: "https://example.com/a", appName: "Dia", appBundle: "d")?.kind == .link
                  && PasteboardWatcher.capture(text: "   ", appName: "Dia", appBundle: "d") == nil, "拖进来 · 文字：照常识别类型，空白不记")
            let dropped = model.ingestDropped(text: "拖进来的一段字：竹口溪 30m 洪水模型")
            check(dropped?.kind == .text && model.selection == [dropped!.id] && model.items.first(where: { !$0.pinned })?.id == dropped?.id, "拖进来 · 记一条并选中它，排在最前")
            model.draggedIDs = [link.id]
            check(try model.addDraggedItems(to: folder.id) && (try store.collectionIDs(of: link.id)).contains(folder.id) && model.undoLast(),
                  "卡片拖到收藏夹后加入所拖记录并可撤销")
            check(!ClipDrop.accepts(model), "从自己卡片拖出去又落回网格：不算拖进来")
            model.draggedIDs = []
            check(ClipDrop.accepts(model), "别处拖来的：接")
        } catch { check(false, "手势自检异常：\(error)") }
        return results
    }
}
