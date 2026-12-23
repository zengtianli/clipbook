import AppKit
import ApplicationServices

/// 把一条记录写回剪贴板；「粘贴」按钮再把用户原来的 app 拉回前台并补一下 ⌘V（需辅助功能授权）。
enum Paster {
    /// nspasteboard.org source marker. Every write by Clip (window or `clip copy`) carries it, so another
    /// clipboard manager attributes the copy to Clip, and a running Clip watcher skips a write made by a
    /// different Clip process (the CLI), which `suppressedChangeCount` cannot see.
    static let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")
    static let sourceID = "cyou.tianli.clipbook"

    /// `writeObjects` is not atomic for other processes: they see the types appear one by one, in the order they
    /// were added to the item. So the marker must be the first type of the first item; added after the content, a
    /// watcher in another process could read the content without it and record the write as an external copy.
    private static func commit(_ objects: [NSPasteboardWriting], to pb: NSPasteboard) -> Int {
        let head = NSPasteboardItem()
        head.setString(sourceID, forType: sourceType)
        if let entry = objects.first as? NSPasteboardItem {
            for type in entry.types {
                if let data = entry.data(forType: type) { head.setData(data, forType: type) }
            }
        } else if let url = (objects.first as? NSURL)?.absoluteString {
            head.setString(url, forType: .fileURL)
        } else { return -1 }
        pb.clearContents()
        guard pb.writeObjects([head as NSPasteboardWriting] + objects.dropFirst()) else { return -1 }
        return pb.changeCount
    }

    /// 写剪贴板。返回写完后的 changeCount，Watcher 用它跳过自己这次写入。
    /// 内容先备齐再清空：原文件读不到就返回 -1，剪贴板里原有的东西不动。
    @discardableResult
    static func write(_ item: ClipItem, store: ClipStore, pasteboard pb: NSPasteboard = .general) -> Int {
        let entry = NSPasteboardItem()
        switch item.kind {
        case .text, .link, .code, .color:
            entry.setString(item.text, forType: .string)
        case .richText:
            if let url = store.rtfURL(item), let rtf = try? Data(contentsOf: url) {
                entry.setData(rtf, forType: .rtf)
            }
            entry.setString(item.text, forType: .string)
        case .file:
            return commit(item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }, to: pb)
        case .image:
            guard let url = store.blobURL(item), let data = try? Data(contentsOf: url) else { return -1 }
            entry.setData(data, forType: .png)
        }
        return commit([entry], to: pb)
    }

    /// Preserve display order. Text selections paste as one block; file/image payloads
    /// remain native pasteboard objects instead of being reduced to labels.
    @discardableResult
    static func write(_ items: [ClipItem], store: ClipStore, pasteboard pb: NSPasteboard = .general) -> Int {
        guard !items.isEmpty else { return -1 }
        if items.count == 1 { return write(items[0], store: store, pasteboard: pb) }
        guard let objects = objects(items, store: store) else { return -1 }
        return commit(objects, to: pb)
    }

    /// 复制和拖出去给的是同一份东西（本人 2026-11-27 定）：几条文字并成一段，文件是文件本身，图片是原图。
    /// `forDrag` 时图片另带一个临时文件（名字是卡片上的标题），拖进访达是一张图片文件、拖进微信是图；单条文字也是一个对象。
    static func objects(_ items: [ClipItem], store: ClipStore, forDrag: Bool = false) -> [NSPasteboardWriting]? {
        guard !items.isEmpty else { return nil }
        if items.count == 1, let one = single(items[0], store: store, forDrag: forDrag) { return one }
        let text = items.filter { $0.kind != .file && $0.kind != .image }.map(\.text).joined(separator: "\n\n")
        var objects: [NSPasteboardWriting] = []
        var wroteText = false
        for item in items {
            switch item.kind {
            case .file:
                objects += item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            case .image:
                guard let entry = image(item, store: store, forDrag: forDrag) else { return nil }
                objects.append(entry)
            default:
                if !wroteText {
                    let entry = NSPasteboardItem(); entry.setString(text, forType: .string)
                    objects.append(entry); wroteText = true
                }
            }
        }
        return objects.isEmpty ? nil : objects
    }

    private static func single(_ item: ClipItem, store: ClipStore, forDrag: Bool) -> [NSPasteboardWriting]? {
        switch item.kind {
        case .file:
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            return urls.isEmpty ? nil : urls
        case .image:
            return image(item, store: store, forDrag: forDrag).map { [$0] }
        case .richText:
            let entry = NSPasteboardItem()
            if let url = store.rtfURL(item), let rtf = try? Data(contentsOf: url) { entry.setData(rtf, forType: .rtf) }
            entry.setString(item.text, forType: .string)
            return [entry]
        case .link:
            let entry = NSPasteboardItem()
            let url = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.setString(url, forType: .string)
            if URL(string: url)?.scheme != nil { entry.setString(url, forType: .URL) }
            return [entry]
        case .text, .code, .color:
            let entry = NSPasteboardItem(); entry.setString(item.text, forType: .string)
            return [entry]
        }
    }

    private static func image(_ item: ClipItem, store: ClipStore, forDrag: Bool) -> NSPasteboardItem? {
        guard let url = store.blobURL(item), let data = try? Data(contentsOf: url) else { return nil }
        let entry = NSPasteboardItem()
        entry.setData(data, forType: .png)
        if forDrag, let file = dragFile(item, data: data) { entry.setString(file.absoluteString, forType: .fileURL) }
        return entry
    }

    static let dragDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("cyou.tianli.clipbook-drag-\(UUID().uuidString)", isDirectory: true)

    /// 拖出去的图片落成一个有名字的文件（“图片 506×296.png”，有标题用标题），放在每条自己的临时目录里，同名不打架。
    static func dragFile(_ item: ClipItem, data: Data) -> URL? {
        let dir = dragDirectory.appendingPathComponent(String(item.id), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = item.displayTitle.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent(String(base.prefix(80)) + ".png")
        return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
    }

    static var accessibilityTrusted: Bool {
        #if APP_STORE
        AXIsProcessTrusted() || CGPreflightPostEventAccess()
        #else
        AXIsProcessTrusted()
        #endif
    }

    static func promptAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// 模拟 ⌘V。无授权时 CGEvent.post 静默失败，所以先判断再发，不假装成功。
    static func sendCommandV() -> Bool {
        guard accessibilityTrusted else { return false }
        let src = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
