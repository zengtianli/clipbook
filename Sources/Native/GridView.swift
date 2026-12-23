import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 中栏：批量操作条 + 自适应网格 + 底部搜索/分页
struct GridPane: View {
    @ObservedObject var model: AppModel
    let hideWindow: () -> Void
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 176, maximum: 260), spacing: 12)], spacing: 12) {
                    ForEach(model.items) { item in
                        GridCard(item: item, model: model, onKey: handleGridKey)
                            .id(item.id)
                    }
                }
                .padding(14)
                .padding(.bottom, model.selection.count > 1 ? 36 : 0)
                .id("grid.page.start")
            }
            .background(GridKeyboard(onKey: handleGridKey,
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
            .onChange(of: model.keyboardID, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: model.page) { _, _ in
                if model.keyboardID == nil { proxy.scrollTo("grid.page.start", anchor: .top) }
            }
            .overlay(alignment: .bottom) {
                if model.selection.count > 1 { batchBar }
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
                    Text("已删除 \(offer.count) 条").font(.callout)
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
            if note.object as? ClipAction == .search, let window = NSApp.keyWindow,
               let field = GridSearch.Field.find(in: window.contentView) { window.makeFirstResponder(field) }
        }
    }

    private func handleGridKey(_ event: NSEvent) -> Bool {
        if model.gridKey(event.keyCode, event.modifierFlags, window: event.window) { return true }
        guard event.modifierFlags.intersection([.command, .control]).isEmpty,
              let character = event.charactersIgnoringModifiers?.unicodeScalars.first,
              character.value < 0xF700 || character.value > 0xF8FF,
              !CharacterSet.controlCharacters.contains(character),
              let window = event.window, let field = GridSearch.Field.find(in: window.contentView),
              window.makeFirstResponder(field), let editor = field.currentEditor() else { return false }
        editor.keyDown(with: event)
        return true
    }

    private func updateColumns(_ width: CGFloat) {
        model.gridColumns = max(1, Int((width - 16.0) / 188.0))
    }

    private var batchBar: some View {
        // English labels run wider than the Chinese ones: tighter spacing keeps every action whole at the minimum width.
        let selected = model.selectedItems
        return HStack(spacing: 8) {
            Text("已选 \(model.selection.count) 条").font(.callout.weight(.medium))
            Button("复制") { model.copySelection() }.accessibilityIdentifier("batchCopy")
            Button("全选本页") { model.selectAll() }.accessibilityIdentifier("selectAll")
            Menu("加入收藏夹") {
                ForEach(model.collections) { c in Button(c.name) { model.add(model.selection, to: c.id) } }
                if model.collections.isEmpty { Text("还没有收藏夹") }
            }
            .fixedSize()  // "Add to Collection" is wider than 加入收藏夹: keep the menu title whole
            .accessibilityIdentifier("batchAddToCollection")
            Button("合并成一条") { model.merge(selected.map(\.id)) }
                .disabled(ClipRules.mergeRefusal(selected) != nil)
                .accessibilityIdentifier("merge")
            Button("删除", role: .destructive) { model.deleteSelection() }.accessibilityIdentifier("batchDelete")
            Spacer()
            Button("取消选择") { model.selection = [] }
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, 10).padding(.bottom, 5)
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !model.accessibilityTrusted {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                    #if APP_STORE
                    Text("自动粘贴未开启。回车复制，切回后按 ⌘V。")
                    #else
                    Text("自动粘贴未开启。回车复制并切回，再按 ⌘V。")
                    #endif
                    Button("去授权…") { Paster.promptAccessibility() }.buttonStyle(.link)
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("pastePermission")
            }
            HStack(spacing: 10) {
                GridSearch(model: model)
                    .frame(maxWidth: 360)
                Spacer()
                Text("\(model.total) 条").foregroundStyle(.secondary).font(.callout).monospacedDigit()
                if model.pageCount > 1 {
                    HStack(spacing: 4) {
                        Button { model.setPage(model.page - 1) } label: { Image(systemName: "chevron.left") }.disabled(model.page == 0)
                            .accessibilityIdentifier("grid.previousPage").help("上一页（⌥←）")
                        Text("\(model.page + 1) / \(model.pageCount)").font(.callout).monospacedDigit()
                        Button { model.setPage(model.page + 1) } label: { Image(systemName: "chevron.right") }.disabled(model.page >= model.pageCount - 1)
                            .accessibilityIdentifier("grid.nextPage").help("下一页（⌥→）")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

/// Use the native search field editor for input methods, including the first key forwarded by the grid.
struct GridSearch: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = String(localized: "搜索正文、标题、来源、图中文字")
        field.setAccessibilityIdentifier("search")
        field.setAccessibilityLabel(field.placeholderString)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if field.stringValue != model.search { field.stringValue = model.search }
    }

    final class Field: NSSearchField {
        static func find(in view: NSView?) -> Field? {
            guard let view else { return nil }
            if let field = view as? Field { return field }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        let model: AppModel
        init(model: AppModel) { self.model = model }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            model.typeSearch(field.stringValue, composing: (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false)
        }

        func controlTextDidEndEditing(_ note: Notification) { model.flushSearch() }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText(), let window = control.window else { return false }
            let grid = GridKeyboard.Responder.find(in: window.contentView)
            switch command {
            case #selector(NSResponder.cancelOperation(_:)):
                model.clearSearch()
                window.makeFirstResponder(grid)
            case #selector(NSResponder.moveDown(_:)):
                model.flushSearch()
                model.selectFirstResult()
                window.makeFirstResponder(grid)
            case #selector(NSResponder.insertNewline(_:)):
                model.flushSearch()
                guard !model.items.isEmpty else { return true }
                model.selectFirstResult()
                window.makeFirstResponder(grid)
                model.pasteSelection()
            default: return false
            }
            return true
        }
    }
}

private struct GridCard: View {
    let item: ClipItem
    @ObservedObject var model: AppModel
    let onKey: (NSEvent) -> Bool
    @State private var hovered = false

    var body: some View {
        CardView(item: item, model: model, selected: model.selection.contains(item.id))
            .overlay(ClickCatcher(onClick: { flags, count in
                if count == 2 { model.pasteSelection() } else { model.click(item.id, modifiers: flags) }
            }, onKey: onKey, dragObjects: { model.dragObjects(from: item.id) },
               onDrag: { if !$0 { model.draggedIDs = [] } },
               isSelected: { model.selection.contains(item.id) }, contextMenu: contextMenu,
               accessibilityLabel: String(localized: "选择\(L10n.display(item.kind.label))：\(item.title.isEmpty ? String(item.text.prefix(60)) : item.title)")))
            .overlay(alignment: .topTrailing) {
                if hovered {
                    HStack(spacing: 8) {
                        cardButton(model.accessibilityTrusted ? "arrow.turn.down.left" : "document.on.clipboard",
                                   label: model.pasteActionTitle) { model.paste(item, hideWindow: model.hideWindowHandler) }
                        cardButton("document.on.document", label: String(localized: "复制")) { model.copy(item) }
                        cardButton(item.pinned ? "pin.slash" : "pin", label: pinTitle) { model.togglePin(item) }
                    }
                    .padding(5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(4)
                }
            }
            .onHover { hovered = $0 }
    }

    private var pinTitle: String { item.pinned ? String(localized: "取消置顶") : String(localized: "置顶") }

    private func cardButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 18, height: 18) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }

    private func contextMenu() -> NSMenu {
        model.selectForContextMenu(item.id)
        model.updateAccessibility()
        let ids = model.selection
        let selected = model.selectedItems
        let menu = NSMenu()
        menu.addItem(ClipMenuItem(String(localized: "快速查看")) { model.toggleQuickLook(window: NSApp.keyWindow) })
        let copyTitle = ids.count == 1 ? String(localized: "复制") : String(localized: "复制 \(ids.count) 条")
        menu.addItem(ClipMenuItem(copyTitle) { model.copySelection() })
        menu.addItem(ClipMenuItem(model.pasteActionTitle) { model.pasteSelection() })
        if ids.count == 1 { menu.addItem(ClipMenuItem(pinTitle) { model.togglePin(item) }) }
        let folderTitle = String(localized: "加入收藏夹")
        let folderMenu = NSMenu(title: folderTitle)
        for folder in model.collections {
            folderMenu.addItem(ClipMenuItem(folder.name) { model.add(ids, to: folder.id) })
        }
        if !model.collections.isEmpty {
            let folders = NSMenuItem(title: folderTitle, action: nil, keyEquivalent: "")
            folders.submenu = folderMenu
            menu.addItem(folders)
        }
        if ids.count > 1, ClipRules.mergeRefusal(selected) == nil {
            menu.addItem(ClipMenuItem(String(localized: "合并成一条")) { model.merge(selected.map(\.id)) })
        }
        if ids.count == 1, item.kind == .file {
            menu.addItem(ClipMenuItem(String(localized: "在 Finder 中显示")) {
                NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) })
            })
        }
        if ids.count == 1, item.kind == .link,
           let url = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            menu.addItem(ClipMenuItem(String(localized: "在浏览器打开")) { NSWorkspace.shared.open(url) })
        }
        menu.addItem(.separator())
        let deleteTitle = ids.count == 1 ? String(localized: "删除") : String(localized: "删除 \(ids.count) 条")
        menu.addItem(ClipMenuItem(deleteTitle) { model.delete(ids) })
        return menu
    }
}

private final class ClipMenuItem: NSMenuItem {
    let perform: () -> Void
    init(_ title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run(_:)), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    @objc private func run(_ sender: NSMenuItem) { perform() }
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
                if model.drafts[item.id] != nil {
                    Image(systemName: "pencil.circle").foregroundStyle(Color.accentColor)
                        .help("有未保存的修改").accessibilityLabel("有未保存的修改")
                }
                if item.pinned { Image(systemName: "pin.fill").foregroundStyle(.orange) }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(height: 150)
        .background {
            RoundedRectangle(cornerRadius: 9).fill(item.kind.groupTone?.fill ?? Color(nsColor: .controlBackgroundColor))
        }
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
