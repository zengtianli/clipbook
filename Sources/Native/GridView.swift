import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 中栏：批量操作条 + 自适应网格 + 底部搜索/分页
struct GridPane: View {
    @ObservedObject var model: AppModel
    let hideWindow: () -> Void
    @FocusState private var searchFocused: Bool
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if model.selection.count > 1 { batchBar; Divider() }
            ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 176, maximum: 260), spacing: 12)], spacing: 12) {
                    ForEach(model.items) { item in
                        CardView(item: item, model: model, selected: model.selection.contains(item.id))
                            .overlay(ClickCatcher(onClick: { flags, count in
                                // 双击和回车一样：贴到前一个 App（本人 2026-11-27 定）
                                if count == 2 { model.pasteSelection() } else { model.click(item.id, modifiers: flags) }
                            }, onKey: { model.gridKey($0.keyCode, $0.modifierFlags, window: $0.window) },
                               dragObjects: { model.dragObjects(from: item.id) },
                               onDrag: { model.draggingOut = $0 },
                               accessibilityLabel: String(localized: "选择\(L10n.display(item.kind.label))：\(item.title.isEmpty ? String(item.text.prefix(60)) : item.title)")))
                            .id(item.id)
                            .contextMenu { ItemMenu(item: item, model: model, hideWindow: hideWindow) }
                    }
                }
                .padding(14)
            }
            .background(GridKeyboard(onKey: { model.gridKey($0.keyCode, $0.modifierFlags, window: $0.window) },
                                     onCommand: { model.gridCommand($0, window: $1) }, canCommand: { model.canGridCommand($0) }))
            .onDrop(of: ClipDrop.types, delegate: ClipDrop(model: model, targeted: $dropTargeted))
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [7, 5]))
                        .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(Text("松手：记一条").font(.callout.weight(.medium)).foregroundStyle(Color.accentColor))
                        .padding(6).allowsHitTesting(false)
                }
            }
            .background(GeometryReader { geo in
                Color.clear.onAppear { updateColumns(geo.size.width) }
                    .onChange(of: geo.size.width) { _, width in updateColumns(width) }
            })
            .onChange(of: model.keyboardID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .overlay {
                if model.items.isEmpty {
                    ContentUnavailableView(model.search.isEmpty ? String(localized: "这里还没有记录") : String(localized: "没有匹配「\(model.search)」"),
                                           systemImage: "doc.on.clipboard",
                                           description: Text(model.search.isEmpty ? String(localized: "复制点什么，它就会出现在这里") : String(localized: "换个词，或换个筛选")))
                }
            }
            }
            if let offer = model.undoOffer {
                HStack(spacing: 12) {
                    Text("已删除 \(offer) 条").font(.callout)
                    Button("撤销") { model.undoLast() }.buttonStyle(.link).font(.callout.weight(.semibold)).accessibilityIdentifier("undoDelete")
                    Text("⌘Z").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Divider()
            bottomBar
        }
        .onChange(of: model.undoOffer) { _, offer in
            guard let offer else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if model.undoOffer == offer { model.undoOffer = nil } }
        }
        .frame(minWidth: 440)
        .onReceive(NotificationCenter.default.publisher(for: ClipAction.requested)) { note in
            if note.object as? ClipAction == .search { searchFocused = true }
        }
    }

    private func updateColumns(_ width: CGFloat) {
        model.gridColumns = max(1, Int((width - 16.0) / 188.0))
    }

    private var batchBar: some View {
        // English labels run wider than the Chinese ones: tighter spacing keeps every action whole at the minimum width.
        HStack(spacing: 8) {
            Text("已选 \(model.selection.count) 条").font(.callout.weight(.medium))
            Button("复制") { model.copySelection() }.accessibilityIdentifier("batchCopy")
            Button("全选本页") { model.selectAll() }.accessibilityIdentifier("selectAll")
            Menu("加入收藏夹") {
                ForEach(model.collections) { c in Button(c.name) { model.add(model.selection, to: c.id) } }
                if model.collections.isEmpty { Text("还没有收藏夹") }
            }
            .fixedSize()  // "Add to Collection" is wider than 加入收藏夹: keep the menu title whole
            .accessibilityIdentifier("batchAddToCollection")
            Button("合并成一条") { model.merge(model.items.filter { model.selection.contains($0.id) }.map(\.id)) }
                .disabled(ClipRules.mergeRefusal(model.items.filter { model.selection.contains($0.id) }) != nil)
                .accessibilityIdentifier("merge")
            Button("删除", role: .destructive) { model.deleteSelection() }.accessibilityIdentifier("batchDelete")
            Spacer()
            Button("取消选择") { model.selection = [] }
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索正文、标题、来源、图中文字", text: $model.search).textFieldStyle(.plain)
                    .focused($searchFocused).accessibilityIdentifier("search")
                    // Esc：清空搜索、回到网格（照访达的搜索框）
                    .onExitCommand {
                        model.search = ""; searchFocused = false
                        if let w = NSApp.keyWindow, let grid = GridKeyboard.Responder.find(in: w.contentView) { w.makeFirstResponder(grid) }
                    }
                if !model.search.isEmpty {
                    Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityIdentifier("search.clear")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
            .frame(maxWidth: 360)
            Spacer()
            Text("\(model.total) 条").foregroundStyle(.secondary).font(.callout).monospacedDigit()
            if model.pageCount > 1 {
                HStack(spacing: 4) {
                    Button { model.setPage(model.page - 1) } label: { Image(systemName: "chevron.left") }.disabled(model.page == 0)
                        .accessibilityIdentifier("grid.previousPage")
                    Text("\(model.page + 1) / \(model.pageCount)").font(.callout).monospacedDigit()
                    Button { model.setPage(model.page + 1) } label: { Image(systemName: "chevron.right") }.disabled(model.page >= model.pageCount - 1)
                        .accessibilityIdentifier("grid.nextPage")
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

/// 右键菜单（网格卡片与详情共用）
struct ItemMenu: View {
    let item: ClipItem
    @ObservedObject var model: AppModel
    let hideWindow: () -> Void

    var body: some View {
        Button("快速查看") {
            if !model.selection.contains(item.id) { model.click(item.id, modifiers: []) }
            model.toggleQuickLook(window: NSApp.keyWindow)
        }
        Divider()
        Button("复制") { model.copy(item) }
        Button("粘贴到 \(model.previousApp?.localizedName ?? String(localized: "前一个 app"))") { model.paste(item, hideWindow: hideWindow) }
        Button(item.pinned ? String(localized: "取消置顶") : String(localized: "置顶")) { model.togglePin(item) }
        Menu("加入收藏夹") {
            ForEach(model.collections) { c in Button(c.name) { model.add([item.id], to: c.id) } }
            if model.collections.isEmpty { Text("还没有收藏夹") }
        }
        if item.kind == .file {
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) }) }
        }
        if item.kind == .link {
            Button("在浏览器打开") { if let u = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)) { NSWorkspace.shared.open(u) } }
        }
        Divider()
        Button("删除", role: .destructive) { model.delete(model.selection.contains(item.id) ? model.selection : [item.id]) }
    }
}

