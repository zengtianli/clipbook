import AppKit
import SwiftUI
import os
import Combine
import ImageIO
import UniformTypeIdentifiers

let clipLog = Logger(subsystem: "cyou.tianli.clipbook", category: "model")

enum SidebarSelection: Hashable {
    case all, pinned
    case kind(ClipItem.Kind)
    case app(String)
    case collection(Int64)
}

/// 窗口与菜单共用的状态。所有落盘走 ClipStore；这里只做「查出来给界面」与「按钮→动作」。
@MainActor
final class AppModel: ObservableObject {
    static var shared: AppModel!

    let store: ClipStore
    let settings: AppSettings
    lazy var cloud: MacClipSync = {
        let sync = MacClipSync(model: self)
        cloudIfLoaded = sync
        onCloudLoaded?()
        return sync
    }()
    /// The iCloud archive only once something has opened it; reading this never opens it.
    private(set) var cloudIfLoaded: MacClipSync?
    var onCloudLoaded: (() -> Void)?
    private var settingsSubscriptions: Set<AnyCancellable> = []
    private(set) var watcher: PasteboardWatcher!

    @Published var sidebar: SidebarSelection = .all { didSet { if sidebar != oldValue { resetGrid(); reload() } } }
    @Published var search = "" {
        didSet {
            guard search != oldValue else { return }
            resetGrid(preservingSelection: preserveSearchSelection)
            if typingSearch { searchPending = true } else { reload(counts: false) }
        }
    }
    private var preserveSearchSelection = false
    private var typingSearch = false
    /// 搜索框里的字已经变了、列表还没按它查。
    private var searchPending = false
    private var searchDelay: Task<Void, Never>?
    @Published private(set) var page = 0
    let pageSize = 120

    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var total = 0
    @Published private(set) var totalAll = 0
    @Published var selection: Set<Int64> = [] {
        didSet {
            guard selection != oldValue else { return }
            let saved = detail.map { !selection.contains($0.id) || selection.count != 1
                ? saveDraft(for: $0.id, automatically: true) : false } ?? false
            if saved { reload() } else { refreshDetail() }
            if QuickPreview.shared.isVisible { QuickPreview.shared.refresh() }
        }
    }
    private var anchorID: Int64?
    @Published var keyboardID: Int64?
    var gridColumns = 3
    private(set) var interfaceActive = true
    struct Draft: Codable {
        let original: ClipItem
        var text: String
        var title: String
        var rich = false
    }
    @Published private(set) var drafts: [Int64: Draft] = [:]
    /// 单选时的详情条目（独立查一次，编辑保存后立即刷新）
    @Published private(set) var detail: ClipItem?
    @Published private(set) var detailCollections: Set<Int64> = []
    /// 所选那张图里认出来的字；没有字、还没认过都是空串。
    @Published private(set) var detailImageText = ""
    /// 所选那条富文本的样式（读盘解析一次，不在每次重绘里做）。
    @Published private(set) var detailRichText: NSAttributedString?

    @Published private(set) var pinnedCount = 0
    @Published private(set) var kindCounts: [ClipItem.Kind: Int] = [:]
    @Published private(set) var appCounts: [ClipStore.AppCount] = []
    @Published private(set) var collections: [Collection] = []
    @Published private(set) var collectionCounts: [Int64: Int] = [:]
    @Published private(set) var collectionMap: [Int64: [Int64]] = [:]

    @Published var notice: String?
    /// 刚删了几条：底部那句“已删除 N 条”和「撤销」（本人 2026-11-27 定：⌫ 直接删、能撤）。
    @Published var undoOffer: UndoOffer?
    /// 每次删除各是一条：条数相同也不相等，前一次的定时器才不会收掉后一次的提示。
    struct UndoOffer: Equatable { let id = UUID(); let count: Int }
    /// 窗口里能撤销的几步（删除、置顶、合并、加入收藏夹、转换），⌘Z 和「撤销」按钮从最近一步撤起。
    private(set) var undoSteps: [UndoStep] = []
    struct UndoStep { let title: String; let run: () throws -> Void }
    /// 卡片正被拖出去：拖回 Clip 自己的窗口不算“拖进来”。
    var draggedIDs: Set<Int64> = []
    var draggingOut: Bool { !draggedIDs.isEmpty }
    /// 收起主窗口（粘贴前要先让开）；AppDelegate 建窗口时接上。
    var hideWindowHandler: () -> Void = {}
    private var fileThumbFailed: Set<String> = []
    @Published var importReport: String?
    @Published var importing = false

    /// 打开窗口前的前台 app —— 「粘贴」要把它拉回来
    /// 最近一个在前台的**别的** app —— 用 workspace 通知持续跟踪，不依赖打开窗口那一刻的前台是谁
    /// （用户若先用 AppleScript 激活本 app 再开窗口，那一刻前台已是本 app，会丢）。
    @Published private(set) var previousApp: NSRunningApplication?
    @Published private(set) var accessibilityTrusted = Paster.accessibilityTrusted
    func updateAccessibility() { accessibilityTrusted = Paster.accessibilityTrusted }

