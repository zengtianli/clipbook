import AppKit
import UniformTypeIdentifiers

/// 轮询 NSPasteboard.general.changeCount（macOS 没有剪贴板变更通知，Maccy/Deck/PastePal 都是轮询）。
///
/// 抓取优先级 **文件 > 文本（富文本随带）> 图片**：
///   · Finder 复制文件时同时带文件名文本 → 要文件不要文本；
///   · Word/Excel 复制一段字时同时带 TIFF 渲染图 → 要文本不要图；
///   · 只有纯图片（截图/浏览器拷图）才落图片；
///   · 例外：只给了一个 app 私有目录里的图片文件（微信复制图片）→ 是图片不是文件，见 `standInImage`。
/// 跳过：密码管理器标记的 ConcealedType / TransientType；忽略名单里的 app；自己刚写进去的那一次。
final class PasteboardWatcher {
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let pb: NSPasteboard
    private var lastCount: Int
    /// 别的 App 先 clearContents 再写内容，写入不会再增加 changeCount。轮询落在两步之间时读不到东西，
    /// 所以同一个计数在这个时刻之前继续读；nil = 这个计数已经处理完。
    private var retryUntil: TimeInterval?
    private var announced = false
    /// 计数刚变时的前台 App：内容晚到时来源和忽略名单仍按复制那一刻算。
    private var front: NSRunningApplication?
    static let retryWindow: TimeInterval = 2
    private var timer: Timer?
    private let onCapture: (Capture) -> Void
    private let onCopy: (Int) -> Void
    var suppressedChangeCount: Int = -1
    var paused = false
    /// 忽略的来源 app bundle id
    var ignoredBundles: Set<String> = []
    /// 纯文本模式：不存 RTF
    var plainTextOnly = false

    init(pasteboard: NSPasteboard = .general, onCopy: @escaping (Int) -> Void = { _ in }, onCapture: @escaping (Capture) -> Void) {
        self.pb = pasteboard
        self.lastCount = pasteboard.changeCount
        self.onCapture = onCapture
        self.onCopy = onCopy
    }