struct CardView: View {
    let item: ClipItem
    @ObservedObject var model: AppModel
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(nsImage: model.appIcon(bundle: item.appBundle)).resizable().frame(width: 14, height: 14)
                Text(item.appName.isEmpty ? String(localized: "未知来源") : item.appName).lineLimit(1)
                Spacer(minLength: 4)
                Text(Fmt.when(item.createdAt)).lineLimit(1)
            }
            .font(.caption).foregroundStyle(.secondary)

            if !item.title.isEmpty {
                Text(item.title).font(.callout.weight(.semibold)).lineLimit(1)
            }
            preview.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 5) {
                Label(L10n.display(item.kind.label), systemImage: item.kind.symbol).labelStyle(.titleAndIcon)
                Text(Fmt.meta(item))
                Spacer(minLength: 4)
                ForEach(model.collectionMap[item.id] ?? [], id: \.self) { cid in
                    if let c = model.collections.first(where: { $0.id == cid }) {
                        Circle().fill(Color(hex: c.color)).frame(width: 7, height: 7)
                    }
                }
                if item.pinned { Image(systemName: "pin.fill").foregroundStyle(.orange) }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(height: 150)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var preview: some View {
        switch item.kind {
        case .image:
            if let img = model.thumbnail(item) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 5))
            } else { Text("图片文件不见了").foregroundStyle(.secondary) }
        case .file where model.fileThumbnail(item) != nil:
            // 只含一个、还在的图片文件（从「照片」复制的那种）：卡片上就是这张图（本人 2026-11-27 定）
            Image(nsImage: model.fileThumbnail(item)!).resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 5))
        case .file:
            VStack(alignment: .leading, spacing: 3) {
                ForEach(item.filePaths.prefix(4), id: \.self) { p in
                    HStack(spacing: 5) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable().frame(width: 14, height: 14)
                        Text(p.lastPathComponent).lineLimit(1).font(.callout)
                    }
                }
                if item.filePaths.count > 4 { Text("… 共 \(item.filePaths.count) 个").font(.caption).foregroundStyle(.secondary) }
            }
        case .color:
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6).fill(Color.fromColorString(item.text) ?? .gray).frame(width: 44, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(.body, design: .monospaced))
            }
        case .link:
            VStack(alignment: .leading, spacing: 3) {
                if !item.extra.isEmpty { Text(item.extra).font(.callout).lineLimit(2) }
                Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.caption).foregroundStyle(.secondary).lineLimit(item.extra.isEmpty ? 4 : 2)
            }
        case .code:
            Text(item.text).font(.system(size: 11, design: .monospaced)).lineLimit(6)
        default:
            Text(item.text).font(.callout).lineLimit(5)
        }
    }
}