    var pasteTarget: String { previousApp?.localizedName ?? String(localized: "前一个 app") }
    var pasteActionTitle: String {
        guard let app = previousApp, !app.isTerminated else { return String(localized: "复制") }
        if accessibilityTrusted { return String(localized: "粘贴到 \(pasteTarget)") }
        #if APP_STORE
        return String(localized: "复制")
        #else
        return String(localized: "复制并切回 \(pasteTarget)")
        #endif
    }

    #if !APP_STORE
    private var imageText: ImageTextIndexer?
    #endif

    private let thumbs = NSCache<NSString, NSImage>()
    /// 右栏大图（1600 像素，一张可到 10 MB）单独放，不把卡片的缩略图挤出 `thumbs`。
    private let largeThumbs = NSCache<NSString, NSImage>()
    private var iconCache: [String: NSImage] = [:]

    init(home: URL = ClipStore.defaultHome(), settings suppliedSettings: AppSettings? = nil) throws {
        let settings = suppliedSettings ?? AppSettings.shared
        self.settings = settings
        thumbs.totalCostLimit = 12 * 1024 * 1024
        thumbs.countLimit = 48
        largeThumbs.countLimit = 2
        store = try ClipStore(home: home)
        watcher = PasteboardWatcher(pasteboard: ProductIdentity.pasteboard, onCopy: { [weak self] count in
            guard let self else { return }
            CopyFeedback.completed(success: true, enabled: self.settings.copySound, changeCount: count)
        }) { [weak self] cap in self?.ingest(cap) }
        applySettings()
        restoreDrafts()
        Publishers.CombineLatest4(settings.$paused, settings.$ignoredBundles, settings.$plainTextOnly, settings.$maxItems)
            .sink { [weak self] paused, ignored, plain, maximum in
                self?.watcher.paused = paused
                self?.watcher.ignoredBundles = Set(ignored)
                self?.watcher.plainTextOnly = plain
                self?.store.maxItems = RecordingLimits.clampMaxItems(maximum)
            }.store(in: &settingsSubscriptions)
        settings.$retentionDays.sink { [weak self] days in self?.store.retentionDays = max(0, days) }
            .store(in: &settingsSubscriptions)
        reload()
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.previousApp = app }
        }
    }

    func applySettings() {
        watcher.paused = settings.paused
        watcher.ignoredBundles = Set(settings.ignoredBundles)
        watcher.plainTextOnly = settings.plainTextOnly
        store.maxItems = RecordingLimits.clampMaxItems(settings.maxItems)
        store.retentionDays = settings.retentionDays
    }

    func startWatching() {
        if ((try? store.adoptStandInImages()) ?? 0) > 0 { reload() }
        #if !APP_STORE
        if !ProductIdentity.backgroundPreview {
            imageText = ImageTextIndexer(store: store) { [weak self] in self?.reload() }
            imageText?.wake(after: 30)   // 登录后先让别的先跑
        }
        #endif
        // 上次运行删掉、没撤销的，这次启动才真删（文件一并清掉）。
        try? store.purgeTrash()
        watcher.start()
    }

    var filter: ClipStore.Filter {
        var f = ClipStore.Filter(text: search)
        switch sidebar {
        case .all: break
        case .pinned: f.pinnedOnly = true
        case .kind(let k): f.kind = k
        case .app(let b): f.appBundle = b
        case .collection(let c): f.collection = c
        }
        return f
    }

    var pageCount: Int { max(1, (total + pageSize - 1) / pageSize) }

    // MARK: - 数据

    private func ingest(_ cap: Capture) {
        do {
            recorded(try store.ingest(cap))
            reload()
        } catch {
            notice = "记录失败：\(error)"
        }
    }

    /// 新记下一条之后的事，复制和拖入共用：归档、认图里的字、抓链接标题。
    private func recorded(_ it: ClipItem) {
        archive(it)
        if it.kind == .image { readImages() }
        if it.kind == .link, it.extra.isEmpty, settings.fetchLinkTitles {
            Task { [weak self] in
                guard let title = await LinkTitle.fetch(it.text) else { return }
                try? self?.store.setLinkTitle(it.id, title, url: it.text)
                self?.reload()
            }
        }
    }

    /// iCloud 历史归档开着就把这条加进去；窗口里保存、另存、转换、合并出来的新内容也走这里。
    private func archive(_ it: ClipItem) {
        if ProductIdentity.cloudSupported && AppPreferences.defaults.bool(forKey: "cloudEnabled") { cloud.captured(it) }
    }

    /// `counts: false`：只是换了搜索词或翻页，库没变，左栏的计数不重算。
    func reload(counts: Bool = true) {
        guard interfaceActive else { return }
        searchDelay?.cancel(); searchDelay = nil
        searchPending = false
        do {
            let f = filter
            total = try store.count(f)
            if page >= pageCount { page = pageCount - 1 }
            items = try store.list(f, page: page, pageSize: pageSize)
            if counts {
                totalAll = try store.count()
                pinnedCount = try store.count(.init(pinnedOnly: true))
                kindCounts = try store.kindCounts()
                appCounts = try store.appCounts()
                collections = try store.collections()
                collectionCounts = try store.collectionCounts()
            }
            collectionMap = try store.collectionMap(for: items.map(\.id))
        } catch {
            notice = "读取失败：\(error)"
            items = []
        }
        let available = Set(selectedItems.map(\.id))
        if available != selection { selection = available } else { refreshDetail() }
    }

    private func refreshDetail() {
        guard selection.count == 1, let id = selection.first else { detail = nil; detailCollections = []; detailImageText = ""; detailRichText = nil; return }
        detail = try? store.item(id: id)
        detailCollections = (try? store.collectionIDs(of: id)) ?? []
        detailImageText = detail?.kind == .image ? ((try? store.imageText(of: id)) ?? nil) ?? "" : ""
        detailRichText = detail.flatMap { $0.kind == .richText ? richText($0) : nil }
    }

    func setPage(_ p: Int) {
        let next = min(max(p, 0), pageCount - 1)
        guard page != next else { return }
        page = next
        keyboardID = nil
        reload(counts: false)
    }

    private func resetGrid(preservingSelection: Bool = false) {
        page = 0
        keyboardID = nil
        anchorID = nil
        if !preservingSelection { selection = [] }
    }

    /// 搜索框里打字：字立刻记下（和搜索框保持一致），停顿一下再查；输入法组字没完时不查。
    func typeSearch(_ text: String, composing: Bool) {
        typingSearch = true
        search = text
        typingSearch = false
        searchDelay?.cancel(); searchDelay = nil
        guard searchPending, !composing else { return }
        searchDelay = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            if !Task.isCancelled { self?.flushSearch() }
        }
    }

    /// 要用到搜索结果了（回车、↓、离开搜索框），还没查的马上查。
    func flushSearch() {
        if searchPending { reload(counts: false) }
    }

    func clearSearch() {
        preserveSearchSelection = true
        search = ""
        preserveSearchSelection = false
    }

    func selectFirstResult() {
        if let first = items.first { click(first.id, modifiers: []) }
    }

    /// A newly opened window starts at the first unpinned record in the current filter.
    /// Searching keeps the current result selection, and the explicit Pinned filter keeps its first record.
    func selectOnOpen() {
        guard search.isEmpty else { return }
        var pinned = filter
        pinned.pinnedOnly = true
        let offset = sidebar == .pinned ? 0 : ((try? store.count(pinned)) ?? 0)
        page = min(offset / pageSize, pageCount - 1)
        reload()
        if items.indices.contains(offset % pageSize) { click(items[offset % pageSize].id, modifiers: []) }
        else { selection = []; keyboardID = nil; anchorID = nil }
    }

    func selectForContextMenu(_ id: Int64) {
        if !selection.contains(id) { click(id, modifiers: []) }
    }

    // MARK: - 选择

    func click(_ id: Int64, modifiers: NSEvent.ModifierFlags) {
        keyboardID = id
        if modifiers.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchorID = id
        } else if modifiers.contains(.shift), let a = anchorID,
                  let i = items.firstIndex(where: { $0.id == a }), let j = items.firstIndex(where: { $0.id == id }) {
            selection = Set(items[min(i, j)...max(i, j)].map(\.id))
        } else {
            selection = [id]
            anchorID = id
        }
    }

    func selectAll() { selection.formUnion(items.map(\.id)) }

    /// Only called by the grid's native responder, never by text editors or the sidebar.
    @discardableResult
    func navigate(code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.intersection([.command, .control, .option]).isEmpty else { return false }
        guard [123, 124, 125, 126, 115, 119, 116, 121, 53].contains(code) else { return false }
        if code == 53 {
            if search.isEmpty { selection = []; keyboardID = nil; anchorID = nil } else { clearSearch() }
            return true
        }
        guard !items.isEmpty else { return true }
        let current = items.firstIndex { $0.id == keyboardID } ?? items.firstIndex { selection.contains($0.id) }
        let cols = max(1, gridColumns)
        let delta: Int
        switch code {
        case 123: delta = -1
        case 124: delta = 1
        case 125: delta = cols
        case 126: delta = -cols
        case 116: delta = -cols * 3
        case 121: delta = cols * 3
        default: delta = 0
        }
        let index = code == 115 ? 0 : code == 119 ? items.count - 1 : min(items.count - 1, max(0, (current ?? -delta) + delta))
        if modifiers.contains(.shift), anchorID == nil { anchorID = current.map { items[$0].id } ?? items[index].id }
        click(items[index].id, modifiers: modifiers.contains(.shift) ? [.shift] : [])
        return true
    }

    /// 网格有焦点时的按键（照访达，本人 2026-11-27 定）：空格快速查看、⌫ / ⌘⌫ 删（能撤）、回车贴到前一个 App，
    /// 其余是移动与 Esc（`navigate`）。卡片、网格背景、快速查看面板开着时都走这一个函数；自检也驱动它。
    @discardableResult
    func gridKey(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags, window: NSWindow?) -> Bool {
        let mods = modifiers.intersection([.command, .control, .option, .shift])
        switch code {
        case 123 where mods == [.option], 124 where mods == [.option]:
            setPage(page + (code == 123 ? -1 : 1)); return true
        case 49 where mods.isEmpty:
            toggleQuickLook(window: window); return true
        case 51 where mods.isEmpty || mods == [.command], 117 where mods.isEmpty:
            deleteSelection(); return true
        case 36 where mods.isEmpty, 76 where mods.isEmpty:
            pasteSelection(); return true
        default:
            return navigate(code: code, modifiers: modifiers)
        }
    }

    /// 菜单里交给网格的三件（全选 ⌘A、撤销 ⌘Z、快速查看 ⌘Y）：文本框有焦点时它们照旧归文本框。
    enum GridCommand { case selectAll, undo, quickLook }
    func gridCommand(_ command: GridCommand, window: NSWindow?) {
        switch command {
        case .selectAll: selectAll()
        case .undo: undoLast()
        case .quickLook: toggleQuickLook(window: window)
        }
    }
    func canGridCommand(_ command: GridCommand) -> Bool {
        switch command {
        case .selectAll: return !items.isEmpty
        case .undo: return !undoSteps.isEmpty
        case .quickLook: return !selection.isEmpty
        }
    }

    // MARK: - 快速查看

    /// 所选几条在快速查看里各是什么（显示顺序）：图片是库里的原图，文件是文件本身，富文本是它的 RTF，
    /// 文字和代码是大字全文，链接是标题和地址（回车在浏览器打开，不联网加载），颜色是一块色。
    func previewItems() -> [QuickPreview.Item] { selectedItems.flatMap(previewItems(for:)) }

    func previewItems(for it: ClipItem) -> [QuickPreview.Item] {
        func page(_ data: Data, _ suffix: String = "") -> [QuickPreview.Item] {
            QuickPreview.scratchFile(named: "\(it.id)\(suffix).html", contents: data).map { [QuickPreview.Item($0, title: it.displayTitle)] } ?? []
        }
        switch it.kind {
        case .image:
            guard let url = store.blobURL(it), FileManager.default.fileExists(atPath: url.path) else {
                return page(QuickPreview.cardPage(title: String(localized: "图片文件不见了"), subtitle: it.displayTitle))
            }
            return [QuickPreview.Item(url, title: it.displayTitle)]
        case .file:
            return it.filePaths.enumerated().flatMap { index, path -> [QuickPreview.Item] in
                if FileManager.default.fileExists(atPath: path) { return [QuickPreview.Item(URL(fileURLWithPath: path))] }
                return QuickPreview.scratchFile(named: "\(it.id)-\(index).html", contents: QuickPreview.cardPage(title: String(localized: "这个文件已经不在了"), subtitle: path))
                    .map { [QuickPreview.Item($0, title: path.lastPathComponent)] } ?? []
            }
        case .richText:
            if let url = store.rtfURL(it), FileManager.default.fileExists(atPath: url.path) { return [QuickPreview.Item(url, title: it.displayTitle)] }
            return page(QuickPreview.textPage(it.text))
        case .link:
            let url = it.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return page(QuickPreview.cardPage(title: it.extra.isEmpty ? url : it.extra, subtitle: url, hint: String(localized: "回车在浏览器打开")))
        case .color:
            let value = it.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return page(QuickPreview.cardPage(title: value, subtitle: "", swatch: value))
        case .code:
            return page(QuickPreview.textPage(it.text, monospaced: true))
        case .text:
            return page(QuickPreview.textPage(it.text))
        }
    }

    /// 光标所在那条在快速查看里是第几项。
    private var previewCurrent: Int {
        let list = selectedItems
        guard let id = keyboardID, let at = list.firstIndex(where: { $0.id == id }) else { return 0 }
        return list.prefix(at).reduce(0) { $0 + max(1, $1.kind == .file ? $1.filePaths.count : 1) }
    }

    func toggleQuickLook(window: NSWindow?) {
        guard !selection.isEmpty || QuickPreview.shared.isVisible else { NSSound.beep(); return }
        QuickPreview.shared.toggle(in: window ?? NSApp?.keyWindow, items: { [weak self] in self?.previewItems() ?? [] },
                                   current: { [weak self] in self?.previewCurrent ?? 0 },
                                   onKey: { [weak self] event in self?.previewKey(event) ?? false })
    }

    /// 快速查看开着时的按键：空格、Esc 关；只看一条时方向键换下一条（看几条时由面板自己在这几条里翻）；
    /// 回车在链接上是在浏览器打开，别的是贴到前一个 App；⌫ 删。
    func previewKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch event.keyCode {
        case 49 where mods.isEmpty, 53:
            QuickPreview.shared.close(); return true
        case 123, 124, 125, 126:
            if selection.count > 1 { return false }
            return navigate(code: event.keyCode, modifiers: event.modifierFlags)
        case 36, 76:
            QuickPreview.shared.close()
            if selection.count == 1, let it = selectedItems.first, it.kind == .link,
               let url = URL(string: it.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                NSWorkspace.shared.open(url)
            } else { pasteSelection() }
            return true
        case 51, 117:
            QuickPreview.shared.close(); deleteSelection(); return true
        default:
            return false
        }
    }

    // MARK: - 文件卡片上的图（从「照片」等处复制的图片文件，本人 2026-11-27 定：仍记文件，卡片显示图、空格看原片）

    /// 一条只含一个、还在的图片文件时，它的地址。
    func imageFile(_ item: ClipItem) -> URL? {
        guard item.kind == .file, item.filePaths.count == 1 else { return nil }
        let url = URL(fileURLWithPath: item.filePaths[0])
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func fileThumbnail(_ item: ClipItem, maxPixels: Int = 512) -> NSImage? {
        let key = "f\(item.id)-\(maxPixels)"
        let cache = thumbCache(maxPixels)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard !fileThumbFailed.contains(key), let url = imageFile(item) else { return nil }
        guard let img = Self.downsample(url, maxPixels: maxPixels) else { fileThumbFailed.insert(key); return nil }
        cache.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height) * 4)
        return img
    }

    // MARK: - 拖出去 / 拖进来

    /// 从这张卡片拖出去时带走什么：它在所选里就带走全部所选，否则只带它。和复制同一份（`Paster.objects`）。
    func dragObjects(from id: Int64) -> [NSPasteboardWriting]? {
        let list = selection.contains(id) ? selectedItems : items.filter { $0.id == id }
        let objects = Paster.objects(list, store: store, forDrag: true)
        if objects?.isEmpty == false { draggedIDs = Set(list.map(\.id)) }
        return objects
    }

    @discardableResult
    func addDraggedItems(to collection: Int64) -> Bool {
        guard !draggedIDs.isEmpty else { return false }
        add(draggedIDs, to: collection)
        return true
    }

    /// 拖进窗口的东西记一条（`PasteboardWatcher.capture`：和复制同一个判断）。来源记为拖动时在前台的那个 App。
    @discardableResult
    func ingestDropped(fileURLs: [URL] = [], text: String? = nil, rtf: Data? = nil, image: Data? = nil) -> ClipItem? {
        let front = NSWorkspace.shared.frontmostApplication
        let own = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        guard let cap = PasteboardWatcher.capture(fileURLs: fileURLs, text: text, rtf: rtf, image: image,
                                                  appName: own ? ProductIdentity.name : (front?.localizedName ?? ""),
                                                  appBundle: own ? (Bundle.main.bundleIdentifier ?? "") : (front?.bundleIdentifier ?? ""),
                                                  plainTextOnly: settings.plainTextOnly) else {
            notice = "拖进来的东西认不出来，没有记"; return nil
        }
        do {
            let it = try store.ingest(cap)
            recorded(it)
            reload()
            selection = [it.id]; keyboardID = it.id
            notice = "已记下拖进来的\(L10n.display(it.kind.label))"
            return it
        } catch { notice = "记录失败：\(error)"; return nil }
    }

    func suspendInterface() {
        interfaceActive = false
        // Keep selected records for explicitly configured global actions, and keep draft state.
        items = selectedItems
        persistDrafts()
        thumbs.removeAllObjects()
        largeThumbs.removeAllObjects()
        iconCache.removeAll()
    }

    func resumeInterface() { interfaceActive = true; reload(); readImages() }

    /// 有没认过字的图就认（iCloud 收下来的、`clip add` 加的，打开窗口时补上）。
    func readImages() {
        #if !APP_STORE
        imageText?.wake()
        #endif
    }

    // MARK: - 动作

    var selectedItems: [ClipItem] {
        let visible = items.filter { selection.contains($0.id) }
        let offPage = selection.subtracting(visible.map(\.id)).compactMap { try? store.item(id: $0) }
        return (visible + offPage).sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id > $1.id
        }
    }

    @discardableResult
    func copySelection(pasteboard: NSPasteboard = ProductIdentity.pasteboard) -> Bool {
        copy(selectedItems, to: pasteboard)
    }

    @discardableResult
    func copy(_ item: ClipItem) -> Bool { copy([item], to: ProductIdentity.pasteboard) }

    @discardableResult
    private func copy(_ records: [ClipItem], to pasteboard: NSPasteboard) -> Bool {
        guard !records.isEmpty else { return false }
        let change = Paster.write(records, store: store, pasteboard: pasteboard)
        guard change >= 0 else { notice = "复制失败：无法写入剪贴板或原文件不可读"; return false }
        if pasteboard === NSPasteboard.general { watcher.suppressedChangeCount = change }
        CopyFeedback.completed(success: pasteboard === NSPasteboard.general, enabled: settings.copySound, changeCount: change)
        notice = String(localized: "已复制 \(records.count) 条记录")
        return true
    }

    /// 图里认出来的字，当一段文字复制（也进历史，和在别处复制一段字一样）。
    func copyImageText(_ text: String) {
        let pasteboard = ProductIdentity.pasteboard
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { notice = "复制失败：无法写入剪贴板或原文件不可读"; return }
        notice = "已复制到剪贴板"
    }

    /// 粘贴到打开窗口前的那个 app。返回 false = 只复制了（没辅助功能授权）
    @discardableResult
    func paste(_ item: ClipItem, hideWindow: () -> Void) -> Bool {
        guard copy(item) else { return false }
        return switchBackAndPaste(hideWindow: hideWindow)
    }

    /// 回车、双击：把所选贴到打开 Clip 之前那个 App（本人 2026-11-27 定）。一条走「粘贴」，几条先按复制的规矩并好再贴。
    @discardableResult
    func pasteSelection() -> Bool {
        guard copySelection() else { return false }
        return switchBackAndPaste(hideWindow: hideWindowHandler)
    }

    private func switchBackAndPaste(hideWindow: () -> Void) -> Bool {
        if ProductIdentity.backgroundPreview {
            notice = "隔离演示：仅写入演示剪贴板"
            return false
        }
        updateAccessibility()
        #if APP_STORE
        guard accessibilityTrusted else {
            notice = String(localized: "已复制到剪贴板，请切回目标应用按 ⌘V；自动粘贴需要授权")
            return false
        }
        #endif
        guard let app = previousApp, !app.isTerminated else {
            notice = String(localized: "已复制到剪贴板，请在目标应用按 ⌘V。")
            return false
        }
        hideWindow()
        // macOS 14+ 协作式激活：必须用 activate(from:)「把激活权交出去」，裸 activate() 拉不动别的 app（2026-09-05 实测）
        NSApp.yieldActivation(to: app)
        app.activate(from: .current, options: [])
        guard accessibilityTrusted else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                _ = Paster.sendCommandV()
            }
        }
        return true
    }

    /// 删除（⌫、右键、批量条、详情里的按钮都走这里）：不弹框，挪进废纸篓，底部说删了几条、能撤（本人 2026-11-27 定）。
    func delete(_ ids: Set<Int64>) {
        guard !ids.isEmpty else { return }
        let ordered = ids.sorted()
        do {
            let gone = try store.moveToTrash(ordered)
            if !gone.isEmpty {
                pushUndo("删除") { [weak self] in
                    guard let self else { return }
                    let back = try self.store.restoreFromTrash(gone)
                    self.reload()
                    self.selection = Set(back)
                    self.keyboardID = back.first
                }
                undoOffer = UndoOffer(count: gone.count)
            }
        } catch { notice = "删除失败：\(error)" }
        thumbs.removeAllObjects()
        selection = []
        reload()
    }

    func deleteSelection() {
        guard !selection.isEmpty else { NSSound.beep(); return }
        delete(selection)
    }

    private func pushUndo(_ title: String, _ run: @escaping () throws -> Void) {
        undoOffer = nil
        undoSteps.append(UndoStep(title: title, run: run))
        if undoSteps.count > 50 { undoSteps.removeFirst(undoSteps.count - 50) }
    }

    /// ⌘Z、「撤销」按钮：撤最近一步。
    @discardableResult
    func undoLast() -> Bool {
        guard let step = undoSteps.popLast() else { NSSound.beep(); return false }
        undoOffer = nil
        do { try step.run(); reload(); notice = "已撤销：\(step.title)" }
        catch { notice = "撤销失败：\(error)"; reload() }
        return true
    }

    func togglePin(_ item: ClipItem) {
        let id = item.id, was = item.pinned
        do {
            try store.setPinned(id, !was)
            reload()
            pushUndo(was ? "取消置顶" : "置顶") { [weak self] in try self?.store.setPinned(id, was) }
        } catch { notice = "操作失败：\(error)" }
    }

    func draft(for item: ClipItem) -> Draft {
        drafts[item.id] ?? Draft(original: item, text: item.text, title: item.title)
    }

    func changeDraft(_ item: ClipItem, _ change: (inout Draft) -> Void) {
        var draft = draft(for: item)
        change(&draft)
        drafts[item.id] = draft.text == draft.original.text && draft.title == draft.original.title && !draft.rich ? nil : draft
    }

    private var draftsURL: URL { store.home.appendingPathComponent("drafts.json") }

    /// 没保存的草稿写进数据目录，下次启动接着改：收起窗口、退出（菜单、`clip quit`、更新重启、注销）时调，不弹框、不拦退出。
    func persistDrafts() {
        do {
            // 已删的条目下次启动不恢复，不把它的原文留在文件里。
            let kept = drafts.values.filter { draft in do { return try store.item(id: draft.original.id) != nil } catch { return true } }
            if !kept.isEmpty {
                try JSONEncoder().encode(kept).write(to: draftsURL, options: .atomic)
            } else if FileManager.default.fileExists(atPath: draftsURL.path) {
                try FileManager.default.removeItem(at: draftsURL)
            }
        } catch { clipLog.error("drafts not written: \(error.localizedDescription, privacy: .public)") }
    }

    /// 条目已经不在库里的草稿不恢复；条目在退出期间变了的照样恢复，自动保存自会核对原文（`ClipStore.saveDraft`）。
    private func restoreDrafts() {
        guard let data = try? Data(contentsOf: draftsURL) else { return }
        do {
            for draft in try JSONDecoder().decode([Draft].self, from: data) {
                if try store.item(id: draft.original.id) != nil { drafts[draft.original.id] = draft }
            }
        } catch {
            // 读不懂的留底，不让下一次写盘盖掉。
            try? FileManager.default.moveItem(at: draftsURL, to: draftsURL.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            clipLog.error("drafts not restored: \(error.localizedDescription, privacy: .public)")
        }
    }

    @discardableResult
    func saveDraft(for id: Int64, automatically: Bool = false) -> Bool {
        guard let draft = drafts[id] else { return false }
        // 富文本正文存了会丢样式，不自动存；只改标题的（图片、文件、富文本也一样）照存。
        if automatically && (draft.rich || (!draft.original.kind.isTextFamily && draft.text != draft.original.text)) { return false }
        let text = draft.rich || draft.text != draft.original.text ? draft.text : nil
        let title = draft.title == draft.original.title ? nil : draft.title
        do {
            // 刚删掉的那条：没什么可存，草稿留着，撤销删除后还在。
            if automatically, try store.item(id: id) == nil { return false }
            try store.saveDraft(draft.original, text: text, title: title, automatically: automatically)
            drafts[id] = nil
            persistDrafts()
            if text != nil, let it = try? store.item(id: id) { archive(it) }
            notice = "已保存"
            if !automatically { reload() }
            return true
        } catch { notice = "保存失败：\(error)"; return false }
    }

    /// 眼前的正文和标题另记一条；原条目不动，它的草稿随之清掉（留着会在下次离开时盖掉原文）。
    func saveAsNew(from item: ClipItem) {
        let draft = draft(for: item)
        var capture = ClipRules.saveAsNew(from: item, text: draft.text)
        capture.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let same = try store.existing(capture)
            if same?.id == item.id { notice = "已有相同记录"; return }
            var it = try store.ingest(capture)
            if same != nil, draft.title != draft.original.title, !capture.title.isEmpty {
                try store.setTitle(it.id, capture.title)
                it = try store.item(id: it.id) ?? it
            }
            drafts[item.id] = nil
            persistDrafts()
            archive(it)
            reload()
            selection = [it.id]
            notice = same == nil ? "已另存为新条目" : "已有相同记录"
        } catch { notice = "另存失败：\(error)" }
    }

    /// 转换编辑框里眼前的正文（含没保存的修改），连同改过的标题一起保存。撤销时库里和编辑框都回到转换前。
    func apply(_ t: Transform, to item: ClipItem, pasteboard: NSPasteboard = ProductIdentity.pasteboard) {
        let edited = drafts[item.id], draft = draft(for: item)
        if let refusal = t.refusal(draft.text) { notice = refusal; return }
        let title = draft.title == draft.original.title ? nil : draft.title
        do {
            guard let before = try store.item(id: item.id) else { throw ClipStore.StoreError.noItem(item.id) }
            let rtf = store.rtfURL(before).flatMap { try? Data(contentsOf: $0) }
            try store.saveDraft(draft.original, text: t.apply(draft.text), title: title, automatically: false)
            drafts[item.id] = nil
            persistDrafts()
            guard let it = try store.item(id: item.id) else { throw ClipStore.StoreError.noItem(item.id) }
            if it != before {
                pushUndo(t.label) { [weak self] in
                    guard let self else { return }
                    try self.store.undoTransform(before, rtf: rtf, result: it, restoringTitle: title != nil)
                    if let edited, self.drafts[item.id] == nil { self.drafts[item.id] = edited }
                }
            }
            archive(it)
            let change = Paster.write(it, store: store, pasteboard: pasteboard)
            guard change >= 0 else { reload(); notice = "已保存，但复制失败"; return }
            if pasteboard === NSPasteboard.general { watcher.suppressedChangeCount = change }
            CopyFeedback.completed(success: pasteboard === NSPasteboard.general, enabled: settings.copySound, changeCount: change)
            reload()
            notice = "\(t.label)：已保存并进剪贴板"
        } catch { notice = "转换失败：\(error)" }
    }

    func merge(_ ids: [Int64]) {
        do {
            let result = try store.mergeForUndo(ids)
            archive(result.item)
            reload()
            selection = [result.item.id]
            if result.created {
                pushUndo("合并") { [weak self] in
                    guard let self else { return }
                    try self.store.undoMerge(result.item)
                    self.selection = Set(ids)
                }
            }
            notice = result.created ? "已合并成一条" : "已存在相同的合并结果"
        } catch { notice = "合并失败：\(error)" }
    }

    func clearHistory() {
        mutate {
            try store.clear(keepPinned: true)
            thumbs.removeAllObjects(); largeThumbs.removeAllObjects(); selection = []
        }
    }

    // MARK: - 收藏夹

    func createCollection(name: String, color: String, icon: String) -> Collection? {
        do { let c = try store.createCollection(name: name, color: color, icon: icon); reload(); return c }
        catch { notice = "创建收藏夹失败：\(error)"; return nil }
    }

    func updateCollection(_ c: Collection) { mutate { try store.updateCollection(c) } }

    func deleteCollection(_ id: Int64) {
        mutate {
            try store.deleteCollection(id)
            if case .collection(let cur) = sidebar, cur == id { sidebar = .all }
        }
    }

    func moveCollection(_ id: Int64, by delta: Int) {
        guard let ids = ClipRules.reorder(collections.map(\.id), moving: id, by: delta) else { return }
        mutate { try store.reorderCollections(ids) }
    }

    func add(_ ids: Set<Int64>, to collection: Int64) {
        do {
            let added = try store.addForUndo(ids, to: collection)
            reload()
            notice = String(localized: "已加入 \(added.count) 条")
            if !added.isEmpty {
                pushUndo("加入收藏夹") { [weak self] in try self?.store.remove(added, from: collection) }
            }
        } catch { notice = "操作失败：\(error)" }
    }
    func remove(_ id: Int64, from collection: Int64) { mutate { try store.remove(id, from: collection) } }

    private func mutate(_ operation: () throws -> Void) {
        do { try operation(); reload() }
        catch { notice = "操作失败：\(error)" }
    }

    // MARK: - 导入

    func importDeck() {
        guard !importing else { return }
        importing = true
        importReport = nil
        let store = self.store
        Task { [weak self] in
            let text = await Task.detached {
                do { return try DeckImporter.run(into: store).description } catch { return "导入失败：\(error)" }
            }.value
                self?.importing = false
                self?.importReport = text
                self?.reload()
        }
    }

    var deckImportedAt: String? { try? store.meta("deck_imported") }

    // MARK: - 图

    private func thumbCache(_ maxPixels: Int) -> NSCache<NSString, NSImage> { maxPixels > 512 ? largeThumbs : thumbs }

    func thumbnail(_ item: ClipItem, maxPixels: Int = 512) -> NSImage? {
        guard item.kind == .image else { return nil }
        let key = "\(item.id)-\(maxPixels)" as NSString
        let cache = thumbCache(maxPixels)
        if let hit = cache.object(forKey: key) { return hit }
        guard let url = store.blobURL(item), let img = Self.downsample(url, maxPixels: maxPixels) else { return nil }
        cache.setObject(img, forKey: key, cost: Int(img.size.width * img.size.height) * 4)
        return img
    }

    static func downsample(_ url: URL, maxPixels: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    func richText(_ item: ClipItem) -> NSAttributedString? {
        guard let url = store.rtfURL(item), let data = try? Data(contentsOf: url) else { return nil }
        return NSAttributedString(rtf: data, documentAttributes: nil)
    }

    func appIcon(bundle: String) -> NSImage {
        if let hit = iconCache[bundle] { return hit }
        let img: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            img = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            img = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[bundle] = img
        return img
    }

    func exportImage(_ item: ClipItem) {
        guard store.blobURL(item) != nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (item.title.isEmpty ? "clipbook-\(item.id)" : item.title) + ".png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let dest = panel.url {
            // The save panel already confirmed replacing an existing file.
            do { try ClipRules.exportImage(item, store: store, to: dest, overwrite: true); notice = "已导出" } catch { notice = "导出失败：\(error)" }
        }
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 || s.count == 4 { s = s.map { "\($0)\($0)" }.joined() }
        guard let v = UInt64(s, radix: 16) else { self = .gray; return }
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((v >> 24) & 0xff) / 255; g = Double((v >> 16) & 0xff) / 255; b = Double((v >> 8) & 0xff) / 255; a = Double(v & 0xff) / 255
        } else {
            r = Double((v >> 16) & 0xff) / 255; g = Double((v >> 8) & 0xff) / 255; b = Double(v & 0xff) / 255; a = 1
        }
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    static func fromColorString(_ s: String) -> Color? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("#") { return Color(hex: t) }
        if t.lowercased().hasPrefix("rgb") {
            let nums = t.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
            guard nums.count >= 3 else { return nil }
            return Color(.sRGB, red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255, opacity: nums.count > 3 ? nums[3] : 1)
        }
        return nil
    }
}

extension ClipItem.Kind {
    var groupTone: GroupTone? {
        switch self {
        case .image: return .violet
        case .file: return .teal
        case .link: return .blue
        case .code: return .orange
        default: return nil
        }
    }
}