    func start(interval: TimeInterval = 0.25) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.1
    }

    func stop() { timer?.invalidate(); timer = nil }

    func poll(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let c = pb.changeCount
        if c != lastCount {
            lastCount = c
            retryUntil = now + Self.retryWindow
            announced = false
            front = NSWorkspace.shared.frontmostApplication
        }
        guard let deadline = retryUntil else { return }
        retryUntil = nil
        let retry = now < deadline ? deadline : nil
        guard !(pb.types ?? []).isEmpty else { retryUntil = retry; return }
        // Written by Clip itself (e.g. `clip copy` from another process): no sound, no re-capture.
        if pb.string(forType: Paster.sourceType) == Paster.sourceID { return }
        // Feedback observes copying, independently of history capture preferences.
        if c != suppressedChangeCount, !announced { announced = true; onCopy(c) }
        guard !paused, c != suppressedChangeCount else { return }
        let bundle = front?.bundleIdentifier ?? ""
        guard !ignoredBundles.contains(bundle) else { return }
        guard let cap = Self.extract(from: pb, appName: front?.localizedName ?? "", appBundle: bundle, plainTextOnly: plainTextOnly) else {
            if Self.awaitingData(pb) { retryUntil = retry }
            return
        }
        onCapture(cap)
    }

    /// 类型已声明、能记的内容还没写进来（`declareTypes` 之后才给数据）。空白文字、解不开的图、密码条目不算，不必再读。
    private static func awaitingData(_ pb: NSPasteboard) -> Bool {
        let types = pb.types ?? []
        if types.contains(concealed) || types.contains(transient) { return false }
        let recordable: [NSPasteboard.PasteboardType] = [.fileURL, .string, .png, .tiff]
        return recordable.allSatisfy { !types.contains($0) || pb.data(forType: $0) == nil }
    }

    /// 纯函数：从任意 pasteboard 抽一条 Capture。SelfTest 用私有 pasteboard 直接驱动**这同一个函数**。
    static func extract(from pb: NSPasteboard, appName: String, appBundle: String, plainTextOnly: Bool = false) -> Capture? {
        let types = Set(pb.types ?? [])
        if types.contains(concealed) || types.contains(transient) { return nil }

        // ① 文件
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            if let image = standInImage(urls, appName: appName, appBundle: appBundle) { return image }
            let text = urls.map(\.path).joined(separator: "\n")
            return Capture(kind: .file, text: text, appName: appName, appBundle: appBundle)
        }
        // ② 文本（富文本随带 RTF）
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !plainTextOnly, let rtf = pb.data(forType: .rtf), !rtf.isEmpty, Classifier.kind(of: s) == .text {
                return Capture(kind: .richText, text: s, rtf: rtf, appName: appName, appBundle: appBundle)
            }
            return Capture(kind: Classifier.kind(of: s), text: s, appName: appName, appBundle: appBundle)
        }
        // ③ 图片
        if types.contains(.png) || types.contains(.tiff) {
            let data = pb.data(forType: .png) ?? pb.data(forType: .tiff)
            guard let data else { return nil }
            return ClipRules.imageCapture(data, appName: appName, appBundle: appBundle)
        }
        return nil
    }

    /// 拖进窗口、`clip add --file` 交来的东西：放到一块私有剪贴板上，交给复制时用的同一个 `extract`
    /// （文件、文字、富文本、图片的判断与复制完全相同），用完即弃，不碰系统剪贴板。
    static func capture(fileURLs: [URL] = [], text: String? = nil, rtf: Data? = nil, image: Data? = nil,
                        appName: String, appBundle: String, plainTextOnly: Bool = false) -> Capture? {
        let pb = NSPasteboard(name: .init("cyou.tianli.clipbook.handover-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        if !fileURLs.isEmpty {
            pb.writeObjects(fileURLs as [NSURL])
        } else {
            let entry = NSPasteboardItem()
            if let text { entry.setString(text, forType: .string) }
            if let rtf { entry.setData(rtf, forType: .rtf) }
            if let image { entry.setData(image, forType: image.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? .png : .tiff) }
            pb.writeObjects([entry])
        }
        return extract(from: pb, appName: appName, appBundle: appBundle, plainTextOnly: plainTextOnly)
    }

    // MARK: - 「复制图片」却只给了一个文件地址

    /// 微信、钉钉、截图工具这类 app 复制图片时，剪贴板里只有一个指向它自己临时目录的图片文件。
    /// 用户复制的是图片不是文件：按图片入库（那个路径过后就失效，文件路径也不进 iCloud 归档）。
    /// 在访达里复制的、放在用户自己目录里的、多个文件、动图、超过 50 MB 的，仍按文件记。
    static func standInImage(_ urls: [URL], appName: String, appBundle: String) -> Capture? {
        guard urls.count == 1, appBundle != "com.apple.finder" else { return nil }
        let url = urls[0].standardizedFileURL
        guard isAppPrivate(path: url.path),
              let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, values.contentType?.conforms(to: .image) == true,
              let size = values.fileSize, size > 0, size <= 50 * 1024 * 1024,
              let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data),
              (rep.value(forProperty: .frameCount) as? Int ?? 1) <= 1 else { return nil }
        return ClipRules.imageCapture(data, appName: appName, appBundle: appBundle)
    }

    /// 路径是不是落在 app 自己的临时地盘里（用户不会在文件管理器里去选它，过后多半会被清掉）：
    /// ~/Library（iCloud 云盘与第三方网盘除外）和临时目录。
    /// 照片图库不算：原片一直在，转存成 PNG 一张要几十 MB，仍按文件记。
    static func isAppPrivate(path: String) -> Bool {
        let parts = (path as NSString).pathComponents
        if parts.count > 4, parts[1] == "Users", parts[3] == "Library" {
            return !["Mobile Documents", "CloudStorage"].contains(parts[4])
        }
        return ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"].contains { path.hasPrefix($0) }
    }
}