enum Fmt {
    /// Dates in the interface language: Chinese dates for the Chinese interface, the system's format otherwise.
    static let locale = L10n.chinese ? Locale(identifier: "zh_CN")
        : Locale.current.language.languageCode == .english ? Locale.autoupdatingCurrent : Locale(identifier: "en_US")
    static let rel: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .short
        return f
    }()

    static func when(_ d: Date) -> String {
        let age = Date().timeIntervalSince(d)
        if age < 60 { return String(localized: "刚刚") }
        if age < 86400 * 2 { return rel.localizedString(for: d, relativeTo: Date()) }
        return d.formatted(.dateTime.month().day().hour().minute().locale(locale))
    }

    static func full(_ d: Date) -> String {
        d.formatted(.dateTime.year().month().day().hour().minute().locale(locale))
    }

    static func bytes(_ n: Int) -> String {
        n < 1024 ? "\(n) B" : n < 1024 * 1024 ? String(format: "%.0f KB", Double(n) / 1024) : String(format: "%.1f MB", Double(n) / 1048576)
    }

    static func meta(_ item: ClipItem) -> String {
        switch item.kind {
        case .image: return "\(item.width)×\(item.height) · \(bytes(item.bytes))"
        case .file:  return String(localized: "\(item.filePaths.count) 项")
        default:     return String(localized: "\(item.text.count) 字 · \(item.lineCount) 行")
        }
    }
}

/// 拖进来（本人 2026-11-27 定）：文件、图片、文字拖进网格记一条。读出来以后交给 `AppModel.ingestDropped`，
/// 那里走复制时同一个 `PasteboardWatcher.extract`。从 Clip 自己卡片拖出去又落回网格的不算。
struct ClipDrop: DropDelegate {
    static let types: [UTType] = [.fileURL, .rtf, .utf8PlainText, .plainText, .url, .png, .tiff, .image]
    let model: AppModel
    @Binding var targeted: Bool

    /// 从 Clip 自己的卡片拖出去又落回来的不接（不然一挪就把那条顶到最上）。
    @MainActor static func accepts(_ model: AppModel) -> Bool { !model.draggingOut }
    func validateDrop(info: DropInfo) -> Bool { Self.accepts(model) && info.hasItemsConforming(to: Self.types) }
    func dropEntered(info: DropInfo) { targeted = validateDrop(info: info) }
    func dropExited(info: DropInfo) { targeted = false }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard validateDrop(info: info) else { return false }
        let providers = info.itemProviders(for: Self.types)
        Task { @MainActor in
            let files = await Self.fileURLs(providers)
            if !files.isEmpty { model.ingestDropped(fileURLs: files); return }
            let text = await Self.string(providers)
            let rtf = await Self.data(providers, .rtf)
            if text != nil { model.ingestDropped(text: text, rtf: rtf); return }
            let image = await Self.data(providers, .png)
            let tiff = image == nil ? await Self.data(providers, .tiff) : nil
            let any = image ?? tiff
            if any == nil, let url = await Self.webURL(providers) { model.ingestDropped(text: url); return }
            model.ingestDropped(image: any)
        }
        return true
    }

    private static func fileURLs(_ providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url: URL? = await withCheckedContinuation { done in
                _ = p.loadObject(ofClass: URL.self) { value, _ in done.resume(returning: value?.isFileURL == true ? value : nil) }
            }
            if let url { urls.append(url) }
        }
        return urls
    }

    private static func string(_ providers: [NSItemProvider]) async -> String? {
        for p in providers where p.canLoadObject(ofClass: NSString.self) && !p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            let s: String? = await withCheckedContinuation { done in
                _ = p.loadObject(ofClass: NSString.self) { value, _ in done.resume(returning: value as? String) }
            }
            if let s, !s.isEmpty { return s }
        }
        return nil
    }

    private static func webURL(_ providers: [NSItemProvider]) async -> String? {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            let url: URL? = await withCheckedContinuation { done in
                _ = p.loadObject(ofClass: URL.self) { value, _ in done.resume(returning: value) }
            }
            if let url, !url.isFileURL { return url.absoluteString }
        }
        return nil
    }

    private static func data(_ providers: [NSItemProvider], _ type: UTType) async -> Data? {
        for p in providers where p.hasItemConformingToTypeIdentifier(type.identifier) {
            let d: Data? = await withCheckedContinuation { done in
                _ = p.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in done.resume(returning: data) }
            }
            if let d { return d }
        }
        return nil
    }
}
